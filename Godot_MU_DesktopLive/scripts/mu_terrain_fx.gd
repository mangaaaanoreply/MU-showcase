extends Node3D
## Ambient creatures of a MU map (GOBoid.cpp Boids / Fishs; numbers in _analysis/terrain/notes_objects.md
## "Ambient creatures"), simulated at the client's 25 ticks per second around the spot (the client's hero position).
## Created by MuTerrain under its MU-space root; everything here is in MU units (x, y, z-up).
##   butterfly (Noria)  5 boids, 7.5 u/tick, terrain+50..300, 1/32 heading change, cyan flare sprite, unlit (Light 1)
##   bird (Lorencia)    5 boids, 25 u/tick, absolute z 200..600, flocking *, lit (terrain + 0.5)
##   atlans_fish        40 boids Fish02/03, Velocity 0.25/0.3 * rand[8,23] (bursts rand[32,63]), flocking, unlit
##   + Atlans floor fish 10 Fishs Fish04/05 snapped to the floor
##   lorencia fish      3 Fishs Fish01 on water tiles, alpha 0.2/0.3
##   bug (Aida 3, Tarkan 10) Fishs Bug02 running on the ground, Velocity 2.5/Scale * rand[6,9]
## Flocking is simplified (turn toward the neighbours' mean heading by <= Gravity deg/tick, 400-unit radius) *.

const TPS := 25.0
const COMMON := "res://data/maps/common/"

var terrain                      # MuTerrain
var kinds: Array = []            # {name, mm, agents, ...}
var _acc := 0.0
var _rng := RandomNumberGenerator.new()

var _obj_shader: Shader = preload("res://shaders/mu_terrain_obj.gdshader")
var _obj_fade_shader: Shader = preload("res://shaders/mu_terrain_obj_fade.gdshader")
var _sprite_shader: Shader = preload("res://shaders/mu_terrain_sprite.gdshader")


func setup(t, fx: Dictionary) -> void:
	terrain = t
	_rng.seed = 77
	match _s(fx.get("boids")):
		"butterfly":
			_add_kind("butterfly", ["butterfly"], 5, {"speed": 7.5, "light": 1.0, "flare": true, "kps": 25.0, "scale": 0.8})
		"bird":
			_add_kind("bird", ["bird"], 5, {"speed": 25.0, "light": -1.0, "kps": 25.0, "scale": 0.8, "flock": 13.0})
		"atlans_fish":
			if terrain.mu_spot().y / 100.0 < 128.0:
				_add_kind("fish", ["fish_a2", "fish_a3"], 40, {"speed": 4.5, "light": 1.0, "kps": 25.0, "scale": 0.8,
					"flock": 15.0, "burst": true, "zmin": 150.0, "zmax": 350.0})
	match _s(fx.get("fish")):
		"lorencia":
			_add_kind("water_fish", ["fish_lorencia"], 3, {"speed": 8.0, "light": 0.5, "kps": 12.5, "scale": 0.55,
				"ground": true, "water": true, "alpha": 0.25})
		"bug":
			var n := 10 if terrain.map_key == "tarkan" else 3
			_add_kind("bug", ["bug"], n, {"speed": 17.0, "light": 0.5, "kps": 30.0, "scale": 0.95, "ground": true,
				"life": 100})
	if terrain.map_key == "atlans":
		_add_kind("floor_fish", ["fish_a4", "fish_a5"], 10, {"speed": 8.0, "light": 0.5, "kps": 14.0, "scale": 0.85,
			"ground": true, "zoff": 60.0})


static func _s(v) -> String:
	return "" if v == null else str(v)


func _mesh_from(m: Mub, bone_tex: Texture2D, alpha: float, mat_list: Array) -> ArrayMesh:
	var am := ArrayMesh.new()
	for e in m.js["meshes"]:
		var n := int(e["n"])
		var fp := m.geo.slice(int(e["pos"]), int(e["pos"]) + n * 12).to_float32_array()
		var fn := m.geo.slice(int(e["nrm"]), int(e["nrm"]) + n * 12).to_float32_array()
		var fu := m.geo.slice(int(e["uv"]), int(e["uv"]) + n * 8).to_float32_array()
		var ix := m.geo.slice(int(e["idx"]), int(e["idx"]) + int(e["ni"]) * 4).to_int32_array()
		var bi := m.geo.slice(int(e["bone"]), int(e["bone"]) + n * 4).to_int32_array() if e.has("bone") else PackedInt32Array()
		var vv := PackedVector3Array()
		var nn := PackedVector3Array()
		var uu := PackedVector2Array()
		var bb := PackedVector2Array()
		vv.resize(n)
		nn.resize(n)
		uu.resize(n)
		bb.resize(n)
		for i in n:
			vv[i] = Vector3(fp[i * 3], fp[i * 3 + 1], fp[i * 3 + 2])
			nn[i] = Vector3(fn[i * 3], fn[i * 3 + 1], fn[i * 3 + 2])
			uu[i] = Vector2(fu[i * 2], fu[i * 2 + 1])
			bb[i] = Vector2(bi[i] if not bi.is_empty() else 0, 0)
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = vv
		arr[Mesh.ARRAY_NORMAL] = nn
		arr[Mesh.ARRAY_TEX_UV] = uu
		arr[Mesh.ARRAY_TEX_UV2] = bb
		arr[Mesh.ARRAY_INDEX] = ix
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		var mat := ShaderMaterial.new()
		mat.shader = _obj_fade_shader if alpha < 0.99 else _obj_shader
		mat.set_shader_parameter("tex", m.texture(int(e["tex"])))
		mat.set_shader_parameter("alpha_mask", String(e["blend"]) == "mask")
		var act := m.action(0)
		var on := bone_tex != null
		mat.set_shader_parameter("animated", on)
		if on:
			mat.set_shader_parameter("bone_tex", bone_tex)
			mat.set_shader_parameter("keys", int(act["keys"]))
			var lock := int(m.js["actions"]["0"].get("lock", 0)) == 1
			mat.set_shader_parameter("loop_keys", float(int(act["keys"]) - (1 if lock else 0)))
		am.surface_set_material(am.get_surface_count() - 1, mat)
		mat_list.append(mat)
	return am


