## Loads the skill effects ahead of their first cast. Without it the first cast of a class stalled a frame for
## ~90-140 ms: fx_<class>.gd itself compiled then (~75 ms for fx_DW.gd), its shaders, bitmaps and models on top.
## start(parent, classes) loads the class scripts on a background thread (ResourceLoader.load_threaded_request),
## creates every shader of FxLib and of each script (its static warm_shaders()) and draws each once on the meshes
## the effects use (quad, model, ribbons, instanced quad), a few shaders per frame, behind the camera so nothing
## shows; then decodes the bitmaps of FxLib.tex_files and every data/fx/models mub within BUDGET_MS a frame, and
## frees itself. Test: --fx_warm=0 turns it off; --print_warm prints what was loaded, how long it took and the
## longest frame meanwhile (first-cast timing: showcase --print_perf, skill_test --perf --wait=4 --warm=1.5).
extends Node3D

const BUDGET_MS := 4.0          # bitmap / model decoding per frame
const SHADERS_PER_FRAME := 2    # shaders whose warm-up draws are added per frame
const HOLD_FRAMES := 30         # frames the warm-up draws stay (shader / pipeline compiles run on worker threads)
const EXTRA := {"MG": ["DK"]}   # the MG plays the DK's cast_impale
const DISPATCH := "res://scripts/fx/skill_fx.gd"
## Loaded on the main thread instead: MuMonster load()s it too, and a threaded load of it left an object leaked at
## exit ("1 ObjectDB instance was leaked"). Monsters loaded it on the main thread before fx_warm.gd existed anyway.
const MAIN_THREAD := ["res://scripts/fx/fx_monsters.gd"]

## Scripts loaded here stay referenced, so a cast never compiles them again.
static var _scripts := {}
## A frame the warm-up leaves alone (Engine.get_process_frames()): the showcase builds a character in it.
static var quiet_frame := -1

var classes: Array = []         # fx_<key>.gd files to warm: class keys and "monsters"
var _worst := 0.0               # --print_warm: longest frame while warming (s)


static func start(parent: Node, keys: Array) -> Node3D:
	if "--fx_warm=0" in OS.get_cmdline_user_args():
		return null
	var w: Node3D = load("res://scripts/fx/fx_warm.gd").new()
	w.name = "FxWarm"
	for k in keys:
		for c in [k] + EXTRA.get(k, []):
			if not c in w.classes:
				w.classes.append(c)
	parent.add_child(w)
	return w


func _ready() -> void:
	top_level = true
	_process(0.0)
	_run()


func _process(delta: float) -> void:
	_worst = maxf(_worst, delta)
	var cam := get_viewport().get_camera_3d()
	if cam != null:   # 1 m behind the camera: drawn (never culled, huge AABB) but clipped away by the GPU
		global_transform = Transform3D(cam.global_basis, cam.global_position + cam.global_basis.z)


