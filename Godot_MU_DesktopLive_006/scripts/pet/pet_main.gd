## MU desktop pet: a full-screen 2.5D MU world over the work area of one screen (never over the taskbar).
## Two display modes (DESIGN2.md):
##   scenery off: transparent overlay on top of all windows, click-through except over the hero; the ground is an
##                invisible plane y = 0 that still receives the actors' shadows.
##   scenery on : a MuTerrain map region fills the view and the window becomes a live wallpaper behind the
##                desktop icons (helper `wallpaper 1`), neither topmost nor click-through.
## World: MU -> Godot as the actors (Basis(RIGHT, -PI/2).scaled(0.01)), Y up, the chosen spot at the origin.
## Camera: perspective, FOV 35, yaw like the client (MU -45 = Godot +45 around Y), pitch from the settings;
## its distance keeps a 1.9 m character `size_px` pixels tall at the focus point.
## The Win32 bits Godot lacks (click-through, no taskbar button, wallpaper parenting, autostart) go through
## tools/mu_pet_helper.exe.
extends Node3D

const CHAR_H_M := 1.9          # metres of a character, mapped to settings.size_px
const FOV := 35.0              # client gluPerspective FOV (ZzzScene.cpp:1573)
const CAM_YAW := PI * 0.25     # client CameraAngle[2] = -45 (MU) -> Godot +45 deg around Y
const SHADOW_AXIS := 45.0      # MuShadow axis_deg so the shear runs along MU +X = Godot +X under this camera
const HERO_H := 2.1
const HERO_HW := 0.55
const EDGE_PX := 6.0           # actors keep this many pixels inside the window
const SLOTS := MuCharacter.SLOTS
const TERRAIN_SCRIPT := "res://scripts/mu_terrain.gd"

var S := PetSettings.new()
var classes: Array = []
var ch: MuCharacter
var cam: Camera3D
var env: Environment
var battle: Node
var terrain = null             # MuTerrain when scenery is on
var ui: Window
var tray: StatusIndicator
var menu: PopupMenu
var fade: ColorRect
var helper := {}
var px_per_m := 120.0          # pixels per metre at the focus distance
var cam_dist := 14.0
var max_dist := 30.0           # actors stay within this distance of the camera
var win_rect := Rect2i()
var home := Vector3.ZERO
var cur_map := ""
var cur_spot := ""
var wallpaper := false
var map_shadow := 1.0          # map factor of the shadow opacity (client: Atlans 0.2)
var hero_light := Color(1, 1, 1)   # BodyLight of the spot (MuTerrain.ambient().spot_light)
var args := {}

var _pt := -1                  # current click-through state sent to the helper (-1 unknown)
var _drag := false
var _drag_off := Vector3.ZERO
var _top_t := 0.0
var _frames := 0
var _elapsed := 0.0
var _shot_done := false
var _shot_i := 0
var _occ_img: Image             # occlusion fade data for the map objects (global shader uniform mu_occ)
var _occ_tex: ImageTexture
var _occ_n := -1


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	S.load_file()
	for k in ["class", "terrain_map:map", "spot", "scenery", "walk", "pitch", "size_px", "shadow_alpha", "wave_size", "home_x", "home_y"]:
		var pair: PackedStringArray = k.split(":")
		var arg := pair[0]
		var key := pair[-1]
		if args.has(arg):           # test overrides (not saved unless something else saves)
			var cur = S.d[key]
			var v: String = args[arg]
			S.d[key] = (v == "1" or v == "true") if cur is bool else (float(v) if cur is float else (int(v) if cur is int else v))
	classes = JSON.parse_string(FileAccess.get_file_as_string("res://data/classes.json"))
	Engine.max_fps = int(S.d["fps"])
	_setup_world()
	_place_window()
	load_class(String(S.d["class"]))
	battle = load("res://scripts/pet/pet_battle.gd").new()
	battle.main = self
	add_child(battle)
	_setup_menu()
	_start_helper()
	apply_mode()
	S.changed.connect(_on_setting)
	if args.has("settings"):
		open_settings.call_deferred()
	if args.has("wave"):
		battle.call_deferred("start_wave", args.get("map", ""))


