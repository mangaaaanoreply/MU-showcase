## MU character assembled at runtime from data/*.mub (written by _analysis/export_builder.py).
## Slots: helm, armor, pants, gloves, boots (skinned to player.bmd bones), right/left (rigid, on hand bones),
## wing (own skeleton + animation on the back bone). Each slot has its own item level 0..15 which drives the
## client's +level passes (ZzzObject.cpp RenderPartObjectEffect), see _material().
class_name MuCharacter
extends Node3D

signal action_finished(id: int)

const DATA := "res://data/"
var data_dir := DATA          # shared assets (player.mub, items/, sprites/)
var catalog_file := DATA + "catalog.json"
const KEYS_PER_TICK_FPS := 25.0      # MU animation/effect tick rate (PlaySpeed is keys per tick)
const XFADE := 0.2
const BODY_SLOTS := ["helm", "armor", "pants", "gloves", "boots"]
const SLOTS := ["helm", "armor", "pants", "gloves", "boots", "right", "left", "wing"]
const CHROME := 0
const CHROME4 := 1
const METAL := 2
const CHROME2 := 3
# PartObjectColor2 (ZzzObject.cpp:6785-6866, 2f5e176): tint of the CHROME2 / CHROME4 pass (+11..+15).
# 0 = white x BodyLight, 1 = orange (1, 0.5, 0) x BodyLight, 2 = blue (0, 0.5, 1) x BodyLight, 3 = plain white 1.0.
const SHINE_TINTS := [Vector3(1, 1, 1), Vector3(1, 0.5, 0), Vector3(0, 0.5, 1)]
const SHINE_ARMOR := {4: 1, 14: 1, 15: 1, 17: 1, 18: 2, 21: 3, 39: 1, 40: 1, 41: 1, 42: 1, 43: 2, 44: 3}  # groups 7..11
const SHINE_ITEMS := {"4_5": 2, "4_13": 2, "0_14": 2, "5_5": 2, "0_18": 0}
const ADDITIVE_RULES := {
	"lightning_4sq": {"frames": Vector2i(4, 1), "fps": 12.0},
	"elec_light01_1x5": {"frames": Vector2i(1, 5), "fps": 15.0},
}

var catalog: Dictionary
var player: Mub              # MuMain reference animations: ids = PLAYER_* enum of the client source
var player_local: Mub        # installed client's player.bmd: ids 1000 + index (newer actions, other order)
var mu_root: Node3D          # MU space (Z up, units ~cm) -> Godot (Y up, metres)
var skel: Skeleton3D
var body_skin: Skin
var effects_enabled := true
var shine_color := Color(1, 1, 1)
var scene_light := Color(1, 1, 1)

var equipped := {}           # slot -> item dict (or {} for none / class default body)
var levels := {}             # slot -> 0..15
var glow_override := {}      # slot -> Color
var _nodes := {}             # slot -> Array[Node]
var _wing_skel: Skeleton3D
var _wing_mub: Mub
var _wing_t := 0.0
var _items_by_id := {}
var shadow: MuShadow          # enable_shadow(true)

# animation state
var action_id := -1
var action_loop := true
var action_t := 0.0          # seconds since start
var action_kps := 6.25
var _prev_pos: PackedVector3Array
var _prev_rot: Array
var _fade := 0.0
var hover_offset := 0.0      # root lift applied to non-fly actions while wings are worn
var _lift := 0.0
var paused := false

var _base_shader: Shader = preload("res://shaders/mu_base.gdshader")
var _chrome_shader: Shader = preload("res://shaders/mu_chrome.gdshader")
var _add_shader: Shader = preload("res://shaders/mu_additive.gdshader")
var _sprite_shader: Shader = preload("res://shaders/mu_sprite.gdshader")
var _tex_chrome: Texture2D = preload("res://textures/chrome01.png")
var _tex_chrome2: Texture2D = preload("res://textures/chrome02.png")
var _tex_shiny: Texture2D = preload("res://textures/shiny01.png")
var _sprite_tex := {}
var _quad := QuadMesh.new()


