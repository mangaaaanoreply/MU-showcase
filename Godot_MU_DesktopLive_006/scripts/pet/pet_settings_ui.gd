## Settings window of the desktop pet. Desktop: its own OS window whose background is see-through, with the
## opacity set by `ui_opacity` (every text has a dark outline and the controls their own dark fill, so they stay
## legible over any desktop). Android: an embedded full-screen window over the map, with its own close button.
## Layout: tabs of titled sections (cards); every row is [label column | control], numbers are a slider plus a
## number box (type the value, like the +level boxes), kept in step with changes made outside (drag, wheel, menu).
extends Window

const SLOT_VN := {"helm": "Mũ", "armor": "Áo giáp", "pants": "Quần", "gloves": "Găng tay", "boots": "Giày",
	"right": "Tay phải", "left": "Tay trái", "wing": "Cánh"}
const GOLD := Color(1.0, 0.8, 0.4)
const TEXT := Color(0.93, 0.94, 0.97)
const MUTED := Color(0.70, 0.73, 0.80)
const BG := Color(0.07, 0.08, 0.11)
const OPACITY_MIN := 0.3

var main                     # pet_main.gd
var S: PetSettings
var ui_scale := 1.0
var tabs: TabContainer
var char_box: VBoxContainer
var slot_opts := {}
var slot_lvls := {}
var rank := {}               # item id -> [primary, secondary] weak -> strong (data/item_rank.json)
var nums := {}               # setting key -> {"sl": HSlider (optional), "sp": SpinBox, "div": shown value / setting}
var checks := {}             # setting key -> CheckBox
var mode_opt: OptionButton
var sc_box: VBoxContainer    # rows of setting showcase_classes
var form_opt: OptionButton   # setting showcase_formation (its items' metadata: the keys)
var _sc_order: Array = []    # every class in the order its row is listed (the chosen ones first)
var _bg: StyleBoxFlat        # window background: alpha = ui_opacity
var _card: StyleBoxFlat      # section cards
var _syncing := false        # a slider and its number box are copying each other's value
var _shot_i := 0             # test (--shots, desktop): screenshots of this window
var _cfg_msg: Label          # result line of the configuration export / import
## Result line shown under the configuration buttons (pet_main sets it after an import rebuilt this window).
var cfg_msg_text := "":
	set(v):
		cfg_msg_text = v
		if _cfg_msg != null:
			_cfg_msg.text = v
			_cfg_msg.visible = v != ""


func _ready() -> void:
	S = main.S
	if FileAccess.file_exists("res://data/item_rank.json"):
		rank = JSON.parse_string(FileAccess.get_file_as_string("res://data/item_rank.json"))
	if main.args.has("ui_opacity"):   # test override (saved only if a setting is changed during the run)
		S.d["ui_opacity"] = clampf(float(main.args["ui_opacity"]), OPACITY_MIN, 1.0)
	title = "MU Desktop Live — Cài đặt"
	# always on the primary screen (its DPI and work area), wherever the characters are shown
	ui_scale = clampf(DisplayServer.screen_get_dpi(DisplayServer.get_primary_screen()) / 96.0, 1.0, 2.5)
	size = Vector2i(int(780 * ui_scale), int(860 * ui_scale))
	min_size = Vector2i(int(600 * ui_scale), int(520 * ui_scale))
	wrap_controls = false
	transparent = true           # per-pixel see-through background (ui_opacity)
	transparent_bg = true
	always_on_top = false
	close_requested.connect(hide)
	var usable: Rect2i = main.primary_rect()
	position = usable.position + (usable.size - size) / 2
	var safe := Rect2i()
	if main.mobile:   # Android: an embedded window filling the app screen, with its own close button
		var vp: Vector2 = main.view_size()
		ui_scale = main.touch_scale()
		borderless = true
		min_size = Vector2i.ZERO
		size = Vector2i(vp)
		position = Vector2i.ZERO
		if OS.has_feature("android"):   # notch / system bars (the desktop --mobile_test has none)
			safe = DisplayServer.get_display_safe_area()
		safe = Rect2i(safe.position, Vector2i(vp) - safe.end) if safe.size.x > 0 else Rect2i()
	theme = _make_theme()
	var bg := Panel.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	_bg = StyleBoxFlat.new()
	bg.add_theme_stylebox_override("panel", _bg)
	add_child(bg)
	_apply_opacity()
	var pad := int((10 if main.mobile else 14) * ui_scale)
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", pad + maxi(safe.position.x, 0))
	margin.add_theme_constant_override("margin_top", pad + maxi(safe.position.y, 0))
	margin.add_theme_constant_override("margin_right", pad + maxi(safe.size.x, 0))
	margin.add_theme_constant_override("margin_bottom", pad + maxi(safe.size.y, 0))
	add_child(margin)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", int(8 * ui_scale))
	margin.add_child(col)
	if main.mobile:
		var bar := HBoxContainer.new()
		var t := Label.new()
		t.text = "Cài đặt"
		t.add_theme_color_override("font_color", GOLD)
		t.add_theme_font_size_override("font_size", int(22 * ui_scale))
		t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bar.add_child(t)
		var b := Button.new()
		b.text = "  Đóng ✕  "
		b.custom_minimum_size = Vector2(0, 44 * ui_scale)
		b.pressed.connect(hide)
		bar.add_child(b)
		col.add_child(bar)
	tabs = TabContainer.new()
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(tabs)
	_tab_character()
	_tab_world()
	_tab_display()
	_tab_monsters()
	_tab_system()
	if main.args.has("settings_tab"):   # test: open at this tab (0 = Nhân vật ... 4 = Hệ thống)
		tabs.current_tab = clampi(int(main.args["settings_tab"]), 0, tabs.get_tab_count() - 1)
	if main.args.has("settings_scroll"):   # test: scroll the open page down this many pixels once it is laid out
		var page := tabs.get_current_tab_control() as ScrollContainer
		get_tree().create_timer(1.0).timeout.connect(func():
			if is_instance_valid(page):
				page.scroll_vertical = int(main.args["settings_scroll"]))
	S.changed.connect(_on_setting)
	visibility_changed.connect(_on_visibility)
	_on_visibility()
	set_process(main.args.has("shots"))


## Android: the on-screen menu would show through the see-through window: hide it while the settings are open.
func _on_visibility() -> void:
	if main.mobile and main.bar_root != null:
		main.bar_root.visible = not visible


# ------------------------------------------------------------------ look
func _apply_opacity() -> void:
	var a := clampf(float(S.d.get("ui_opacity", 0.85)), OPACITY_MIN, 1.0)
	_bg.bg_color = Color(BG, a)


