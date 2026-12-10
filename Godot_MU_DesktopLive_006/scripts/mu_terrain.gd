class_name MuTerrain
extends Node3D
## MU map scenery: terrain, objects and map effects of a region around a spot, as the classic client draws them.
## API contract: _analysis/desktop_live/DESIGN2.md "MuTerrain API". Spec: _analysis/fx_specs/TERRAIN.md (+ Implementation).
## Data: data/maps/ written by _analysis/export_terrain.py.
## MU -> Godot: Basis(RIGHT, -PI/2).scaled(0.01); 1 MU unit = 1 cm, Y up. The chosen spot's ground is the Godot origin.
## All MU geometry lives under one child node ("MU") whose transform is that basis plus the spot offset, so meshes,
## MultiMesh instance transforms and shaders work in MU units (x, y, z-up).

const DATA := "res://data/maps/"
const TILE := 1.0            # 100 MU units = 1 m per tile in Godot space
const HALF_TILES := 40       # default region: 80 x 80 tiles around the spot (set half_tiles before setup() to change)
const CHUNK := 16            # terrain chunk size in cells (one draw call each)
const ATT_NOMOVE := 0x04
const ATT_NOGROUND := 0x08
const ATT_WATER := 0x10
const ATT_HEIGHT := 0x40     # vertex Z forced to g_fSpecialHeight = 1200 (ZzzLodTerrain.cpp:1723-1726)
const SPECIAL_HEIGHT := 1200.0
const MAX_LIGHTS := 32

var map_key := ""
var spot_key := ""
var half_tiles := HALF_TILES
var effects_enabled := true          # ambient creatures / particles (leaves, snow, butterflies...)

var _info: Dictionary = {}
var _spot_tile := Vector2i(128, 128)
var _rx0 := 0
var _ry0 := 0
var _rx1 := 0
var _ry1 := 0
var _hgt := PackedFloat32Array()     # [y*256+x] MU heights (byte * 1.5, client 2-cell shift)
var _lgt := PackedByteArray()        # [i*3] BackTerrainLight rgb (0..255)
var _l1 := PackedByteArray()
var _l2 := PackedByteArray()
var _al := PackedByteArray()
var _att := PackedByteArray()
var _spot_mu := Vector3.ZERO
var _mu_root: Node3D
var _tiles_mub: Mub
var _lights: Array = []              # dynamic AddTerrainLight sources (dicts)
var _terrain_mats: Array = []        # materials that take the light uniforms
var _fx: Node3D                      # MuTerrainFx (creatures)
var _hmin := 0.0
var _hmax := 0.0

static var _maps_full: Array = []
static var _fx_mub: Mub = null
static var _fx_tex := {}
static var _water_arr: Texture2DArray = null
static var _model_cache := {}        # path -> {mub, mesh_data}

static var _obj_shader: Shader = preload("res://shaders/mu_terrain_obj.gdshader")
static var _obj_fade_shader: Shader = preload("res://shaders/mu_terrain_obj_fade.gdshader")
static var _obj_add_shader: Shader = preload("res://shaders/mu_terrain_obj_add.gdshader")
static var _terrain_shader: Shader = preload("res://shaders/mu_terrain.gdshader")
static var _grass_shader: Shader = preload("res://shaders/mu_terrain_grass.gdshader")
static var _sprite_shader: Shader = preload("res://shaders/mu_terrain_sprite.gdshader")
static var _particle_shader: Shader = preload("res://shaders/mu_terrain_particle.gdshader")


# ================================================================================================= public API
static func maps() -> Array:
	var out := []
	for m in _load_index():
		var spots := []
		for s in m.get("spots", []):
			spots.append({"key": s["key"], "name_vn": s["name_vn"], "center": s["center"]})
		out.append({"key": m["key"], "name_vn": m["name_vn"], "name_en": m["name_en"], "spots": spots})
	return out


func setup(p_map_key: String, p_spot_key := "") -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_lights.clear()
	_terrain_mats.clear()
	_info = {}
	for m in _load_index():
		if m["key"] == p_map_key:
			_info = m
	if _info.is_empty():
		var idx := _load_index()
		if idx.is_empty():
			push_error("MuTerrain: no maps (data/maps/maps.json)")
			return
		push_warning("MuTerrain: unknown map '%s', using '%s'" % [p_map_key, idx[0]["key"]])
		_info = idx[0]
	map_key = String(_info["key"])
	var spots: Array = _info["spots"]
	var spot: Dictionary = spots[0]
	for s in spots:
		if s["key"] == p_spot_key:
			spot = s
	spot_key = String(spot["key"])
	_spot_tile = Vector2i(int(spot["center"][0]), int(spot["center"][1]))
	if p_spot_key.begins_with("@"):          # test: "@x,y" = any MU tile as the spot centre
		var xy := p_spot_key.substr(1).split(",")
		if xy.size() == 2:
			spot_key = p_spot_key
			_spot_tile = Vector2i(clampi(int(xy[0]), 0, 255), clampi(int(xy[1]), 0, 255))
	if not _load_terrain():
		return
	var h := clampi(half_tiles, 8, 127)
	_rx0 = clampi(_spot_tile.x - h, 0, 254)
	_ry0 = clampi(_spot_tile.y - h, 0, 254)
	_rx1 = clampi(_spot_tile.x + h, _rx0 + 1, 255)
	_ry1 = clampi(_spot_tile.y + h, _ry0 + 1, 255)
	var sx := _spot_tile.x * 100.0 + 50.0
	var sy := _spot_tile.y * 100.0 + 50.0
	_spot_mu = Vector3(sx, sy, _height_mu(sx, sy))
	_mu_root = Node3D.new()
	_mu_root.name = "MU"
	var b := Basis(Vector3.RIGHT, -PI / 2).scaled(Vector3.ONE * 0.01)
	_mu_root.transform = Transform3D(b, -(b * _spot_mu))
	add_child(_mu_root)
	_tiles_mub = Mub.open(DATA + map_key + "/tiles.mub")
	_load_fx()
	_build_objects()          # collects dynamic lights first (fires, lamps) so terrain/grass get them
	_build_terrain()
	_apply_lights()
	if effects_enabled:
		_build_ambient()


