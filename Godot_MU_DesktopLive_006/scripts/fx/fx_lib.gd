## Minimal MU effect runtime: objects live in MU space (Z up, ~cm units, character at origin facing -Y),
## are updated at the client tick rate (25 ticks/s) by per-object callables, and rendered like the client:
##   model  : effect BMD (data/fx/models/<name>.mub), additive (RENDER_BRIGHT) or normal, colour = Light * Alpha
##   sprite : camera-facing quad, size = texture width * Scale (CreateSprite / CreateParticle sprites)
##   ground : flat textured quad on the terrain (magic circles, ground cracks)
##   beam   : textured ribbon through a list of points (CreateJoint / lightning)
class_name FxLib
extends Node3D

const TICK := 1.0 / 25.0
## Asset locations, shared by every FxLib instance (the desktop app points these at per-class files).
static var data_dir := "res://data/fx/"
static var tex_files: PackedStringArray = ["textures.mub"]
## Display density of skill effects relative to the client (user choice: 30% denser than the game). Skill code
## scales its particle / sprite / debris counts with dense(n) and its per-tick spawn chances with dense_p(p);
## timing, damage and hit counts stay as in the client.
static var density := 1.3


## n client objects -> n * density (rounded, at least n when n > 0).
static func dense(n: int) -> int:
	return maxi(n, roundi(n * density)) if n > 0 else n


## Per-tick spawn probability p (0..1) -> p * density, capped at 1.
static func dense_p(p: float) -> float:
	return minf(1.0, p * density)

## CPU time spent in _process of every FxLib, usec (test: showcase --print_perf reads / resets it).
static var prof_usec := 0
var paused := false
var objects: Array = []          # Array[Dictionary]
var timers: Array = []           # [[ticks_left, Callable]]
var tick_hooks: Array = []       # Callables called every tick (e.g. per-cast emitters); return false to remove
var _acc := 0.0
var mu_xform_on_ready := true    # false: the owner sets this node's transform (e.g. a caster's world transform)
static var _models := {}         # name -> Array of mesh entries (cached across instances)
static var _tex := {}            # name -> Texture2D
static var _texmubs := {}        # file -> Mub
var _sprite_shader: Shader = preload("res://shaders/mu_fx_sprite.gdshader")
var _model_shader: Shader = preload("res://shaders/mu_fx_model.gdshader")
var _model_shader_normal: Shader = preload("res://shaders/mu_fx_model_normal.gdshader")
var _quad := QuadMesh.new()
var rng := RandomNumberGenerator.new()
## Batched additive sprites (spawn_batch_sprite): one MultiMesh per texture instead of a node + material per
## sprite, for effects that spawn thousands of tiny flares (Nova's charge). tex name -> {mmi, mm, objs, buf, cap}
var _batches := {}
var _batch_dirty := false
## Batched beams (spawn_batch_beam): every beam of one texture in one mesh rebuilt per tick, instead of a node,
## an ImmediateMesh and a material per beam (Infinity Arrow keeps ~360 joints alive). tex name -> {mi, mesh, objs}
var _beam_batches := {}
var _beam_dirty := false
static var _batch_beam_shaders := {}   # clamped colour (bool) -> Shader
const _BATCH_BEAM := """shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled;
uniform sampler2D tex : source_color, filter_linear, repeat_enable;
varying vec3 v_col;
void vertex() {
	v_col = CUSTOM0.rgb;
}
void fragment() {
	ALPHA = 0.0;
	ALBEDO = texture(tex, UV).rgb * %s;
}
"""
var _cam_xf := Transform3D()
static var _batch_shader: Shader
const _BATCH_SPR := """shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled;
uniform sampler2D tex : source_color, filter_linear, repeat_disable;
varying vec3 v_col;
void vertex() {
	vec4 c = MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0);
	float cs = cos(INSTANCE_CUSTOM.y), sn = sin(INSTANCE_CUSTOM.y);
	vec2 q = mat2(vec2(cs, sn), vec2(-sn, cs)) * (VERTEX.xy * INSTANCE_CUSTOM.x);
	POSITION = PROJECTION_MATRIX * (c + vec4(q, 0.0, 0.0));
	v_col = COLOR.rgb;
}
void fragment() {
	ALPHA = 0.0;
	ALBEDO = texture(tex, UV).rgb * clamp(v_col, 0.0, 1.0);
}
"""


