## Skill effect test harness (any class): the hero casts one catalog skill at a dummy target and screenshots are
## saved at the given times after the cast.
## godot --path <006> res://scenes/skill_test.tscn -- --cls=DW --skill=flame [--shots=0.4,0.8 --shot_prefix=D:/x/s]
##       [--autoshot=<png> --t=<s>] [--density=1.3] [--seed=1] [--dist=500] [--side=0] [--yaw=-20] [--pitch=22]
##       [--zoom=1] [--wing=none|12_37] [--right=..] [--stay] [--wait=0.5] [--warm=1]
## Without --skill the hero only idles (--action=N: loops that player action, e.g. 39 = sword attack), with
## --mid=x,y,z as the camera target: weapon looks and attack trails. --walk=R: the hero walks (action 15) around a
## circle of R metres about the origin at --speed m/s (default 2), so world-space trails (joint ribbons) stretch out.
## --dist/--side: target position in MU units (forward / sideways from the hero). --density sets FxLib.density
## (1.0 = client counts) for before/after comparisons; --seed seeds the cast's RNG so both runs match.
## --wait: seconds before the cast; --warm=t: fx_warm.gd loads the class's effects from second t (first-cast hitch).
extends Node3D

var args := {}
var ch: MuCharacter
var dummy: Node3D
var fx_root: Node3D
var cam: Camera3D
var _t := -1.0               # seconds since the cast (negative until cast)
var _wait := 0.5             # settle time before the cast (assets load, idle blend)
var _shots: PackedStringArray = []
var _shot_i := 0
var _walk_a := 0.0


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	var cls: String = args.get("cls", "DW")
	FxLib.tex_files = PackedStringArray(["textures_MON.mub", "textures_%s.mub" % cls])
	FxLib._tex.clear()
	if args.has("density"):
		FxLib.density = float(args["density"])
	get_viewport().transparent_bg = false
	var bg := Color(0.13, 0.14, 0.17)
	RenderingServer.set_default_clear_color(bg)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = bg
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.9, 0.9, 0.9)
	env.environment = e
	add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, -30, 0)
	add_child(sun)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(200, 200)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.22, 0.24, 0.2)
	gm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ground.material_override = gm
	add_child(ground)
	fx_root = Node3D.new()
	fx_root.name = "Fx"
	add_child(fx_root)
	ch = MuCharacter.new()
	ch.data_dir = "res://data/"
	ch.catalog_file = "res://data/classes/%s/catalog.json" % cls
	ch.name = "Hero"
	add_child(ch)
	ch.setup()
	for slot in ["wing", "right", "left", "helm", "armor", "pants", "gloves", "boots"]:
		if args.has(slot):
			ch.equip(slot, "" if args[slot] == "none" else String(args[slot]))
	ch.play_idle()
	# dummy target, feet at y = 0 (MU forward of the hero = Godot +Z)
	dummy = Node3D.new()
	add_child(dummy)
	dummy.position = Vector3(-float(args.get("side", "0")) * 0.01, 0, float(args.get("dist", "500")) * 0.01)
	var cap := MeshInstance3D.new()
	var cm := CapsuleMesh.new()
	cm.radius = 0.3
	cm.height = 1.6
	cap.mesh = cm
	cap.position.y = 0.8
	var dm := StandardMaterial3D.new()
	dm.albedo_color = Color(0.3, 0.6, 0.9, 0.35)
	dm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	cap.material_override = dm
	dummy.add_child(cap)
	cap.visible = not args.has("nodummy")
	ch.rotation.y = atan2(dummy.position.x, dummy.position.z)
	cam = Camera3D.new()
	add_child(cam)
	cam.fov = 40
	var mid := dummy.position * 0.45 + Vector3(0, 0.9, 0)
	if args.has("mid"):   # camera target (Godot metres, hero at the origin), e.g. --mid=0.3,1.2,0 for weapon close-ups
		var mv := String(args["mid"]).split_floats(",")
		mid = Vector3(mv[0], mv[1], mv[2])
	var span := (dummy.position.length() + 3.5) * 0.95 / float(args.get("zoom", "1"))
	var yaw := deg_to_rad(float(args.get("yaw", "-20")))      # camera azimuth from the hero's right (+X), toward +Z
	var pitch := deg_to_rad(float(args.get("pitch", "22")))
	cam.position = mid + Vector3(cos(yaw) * cos(pitch), sin(pitch), sin(yaw) * cos(pitch)) * span
	cam.look_at(mid)
	_wait = float(args.get("wait", "0.5"))
	if args.has("warm"):
		get_tree().create_timer(float(args["warm"])).timeout.connect(func(): preload("res://scripts/fx/fx_warm.gd").start(self, [cls]))
	if args.has("shots"):
		_shots = String(args["shots"]).split(",")
	elif args.has("autoshot"):
		_shots = PackedStringArray([args.get("t", "0.6")])