## Godot world y of the ground at (p.x, p.z) (bilinear over the 4 cell corners).
func height_at(p: Vector3) -> float:
	if _mu_root == null:
		return 0.0
	var mu := _to_mu(p)
	var hz := _height_mu(mu.x, mu.y)
	return (_mu_root.global_transform * Vector3(mu.x, mu.y, hz)).y


## From the map attribute file: no NOMOVE / NOGROUND / WATER tile, no pure water tile, inside the region.
func walkable(p: Vector3) -> bool:
	if _mu_root == null:
		return false
	var mu := _to_mu(p)
	var x := int(floor(mu.x / 100.0))
	var y := int(floor(mu.y / 100.0))
	if x < _rx0 + 1 or y < _ry0 + 1 or x >= _rx1 - 1 or y >= _ry1 - 1:
		return false
	var i := y * 256 + x
	if _att[i] & (ATT_NOMOVE | ATT_NOGROUND | ATT_WATER):
		return false
	if _l1[i] == 5 and _al[i] < 128:
		return false
	return true


func random_walkable(rng: RandomNumberGenerator, near: Vector3, radius: float) -> Vector3:
	for i in 48:
		var a := rng.randf() * TAU
		var r := sqrt(rng.randf()) * radius
		var p := near + Vector3(cos(a) * r, 0.0, sin(a) * r)
		if walkable(p):
			p.y = height_at(p)
			return p
	return Vector3(near.x, height_at(near), near.z)


func bounds() -> AABB:
	if _mu_root == null:
		var hh := half_tiles * TILE
		return AABB(Vector3(-hh, -1.0, -hh), Vector3(2.0 * hh, 2.0, 2.0 * hh))
	var xf := _mu_root.global_transform
	var box := AABB(xf * Vector3(_rx0 * 100.0, _ry0 * 100.0, _hmin), Vector3.ZERO)
	for c in [Vector3(_rx1 * 100.0, _ry0 * 100.0, _hmin), Vector3(_rx0 * 100.0, _ry1 * 100.0, _hmax),
			Vector3(_rx1 * 100.0, _ry1 * 100.0, _hmax), Vector3(_rx0 * 100.0, _ry0 * 100.0, _hmax)]:
		box = box.expand(xf * c)
	return box


## A closed stroll through the spot: waypoints on a loose ring around the spot, each leg checked for walkability.
func walk_path(rng: RandomNumberGenerator) -> PackedVector3Array:
	var out := PackedVector3Array()
	var n := 8
	var r0 := rng.randf_range(4.0, 9.0)
	var a0 := rng.randf() * TAU
	var prev := Vector3(0.0, height_at(Vector3.ZERO), 0.0)
	if not walkable(prev):
		prev = random_walkable(rng, Vector3.ZERO, 12.0)
	out.append(prev)
	for i in n:
		var best := prev
		for attempt in 24:
			var a := a0 + TAU * (i + 1) / n + rng.randf_range(-0.35, 0.35)
			var r := r0 * rng.randf_range(0.7, 1.3)
			var p := Vector3(cos(a) * r, 0.0, sin(a) * r)
			if walkable(p) and _segment_walkable(prev, p):
				p.y = height_at(p)
				best = p
				break
		if best != prev:
			out.append(best)
			prev = best
	if out.size() > 1 and _segment_walkable(prev, out[0]):
		out.append(out[0])
	return out


## The client's light / fog / clear colour for the map (classic: no fog, clear colour shows past the map edge).
func ambient() -> Dictionary:
	var cc: Array = _info.get("clear", [0, 0, 0])
	var clear := Color(float(cc[0]), float(cc[1]), float(cc[2]))
	return {
		"map": map_key, "spot": spot_key,
		"name_vn": _info.get("name_vn", ""), "name_en": _info.get("name_en", ""),
		"clear_color": clear,                       # raw client colour (MuGamma.raw_color() for gamma mode)
		"fog": false, "fog_color": clear,
		"terrain_light_dir_mu": Vector3(0.5, -0.5, 0.5),     # CreateTerrainLight (static, baked)
		"object_light_mu": Vector3(1.3, 0.0, 2.0),           # BMD::Transform HighLight vector
		"object_light_godot": Vector3(1.3, 2.0, 0.0),
		"spot_light": light_at(Vector3.ZERO),               # BodyLight of a character standing on the spot
		"shadow_alpha": 0.2 if map_key == "atlans" else 1.0, # Atlans draws character shadows at 0.2
	}


## Extra: the client's BodyLight for an object/character at p (RequestTerrainLight, static part).
func light_at(p: Vector3) -> Color:
	if _mu_root == null or _lgt.is_empty():
		return Color(1, 1, 1)
	var mu := _to_mu(p)
	var c := _light_mu(mu.x, mu.y)
	return Color(c.x, c.y, c.z)


# ================================================================================================= loading
static func _load_index() -> Array:
	if _maps_full.is_empty() and FileAccess.file_exists(DATA + "maps.json"):
		var js = JSON.parse_string(FileAccess.get_file_as_string(DATA + "maps.json"))
		if js is Dictionary:
			_maps_full = js.get("maps", [])
	return _maps_full


