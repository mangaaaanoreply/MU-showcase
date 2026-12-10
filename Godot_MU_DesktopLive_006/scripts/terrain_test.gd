## MuTerrain test harness: renders a map spot with the client's camera and optionally saves a screenshot.
## godot --path <006> --rendering-driver d3d12 res://scenes/terrain_test.tscn -- --map=<key> [--spot=<key>]
##       [--pitch=30] [--dist=13.12] [--fov=35] [--half=40] [--time=1.5] [--autoshot=<png>] [--fps] [--nofx]
##       [--w=1280 --h=720] [--yaw=45]
## Camera: the client's view direction (CameraAngle[2] = -45 in MU = Godot rotation.y +45 deg under the
## MU->Godot basis), look-down `pitch`, perspective FOV 35, distance 13.12 m = |(1000, 850)| MU units
## (camera_notes.md: eye = hero + (707, -707) horizontally, +850 up).
extends Node3D

var args := {}
var terrain: MuTerrain
var cam: Camera3D
var _frames := 0
var _t := 0.0
var _meas := []
var _done := false


func _ready() -> void:
	for a in OS.get_cmdline_args() + OS.get_cmdline_user_args():
		if a.begins_with("--") and "=" in a:
			var kv := a.substr(2).split("=", true, 1)
			args[kv[0]] = kv[1]
		elif a.begins_with("--"):
			args[a.substr(2)] = "1"
	var win := get_window()
	win.transparent = false
	win.borderless = false
	win.always_on_top = false
	get_viewport().transparent_bg = false
	win.size = Vector2i(int(args.get("w", "1280")), int(args.get("h", "720")))
	win.position = Vector2i(40, 40)
	if args.has("fps"):
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	terrain = MuTerrain.new()
	terrain.half_tiles = int(args.get("half", str(MuTerrain.HALF_TILES)))
	terrain.effects_enabled = not args.has("nofx")
	add_child(terrain)
	var t0 := Time.get_ticks_msec()
	terrain.setup(String(args.get("map", "noria")), String(args.get("spot", "")))
	print("setup %s/%s in %d ms" % [terrain.map_key, terrain.spot_key, Time.get_ticks_msec() - t0])
	var amb := terrain.ambient()
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = amb.get("clear_color", Color.BLACK)
	e.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.environment = e
	add_child(env)
	cam = Camera3D.new()
	cam.fov = float(args.get("fov", "35"))
	cam.near = 0.2
	cam.far = 400.0
	add_child(cam)
	var pitch := deg_to_rad(float(args.get("pitch", "30")))
	var yaw := deg_to_rad(float(args.get("yaw", "45")))
	cam.rotation = Vector3(-pitch, yaw, 0.0)
	var dist := float(args.get("dist", "13.12"))
	var target := Vector3(0.0, terrain.height_at(Vector3.ZERO), 0.0)
	cam.position = target + cam.global_transform.basis.z * dist
	if args.has("marker"):
		var mk := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.3
		cm.bottom_radius = 0.3
		cm.height = 1.8
		mk.mesh = cm
		mk.position = target + Vector3(0, 0.9, 0)
		add_child(mk)
	var rng := RandomNumberGenerator.new()
	rng.seed = 1
	var path := terrain.walk_path(rng)
	print("bounds ", terrain.bounds(), " walk_path ", path.size(), " pts, walkable(origin) ", terrain.walkable(Vector3.ZERO),
		" ambient ", amb)


func _process(delta: float) -> void:
	_frames += 1
	_t += delta
	if args.has("fps") and _frames > 60 and _meas.size() < 120:
		var vp := get_viewport().get_viewport_rid()
		_meas.append([delta, RenderingServer.viewport_get_measured_render_time_cpu(vp),
			RenderingServer.viewport_get_measured_render_time_gpu(vp)])
		if _meas.size() == 120:
			var s := [0.0, 0.0, 0.0]
			for m in _meas:
				for i in 3:
					s[i] += m[i]
			print("FPS avg over 120 frames: %.1f fps (frame %.2f ms, cpu render %.2f ms, gpu %.2f ms)" % [
				120.0 / s[0], s[0] / 120.0 * 1000.0, s[1] / 120.0, s[2] / 120.0])
	var shot_t := float(args.get("time", "1.5"))
	var need_fps := args.has("fps") and _meas.size() < 120
	if args.has("autoshot") and not _done and _t >= shot_t and _frames > 10 and not need_fps:
		_done = true
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		img.save_png(args["autoshot"])
		print("saved ", args["autoshot"])
		get_tree().quit()
	elif not args.has("autoshot") and args.has("fps") and not need_fps and not _done:
		_done = true
		get_tree().quit()