func _box(fill: Color, border: Color, radius: float, mx: float, my: float, border_w := 1) -> StyleBoxFlat:
	var b := StyleBoxFlat.new()
	b.bg_color = fill
	b.border_color = border
	b.set_border_width_all(maxi(1, int(border_w * ui_scale)) if border_w > 0 else 0)
	b.set_corner_radius_all(int(radius * ui_scale))
	b.content_margin_left = mx * ui_scale
	b.content_margin_right = mx * ui_scale
	b.content_margin_top = my * ui_scale
	b.content_margin_bottom = my * ui_scale
	return b


func _make_theme() -> Theme:
	var th := Theme.new()
	var u := ui_scale
	th.default_font_size = int(17 * u)
	# a dark outline on all text: readable over a busy desktop even at a low ui_opacity
	for t in ["Label", "Button", "CheckBox", "OptionButton", "LineEdit", "TabContainer", "PopupMenu"]:
		th.set_constant("outline_size", t, maxi(3, int(4 * u)))
		th.set_color("font_outline_color", t, Color(0, 0, 0, 0.9))
	th.set_color("font_color", "Label", TEXT)
	for t in ["Button", "OptionButton", "CheckBox"]:
		th.set_color("font_color", t, TEXT)
		th.set_color("font_hover_color", t, Color.WHITE)
		th.set_color("font_pressed_color", t, TEXT)
		th.set_color("font_hover_pressed_color", t, Color.WHITE)
		th.set_color("font_focus_color", t, TEXT)
	# buttons and drop-down lists: their own near-opaque fill
	var btn := {
		"normal": _box(Color(0.15, 0.16, 0.21, 0.94), Color(1, 1, 1, 0.12), 5, 10, 5),
		"hover": _box(Color(0.21, 0.22, 0.28, 0.96), Color(GOLD, 0.5), 5, 10, 5),
		"pressed": _box(Color(0.30, 0.25, 0.14, 0.96), Color(GOLD, 0.8), 5, 10, 5),
		"hover_pressed": _box(Color(0.30, 0.25, 0.14, 0.96), Color(GOLD, 0.9), 5, 10, 5),
		"disabled": _box(Color(0.12, 0.12, 0.15, 0.7), Color(1, 1, 1, 0.06), 5, 10, 5),
		"focus": _box(Color(0, 0, 0, 0), Color(GOLD, 0.6), 5, 10, 5),
	}
	btn["focus"].draw_center = false
	for t in ["Button", "OptionButton"]:
		for s in btn:
			th.set_stylebox(s, t, btn[s])
	for s in btn:   # a CheckBox derives from Button: keep it flat (box + text only)
		var e := StyleBoxEmpty.new()
		e.content_margin_left = 2 * u
		e.content_margin_right = 4 * u
		e.content_margin_top = 3 * u
		e.content_margin_bottom = 3 * u
		th.set_stylebox(s, "CheckBox", e)
	# number boxes (SpinBox) and text fields
	th.set_stylebox("normal", "LineEdit", _box(Color(0.04, 0.05, 0.07, 0.94), Color(1, 1, 1, 0.16), 4, 8, 4))
	th.set_stylebox("read_only", "LineEdit", _box(Color(0.04, 0.05, 0.07, 0.7), Color(1, 1, 1, 0.08), 4, 8, 4))
	var lf := _box(Color(0, 0, 0, 0), Color(GOLD, 0.85), 4, 8, 4)
	lf.draw_center = false
	th.set_stylebox("focus", "LineEdit", lf)
	th.set_color("font_color", "LineEdit", Color.WHITE)
	th.set_color("selection_color", "LineEdit", Color(GOLD, 0.35))
	# sliders: a thin track filled in gold up to the grabber
	var track := _box(Color(1, 1, 1, 0.16), Color(0, 0, 0, 0.5), 3, 0, 3)
	var fill := _box(Color(GOLD, 0.75), Color(0, 0, 0, 0.5), 3, 0, 3)
	var fill_hi := _box(Color(GOLD, 0.95), Color(0, 0, 0, 0.5), 3, 0, 3)
	th.set_stylebox("slider", "HSlider", track)
	th.set_stylebox("grabber_area", "HSlider", fill)
	th.set_stylebox("grabber_area_highlight", "HSlider", fill_hi)
	# tabs: flat, the open one gold-underlined; the pages show the window background
	var tpanel := StyleBoxEmpty.new()
	tpanel.content_margin_top = 10 * u
	th.set_stylebox("panel", "TabContainer", tpanel)
	var tpad := 9 if main.mobile else 14
	var sel := _box(Color(GOLD, 0.16), Color(GOLD, 0.95), 4, tpad, 6, 0)
	sel.border_width_bottom = maxi(2, int(3 * u))
	sel.corner_radius_bottom_left = 0
	sel.corner_radius_bottom_right = 0
	th.set_stylebox("tab_selected", "TabContainer", sel)
	th.set_stylebox("tab_focus", "TabContainer", StyleBoxEmpty.new())
	var uns := _box(Color(0, 0, 0, 0.30), Color(1, 1, 1, 0.10), 4, tpad, 6, 0)
	uns.border_width_bottom = maxi(1, int(u))
	uns.corner_radius_bottom_left = 0
	uns.corner_radius_bottom_right = 0
	th.set_stylebox("tab_unselected", "TabContainer", uns)
	var hov := uns.duplicate() as StyleBoxFlat
	hov.bg_color = Color(1, 1, 1, 0.10)
	th.set_stylebox("tab_hovered", "TabContainer", hov)
	th.set_color("font_selected_color", "TabContainer", GOLD)
	th.set_color("font_unselected_color", "TabContainer", MUTED)
	th.set_color("font_hovered_color", "TabContainer", Color.WHITE)
	th.set_font_size("font_size", "TabContainer", int((17 if main.mobile else 18) * u))
	var line := StyleBoxLine.new()
	line.color = Color(GOLD, 0.22)
	line.thickness = maxi(1, int(u))
	th.set_stylebox("separator", "HSeparator", line)
	_card = _box(Color(0.01, 0.02, 0.04, 0.38), Color(GOLD, 0.18), 8, 14, 10)
	th.set_icon("checked", "CheckBox", _check_icon(true, false))
	th.set_icon("unchecked", "CheckBox", _check_icon(false, false))
	th.set_icon("checked_disabled", "CheckBox", _check_icon(true, true))
	th.set_icon("unchecked_disabled", "CheckBox", _check_icon(false, true))
	th.set_constant("h_separation", "CheckBox", int(8 * u))
	if main.mobile:
		_touch_theme(th)
	return th