func _load_terrain() -> bool:
	var f := FileAccess.open(DATA + map_key + "/terrain.bin", FileAccess.READ)
	if f == null:
		push_error("MuTerrain: missing terrain.bin for " + map_key)
		return false
	var magic := f.get_buffer(4).get_string_from_ascii()
	var w := f.get_16()
	var hh := f.get_16()
	var raw_len := f.get_32()
	if magic != "MUT1" or w != 256 or hh != 256:
		push_error("MuTerrain: bad terrain.bin")
		return false
	var raw := f.get_buffer(f.get_length() - f.get_position()).decompress(raw_len, FileAccess.COMPRESSION_DEFLATE)
	var n := 65536
	_hgt.resize(n)
	var o := 0
	_hmin = 1e9
	_hmax = -1e9
	for i in n:
		var v := raw.decode_u16(o) * 0.5
		_hgt[i] = v
		_hmin = minf(_hmin, v)
		_hmax = maxf(_hmax, v)
		o += 2
	_lgt = raw.slice(n * 2, n * 5)
	_l1 = raw.slice(n * 5, n * 6)
	_l2 = raw.slice(n * 6, n * 7)
	_al = raw.slice(n * 7, n * 8)
	_att = raw.slice(n * 8, n * 9)
	return true


func _load_fx() -> void:
	if _fx_mub != null:
		return
	_fx_mub = Mub.open(DATA + "common/fx.mub")
	if _fx_mub == null:
		return
	var frames: Array[Image] = []
	var arr: Array = _fx_mub.js["textures"]
	for i in arr.size():
		var nm := String(arr[i]["name"])
		var t := _fx_mub.texture(i)
		_fx_tex[nm] = t
		if nm.begins_with("wt"):
			var img := t.get_image()
			img.convert(Image.FORMAT_RGBA8)
			if not img.has_mipmaps():
				img.generate_mipmaps()
			frames.append(img)
	if frames.size() > 0:
		_water_arr = Texture2DArray.new()
		_water_arr.create_from_images(frames)


# ================================================================================================= helpers
func _to_mu(p: Vector3) -> Vector3:
	return _mu_root.global_transform.affine_inverse() * p


func _height_mu(x: float, y: float) -> float:
	var fx := clampf(x / 100.0, 0.0, 254.999)
	var fy := clampf(y / 100.0, 0.0, 254.999)
	var xi := int(fx)
	var yi := int(fy)
	var xd := fx - xi
	var yd := fy - yi
	var i := yi * 256 + xi
	var left := lerpf(_hgt[i], _hgt[i + 256], yd)
	var right := lerpf(_hgt[i + 1], _hgt[i + 257], yd)
	return lerpf(left, right, xd)


func _vlight(i: int) -> Vector3:
	return Vector3(_lgt[i * 3], _lgt[i * 3 + 1], _lgt[i * 3 + 2]) / 255.0


## RequestTerrainLight (ZzzLodTerrain.cpp): bilinear over the cell corners.
func _light_mu(x: float, y: float) -> Vector3:
	var fx := x / 100.0
	var fy := y / 100.0
	var xi := int(floor(fx))
	var yi := int(floor(fy))
	if xi < 0 or yi < 0 or xi > 254 or yi > 254:
		return Vector3.ZERO
	var xd := fx - xi
	var yd := fy - yi
	var i := yi * 256 + xi
	var left := _vlight(i).lerp(_vlight(i + 256), yd)
	var right := _vlight(i + 1).lerp(_vlight(i + 257), yd)
	return left.lerp(right, xd)


func _segment_walkable(a: Vector3, b: Vector3) -> bool:
	var steps := int(ceil(a.distance_to(b) / 0.5))
	for s in range(1, steps):
		if not walkable(a.lerp(b, float(s) / steps)):
			return false
	return true


func _region_aabb_mu() -> AABB:
	return AABB(Vector3(_rx0 * 100.0 - 2000.0, _ry0 * 100.0 - 2000.0, _hmin - 2000.0),
			Vector3((_rx1 - _rx0) * 100.0 + 4000.0, (_ry1 - _ry0) * 100.0 + 4000.0, _hmax - _hmin + 6000.0))


static func _angle_basis(ax: float, ay: float, az: float) -> Basis:
	# AngleMatrix (ZzzMathLib.cpp:185-213): R = Rz(a2) * Ry(a1) * Rx(a0), degrees
	return Basis(Vector3(0, 0, 1), deg_to_rad(az)) * Basis(Vector3(0, 1, 0), deg_to_rad(ay)) \
			* Basis(Vector3(1, 0, 0), deg_to_rad(ax))