func _run() -> void:
	var t_start := Time.get_ticks_msec()
	var frames := Engine.get_process_frames()
	var pending: Array = []
	for path in [DISPATCH] + classes.map(func(c): return "res://scripts/fx/fx_%s.gd" % c):
		if _scripts.has(path) or not ResourceLoader.exists(path):
			continue
		if path in MAIN_THREAD:
			_scripts[path] = load(path)
			continue
		if ResourceLoader.load_threaded_request(path) == OK:
			pending.append(path)
	var shaders: Array = []
	var meshes := _meshes()
	var queue: Array = FxLib.warm_shaders()
	for c in classes:   # scripts already loaded (an earlier warm-up, MAIN_THREAD)
		var path := "res://scripts/fx/fx_%s.gd" % c
		if _scripts.has(path):
			queue.append_array(_script_shaders(_scripts[path]))
	while not queue.is_empty() or not pending.is_empty():
		for path in pending.duplicate():
			var st := ResourceLoader.load_threaded_get_status(path)
			if st == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
				continue
			pending.erase(path)
			if st == ResourceLoader.THREAD_LOAD_LOADED:
				var scr: GDScript = ResourceLoader.load_threaded_get(path)
				_scripts[path] = scr
				queue.append_array(_script_shaders(scr))
		var n := 0
		while not queue.is_empty() and n < SHADERS_PER_FRAME and Engine.get_process_frames() != quiet_frame:
			var sh: Shader = queue.pop_front()
			if sh == null or sh in shaders:
				continue
			shaders.append(sh)
			for mesh in meshes:
				_draw(mesh, sh)
			n += 1
		if not await _next_frame():
			return
	var mm := MultiMesh.new()   # FxLib batch sprites: instanced quads
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = meshes[0]
	mm.instance_count = 1
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	_add(mmi, FxLib.batch_shader())
	# bitmaps (first match in FxLib.tex_files wins, as in FxLib.texture) and effect models, in budgeted slices
	var lib := FxLib.new()
	var names: Array = []
	for f in FxLib.tex_files:
		if not FxLib._texmubs.has(f):
			FxLib._texmubs[f] = Mub.open(FxLib.data_dir + f)
		var tm: Mub = FxLib._texmubs[f]
		if tm != null:
			for t in tm.js["textures"]:
				names.append(String(t["name"]))
	var models: Array = []
	for f in DirAccess.get_files_at(FxLib.data_dir + "models"):
		if f.get_extension() == "mub":
			models.append(f.get_basename())
	var t0 := Time.get_ticks_usec()
	var held := 0
	for job in names.size() + models.size():
		while Engine.get_process_frames() == quiet_frame:
			if not await _next_frame():
				lib.free()
				return
			t0 = Time.get_ticks_usec()
		if job < names.size():
			lib.texture(names[job])
		else:
			lib.model_meshes(models[job - names.size()])
		if Time.get_ticks_usec() - t0 > BUDGET_MS * 1000.0:
			if not await _next_frame():
				lib.free()
				return
			held += 1
			t0 = Time.get_ticks_usec()
	lib.free()
	if "--print_warm" in OS.get_cmdline_user_args():
		print("fx_warm %s: %d shaders, %d bitmaps, %d models in %d ms over %d frames, worst frame %.1f ms" % [
			", ".join(classes), shaders.size(), names.size(), models.size(), Time.get_ticks_msec() - t_start,
			Engine.get_process_frames() - frames, _worst * 1000.0])
	for i in maxi(0, HOLD_FRAMES - held):
		if not await _next_frame():
			return
	queue_free()


## The shaders a class script draws with (its static warm_shaders(), if any).
func _script_shaders(scr: GDScript) -> Array:
	for m in scr.get_script_method_list():
		if m["name"] == "warm_shaders":
			return scr.call("warm_shaders")
	return []


## Waits one frame; false when the warm-up was freed meanwhile (showcase closed, class changed).
func _next_frame() -> bool:
	await get_tree().process_frame
	return is_inside_tree()


## One tiny mesh per vertex layout the effects draw with: QuadMesh (sprites, ground), an effect-model ArrayMesh
## (position, normal, UV), a batched-beam ArrayMesh (UV, CUSTOM0) and ImmediateMesh ribbons with UV, with and
## without vertex colour.
func _meshes() -> Array:
	var q := QuadMesh.new()
	q.size = Vector2(0.001, 0.001)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.ZERO, Vector3(0.001, 0, 0), Vector3(0, 0.001, 0)])
	arr[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK])
	arr[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2.ZERO, Vector2.RIGHT, Vector2.DOWN])
	arr[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2])
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var bm := ArrayMesh.new()   # FxLib batched beams: position, UV, float colour in CUSTOM0
	var arr2 := []
	arr2.resize(Mesh.ARRAY_MAX)
	arr2[Mesh.ARRAY_VERTEX] = arr[Mesh.ARRAY_VERTEX]
	arr2[Mesh.ARRAY_TEX_UV] = arr[Mesh.ARRAY_TEX_UV]
	arr2[Mesh.ARRAY_CUSTOM0] = PackedFloat32Array([0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1])
	arr2[Mesh.ARRAY_INDEX] = arr[Mesh.ARRAY_INDEX]
	bm.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr2, [], {},
		Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	var out: Array = [q, am, bm]
	for colour in [false, true]:
		var im := ImmediateMesh.new()
		im.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
		for i in 4:
			if colour:
				im.surface_set_color(Color.BLACK)
			im.surface_set_uv(Vector2(i >> 1, i & 1))
			im.surface_add_vertex(Vector3(i >> 1, i & 1, 0) * 0.001)
		im.surface_end()
		out.append(im)
	return out


func _draw(mesh: Mesh, sh: Shader) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	_add(mi, sh)


func _add(gi: GeometryInstance3D, sh: Shader) -> void:
	var m := ShaderMaterial.new()
	m.shader = sh
	gi.material_override = m
	gi.custom_aabb = AABB(Vector3.ONE * -1000.0, Vector3.ONE * 2000.0)
	gi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(gi)
