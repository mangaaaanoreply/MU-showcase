## MU character build previewer (one class per sub-project; data/ from _analysis/export_builder.py).
## Left panel: pick every equipment slot + its level, pick a skill and cast it.
## Keys: Space pause, E MU effects, G bloom, B MU ground shadow, M client gamma, A auto-rotate, R reset camera, S showcase (idle 5 s -> all skills),
##       Enter cast selected skill, T/F1 hide ALL text + panel, U hide panel only, H help line, F12 4K screenshot, Esc quit.
## Mouse: left-drag rotate, right/middle-drag pan, wheel zoom (outside the panel).
## Command line: --nohud  --autoshot=<png> [--frames=N] [--skill=<key>] [--t=<sec>] [--yaw=<deg>] [--level=<n>]
##               [--equip=slot:id,slot:id] [--showcase] [--shadow=0|1] [--gamma=0|1] [--bloom=0|1]
## Dev only: --seed=<n> (fx RNG), --target=x,y,z (MU-local target feet, red marker), --target_vel=x,y,z (MU units/s:
##           the marker moves and is the live target_node), --dist=<m> --look=x,y,z (Godot m) --pitch=<deg> camera,
##           --probe=<sec> (headless ok: print the ticks at which effect objects are near the target, then quit).
extends Node3D

var ch: MuCharacter
var fx: Node
var cam: Camera3D
var env: Environment
var yaw := 14.0
var pitch := 7.0
var dist := 5.4
var target := Vector3(0, 1.12, 0)
var auto_rot := false
var help := true
var show_text := true
var show_panel := true
var args := {}
var frame := 0
var _tgt_node: Node3D
var _tgt_vel := Vector3.ZERO      # Godot m/s
var _ground_mat: StandardMaterial3D
var _blob: MeshInstance3D
var shadow_check: CheckBox
var gamma_check: CheckBox
const BG := Color(0.07, 0.08, 0.11)
const GROUND := Color(0.16, 0.17, 0.21)

var hud: Label
var panel: PanelContainer
var slot_opts := {}
var slot_lvls := {}
var skill_opt: OptionButton
var fx_check: CheckBox
var showcase := false
var _show_i := -1
var _show_wait := 0.0

const SLOT_VN := {"helm": "Mũ", "armor": "Áo giáp", "pants": "Quần", "gloves": "Găng tay", "boots": "Giày",
	"right": "Tay phải", "left": "Tay trái", "wing": "Cánh"}


func _ready() -> void:
	for a in OS.get_cmdline_args() + OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	_setup_world()
	set_client_gamma(args.get("gamma", "1") != "0")
	env.glow_enabled = args.get("bloom", "0") == "1"
	ch = MuCharacter.new()
	add_child(ch)
	ch.setup()
	set_shadow(args.get("shadow", "1") != "0")
	fx = load("res://scripts/fx/skill_fx.gd").new()
	add_child(fx)
	fx.character = ch
	fx.setup()
	if args.has("seed"):
		fx.rng.seed = int(args["seed"])
	if args.has("target") or args.has("target_vel"):
		_dev_target()
	if args.has("level"):
		for s in MuCharacter.SLOTS:
			ch.set_level(s, int(args["level"]))
	if args.has("equip"):
		for pair in String(args["equip"]).split(","):
			var p := pair.split(":")
			if p.size() == 2:
				ch.equip(p[0], p[1])
		ch.play_idle()
	_build_ui()
	if args.has("yaw"):
		yaw = float(args["yaw"])
	if args.has("pitch"):
		pitch = float(args["pitch"])
	if args.has("dist"):
		dist = float(args["dist"])
	if args.has("look"):
		target = _vec(args["look"])
	if args.has("nohud"):
		show_text = false
	if args.has("skill"):
		cast(args["skill"])
		if args.has("probe"):
			_probe(float(args["probe"]))
			get_tree().quit()
			return
	if args.has("showcase"):
		start_showcase()
	if args.has("t"):
		_advance(float(args["t"]))
		if args.has("autoshot"):
			ch.paused = true
			fx.paused = true
	_update_cam()