## Check box icon: a light-rimmed dark box, gold with a dark tick when on (the default one vanishes on a dark,
## see-through background).
func _check_icon(on: bool, disabled: bool) -> ImageTexture:
	var n := int((24 if main.mobile else 18) * ui_scale)
	var bw := maxi(2, int(2 * ui_scale))
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	var a := 0.45 if disabled else 1.0
	img.fill(Color(GOLD, a) if on else Color(0.85, 0.87, 0.92, 0.75 * a))
	if not on:
		img.fill_rect(Rect2i(bw, bw, n - 2 * bw, n - 2 * bw), Color(0.03, 0.04, 0.06, 0.95))
	else:   # tick: two strokes
		var pts := [Vector2(0.2, 0.52), Vector2(0.42, 0.74), Vector2(0.8, 0.28)]
		var t := maxf(2.0, 2.2 * ui_scale)
		for k in 2:
			var p0: Vector2 = pts[k] * n
			var p1: Vector2 = pts[k + 1] * n
			for i in 41:
				var c := p0.lerp(p1, i / 40.0)
				img.fill_rect(Rect2i(int(c.x - t * 0.5), int(c.y - t * 0.5), int(ceilf(t)), int(ceilf(t))), Color(0.08, 0.06, 0.02))
	return ImageTexture.create_from_image(img)


## Android: finger-sized scroll bars (pages and drop-down lists) and taller list rows.
func _touch_theme(th: Theme) -> void:
	var w := int(14 * ui_scale)            # half the bar width
	for part in ["scroll", "scroll_focus"]:
		var track := StyleBoxFlat.new()
		track.bg_color = Color(1, 1, 1, 0.08)
		track.set_corner_radius_all(w)
		track.content_margin_left = w
		track.content_margin_right = w
		th.set_stylebox(part, "VScrollBar", track)
	for part in ["grabber", "grabber_highlight", "grabber_pressed"]:
		var grab := StyleBoxFlat.new()
		grab.bg_color = Color(1.0, 0.8, 0.4, 0.85 if part == "grabber_pressed" else 0.6)
		grab.set_corner_radius_all(w)
		grab.content_margin_top = w * 2   # a long thumb, easy to catch
		grab.content_margin_bottom = w * 2
		th.set_stylebox(part, "VScrollBar", grab)
	th.set_constant("v_separation", "PopupMenu", int(22 * ui_scale))
	th.set_constant("item_start_padding", "PopupMenu", int(12 * ui_scale))
	th.set_font_size("font_size", "PopupMenu", int(19 * ui_scale))


## Largest size of a drop-down list: fits the phone screen on Android.
func _popup_max() -> Vector2i:
	var m := Vector2i(int(700 * ui_scale), int(700 * ui_scale))
	if main.mobile:
		m = m.min(Vector2i(main.view_size() * 0.9))
	return m


# ------------------------------------------------------------------ building blocks
func _label_w() -> float:
	return (150 if main.mobile else 220) * ui_scale


func _val_w() -> float:
	return (112 if main.mobile else 124) * ui_scale


## Width of the +level boxes (narrower on a phone: more room for the item names).
func _lvl_w() -> float:
	return (92 if main.mobile else 124) * ui_scale


func _page(name: String) -> VBoxContainer:
	var sc := ScrollContainer.new()
	sc.name = name
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_RESERVE   # same width on short and long pages
	tabs.add_child(sc)
	var m := MarginContainer.new()
	m.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	m.add_theme_constant_override("margin_right", int(6 * ui_scale))   # off the scroll bar
	m.add_theme_constant_override("margin_bottom", int(6 * ui_scale))
	sc.add_child(m)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", int(12 * ui_scale))
	m.add_child(v)
	return v


## A titled card on a page; returns the box the rows go into.
func _section(page: Control, text: String) -> VBoxContainer:
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", _card)
	page.add_child(card)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", int(9 * ui_scale))
	card.add_child(v)
	var l := Label.new()
	l.text = text
	l.add_theme_color_override("font_color", GOLD)
	l.add_theme_font_size_override("font_size", int(19 * ui_scale))
	v.add_child(l)
	v.add_child(HSeparator.new())
	return v


## A [label column | controls] row; long labels wrap inside the column.
func _row(parent: Control, label: String) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", int(10 * ui_scale))
	var l := Label.new()
	l.text = label
	l.custom_minimum_size.x = _label_w()
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	h.add_child(l)
	parent.add_child(h)
	return h


## Small grey explanation text.
func _note(parent: Control, text: String) -> void:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_color_override("font_color", MUTED)
	l.add_theme_font_size_override("font_size", int(15 * ui_scale))
	parent.add_child(l)


## On/off setting: [label | ☑ description].
func _toggle(parent: Control, label: String, text: String, key: String) -> CheckBox:
	var h := _row(parent, label)
	var c := CheckBox.new()
	c.text = text
	c.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.button_pressed = bool(S.d[key])
	c.toggled.connect(func(on: bool): S.set_v(key, on))
	h.add_child(c)
	checks[key] = c
	return c


func _spinbox(lo: float, hi: float, step: float, value: float, prefix := "", suffix := "") -> SpinBox:
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.prefix = prefix
	s.suffix = suffix
	s.value = value
	s.select_all_on_focus = true
	s.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	s.custom_minimum_size.x = _val_w()
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return s


## Stores a shown value: shown / div, as an int when the setting is an int.
func _store(key: String, shown: float, div: float) -> void:
	var v := shown / div
	S.set_v(key, int(roundf(v)) if S.d[key] is int else v)


## [label | slider | number box]: drag or type the value. `apply` gets the shown value; with `on_release` a slider
## drag applies only when let go (costly settings), typing applies when confirmed (Enter / leaving the box).
func _slider_spin(parent: Control, label: String, lo: float, hi: float, step: float, value: float,
		prefix: String, suffix: String, apply: Callable, on_release := false) -> Array:
	var h := _row(parent, label)
	var sl := HSlider.new()
	sl.min_value = lo
	sl.max_value = hi
	sl.step = step
	sl.value = value
	sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sl.scrollable = false   # the mouse wheel scrolls the page, not the value under the pointer
	var sp := _spinbox(lo, hi, minf(step, 1.0), value, prefix, suffix)
	var dragging := [false]
	sl.drag_started.connect(func(): dragging[0] = true)
	sl.drag_ended.connect(func(_changed: bool):
		dragging[0] = false
		if on_release:
			apply.call(sp.value))
	sl.value_changed.connect(func(x: float):
		if _syncing:
			return
		_syncing = true
		sp.value = x
		_syncing = false
		if not (on_release and dragging[0]):
			apply.call(x))
	sp.value_changed.connect(func(x: float):
		if _syncing:
			return
		_syncing = true
		sl.value = x
		_syncing = false
		apply.call(x))
	h.add_child(sl)
	h.add_child(sp)
	return [sl, sp]