func _ready() -> void:
	# same MU -> Godot transform as MuCharacter.mu_root
	if mu_xform_on_ready:
		transform = Transform3D(Basis(Vector3.RIGHT, -PI / 2).scaled(Vector3.ONE * 0.01), Vector3.ZERO)
	_quad.size = Vector2(1, 1)


# ------------------------------------------------------------------ assets
func texture(name: String) -> Texture2D:
	var key := name.to_lower()
	if _tex.has(key):
		return _tex[key]
	var t: Texture2D = null
	for f in tex_files:
		if not _texmubs.has(f):
			_texmubs[f] = Mub.open(data_dir + f)
		var tm: Mub = _texmubs[f]
		if tm == null:
			continue
		var arr: Array = tm.js["textures"]
		for i in arr.size():
			if String(arr[i]["name"]).to_lower() == key:
				t = tm.texture(i)
				break
		if t != null:
			break
	if t == null:   # shared character sprites (data/sprites, imported), e.g. motion_blur_r3 of Sword+17
		var sp := data_dir.path_join("../sprites/%s.jpg" % name).simplify_path()
		if ResourceLoader.exists(sp):
			t = load(sp) as Texture2D
	if t == null:
		push_warning("fx texture missing: " + name)
	_tex[key] = t
	return t


func model_meshes(name: String) -> Array:
	if not _models.has(name):
		var m := Mub.open(data_dir + "models/%s.mub" % name)
		_models[name] = m.build_meshes(false) if m else []
	return _models[name]


# ------------------------------------------------------------------ spawning
## Common fields: pos (Vector3 MU), angle (Vector3 deg, MU AngleMatrix order), scale, light (Color), alpha,
## life (ticks), age, vel (Vector3 per tick), update (Callable(o) per tick), blend ("add"|"normal"|"dark"), owner_bone
func spawn_model(name: String, o: Dictionary) -> Dictionary:
	o = _defaults(o)
	o["kind"] = "model"
	var root := Node3D.new()
	add_child(root)
	o["node"] = root
	o["mats"] = []
	var meshes := model_meshes(name)
	var only: Array = o.get("meshes", [])
	for e in meshes:
		if not only.is_empty() and not (e["index"] in only):
			continue
		var mi := MeshInstance3D.new()
		mi.mesh = e["mesh"]
		mi.extra_cull_margin = 2000.0
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var m := ShaderMaterial.new()
		var bl: String = o.get("blend", "add")
		m.shader = _model_shader_normal if bl == "normal" else _model_shader
		m.set_shader_parameter("tex", o.get("tex_override", null) if o.has("tex_override") else e["tex"])
		m.render_priority = 3
		mi.material_override = m
		root.add_child(mi)
		o["mats"].append(m)
	objects.append(o)
	_apply(o)
	return o


func spawn_sprite(tex_name: String, o: Dictionary) -> Dictionary:
	o = _defaults(o)
	o["kind"] = "sprite"
	var mi := MeshInstance3D.new()
	mi.mesh = _quad
	mi.extra_cull_margin = 2000.0
	var m := ShaderMaterial.new()
	m.shader = _sprite_shader
	var t := texture(tex_name)
	m.set_shader_parameter("tex", t)
	m.render_priority = 4
	mi.material_override = m
	add_child(mi)
	o["node"] = mi
	o["mats"] = [m]
	o["tex_w"] = float(t.get_width()) if t else 64.0
	m.set_shader_parameter("aspect", float(t.get_height()) / float(t.get_width()) if t else 1.0)
	objects.append(o)
	_apply(o)
	return o


