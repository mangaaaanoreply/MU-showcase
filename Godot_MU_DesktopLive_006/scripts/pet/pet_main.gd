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
const BLOOM_FEED := 1.0        # mu_fx_bloom while the bloom setting is on: how far bright light texels go past 1.0
const HERO_HW := 0.55
const EDGE_PX := 6.0           # actors keep this many pixels inside the window
const SLOTS := MuCharacter.SLOTS
const TERRAIN_SCRIPT := "res://scripts/mu_terrain.gd"
const SHOWCASE_GD := "res://scripts/pet/pet_showcase.gd"
const SHOWCASE_START_DELAY := 1.5   # s after start before a saved showcase mode is switched on

var S := PetSettings.new()
var classes: Array = []
var mounts: Array = []          # data/mounts.json (Dark Horse, Fenrir...)
var ch: MuCharacter
var cam: Camera3D
var env: Environment
var battle: Node
var showcase = null            # pet_showcase.gd while the showcase mode is on (5 classes in a row)
var terrain = null             # MuTerrain when scenery is on
var ui: Window
var tray: StatusIndicator
var menu: PopupMenu
var bar_panel: Control          # Android: the on-screen menu (collapsible), instead of a long press on the hero
var bar_checks := {}            # setting key -> CheckButton on that menu
var bar_root: Control           # the menu button + panel (touches there are not hero drags)
var _bar_k := 1.0               # its touch scale
var _bar_show := Callable()     # opens / closes its panel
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
var _perf_t := 0.0
var _perf_n := 0
var _perf_sum := 0.0
var _perf_max := 0.0
var _hitch_us := 0             # --print_hitch: wall clock of the last frame (usec)
var _showcase_gd: GDScript      # pet_showcase.gd, compiled on a worker thread after start (on the main thread its
                                # first load held the frame entering the showcase for ~0.1-0.4 s)


var mobile := OS.has_feature("android")
var _press_t := 0.0             # Android: long press on the hero opens the menu (no right button)
var _press_pos := Vector2.ZERO
var _touches := {}              # Android: finger index -> position, for the two-finger pinch zoom
var _pinch_d := 0.0             # finger distance when the pinch started (0 = no pinch)
var _pinch_px := 0.0            # size_px (showcase: showcase_zoom) when the pinch started


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	S.load_file()
	if args.has("mobile_test"):   # test: run the Android layout on the desktop (portrait window via --resolution)
		mobile = true
		get_viewport().gui_embed_subwindows = true
	if mobile:   # an Android app can't float see-through over other apps: always show the map scenery
		S.d["scenery"] = true
		get_tree().quit_on_go_back = false   # Back closes the settings / opens the menu instead
	for k in ["class", "terrain_map:map", "spot", "scenery", "walk", "pitch", "size_px", "shadow_alpha", "wave_size", "wave_min", "wave_max", "waves", "fps", "shadow",
			"home_x", "home_y", "excellent", "effects", "bloom", "bloom_strength", "hero_yaw", "bar_open", "showcase", "showcase_zoom", "showcase_classes", "showcase_sync", "showcase_sync_kind", "showcase_formation", "screen", "taskbar_hide"]:
		var pair: PackedStringArray = k.split(":")
		var arg := pair[0]
		var key := pair[-1]
		if args.has(arg):           # test overrides (not saved unless something else saves)
			var cur = S.d[key]
			var v: String = args[arg]
			if cur is Array:        # a comma list: --showcase_classes=DK,ELF
				S.d[key] = Array(v.split(",", false))
			else:
				S.d[key] = (v == "1" or v == "true") if cur is bool else (float(v) if cur is float else (int(v) if cur is int else v))
	classes = JSON.parse_string(FileAccess.get_file_as_string("res://data/classes.json"))
	if FileAccess.file_exists("res://data/mounts.json"):
		mounts = JSON.parse_string(FileAccess.get_file_as_string("res://data/mounts.json"))
	Engine.max_fps = int(S.d["fps"])
	_setup_world()
	_place_window()
	load_class(String(S.d["class"]))
	battle = load("res://scripts/pet/pet_battle.gd").new()
	battle.main = self
	add_child(battle)
	_setup_menu()
	if mobile:
		_setup_mobile_bar()
	_start_helper()
	apply_mode()
	S.changed.connect(_on_setting)
	ResourceLoader.load_threaded_request(SHOWCASE_GD)   # compiled meanwhile (_showcase_script)
	if bool(S.d["showcase"]):    # saved on (or --showcase): start in the showcase mode once the app has settled
		_set_orientation(true)   # Android: turn the screen to landscape at once, the row follows after the delay
		# (switching it on in the very first frames, with the map and the window still loading, coincided with a
		# D3D12 device loss on the Intel Iris Xe test laptop in --mobile_test; a switch after 0.5 s never did)
		get_tree().create_timer(SHOWCASE_START_DELAY).timeout.connect(func():
			if bool(S.d["showcase"]):
				set_showcase(true))
	if mobile:   # the Android screen size can settle after start (cutouts, system bars)
		get_viewport().size_changed.connect(func():
			_place_window()
			_place_bar()
			_layout_actors()
			_rebuild_settings())
	if args.has("settings"):
		open_settings.call_deferred()
	if args.has("cfg_dialog"):   # test: --settings --cfg_dialog=save|open shows the configuration file dialog
		get_tree().create_timer(2.0).timeout.connect(func(): ui._cfg_dialog(args["cfg_dialog"] == "save"))
	if args.has("export_settings"):   # test: --export_settings=PATH writes the configuration file at start
		print("export_settings: ", export_settings(String(args["export_settings"])))
	if args.has("import_settings"):   # test: --import_settings=PATH reads one in after 3 s (the world settled)
		get_tree().create_timer(3.0).timeout.connect(func():
			var p := String(args["import_settings"])
			print("import_settings: ", import_settings(FileAccess.get_file_as_string(p) if FileAccess.file_exists(p) else "")))
	if args.has("wave"):
		battle.call_deferred("start_wave", args.get("map", ""))
	if args.has("monster"):         # test: --monster=kundun,medusa spawns those monsters at once
		battle.call_deferred("spawn_keys", String(args["monster"]))