func setup() -> void:
	catalog = JSON.parse_string(FileAccess.get_file_as_string(catalog_file))
	for slot in catalog["slots"]:
		for it in catalog["slots"][slot]:
			_items_by_id[it["id"]] = it
	player = Mub.open(data_dir + "player.mub")
	if FileAccess.file_exists(data_dir + "player_local.mub"):
		player_local = Mub.open(data_dir + "player_local.mub")
	mu_root = Node3D.new()
	mu_root.name = "MU"
	mu_root.transform = Transform3D(Basis(Vector3.RIGHT, -PI / 2).scaled(Vector3.ONE * 0.01), Vector3.ZERO)
	add_child(mu_root)
	skel = player.build_skeleton(int(stance()["ground"]))
	skel.name = "Skeleton"
	mu_root.add_child(skel)
	body_skin = Skin.new()
	for b in skel.get_bone_count():
		body_skin.add_bind(b, Transform3D.IDENTITY)
	var fly := act(int(stance()["fly"]))
	var gnd := act(int(stance()["ground"]))
	if not fly.is_empty() and not gnd.is_empty():
		hover_offset = _mean_root_z(fly) - _mean_root_z(gnd)
	for s in SLOTS:
		levels[s] = 15
	var d: Dictionary = catalog["default"]
	for s in SLOTS:
		equip(s, d.get(s) if d.get(s) != null else "")
	play_idle()


## Idle actions for the current weapons. catalog.stance = {"default": {ground, fly},
## "by_group": {"<item group>": {ground, fly}}, "by_item": {"<g>_<i>": {...}}} (right hand first, then left).
func stance() -> Dictionary:
	var st: Dictionary = catalog.get("stance", {})
	var d: Dictionary = st.get("default", {"ground": 10, "fly": 20})
	for slot in ["right", "left"]:
		var it: Dictionary = equipped.get(slot, {})
		if it.is_empty():
			continue
		if st.get("by_item", {}).has(it["id"]):
			return st["by_item"][it["id"]]
		if st.get("by_group", {}).has(str(int(it["group"]))):
			return st["by_group"][str(int(it["group"]))]
	return d


## Animation data for an action id (>= 1000 -> installed client's player.bmd).
func act(id: int) -> Dictionary:
	if id >= 1000:
		return player_local.action(id - 1000) if player_local else {}
	return player.action(id)


func has_act(id: int) -> bool:
	if id >= 1000:
		return player_local != null and player_local.has_action(id - 1000)
	return player.has_action(id)


func _mean_root_z(a: Dictionary) -> float:
	var nb := player.bone_count()
	var z := 0.0
	for k in a["keys"]:
		z += a["pos"][k * nb].z
	return z / max(1, a["keys"])


func item(id: String) -> Dictionary:
	return _items_by_id.get(id, {})


func has_wing() -> bool:
	return not equipped.get("wing", {}).is_empty()


# ------------------------------------------------------------------ equipment
func equip(slot: String, id: String) -> void:
	for n in _nodes.get(slot, []):
		n.queue_free()
	_nodes[slot] = []
	if slot == "wing":
		_wing_skel = null
		_wing_mub = null
	var it := item(id)
	equipped[slot] = it
	var file := ""
	if not it.is_empty():
		file = "items/%s.mub" % it["id"]
	elif slot in BODY_SLOTS and catalog["body_default"].has(slot):
		file = "items/%s.mub" % catalog["body_default"][slot]
	if file == "":
		return
	var m := Mub.open(data_dir + file)
	if m == null:
		return
	if slot in BODY_SLOTS:
		for e in m.build_meshes(true):
			var mi := _mesh_instance(e, slot, not it.is_empty())
			mi.skin = body_skin
			skel.add_child(mi)
			mi.skeleton = NodePath("..")
			_nodes[slot].append(mi)
	elif slot == "wing":
		var att := BoneAttachment3D.new()
		att.bone_name = skel.get_bone_name(int(catalog["bones"]["back"]))
		skel.add_child(att)
		_nodes[slot].append(att)
		_wing_mub = m
		_wing_skel = m.build_skeleton(0)
		att.add_child(_wing_skel)
		var wskin := Skin.new()
		for b in _wing_skel.get_bone_count():
			wskin.add_bind(b, Transform3D.IDENTITY)
		for e in m.build_meshes(true):
			var mi := _mesh_instance(e, slot, false)
			mi.skin = wskin
			_wing_skel.add_child(mi)
			mi.skeleton = NodePath("..")
		_build_sprites(it)
	else:
		var att := BoneAttachment3D.new()
		att.bone_name = skel.get_bone_name(int(catalog["bones"][slot]))
		skel.add_child(att)
		_nodes[slot].append(att)
		for e in m.build_meshes(false):
			att.add_child(_mesh_instance(e, slot, true))
	if player != null and (action_id < 0 or action_loop):
		play_idle()
	if shadow != null:
		shadow.refresh()