## Additive camera-facing sprite drawn through a shared per-texture MultiMesh (same look as the DW "spr_add"
## sprites: square quad of texture width * scale, colour clamped to 0..1, optional rotation). No node or
## material of its own: o["node"] is null and o["mats"] empty, so it cannot be re-shaded.
func spawn_batch_sprite(tex_name: String, o: Dictionary) -> Dictionary:
	o = _defaults(o)
	o["kind"] = "bsprite"
	o["node"] = null
	o["mats"] = []
	var b: Dictionary = _batches.get(tex_name, {})
	if b.is_empty():
		var t := texture(tex_name)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.use_custom_data = true
		mm.mesh = _quad
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.custom_aabb = AABB(Vector3.ONE * -100000.0, Vector3.ONE * 200000.0)
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var m := ShaderMaterial.new()
		m.shader = batch_shader()
		m.set_shader_parameter("tex", t)
		m.render_priority = 4
		mmi.material_override = m
		add_child(mmi)
		b = {"mmi": mmi, "mm": mm, "objs": [], "buf": PackedFloat32Array(), "cap": 0,
			"tex_w": float(t.get_width()) if t else 64.0}
		_batches[tex_name] = b
	o["tex_w"] = b["tex_w"]
	b["objs"].append(o)
	objects.append(o)
	_batch_dirty = true
	return o


## Beam (spawn_beam's look: texture stretched along o.points, o.width wide, facing the camera, colour Light * Alpha,
## additive) drawn in one shared per-texture mesh. No node or material of its own (o["node"] null, o["mats"] empty);
## o.points / light / alpha / width / tex_len / uv_scroll / uv_off are read each tick. clamp_light: the colour is
## clamped to 0..1 (the DW / monster "beam_add" look). o.quads (PackedVector3Array, 4 points per quad: near edge
## 0/1, far edge 0/1) replaces the camera-facing strip with fixed quads, U o.quad_u.x at the near edge and .y at
## the far one (the _strip quads of fx_MG joints).
func spawn_batch_beam(tex_name: String, o: Dictionary, clamp_light := false) -> Dictionary:
	o = _defaults(o)
	o["kind"] = "bbeam"
	o["node"] = null
	o["mats"] = []
	var key := tex_name + ("|clamp" if clamp_light else "")
	var b: Dictionary = _beam_batches.get(key, {})
	if b.is_empty():
		var mi := MeshInstance3D.new()
		mi.mesh = ArrayMesh.new()
		mi.custom_aabb = AABB(Vector3.ONE * -100000.0, Vector3.ONE * 200000.0)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var m := ShaderMaterial.new()
		m.shader = batch_beam_shader(clamp_light)
		m.set_shader_parameter("tex", texture(tex_name))
		m.render_priority = 4
		mi.material_override = m
		add_child(mi)
		b = {"mi": mi, "objs": []}
		_beam_batches[key] = b
	b["objs"].append(o)
	objects.append(o)
	_beam_dirty = true
	return o


static func batch_beam_shader(clamp_light := false) -> Shader:
	if not _batch_beam_shaders.has(clamp_light):
		var sh := Shader.new()
		sh.code = MuGamma.patch(_BATCH_BEAM % ("clamp(v_col, 0.0, 1.0)" if clamp_light else "v_col"))
		_batch_beam_shaders[clamp_light] = sh
	return _batch_beam_shaders[clamp_light]