func _advance(sec: float) -> void:
	var step := 1.0 / 60.0
	var t := 0.0
	while t < sec:
		ch._process(step)
		fx._process(step)
		_move_target(step)
		_tick_showcase(step)
		t += step


# ------------------------------------------------------------------ dev: target / probe
static func _vec(s: String) -> Vector3:
	var p := s.split(",")
	return Vector3(float(p[0]), float(p[1]), float(p[2])) if p.size() == 3 else Vector3.ZERO


## Red marker at the MU-local target (fx space); with --target_vel it moves and is handed over as target_node.
func _dev_target() -> void:
	var v := _vec(args.get("target", "0,-500,0"))
	if fx.impl:
		fx.impl.TARGET = v
	_tgt_node = MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.35
	cm.bottom_radius = 0.35
	cm.height = 0.02
	_tgt_node.mesh = cm
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(1, 0.1, 0.1)
	_tgt_node.material_override = m
	var pole := MeshInstance3D.new()
	var pm := CylinderMesh.new()
	pm.top_radius = 0.03
	pm.bottom_radius = 0.03
	pm.height = 1.5
	pole.mesh = pm
	pole.position.y = 0.75
	pole.material_override = m
	_tgt_node.add_child(pole)
	add_child(_tgt_node)
	_tgt_node.global_position = fx.global_transform * v
	if args.has("target_vel"):
		_tgt_vel = fx.global_transform.basis * _vec(args["target_vel"])
		if fx.impl:
			fx.impl.target_node = _tgt_node


func _move_target(delta: float) -> void:
	if _tgt_node and not ch.paused:
		_tgt_node.global_position += _tgt_vel * delta


## Step the cast tick by tick; print "time:count" for ticks where effect objects (or a beam's end) are within
## 120 units (horizontal) of the target and below z 300.
func _probe(sec: float) -> void:
	var hits := []
	for n in int(sec * 25.0):
		ch._process(FxLib.TICK)
		fx._process(FxLib.TICK)
		_move_target(FxLib.TICK)
		var t: Vector3 = fx.impl.target_now() if fx.impl and "TARGET" in fx.impl else Vector3(0, -500, 0)
		var near := 0
		for o in fx.objects:
			var ps: Array = [o["pos"]]
			var pts = o.get("points")
			if pts is PackedVector3Array and pts.size() > 1:
				ps += [pts[0], pts[pts.size() - 1]]
			for p in ps:
				if Vector2(p.x - t.x, p.y - t.y).length() < 120.0 and p.z < 300.0:
					near += 1
					break
		if near > 0:
			hits.append("%.2f:%d" % [(n + 1) * FxLib.TICK, near])
	print("PROBE %s target=%s %s" % [args["skill"], args.get("target", "default"), " ".join(hits)])


# ------------------------------------------------------------------ world
func _setup_world() -> void:
	env = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.07, 0.08, 0.11)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.glow_enabled = false
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	env.glow_hdr_threshold = 1.0
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(80, 80)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	gm.albedo_color = GROUND
	ground.material_override = gm
	_ground_mat = gm
	add_child(ground)
	var shadow := MeshInstance3D.new()
	var sm := PlaneMesh.new()
	sm.size = Vector2(1.3, 1.3)
	shadow.mesh = sm
	shadow.position.y = 0.002
	var shm := StandardMaterial3D.new()
	shm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	shm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	shm.albedo_texture = _blob_texture()
	shadow.material_override = shm
	add_child(shadow)
	_blob = shadow
	cam = Camera3D.new()
	cam.fov = 38
	cam.far = 200
	add_child(cam)


## MU planar shadow (MuShadow, client RenderBodyShadow) instead of the soft blob.
func set_shadow(on: bool) -> void:
	ch.enable_shadow(on)
	_blob.visible = not on
	if shadow_check:
		shadow_check.set_pressed_no_signal(on)


