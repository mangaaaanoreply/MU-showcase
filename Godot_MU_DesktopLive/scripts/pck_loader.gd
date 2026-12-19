extends Node

const PACKS := ["items_1.pck", "items_2.pck", "maps.pck"]

func _init() -> void:
	if OS.has_feature("editor") or OS.has_feature("android"):   # Android: every pack is inside the APK
		return
	var dir := OS.get_executable_path().get_base_dir()
	for f in PACKS:
		if not ProjectSettings.load_resource_pack(dir.path_join(f), false):
			OS.alert("Không nạp được file " + f)