## Re-meshes every beam batch: per beam the triangle strip _draw_beam builds, as indexed triangles, with its colour
## and UV offset per vertex.
func _flush_beams() -> void:
	_beam_dirty = false
	var cam := get_viewport().get_camera_3d()
	var eye := global_transform.affine_inverse() * cam.global_position if cam else Vector3(0, -1000, 100)
	var eye_ok := eye.is_finite()
	for k in _beam_batches:
		var b: Dictionary = _beam_batches[k]
		var live: Array = []
		for o in b["objs"]:
			if o["life"] > 0:
				live.append(o)
		b["objs"] = live
		var mesh: ArrayMesh = (b["mi"] as MeshInstance3D).mesh
		mesh.clear_surfaces()
		if live.is_empty() or not eye_ok:
			continue
		var use: Array = []         # drawable beams, and how many vertices / indices they make
		var nv := 0
		var ni := 0
		for o in live:
			var qv = o.get("quads")
			if qv != null:
				var okq: bool = qv.size() >= 4
				for p in qv:
					if not p.is_finite():
						okq = false
						break
				if okq:
					use.append(o)
					nv += qv.size() / 4 * 4
					ni += qv.size() / 4 * 6
				continue
			var pts: PackedVector3Array = o.get("points", PackedVector3Array())
			if pts.size() < 2 or not is_finite(float(o["width"])):
				continue
			var ok := true
			for p in pts:   # never hand NaN / INF vertices to the GPU (as _draw_beam)
				if not p.is_finite():
					ok = false
					break
			if ok:
				use.append(o)
				nv += pts.size() * 2
				ni += (pts.size() - 1) * 6
		var verts := PackedVector3Array()
		var uvs := PackedVector2Array()
		var cols := PackedFloat32Array()
		var idx := PackedInt32Array()
		verts.resize(nv)
		uvs.resize(nv)
		cols.resize(nv * 4)
		idx.resize(ni)
		var vi := 0
		var ii := 0
		for o in use:
			var c: Color = o["light"]
			var a := float(o["alpha"])
			var r := c.r * a
			var g := c.g * a
			var bl := c.b * a
			if o.has("quads"):   # fixed quads: two triangles each, as _strip (near 0, near 1, far 1 / near 0, far 1, far 0)
				var qv: PackedVector3Array = o["quads"]
				var qu: Vector2 = o.get("quad_u", Vector2(0, 1))
				for q in qv.size() / 4:
					for j in 4:
						verts[vi + j] = qv[q * 4 + j]
						uvs[vi + j] = Vector2(qu.x if j < 2 else qu.y, float(j & 1))
						var ck := (vi + j) * 4
						cols[ck] = r
						cols[ck + 1] = g
						cols[ck + 2] = bl
						cols[ck + 3] = 1.0
					idx[ii] = vi
					idx[ii + 1] = vi + 1
					idx[ii + 2] = vi + 3
					idx[ii + 3] = vi
					idx[ii + 4] = vi + 3
					idx[ii + 5] = vi + 2
					ii += 6
					vi += 4
				continue
			var pts: PackedVector3Array = o["points"]
			var n := pts.size()
			var w: float = float(o["width"]) * 0.5
			var uv0 := Vector2.ZERO
			if o["uv_scroll"] != 0.0 or o.has("uv_off"):
				uv0 = o.get("uv_off", Vector2(0, o["age"] * o["uv_scroll"]))
			var tl := maxf(1.0, float(o.get("tex_len", 200.0)))
			var total := 0.0
			for i in n:
				var d := (pts[mini(i + 1, n - 1)] - pts[maxi(i - 1, 0)]).normalized()
				var side := d.cross((eye - pts[i]).normalized()).normalized() * w
				var v := total / tl
				verts[vi] = pts[i] - side
				verts[vi + 1] = pts[i] + side
				uvs[vi] = uv0 + Vector2(v, 0)
				uvs[vi + 1] = uv0 + Vector2(v, 1)
				var ci := vi * 4
				cols[ci] = r
				cols[ci + 1] = g
				cols[ci + 2] = bl
				cols[ci + 3] = 1.0
				cols[ci + 4] = r
				cols[ci + 5] = g
				cols[ci + 6] = bl
				cols[ci + 7] = 1.0
				if i + 1 < n:
					total += pts[i].distance_to(pts[i + 1])
					idx[ii] = vi
					idx[ii + 1] = vi + 1
					idx[ii + 2] = vi + 2
					idx[ii + 3] = vi + 1
					idx[ii + 4] = vi + 3
					idx[ii + 5] = vi + 2
					ii += 6
				vi += 2
		if idx.is_empty():
			continue
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = verts
		arr[Mesh.ARRAY_TEX_UV] = uvs
		arr[Mesh.ARRAY_CUSTOM0] = cols
		arr[Mesh.ARRAY_INDEX] = idx
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {},
			Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)


