## Settings window of the desktop pet (a normal, opaque OS window; the pet window itself is transparent).
extends Window

const SLOT_VN := {"helm": "Mũ", "armor": "Áo giáp", "pants": "Quần", "gloves": "Găng tay", "boots": "Giày",
	"right": "Tay phải", "left": "Tay trái", "wing": "Cánh"}

var main                     # pet_main.gd
var S: PetSettings
var ui_scale := 1.0
var tabs: TabContainer
var char_box: VBoxContainer
var slot_opts := {}
var slot_lvls := {}
var size_lbl: Label
var home_lbl: Label


func _ready() -> void:
	S = main.S
	title = "MU Desktop Live — Cài đặt"
	ui_scale = clampf(DisplayServer.screen_get_dpi(main.screen_id()) / 96.0, 1.0, 2.5)
	size = Vector2i(int(780 * ui_scale), int(860 * ui_scale))
	min_size = Vector2i(int(560 * ui_scale), int(520 * ui_scale))
	wrap_controls = false
	transparent = false
	always_on_top = false
	close_requested.connect(hide)
	var usable := DisplayServer.screen_get_usable_rect(main.screen_id())
	position = usable.position + (usable.size - size) / 2
	var th := Theme.new()
	th.default_font_size = int(17 * ui_scale)
	theme = th
	var bg := Panel.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.08, 0.09, 0.12)
	bg.add_theme_stylebox_override("panel", sb)
	add_child(bg)
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, int(12 * ui_scale))
	add_child(margin)
	tabs = TabContainer.new()
	margin.add_child(tabs)
	_tab_character()
	_tab_world()
	_tab_display()
	_tab_monsters()
	_tab_system()


func _page(name: String) -> VBoxContainer:
	var sc := ScrollContainer.new()
	sc.name = name
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	tabs.add_child(sc)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", int(10 * ui_scale))
	sc.add_child(v)
	return v


func _row(parent: Control, label: String) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", int(10 * ui_scale))
	var l := Label.new()
	l.text = label
	l.custom_minimum_size.x = 230 * ui_scale
	h.add_child(l)
	parent.add_child(h)
	return h


func _check(parent: Control, text: String, key: String) -> CheckBox:
	var c := CheckBox.new()
	c.text = text
	c.button_pressed = bool(S.d[key])
	c.toggled.connect(func(on: bool): S.set_v(key, on))
	parent.add_child(c)
	return c


func _spin(parent: Control, label: String, key: String, lo: float, hi: float, step := 1.0, suffix := "") -> SpinBox:
	var h := _row(parent, label)
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.suffix = suffix
	s.value = float(S.d[key])
	s.custom_minimum_size.x = 150 * ui_scale
	s.value_changed.connect(func(v: float): S.set_v(key, int(v) if step >= 1.0 else v))
	h.add_child(s)
	return s


func _header(parent: Control, text: String) -> void:
	var l := Label.new()
	l.text = text
	l.add_theme_color_override("font_color", Color(1.0, 0.8, 0.4))
	l.add_theme_font_size_override("font_size", int(19 * ui_scale))
	parent.add_child(l)


# ------------------------------------------------------------------ character
func _tab_character() -> void:
	var v := _page("Nhân vật")
	var h := _row(v, "Class")
	var cls := OptionButton.new()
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
	char_box = VBoxContainer.new()
	char_box.add_theme_constant_override("separation", int(8 * ui_scale))
	v.add_child(char_box)
	var lh := _row(v, "Cấp tất cả món")
	var sl := HSlider.new()
	sl.min_value = 0
	sl.max_value = 15
	sl.step = 1
	sl.value = 15
	sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sv := Label.new()
	sv.text = "+15"
	sv.custom_minimum_size.x = 50 * ui_scale
	sl.value_changed.connect(func(x: float):
		sv.text = "+%d" % int(x)
		for slot in MuCharacter.SLOTS:
			main.set_level(slot, int(x))
			if slot_lvls.has(slot):
				slot_lvls[slot].set_value_no_signal(int(x)))
	lh.add_child(sl)
	lh.add_child(sv)
	_check(v, "Hiệu ứng MU (phát sáng theo cấp, hiệu ứng cánh)", "effects")
	_fill_slots()