# ================================================================================================= terrain
func _build_terrain() -> void:
	var ex: Dictionary = _tiles_mub.js.get("extra", {})
	var tiles: Dictionary = ex.get("tiles", {})
	var world := int(_info.get("world", 0))
	# Texture2DArray of the used tiles (all resized to one size by the exporter) + UV repeat from the original size
	var imgs: Array[Image] = []
	var layer_of := {}
	var alpha_tile := {}
	var reps := []
	for k in tiles.keys():
		var e: Dictionary = tiles[k]
		var img := _tiles_mub.texture(int(e["tex"])).get_image()
		img.decompress()
		img.convert(Image.FORMAT_RGBA8)
		if imgs.size() > 0 and img.get_size() != imgs[0].get_size():
			img.resize(imgs[0].get_width(), imgs[0].get_height(), Image.INTERPOLATE_NEAREST)
		if not img.has_mipmaps():
			img.generate_mipmaps()
		layer_of[int(k)] = imgs.size()
		alpha_tile[int(k)] = bool(e.get("alpha_test", false))
		reps.append(Vector4(64.0 / float(e["w"]), 64.0 / float(e["h"]), 0, 0))
		imgs.append(img)
	while reps.size() < 32:
		reps.append(Vector4(0.25, 0.25, 0, 0))
	var tarr := Texture2DArray.new()
	tarr.create_from_images(imgs)
	var fallback: int = layer_of.get(0, 0)
	var caustics := bool(_info.get("fx", {}).get("caustics", false))
	var water_period := 40.0 if world == 9 else 20.0
	var wind_x := 50.0 if (world == 9 or world == 81) else 5.0

	var mat := ShaderMaterial.new()
	mat.shader = _terrain_shader
	mat.set_shader_parameter("tiles", tarr)
	mat.set_shader_parameter("tile_rep", reps)
	mat.set_shader_parameter("water_tex", _water_arr)
	mat.set_shader_parameter("water_period", water_period)
	mat.set_shader_parameter("wind_x", wind_x)
	_terrain_mats.append(mat)

	# grass materials (BITMAP_MAPGRASS + layer1), not in Atlans (ZzzLodTerrain.cpp:2650)
	var grass_mats := {}
	var grass_h := {}
	if world != 8:
		var gx: Dictionary = ex.get("grass", {})
		for k in gx.keys():
			var g: Dictionary = gx[k]
			var gm := ShaderMaterial.new()
			gm.shader = _grass_shader
			gm.set_shader_parameter("grass_tex", _tiles_mub.texture(int(g["tex"])))
			if world == 81:      # Karutan: g_fTerrainGrassWind1 = sin(WS1 + x*50) * 15, WS1 = (WT % 36000) * 0.008
				gm.set_shader_parameter("wind_x", 50.0)
				gm.set_shader_parameter("wind_scale", 15.0)
				gm.set_shader_parameter("wind_speed", 8.0)
			else:
				gm.set_shader_parameter("wind_x", wind_x)
			grass_mats[int(k)] = gm
			grass_h[int(k)] = float(g["h"]) * 2.0
			_terrain_mats.append(gm)

	var grass_row := PackedFloat32Array()      # TerrainGrassTexture[row] = (rand() % 4) / 4, chosen at load
	grass_row.resize(256)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242 + world
	for y in 256:
		grass_row[y] = float(rng.randi() % 4) / 4.0

	var cx := _rx0
	while cx < _rx1:
		var cy := _ry0
		while cy < _ry1:
			_build_chunk(cx, cy, mini(cx + CHUNK, _rx1), mini(cy + CHUNK, _ry1), mat, layer_of, alpha_tile, fallback,
					caustics, grass_mats, grass_h, grass_row)
			cy += CHUNK
		cx += CHUNK


func _vz(i: int) -> float:
	return SPECIAL_HEIGHT if (_att[i] & ATT_HEIGHT) else _hgt[i]


func _build_chunk(x0: int, y0: int, x1: int, y1: int, mat: Material, layer_of: Dictionary, alpha_tile: Dictionary,
		fallback: int, caustics: bool, grass_mats: Dictionary, grass_h: Dictionary, grass_row: PackedFloat32Array) -> void:
	var v := PackedVector3Array()
	var uv := PackedVector2Array()
	var col := PackedColorArray()
	var cu := PackedFloat32Array()
	var idx := PackedInt32Array()
	var g := {}        # grass layer -> {v, uv, uv2, col, cu, idx}
	for y in range(y0, y1):
		for x in range(x0, x1):
			var i1 := y * 256 + x
			if _att[i1] & ATT_NOGROUND:
				continue
			var ci := [i1, i1 + 1, i1 + 257, i1 + 256]
			var cp := [Vector2(x, y), Vector2(x + 1, y), Vector2(x + 1, y + 1), Vector2(x, y + 1)]
			var a0 := _al[ci[0]]
			var a1 := _al[ci[1]]
			var a2 := _al[ci[2]]
			var a3 := _al[ci[3]]
			var all_full := a0 >= 255 and a1 >= 255 and a2 >= 255 and a3 >= 255
			var any_alpha := a0 > 0 or a1 > 0 or a2 > 0 or a3 > 0
			var t1 := int(_l1[i1])
			var t2 := int(_l2[i1])
			var flags := 0
			var l1 := -1
			var l2 := -1
			if all_full and t2 != 255 and layer_of.has(t2):
				# RenderTerrainFace: all 4 corner alphas >= 1 -> layer 2 drawn alone, opaque, no water scroll
				l1 = layer_of[t2]
				if alpha_tile.get(t2, false):
					flags |= 16
			else:
				l1 = layer_of.get(t1, fallback)
				if t1 == 5:
					flags |= 2
				if alpha_tile.get(t1, false):
					flags |= 16
				if any_alpha and not (caustics and t2 == 5) and t2 != 255 and layer_of.has(t2):
					l2 = layer_of[t2]
					if t1 == 5 and t2 == 5:
						flags |= 4
					if alpha_tile.get(t2, false):
						flags |= 32
			if caustics and t2 == 5 and any_alpha:
				flags |= 8
			var base := v.size()
			for k in 4:
				var p: Vector2 = cp[k]
				var ii: int = ci[k]
				v.append(Vector3(p.x * 100.0, p.y * 100.0, _vz(ii)))
				uv.append(p)
				col.append(Color(_lgt[ii * 3] / 255.0, _lgt[ii * 3 + 1] / 255.0, _lgt[ii * 3 + 2] / 255.0, _al[ii] / 255.0))
				cu.append(l1)
				cu.append(l2)
				cu.append(flags)
				cu.append(0.0)
			idx.append_array([base, base + 1, base + 2, base, base + 2, base + 3])
			# grass billboard (TERRAIN_MAP_GRASS): pure layer 1 (no corner alpha), BITMAP_MAPGRASS + layer1 loaded
			if not any_alpha and grass_mats.has(t1):
				if not g.has(t1):
					g[t1] = {"v": PackedVector3Array(), "uv": PackedVector2Array(), "uv2": PackedVector2Array(),
						"col": PackedColorArray(), "cu": PackedFloat32Array(), "idx": PackedInt32Array()}
				var G: Dictionary = g[t1]
				var hg: float = grass_h[t1]
				var p0 := Vector3(x * 100.0, y * 100.0, _vz(ci[0]))
				var p2 := Vector3((x + 1) * 100.0, (y + 1) * 100.0, _vz(ci[2]))
				var su := x * 0.25 + grass_row[y]
				var gb: int = G["v"].size()
				G["v"].append_array([p0 + Vector3(-50, 0, hg), p2 + Vector3(-50, 0, hg), p2, p0])
				G["uv"].append_array([Vector2(su, 0), Vector2(su + 0.25, 0), Vector2(su + 0.25, 1), Vector2(su, 1)])
				# colours as the client: corners TerrainIndex1..4 in that order (x,y) (x+1,y) (x+1,y+1) (x,y+1)
				for k in 4:
					var ii2: int = ci[k]
					G["col"].append(Color(_lgt[ii2 * 3] / 255.0, _lgt[ii2 * 3 + 1] / 255.0, _lgt[ii2 * 3 + 2] / 255.0, 1.0))
					G["uv2"].append(cp[k])
				G["cu"].append_array([x, 1, 0, 0, x + 1, 1, 0, 0, x + 1, 0, 0, 0, x, 0, 0, 0])
				G["idx"].append_array([gb, gb + 1, gb + 2, gb, gb + 2, gb + 3])
	if v.is_empty():
		return
	var fmt := Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_COLOR] = col
	arr[Mesh.ARRAY_CUSTOM0] = cu
	arr[Mesh.ARRAY_INDEX] = idx
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, fmt)
	am.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.name = "T_%d_%d" % [x0, y0]
	mi.mesh = am
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mu_root.add_child(mi)
	if g.is_empty():
		return
	var gm := ArrayMesh.new()
	for t in g.keys():
		var G: Dictionary = g[t]
		var ga := []
		ga.resize(Mesh.ARRAY_MAX)
		ga[Mesh.ARRAY_VERTEX] = G["v"]
		ga[Mesh.ARRAY_TEX_UV] = G["uv"]
		ga[Mesh.ARRAY_TEX_UV2] = G["uv2"]
		ga[Mesh.ARRAY_COLOR] = G["col"]
		ga[Mesh.ARRAY_CUSTOM0] = G["cu"]
		ga[Mesh.ARRAY_INDEX] = G["idx"]
		gm.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, ga, [], {}, fmt)
		gm.surface_set_material(gm.get_surface_count() - 1, grass_mats[t])
	var gi := MeshInstance3D.new()
	gi.name = "G_%d_%d" % [x0, y0]
	gi.mesh = gm
	gi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gi.extra_cull_margin = 0.5
	_mu_root.add_child(gi)