static func batch_shader() -> Shader:
	if _batch_shader == null:
		_batch_shader = Shader.new()
		_batch_shader.code = MuGamma.patch(_BATCH_SPR)
	return _batch_shader


## Every shader FxLib draws with (FxWarm compiles them before the first cast).
static func warm_shaders() -> Array:
	return [preload("res://shaders/mu_fx_sprite.gdshader"), preload("res://shaders/mu_fx_model.gdshader"),
		preload("res://shaders/mu_fx_model_normal.gdshader"), batch_shader(), batch_beam_shader(), batch_beam_shader(true)]


func _flush_batches() -> void:
	_batch_dirty = false
	for k in _batches:
		var b: Dictionary = _batches[k]
		var live: Array = []
		for o in b["objs"]:
			if o["life"] > 0:
				live.append(o)
		b["objs"] = live
		var n := live.size()
		var mm: MultiMesh = b["mm"]
		if n > b["cap"]:
			b["cap"] = maxi(64, nearest_po2(n))
			mm.instance_count = b["cap"]
			b["buf"].resize(b["cap"] * 20)
		var buf: PackedFloat32Array = b["buf"]
		var i := 0
		for o in live:
			var p: Vector3 = o["pos"]
			var c: Color = o["light"]
			var a: float = float(o["alpha"])
			buf[i] = 1.0; buf[i + 1] = 0.0; buf[i + 2] = 0.0; buf[i + 3] = p.x
			buf[i + 4] = 0.0; buf[i + 5] = 1.0; buf[i + 6] = 0.0; buf[i + 7] = p.y
			buf[i + 8] = 0.0; buf[i + 9] = 0.0; buf[i + 10] = 1.0; buf[i + 11] = p.z
			buf[i + 12] = c.r * a; buf[i + 13] = c.g * a; buf[i + 14] = c.b * a; buf[i + 15] = 1.0
			buf[i + 16] = float(o["tex_w"]) * float(o["scale"]) * 0.01
			buf[i + 17] = deg_to_rad(float(o["rotation"]))
			buf[i + 18] = 0.0; buf[i + 19] = 0.0
			i += 20
		b["buf"] = buf
		if b["cap"] > 0:
			mm.buffer = buf
		mm.visible_instance_count = n


func spawn_ground(tex_name: String, o: Dictionary) -> Dictionary:
	o = _defaults(o)
	o["kind"] = "ground"
	var mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(1, 1)
	pm.orientation = PlaneMesh.FACE_Z
	mi.mesh = pm
	var m := ShaderMaterial.new()
	m.shader = _model_shader
	m.set_shader_parameter("tex", texture(tex_name))
	m.render_priority = 2
	mi.material_override = m
	add_child(mi)
	o["node"] = mi
	o["mats"] = [m]
	objects.append(o)
	_apply(o)
	return o


## beam: o.points = PackedVector3Array (MU space), o.width (MU units), texture stretched along the path
func spawn_beam(tex_name: String, o: Dictionary) -> Dictionary:
	o = _defaults(o)
	o["kind"] = "beam"
	var mi := MeshInstance3D.new()
	mi.mesh = ImmediateMesh.new()
	mi.extra_cull_margin = 4000.0
	var m := ShaderMaterial.new()
	m.shader = _model_shader
	m.set_shader_parameter("tex", texture(tex_name))
	m.render_priority = 4
	mi.material_override = m
	add_child(mi)
	o["node"] = mi
	o["mats"] = [m]
	objects.append(o)
	_apply(o)
	return o