func _skill() -> Dictionary:
	var key: String = args.get("skill", "")
	for s in ch.catalog.get("skills", []):
		if s["key"] == key:
			return s
	push_error("skill_test: no skill '%s' in %s" % [key, ch.catalog["class"]])
	return {}


## Like pet_battle._cast: a skill_combat.json entry with "chain" casts n times at "anim_speed" (--nochain: once).
func _cast_chain(s: Dictionary) -> void:
	var combat: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/skill_combat.json"))
	var c: Dictionary = combat.get(String(ch.catalog["class"]), {}).get(s["key"], {})
	var n: int = 1 if args.has("nochain") else int(c.get("chain", 1))
	if n <= 1:
		_cast(s)
		return
	var sp: float = maxf(1.0, float(c.get("anim_speed", 1.0)))
	var period: float = maxf(0.3, ch.action_duration(ch.attack_action(int(s["action"]))) / sp)
	var pairs: Array = c.get("chain_pairs", [])
	for k in n:
		var sk := s.duplicate()
		sk["anim_speed"] = sp
		sk["chain_k"] = k
		if k < pairs.size():
			sk["pairs"] = int(pairs[k])
		if k == 0:
			_cast(sk)
		else:
			get_tree().create_timer(period * k).timeout.connect(_cast.bind(sk))


func _cast(s: Dictionary) -> void:
	var act := ch.attack_action(int(s["action"]))
	ch.play(act, false)
	ch.action_kps *= maxf(1.0, float(s.get("anim_speed", 1.0)))
	var fx = load("res://scripts/fx/skill_fx.gd").new()
	fx.mu_xform_on_ready = false
	fx.character = ch
	fx_root.add_child(fx)
	fx.global_transform = ch.mu_root.global_transform
	if args.has("seed"):
		fx.rng.seed = int(args["seed"])
	fx.setup()
	if fx.impl != null and "target_node" in fx.impl:
		fx.impl.TARGET = fx.global_transform.affine_inverse() * dummy.global_position
		fx.impl.target_node = dummy
	fx.cast(s)


func _process(delta: float) -> void:
	if args.has("walk"):
		var r := float(args["walk"])
		_walk_a += float(args.get("speed", "2")) / r * delta
		ch.position = Vector3(cos(_walk_a), 0.0, sin(_walk_a)) * r
		ch.rotation.y = atan2(-sin(_walk_a), cos(_walk_a))
	if _t < 0.0:
		_wait -= delta
		if _wait <= 0.0:
			if not args.has("skill"):   # no skill: idle (or --action=N looped) for weapon / wing looks
				_t = 0.0
				if args.has("action") or args.has("walk"):
					ch.play(int(args.get("action", "15")), true)
				return
			var s := _skill()
			if s.is_empty():
				get_tree().quit(1)
				return
			_t = 0.0
			_cast_chain(s)
		return
	_t += delta
	if args.has("perf"):   # test: frame time and live FX object count
		var n := 0
		for c in fx_root.get_children():
			if c is FxLib:
				n += c.objects.size()
		print("perf t=%.2f ms=%.1f objs=%d weapon_fx_ms=%.3f fx_ms=%.3f draws=%d" % [_t, delta * 1000.0, n, MuWeaponFx.prof_usec / 1000.0,
			FxLib.prof_usec / 1000.0, int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))])
		MuWeaponFx.prof_usec = 0
		FxLib.prof_usec = 0
	if ch.action_id >= 0 and not ch.action_loop and ch.action_t >= ch.action_duration(ch.action_id):
		ch.play_idle()
	for c in fx_root.get_children():
		if c is FxLib and c.idle():
			c.queue_free()
	if _shot_i < _shots.size() and _t >= float(_shots[_shot_i]):
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		var path: String = args["autoshot"] if args.has("autoshot") else "%s_%s.png" % [args.get("shot_prefix", "shot"), _shots[_shot_i]]
		img.save_png(path)
		print("skill_test shot ", path, " t=", snappedf(_t, 0.01))
		_shot_i += 1
		if _shot_i >= _shots.size() and not args.has("stay"):
			get_tree().quit()
	elif _shots.is_empty() and _t > float(args.get("quit_at", "4")) and not args.has("stay"):
		get_tree().quit()