## Meshes (with this slot's level materials) of the equipped item, for effects that draw a copy of the
## weapon (Twisting Slash, Rageful Blow...). -> Array of MeshInstance3D (unparented, MU units).
func item_copy(slot: String) -> Array:
	var it: Dictionary = equipped.get(slot, {})
	var out := []
	if it.is_empty():
		return out
	var m := Mub.open(data_dir + "items/%s.mub" % it["id"])
	if m == null:
		return out
	for e in m.build_meshes(false):
		out.append(_mesh_instance(e, slot, true))
	return out


func set_level(slot: String, lvl: int) -> void:
	levels[slot] = clampi(lvl, 0, 15)
	refresh_materials(slot)


func set_effects(on: bool) -> void:
	effects_enabled = on
	for s in SLOTS:
		refresh_materials(s)


func refresh_materials(slot: String) -> void:
	for n in _nodes.get(slot, []):
		for mi in _meshes_under(n):
			if mi.has_meta("mu_entry"):
				mi.material_override = _material(mi.get_meta("mu_entry"), slot, mi.get_meta("mu_level_ok"))
			elif mi.has_meta("mu_sprite"):
				mi.visible = effects_enabled


func _meshes_under(n: Node) -> Array:
	var out := []
	if n is MeshInstance3D:
		out.append(n)
	for c in n.get_children():
		out += _meshes_under(c)
	return out


func _mesh_instance(e: Dictionary, slot: String, level_ok: bool) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = e["mesh"]
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 400.0
	var it: Dictionary = equipped.get(slot, {})
	var ok: bool = level_ok and not bool(it.get("no_level", false))
	mi.set_meta("mu_entry", e)
	mi.set_meta("mu_level_ok", ok)
	mi.material_override = _material(e, slot, ok)
	return mi


func glow_color(slot: String) -> Color:
	if glow_override.has(slot):
		return glow_override[slot]
	var it: Dictionary = equipped.get(slot, {})
	var g: Array = it.get("glow", [1, 0.5, 0])
	return Color(g[0], g[1], g[2])


func _material(e: Dictionary, slot: String, level_ok: bool) -> Material:
	var tex: Texture2D = e["tex"]
	if e["blend"] == "add":
		var m := ShaderMaterial.new()
		m.shader = _add_shader
		m.set_shader_parameter("tex", tex)
		var key := String(e["texname"]).to_lower().get_basename()
		var r: Dictionary = ADDITIVE_RULES.get(key, {})
		if r.has("frames") and effects_enabled:
			m.set_shader_parameter("frames", r["frames"])
			m.set_shader_parameter("frame_fps", r["fps"])
		m.set_shader_parameter("glow", 1.0 if effects_enabled else 0.0)
		return m
	var base := ShaderMaterial.new()
	base.shader = _base_shader
	base.set_shader_parameter("albedo_tex", tex)
	base.set_shader_parameter("alpha_mask", e["blend"] == "mask")
	var light := Vector3(scene_light.r, scene_light.g, scene_light.b)
	var lvl: int = levels.get(slot, 0) if (level_ok and effects_enabled) else 0
	var gc := glow_color(slot)
	var glow := Vector3(gc.r, gc.g, gc.b)
	var passes := []
	var body := light
	if lvl >= 7:
		body = light * (0.8 if lvl < 9 else 0.9)
		var shine := Vector3(shine_color.r, shine_color.g, shine_color.b) * body
		var sc := shine_class(slot)
		if sc == 3:
			shine = Vector3(shine_color.r, shine_color.g, shine_color.b)
		elif sc > 0:
			shine *= SHINE_TINTS[sc]
		if lvl >= 13:
			passes = [[CHROME4, shine], [METAL, glow], [CHROME, glow]]
		elif lvl >= 11:
			passes = [[CHROME2, shine], [METAL, glow], [CHROME, glow]]
		elif lvl >= 9:
			passes = [[CHROME, glow], [METAL, glow]]
		else:
			passes = [[CHROME, glow]]
	elif lvl >= 5:   # ZzzObject.cpp:10213: Light x (0.5, 0.7, 1) x g_Luminosity (pulsing 0.45..0.75)
		body = light * Vector3(0.5, 0.7, 1.0)
	elif lvl >= 3:   # ZzzObject.cpp:10206: Light x (1, 0.6, 0.6) x g_Luminosity
		body = light * Vector3(1.0, 0.6, 0.6)
	base.set_shader_parameter("body_light", body)
	base.set_shader_parameter("level_pulse", lvl >= 3 and lvl < 7)
	var last: Material = base
	for p in passes:
		var c := ShaderMaterial.new()
		c.shader = _chrome_shader
		c.set_shader_parameter("mode", p[0])
		c.set_shader_parameter("color", p[1])
		c.set_shader_parameter("chrome_tex", _tex_chrome)
		c.set_shader_parameter("chrome2_tex", _tex_chrome2)
		c.set_shader_parameter("shiny_tex", _tex_shiny)
		c.render_priority = 1
		last.next_pass = c
		last = c
	return base