func _defaults(o: Dictionary) -> Dictionary:
	var d := {"pos": Vector3.ZERO, "angle": Vector3.ZERO, "scale": 1.0, "light": Color(1, 1, 1), "alpha": 1.0,
		"life": 20, "age": 0, "vel": Vector3.ZERO, "rotation": 0.0, "width": 30.0, "uv_scroll": 0.0}
	d.merge(o, true)
	return d


## True when nothing is alive or scheduled (a per-cast instance can then be freed).
func idle() -> bool:
	return objects.is_empty() and timers.is_empty() and tick_hooks.is_empty()


func clear() -> void:
	for o in objects:
		if o["node"] != null:
			o["node"].queue_free()
	objects.clear()
	for k in _batches:
		_batches[k]["objs"] = []
	_batch_dirty = true
	for k in _beam_batches:
		_beam_batches[k]["objs"] = []
	_beam_dirty = true
	timers.clear()
	tick_hooks.clear()


# ------------------------------------------------------------------ MU maths
static func angle_basis(a: Vector3) -> Basis:
	## MU AngleMatrix: angles in degrees, [0]=pitch about X, [1]=roll about Y, [2]=yaw about Z; M = Rz * Ry * Rx
	var rx := Basis(Vector3.RIGHT, deg_to_rad(a.x))
	var ry := Basis(Vector3.UP * 0 + Vector3(0, 1, 0), deg_to_rad(a.y))
	var rz := Basis(Vector3(0, 0, 1), deg_to_rad(a.z))
	return rz * ry * rx


## MU "move forward" helper: vector (0, -speed, 0) rotated by Angle (characters face -Y)
static func forward(a: Vector3, speed: float) -> Vector3:
	return angle_basis(a) * Vector3(0, -speed, 0)


# ------------------------------------------------------------------ update / render
func _process(delta: float) -> void:
	if paused:
		return
	var t0 := Time.get_ticks_usec()
	_process_fx(delta)
	prof_usec += Time.get_ticks_usec() - t0


func _process_fx(delta: float) -> void:
	_acc += delta
	var ticked := false
	while _acc >= TICK:
		_acc -= TICK
		_tick()
		ticked = true
		_batch_dirty = true
		_beam_dirty = true
	# object state only changes on ticks (spawns apply themselves), so re-apply only then; beams are re-meshed
	# every frame while the camera moves, so they keep facing it
	var cam := get_viewport().get_camera_3d()
	var cam_xf := cam.global_transform if cam else Transform3D()
	var cam_moved := cam_xf != _cam_xf
	_cam_xf = cam_xf
	if ticked or cam_moved:
		for o in objects:
			if o["node"] != null and (ticked or o["kind"] == "beam"):
				_apply(o)
	if _batch_dirty and not _batches.is_empty():   # batched sprites only move on ticks
		_flush_batches()
	if (_beam_dirty or cam_moved) and not _beam_batches.is_empty():   # batched beams: on ticks and camera moves
		_flush_beams()


## Run `fn` after `ticks` client ticks (0 = next tick).
func after(ticks: int, fn: Callable) -> void:
	timers.append([ticks, fn])


## Call `fn(tick_index)` every tick until it returns false.
func every_tick(fn: Callable) -> void:
	tick_hooks.append([0, fn])


func _tick() -> void:
	var due: Array = []
	for t in timers:
		t[0] -= 1
		if t[0] < 0:
			due.append(t)
	for t in due:
		timers.erase(t)
		t[1].call()
	var keep: Array = []
	for h in tick_hooks:
		var r = h[1].call(h[0])
		h[0] += 1
		if r != false:
			keep.append(h)
	tick_hooks = keep
	for o in objects.duplicate():      # objects spawned by callbacks start updating next tick
		o["age"] += 1
		o["life"] -= 1
		o["pos"] += o["vel"]
		var u = o.get("update")
		if u is Callable and u.is_valid():
			u.call(o)
	var alive: Array = []
	for o in objects:
		if o["life"] <= 0:
			if o["node"] != null:
				o["node"].queue_free()
		else:
			alive.append(o)
	objects = alive


