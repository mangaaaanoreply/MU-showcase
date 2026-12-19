## Skill effect dispatcher. Loads res://scripts/fx/fx_<CLASS>.gd (extends FxClass) for the catalog's class and
## calls its cast_<skill.fx>(skill). Effects run on FxLib's 25 Hz tick (see fx_lib.gd).
extends FxLib

var character: MuCharacter
var impl: FxClass


func setup() -> void:
	var path := "res://scripts/fx/fx_%s.gd" % character.catalog["class"]
	if ResourceLoader.exists(path):
		impl = load(path).new()
		impl.lib = self
		impl.ch = character


func cast(skill: Dictionary) -> void:
	if impl == null:
		return
	var m := "cast_" + String(skill.get("fx", skill["key"]))
	if impl.has_method(m):
		impl.call(m, skill)
	else:
		push_warning("no fx for " + m)