func _fill_slots() -> void:
	for c in char_box.get_children():
		c.queue_free()
	slot_opts.clear()
	slot_lvls.clear()
	var ch: MuCharacter = main.ch
	_set_row(ch)
	for slot in MuCharacter.SLOTS:
		var items: Array = ch.catalog["slots"].get(slot, [])
		if items.is_empty() and slot == "helm":
			continue
		var h := _row(char_box, SLOT_VN[slot])
		var ob := OptionButton.new()
		ob.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		ob.clip_text = true
		ob.fit_to_longest_item = false
		ob.add_item("— Không —" if not slot in MuCharacter.BODY_SLOTS else "— Mặc định —")
		ob.set_item_metadata(0, "")
		var cur: Dictionary = ch.equipped.get(slot, {})
		for i in items.size():
			ob.add_item(items[i]["name"])
			ob.set_item_metadata(i + 1, items[i]["id"])
			if not cur.is_empty() and cur["id"] == items[i]["id"]:
				ob.select(i + 1)
		ob.get_popup().max_size = Vector2i(int(700 * ui_scale), int(700 * ui_scale))
		ob.item_selected.connect(func(i: int): main.equip(slot, String(ob.get_item_metadata(i))))
		h.add_child(ob)
		var lv := SpinBox.new()
		lv.min_value = 0
		lv.max_value = 15
		lv.prefix = "+"
		lv.value = int(ch.levels.get(slot, 15))
		lv.custom_minimum_size.x = 90 * ui_scale
		lv.value_changed.connect(func(x: float): main.set_level(slot, int(x)))
		h.add_child(lv)
		slot_opts[slot] = ob
		slot_lvls[slot] = lv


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
	var out := []
	for k in order:
		var parts: Dictionary = by_idx[k]
		if parts.size() < 3:
			continue
		var ref: Dictionary = parts.get("armor", parts.values()[0])
		var words: PackedStringArray = String(ref["name"]).split(" ")
		var nm := " ".join(words.slice(0, maxi(1, words.size() - 1))) if words.size() > 1 else String(ref["name"])
		out.append({"name": nm, "parts": parts})
	return out


func _set_row(ch: MuCharacter) -> void:
	var sets := _sets(ch)
	if sets.is_empty():
		return
	var h := _row(char_box, "Cả bộ đồ (set)")
	var ob := OptionButton.new()
	ob.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ob.clip_text = true
	ob.fit_to_longest_item = false
	ob.add_item("— Chọn một set —")
	for i in sets.size():
		ob.add_item("%s (%d món)" % [sets[i]["name"], sets[i]["parts"].size()])
	ob.get_popup().max_size = Vector2i(int(700 * ui_scale), int(700 * ui_scale))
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


## `mul`: the setting is slider value × mul (e.g. 0.01 for a 0..1 setting shown in %).
func _slider(parent: Control, label: String, key: String, lo: float, hi: float, fmt: String, mul := 1.0) -> void:
	var h := _row(parent, label)
	var sl := HSlider.new()
	sl.min_value = lo
	sl.max_value = hi
	sl.step = 1
	sl.value = float(S.d[key]) / mul
	sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var l := Label.new()
	l.text = fmt % sl.value
	l.custom_minimum_size.x = 80 * ui_scale
	sl.value_changed.connect(func(x: float):
		l.text = fmt % x
		S.set_v(key, x * mul))
	h.add_child(sl)
	h.add_child(l)