# ------------------------------------------------------------------ window / camera
func _setup_world() -> void:
	env = Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	env.glow_hdr_threshold = 1.0     # opaque passes stay <= 1: only light passes fed by mu_fx() glow
	env.glow_intensity = 0.7
	env.glow_strength = 1.0
	for i in 7:                      # soft, wide halo (the newer clients' bloom), not a tight edge
		env.set_glow_level(i, [0.0, 0.6, 1.0, 1.0, 0.8, 0.0, 0.0][i])
	_apply_bloom()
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


## Bloom setting: the Environment's glow plus the bloom feed of the MU light passes (mu_fx_bloom, mu_gamma.gdshaderinc).
## Works on the transparent overlay too: the halo is added light (alpha stays 0), like the additive passes.
func _apply_bloom() -> void:
	var k := clampf(float(S.d["bloom_strength"]), 0.0, 2.0)   # "bloom_strength" slider: 0 = no halo, 1 = default, 2 = double
	var on := bool(S.d["bloom"]) and k > 0.0
	env.glow_enabled = on
	env.glow_intensity = 0.7 * k
	RenderingServer.global_shader_parameter_set("mu_fx_bloom", BLOOM_FEED * k if on else 0.0)


## Real index of the chosen screen (primary when spanning, or when the saved index no longer exists).
func screen_id() -> int:
	var s := int(S.d["screen"])
	return s if s >= 0 and s < DisplayServer.get_screen_count() else DisplayServer.get_primary_screen()


# ------------------------------------------------------------------ screens (multi-monitor)
## Setting "screen": -1 = primary, >= 0 = that screen, SCREEN_ALL = every screen (one window over the bounding
## box of their work areas; the actors only stand where some monitor shows them, see regions()).
const SCREEN_ALL := -2
const LAYOUT_CHECK_S := 2.0    # s between monitor layout checks (plugged / unplugged / moved)
var _shown: Array = []          # work areas (desktop Rect2i) the window shows; [] or one = a single screen
var _shown_primary := 0         # index in _shown of the primary screen (or of the only one)
var _regions: Array = []        # _shown in viewport pixels (cached for _regions_vs)
var _regions_vs := Vector2(-1, -1)
var _layout_sig := ""
var _layout_t := 0.0
var _row_region := Rect2()      # showcase_region() at the last home change


## Monitors: [{rect: work area Rect2i, size: full size, primary, scale (dpi / 96)}]. Test: --fake_screens=
## x,y,w,h;x,y,w,h (first = primary) replaces the real list for the window, the regions and the settings list.
func screens() -> Array:
	var out := []
	if args.has("fake_screens"):
		for s in String(args["fake_screens"]).split(";", false):
			var v := s.split(",")
			if v.size() >= 4:
				var r := Rect2i(int(v[0]), int(v[1]), int(v[2]), int(v[3]))
				out.append({"rect": r, "size": r.size, "primary": out.is_empty(), "scale": 1.0})
		if not out.is_empty():
			return out
	var prim := DisplayServer.get_primary_screen()
	for i in DisplayServer.get_screen_count():
		out.append({"rect": DisplayServer.screen_get_usable_rect(i), "size": DisplayServer.screen_get_size(i),
				"primary": i == prim, "scale": DisplayServer.screen_get_dpi(i) / 96.0})
	return out


static func primary_of(ss: Array) -> int:
	for i in ss.size():
		if ss[i]["primary"]:
			return i
	return 0


## Work area of the primary screen (the settings window always opens there).
func primary_rect() -> Rect2i:
	var ss := screens()
	return ss[primary_of(ss)]["rect"] if not ss.is_empty() else DisplayServer.screen_get_usable_rect(DisplayServer.get_primary_screen())


## True when the window spans several screens (setting SCREEN_ALL with more than one monitor).
func spanning() -> bool:
	return not mobile and _shown.size() > 1


## Visible parts of the window: one rectangle per shown monitor, in viewport pixels (one = the whole view).
## Spanning unequal monitors leaves dead corners in the bounding box that no monitor shows: nothing stands there.
func regions() -> Array:
	var vs := view_size()
	if _shown.size() <= 1 or win_rect.size.x <= 0 or win_rect.size.y <= 0:
		return [Rect2(Vector2.ZERO, vs)]
	if vs != _regions_vs:
		_regions_vs = vs
		_regions = []
		var k := vs / Vector2(win_rect.size)
		for r: Rect2i in _shown:
			_regions.append(Rect2(Vector2(r.position - win_rect.position) * k, Vector2(r.size) * k))
	return _regions


## True when window pixel `px` is on some monitor (regions grown by `grow`, negative = that far inside).
func on_screen(px: Vector2, grow := 0.0) -> bool:
	for r: Rect2 in regions():
		if r.grow(grow).has_point(px):
			return true
	return false


## True when the whole window rectangle `b` is shown by the monitors (exact for any union of rectangles: every
## cell of the grid cut by the regions' edges inside `b` must lie in some region).
func covered(b: Rect2) -> bool:
	var regs := regions()
	var xs := [b.position.x, b.end.x]
	var ys := [b.position.y, b.end.y]
	for r: Rect2 in regs:
		for x in [r.position.x, r.end.x]:
			if x > b.position.x and x < b.end.x:
				xs.append(x)
		for y in [r.position.y, r.end.y]:
			if y > b.position.y and y < b.end.y:
				ys.append(y)
	xs.sort()
	ys.sort()
	for i in xs.size() - 1:
		for j in ys.size() - 1:
			var c := Vector2((xs[i] + xs[i + 1]) * 0.5, (ys[j] + ys[j + 1]) * 0.5)
			var ok := false
			for r: Rect2 in regs:
				if r.grow(0.01).has_point(c):   # (a shared bezel edge never leaves a float gap)
					ok = true
					break
			if not ok:
				return false
	return true


## Region (viewport pixels) holding `px`, else the nearest one (-1 when there are none).
func region_at(px: Vector2) -> int:
	var regs := regions()
	var best := -1
	var bd := INF
	for i in regs.size():
		var r: Rect2 = regs[i]
		var d := px.distance_to(px.clamp(r.position, r.end))
		if d < bd:
			bd = d
			best = i
	return best