## PartObjectColor2 colour class of the equipped item (see SHINE_ARMOR): 0 white, 1 orange, 2 blue, 3 full white.
func shine_class(slot: String) -> int:
	var it: Dictionary = equipped.get(slot, {})
	if it.is_empty():
		return 0
	var id := String(it["id"])
	if SHINE_ITEMS.has(id):
		return SHINE_ITEMS[id]
	var g := int(it.get("group", -1))
	if g >= 7 and g <= 11:
		return SHINE_ARMOR.get(int(id.get_slice("_", 1)), 0)
	return 0


# ------------------------------------------------------------------ ground shadow (MuShadow)
## Client planar shadow of body, weapons and wings. opts: see MuShadow.attach (alpha, axis_deg, ground_y).
func enable_shadow(on: bool, opts := {}) -> MuShadow:
	if on and shadow == null:
		shadow = MuShadow.attach(self, mu_root, opts)
	elif shadow != null:
		shadow.enabled = on
	return shadow


# ------------------------------------------------------------------ wing sprites (Effects.json "onBones")
func sprite_texture(name: String) -> Texture2D:
	if _sprite_tex.has(name):
		return _sprite_tex[name]
	var rel: String = catalog.get("sprite_files", {}).get(name, "")
	var tex: Texture2D = null
	if rel != "":
		var img := Image.new()
		img.load_jpg_from_buffer(FileAccess.get_file_as_bytes(data_dir + rel))
		tex = ImageTexture.create_from_image(img)
	_sprite_tex[name] = tex
	return tex


func _range(v) -> Array:   # number or {"shape":"bounce","from","to","seconds"} -> [from, to, seconds]
	if v is Dictionary:
		return [float(v["from"]), float(v["to"]), float(v.get("seconds", 1.0))]
	return [float(v), float(v), 1.0]


func _build_sprites(it: Dictionary) -> void:
	if _wing_skel == null:
		return
	_quad.size = Vector2(1, 1)
	for g in it.get("sprites", []):
		var tex := sprite_texture(g["sprite"])
		if tex == null:
			continue
		var sc := _range(g.get("scale", 1.0))
		var col = g.get("color", [1, 1, 1])
		var c0 := Vector3.ONE
		var c1 := Vector3.ONE
		var secs: float = sc[2]
		if col is Array:
			for k in 3:
				var r := _range(col[k])
				c0[k] = r[0]; c1[k] = r[1]
				if col[k] is Dictionary:
					secs = r[2]
		var mat := ShaderMaterial.new()
		mat.shader = _sprite_shader
		mat.render_priority = 2
		mat.set_shader_parameter("tex", tex)
		mat.set_shader_parameter("scale_range", Vector2(sc[0], sc[1]))
		mat.set_shader_parameter("color_from", c0)
		mat.set_shader_parameter("color_to", c1)
		mat.set_shader_parameter("seconds", secs)
		mat.set_shader_parameter("tex_width_m", tex.get_width() * 0.01)
		for b in g["bones"]:
			if int(b) >= _wing_skel.get_bone_count():
				continue
			var att := BoneAttachment3D.new()
			att.bone_idx = int(b)
			_wing_skel.add_child(att)
			var mi := MeshInstance3D.new()
			mi.mesh = _quad
			mi.material_override = mat
			mi.extra_cull_margin = 16.0
			mi.set_meta("mu_sprite", true)
			mi.visible = effects_enabled
			att.add_child(mi)