# ------------------------------------------------------------------ window / camera
func _setup_world() -> void:
	env = Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.glow_enabled = bool(S.d["bloom"])
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	env.glow_hdr_threshold = 1.0
	env.glow_intensity = 0.6
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	cam = Camera3D.new()
	cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	cam.keep_aspect = Camera3D.KEEP_HEIGHT
	cam.fov = FOV
	cam.near = 0.3
	cam.far = 400.0
	add_child(cam)
	var cl := CanvasLayer.new()
	cl.layer = 100
	add_child(cl)
	fade = ColorRect.new()
	fade.color = Color(0, 0, 0, 0)
	fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	cl.add_child(fade)


func screen_id() -> int:
	var s := int(S.d["screen"])
	return s if s >= 0 and s < DisplayServer.get_screen_count() else DisplayServer.get_primary_screen()


## The window covers the work area (usable rect) of the chosen screen: everything but the taskbar.
func _place_window() -> void:
	var sid := screen_id()
	win_rect = DisplayServer.screen_get_usable_rect(sid)
	var w := get_window()
	if wallpaper:
		_helper_cmd("wallpaper 1 %d %d %d %d" % [win_rect.position.x, win_rect.position.y, win_rect.size.x, win_rect.size.y])
	else:
		w.borderless = true
		w.always_on_top = true
		w.transparent = true
		DisplayServer.window_set_current_screen(sid)
		w.size = win_rect.size
		w.position = win_rect.position
	_update_camera()


func _update_camera() -> void:
	var vh := float(win_rect.size.y) if win_rect.size.y > 0 else view_size().y
	px_per_m = float(S.d["size_px"]) / CHAR_H_M
	cam_dist = vh / (px_per_m * 2.0 * tan(deg_to_rad(FOV * 0.5)))
	max_dist = cam_dist * 2.1
	cam.rotation = Vector3(-deg_to_rad(clampf(float(S.d["pitch"]), 5.0, 85.0)), CAM_YAW, 0.0)
	var focus := Vector3(0, ground_y(Vector3.ZERO) + 0.9, 0)
	cam.position = focus + cam.transform.basis.z * cam_dist
	home = home_point()


## Home ground point from the saved screen fractions.
func home_point() -> Vector3:
	var p := ground_at_px(Vector2(float(S.d["home_x"]) * win_rect.size.x, float(S.d["home_y"]) * win_rect.size.y))
	return keep_inside(Vector3.ZERO, p, HERO_H, HERO_HW * 2.0)


func view_size() -> Vector2:
	return get_viewport().get_visible_rect().size


## Screen pixel (window space) of a world point.
func to_px(p: Vector3) -> Vector2:
	return cam.unproject_position(p)


# ------------------------------------------------------------------ ground / visible region
func ground_y(p: Vector3) -> float:
	return terrain.height_at(p) if terrain != null else 0.0


func snap(p: Vector3) -> Vector3:
	p.y = ground_y(p)
	return p


func walkable(p: Vector3) -> bool:
	return terrain == null or terrain.walkable(p)


func in_bounds(p: Vector3) -> bool:
	if terrain == null:
		return true
	var b: AABB = terrain.bounds()
	return p.x >= b.position.x + 0.5 and p.x <= b.end.x - 0.5 and p.z >= b.position.z + 0.5 and p.z <= b.end.z - 0.5


## Ground point seen at window pixel `px` (also outside the window). Rays above the horizon or past max_dist
## end at max_dist (horizontally).
func ground_at_px(px: Vector2) -> Vector3:
	var o := cam.project_ray_origin(px)
	var d := cam.project_ray_normal(px)
	var gy := 0.0
	var p := Vector3.ZERO
	var hit := false
	for i in 3:                       # refine on the terrain height
		if d.y >= -0.01:
			break
		var t := (gy - o.y) / d.y
		p = o + d * t
		hit = true
		if terrain == null:
			break
		gy = ground_y(p)
	var flat := Vector3(d.x, 0, d.z).normalized()
	var cam_flat := Vector3(o.x, 0, o.z)
	if not hit or Vector3(p.x, 0, p.z).distance_to(cam_flat) > max_dist * 0.95:
		p = cam_flat + flat * max_dist * 0.95
	return snap(p)