## Numeric setting as slider + number box; shown = setting × div (100: a 0..1 setting shown in %).
func _num(parent: Control, label: String, key: String, lo: float, hi: float, step: float, suffix: String,
		div := 1.0, on_release := false) -> void:
	var apply := func(x: float): _store(key, x, div)
	var pair := _slider_spin(parent, label, lo, hi, step, float(S.d[key]) * div, "", suffix, apply, on_release)
	nums[key] = {"sl": pair[0], "sp": pair[1], "div": div}


## Numeric setting as a number box only.
func _spin(parent: Control, label: String, key: String, lo: float, hi: float, step := 1.0, suffix := "",
		div := 1.0) -> SpinBox:
	var h := _row(parent, label)
	var s := _spinbox(lo, hi, step, float(S.d[key]) * div, "", suffix)
	s.value_changed.connect(func(x: float):
		if not _syncing:
			_store(key, x, div))
	h.add_child(s)
	nums[key] = {"sp": s, "div": div}
	return s


## Keeps the controls in step with changes made elsewhere (drag / wheel / pinch, tray and Android menus).
func _on_setting(k: String) -> void:
	if k == "ui_opacity":
		_apply_opacity()
	if checks.has(k):
		(checks[k] as CheckBox).set_pressed_no_signal(bool(S.d[k]))
	if k == "scenery" and mode_opt != null:
		mode_opt.select(1 if bool(S.d["scenery"]) else 0)
	if k == "showcase_classes":
		_fill_showcase_classes()
	if k == "showcase_formation" and is_instance_valid(form_opt):
		for i in form_opt.item_count:
			if String(form_opt.get_item_metadata(i)) == String(S.d["showcase_formation"]):
				form_opt.select(i)
	if nums.has(k):
		var n: Dictionary = nums[k]
		var v := float(S.d[k]) * float(n["div"])
		_syncing = true
		for c in ["sl", "sp"]:
			if n.has(c):
				(n[c] as Range).value = v
		_syncing = false


## Test, with --settings --shots=...: on the desktop this OS window is not in the pet window's screenshots, so save
## its own (with the see-through alpha) as <shot_prefix>_<t>_ui.png, plus the screen under it as ..._screen.png.
## --settings_cycle: go to the next tab after each shot.
func _process(_delta: float) -> void:
	var ts: PackedStringArray = String(main.args["shots"]).split(",")
	if not visible or _shot_i >= ts.size() or main._elapsed < float(ts[_shot_i]):
		return
	if not main.mobile:
		_save_shot("%s_%s" % [main.args.get("shot_prefix", "shot"), ts[_shot_i]])
	_shot_i += 1
	if main.args.has("settings_cycle"):
		tabs.current_tab = (tabs.current_tab + 1) % tabs.get_tab_count()


func _save_shot(pre: String) -> void:
	get_texture().get_image().save_png(pre + "_ui.png")
	# what is really on screen there (OS see-through compositing), cropped to this window and its title bar
	var scr := DisplayServer.screen_get_image(current_screen)
	if scr != null and not scr.is_empty():
		var o := DisplayServer.screen_get_position(current_screen)
		var r := Rect2i(position - o - Vector2i(0, 40), size + Vector2i(0, 40)).intersection(Rect2i(Vector2i.ZERO, scr.get_size()))
		if r.has_area():
			scr.get_region(r).save_png(pre + "_screen.png")


# ------------------------------------------------------------------ character
func _tab_character() -> void:
	var p := _page("Nhân vật")
	var s := _section(p, "Lớp nhân vật")
	var h := _row(s, "Class")
	var cls := _item_list()
	cls.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for i in main.classes.size():
		var c: Dictionary = main.classes[i]
		cls.add_item("%s (%s)" % [c["name_vn"], c["name_en"]])
		cls.set_item_metadata(i, c["class"])
		if c["class"] == S.d["class"]:
			cls.select(i)
	cls.item_selected.connect(func(i: int):
		main.load_class(String(cls.get_item_metadata(i)))
		S.save()
		_fill_slots())
	h.add_child(cls)
	var eq := _section(p, "Trang bị")
	char_box = VBoxContainer.new()
	char_box.add_theme_constant_override("separation", int(9 * ui_scale))
	eq.add_child(char_box)
	eq.add_child(HSeparator.new())
	var all_lv := _slider_spin(eq, "Cấp tất cả món", 0, 15, 1, 15, "+", "", func(x: float):
		for slot in MuCharacter.SLOTS:
			main.set_level(slot, int(x))
			if slot_lvls.has(slot):
				_syncing = true
				slot_lvls[slot].value = int(x)
				_syncing = false)
	(all_lv[1] as SpinBox).custom_minimum_size.x = _lvl_w()
	var fx := _section(p, "Hiệu ứng trang bị")
	_toggle(fx, "Hiệu ứng MU", "Phát sáng theo cấp, hiệu ứng cánh", "effects")
	_toggle(fx, "Hiệu ứng Excellent", "Viền sáng trang bị", "excellent")
	_fill_slots()


## Selection order: weak -> strong by the client's item stats (tools/build_item_rank.py:
## weapons by item level, armour and wings by defense; the newest sets, missing there, last),
## then item index (release order) and group.
func _tier_less(a: Dictionary, b: Dictionary) -> bool:
	var ra: Array = rank.get(String(a.get("id", "")), [0, 0])
	var rb: Array = rank.get(String(b.get("id", "")), [0, 0])
	if ra[0] != rb[0]:
		return ra[0] < rb[0]
	if ra[1] != rb[1]:
		return ra[1] < rb[1]
	var ia := int(a.get("index", 0))
	var ib := int(b.get("index", 0))
	if ia != ib:
		return ia < ib
	var ga := int(a.get("group", 0))
	var gb := int(b.get("group", 0))
	if ga != gb:
		return ga < gb
	return String(a.get("name", "")) < String(b.get("name", ""))


## A drop-down list filling the row; it never widens the page to its longest item (narrow phone screens).
func _item_list() -> OptionButton:
	var ob := OptionButton.new()
	ob.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ob.clip_text = true
	ob.fit_to_longest_item = false
	return ob