# ================================================================================================= dynamic lights
## light: {pos: Vector2 (MU tiles), range, mode 0 rand / 1 sin, col: Vector3, par: Vector4}
func _add_light(mu_pos: Vector3, col: Array, rng_tiles: float, mode: Array, phase := 0.0) -> void:
	var m := 0.0
	var par := Vector4(float(mode[1]), float(mode[2]), 0, 0)
	if String(mode[0]) == "sin":
		m = 1.0
		par = Vector4(float(mode[1]), float(mode[2]), float(mode[3]), phase)
	_lights.append({"pos": Vector2(mu_pos.x / 100.0, mu_pos.y / 100.0), "range": rng_tiles, "mode": m,
		"col": Vector3(float(col[0]), float(col[1]), float(col[2])), "par": par})


func _light_mean(l: Dictionary) -> float:
	var p: Vector4 = l["par"]
	return p.z if l["mode"] > 0.5 else (p.x + p.y) * 0.5


## Mean dynamic light at a MU point (added to object BodyLight, which the client samples per frame) *
func _dyn_light_mean(x: float, y: float) -> Vector3:
	var acc := Vector3.ZERO
	var tp := Vector2(x / 100.0, y / 100.0)
	for l in _lights:
		var lf: float = (l["range"] - tp.distance_to(l["pos"])) / l["range"]
		if lf > 0.0:
			acc += l["col"] * _light_mean(l) * lf
	return acc


func _apply_lights() -> void:
	var c := Vector2(_spot_tile)
	_lights.sort_custom(func(a, b): return c.distance_squared_to(a["pos"]) < c.distance_squared_to(b["pos"]))
	var n := mini(_lights.size(), MAX_LIGHTS)
	var lp := []
	var lc := []
	var lq := []
	for i in MAX_LIGHTS:
		if i < n:
			var l: Dictionary = _lights[i]
			lp.append(Vector4(l["pos"].x, l["pos"].y, l["range"], l["mode"]))
			lc.append(Vector4(l["col"].x, l["col"].y, l["col"].z, float(i) * 1.618 + 0.5))
			lq.append(l["par"])
		else:
			lp.append(Vector4(0, 0, 1, 0))
			lc.append(Vector4.ZERO)
			lq.append(Vector4.ZERO)
	for m in _terrain_mats:
		m.set_shader_parameter("light_count", n)
		m.set_shader_parameter("light_pos", lp)
		m.set_shader_parameter("light_col", lc)
		m.set_shader_parameter("light_par", lq)