## True when an actor standing at `p` (height h, half width hw, metres) is fully inside the window.
func inside(p: Vector3, h: float, hw: float) -> bool:
	if cam.is_position_behind(p) or not in_bounds(p):
		return false
	if p.distance_to(cam.global_position) > max_dist:
		return false
	var r := cam.global_transform.basis.x * hw
	var vp := Rect2(Vector2.ZERO, view_size()).grow(-EDGE_PX)
	for q in [p - r, p + r, p - r + Vector3.UP * h, p + r + Vector3.UP * h]:
		if cam.is_position_behind(q) or not vp.has_point(cam.unproject_position(q)):
			return false
	return true


## Moves from `from` towards `to` but never leaves the visible region (once inside) or walks onto blocked
## ground: slides along x / z, then shortens the step. An actor that is still outside walks in freely.
func keep_inside(from: Vector3, to: Vector3, h: float, hw: float) -> Vector3:
	to = snap(to)
	if not inside(from, h, hw):
		return to
	if inside(to, h, hw) and walkable(to):
		return to
	for c in [Vector3(to.x, 0, from.z), Vector3(from.x, 0, to.z)]:
		var q := snap(c)
		if inside(q, h, hw) and walkable(q) and q.distance_to(from) > 0.0005:
			return q
	var a := 0.0
	var b := 1.0
	for i in 8:
		var m := (a + b) * 0.5
		if inside(snap(from.lerp(to, m)), h, hw):
			a = m
		else:
			b = m
	var p := snap(from.lerp(to, a))
	return p if walkable(p) or not walkable(from) else from


## Random visible ground point where an actor of the given size fits (near `near` within `radius` if radius > 0).
func random_ground(rng: RandomNumberGenerator, h: float, hw: float, near := Vector3.ZERO, radius := 0.0) -> Vector3:
	var vs := view_size()
	for i in 40:
		var p: Vector3
		if radius > 0.0:
			if terrain != null and i < 20:
				p = terrain.random_walkable(rng, near, radius)
			else:
				var a := rng.randf() * TAU
				p = near + Vector3(cos(a), 0, sin(a)) * radius * sqrt(rng.randf())
		else:
			p = ground_at_px(Vector2(rng.randf_range(0.05, 0.95) * vs.x, rng.randf_range(0.2, 0.95) * vs.y))
		p = snap(p)
		if inside(p, h, hw) and walkable(p):
			return p
	return keep_inside(home, snap(near) if radius > 0.0 else home, h, hw)


## Yaw that makes an actor face the camera (MU forward is Godot +Z at yaw 0).
func face_cam_yaw() -> float:
	return CAM_YAW


# ------------------------------------------------------------------ display modes
func terrain_maps() -> Array:
	if not ResourceLoader.exists(TERRAIN_SCRIPT):
		return []
	var sc = load(TERRAIN_SCRIPT)
	return sc.maps() if sc != null and sc.has_method("maps") else []


## Valid [map, spot] keys for the settings (default Noria / first spot).
func pick_map(map_key: String, spot_key: String) -> Array:
	var ms := terrain_maps()
	if ms.is_empty():
		return [map_key, spot_key]
	var m: Dictionary = {}
	for e in ms:
		if e["key"] == map_key:
			m = e
	if m.is_empty():
		for e in ms:
			if String(e["key"]).contains("noria"):
				m = e
		if m.is_empty():
			m = ms[0]
	var spots: Array = m.get("spots", [])
	var sk := spot_key
	var ok := sk.begins_with("@")       # test: "@x,y" = any MU tile as the spot (MuTerrain.setup)
	for s in spots:
		ok = ok or s["key"] == sk
	if not ok:
		sk = String(spots[0]["key"]) if not spots.is_empty() else ""
	return [String(m["key"]), sk]