## Client colour space: MU shaders blend raw 8-bit values like the OpenGL client (MuGamma). The background and
## ground colours are pre-encoded so they look the same either way.
func set_client_gamma(on: bool) -> void:
	MuGamma.set_client_gamma(env, on)
	env.background_color = MuGamma.raw_color(BG)
	_ground_mat.albedo_color = MuGamma.raw_color(GROUND)
	if gamma_check:
		gamma_check.set_pressed_no_signal(on)


func _blob_texture() -> Texture2D:
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	for y in 64:
		for x in 64:
			var d := Vector2(x - 31.5, y - 31.5).length() / 32.0
			img.set_pixel(x, y, Color(0, 0, 0, clampf(1.0 - d, 0.0, 1.0) * 0.7))
	return ImageTexture.create_from_image(img)


# ------------------------------------------------------------------ UI
func _build_ui() -> void:
	var theme := Theme.new()
	theme.default_font_size = 34
	var layer := CanvasLayer.new()
	add_child(layer)
	var rootc := Control.new()
	rootc.set_anchors_preset(Control.PRESET_FULL_RECT)
	rootc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rootc.theme = theme
	layer.add_child(rootc)

	hud = Label.new()
	hud.position = Vector2(30, 1990)
	hud.size = Vector2(3780, 150)
	hud.autowrap_mode = TextServer.AUTOWRAP_WORD
	hud.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	hud.grow_vertical = Control.GROW_DIRECTION_BEGIN
	hud.add_theme_font_size_override("font_size", 30)
	hud.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	rootc.add_child(hud)

	panel = PanelContainer.new()
	panel.position = Vector2(24, 24)
	panel.custom_minimum_size = Vector2(1000, 0)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.03, 0.04, 0.07, 0.78)
	sb.set_corner_radius_all(14)
	sb.set_content_margin_all(22)
	sb.border_color = Color(0.25, 0.5, 1.0, 0.6)
	sb.set_border_width_all(2)
	panel.add_theme_stylebox_override("panel", sb)
	rootc.add_child(panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	panel.add_child(v)
	var title := Label.new()
	title.text = "%s · %s (cấp 4: %s)" % [ch.catalog["name_vn"], ch.catalog["name_en"], ch.catalog["fourth"]]
	title.add_theme_font_size_override("font_size", 42)
	title.add_theme_color_override("font_color", Color(0.6, 0.8, 1.0))
	v.add_child(title)

	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 8)
	v.add_child(grid)
	for slot in MuCharacter.SLOTS:
		var items: Array = ch.catalog["slots"].get(slot, [])
		if items.is_empty() and slot == "helm":
			continue
		var l := Label.new()
		l.text = SLOT_VN[slot]
		l.custom_minimum_size = Vector2(190, 0)
		grid.add_child(l)
		var ob := OptionButton.new()
		ob.custom_minimum_size = Vector2(600, 0)
		ob.clip_text = true
		ob.fit_to_longest_item = false
		ob.add_item("— Không —")
		ob.set_item_metadata(0, "")
		var cur: Dictionary = ch.equipped.get(slot, {})
		for i in items.size():
			ob.add_item(items[i]["name"])
			ob.set_item_metadata(i + 1, items[i]["id"])
			if not cur.is_empty() and cur["id"] == items[i]["id"]:
				ob.select(i + 1)
		ob.item_selected.connect(_on_item.bind(slot, ob))
		ob.get_popup().max_size = Vector2i(900, 1500)
		grid.add_child(ob)
		slot_opts[slot] = ob
		var sp := SpinBox.new()
		sp.min_value = 0
		sp.max_value = 15
		sp.value = ch.levels[slot]
		sp.prefix = "+"
		sp.custom_minimum_size = Vector2(150, 0)
		sp.value_changed.connect(func(x): ch.set_level(slot, int(x)))
		grid.add_child(sp)
		slot_lvls[slot] = sp

	var row := HBoxContainer.new()
	v.add_child(row)
	var all_l := Label.new()
	all_l.text = "Cấp toàn bộ"
	row.add_child(all_l)
	var all_s := HSlider.new()
	all_s.min_value = 0
	all_s.max_value = 15
	all_s.value = 15
	all_s.custom_minimum_size = Vector2(520, 40)
	all_s.value_changed.connect(_on_all_level)
	row.add_child(all_s)

	v.add_child(HSeparator.new())
	var row2 := HBoxContainer.new()
	v.add_child(row2)
	skill_opt = OptionButton.new()
	skill_opt.custom_minimum_size = Vector2(560, 0)
	for s in ch.catalog.get("skills", []):
		skill_opt.add_item("%s (%s)%s" % [s["vn"], s["en"], "" if s.get("source", "client") == "client" else " *"])
	row2.add_child(skill_opt)
	var cast_b := Button.new()
	cast_b.text = "Thi triển"
	cast_b.pressed.connect(_cast_selected)
	row2.add_child(cast_b)
	var show_b := Button.new()
	show_b.text = "Trình diễn"
	show_b.pressed.connect(start_showcase)
	row2.add_child(show_b)

	var row3 := HBoxContainer.new()
	v.add_child(row3)
	fx_check = CheckBox.new()
	fx_check.text = "Hiệu ứng MU"
	fx_check.button_pressed = true
	fx_check.toggled.connect(func(on): ch.set_effects(on))
	row3.add_child(fx_check)
	var bloom := CheckBox.new()
	bloom.text = "Bloom"
	bloom.button_pressed = env.glow_enabled
	bloom.toggled.connect(func(on): env.glow_enabled = on)
	row3.add_child(bloom)
	shadow_check = CheckBox.new()
	shadow_check.text = "Bóng MU"
	shadow_check.button_pressed = ch.shadow != null and ch.shadow.enabled
	shadow_check.toggled.connect(set_shadow)
	row3.add_child(shadow_check)
	gamma_check = CheckBox.new()
	gamma_check.text = "Gamma MU"
	gamma_check.button_pressed = MuGamma.enabled
	gamma_check.toggled.connect(set_client_gamma)
	row3.add_child(gamma_check)
	var rot := CheckBox.new()
	rot.text = "Tự xoay"
	rot.toggled.connect(func(on): auto_rot = on)
	row3.add_child(rot)
	var note := Label.new()
	note.text = "* hiệu ứng ước lượng (không có trong mã nguồn client)"
	note.add_theme_font_size_override("font_size", 26)
	note.add_theme_color_override("font_color", Color(0.7, 0.7, 0.75))
	v.add_child(note)