# ================================================================================================= objects
func _build_objects() -> void:
	var path := DATA + map_key + "/objects.json"
	if not FileAccess.file_exists(path):
		return
	var js = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (js is Dictionary):
		return
	var models: Dictionary = js["models"]
	var by_type := {}
	var margin := 6
	for row in js["objects"]:
		var t := int(row[0])
		var ent: Dictionary = models.get(str(t), {})
		var rule: Dictionary = ent.get("rule", {})
		var tx := float(row[1]) / 100.0
		var ty := float(row[2]) / 100.0
		if not rule.get("always", false) and (tx < _rx0 - margin or ty < _ry0 - margin or tx > _rx1 + margin or ty > _ry1 + margin):
			continue
		if not by_type.has(t):
			by_type[t] = []
		by_type[t].append(row)
	# pass 1: emitters (fires, dynamic terrain lights) -> needed by BodyLight and the terrain
	var fires := []
	for t in by_type.keys():
		var rule: Dictionary = models[str(t)].get("rule", {})
		for row in by_type[t]:
			var pos := Vector3(row[1], row[2], row[3])
			var rb := _angle_basis(row[4], row[5], row[6])
			if rule.has("tlight"):
				var tl: Dictionary = rule["tlight"]
				var md: Array = tl["mode"]
				var ph := 0.0
				if String(md[0]) == "sin" and md.size() > 4:
					ph = float(row[6]) * float(md[4])
				_add_light(pos, tl["color"], float(tl["range"]), md, ph)
			for off in rule.get("fire", []):
				var fp: Vector3 = pos + rb * Vector3(off[0], off[1], off[2])
				fires.append(fp)
				# CreateFire(0): AddTerrainLight((L, 0.6L, 0.4L), range 4), L = rand[0.6, 1.1)
				_add_light(fp, [1.0, 0.6, 0.4], 4.0, ["rand", 0.6, 1.1])
	# pass 2: models
	for t in by_type.keys():
		var ent: Dictionary = models[str(t)]
		var rule: Dictionary = ent.get("rule", {})
		var rows: Array = by_type[t]
		if rule.get("sprites") != null and rule.get("sprites", []).size() > 0:
			_build_sprites(ent, rule, rows)
		if rule.get("hidden", false) or not ent.has("mub"):
			continue
		_build_model(t, ent, rule, rows)
	if fires.size() > 0 and _fx_tex.has("fire"):
		_build_fires(fires)


func _model(rel: String) -> Dictionary:
	var path := DATA + map_key + "/" + rel
	if _model_cache.has(path):
		return _model_cache[path]
	var m := Mub.open(path)
	var d := {"mub": m, "meshes": [], "bone_tex": null}
	if m == null:
		_model_cache[path] = d
		return d
	var animated := m.js.has("actions") and m.has_action(0) and int(m.action(0)["keys"]) > 1
	if animated:
		d["bone_tex"] = _bone_texture(m)
	var mi := 0
	for e in m.js["meshes"]:
		var n := int(e["n"])
		var fp := m.geo.slice(int(e["pos"]), int(e["pos"]) + n * 12).to_float32_array()
		var fn := m.geo.slice(int(e["nrm"]), int(e["nrm"]) + n * 12).to_float32_array()
		var fu := m.geo.slice(int(e["uv"]), int(e["uv"]) + n * 8).to_float32_array()
		var ix := m.geo.slice(int(e["idx"]), int(e["idx"]) + int(e["ni"]) * 4).to_int32_array()
		var vv := PackedVector3Array()
		var nn := PackedVector3Array()
		var uu := PackedVector2Array()
		var bb := PackedVector2Array()
		vv.resize(n)
		nn.resize(n)
		uu.resize(n)
		var bi := PackedInt32Array()
		if animated and e.has("bone"):
			bi = m.geo.slice(int(e["bone"]), int(e["bone"]) + n * 4).to_int32_array()
			bb.resize(n)
		for i in n:
			vv[i] = Vector3(fp[i * 3], fp[i * 3 + 1], fp[i * 3 + 2])
			nn[i] = Vector3(fn[i * 3], fn[i * 3 + 1], fn[i * 3 + 2])
			uu[i] = Vector2(fu[i * 2], fu[i * 2 + 1])
			if not bi.is_empty():
				bb[i] = Vector2(bi[i], 0)
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = vv
		arr[Mesh.ARRAY_NORMAL] = nn
		arr[Mesh.ARRAY_TEX_UV] = uu
		if not bb.is_empty():
			arr[Mesh.ARRAY_TEX_UV2] = bb
		arr[Mesh.ARRAY_INDEX] = ix
		d["meshes"].append({"arr": arr, "blend": String(e["blend"]), "tex": m.texture(int(e["tex"])),
			"texname": String(e.get("texname", "")), "index": int(e.get("index", mi)), "script": e.get("script", {})})
		mi += 1
	_model_cache[path] = d
	return d


## Model-space bone matrices for every key of action 0 (parent chain composed), 3 RGBAF texels per bone.
static func _bone_texture(m: Mub) -> ImageTexture:
	var a := m.action(0)
	var nb := m.bone_count()
	var nk := int(a["keys"])
	var bones: Array = m.js["bones"]
	var img := Image.create(nb * 3, nk, false, Image.FORMAT_RGBAF)
	for k in nk:
		var glob: Array[Transform3D] = []
		for b in nb:
			var t := Transform3D(Basis(a["rot"][k * nb + b]), a["pos"][k * nb + b])
			var p := int(bones[b]["parent"])
			if p >= 0 and p < b:
				t = glob[p] * t
			glob.append(t)
			for r in 3:
				img.set_pixel(b * 3 + r, k, Color(t.basis.x[r], t.basis.y[r], t.basis.z[r], t.origin[r]))
	return ImageTexture.create_from_image(img)


static func _light_expr(e) -> Array:
	# -> [mode, Vector4 expr, phase_k]
	if e is Array:
		match String(e[0]):
			"flicker":
				return [1.0, Vector4(float(e[1]), float(e[2]), 0, 0), 0.0]
			"sin":
				return [2.0, Vector4(float(e[1]), float(e[2]), float(e[3]), 0), float(e[4]) if e.size() > 4 else 0.0]
	return [0.0, Vector4(float(e), 0, 0, 0), 0.0]


func _anim_params(mat: ShaderMaterial, md: Dictionary, ent: Dictionary) -> void:
	var on: bool = md["bone_tex"] != null and bool(ent.get("anim", false))
	mat.set_shader_parameter("animated", on)
	if on:
		mat.set_shader_parameter("bone_tex", md["bone_tex"])
		mat.set_shader_parameter("keys", int(ent["keys"]))
		mat.set_shader_parameter("loop_keys", float(ent["loop_keys"]))