func apply_mode() -> void:
	var on := bool(S.d["scenery"])
	if on:
		var mk := pick_map(String(S.d["map"]), String(S.d["spot"]))
		if terrain == null:
			terrain = load(TERRAIN_SCRIPT).new()
			terrain.name = "Terrain"
			add_child(terrain)
			move_child(terrain, 0)
		_load_spot(mk[0], mk[1])
		get_viewport().transparent_bg = false
		env.background_mode = Environment.BG_COLOR
		if not wallpaper and not args.has("nowallpaper"):
			wallpaper = true
			_pt = -1
			_helper_cmd("wallpaper 1 %d %d %d %d" % [win_rect.position.x, win_rect.position.y, win_rect.size.x, win_rect.size.y])
	else:
		if terrain != null:
			terrain.queue_free()
			terrain = null
		cur_map = ""
		cur_spot = ""
		get_viewport().transparent_bg = true
		env.background_mode = Environment.BG_CLEAR_COLOR
		env.fog_enabled = false
		map_shadow = 1.0
		hero_light = Color(1, 1, 1)
		if ch != null and ch.scene_light != hero_light:
			ch.scene_light = hero_light
			ch.set_effects(bool(S.d["effects"]))
		_hero_shadow()
		if battle != null:
			battle.set_shadows(bool(S.d["shadow"]))
		if wallpaper:
			wallpaper = false
			_helper_cmd("wallpaper 0 %d %d %d %d" % [win_rect.position.x, win_rect.position.y, win_rect.size.x, win_rect.size.y])
			_helper_cmd("tool")
			_helper_cmd("top")
			_pt = -1
		_update_camera()
	if battle != null:
		battle.on_layout()


## (Re)builds the terrain at a map spot and re-grounds the actors.
func _load_spot(map_key: String, spot_key: String) -> void:
	cur_map = map_key
	cur_spot = spot_key
	terrain.setup(map_key, spot_key)
	_apply_ambient()
	_update_camera()


func _apply_ambient() -> void:
	var a: Dictionary = terrain.ambient() if terrain != null else {}
	env.background_color = _col(a.get("clear_color", a.get("clear", Color(0.05, 0.06, 0.08))))
	var fog = a.get("fog", false)
	env.fog_enabled = fog != null and not (fog is bool and not fog)
	if env.fog_enabled:
		env.fog_mode = Environment.FOG_MODE_DEPTH
		env.fog_light_color = _col(a.get("fog_color", fog))
		env.fog_light_energy = 1.0
		env.fog_density = 1.0
		env.fog_depth_begin = float(a.get("fog_start", a.get("fog_begin", max_dist * 1.2)))
		env.fog_depth_end = float(a.get("fog_end", max_dist * 2.5))
		env.fog_sky_affect = 0.0
	map_shadow = float(a.get("shadow_alpha", 1.0))
	hero_light = _col(a.get("spot_light", Color(1, 1, 1))) if terrain != null else Color(1, 1, 1)
	if ch != null:
		ch.scene_light = hero_light
		ch.set_effects(bool(S.d["effects"]))     # rebuilds the materials with the new BodyLight
		_hero_shadow()
	if battle != null:
		battle.set_shadows(bool(S.d["shadow"]))


func _col(v) -> Color:
	if v is Color:
		return v
	if v is Array and v.size() >= 3:
		return Color(float(v[0]), float(v[1]), float(v[2]), float(v[3]) if v.size() > 3 else 1.0)
	if v is String:
		return Color(v)
	return Color(0.05, 0.06, 0.08)


## Walk mode: fades to black, loads another map spot, fades back. Returns when done.
func travel(map_key: String, spot_key: String) -> void:
	if terrain == null:
		return
	var tw := create_tween()
	tw.tween_property(fade, "color:a", 1.0, 0.8)
	await tw.finished
	_load_spot(map_key, spot_key)
	if battle != null:
		battle.on_layout()
	await get_tree().process_frame
	await get_tree().process_frame
	var tw2 := create_tween()
	tw2.tween_property(fade, "color:a", 0.0, 0.8)
	await tw2.finished


# ------------------------------------------------------------------ character
func load_class(cls: String) -> void:
	if ch != null:
		ch.queue_free()
		ch = null
	FxLib.tex_files = PackedStringArray(["textures_MON.mub", "textures_%s.mub" % cls])  # MON first: keeps alpha of TGA bitmaps
	FxLib._tex.clear()
	S.d["class"] = cls
	ch = MuCharacter.new()
	ch.data_dir = "res://data/"
	ch.catalog_file = "res://data/classes/%s/catalog.json" % cls
	ch.name = "Hero"
	add_child(ch)
	ch.setup()
	var eq := S.equip_of(cls)
	var lv := S.levels_of(cls)
	for slot in SLOTS:
		if eq.has(slot) and (eq[slot] == "" or not ch.item(eq[slot]).is_empty()):
			ch.equip(slot, eq[slot])
		if lv.has(slot):
			ch.set_level(slot, int(lv[slot]))
	ch.scene_light = hero_light
	ch.set_effects(bool(S.d["effects"]))
	_hero_shadow()
	ch.position = home
	ch.rotation.y = face_cam_yaw() + deg_to_rad(float(S.d["hero_yaw"]))
	ch.play_idle()
	if battle != null:
		battle.on_hero_changed()