func _cast_selected() -> void:
	if skill_opt.selected >= 0:
		cast(ch.catalog["skills"][skill_opt.selected]["key"])


func _on_item(idx: int, slot: String, ob: OptionButton) -> void:
	ch.equip(slot, String(ob.get_item_metadata(idx)))
	ob.release_focus()


func _on_all_level(x: float) -> void:
	for s in MuCharacter.SLOTS:
		ch.set_level(s, int(x))
		if slot_lvls.has(s):
			slot_lvls[s].set_value_no_signal(int(x))


# ------------------------------------------------------------------ skills
func skill(key: String) -> Dictionary:
	for s in ch.catalog.get("skills", []):
		if s["key"] == key:
			return s
	return {}


func cast(key: String) -> void:
	var s := skill(key)
	if s.is_empty():
		return
	ch.play(skill_action(s), false)
	fx.cast(s)


## Ground action, or "action_fly" when wings are worn and the skill defines one.
func skill_action(s: Dictionary) -> int:
	if ch.has_wing() and s.has("action_fly"):
		return int(s["action_fly"])
	return int(s["action"])


func start_showcase() -> void:
	showcase = true
	_show_i = -1
	_show_wait = 5.0
	ch.play_idle()


func _tick_showcase(delta: float) -> void:
	if not showcase:
		return
	_show_wait -= delta
	if _show_wait > 0.0:
		return
	var skills: Array = ch.catalog.get("skills", [])
	_show_i += 1
	if _show_i >= skills.size():
		_show_i = -1
		_show_wait = 5.0
		return
	cast(skills[_show_i]["key"])
	_show_wait = ch.action_duration(skill_action(skills[_show_i])) + float(skills[_show_i].get("tail", 1.0))