## Region of the showcase row: the one holding the saved home point, else the primary's (the row never spans a bezel).
func showcase_region() -> Rect2:
	var regs := regions()
	if regs.size() == 1:
		return regs[0]
	var hp := Vector2(float(S.d["home_x"]), float(S.d["home_y"])) * view_size()
	for r: Rect2 in regs:
		if r.has_point(hp):
			return r
	return regs[clampi(_shown_primary, 0, regs.size() - 1)]


## Signature of the monitor layout (count + work areas), to notice hotplug / rearranging.
func _screens_sig(ss: Array) -> String:
	var t := ""
	for s in ss:
		t += "%s%s;" % [s["rect"], "p" if s["primary"] else ""]
	return t


## What the window depends on: every screen when spanning, else the count and the chosen screen's work area.
func _layout_key(ss: Array) -> String:
	var sel := int(S.d["screen"])
	if sel == SCREEN_ALL and ss.size() > 1:
		return _screens_sig(ss)
	if ss.is_empty():
		return "0"
	var i := sel if sel >= 0 and sel < ss.size() else primary_of(ss)
	return "%d:%s" % [ss.size(), ss[i]["rect"]]


## Every LAYOUT_CHECK_S: the monitor layout changed -> place the window again and re-lay the actors (and the row).
func _check_layout(delta: float) -> void:
	_layout_t += delta
	if mobile or _layout_t < LAYOUT_CHECK_S:
		return
	_layout_t = 0.0
	if _layout_key(screens()) != _layout_sig:
		if args.has("print_screens"):
			print("screens: layout changed")
		_place_window()
		_layout_actors()


## The window covers the work area (usable rect) of the chosen screen: everything but the taskbar.
## Spanning: the bounding box of every screen's work area (regions() tell which parts are really shown).
func _place_window() -> void:
	var ss := screens()
	_layout_sig = _layout_key(ss)
	var pri := primary_of(ss)
	var sel := int(S.d["screen"])
	_shown = []
	_shown_primary = 0
	_regions_vs = Vector2(-1, -1)
	if sel == SCREEN_ALL and ss.size() > 1:
		for i in ss.size():
			_shown.append(ss[i]["rect"])
		_shown_primary = pri
		win_rect = _shown[0]
		for r: Rect2i in _shown:
			win_rect = win_rect.merge(r)
	else:
		var i := sel if sel >= 0 and sel < ss.size() else pri
		win_rect = ss[i]["rect"] if not ss.is_empty() else DisplayServer.screen_get_usable_rect(screen_id())
	var w := get_window()
	if mobile:   # Android: the app window is the whole screen and can't be moved or resized
		win_rect = Rect2i(Vector2i.ZERO, w.size)
		_shown = []
	elif wallpaper:
		_helper_cmd("wallpaper 1 %d %d %d %d" % [win_rect.position.x, win_rect.position.y, win_rect.size.x, win_rect.size.y])
	else:
		w.borderless = true
		w.always_on_top = true
		w.transparent = true
		if _shown.is_empty() and not args.has("fake_screens"):
			DisplayServer.window_set_current_screen(screen_id())
		w.size = win_rect.size
		w.position = win_rect.position
		_restyle.call_deferred()   # Godot re-styled the window: taskbar button and click-through are gone
	if args.has("print_screens"):
		print("screens: %d %s  setting=%d  window=%s  shown=%s  primary=%d" % [ss.size(), _screens_sig(ss), sel, win_rect, _shown, _shown_primary])
	_update_camera()
	_row_region = showcase_region()


func _update_camera() -> void:
	var vh := float(win_rect.size.y) if win_rect.size.y > 0 else view_size().y
	px_per_m = float(S.d["size_px"]) / CHAR_H_M
	if showcase != null and is_finite(showcase.px_cap):   # the showcase sets its own size (fit x showcase_zoom)
		px_per_m = showcase.px_cap
	if not is_finite(px_per_m) or px_per_m < 1.0:   # never an infinite / NaN camera distance
		px_per_m = maxf(1.0, float(S.d["size_px"]) / CHAR_H_M) if is_finite(float(S.d["size_px"])) else 120.0
	cam_dist = vh / (px_per_m * 2.0 * tan(deg_to_rad(FOV * 0.5)))
	max_dist = cam_dist * 2.1
	cam.rotation = Vector3(-deg_to_rad(clampf(float(S.d["pitch"]), 5.0, 85.0)), CAM_YAW, 0.0)
	var focus := Vector3(0, ground_y(Vector3.ZERO) + 0.9, 0)
	cam.position = focus + cam.transform.basis.z * cam_dist
	home = home_point()


## Home ground point from the saved screen fractions.
## Spanning: a home in a dead corner (between unequal monitors) is clamped into the nearest monitor, and the hero
## is kept inside from the middle of that monitor.
func home_point() -> Vector3:
	var px := Vector2(float(S.d["home_x"]) * win_rect.size.x, float(S.d["home_y"]) * win_rect.size.y)
	var from := Vector3.ZERO
	if spanning():
		var regs := regions()
		px = Vector2(float(S.d["home_x"]), float(S.d["home_y"])) * view_size()
		var r: Rect2 = regs[region_at(px)]
		if not on_screen(px):   # in a dead corner: into that monitor, low enough to leave room for the fights
			var m := Rect2(r.position + r.size * Vector2(0.08, 0.4), r.size * Vector2(0.84, 0.52))
			px = px.clamp(m.position, m.end)
		from = ground_at_px(r.get_center())
	var p := ground_at_px(px)
	return keep_inside(from, p, HERO_H, HERO_HW * 2.0)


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
	var regs := regions()
	if regs.size() == 1:
		var vp := (regs[0] as Rect2).grow(-EDGE_PX)
		for q in [p - r, p + r, p - r + Vector3.UP * h, p + r + Vector3.UP * h]:
			if cam.is_position_behind(q) or not vp.has_point(cam.unproject_position(q)):
				return false
		return true
	# spanning: the actor's whole screen box (plus the edge margin) has to be shown by the monitors
	var box := _stand_box(p, h, hw)
	return box.has_area() and covered(box.grow(EDGE_PX))


## Spanning: part of an actor standing at `p` is in the window but on no monitor (a dead corner).
func in_dead_area(p: Vector3, h: float, hw: float) -> bool:
	if not spanning():
		return false
	var inwin := _stand_box(p, h, hw).intersection(Rect2(Vector2.ZERO, view_size()))
	return inwin.has_area() and not covered(inwin)