func _fill_slots() -> void:
	for c in char_box.get_children():
		c.queue_free()
	slot_opts.clear()
	slot_lvls.clear()
	var ch: MuCharacter = main.ch
	_set_row(ch)
	for slot in MuCharacter.SLOTS:
		var items: Array = ch.catalog["slots"].get(slot, []).duplicate()
		items.sort_custom(_tier_less)
		if items.is_empty() and slot == "helm":
			continue
		var h := _row(char_box, SLOT_VN[slot])
		var ob := _item_list()
		ob.add_item("— Không —" if not slot in MuCharacter.BODY_SLOTS else "— Mặc định —")
		ob.set_item_metadata(0, "")
		var cur: Dictionary = ch.equipped.get(slot, {})
		for i in items.size():
			ob.add_item(items[i]["name"])
			ob.set_item_metadata(i + 1, items[i]["id"])
			if not cur.is_empty() and cur["id"] == items[i]["id"]:
				ob.select(i + 1)
		ob.get_popup().max_size = _popup_max()
		ob.item_selected.connect(func(i: int): main.equip(slot, String(ob.get_item_metadata(i))))
		h.add_child(ob)
		var lv := _spinbox(0, 15, 1, int(ch.levels.get(slot, 15)), "+")
		lv.custom_minimum_size.x = _lvl_w()
		lv.value_changed.connect(func(x: float):
			if not _syncing:
				main.set_level(slot, int(x)))
		h.add_child(lv)
		slot_opts[slot] = ob
		slot_lvls[slot] = lv
	# Mounts (Dark Horse, Fenrir...); the class restriction comes from mounts.json.
	var cls := String(ch.catalog.get("class", "DW"))
	var mh := _row(char_box, "Thú cưỡi")
	var mo := _item_list()
	mo.add_item("— Không —")
	mo.set_item_metadata(0, "")
	var pick := 0
	for i in main.mounts.size():
		var md: Dictionary = main.mounts[i]
		var allowed: Array = md.get("classes", [])
		if not allowed.is_empty() and not cls in allowed:
			continue
		mo.add_item(String(md.get("name", md.get("name_en", md.get("id", "")))))
		mo.set_item_metadata(mo.item_count - 1, String(md.get("id", "")))
		if String(md.get("id", "")) == ch.mount_id:
			pick = mo.item_count - 1
	mo.select(pick)
	mo.get_popup().max_size = _popup_max()
	mo.item_selected.connect(func(i: int): main.equip_mount(String(mo.get_item_metadata(i))))
	mh.add_child(mo)


## Armour sets: body items of the same item index across helm/armor/pants/gloves/boots (MU numbering).
func _sets(ch: MuCharacter) -> Array:
	var by_idx := {}
	var order := []
	for slot in MuCharacter.BODY_SLOTS:
		for it in ch.catalog["slots"].get(slot, []):
			var k := int(it["index"])
			if not by_idx.has(k):
				by_idx[k] = {}
				order.append(k)
			by_idx[k][slot] = it
	var found := []
	for k in order:
		var parts: Dictionary = by_idx[k]
		if parts.size() < 3:
			continue
		found.append({"ref": parts.get("armor", parts.values()[0]), "parts": parts})
	found.sort_custom(func(a, b): return _tier_less(a["ref"], b["ref"]))   # weak -> strong, like the slots
	var out := []
	for o in found:
		var parts: Dictionary = o["parts"]
		var ref: Dictionary = o["ref"]
		var words: PackedStringArray = String(ref["name"]).split(" ")
		var nm := " ".join(words.slice(0, maxi(1, words.size() - 1))) if words.size() > 1 else String(ref["name"])
		out.append({"name": nm, "parts": parts})
	return out


func _set_row(ch: MuCharacter) -> void:
	var sets := _sets(ch)
	if sets.is_empty():
		return
	var h := _row(char_box, "Cả bộ đồ (set)")
	var ob := _item_list()
	ob.add_item("— Chọn một set —")
	for i in sets.size():
		ob.add_item("%s (%d món)" % [sets[i]["name"], sets[i]["parts"].size()])
	ob.get_popup().max_size = _popup_max()
	ob.item_selected.connect(func(i: int):
		if i <= 0:
			return
		var parts: Dictionary = sets[i - 1]["parts"]
		for slot in MuCharacter.BODY_SLOTS:
			var id: String = parts[slot]["id"] if parts.has(slot) else ""
			main.equip(slot, id)
			if slot_opts.has(slot):
				var o: OptionButton = slot_opts[slot]
				for j in o.item_count:
					if String(o.get_item_metadata(j)) == id:
						o.select(j)
						break)
	h.add_child(ob)


# ------------------------------------------------------------------ world (display mode, map scenery, walk mode)
## Desktop only: see-through overlay or MU map scenery (live wallpaper).
func _mode_row(s: Control) -> void:
	var hm0 := _row(s, "Chế độ")
	mode_opt = _item_list()
	mode_opt.add_item("Trong suốt — nhân vật trên màn hình")
	mode_opt.add_item("Phong cảnh MU — nền động")
	mode_opt.select(1 if bool(S.d["scenery"]) else 0)
	mode_opt.item_selected.connect(func(i: int): S.set_v("scenery", i == 1))
	hm0.add_child(mode_opt)
	_note(s, "• Trong suốt: nhân vật luôn nổi trên cùng, cùng quái đi trên toàn màn hình (trừ thanh taskbar); chuột đi xuyên qua, " +
		"trừ khi trỏ vào nhân vật.\n" +
		"• Phong cảnh MU: hình nền động — vẽ một vùng bản đồ MU như trong game, nằm sau cửa sổ và các biểu tượng desktop. " +
		"Dùng biểu tượng ở khay hệ thống để mở cài đặt.")