# ------------------------------------------------------------------ frame
func _update_cam() -> void:
	var p := deg_to_rad(pitch)
	var y := deg_to_rad(yaw)
	cam.position = target + dist * Vector3(sin(y) * cos(p), sin(p), cos(y) * cos(p))
	cam.look_at(target)


func _process(delta: float) -> void:
	if not ch.paused:
		_tick_showcase(delta)
		_move_target(delta)
	if auto_rot:
		yaw += delta * 20.0
		_update_cam()
	frame += 1
	var parts := []
	for s in MuCharacter.SLOTS:
		var it: Dictionary = ch.equipped.get(s, {})
		if not it.is_empty():
			parts.append("%s +%d" % [it["name"], ch.levels[s]])
	var t := "%s\n%d fps%s" % [" · ".join(parts), Engine.get_frames_per_second(), "   ·   TRÌNH DIỄN" if showcase else ""]
	if help:
		t += "\nT/F1 ẩn chữ · U ẩn bảng · Space dừng · E hiệu ứng · G bloom · B bóng · M gamma · A xoay · R camera · S trình diễn · F12 chụp 4K"
	hud.text = t
	hud.visible = show_text
	panel.visible = show_text and show_panel
	if args.has("autoshot") and frame == int(args.get("frames", "30")):
		hud.visible = args.has("hud") and show_text
		panel.visible = args.has("hud") and show_text and show_panel
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(args["autoshot"])
		get_tree().quit()


func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventMouseMotion:
		if e.button_mask & MOUSE_BUTTON_MASK_LEFT:
			yaw -= e.relative.x * 0.4
			pitch = clampf(pitch + e.relative.y * 0.3, -15, 80)
			_update_cam()
		elif e.button_mask & (MOUSE_BUTTON_MASK_RIGHT | MOUSE_BUTTON_MASK_MIDDLE):
			var b := cam.global_transform.basis
			target += (-b.x * e.relative.x + b.y * e.relative.y) * dist * 0.0012
			_update_cam()
	elif e is InputEventMouseButton and e.pressed:
		if e.button_index == MOUSE_BUTTON_WHEEL_UP:
			dist = maxf(dist * 0.9, 0.8); _update_cam()
		elif e.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			dist = minf(dist / 0.9, 30.0); _update_cam()
	elif e is InputEventKey and e.pressed and not e.echo:
		match e.keycode:
			KEY_ESCAPE: get_tree().quit()
			KEY_SPACE: ch.paused = not ch.paused; fx.paused = ch.paused
			KEY_E: fx_check.button_pressed = not fx_check.button_pressed
			KEY_G: env.glow_enabled = not env.glow_enabled
			KEY_B: set_shadow(not (ch.shadow != null and ch.shadow.enabled))
			KEY_M: set_client_gamma(not MuGamma.enabled)
			KEY_A: auto_rot = not auto_rot
			KEY_R: yaw = 14; pitch = 7; dist = 5.4; target = Vector3(0, 1.12, 0); _update_cam()
			KEY_S:
				if showcase:
					showcase = false
					ch.play_idle()
				else:
					start_showcase()
			KEY_ENTER:
				if skill_opt.selected >= 0:
					cast(ch.catalog["skills"][skill_opt.selected]["key"])
			KEY_H: help = not help
			KEY_U: show_panel = not show_panel
			KEY_T, KEY_F1: show_text = not show_text
			KEY_F12:
				var path := "user://MU_4K_%d.png" % Time.get_unix_time_from_system()
				get_viewport().get_texture().get_image().save_png(path)
				print("saved ", ProjectSettings.globalize_path(path))