## Window rectangle of the upright quad inside() tests (feet +-hw across the view, up to h); empty when a corner
## is behind the camera.
func _stand_box(p: Vector3, h: float, hw: float) -> Rect2:
	var r := cam.global_transform.basis.x * hw
	var box := Rect2()
	var first := true
	for q in [p - r, p + r, p - r + Vector3.UP * h, p + r + Vector3.UP * h]:
		if cam.is_position_behind(q):
			return Rect2()
		var px := cam.unproject_position(q)
		box = Rect2(px, Vector2.ZERO) if first else box.expand(px)
		first = false
	return box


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
	var regs := regions()
	for i in 40:
		var p: Vector3
		if radius > 0.0:
			if terrain != null and i < 20:
				p = terrain.random_walkable(rng, near, radius)
			else:
				var a := rng.randf() * TAU
				p = near + Vector3(cos(a), 0, sin(a)) * radius * sqrt(rng.randf())
		else:   # spanning: a monitor picked by its area, then a point on it
			var vr: Rect2 = regs[0] if regs.size() == 1 else regs[_pick_region(rng, regs)]
			p = ground_at_px(vr.position + Vector2(rng.randf_range(0.05, 0.95) * vr.size.x, rng.randf_range(0.2, 0.95) * vr.size.y))
		p = snap(p)
		if inside(p, h, hw) and walkable(p):
			return p
	return keep_inside(home, snap(near) if radius > 0.0 else home, h, hw)


static func _pick_region(rng: RandomNumberGenerator, regs: Array) -> int:
	var total := 0.0
	for r: Rect2 in regs:
		total += r.get_area()
	var x := rng.randf() * total
	for i in regs.size():
		x -= (regs[i] as Rect2).get_area()
		if x <= 0.0:
			return i
	return regs.size() - 1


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
			_helper_cmd(_tool_cmd())
			_helper_cmd("top")
			_pt = -1
		_update_camera()
	_layout_actors()


## Camera / window / terrain changed: re-place the hero and the monsters (and the showcase row).
func _layout_actors() -> void:
	if battle != null:
		battle.on_layout()
	if showcase != null:
		showcase.layout()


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
	if showcase != null:
		showcase.refresh_look()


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
	_layout_actors()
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
	FxLib.tex_files = _fx_tex_files(cls)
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
	for slot in ["wing", "right", "left", "helm", "armor", "pants", "gloves", "boots"]:   # test overrides: --wing=12_40 --right=0_14 --mount=darkhorse (not saved)
		if args.has(slot):
			ch.equip(slot, "" if args[slot] == "none" else String(args[slot]))
	for slot in SLOTS:   # test overrides: --level=15 (every slot) --level_boots=9 (not saved)
		if args.has("level_" + slot) or args.has("level"):
			ch.set_level(slot, int(args.get("level_" + slot, args.get("level"))))
	var mid := String(args.get("mount", eq.get("mount", "")))
	if mid == "none":
		mid = ""
	ch.equip_mount(mid, mount_def(mid))
	ch.scene_light = hero_light
	ch.set_effects(bool(S.d["effects"]))
	ch.excellent = bool(S.d["excellent"])
	ch._refresh_excellent()
	_hero_shadow()
	ch.position = home
	ch.rotation.y = face_cam_yaw() + deg_to_rad(float(S.d["hero_yaw"]))
	ch.play_idle()
	if showcase != null:   # the hero stays hidden while the showcase row is on screen
		_hide_hero(true)
	if battle != null:
		battle.on_hero_changed()


## Effect textures of the class(es) on screen: MON first (keeps the alpha of the TGA bitmaps), then the hero's class,
## and in the showcase mode every class (their effect bitmaps share no names, so the order does not matter).
func _fx_tex_files(cls: String) -> PackedStringArray:
	var out := PackedStringArray(["textures_MON.mub", "textures_%s.mub" % cls])
	if showcase != null:
		for c in classes:
			var f := "textures_%s.mub" % String(c.get("key", c.get("class", "")))
			if not out.has(f) and FileAccess.file_exists("res://data/fx/" + f):
				out.append(f)
	return out


func _hide_hero(on: bool) -> void:
	if ch == null:
		return
	ch.visible = not on
	ch.process_mode = Node.PROCESS_MODE_DISABLED if on else Node.PROCESS_MODE_INHERIT


## Showcase mode (menu "Trưng bày", setting "showcase"): the chosen classes in a row taking turns at buffs and emotes
## (pet_showcase.gd). The battle and the walk mode pause and the hero hides meanwhile; off restores them.
func set_showcase(on: bool) -> void:
	_set_orientation(on)
	if on == (showcase != null):
		return
	if on:
		if bar_panel != null and bar_panel.visible and _bar_show.is_valid():
			_bar_show.call(false)    # Android: fold the menu away, it would cover the end of the row
			S.set_v("bar_open", false)
		showcase = _showcase_script().new()
		showcase.main = self
		if battle != null:
			battle.set_paused(true)
		_hide_hero(true)
		FxLib.tex_files = _fx_tex_files(String(S.d["class"]))
		add_child(showcase)
		return
	showcase.queue_free()
	showcase = null
	FxLib.tex_files = _fx_tex_files(String(S.d["class"]))
	_update_camera()
	_hide_hero(false)
	if ch != null:
		ch.play_idle()


## pet_showcase.gd: the one compiled on a worker thread since start (ResourceLoader.load_threaded_request in _ready;
## waits for it if still compiling), else loaded here.
func _showcase_script() -> GDScript:
	if _showcase_gd == null and ResourceLoader.load_threaded_get_status(SHOWCASE_GD) != ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
		_showcase_gd = ResourceLoader.load_threaded_get(SHOWCASE_GD)
	if _showcase_gd == null:
		_showcase_gd = load(SHOWCASE_GD)
	return _showcase_gd


## Setting showcase_classes changed while the showcase is on: a new row with the chosen classes in their order.
func _restart_showcase() -> void:
	if showcase == null:
		return
	showcase.queue_free()
	showcase = null
	set_showcase(true)
	if battle != null:
		battle.set_paused(false)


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
	if showcase != null:
		showcase.equip(String(S.d["class"]), slot, id)