# ------------------------------------------------------------------ world (display mode, map scenery, walk mode)
func _tab_world() -> void:
	var v := _page("Thế giới")
	_header(v, "Chế độ hiển thị")
	var mode := OptionButton.new()
	mode.add_item("Trong suốt — nhân vật trên màn hình, luôn nổi trên cùng")
	mode.add_item("Phong cảnh MU — hình nền động phía sau các biểu tượng")
	mode.select(1 if bool(S.d["scenery"]) else 0)
	mode.item_selected.connect(func(i: int): S.set_v("scenery", i == 1))
	v.add_child(mode)
	var maps: Array = main.terrain_maps()
	var cur: Array = main.pick_map(String(S.d["map"]), String(S.d["spot"]))
	var hm := _row(v, "Bản đồ")
	var mo := OptionButton.new()
	mo.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hm.add_child(mo)
	var hs := _row(v, "Địa điểm")
	var so := OptionButton.new()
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
	mo.item_selected.connect(func(i: int):
		fill_spots.call(i, "")
		S.d["spot"] = String(so.get_item_metadata(0)) if so.item_count > 0 else ""
		S.set_v("map", String(mo.get_item_metadata(i))))
	so.item_selected.connect(func(i: int): S.set_v("spot", String(so.get_item_metadata(i))))
	_check(v, "Chế độ dạo chơi (đi dạo qua các bản đồ, không có quái)", "walk")
	var l := Label.new()
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.text = "• Trong suốt: nhân vật và quái đi trên toàn màn hình (trừ thanh taskbar); chuột đi xuyên qua, " + \
		"trừ khi trỏ vào nhân vật.\n" + \
		"• Phong cảnh MU: vẽ một vùng bản đồ MU như trong game, nằm sau cửa sổ và biểu tượng desktop. " + \
		"Dùng biểu tượng ở khay hệ thống để mở cài đặt.\n" + \
		"• Dạo chơi: nhân vật đi dạo từ điểm này sang điểm khác, thỉnh thoảng sang bản đồ khác."
	v.add_child(l)


# ------------------------------------------------------------------ display
func _tab_display() -> void:
	var v := _page("Hiển thị")
	var h := _row(v, "Kích thước nhân vật")
	var sl := HSlider.new()
	sl.min_value = 90
	sl.max_value = 700
	sl.step = 5
	sl.value = float(S.d["size_px"])
	sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_lbl = Label.new()
	size_lbl.text = "%d px" % int(sl.value)
	size_lbl.custom_minimum_size.x = 80 * ui_scale
	sl.value_changed.connect(func(x: float): size_lbl.text = "%d px" % int(x))
	sl.drag_ended.connect(func(_c: bool): S.set_v("size_px", int(sl.value)))
	h.add_child(sl)
	h.add_child(size_lbl)
	var h2 := _row(v, "Vị trí nhà (ngang)")
	var px := HSlider.new()
	px.min_value = 3
	px.max_value = 97
	px.step = 1
	px.value = float(S.d["home_x"]) * 100.0
	px.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	home_lbl = Label.new()
	home_lbl.text = "%d %%" % int(px.value)
	home_lbl.custom_minimum_size.x = 80 * ui_scale
	px.value_changed.connect(func(x: float):
		home_lbl.text = "%d %%" % int(x)
		S.set_v("home_x", x / 100.0))
	h2.add_child(px)
	h2.add_child(home_lbl)
	_slider(v, "Vị trí nhà (dọc màn hình)", "home_y", 5, 98, "%d %%", 0.01)
	var h3 := _row(v, "Màn hình")
	var scr := OptionButton.new()
	scr.add_item("Màn hình chính")
	scr.set_item_metadata(0, -1)
	for i in DisplayServer.get_screen_count():
		var sz := DisplayServer.screen_get_size(i)
		scr.add_item("Màn hình %d (%d×%d)" % [i + 1, sz.x, sz.y])
		scr.set_item_metadata(i + 1, i)
		if int(S.d["screen"]) == i:
			scr.select(i + 1)
	scr.item_selected.connect(func(i: int): S.set_v("screen", int(scr.get_item_metadata(i))))
	h3.add_child(scr)
	var h4 := _row(v, "Giới hạn FPS")
	var fps := OptionButton.new()
	var opts := [30, 60, 120, 144]
	for i in opts.size():
		fps.add_item("%d" % opts[i])
		if int(S.d["fps"]) == opts[i]:
			fps.select(i)
	fps.item_selected.connect(func(i: int): S.set_v("fps", opts[i]))
	h4.add_child(fps)
	_slider(v, "Góc nhìn từ trên xuống", "pitch", 15, 55, "%d°")
	_slider(v, "Hướng nhân vật khi đứng", "hero_yaw", -90, 90, "%d°")
	_check(v, "Đổ bóng (kiểu MU)", "shadow")
	_slider(v, "Độ đậm bóng", "shadow_alpha", 0, 100, "%d %%", 0.01)
	_check(v, "Bloom (hào quang phát sáng)", "bloom")
	_check(v, "Hiện số sát thương", "damage_numbers")
	_check(v, "Hiện thanh máu quái", "hp_bars")