# ------------------------------------------------------------------ animation
func play_idle() -> void:
	var fly := act(int(stance()["fly"]))
	var gnd := act(int(stance()["ground"]))
	if not fly.is_empty() and not gnd.is_empty():
		hover_offset = _mean_root_z(fly) - _mean_root_z(gnd)
	play(int(stance()["fly"]) if has_wing() else int(stance()["ground"]), true)


func action_speed(id: int) -> float:
	var sp: Dictionary = catalog.get("play_speed", {})
	return float(sp.get(str(id), 0.25)) * KEYS_PER_TICK_FPS


func play(id: int, loop: bool) -> void:
	if not has_act(id):
		return
	if action_id >= 0:
		_prev_pos = PackedVector3Array()
		_prev_rot = []
		for b in skel.get_bone_count():
			_prev_pos.append(skel.get_bone_pose_position(b))
			_prev_rot.append(skel.get_bone_pose_rotation(b))
		_fade = XFADE
	action_id = id
	action_loop = loop
	action_t = 0.0
	action_kps = action_speed(id)
	# lift ground actions while wings are worn; actions already airborne (fly variants) keep their own height
	_lift = 0.0
	if has_wing() and id != int(stance()["fly"]):
		var gnd := act(int(stance()["ground"]))
		if not gnd.is_empty() and _mean_root_z(act(id)) < _mean_root_z(gnd) + hover_offset * 0.5:
			_lift = hover_offset


func action_duration(id: int) -> float:
	if not has_act(id):
		return 0.0
	return act(id)["keys"] / action_speed(id)


func _process(delta: float) -> void:
	if paused or player == null or action_id < 0:
		return
	action_t += delta
	_fade = maxf(0.0, _fade - delta)
	var a := act(action_id)
	var nk: int = a["keys"]
	var f: float = action_t * action_kps
	if not action_loop and f >= nk - 1:
		var done := action_id
		play_idle()
		action_finished.emit(done)
		return
	if action_loop:
		f = fmod(f, float(nk))
	var k0 := int(f) % nk
	var k1 := (k0 + 1) % nk if action_loop else mini(k0 + 1, nk - 1)
	var t: float = f - floor(f)
	var nb := skel.get_bone_count()
	var lift := _lift
	var w := 1.0 - (_fade / XFADE if XFADE > 0.0 else 0.0)
	w = w * w * (3.0 - 2.0 * w)
	for b in nb:
		var p: Vector3 = a["pos"][k0 * nb + b].lerp(a["pos"][k1 * nb + b], t)
		var q: Quaternion = a["rot"][k0 * nb + b].slerp(a["rot"][k1 * nb + b], t)
		if b == 0:
			p.z += lift
		if w < 1.0 and _prev_pos.size() == nb:
			p = _prev_pos[b].lerp(p, w)
			q = (_prev_rot[b] as Quaternion).slerp(q, w)
		skel.set_bone_pose_position(b, p)
		skel.set_bone_pose_rotation(b, q)
	_animate_wing(delta)


func _animate_wing(delta: float) -> void:
	if _wing_skel == null or _wing_mub == null:
		return
	var acts: Dictionary = _wing_mub.js.get("actions", {})
	if acts.is_empty():
		return
	var a := _wing_mub.action(int(acts.keys()[0]))
	var nk: int = a["keys"]
	_wing_t += delta
	var f: float = fmod(_wing_t * 0.25 * KEYS_PER_TICK_FPS, float(nk))
	var k0 := int(f) % nk
	var k1 := (k0 + 1) % nk
	var t: float = f - floor(f)
	var nb := _wing_skel.get_bone_count()
	for b in nb:
		_wing_skel.set_bone_pose_position(b, a["pos"][k0 * nb + b].lerp(a["pos"][k1 * nb + b], t))
		_wing_skel.set_bone_pose_rotation(b, (a["rot"][k0 * nb + b] as Quaternion).slerp(a["rot"][k1 * nb + b], t))


## Global position (Godot space) of a player bone, for effects.
func bone_global(b: int) -> Vector3:
	return skel.global_transform * skel.get_bone_global_pose(b).origin


## MU-space -> Godot global helpers for effects (MU units, Z up, character faces -Y).
func mu_to_global(p: Vector3) -> Vector3:
	return mu_root.global_transform * p