func mount_def(id: String) -> Dictionary:
	if id == "":
		return {}
	for m in mounts:
		if String(m.get("id", "")) == id:
			return m
	return {}


func equip_mount(id: String) -> void:
	if ch == null:
		return
	ch.equip_mount(id, mount_def(id))
	if ch.shadow != null:
		ch.shadow.refresh()
	S.equip_of(String(S.d["class"]))["mount"] = id
	S.save()
	if showcase != null:
		showcase.equip_mount(String(S.d["class"]), id)


func set_level(slot: String, lvl: int) -> void:
	ch.set_level(slot, lvl)
	S.levels_of(String(S.d["class"]))[slot] = lvl
	S.save()
	if showcase != null:
		showcase.set_level(String(S.d["class"]), slot, lvl)


func _on_setting(k: String) -> void:
	if bar_checks.has(k):   # keep the Android menu's switches in step with the settings window
		(bar_checks[k] as CheckButton).set_pressed_no_signal(bool(S.d[k]))
	match k:
		"size_px", "screen":
			_place_window()
			_layout_actors()
		"home_x", "home_y":
			home = home_point()
			var rr := showcase_region()   # spanning: the home moved to another monitor -> the row follows it
			if showcase != null and spanning() and rr != _row_region:
				showcase.layout()
			_row_region = rr
		"pitch":
			_update_camera()
			_layout_actors()
		"bloom", "bloom_strength":
			_apply_bloom()
		"effects":
			ch.set_effects(bool(S.d["effects"]))
			if showcase != null:
				showcase.refresh_look()
		"excellent":
			ch.excellent = bool(S.d["excellent"])
			ch._refresh_excellent()
			if showcase != null:
				showcase.refresh_look()
		"shadow", "shadow_alpha":
			_hero_shadow()
			if battle:
				battle.set_shadows(bool(S.d["shadow"]))
			if showcase != null:
				showcase.refresh_look()
		"fps":
			Engine.max_fps = int(S.d["fps"])
		"scenery":
			apply_mode()
		"map", "spot":
			if terrain != null:
				var mk := pick_map(String(S.d["map"]), String(S.d["spot"]))
				_load_spot(mk[0], mk[1])
				_layout_actors()
		"walk":
			if battle and showcase == null:
				battle.on_walk_mode()
		"showcase":
			set_showcase(bool(S.d["showcase"]))
		"showcase_zoom":
			if showcase != null:
				showcase.apply_zoom()
		"showcase_classes":
			_restart_showcase()
		"showcase_formation":
			if showcase != null:   # the same characters and boxes, only placed anew
				showcase.layout()
		"taskbar_hide":
			_restyle()
		"autostart":
			_helper_cmd("autostart " + (OS.get_executable_path() if bool(S.d["autostart"]) else "off"))


# ------------------------------------------------------------------ configuration file (move to another machine)
## Writes the settings as JSON to `path` (a file path, or an Android content URI from the system file picker).
## Returns "" or an error text.
func export_settings(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return "không ghi được file (%s)" % error_string(FileAccess.get_open_error())
	f.store_string(S.to_json())
	f.close()
	return ""


## Reads a configuration JSON text, saves it and applies it at once (character, gear, map, showcase, ...).
## Returns a short Vietnamese result line for the settings window.
func import_settings(text: String) -> String:
	if text.strip_edges() == "":
		return "Lỗi: file trống hoặc không đọc được."
	var r: Dictionary = S.from_json(text)
	if not r["ok"]:
		return "Lỗi: " + String(r["error"])
	var keys: Array = r["keys"]
	if args.has("import_settings"):
		print("import_settings keys: ", keys)
	if mobile:   # Android always shows the map scenery (no see-through overlay)
		S.d["scenery"] = true
		keys.erase("scenery")
	S.save()
	var hero_keys := ["class", "equip", "levels"]
	for k in keys:
		if not hero_keys.has(k):
			S.changed.emit(k)
	var hero := false
	for k in hero_keys:
		hero = hero or keys.has(k)
	if hero:
		load_class(String(S.d["class"]))
		if showcase != null and not keys.has("showcase") and not keys.has("showcase_classes"):
			_restart_showcase()   # the row wears each class's saved gear
	var msg := "Đã nhập %d mục cấu hình." % keys.size() if not keys.is_empty() else "Cấu hình giống hệt hiện tại, không có gì thay đổi."
	if not (r["skipped"] as Array).is_empty():
		msg += " Bỏ qua: %s." % ", ".join(r["skipped"])
	_import_msg = msg
	_reopen_settings.call_deferred()
	return msg


## A system file dialog is open: the see-through overlay steps down from "always on top" meanwhile, else the
## characters would cover the dialog (and catch the clicks meant for its buttons).
var _dialog_open := false
func set_dialog_open(on: bool) -> void:
	if mobile or wallpaper or on == _dialog_open:
		return
	_dialog_open = on
	get_window().always_on_top = not on
	_helper_cmd(_tool_cmd())   # Godot re-styles the window: keep it off the taskbar
	if not on:
		_helper_cmd("top")


## The settings window shows the values it was built with: build it again after an import (same tab, message).
var _import_msg := ""
func _reopen_settings() -> void:
	if ui == null or not is_instance_valid(ui):
		return
	var was_open: bool = ui.visible
	var tabs: TabContainer = ui.get("tabs")
	var tab := tabs.current_tab if tabs != null else 0
	ui.queue_free()
	ui = null
	if was_open:
		open_settings()
		tabs = ui.get("tabs")
		if tabs != null:
			tabs.current_tab = tab
		ui.set("cfg_msg_text", _import_msg)


# ------------------------------------------------------------------ helper process (Win32 styles)
func _helper_path() -> String:
	var p := OS.get_executable_path().get_base_dir().path_join("mu_pet_helper.exe")
	if FileAccess.file_exists(p):
		return p
	p = ProjectSettings.globalize_path("res://tools/mu_pet_helper.exe")
	return p if FileAccess.file_exists(p) else ""


func _start_helper() -> void:
	var path := _helper_path()
	if mobile or path == "" or args.has("nohelper"):
		return
	var hw := DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE)
	helper = OS.execute_with_pipe(path, [str(hw), _tool_cmd().replace(" ", "_"), "top"], false)
	_set_click_through(true)