# ------------------------------------------------------------------ monsters
func _tab_monsters() -> void:
	var v := _page("Quái vật")
	_check(v, "Tự động gọi đợt quái", "waves")
	_spin(v, "Thời gian giữa các đợt (từ)", "wave_min", 5, 3600, 1, " giây")
	_spin(v, "… đến", "wave_max", 5, 3600, 1, " giây")
	_spin(v, "Số quái mỗi đợt", "wave_size", 1, 15)
	_spin(v, "Tỉ lệ xuất hiện boss", "boss_chance", 0, 1, 0.05)
	var maps: Array = main.battle.maps
	_header(v, "Bản đồ (không chọn = tất cả)")
	if maps.is_empty():
		var l := Label.new()
		l.text = "Chưa có dữ liệu quái (data/monsters)."
		v.add_child(l)
	var on: Array = S.d["maps"]
	var grid := GridContainer.new()
	grid.columns = 2
	v.add_child(grid)
	for m in maps:
		var c := CheckBox.new()
		c.text = String(m.get("name_vn", m["key"]))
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
	var h := _row(v, "Gọi ngay một đợt")
	var pick := OptionButton.new()
	pick.add_item("Ngẫu nhiên")
	pick.set_item_metadata(0, "")
	for i in maps.size():
		pick.add_item(String(maps[i].get("name_vn", maps[i]["key"])))
		pick.set_item_metadata(i + 1, maps[i]["key"])
	h.add_child(pick)
	var go := Button.new()
	go.text = "Gọi quái"
	go.pressed.connect(func(): main.battle.start_wave(String(pick.get_item_metadata(pick.selected))))
	h.add_child(go)


# ------------------------------------------------------------------ system
func _tab_system() -> void:
	var v := _page("Hệ thống")
	_check(v, "Khởi động cùng Windows", "autostart")
	_header(v, "Cách dùng")
	var l := Label.new()
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.text = "• Kéo nhân vật bằng chuột trái để đổi vị trí (chế độ trong suốt).\n" + \
		"• Lăn chuột trên nhân vật để phóng to / thu nhỏ.\n" + \
		"• Nhấp đúp vào nhân vật: thi triển một skill.\n" + \
		"• Chuột phải vào nhân vật hoặc biểu tượng ở khay hệ thống: menu (Cài đặt, Gọi quái, Thoát).\n" + \
		"• Ngoài vùng nhân vật, chuột đi xuyên qua — desktop và taskbar dùng bình thường.\n" + \
		"• Chế độ phong cảnh: chương trình là hình nền động; mở menu bằng biểu tượng ở khay hệ thống."
	v.add_child(l)
	var q := Button.new()
	q.text = "Thoát chương trình"
	q.pressed.connect(main.quit)
	v.add_child(q)