func _tab_world() -> void:
	var p := _page("Thế giới")
	var s := _section(p, "Chế độ hiển thị")
	if main.mobile:   # an Android app can't float see-through over other apps: always the map scenery
		_note(s, "Trên điện thoại chương trình luôn hiển thị phong cảnh MU (nền động); " +
			"chế độ trong suốt chỉ có trên Windows.")
	else:
		_mode_row(s)
	var sm := _section(p, "Bản đồ phong cảnh")
	var maps: Array = main.terrain_maps()
	var cur: Array = main.pick_map(String(S.d["map"]), String(S.d["spot"]))
	var hm := _row(sm, "Bản đồ")
	var mo := _item_list()
	mo.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hm.add_child(mo)
	var hs := _row(sm, "Địa điểm")
	var so := _item_list()
	so.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hs.add_child(so)
	var fill_spots := func(mi: int, sel: String):
		so.clear()
		if mi < 0 or mi >= maps.size():
			return
		var spots: Array = maps[mi].get("spots", [])
		for j in spots.size():
			so.add_item(String(spots[j].get("name_vn", spots[j]["key"])))
			so.set_item_metadata(j, spots[j]["key"])
			if spots[j]["key"] == sel:
				so.select(j)
	for i in maps.size():
		var m: Dictionary = maps[i]
		mo.add_item("%s (%s)" % [m.get("name_vn", m["key"]), m.get("name_en", m["key"])])
		mo.set_item_metadata(i, m["key"])
		if m["key"] == cur[0]:
			mo.select(i)
	fill_spots.call(mo.selected, cur[1])
	if maps.is_empty():
		mo.add_item("(chưa có dữ liệu bản đồ)")
		mo.disabled = true
		so.disabled = true
	mo.get_popup().max_size = _popup_max()
	so.get_popup().max_size = _popup_max()
	mo.item_selected.connect(func(i: int):
		fill_spots.call(i, "")
		S.d["spot"] = String(so.get_item_metadata(0)) if so.item_count > 0 else ""
		S.set_v("map", String(mo.get_item_metadata(i))))
	so.item_selected.connect(func(i: int): S.set_v("spot", String(so.get_item_metadata(i))))
	var sa := _section(p, "Hoạt động")
	_toggle(sa, "Dạo chơi", "Đi dạo qua các bản đồ, không có quái", "walk")
	_toggle(sa, "Trưng bày", "Các nhân vật chọn bên dưới đứng thành hàng, thay phiên buff, biểu cảm và ra đòn", "showcase")
	_num(sa, "Thu phóng trưng bày", "showcase_zoom", 30, 250, 5, "%", 100.0)
	sc_box = VBoxContainer.new()
	sc_box.add_theme_constant_override("separation", int(6 * ui_scale))
	sa.add_child(sc_box)
	_fill_showcase_classes()
	var hf := _row(sa, "Đội hình")
	var form := _item_list()
	form_opt = form
	form.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var forms := [["v", "Chữ V (mặc định)"], ["inv_v", "Chữ V ngược"], ["m", "Chữ M"], ["w", "Chữ W"], ["o", "Chữ O"], ["pentagon", "Ngũ giác đều"], ["line", "Hàng ngang"]]
	var cur_form := String(S.d.get("showcase_formation", "v"))
	for i in forms.size():
		form.add_item(forms[i][1])
		form.set_item_metadata(i, forms[i][0])
		if cur_form == forms[i][0]:
			form.select(i)
	form.item_selected.connect(func(i: int): S.set_v("showcase_formation", forms[i][0]))
	hf.add_child(form)
	_num(sa, "Tỷ lệ đồng diễn", "showcase_sync", 0, 100, 1, "%")
	var hk := _row(sa, "Đồng diễn")
	var kind := _item_list()
	kind.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var kinds := [["both", "Cả hai (biểu cảm hoặc kỹ năng)"], ["emote", "Chỉ biểu cảm"], ["skill", "Chỉ kỹ năng"]]
	for i in kinds.size():
		kind.add_item(kinds[i][1])
		if String(S.d.get("showcase_sync_kind", "both")) == kinds[i][0]:
			kind.select(i)
	kind.item_selected.connect(func(i: int): S.set_v("showcase_sync_kind", kinds[i][0]))
	hk.add_child(kind)
	_note(sa, "• Dạo chơi: nhân vật đi dạo từ điểm này sang điểm khác, thỉnh thoảng sang bản đồ khác.")
	_note(sa, "• Thu phóng trưng bày: 100% = cả hàng vừa khít màn hình; lớn hơn thì nhân vật to hơn, hai đầu hàng có thể ra ngoài màn hình. Lăn chuột (điện thoại: chụm hai ngón) trên nhân vật cũng chỉnh được.")
	_note(sa, "• Nhân vật trưng bày: đánh dấu những nhân vật muốn xem (ít nhất một), ▲ / ▼ đổi thứ tự từ trái sang phải.")
	_note(sa, "• Đội hình: cách các nhân vật trưng bày đứng. Chữ V, V ngược, M, W: giữ khoảng cách như hàng ngang, người đứng sau lùi ra sau (trên màn hình cao hơn) theo góc nghiêng camera; chữ O và ngũ giác đều: đứng thành vòng, đủ rộng để người phía sau vẫn lộ đầu và thân trên. Ít nhân vật hơn thì đội hình tự thu gọn.")
	_note(sa, "• Tỷ lệ đồng diễn: phần trăm số lượt mà tất cả nhân vật cùng lúc làm chung một biểu cảm (hay gặp nhất là /rush, rồi /hello /hi /welcome) hoặc cùng tung kỹ năng; 0% = không bao giờ. Cùng tung kỹ năng tối đa mỗi 30 giây một lần vì nặng máy. Nhân vật đang cưỡi thú không làm biểu cảm (như trong game) nên sẽ buff.")


## Rows of setting showcase_classes: [☑ class | ▲ | ▼] for every class, the chosen ones first in their order (the
## row's left to right), the others after them. The last chosen class cannot be unticked; ▲ / ▼ move a chosen one.
func _fill_showcase_classes() -> void:
	if sc_box == null:
		return
	for k in sc_box.get_children():
		k.queue_free()
	var on: Array = load("res://scripts/pet/pet_showcase.gd").classes_of(S.d.get("showcase_classes", []))
	var all := []
	for c in main.classes:
		all.append(String(c.get("class", "")))
	var rest := []
	for k in _sc_order + all:   # the others keep the order they were listed in
		if all.has(k) and not on.has(k) and not rest.has(k):
			rest.append(k)
	_sc_order = on + rest
	var names := {}
	for c in main.classes:
		names[String(c.get("class", ""))] = String(c.get("name_vn", ""))
	var bw := (52 if main.mobile else 40) * ui_scale
	for j in _sc_order.size():
		var k: String = _sc_order[j]
		var h := _row(sc_box, "Nhân vật trưng bày" if j == 0 else "")
		var cb := CheckBox.new()
		cb.text = "%s — %s" % [k, names.get(k, k)]
		cb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cb.button_pressed = on.has(k)
		cb.disabled = on.has(k) and on.size() == 1
		cb.toggled.connect(func(x: bool):
			var nv := on.duplicate()
			if x and not nv.has(k):
				nv.append(k)
			elif not x:
				nv.erase(k)
			if not nv.is_empty():
				S.set_v("showcase_classes", nv))
		h.add_child(cb)
		for d in [-1, 1]:
			var b := Button.new()
			b.text = "▲" if d < 0 else "▼"
			b.custom_minimum_size = Vector2(bw, bw * 0.9)
			b.focus_mode = Control.FOCUS_NONE
			b.disabled = not on.has(k) or j + d < 0 or j + d >= on.size()
			b.pressed.connect(func():
				var nv := on.duplicate()
				nv[j] = nv[j + d]
				nv[j + d] = k
				S.set_v("showcase_classes", nv))
			h.add_child(b)