## Helper command for the taskbar button (setting taskbar_hide): "tool 1" hides it (and the Alt+Tab entry).
func _tool_cmd() -> String:
	return "tool %d" % (1 if bool(S.d["taskbar_hide"]) else 0)


## Godot rewrites the window's extended style whenever it moves / resizes / changes a flag (e.g. another monitor
## chosen), which brings back a taskbar button and drops the click-through: send both again (the helper skips
## what is already so, so this is cheap and does not flicker).
func _restyle() -> void:
	if mobile or wallpaper:
		return
	_helper_cmd(_tool_cmd())
	_pt = -1    # click-through is sent again next frame
	if not _dialog_open:
		_helper_cmd("top")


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


## True when window pixel `px` is over the hero (showcase: over one of its characters).
func over_actor(px: Vector2) -> bool:
	if showcase != null:
		for c in showcase.chars:
			if c != null and c.visible and actor_rect(c.global_position, HERO_H, HERO_HW).grow(6).has_point(px):
				return true
		return false
	return hero_rect().grow(6).has_point(px)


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
	if terrain != null and showcase != null:
		for c in showcase.chars:
			if c != null and c.visible:
				acts.append([c.global_position, HERO_H, HERO_HW])
	elif terrain != null and ch != null:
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
## Android: a menu button in the top-right corner that opens a panel with every menu action, one tap away.
## The open / closed state is saved (setting "bar_open").
func _setup_mobile_bar() -> void:
	var k := touch_scale()
	var th := Theme.new()
	th.default_font_size = int(18 * k)
	var cl := CanvasLayer.new()
	cl.layer = 90
	add_child(cl)
	var root := VBoxContainer.new()
	root.theme = th
	root.anchor_left = 1.0
	root.anchor_right = 1.0
	root.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	root.alignment = BoxContainer.ALIGNMENT_BEGIN
	root.add_theme_constant_override("separation", int(6 * k))
	cl.add_child(root)
	bar_root = root
	_bar_k = k
	_place_bar()
	var toggle := Button.new()
	toggle.custom_minimum_size = Vector2(150, 54) * k
	toggle.size_flags_horizontal = Control.SIZE_SHRINK_END
	toggle.focus_mode = Control.FOCUS_NONE
	root.add_child(toggle)
	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.07, 0.1, 0.82)
	sb.set_corner_radius_all(int(10 * k))
	sb.set_content_margin_all(10 * k)
	panel.add_theme_stylebox_override("panel", sb)
	root.add_child(panel)
	bar_panel = panel
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", int(6 * k))
	panel.add_child(col)
	var add_btn := func(text: String, f: Callable) -> void:
		var b := Button.new()
		b.text = text
		b.custom_minimum_size = Vector2(260, 56) * k
		b.focus_mode = Control.FOCUS_NONE
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.pressed.connect(f)
		col.add_child(b)
	var add_check := func(text: String, key: String) -> void:
		var c := CheckButton.new()
		c.text = text
		c.custom_minimum_size = Vector2(260, 56) * k
		c.focus_mode = Control.FOCUS_NONE
		c.button_pressed = bool(S.d[key])
		c.toggled.connect(func(on: bool): S.set_v(key, on))
		bar_checks[key] = c
		col.add_child(c)
	add_btn.call("⚙  Cài đặt", open_settings)
	add_btn.call("⚔  Gọi đợt quái ngay", func(): battle.start_wave(""))
	add_check.call("Tự động gọi quái", "waves")
	add_check.call("Chế độ dạo chơi", "walk")
	add_check.call("Trưng bày nhân vật", "showcase")
	add_btn.call("⏻  Thoát", quit)
	var show := func(open: bool) -> void:
		panel.visible = open
		toggle.text = "✕  Đóng menu" if open else "☰  Menu"
	toggle.pressed.connect(func():
		var open := not panel.visible
		show.call(open)
		S.set_v("bar_open", open))
	show.call(bool(S.d["bar_open"]))
	_bar_show = show


## Android menu corner: clear of the notch and the system bars, which move when the screen turns.
func _place_bar() -> void:
	if bar_root == null:
		return
	var top := 10.0 * _bar_k
	var right := 10.0 * _bar_k
	if OS.has_feature("android"):
		var safe := DisplayServer.get_display_safe_area()
		if safe.size.x > 0:
			top += safe.position.y
			right += maxf(view_size().x - safe.end.x, 0.0)
	bar_root.offset_right = -right
	bar_root.offset_top = top


func _setup_menu() -> void:
	menu = PopupMenu.new()
	menu.add_item("Cài đặt…", 0)
	menu.add_item("Gọi đợt quái ngay", 1)
	menu.add_check_item("Tự động gọi quái", 2)
	menu.add_check_item("Phong cảnh MU (hình nền động)", 3)
	menu.add_check_item("Chế độ dạo chơi", 4)
	menu.add_check_item("Trưng bày nhân vật", 5)
	menu.add_separator()
	menu.add_item("Thoát", 9)
	menu.id_pressed.connect(_on_menu)
	if mobile:   # finger-sized menu text
		var th := Theme.new()
		th.default_font_size = int(16 * touch_scale())
		menu.theme = th
	menu.about_to_popup.connect(func():
		menu.set_item_checked(menu.get_item_index(2), bool(S.d["waves"]))
		menu.set_item_checked(menu.get_item_index(3), bool(S.d["scenery"]))
		menu.set_item_checked(menu.get_item_index(4), bool(S.d["walk"]))
		menu.set_item_checked(menu.get_item_index(5), bool(S.d["showcase"])))
	add_child(menu)
	if mobile:   # no system tray on Android
		return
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
		5:
			S.set_v("showcase", not bool(S.d["showcase"]))
		9:
			quit()


## Android: the showcase row is wide, so the showcase mode turns the screen to landscape (either way round,
## following the sensor) and off turns it back to the app's portrait. --mobile_test on the desktop swaps the
## window's width and height instead, to try the landscape layout.
func _set_orientation(landscape: bool) -> void:
	if OS.has_feature("android"):
		DisplayServer.screen_set_orientation(DisplayServer.SCREEN_SENSOR_LANDSCAPE if landscape \
				else DisplayServer.SCREEN_PORTRAIT)
	elif mobile:
		var w := get_window()
		if (w.size.x > w.size.y) != landscape:
			w.size = Vector2i(w.size.y, w.size.x)