func _add_kind(nm: String, files: Array, count: int, p: Dictionary) -> void:
	for fi in files.size():
		var path := COMMON + String(files[fi]) + ".mub"
		if not FileAccess.file_exists(path):
			continue
		var m := Mub.open(path)
		var bt: Texture2D = null
		if m.has_action(0) and int(m.action(0)["keys"]) > 1:
			bt = terrain.mu_bone_texture(m)
		var mats := []
		var n := int(ceil(float(count) / files.size()))
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.use_custom_data = true
		mm.mesh = _mesh_from(m, bt, float(p.get("alpha", 1.0)), mats)
		mm.instance_count = n
		mm.custom_aabb = terrain.mu_region_aabb()
		var node := MultiMeshInstance3D.new()
		node.name = nm + str(fi)
		node.multimesh = mm
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(node)
		var k := {"name": nm, "mm": mm, "p": p, "agents": [], "flare": null}
		if bool(p.get("flare", false)) and terrain.mu_fx_texture("flare") != null:
			var fm := MultiMesh.new()
			fm.transform_format = MultiMesh.TRANSFORM_3D
			var q := QuadMesh.new()
			q.size = Vector2.ONE
			fm.mesh = q
			fm.instance_count = n
			fm.custom_aabb = terrain.mu_region_aabb()
			var sm := ShaderMaterial.new()
			sm.shader = _sprite_shader
			sm.set_shader_parameter("tex", terrain.mu_fx_texture("flare"))
			sm.set_shader_parameter("size_mu", 64.0)
			sm.set_shader_parameter("color", Vector3(0.2, 0.4, 0.4))     # (0.2L, 0.4L, 0.4L), L = rand[0.64, 0.95]
			sm.set_shader_parameter("flick", Vector2(0.64, 0.95))
			sm.set_shader_parameter("animated", false)
			sm.render_priority = 2
			var fn := MultiMeshInstance3D.new()
			fn.multimesh = fm
			fn.material_override = sm
			add_child(fn)
			k["flare"] = fm
		for i in n:
			k["agents"].append(_spawn(p))
		kinds.append(k)


func _ground(x: float, y: float) -> float:
	return terrain.mu_height(x, y)


func _allowed(p: Dictionary, x: float, y: float) -> bool:
	var tx := int(floor(x / 100.0))
	var ty := int(floor(y / 100.0))
	if bool(p.get("water", false)):
		return terrain.mu_tile_layer1(tx, ty) == 5
	var a: int = terrain.mu_tile_att(tx, ty)
	return a == 0 or a == 2 or a == 1


func _spawn(p: Dictionary) -> Dictionary:
	var hero: Vector3 = terrain.mu_spot()
	var pos := hero
	var ok := false
	for i in 24:
		pos = hero + Vector3(_rng.randf_range(-512, 511), _rng.randf_range(-512, 511), 0)
		if not bool(p.get("ground", false)) or _allowed(p, pos.x, pos.y):
			ok = true
			break
	var g := _ground(pos.x, pos.y)
	if bool(p.get("ground", false)):
		pos.z = g + float(p.get("zoff", 0.0))
	elif p.has("zmin"):
		pos.z = g + _rng.randf_range(p["zmin"], p["zmax"])
	else:
		pos.z = g + _rng.randf_range(150.0, 350.0)
	return {"pos": pos, "head": _rng.randf() * 360.0, "dz": 0.0, "alive": ok, "timer": _rng.randf() * 10.0,
		"life": int(p.get("life", 1000000)), "vel": _rng.randf_range(0.25, 0.3), "exits": 0}