# ------------------------------------------------------------------ display
func _tab_display() -> void:
	var p := _page("Hiển thị")
	var s := _section(p, "Nhân vật trên màn hình")
	_num(s, "Kích thước nhân vật", "size_px", 90, main.max_size_px(), 5, "px", 1.0, true)
	_num(s, "Vị trí nhà (ngang)", "home_x", 3, 97, 1, "%", 100.0)
	_num(s, "Vị trí nhà (dọc)", "home_y", 5, 98, 1, "%", 100.0)
	if not main.mobile:   # Android: one screen, the app fills it
		_screen_row(s)
	var sv := _section(p, "Góc nhìn")
	_num(sv, "Góc nhìn từ trên xuống", "pitch", 15, 55, 1, "°")
	_num(sv, "Hướng nhân vật khi đứng", "hero_yaw", -90, 90, 1, "°")
	var sg := _section(p, "Đồ họa")
	_toggle(sg, "Đổ bóng", "Bóng kiểu MU dưới chân", "shadow")
	_num(sg, "Độ đậm bóng", "shadow_alpha", 0, 100, 1, "%", 100.0)
	_toggle(sg, "Hào quang (bloom)", "Phát sáng quanh cánh và vũ khí", "bloom")
	_num(sg, "Độ mạnh hào quang", "bloom_strength", 0, 200, 1, "%", 100.0)
	var h4 := _row(sg, "Giới hạn FPS")
	var fps := _item_list()
	fps.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	fps.custom_minimum_size.x = _val_w()
	var opts := [30, 60, 120, 144]
	for i in opts.size():
		fps.add_item("%d" % opts[i])
		if int(S.d["fps"]) == opts[i]:
			fps.select(i)
	fps.item_selected.connect(func(i: int): S.set_v("fps", opts[i]))
	h4.add_child(fps)
	var sb := _section(p, "Chỉ số trận đấu")
	_toggle(sb, "Số sát thương", "Hiện số sát thương", "damage_numbers")
	_toggle(sb, "Thanh máu quái", "Hiện thanh máu trên đầu quái", "hp_bars")


## Screen picker: the primary, each monitor (resolution, primary, scale) and all of them spanned; "Làm mới"
## lists them again (a monitor plugged in / out). The settings window itself stays on the primary screen.
func _screen_row(s: Control) -> void:
	var h := _row(s, "Màn hình hiển thị")
	var scr := _item_list()
	scr.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(scr)
	var again := Button.new()
	again.text = "Làm mới"
	again.tooltip_text = "Liệt kê lại các màn hình (vừa cắm thêm hoặc rút bớt màn hình)"
	h.add_child(again)
	_fill_screens(scr)
	again.pressed.connect(func(): _fill_screens(scr))
	scr.item_selected.connect(func(i: int): S.set_v("screen", int(scr.get_item_metadata(i))))
	_note(s, "Nhân vật, quái, phong cảnh và hàng trưng bày chỉ hiện trên màn hình đã chọn; cửa sổ cài đặt luôn mở ở " \
			+ "màn hình chính. Trải dài vẽ tất cả màn hình mỗi khung hình nên nặng hơn; các màn hình cắm vào card đồ họa " \
			+ "khác nhau hoặc có tỷ lệ phóng to khác nhau có thể bị giật.")


func _fill_screens(scr: OptionButton) -> void:
	scr.clear()
	var ss: Array = main.screens()
	var pri: int = main.primary_of(ss)
	var cur := int(S.d["screen"])
	scr.add_item("Màn hình chính (Màn hình %d)" % (pri + 1))
	scr.set_item_metadata(0, -1)
	var sel := 0
	var all := Rect2i()
	for i in ss.size():
		var e: Dictionary = ss[i]
		var sz: Vector2i = e["size"]
		all = e["rect"] if i == 0 else all.merge(e["rect"])
		scr.add_item("Màn hình %d — %d×%d%s, %d %%" % [i + 1, sz.x, sz.y, ", chính" if e["primary"] else "",
				roundi(float(e["scale"]) * 100.0)])
		scr.set_item_metadata(scr.item_count - 1, i)
		if cur == i:
			sel = scr.item_count - 1
	scr.add_item("Tất cả màn hình (trải dài) — %d×%d" % [all.size.x, all.size.y])
	scr.set_item_metadata(scr.item_count - 1, main.SCREEN_ALL)
	if cur == main.SCREEN_ALL:
		sel = scr.item_count - 1
	scr.select(sel)
	if main.args.has("print_screens"):   # test: the list as shown
		for i in scr.item_count:
			print("screen item %d: %s -> %d%s" % [i, scr.get_item_text(i), int(scr.get_item_metadata(i)), "  (selected)" if i == sel else ""])


# ------------------------------------------------------------------ monsters
func _tab_monsters() -> void:
	var p := _page("Quái vật")
	var s := _section(p, "Đợt quái tự động")
	_toggle(s, "Tự động gọi quái", "Gọi đợt quái theo thời gian", "waves")
	_spin(s, "Thời gian giữa các đợt (từ)", "wave_min", 5, 3600, 1, "giây")
	_spin(s, "… đến", "wave_max", 5, 3600, 1, "giây")
	_spin(s, "Số quái mỗi đợt", "wave_size", 1, 15)
	_spin(s, "Tỉ lệ xuất hiện boss", "boss_chance", 0, 100, 1, "%", 100.0)
	_spin(s, "Tỉ lệ xuất hiện quái vàng", "golden_chance", 0, 100, 1, "%", 100.0)
	var maps: Array = main.battle.maps
	var sm := _section(p, "Bản đồ có quái")
	_note(sm, "Không chọn bản đồ nào = tất cả các bản đồ.")
	if maps.is_empty():
		var l := Label.new()
		l.text = "Chưa có dữ liệu quái (data/monsters)."
		sm.add_child(l)
	var on: Array = S.d["maps"]
	var grid := GridContainer.new()
	grid.columns = 2 if main.mobile else 3
	grid.add_theme_constant_override("h_separation", int(16 * ui_scale))
	sm.add_child(grid)
	for m in maps:
		var c := CheckBox.new()
		c.text = String(m.get("name_vn", m["key"]))
		c.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART   # long names wrap instead of widening the page
		c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		c.button_pressed = m["key"] in on
		var key: String = m["key"]
		c.toggled.connect(func(x: bool):
			var cur: Array = S.d["maps"].duplicate()
			if x and not key in cur:
				cur.append(key)
			elif not x:
				cur.erase(key)
			S.set_v("maps", cur))
		grid.add_child(c)
	var sw := _section(p, "Gọi ngay một đợt")
	var h := _row(sw, "Bản đồ")
	var pick := _item_list()
	pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pick.add_item("Ngẫu nhiên")
	pick.set_item_metadata(0, "")
	for i in maps.size():
		pick.add_item(String(maps[i].get("name_vn", maps[i]["key"])))
		pick.set_item_metadata(i + 1, maps[i]["key"])
	pick.get_popup().max_size = _popup_max()
	h.add_child(pick)
	var go := Button.new()
	go.text = "Gọi quái"
	go.custom_minimum_size.x = _val_w()
	go.pressed.connect(func(): main.battle.start_wave(String(pick.get_item_metadata(pick.selected))))
	h.add_child(go)