## The screen turned (Android): the settings window was laid out for the old shape: build it again, same tab.
func _rebuild_settings() -> void:
	if ui == null or not is_instance_valid(ui) or Vector2i(view_size()) == ui.size:
		return
	var was_open: bool = ui.visible
	var tabs: TabContainer = ui.get("tabs")
	var tab := tabs.current_tab if tabs != null else 0
	ui.queue_free()
	ui = null
	if was_open:
		open_settings()
		tabs = ui.get("tabs")
		if tabs != null:
			tabs.current_tab = tab


## Scale of the finger-sized Android controls: from the short side, so a landscape screen does not blow them up.
func touch_scale() -> float:
	var v := view_size()
	return clampf(minf(v.x, v.y) / 600.0, 1.0, 3.0)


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
		var over := over_actor(mp)
		_set_click_through(not (over or _drag))
		_top_t += delta
		if _top_t > 5.0 and not _dialog_open:
			_top_t = 0.0
			_restyle()   # also catches re-styles we did not cause (DPI change on another monitor ...)
	_elapsed += delta
	if args.has("fake_screens_at") and _elapsed >= float(String(args["fake_screens_at"]).get_slice(":", 0)):
		args["fake_screens"] = String(args["fake_screens_at"]).get_slice(":", 1)   # test: a monitor "plugged" in / out
		args.erase("fake_screens_at")
	if args.has("screen_at"):   # test: --screen_at=6:-1,10:-2 sets the screen setting live (saved, like the UI)
		var sa: PackedStringArray = String(args["screen_at"]).split(",")
		var sn := int(args.get("_screen_set", "0"))
		if sn < sa.size() and _elapsed >= float(sa[sn].get_slice(":", 0)):
			args["_screen_set"] = str(sn + 1)
			S.set_v("screen", int(sa[sn].get_slice(":", 1)))
	_check_layout(delta)
	if args.has("print_screens") and _frames % 120 == 0:
		_print_screens()
	_update_occluders()
	if _showcase_gd == null and ResourceLoader.load_threaded_get_status(SHOWCASE_GD) == ResourceLoader.THREAD_LOAD_LOADED:
		_showcase_script()         # collect the compiled script (a plain load() of it meanwhile would wait for the thread)
	if args.has("print_hitch"):    # test: --print_hitch=40 logs frames over 40 ms (wall clock: delta is capped at 8 physics steps)
		var now := Time.get_ticks_usec()
		var ms := (now - _hitch_us) / 1000.0
		if _hitch_us > 0 and ms > float(args["print_hitch"]):
			print("hitch frame %d at %.2f s: %.1f ms" % [Engine.get_process_frames(), _elapsed, ms])
		_hitch_us = now
	if args.has("print_perf"):
		_perf(delta)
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
	if args.has("showcase_at"):    # test: --showcase_at=10,30 toggles the showcase mode at those seconds (not saved)
		var st: PackedStringArray = String(args["showcase_at"]).split(",")
		var sd := int(args.get("_showcased", "0"))
		if sd < st.size() and _elapsed >= float(st[sd]):
			args["_showcased"] = str(sd + 1)
			S.d["showcase"] = not bool(S.d["showcase"])
			set_showcase(bool(S.d["showcase"]))
	if args.has("showcase_classes_at"):   # test: --showcase_classes_at=8:DK+ELF,16:MG changes showcase_classes (not saved)
		var ct: PackedStringArray = String(args["showcase_classes_at"]).split(",")
		var cd := int(args.get("_classes_set", "0"))
		if cd < ct.size() and _elapsed >= float(ct[cd].get_slice(":", 0)):
			args["_classes_set"] = str(cd + 1)
			S.d["showcase_classes"] = Array(ct[cd].get_slice(":", 1).split("+", false))
			S.changed.emit("showcase_classes")
	if args.has("showcase_formation_at"):   # test: --showcase_formation_at=8:w,16:o changes showcase_formation (not saved)
		var ft: PackedStringArray = String(args["showcase_formation_at"]).split(",")
		var fd := int(args.get("_formation_set", "0"))
		if fd < ft.size() and _elapsed >= float(ft[fd].get_slice(":", 0)):
			args["_formation_set"] = str(fd + 1)
			S.d["showcase_formation"] = ft[fd].get_slice(":", 1)
			S.changed.emit("showcase_formation")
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


## --print_screens: where the actors stand on the monitors (test of the spanning mode: none in a dead corner).
func _print_screens() -> void:
	var regs := regions()
	var line := "screens t=%.1f vp=%s window=%s regions=%s" % [_elapsed, view_size(), Rect2i(get_window().position, get_window().size), regs]
	var acts := []
	if showcase != null:
		for c in showcase.chars:
			if c != null and c.visible:
				acts.append(["row", c.global_position, HERO_H, HERO_HW])
	elif ch != null:
		acts.append(["hero", ch.global_position, HERO_H, HERO_HW])
	if battle != null and showcase == null:
		for m in battle.alive():
			acts.append(["mon", m.global_position, battle._mon_h(m.def), battle._mon_hw(m.def) * 0.8])
	var bad := 0
	for a in acts:
		var rc := _stand_box(a[1], a[2], a[3])   # what inside() keeps on the monitors
		var on := covered(rc)
		var dead := in_dead_area(a[1], a[2], a[3])   # some part in the window but on no monitor
		bad += 1 if dead else 0
		line += "\n  %s px=%s rect=%s region=%d covered=%s in_dead_area=%s" % [a[0], Vector2i(to_px(a[1])), Rect2i(rc), region_at(rc.get_center()), on, dead]
	if showcase != null:
		var pos := []
		for c in showcase.chars:
			if c == null:
				return
			pos.append((c as Node3D).position)
		var bb: Rect2 = showcase._screen_box(pos)
		line += "\n  row box=%s region=%s inside_region=%s" % [Rect2i(bb), Rect2i(showcase_region()), showcase_region().encloses(bb)]
	line += "\n  home=%s home_px=%s in_dead_area=%d" % [home, Vector2i(to_px(home)), bad]
	print(line)