func _add_mat(tex: Texture2D, expr, scroll: Vector2, md: Dictionary, ent: Dictionary, water: bool) -> ShaderMaterial:
	var a := ShaderMaterial.new()
	a.shader = _obj_add_shader
	a.set_shader_parameter("tex", tex)
	var le := _light_expr(expr)
	a.set_shader_parameter("light_mode", le[0])
	a.set_shader_parameter("light_expr", le[1])
	a.set_shader_parameter("light_phase_k", le[2])
	a.set_shader_parameter("uv_scroll", scroll)
	a.set_shader_parameter("use_water", water)
	a.set_shader_parameter("water_tex", _water_arr)
	a.render_priority = 1
	_anim_params(a, md, ent)
	return a


static func _vec2(d: Dictionary, key: String, mi: int) -> Vector2:
	if d.has(str(mi)):
		var s: Array = d[str(mi)]
		return Vector2(float(s[0]), float(s[1]))
	return Vector2.ZERO


func _build_model(t: int, ent: Dictionary, rule: Dictionary, rows: Array) -> void:
	var md := _model(String(ent["mub"]))
	if md["mub"] == null:
		return
	var add: Dictionary = rule.get("add", {})
	var add2: Dictionary = rule.get("add2", {})
	var stream: Dictionary = rule.get("stream", {})
	var scroll: Dictionary = rule.get("scroll", {})
	var scroll_all: Array = rule.get("scroll_all", [])
	var hide_mesh := int(rule.get("hide_mesh", -99))
	var alpha := float(rule.get("alpha", 1.0))
	var flat := float(rule.get("flat", 0.0))
	var am := ArrayMesh.new()
	for mesh in md["meshes"]:
		var mi: int = mesh["index"]
		if mi == hide_mesh:
			continue
		var water := String(mesh["texname"]).to_lower().begins_with("wt") and map_key == "atlans"
		var m: ShaderMaterial
		var scr: Dictionary = mesh["script"]
		if mesh["blend"] == "add":
			# BlendMesh (or a texture-script bright mesh, which uses the object's BlendMeshLight too)
			var expr = add.get(str(mi), add.get("all", add.values()[0] if add.size() > 0 else 1.0))
			m = _add_mat(mesh["tex"], expr, _vec2(scroll, "", mi), md, ent, water)
		else:
			m = ShaderMaterial.new()
			m.shader = _obj_fade_shader if alpha < 0.99 else _obj_shader
			m.set_shader_parameter("tex", mesh["tex"])
			m.set_shader_parameter("alpha_mask", mesh["blend"] == "mask")
			var is_stream := stream.has(str(mi)) or scr.has("stream")
			m.set_shader_parameter("lit", not is_stream)
			m.set_shader_parameter("flat_lum", flat)
			var sc := _vec2(stream, "", mi) if is_stream else _vec2(scroll, "", mi)
			if scroll_all.size() == 2:
				sc = Vector2(float(scroll_all[0]), float(scroll_all[1]))
			m.set_shader_parameter("uv_scroll", sc)
			m.set_shader_parameter("use_water", water)
			m.set_shader_parameter("water_tex", _water_arr)
			_anim_params(m, md, ent)
			if add2.has(str(mi)):     # extra RENDER_BRIGHT pass of the same mesh
				m.next_pass = _add_mat(mesh["tex"], add2[str(mi)], _vec2(stream, "", mi), md, ent, water)
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, mesh["arr"])
		am.surface_set_material(am.get_surface_count() - 1, m)
	if am.get_surface_count() == 0:
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = am
	mm.instance_count = rows.size()
	var light_add := Vector3.ZERO
	if rule.has("light"):
		var la: Array = rule["light"]
		light_add = Vector3(la[0], la[1], la[2])
	var kps := float(ent.get("kps", 4.0))
	var vel_k := float(ent.get("vel_k", 0.0))
	for i in rows.size():
		var row: Array = rows[i]
		var s := float(row[7])
		var xf := Transform3D(_angle_basis(row[4], row[5], row[6]) * Basis.from_scale(Vector3.ONE * s),
				Vector3(row[1], row[2], row[3]))
		mm.set_instance_transform(i, xf)
		var body := _light_mu(row[1], row[2]) + _dyn_light_mean(row[1], row[2]) + light_add
		mm.set_instance_color(i, Color(body.x, body.y, body.z, 1.0))
		var k := kps
		if vel_k > 0.0 and absf(s) > 0.001:       # Tree01/02: Velocity = 0.4 / Scale
			k = vel_k / absf(s) * 25.0
		mm.set_instance_custom_data(i, Color(k, float(row[6]), alpha, 0.0))
	mm.custom_aabb = _region_aabb_mu()
	var node := MultiMeshInstance3D.new()
	node.name = "O%d" % t
	node.multimesh = mm
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mu_root.add_child(node)


