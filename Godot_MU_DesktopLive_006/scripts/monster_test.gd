## Monster test harness: shows one monster (or a grid of all) attacking a dummy point and saves a screenshot.
## godot --path <006> res://scenes/monster_test.tscn -- --monster=<key|all|map:<map>> [--anim=<name>|--attack]
##       [--autoshot=<png>] [--time=<s>] [--yaw=<deg>] [--zoom=<f>] [--cls=DW]
extends Node3D

var args := {}
var monsters: Array = []
var dummy: Node3D
var fx_root: Node3D
var cam: Camera3D
var _t := 0.0
var _next_attack := 0.0          # --time is measured from the first attack (scene start)
var _shot_done := false


func _ready() -> void:
	for a in OS.get_cmdline_args() + OS.get_cmdline_user_args():
		if a.begins_with("--") and "=" in a:
			var kv := a.substr(2).split("=", true, 1)
			args[kv[0]] = kv[1]
		elif a.begins_with("--"):
			args[a.substr(2)] = "1"
	FxLib.tex_files = PackedStringArray(["textures_%s.mub" % args.get("cls", "DW"), "textures_MON.mub"])
	get_viewport().transparent_bg = false
	RenderingServer.set_default_clear_color(Color(0.16, 0.18, 0.22))
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.16, 0.18, 0.22)
	e.glow_enabled = true
	e.glow_intensity = 0.6
	env.environment = e
	add_child(env)
	fx_root = Node3D.new()
	fx_root.name = "Fx"
	add_child(fx_root)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(40, 40)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.24, 0.26, 0.22)
	gm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ground.material_override = gm
	add_child(ground)
	var js: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/monsters/monsters.json"))
	var defs: Array = js["monsters"]
	var key: String = args.get("monster", "spider")
	var pick: Array = []
	for d in defs:
		if key == "all" or d["key"] == key or (key.begins_with("map:") and d["map"] == key.substr(4)):
			pick.append(d)
	if pick.is_empty():
		push_error("no monster " + key)
		get_tree().quit(1)
		return
	var cols := int(ceil(sqrt(pick.size())))
	var spacing := 3.2
	for i in pick.size():
		var m := MuMonster.new()
		add_child(m)
		m.setup(pick[i])
		if pick.size() > 1:
			m.position = Vector3((i % cols - (cols - 1) * 0.5) * spacing, 0, (i / cols - (pick.size() - 1) / cols * 0.5) * spacing)
			var lbl := Label3D.new()
			lbl.text = pick[i]["key"]
			lbl.pixel_size = 0.01
			lbl.position = Vector3(0, -0.25, 0.6)
			lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
			m.add_child(lbl)
		monsters.append(m)
	# dummy target (feet at y = 0), 1.8 m tall like a player
	dummy = Node3D.new()
	add_child(dummy)
	var dist := float(args.get("dist", "0")) * 0.01
	if dist <= 0.0:
		dist = maxf(1.8, float(pick[0].get("attack_range", 150)) * 0.01 + 0.3)
	dummy.position = Vector3(dist * 0.8, 0, dist * 0.6) if pick.size() == 1 else Vector3(0, 0, 50)
	var cap := MeshInstance3D.new()
	var cm := CapsuleMesh.new()
	cm.radius = 0.3
	cm.height = 1.8
	cap.mesh = cm
	cap.position.y = 0.9
	var dm := StandardMaterial3D.new()
	dm.albedo_color = Color(0.3, 0.6, 0.9, 0.5)
	dm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	cap.material_override = dm
	dummy.add_child(cap)
	if pick.size() > 1:
		dummy.visible = false
	for m in monsters:
		if pick.size() == 1:
			m.face_point(dummy.global_position)
		else:
			m.rotation.y = deg_to_rad(float(args.get("yaw", "20")))
		if args.has("anim"):
			m.play(args["anim"], true)
	cam = Camera3D.new()
	add_child(cam)
	var h := 2.0
	for m in monsters:
		h = maxf(h, m.height_m())
	var zoom := float(args.get("zoom", "1"))
	if pick.size() == 1:
		var mid := dummy.position * 0.5
		var span := maxf(h * 1.25, dummy.position.length() * 0.9 + 1.0) / zoom
		cam.position = mid + Vector3(0, h * 0.55, span * 1.6)
		cam.look_at(mid + Vector3(0, h * 0.4, 0))
	else:
		var span2 := cols * spacing / zoom
		cam.position = Vector3(0, span2 * 0.45, span2 * 1.05)
		cam.look_at(Vector3(0, 0.6, 0))
	cam.fov = 45


func _process(delta: float) -> void:
	_t += delta
	if args.has("look"):        # --look=<deg/s>: the dummy circles the monster; its head follows (walk only)
		var r := Vector2(dummy.position.x, dummy.position.z).length()
		var a := deg_to_rad(float(args.get("look", "60")) * _t) + atan2(dummy.position.x, dummy.position.z) * 0.0
		dummy.position = Vector3(sin(a) * r, 0, cos(a) * r)
		for m in monsters:
			if is_instance_valid(m):
				m.look_at_point(dummy.global_position)
				if args.has("look_debug") and Engine.get_process_frames() % 20 == 0:
					var hb: int = m._head_bone
					var pb: int = m.skel.get_bone_parent(hb)
					var qt: Quaternion = m.skel.get_bone_pose_rotation(hb)
					var q0: Quaternion = Quaternion(Vector3(0, 0, 1), deg_to_rad(m._head_angle.y)) * qt * Quaternion(Vector3(1, 0, 0), deg_to_rad(m._head_angle.x))
					var pg: Basis = (m.skel.global_transform * m.skel.get_bone_global_pose(pb)).basis.orthonormalized()
					var d: Basis = (pg * Basis(qt)) * (pg * Basis(q0)).inverse()
					var dq: Quaternion = d.get_rotation_quaternion()
					print("look t=%.2f dummy_deg=%.0f head=%s world_axis=%s angle=%.1f" % [_t, rad_to_deg(atan2(dummy.position.x, dummy.position.z)), m._head_angle, dq.get_axis(), rad_to_deg(dq.get_angle())])
	if args.has("attack"):
		_next_attack -= delta
		if _next_attack <= 0.0:
			for m in monsters:
				if is_instance_valid(m) and not m.is_busy():
					var hit: float = m.attack(dummy, fx_root)
					print("%s attack %s hit_in=%.2f" % [m.def["key"], m.current_anim(), hit])
			_next_attack = float(args.get("every", "2.5"))
	if args.has("die") and _t > float(args.get("die", "1")):
		for m in monsters:
			if is_instance_valid(m):
				m.die()
		args.erase("die")
	for c in fx_root.get_children():
		if c is FxLib and c.idle() and c.get_child_count() == 0:
			c.queue_free()
	var shot_t := float(args.get("time", "1.0"))
	if args.has("autoshot") and not _shot_done and _t >= shot_t:
		_shot_done = true
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		img.save_png(args["autoshot"])
		print("saved ", args["autoshot"])
		get_tree().quit()
	if not args.has("autoshot") and args.has("quit") and _t > float(args["quit"]):
		get_tree().quit()
