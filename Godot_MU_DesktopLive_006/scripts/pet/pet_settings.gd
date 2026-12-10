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
	"bloom": true,
	"fps": 60,
	"waves": true,
	"wave_min": 40,          # seconds between waves
	"wave_max": 110,
	"wave_size": 5,          # monsters per wave (bosses count 1)
	"boss_chance": 0.2,
	"maps": [],              # enabled map keys; empty = all
	"damage_numbers": true,
	"hp_bars": true,
	"autostart": false,
	"screen": -1,            # -1 = primary
	"pitch": 30.0,           # camera pitch, degrees down (15..55; client about 40)
	"hero_yaw": 0.0,         # hero facing while idle, degrees (0 = towards the viewer)
	"shadow": true,          # MU planar shadow on the ground
	"shadow_alpha": 0.6,     # 0..1, 1 = solid black like the client
	"scenery": false,        # false: transparent overlay; true: MU map scenery as a live wallpaper
	"map": "noria",          # MuTerrain map key
	"spot": "",              # MuTerrain spot key ("" = the map's first spot)
	"walk": false,           # walk mode: the hero strolls from spot to spot, no monsters
	"equip": {},             # class -> {slot: item id or ""}
	"levels": {},            # class -> {slot: 0..15}
}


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