func shadow_alpha() -> float:
	return float(S.d["shadow_alpha"]) * map_shadow


func shadow_opts() -> Dictionary:
	return {"axis_deg": SHADOW_AXIS, "alpha": shadow_alpha()}


func _hero_shadow() -> void:
	if ch == null:
		return
	var sh := ch.enable_shadow(bool(S.d["shadow"]), shadow_opts())
	if sh != null:
		sh.set_shadow_alpha(shadow_alpha())


func equip(slot: String, id: String) -> void:
	ch.equip(slot, id)
	if ch.shadow != null:
		ch.shadow.refresh()
	S.equip_of(String(S.d["class"]))[slot] = id
	S.save()


func set_level(slot: String, lvl: int) -> void:
	ch.set_level(slot, lvl)
	S.levels_of(String(S.d["class"]))[slot] = lvl
	S.save()


func _on_setting(k: String) -> void:
	match k:
		"size_px", "screen":
			_place_window()
			if battle:
				battle.on_layout()
		"home_x", "home_y":
			home = home_point()
		"pitch":
			_update_camera()
			if battle:
				battle.on_layout()
		"bloom":
			env.glow_enabled = bool(S.d["bloom"])
		"effects":
			ch.set_effects(bool(S.d["effects"]))
		"shadow", "shadow_alpha":
			_hero_shadow()
			if battle:
				battle.set_shadows(bool(S.d["shadow"]))
		"fps":
			Engine.max_fps = int(S.d["fps"])
		"scenery":
			apply_mode()
		"map", "spot":
			if terrain != null:
				var mk := pick_map(String(S.d["map"]), String(S.d["spot"]))
				_load_spot(mk[0], mk[1])
				if battle:
					battle.on_layout()
		"walk":
			if battle:
				battle.on_walk_mode()
		"autostart":
			_helper_cmd("autostart " + (OS.get_executable_path() if bool(S.d["autostart"]) else "off"))


# ------------------------------------------------------------------ helper process (Win32 styles)
func _helper_path() -> String:
	var p := OS.get_executable_path().get_base_dir().path_join("mu_pet_helper.exe")
	if FileAccess.file_exists(p):
		return p
	p = ProjectSettings.globalize_path("res://tools/mu_pet_helper.exe")
	return p if FileAccess.file_exists(p) else ""


func _start_helper() -> void:
	var path := _helper_path()
	if path == "" or args.has("nohelper"):
		return
	var hw := DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE)
	helper = OS.execute_with_pipe(path, [str(hw), "tool", "top"], false)
	_set_click_through(true)


func _helper_cmd(c: String) -> void:
	if helper.is_empty():
		return
	var io: FileAccess = helper["stdio"]
	io.store_string(c + "\n")
	io.flush()


func _set_click_through(on: bool) -> void:
	var v := 1 if on else 0
	if v == _pt:
		return
	_pt = v
	_helper_cmd("pt %d" % v)


## Window-space rectangle covering the character (for mouse interaction).
func hero_rect() -> Rect2:
	if ch == null:
		return Rect2()
	return actor_rect(ch.global_position, HERO_H, HERO_HW)


## Screen rect (window pixels) of an actor standing at p: its footprint box (half width hw) up to height h.
func actor_rect(p: Vector3, h: float, hw: float) -> Rect2:
	var r := cam.global_transform.basis.x * hw
	var f := cam.global_transform.basis.z * hw
	var rc := Rect2(to_px(p), Vector2.ZERO)
	for q in [p - r - f, p + r - f, p - r + f, p + r + f]:
		rc = rc.expand(to_px(q)).expand(to_px(q + Vector3.UP * h))
	return rc


## Occlusion fade (not in the client*): map objects nearer to the camera than the hero or a monster are thinned out
## with a screen-door dither inside an ellipse around that actor (shaders/mu_terrain_obj.gdshaderinc mu_occ_keep),
## so trees and walls in front of the play area never hide the fight. Off in transparent mode.
const OCC_MAX := 16
const OCC_KEEP := 0.22         # fraction of the occluder's pixels kept at the ellipse centre
const OCC_DEPTH_GAP := 0.6     # m: only objects at least this much nearer than the actor's centre fade
const OCC_MIN_H := 0.4         # m above the actor's feet: lower object parts (flowers, stones, floor) never fade