## --print_perf: average / worst frame time every 5 s (test: compare the showcase with the normal mode).
func _perf(delta: float) -> void:
	_perf_t += delta
	_perf_n += 1
	_perf_sum += delta
	_perf_max = maxf(_perf_max, delta)
	if _perf_t >= 5.0:
		print("perf %s: avg %.2f ms (%.0f fps)  worst %.2f ms  process %.2f ms  fx cpu %.2f ms  draws %d  objects %d  nodes %d  mem %.0f MB" % [
			"showcase" if showcase != null else "normal", _perf_sum / _perf_n * 1000.0, _perf_n / _perf_sum, _perf_max * 1000.0,
			Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0, FxLib.prof_usec / 1000.0 / _perf_n,
			Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
			Performance.get_monitor(Performance.OBJECT_COUNT), Performance.get_monitor(Performance.OBJECT_NODE_COUNT),
			Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0])
		_perf_t = 0.0
		_perf_n = 0
		_perf_sum = 0.0
		_perf_max = 0.0
		FxLib.prof_usec = 0


func _autoshot() -> void:
	var img := get_viewport().get_texture().get_image()
	img.save_png(String(args["autoshot"]))
	print("autoshot ", args["autoshot"], " ", img.get_size())
	if not args.has("stay"):
		quit()


## Largest character size: a phone screen is tall, so allow most of its height there.
func max_size_px() -> float:
	return maxf(900.0, view_size().y * 0.9) if mobile else 900.0


## Opens the right-click menu at a window pixel (Android: embedded, kept inside the screen).
func _popup_menu(at: Vector2) -> void:
	if not mobile:
		menu.position = DisplayServer.mouse_get_position()
		menu.popup()
		return
	menu.popup(Rect2i(Vector2i(at), Vector2i.ZERO))
	var vs := Vector2i(view_size())
	menu.position = menu.position.clamp(Vector2i.ZERO, (vs - menu.size).max(Vector2i.ZERO))


## Setting a pinch / the mouse wheel scales: the showcase row's own size while it is on, else the hero's.
func _zoom_key() -> String:
	return "showcase_zoom" if showcase != null else "size_px"


## Android two-finger pinch: scales size_px (showcase: showcase_zoom) live, saves when a finger lifts.
func _pinch(e: InputEvent) -> void:
	if e is InputEventScreenTouch:
		var t := e as InputEventScreenTouch
		if t.pressed:
			_touches[t.index] = t.position
		else:
			_touches.erase(t.index)
		if t.pressed and _touches.size() == 2:
			var ps: Array = _touches.values()
			_pinch_d = maxf((ps[0] as Vector2).distance_to(ps[1]), 10.0)
			_pinch_px = float(S.d[_zoom_key()])
			_drag = false        # a second finger cancels the hero drag and the long press
			_press_t = -1.0
		elif _touches.size() < 2 and _pinch_d > 0.0:
			_pinch_d = 0.0
			S.set_v(_zoom_key(), S.d[_zoom_key()])
	elif e is InputEventScreenDrag:
		var dr := e as InputEventScreenDrag
		_touches[dr.index] = dr.position
		if _pinch_d > 0.0 and _touches.size() >= 2:
			var ps: Array = _touches.values()
			var f := (ps[0] as Vector2).distance_to(ps[1]) / _pinch_d
			if showcase != null:
				S.d["showcase_zoom"] = clampf(_pinch_px * f, showcase.ZOOM_MIN, showcase.ZOOM_MAX)
				showcase.apply_zoom()
			else:
				S.d["size_px"] = int(clampf(_pinch_px * f, 90.0, max_size_px()))
				_update_camera()


func _input(e: InputEvent) -> void:
	if e is InputEventScreenTouch or e is InputEventScreenDrag:
		_pinch(e)
		return
	if _pinch_d > 0.0:
		return
	if bar_root != null and e is InputEventMouseButton and (e as InputEventMouseButton).pressed \
			and bar_root.get_global_rect().has_point((e as InputEventMouseButton).position):
		return   # a tap on the Android menu, not on the hero behind it
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		var over := over_actor(mb.position)
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed and over and mobile:
				_press_t = Time.get_ticks_msec() / 1000.0
				_press_pos = mb.position
				get_tree().create_timer(0.6).timeout.connect(_long_press.bind(_press_t))
			if mb.pressed and over and showcase == null:
				_drag = true
				var g := _ground_under(mb.position)
				_drag_off = Vector3(ch.position.x - g.x, 0, ch.position.z - g.z)
			elif not mb.pressed and _drag:
				_drag = false
				var px := to_px(ch.global_position)
				S.d["home_y"] = clampf(px.y / view_size().y, 0.05, 0.98)
				S.set_v("home_x", clampf(px.x / view_size().x, 0.02, 0.98))
			if mb.double_click and over and showcase == null:
				battle.hero_flourish()
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed and over:
			_popup_menu(mb.position)
		elif over and mb.pressed and mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			var f := 1.08 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.08
			if showcase != null:   # the showcase row: its own size setting
				S.set_v("showcase_zoom", clampf(float(S.d["showcase_zoom"]) * f, showcase.ZOOM_MIN, showcase.ZOOM_MAX))
			else:
				S.set_v("size_px", int(clampf(float(S.d["size_px"]) * f, 90.0, max_size_px())))
	elif e is InputEventMouseMotion and _drag:
		var g := _ground_under((e as InputEventMouseMotion).position) + _drag_off
		ch.position = keep_inside(ch.position, g, HERO_H, HERO_HW)
		home = ch.position


## Android: still held, and barely moved, 0.6 s after touching the hero -> the right-click menu.
func _long_press(t: float) -> void:
	if not _drag or t != _press_t or get_viewport().get_mouse_position().distance_to(_press_pos) > 24.0:
		return
	_drag = false
	_popup_menu(_press_pos)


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
	elif what == NOTIFICATION_WM_GO_BACK_REQUEST and mobile:   # Android Back button
		if ui != null and is_instance_valid(ui) and ui.visible:
			ui.hide()
		elif menu.visible:
			menu.hide()
		else:
			_popup_menu(view_size() * 0.5)