func _tick_agent(a: Dictionary, p: Dictionary, k: Dictionary) -> void:
	var hero: Vector3 = terrain.mu_spot()
	if not a["alive"]:
		if _rng.randi() % 32 == 0:
			var na := _spawn(p)
			a.merge(na, true)
		return
	var pos: Vector3 = a["pos"]
	var nm := String(k["name"])
	var speed := float(p["speed"])
	if nm == "butterfly":
		if _rng.randi() % 32 == 0:
			a["head"] = _rng.randf() * 360.0
			a["dz"] = _rng.randf_range(-7.0, 7.0)
		a["dz"] += _rng.randf_range(-1.4, 1.4)
		var g := _ground(pos.x, pos.y)
		if pos.z < g + 50.0:
			a["dz"] = a["dz"] * 0.8 + 1.0
		if pos.z > g + 300.0:
			a["dz"] = a["dz"] * 0.8 - 1.0
		pos.z += a["dz"] + _rng.randf_range(-2.1, 2.1)
	elif nm == "bird":
		pos.z += _rng.randf_range(-8.0, 7.0)
		if pos.z < 200.0:
			a["dz"] = 10.0
		elif pos.z > 600.0:
			a["dz"] = -10.0
		pos.z += float(a["dz"]) * 0.2
		pos.z = maxf(pos.z, _ground(pos.x, pos.y) + 100.0)
		if _rng.randi() % 64 == 0:
			a["head"] += _rng.randf_range(-40.0, 40.0)
	elif nm == "fish":
		a["timer"] = fmod(float(a["timer"]) + 0.1, 10.0)
		speed = float(a["vel"]) * (_rng.randf_range(8.0, 23.0) if a["timer"] < 5.0 else _rng.randf_range(32.0, 63.0))
		var g2 := _ground(pos.x, pos.y)
		pos.z = clampf(pos.z + _rng.randf_range(-2.0, 2.0), g2 + float(p["zmin"]), g2 + float(p["zmax"]))
	else:
		speed = float(p["speed"]) * _rng.randf_range(0.8, 1.2)
	if p.has("flock"):
		_flock(a, k, float(p["flock"]))
	var h := deg_to_rad(float(a["head"]))
	var np := pos + Vector3(cos(h), sin(h), 0.0) * speed
	if bool(p.get("ground", false)):
		if not _allowed(p, np.x, np.y):
			a["head"] = float(a["head"]) + 180.0        # turn back; the second consecutive exit kills it
			a["exits"] = int(a["exits"]) + 1
			if int(a["exits"]) >= 2:
				a["alive"] = false
			np = pos
		else:
			a["exits"] = 0
		np.z = _ground(np.x, np.y) + float(p.get("zoff", 0.0))
	a["pos"] = np
	a["life"] = int(a["life"]) - 1
	var far := Vector2(np.x - hero.x, np.y - hero.y).length() > 1500.0
	if far or int(a["life"]) <= 0 or (_rng.randi() % 512 == 0 and nm != "fish"):
		a["alive"] = false


func _flock(a: Dictionary, k: Dictionary, max_turn: float) -> void:
	var pos: Vector3 = a["pos"]
	var sx := 0.0
	var sy := 0.0
	var n := 0
	for b in k["agents"]:
		if b == a or not b["alive"]:
			continue
		var d := Vector2(b["pos"].x - pos.x, b["pos"].y - pos.y)
		if d.length() < 400.0:
			var hb := deg_to_rad(float(b["head"]))
			sx += cos(hb)
			sy += sin(hb)
			if d.length() < 80.0:
				sx -= d.x / 80.0
				sy -= d.y / 80.0
			n += 1
	if n == 0:
		return
	var target := rad_to_deg(atan2(sy, sx))
	var diff := wrapf(target - float(a["head"]), -180.0, 180.0)
	a["head"] = float(a["head"]) + clampf(diff, -max_turn, max_turn) * 0.2


func _process(delta: float) -> void:
	if terrain == null:
		return
	_acc += delta
	var ticks := 0
	while _acc >= 1.0 / TPS and ticks < 5:
		_acc -= 1.0 / TPS
		ticks += 1
		for k in kinds:
			for a in k["agents"]:
				_tick_agent(a, k["p"], k)
	if ticks == 0:
		return
	for k in kinds:
		var mm: MultiMesh = k["mm"]
		var p: Dictionary = k["p"]
		var fm: MultiMesh = k["flare"]
		var i := 0
		for a in k["agents"]:
			var s := float(p.get("scale", 0.8)) if a["alive"] else 0.0
			var b := Basis(Vector3(0, 0, 1), deg_to_rad(float(a["head"]) + 90.0)).scaled(Vector3.ONE * s)
			var pos: Vector3 = a["pos"]
			mm.set_instance_transform(i, Transform3D(b, pos))
			var l := float(p.get("light", 1.0))
			var c := Vector3.ONE
			if l < 0.0:
				c = terrain.mu_light(pos.x, pos.y) + Vector3.ONE * 0.5
			elif l < 0.99:
				c = terrain.mu_light(pos.x, pos.y) + Vector3.ONE * l
			mm.set_instance_color(i, Color(c.x, c.y, c.z, 1.0))
			mm.set_instance_custom_data(i, Color(float(p.get("kps", 25.0)), 0.0, float(p.get("alpha", 1.0)), 0.0))
			if fm != null:
				fm.set_instance_transform(i, Transform3D(Basis.IDENTITY, pos if a["alive"] else Vector3(0, 0, -100000)))
			i += 1