## Pushes o's state to its node and materials. A value equal to the one set last time is not set again (most
## objects keep their colour / size / place for many ticks); new or swapped materials (o.mats) get every value.
func _apply(o: Dictionary) -> void:
	var n: Node3D = o["node"]
	var c: Color = o["light"]
	var normal: bool = o.get("blend", "add") == "normal"
	var col := Vector3(c.r, c.g, c.b) * (1.0 if normal else float(o["alpha"]))
	var mats: Array = o["mats"]
	var fresh: bool = o.get("_am") != mats
	if fresh:
		o["_am"] = mats.duplicate()
	if fresh or o.get("_ac") != col:
		o["_ac"] = col
		for m in mats:
			m.set_shader_parameter("color", col)
	if normal and (fresh or o.get("_aa") != o["alpha"]):
		o["_aa"] = o["alpha"]
		for m in mats:
			m.set_shader_parameter("alpha", float(o["alpha"]))
	if o["uv_scroll"] != 0.0 or o.has("uv_off"):
		var uv: Vector2 = o.get("uv_off", Vector2(0, o["age"] * o["uv_scroll"]))
		if fresh or o.get("_au") != uv:
			o["_au"] = uv
			for m in mats:
				m.set_shader_parameter("uv_offset", uv)
	match o["kind"]:
		"model":
			n.transform = Transform3D(angle_basis(o["angle"]).scaled(Vector3.ONE * float(o["scale"])), o["pos"])
		"sprite":
			if fresh or o.get("_ap") != o["pos"]:
				o["_ap"] = o["pos"]
				n.position = o["pos"]
			var sz := float(o["tex_w"]) * float(o["scale"]) * 0.01
			if fresh or o.get("_as") != sz:
				o["_as"] = sz
				for m in mats:
					m.set_shader_parameter("size_m", sz)
			if fresh or o.get("_ar") != o["rotation"]:
				o["_ar"] = o["rotation"]
				for m in mats:
					m.set_shader_parameter("rotation", deg_to_rad(float(o["rotation"])))
		"ground":
			var s := float(o["scale"])
			n.transform = Transform3D(Basis(Vector3(0, 0, 1), deg_to_rad(float(o["rotation"]))).scaled(Vector3(s, s, 1)), o["pos"])
		"beam":
			_draw_beam(o)


func _draw_beam(o: Dictionary) -> void:
	var im: ImmediateMesh = o["node"].mesh
	im.clear_surfaces()
	var pts: PackedVector3Array = o.get("points", PackedVector3Array())
	if pts.size() < 2:
		return
	var cam := get_viewport().get_camera_3d()
	var eye := global_transform.affine_inverse() * cam.global_position if cam else Vector3(0, -1000, 100)
	var w: float = float(o["width"]) * 0.5
	if not eye.is_finite() or not is_finite(w):   # degenerate camera / caster transform: draw nothing this tick
		return
	for p in pts:   # never hand NaN / INF vertices to the GPU (an owner freed or scaled to 0 mid-flight)
		if not p.is_finite():
			return
	im.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	var total := 0.0
	for i in pts.size():
		var d := (pts[min(i + 1, pts.size() - 1)] - pts[max(i - 1, 0)]).normalized()
		var side := d.cross((eye - pts[i]).normalized()).normalized() * w
		var v: float = total / maxf(1.0, float(o.get("tex_len", 200.0)))
		im.surface_set_uv(Vector2(v, 0))
		im.surface_add_vertex(pts[i] - side)
		im.surface_set_uv(Vector2(v, 1))
		im.surface_add_vertex(pts[i] + side)
		if i + 1 < pts.size():
			total += pts[i].distance_to(pts[i + 1])
	im.surface_end()