# ------------------------------------------------------------------ system
const CFG_FILE := "mu_desktop_live_cau_hinh.json"


## "Sao lưu cấu hình": the whole configuration as a JSON file (or the clipboard), to move it to another
## computer / phone; import applies it at once.
func _cfg_section(p: Control) -> void:
	var s := _section(p, "Sao lưu cấu hình")
	var hf := _row(s, "File JSON")
	hf.add_child(_cfg_button("Xuất ra file…", func(): _cfg_dialog(true)))
	hf.add_child(_cfg_button("Nhập từ file…", func(): _cfg_dialog(false)))
	var hc := _row(s, "Clipboard")
	hc.add_child(_cfg_button("Sao chép", func():
		DisplayServer.clipboard_set(S.to_json())
		cfg_msg_text = "Đã sao chép cấu hình (JSON) vào clipboard — dán vào file .json hoặc gửi sang máy kia."))
	hc.add_child(_cfg_button("Dán", func():
		cfg_msg_text = main.import_settings(DisplayServer.clipboard_get())))
	_cfg_msg = Label.new()
	_cfg_msg.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_cfg_msg.add_theme_color_override("font_color", GOLD)
	s.add_child(_cfg_msg)
	cfg_msg_text = cfg_msg_text
	_note(s, "Gồm mọi cài đặt: lớp nhân vật, trang bị và cấp đồ của từng lớp, hiển thị, bản đồ, quái, trưng bày... " +
		"Không gồm màn hình hiển thị và khởi động cùng Windows (riêng từng máy). Nhập xong có hiệu lực ngay.")


func _cfg_button(text: String, on_press: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.pressed.connect(on_press)
	return b


## Save / open dialog: the system's own (Windows Explorer, Android file picker), else Godot's.
func _cfg_dialog(save: bool) -> void:
	var title := "Xuất cấu hình" if save else "Nhập cấu hình"
	var filters := PackedStringArray(["*.json ; Cấu hình JSON"])
	var dir := OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS)
	if DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		var cb := func(ok: bool, paths: PackedStringArray, _filter: int):
			main.set_dialog_open.call_deferred(false)
			if ok and not paths.is_empty():
				_cfg_file.call_deferred(save, paths[0])
		main.set_dialog_open(true)
		var err := DisplayServer.file_dialog_show(title, dir, CFG_FILE if save else "", false,
				DisplayServer.FILE_DIALOG_MODE_SAVE_FILE if save else DisplayServer.FILE_DIALOG_MODE_OPEN_FILE,
				filters, cb, 0 if main.mobile else get_window_id())
		if err == OK:
			return
		main.set_dialog_open(false)
	var fd := FileDialog.new()
	fd.title = title
	fd.access = FileDialog.ACCESS_FILESYSTEM
	fd.file_mode = FileDialog.FILE_MODE_SAVE_FILE if save else FileDialog.FILE_MODE_OPEN_FILE
	fd.filters = filters
	fd.current_dir = dir
	if save:
		fd.current_file = CFG_FILE
	fd.file_selected.connect(func(path: String): _cfg_file(save, path))
	fd.visibility_changed.connect(func():
		if not fd.visible:
			main.set_dialog_open(false)
			fd.queue_free.call_deferred())
	main.set_dialog_open(true)
	add_child(fd)
	fd.popup_centered_ratio(0.8)


func _cfg_file(save: bool, path: String) -> void:
	if save:
		var err: String = main.export_settings(path)
		cfg_msg_text = ("Đã xuất cấu hình ra: " + path) if err == "" else ("Lỗi: " + err)
		return
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		cfg_msg_text = "Lỗi: không mở được file (%s)" % error_string(FileAccess.get_open_error())
		return
	var text := f.get_as_text()
	f.close()
	cfg_msg_text = main.import_settings(text)


func _tab_system() -> void:
	var p := _page("Hệ thống")
	var s := _section(p, "Cửa sổ cài đặt")
	_num(s, "Độ đục nền", "ui_opacity", OPACITY_MIN * 100.0, 100, 1, "%", 100.0)
	_note(s, "Giảm để nền cửa sổ cài đặt trong suốt, nhìn xuyên ra phía sau; 100 % = nền đặc. " +
		"Chữ và nút luôn có nền / viền tối nên vẫn dễ đọc.")
	_cfg_section(p)
	var sp := _section(p, "Chương trình")
	if not main.mobile:   # Windows only (registry Run key through the helper)
		_toggle(sp, "Khởi động", "Khởi động cùng Windows", "autostart")
		_toggle(sp, "Taskbar", "Ẩn khỏi thanh taskbar (và Alt+Tab)", "taskbar_hide")
		_note(sp, "Khi ẩn, mở lại cài đặt bằng biểu tượng MU ở khay hệ thống (góc phải taskbar, có thể nằm trong ^) " +
			"hoặc chuột phải vào nhân vật.")
	var h := _row(sp, "")
	var q := Button.new()
	q.text = "Thoát chương trình"
	q.pressed.connect(main.quit)
	h.add_child(q)
	var su := _section(p, "Cách dùng")
	var l := Label.new()
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	if main.mobile:
		l.text = "• Kéo nhân vật để đổi vị trí.\n" + \
			"• Chụm / mở hai ngón để thu nhỏ / phóng to (khi trưng bày: thu phóng cả hàng).\n" + \
			"• Chạm đúp vào nhân vật: thi triển một skill.\n" + \
			"• Giữ ngón tay trên nhân vật: mở menu (Cài đặt, Gọi quái, Thoát).\n" + \
			"• Nút ☰ Menu ở góc màn hình: các công tắc nhanh và Cài đặt."
		su.add_child(l)
		return
	l.text = "• Kéo nhân vật bằng chuột trái để đổi vị trí (chế độ trong suốt).\n" + \
		"• Lăn chuột trên nhân vật để phóng to / thu nhỏ (khi trưng bày: thu phóng cả hàng).\n" + \
		"• Nhấp đúp vào nhân vật: thi triển một skill.\n" + \
		"• Chuột phải vào nhân vật hoặc biểu tượng ở khay hệ thống: menu (Cài đặt, Gọi quái, Thoát).\n" + \
		"• Ngoài vùng nhân vật, chuột đi xuyên qua — desktop và taskbar dùng bình thường.\n" + \
		"• Chế độ phong cảnh: chương trình là hình nền động; mở menu bằng biểu tượng ở khay hệ thống."
	su.add_child(l)