func _build_sprites(ent: Dictionary, rule: Dictionary, rows: Array) -> void:
	var md: Dictionary = {}
	var rest: Array = ent.get("bone_pos", [])
	if ent.has("mub"):
		md = _model(String(ent["mub"]))
		if md.get("mub") != null:
			rest = md["mub"].js.get("extra", {}).get("bone_pos", [])
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	for sd in rule["sprites"]:
		var texname := String(sd.get("tex", "flare"))
		var tex: Texture2D = _fx_tex.get(texname, _fx_tex.get("flare"))
		if tex == null:
			continue
		var bone := int(sd.get("bone", -1))
		var m := ShaderMaterial.new()
		m.shader = _sprite_shader
		m.set_shader_parameter("tex", tex)
		m.set_shader_parameter("bone", bone)
		var off: Array = sd.get("off", [0, 0, 0])
		m.set_shader_parameter("offset", Vector3(off[0], off[1], off[2]))
		var rp := Vector3.ZERO
		if bone >= 0 and bone < rest.size():
			rp = Vector3(rest[bone][0], rest[bone][1], rest[bone][2])
		m.set_shader_parameter("rest_pos", rp)
		m.set_shader_parameter("size_mu", tex.get_width() * float(sd.get("scale", 1.0)))
		m.set_shader_parameter("obj_scale", bool(sd.get("obj_scale", false)))
		var c: Array = sd.get("color", [1, 1, 1])
		m.set_shader_parameter("color", Vector3(c[0], c[1], c[2]))
		var fl: Array = sd.get("flick", [1, 1])
		m.set_shader_parameter("flick", Vector2(fl[0], fl[1]))
		m.set_shader_parameter("kps", float(ent.get("kps", 4.0)))
		if not md.is_empty() and md.get("bone_tex") != null and bool(ent.get("anim", false)):
			_anim_params(m, md, ent)
		else:
			m.set_shader_parameter("animated", false)
		m.render_priority = 2
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = quad
		mm.instance_count = rows.size()
		for i in rows.size():
			var row: Array = rows[i]
			var s := float(row[7])
			mm.set_instance_transform(i, Transform3D(_angle_basis(row[4], row[5], row[6]) * Basis.from_scale(Vector3.ONE * s),
					Vector3(row[1], row[2], row[3])))
		mm.custom_aabb = _region_aabb_mu()
		var node := MultiMeshInstance3D.new()
		node.multimesh = mm
		node.material_override = m
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_mu_root.add_child(node)


func _particles(tex: Texture2D, kind: int, origins: Array, slots: int, period: float, extra := {}) -> MultiMeshInstance3D:
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	var m := ShaderMaterial.new()
	m.shader = _particle_shader
	m.set_shader_parameter("tex", tex)
	m.set_shader_parameter("kind", kind)
	m.set_shader_parameter("period_ticks", period)
	for k in extra.keys():
		m.set_shader_parameter(k, extra[k])
	m.render_priority = 3
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = quad
	mm.instance_count = origins.size() * slots
	var i := 0
	for e in origins.size():
		for s in slots:
			mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, origins[e]))
			mm.set_instance_custom_data(i, Color(s, e * 1.37 + 0.11, slots, 0))
			i += 1
	mm.custom_aabb = _region_aabb_mu()
	var node := MultiMeshInstance3D.new()
	node.multimesh = mm
	node.material_override = m
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mu_root.add_child(node)
	return node


func _build_fires(fires: Array) -> void:
	_particles(_fx_tex["fire"], 0, fires, 24, 24.0).name = "Fires"


# ================================================================================================= ambient
func _build_ambient() -> void:
	var fx: Dictionary = _info.get("fx", {})
	var lv := "" if fx.get("leaves") == null else str(fx.get("leaves"))
	var leaves: Dictionary = _tiles_mub.js.get("extra", {}).get("leaves", {})
	var hero := _spot_mu
	if lv != "" and leaves.has("leaf1"):
		var t1 := _tiles_mub.texture(int(leaves["leaf1"]))
		var box_min := Vector3(-800, -500, 50)
		var box_size := Vector3(1600, 1400, 300)
		match lv:
			"leaf_alpha":     # Lorencia / Noria: World leaf01.tga, AlphaTest plane, 80 slots (ZzzEffectFireLeave.cpp)
				_particles(t1, 1, [hero], 80, 60.0 if map_key == "lorencia" else 150.0,
						{"alpha_test": true, "box_min": box_min, "box_size": box_size}).name = "Leaves"
			"leaf_add":       # Atlans: World8 leaf01.jpg, Blend::Glow
				_particles(t1, 3, [hero], 80, 150.0, {"box_min": box_min, "box_size": box_size}).name = "Motes"
			"snow":           # Devias: leaf01 (Scale 5) 90 % + leaf02 (Scale 10), falling, additive
				_particles(t1, 2, [hero], 80, 60.0, {"box_min": Vector3(-800, -500, 200),
						"box_size": Vector3(1600, 1400, 200)}).name = "Snow"
	if map_key == "atlans" and _fx_tex.has("bubble"):
		var bub := []
		var js = JSON.parse_string(FileAccess.get_file_as_string(DATA + map_key + "/objects.json"))
		for row in js["objects"]:
			if int(row[0]) == 22:
				var tx := float(row[1]) / 100.0
				var ty := float(row[2]) / 100.0
				if tx >= _rx0 and ty >= _ry0 and tx < _rx1 and ty < _ry1:
					bub.append(Vector3(row[1], row[2], row[3]))
		if bub.size() > 0:
			_particles(_fx_tex["bubble"], 4, bub, 12, 40.0).name = "Bubbles"
	var script := load("res://scripts/mu_terrain_fx.gd")
	if script != null:
		_fx = script.new()
		_fx.name = "Creatures"
		_mu_root.add_child(_fx)
		_fx.call("setup", self, fx)


## For mu_terrain_fx.gd: MU-space helpers
func mu_height(x: float, y: float) -> float:
	return _height_mu(x, y)


func mu_light(x: float, y: float) -> Vector3:
	return _light_mu(x, y)


func mu_spot() -> Vector3:
	return _spot_mu


func mu_tile_layer1(x: int, y: int) -> int:
	if x < 0 or y < 0 or x > 255 or y > 255:
		return -1
	return _l1[y * 256 + x]


func mu_tile_att(x: int, y: int) -> int:
	if x < 0 or y < 0 or x > 255 or y > 255:
		return 0xFF
	return _att[y * 256 + x]


func mu_fx_texture(name: String) -> Texture2D:
	return _fx_tex.get(name)


func mu_water_frames() -> Texture2DArray:
	return _water_arr


func mu_region_aabb() -> AABB:
	return _region_aabb_mu()


func mu_bone_texture(m: Mub) -> ImageTexture:
	return _bone_texture(m)