func _update_occluders() -> void:
	var acts := []
	if terrain != null and ch != null:
		acts.append([ch.global_position, HERO_H, HERO_HW])
		if battle != null:
			for m in battle.alive():
				acts.append([m.global_position, battle._mon_h(m.def), battle._mon_hw(m.def)])
	if acts.is_empty():
		if _occ_n != 0:
			_occ_n = 0
			RenderingServer.global_shader_parameter_set("mu_occ_n", 0)
		return
	if _occ_img == null:
		_occ_img = Image.create(OCC_MAX, 2, false, Image.FORMAT_RGBAF)
		_occ_tex = ImageTexture.create_from_image(_occ_img)
		RenderingServer.global_shader_parameter_set("mu_occ", _occ_tex)
	var vs := view_size()
	var inv := cam.global_transform.affine_inverse()
	var n := 0
	for a in acts:
		if n >= OCC_MAX:
			break
		var p: Vector3 = a[0]
		var h: float = a[1]
		var c := p + Vector3.UP * h * 0.5
		if cam.is_position_behind(c):
			continue
		var rc := actor_rect(p, h, a[2])
		var rad := rc.size * 0.5 * 1.3 + Vector2(18, 18)
		_occ_img.set_pixel(n, 0, Color((rc.position.x + rc.size.x * 0.5) / vs.x, (rc.position.y + rc.size.y * 0.5) / vs.y,
				rad.x / vs.x, rad.y / vs.y))
		_occ_img.set_pixel(n, 1, Color(-(inv * c).z - OCC_DEPTH_GAP, OCC_KEEP, p.y + OCC_MIN_H, 0))
		n += 1
	_occ_tex.update(_occ_img)
	if n != _occ_n:
		_occ_n = n
		RenderingServer.global_shader_parameter_set("mu_occ_n", n)


func is_dragging() -> bool:
	return _drag


# ------------------------------------------------------------------ menus
func _setup_menu() -> void:
	menu = PopupMenu.new()
	menu.add_item("Cài đặt…", 0)
	menu.add_item("Gọi đợt quái ngay", 1)
	menu.add_check_item("Tự động gọi quái", 2)
	menu.add_check_item("Phong cảnh MU (hình nền động)", 3)
	menu.add_check_item("Chế độ dạo chơi", 4)
	menu.add_separator()
	menu.add_item("Thoát", 9)
	menu.id_pressed.connect(_on_menu)
	menu.about_to_popup.connect(func():
		menu.set_item_checked(menu.get_item_index(2), bool(S.d["waves"]))
		menu.set_item_checked(menu.get_item_index(3), bool(S.d["scenery"]))
		menu.set_item_checked(menu.get_item_index(4), bool(S.d["walk"])))
	add_child(menu)
	tray = StatusIndicator.new()
	tray.tooltip = "MU Desktop Live"
	var icon_path := "res://branding/icon.png"
	if ResourceLoader.exists(icon_path):
		var img: Image = (load(icon_path) as Texture2D).get_image()
		img.resize(32, 32, Image.INTERPOLATE_LANCZOS)
		tray.icon = ImageTexture.create_from_image(img)
	add_child(tray)
	tray.menu = tray.get_path_to(menu)
	tray.pressed.connect(func(button: int, _pos: Vector2i):
		if button == MOUSE_BUTTON_LEFT:
			open_settings())


func _on_menu(id: int) -> void:
	match id:
		0:
			open_settings()
		1:
			battle.start_wave("")
		2:
			S.set_v("waves", not bool(S.d["waves"]))
		3:
			S.set_v("scenery", not bool(S.d["scenery"]))
		4:
			S.set_v("walk", not bool(S.d["walk"]))
		9:
			quit()


func open_settings() -> void:
	if ui == null or not is_instance_valid(ui):
		ui = load("res://scripts/pet/pet_settings_ui.gd").new()
		ui.main = self
		add_child(ui)
	ui.show()
	ui.grab_focus()


func quit() -> void:
	_helper_cmd("quit")
	get_tree().quit()


