## Persistent settings of the desktop pet (user://settings.cfg). One instance, owned by pet_main.
class_name PetSettings
extends RefCounted

signal changed(key: String)

const PATH := "user://settings.cfg"

var d := {
	"class": "DW",
	"size_px": 230,          # character height on screen, pixels
	"home_x": 0.62,          # character's home ground point: fraction of the screen width ...
	"home_y": 0.6,           # ... and of the screen height (feet)
	"effects": true,         # MU item effects (+level glow, wing sprites)
	"excellent": true,       # excellent-option aura on equipped items
	"bloom": true,           # glow halo around wing / weapon light (Environment glow + mu_fx_bloom)
	"bloom_strength": 1.0,   # bloom intensity, 0..2 (1 = default look)
	"fps": 60,
	"waves": true,
	"wave_min": 40,          # seconds between waves
	"wave_max": 110,
	"wave_size": 5,          # monsters per wave (bosses count 1)
	"boss_chance": 0.2,
	"golden_chance": 0.1,    # chance that one monster of a wave is a golden monster
	"maps": [],              # enabled map keys; empty = all
	"damage_numbers": true,
	"hp_bars": true,
	"autostart": false,
	"taskbar_hide": true,      # Windows: no taskbar button / Alt+Tab entry for the character window
	"screen": -1,            # -1 = primary
	"pitch": 30.0,           # camera pitch, degrees down (15..55; client about 40)
	"hero_yaw": 0.0,         # hero facing while idle, degrees (0 = towards the viewer)
	"shadow": true,          # MU planar shadow on the ground
	"shadow_alpha": 0.6,     # 0..1, 1 = solid black like the client
	"scenery": false,        # false: transparent overlay; true: MU map scenery as a live wallpaper
	"map": "noria",          # MuTerrain map key
	"spot": "",              # MuTerrain spot key ("" = the map's first spot)
	"bar_open": true,        # Android: on-screen menu panel open
	"walk": false,           # walk mode: the hero strolls from spot to spot, no monsters
	"showcase": false,       # showcase mode: the chosen classes in a row, taking turns at buffs, emotes and attacks
	"showcase_zoom": 1.0,    # showcase size, times the size that just fits the row in the window (0.3..2.5)
	"showcase_classes": ["DW", "DK", "ELF", "DL", "MG"],   # showcase: the classes shown, left to right (at least one)
	"showcase_sync": 10,     # showcase: % of the turns that are a synchronized moment (all at once), 0 = never
	"showcase_sync_kind": "both",   # ... what they do together: "both", "emote" (same emote) or "skill" (skills)
	"showcase_formation": "v",   # showcase: the row's formation, pet_showcase.FORMATIONS (v, inv_v, m, w, o, pentagon, line)
	"ui_opacity": 0.85,      # settings window background opacity, 0.3..1 (1 = opaque)
	"equip": {},             # class -> {slot: item id or ""}
	"levels": {},            # class -> {slot: 0..15}
}


## Configuration file to move the settings to another computer / phone (JSON). Left out: what belongs to this
## machine (which monitor, start with Windows).
const EXPORT_APP := "MU Desktop Live 006"
const EXPORT_FORMAT := 1
const EXPORT_SKIP := ["screen", "autostart"]


func load_file() -> void:
	var cf := ConfigFile.new()
	if cf.load(PATH) != OK:
		return
	for k in d.keys():
		if cf.has_section_key("pet", k):
			d[k] = cf.get_value("pet", k)


func save() -> void:
	var cf := ConfigFile.new()
	for k in d.keys():
		cf.set_value("pet", k, d[k])
	cf.save(PATH)


## The settings as a JSON text: {"app", "format", "exported", "settings": {key: value}}.
func to_json() -> String:
	var out := {}
	for k in d.keys():
		if not EXPORT_SKIP.has(k):
			out[k] = d[k]
	return JSON.stringify({"app": EXPORT_APP, "format": EXPORT_FORMAT,
		"exported": Time.get_datetime_string_from_system(false, true), "settings": out}, "\t", true, true)   # full precision: a re-import changes nothing


## Reads a JSON text made by to_json (or a bare {key: value} object) into the settings, without saving or
## announcing anything. Unknown keys, values of the wrong type and machine keys are skipped.
## Returns {"ok": bool, "error": String, "keys": changed keys, "skipped": skipped keys}.
func from_json(text: String) -> Dictionary:
	var j := JSON.new()
	if j.parse(text) != OK:
		return {"ok": false, "error": "không đọc được JSON (dòng %d: %s)" % [j.get_error_line(), j.get_error_message()]}
	var root = j.data
	if not root is Dictionary:
		return {"ok": false, "error": "file không phải cấu hình (cần một đối tượng JSON)"}
	var src = root.get("settings", root)
	if not src is Dictionary or (root.has("app") and String(root["app"]) != EXPORT_APP):
		return {"ok": false, "error": "file không phải cấu hình của %s" % EXPORT_APP}
	var keys: Array = []
	var skipped: Array = []
	for k in src.keys():
		var key := String(k)
		if not d.has(key) or EXPORT_SKIP.has(key):
			skipped.append(key)
			continue
		var v = _typed(d[key], src[k])
		if v == null:
			skipped.append(key)
			continue
		if typeof(v) != typeof(d[key]) or v != d[key]:
			d[key] = v
			keys.append(key)
	if keys.is_empty() and skipped.size() == src.size() and not src.is_empty():
		return {"ok": false, "error": "file không có mục cấu hình nào dùng được"}
	return {"ok": true, "error": "", "keys": keys, "skipped": skipped}


## `v` converted to the type of the current value `cur` (JSON numbers are floats), or null when it can't be.
static func _typed(cur, v):
	match typeof(cur):
		TYPE_BOOL:
			return v if v is bool else null
		TYPE_INT:
			return int(round(v)) if (v is float or v is int) and is_finite(float(v)) else null
		TYPE_FLOAT:
			return float(v) if (v is float or v is int) and is_finite(float(v)) else null
		TYPE_STRING:
			return v if v is String else null
		TYPE_ARRAY:
			if not v is Array:
				return null
			var a := []
			for e in v:
				if e is String:
					a.append(e)
			return a
		TYPE_DICTIONARY:   # equip / levels: class -> {slot: item id (String) or level (int)}
			if not v is Dictionary:
				return null
			var out := {}
			for c in v.keys():
				if not v[c] is Dictionary:
					continue
				var slots := {}
				for s in v[c].keys():
					var x = v[c][s]
					if x is String:
						slots[String(s)] = x
					elif x is float or x is int:
						slots[String(s)] = clampi(int(round(x)), 0, 15)
				out[String(c)] = slots
			return out
	return null


func get_v(k: String):
	return d.get(k)


func set_v(k: String, v) -> void:
	d[k] = v
	save()
	changed.emit(k)


func equip_of(cls: String) -> Dictionary:
	if not d["equip"].has(cls):
		d["equip"][cls] = {}
	return d["equip"][cls]


func levels_of(cls: String) -> Dictionary:
	if not d["levels"].has(cls):
		d["levels"][cls] = {}
	return d["levels"][cls]