# ------------------------------------------------------------------ frame
func _process(delta: float) -> void:
	_frames += 1
	if not wallpaper:
		# click-through except over the character (so it can be dragged / right-clicked)
		var mp := Vector2(DisplayServer.mouse_get_position() - win_rect.position)
		var over := hero_rect().grow(6).has_point(mp)
		_set_click_through(not (over or _drag))
		_top_t += delta
		if _top_t > 5.0:
			_top_t = 0.0
			_helper_cmd("top")
	_elapsed += delta
	_update_occluders()
	if args.has("print_hero") and _frames % 60 == 0:   # test: hero rect in screen pixels, for Win32 probes
		var hr := hero_rect()
		print("hero_rect %d %d %d %d mode=%s" % [hr.position.x + win_rect.position.x, hr.position.y + win_rect.position.y, hr.size.x, hr.size.y, "wallpaper" if wallpaper else "overlay"])
		print("  hero=%s inside=%s walk=%s home=%s home_in=%s home_walk=%s cam=%s vp=%s win=%s" % [ch.position, inside(ch.position, HERO_H, HERO_HW), walkable(ch.position), home, inside(home, HERO_H, HERO_HW), walkable(home), cam.position, view_size(), get_window().size])
	if args.has("quit_at") and _elapsed >= float(args["quit_at"]):
		quit()
	if args.has("toggle_at"):      # test: --toggle_at=20,35 switches the display mode at runtime at those seconds
		var tt: PackedStringArray = String(args["toggle_at"]).split(",")
		var done := int(args.get("_toggled", "0"))
		if done < tt.size() and _elapsed >= float(tt[done]):
			args["_toggled"] = str(done + 1)
			S.set_v("scenery", not bool(S.d["scenery"]))
	if args.has("autoshot") and _elapsed >= float(args.get("t", "3")) and not _shot_done:
		_shot_done = true
		_autoshot()
	if args.has("shots"):          # --shots=4,6,8 --shot_prefix=D:/x/s  -> s_4.png ... then quit
		var ts: PackedStringArray = String(args["shots"]).split(",")
		if _shot_i < ts.size() and _elapsed >= float(ts[_shot_i]):
			var img := get_viewport().get_texture().get_image()
			img.save_png("%s_%s.png" % [args.get("shot_prefix", "shot"), ts[_shot_i]])
			_shot_i += 1
			if _shot_i >= ts.size() and not args.has("stay"):
				quit()


func _autoshot() -> void:
	var img := get_viewport().get_texture().get_image()
	img.save_png(String(args["autoshot"]))
	print("autoshot ", args["autoshot"], " ", img.get_size())
	if not args.has("stay"):
		quit()


func _input(e: InputEvent) -> void:
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		var over := hero_rect().grow(6).has_point(mb.position)
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed and over:
				_drag = true
				var g := _ground_under(mb.position)
				_drag_off = Vector3(ch.position.x - g.x, 0, ch.position.z - g.z)
			elif not mb.pressed and _drag:
				_drag = false
				var px := to_px(ch.global_position)
				S.d["home_y"] = clampf(px.y / view_size().y, 0.05, 0.98)
				S.set_v("home_x", clampf(px.x / view_size().x, 0.02, 0.98))
			if mb.double_click and over:
				battle.hero_flourish()
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed and over:
			menu.position = DisplayServer.mouse_get_position()
			menu.popup()
		elif over and mb.pressed and mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			var f := 1.08 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.08
			S.set_v("size_px", int(clampf(float(S.d["size_px"]) * f, 90.0, 900.0)))
	elif e is InputEventMouseMotion and _drag:
		var g := _ground_under((e as InputEventMouseMotion).position) + _drag_off
		ch.position = keep_inside(ch.position, g, HERO_H, HERO_HW)
		home = ch.position


## Ground point under a window pixel, on the plane at the hero's feet height (drag on the ground plane).
func _ground_under(px: Vector2) -> Vector3:
	var o := cam.project_ray_origin(px)
	var d := cam.project_ray_normal(px)
	var gy := ch.position.y if ch != null else 0.0
	if d.y < -0.01:
		var p := o + d * ((gy - o.y) / d.y)
		if p.distance_to(o) < max_dist:
			return p
	return ground_at_px(px)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		quit()
