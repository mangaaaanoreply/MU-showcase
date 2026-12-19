## MU monster assembled from data/monsters/<key>.mub (written by _analysis/export_monsters.py).
## Contract: _analysis/desktop_live/DESIGN.md "Monster contract"; numbers: _analysis/fx_specs/MONSTERS.md.
## Node layout: MuMonster (scale 1, rotation.y = yaw) -> mu_root (MU space, Z up, 0.01 * def.scale)
##   -> Skeleton3D (MU bones, identity binds) -> skinned meshes, BoneAttachment3D weapons.
## Animation: frame += PlaySpeed (keys per tick) at 25 ticks/s, crossfaded; die holds its last frame.
## Attacks follow the client's attack clock (ZzzCharacter.cpp:4157-4170, AttackStage default branch :3050):
## AttackTime starts at 1, +1 per tick; the hit lands when the attack action reaches frame 5 or when
## AttackTime reaches 15, whichever comes first. AttackEffect runs every tick in between.
class_name MuMonster
extends Node3D

signal gone

const DATA := "res://data/"
const TPS := 25.0                  # MU ticks per second (PlaySpeed is keys per tick)
const XFADE := 0.2
const HIT_FRAME := 5.0             # ATTACK_IMPACT_FRAME, ZzzCharacter.cpp:2591
const LIMIT_ATTACK_TIME := 15      # g_iLimitAttackTime, ZzzCharacter.cpp:264
const ONE_SHOT := ["attack1", "attack2", "attack3", "attack4", "attack5", "shock", "appear", "die"]

static var _mub_cache := {}

var def: Dictionary
var data_dir := DATA
var mub: Mub
var mu_root: Node3D
var skel: Skeleton3D
var mu_scale := 1.0

var _anim := ""
var _loop := true
var _t := 0.0
var _kps := 6.25
var _act: Dictionary = {}
var _act_lock := false
var _prev_pos := PackedVector3Array()
var _prev_rot: Array = []
var _fade := 0.0
var _dead := false
var _die_t := -1.0
var _alpha := 1.0
var _attack_count := 0            # SwordCount-like rotation counter of the attack pattern
var _mats: Array = []             # [ShaderMaterial, kind] for alpha / fade switching
var _hover := 0.0                 # Budge Dragon walk bounce (MU units)
var _hover_timer := 0.0
var _look_fx = null               # always-on visuals: fx_monsters.gd object running look_<key>()
var _fx_script: Script = null

var _base_shader: Shader = preload("res://shaders/mu_monster.gdshader")
var _fade_shader: Shader = preload("res://shaders/mu_monster_fade.gdshader")
var _chrome_shader: Shader = preload("res://shaders/mu_chrome.gdshader")
var _madd_shader: Shader = preload("res://shaders/mu_monster_add.gdshader")
var _tex_chrome: Texture2D = preload("res://textures/chrome01.png")
var _tex_chrome2: Texture2D = preload("res://textures/chrome02.png")
var _tex_shiny: Texture2D = preload("res://textures/shiny01.png")


# ------------------------------------------------------------------ setup
func setup(d: Dictionary) -> void:
	def = d
	mu_scale = float(d.get("scale", 1.0))
	mub = _open(String(d["mub"]))
	mu_root = Node3D.new()
	mu_root.name = "MU"
	mu_root.transform = Transform3D(Basis(Vector3.RIGHT, -PI / 2).scaled(Vector3.ONE * 0.01 * mu_scale),
			Vector3(0, float(d.get("look", {}).get("lift", 0.0)) * 0.01, 0))   # flying monsters hover above their shadow
	add_child(mu_root)
	skel = mub.build_skeleton(int(_anims().get("stop1", 0)))
	skel.name = "Skeleton"
	mu_root.add_child(skel)
	var skin := Skin.new()
	for b in skel.get_bone_count():
		skin.add_bind(b, Transform3D.IDENTITY)
	var look: Dictionary = d.get("look", {})
	var hidden := int(look.get("hiddenMesh", -1))
	var meshes: Array = mub.build_meshes(true)
	for e in meshes:
		_mesh_tex[int(e["index"])] = e["tex"]
	for e in meshes:
		if int(e["index"]) == hidden or hidden == -2:
			continue
		var mi := MeshInstance3D.new()
		mi.mesh = e["mesh"]
		mi.skin = skin
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.extra_cull_margin = 600.0
		var mat: Material = _layer_material(e, look) if look.has("layers") else _body_material(e, look)
		if mat == null:
			continue
		mi.material_override = mat
		skel.add_child(mi)
		mi.skeleton = NodePath("..")
	for w in d.get("weapons", []):
		_add_weapon(w)
	if ResourceLoader.exists("res://scripts/fx/fx_monsters.gd"):
		_fx_script = load("res://scripts/fx/fx_monsters.gd")
	play("stop1", true)
	_start_look()


func _open(rel: String) -> Mub:
	if not _mub_cache.has(rel):
		_mub_cache[rel] = Mub.open(data_dir + rel)
	return _mub_cache[rel]


func _anims() -> Dictionary:
	return def.get("anims", {})


func _add_weapon(w: Dictionary) -> void:
	var m := _open(String(w["mub"]))
	if m == null or int(w["bone"]) >= skel.get_bone_count():
		return
	var att := BoneAttachment3D.new()
	att.bone_idx = int(w["bone"])
	skel.add_child(att)
	for e in m.build_meshes(false):
		var mi := MeshInstance3D.new()
		mi.mesh = e["mesh"]
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.extra_cull_margin = 400.0
		mi.material_override = _item_material(e, int(w.get("level", 0)), w.get("glow", [1, 0.5, 0]))
		att.add_child(mi)


# ------------------------------------------------------------------ materials
## Per-model draw rules hard-coded in the client (MONSTERS.md "Looks"): glow mesh, its BlendMeshLight driver,
## StreamMesh / UV scroll per second.
const MODEL_LOOK := {
	"Monster12": {"glow": 1, "glow_mode": "flicker"},                    # Gorgon eyes: (rand%10)*0.1 per tick (ZC:6076-6077)
	"Monster16": {"glow": 0, "scroll": Vector2(0, -0.5)},                # Ice Monster: whole body glow, V wraps in 2 s (ZC:6093-6094)
	"Monster38": {"glow": 5, "glow_mode": "attack"},                     # Hydra: 0 -> 1 by 0.1/tick while attacking (ZC:6004-6017)
	"Monster28": {"stream": 1, "scroll": Vector2(0, -1.0)},              # Balrog: StreamMesh 1, V wraps in 1 s (ZC:6028-6029)
	"Monster27": {"scroll": Vector2(-0.1, 0)},                           # Devil layer U, wraps in 10 s (ZC:6031-6032)
}

var _head_angle := Vector2.ZERO   # HeadAngle (yaw, pitch) degrees, smoothed 20 %/tick toward _head_target
var _head_target := Vector2.ZERO
var _look_world := Vector3.ZERO
var _has_look := false
var _blood_done := false
var _glow_mats: Array = []        # [ShaderMaterial, base glow] driven per tick (flicker / attack ramp)
var _glow_level := 0.0
var _tick_acc := 0.0
var _mesh_tex := {}


func _model_look() -> Dictionary:
	return MODEL_LOOK.get(String(def.get("model_file", "")).get_file().get_basename(), {})


func _add_material(tex: Texture2D, color := Vector3.ONE, glow := 1.0, scroll := Vector2.ZERO) -> ShaderMaterial:
	var a := ShaderMaterial.new()
	a.shader = _madd_shader
	a.set_shader_parameter("tex", tex)
	a.set_shader_parameter("color", color)
	a.set_shader_parameter("glow", glow)
	a.set_shader_parameter("uv_scroll", scroll)
	a.render_priority = 1
	_mats.append([a, "add", glow])
	return a


## A monster mesh as the client draws it (MONSTERS.md §1-3): glow mesh = additive BodyLight x BlendMeshLight;
## StreamMesh = unlit scrolling; else lit texture (+ alpha test for .tga), then the render style's layers.
func _body_material(e: Dictionary, look: Dictionary) -> Material:
	var idx := int(e["index"])
	var ml := _model_look()
	var style := String(look.get("renderStyle", ""))
	var glow_mesh := int(ml.get("glow", look.get("glowMesh", -1)))
	if String(e["blend"]) == "add" or idx == glow_mesh:
		var g := float(look.get("glowLight", 1.0)) if idx == glow_mesh else 1.0
		if ml.get("glow_mode", "") == "attack":
			g = 0.0
		var a := _add_material(e["tex"], Vector3.ONE, g, ml.get("scroll", Vector2.ZERO) if idx == glow_mesh else Vector2.ZERO)
		if ml.has("glow_mode") and idx == glow_mesh:
			_glow_mats.append(a)
		return a
	var m := ShaderMaterial.new()
	m.shader = _base_shader
	m.set_shader_parameter("albedo_tex", e["tex"])
	m.set_shader_parameter("alpha_mask", String(e["blend"]) == "mask")
	m.set_shader_parameter("lit", bool(look.get("light", true)) and idx != int(ml.get("stream", -1)))
	if idx == int(ml.get("stream", -1)):
		m.set_shader_parameter("uv_scroll", ml.get("scroll", Vector2.ZERO))
	var body := Vector3.ONE
	var passes: Array = []
	if not (idx in look.get("noneBlendMeshes", [])):
		passes = _style_passes(style, idx, e)
	if not passes.is_empty() and passes[0][0] is String and passes[0][0] == "body":
		body = passes[0][1]
		passes = passes.slice(1)
	m.set_shader_parameter("body_light", body)
	_mats.append([m, "base", 1.0])
	var last: Material = m
	for p in passes:
		var c: Material
		if p[0] is String:              # ["tex", texture, colour, scroll, pulse]: BRIGHT texture layer on mesh UVs
			c = _add_material(p[1], p[2], 1.0, p[3])
			c.set_shader_parameter("pulse", p[4])
		else:
			c = _chrome_pass(int(p[0]), p[1], p[2] if p.size() > 2 else null)
		last.next_pass = c
		last = c
	return m


## A mesh drawn by its RenderStyles.json layers (look.layers, converted by export_monsters.py style_layers):
## the first "base" layer covering the mesh is its textured pass (BodyLight = light, optional texture override and
## UV scroll; additive when it is the glow mesh), "glow" layers add the texture (BRIGHT, BlendMeshLight = glow or a
## pulse between wave[0] and wave[1] over wave[2] s), "refl" layers add a chrome pass (mode 0 CHROME = slowDrift,
## 1 CHROME4 = stripes, 2 METAL = stillShine, 3 CHROME2 = fastSweep; tex = the reflection texture).
## A mesh no layer covers is not drawn; one only glow / refl layers cover is drawn additively only.
func _layer_material(e: Dictionary, look: Dictionary) -> Material:
	var idx := int(e["index"])
	var glow_mesh := int(look.get("glowMesh", -1))
	var mesh_tex: Texture2D = e["tex"]
	var first: Material = null
	var last: Material = null
	var has_base := false
	for L in look["layers"]:
		if not _layer_covers(L.get("m", "all"), idx):
			continue
		var k := String(L["k"])
		if k == "base" and has_base:
			continue
		var tex: Texture2D = mub.texture(int(L.get("tex", -1))) if int(L.get("tex", -1)) >= 0 else mesh_tex
		var lt: Array = L.get("light", [1, 1, 1])
		var col := Vector3(lt[0], lt[1], lt[2])
		var sc: Array = L.get("scroll", [0, 0])
		var c: Material
		if k == "base" and idx != glow_mesh and String(e["blend"]) != "add":
			has_base = true
			var m := ShaderMaterial.new()
			m.shader = _base_shader
			m.set_shader_parameter("albedo_tex", tex)
			m.set_shader_parameter("alpha_mask", String(e["blend"]) == "mask")
			m.set_shader_parameter("lit", bool(look.get("light", true)))
			m.set_shader_parameter("uv_scroll", Vector2(sc[0], sc[1]))
			m.set_shader_parameter("body_light", col)
			_mats.append([m, "base", 1.0])
			c = m
		elif k == "base" or k == "glow":
			has_base = has_base or k == "base"
			var a := _add_material(tex, col, float(L.get("glow", 1.0)), Vector2(sc[0], sc[1]))
			if L.has("wave"):
				var w: Array = L["wave"]
				a.set_shader_parameter("wave", Vector3(w[0], w[1], w[2]))
			c = a
		else:
			var r := _chrome_pass(int(L.get("mode", 0)), col, tex if int(L.get("tex", -1)) >= 0 else null)
			if String(e["blend"]) == "mask":
				r.set_shader_parameter("use_mask", true)
				r.set_shader_parameter("mask_tex", mesh_tex)
			c = r
		if first == null:
			first = c
		else:
			last.next_pass = c
		last = c
	return first


static func _layer_covers(m, idx: int) -> bool:
	if m is String:
		return true
	if m is Dictionary:
		return not (float(idx) in m.get("but", []) or idx in m.get("but", []))
	return float(idx) in m or idx in m


## Render-style layers after the TEXTURE layer (RenderStyles.json via MONSTERS.md §3). [mode, colour, tex?] are
## chrome passes (mu_chrome modes 0 CHROME, 2 METAL, 3 CHROME2); ["body", colour] sets the TEXTURE BodyLight.
func _style_passes(style: String, mesh: int, e: Dictionary) -> Array:
	var out: Array = []
	match style:
		"balrogChrome":                  # RS:99 - CHROME|BRIGHT on all meshes, (1, 0.2, 0)
			out = [[0, Vector3(1.0, 0.2, 0.0)]]
		"goldenChrome":                  # RS:700 - METAL|BRIGHT + CHROME|BRIGHT, (1, 0.5, 0)
			out = [[2, Vector3(1.0, 0.5, 0.0)], [0, Vector3(1.0, 0.5, 0.0)]]
		"devil":                         # RS:459 - BodyLight 1, then Chrome01 on mesh 0's UVs, scrolling U, (0.4, 0.6, 1)
			out = [["body", Vector3.ONE]]
			if mesh == 0:
				out.append(["tex", _tex_chrome, Vector3(0.4, 0.6, 1.0), _model_look().get("scroll", Vector2.ZERO), 0.0])
		"phantomKnight":                 # RS:1244 - BodyLight 1, CHROME|BRIGHT with Effect/bab2, (0.9, 0.8, 1)
			out = [["body", Vector3.ONE], [0, Vector3(0.9, 0.8, 1.0), _mon_tex("bab2")]]
		"drakan":                        # RS:526 - meshes 1 and 2: CHROME (0.2, 0.2, 0.8) + CHROME2 (1, 1, 1), additive
			if mesh == 1 or mesh == 2:
				out = [[0, Vector3(0.2, 0.2, 0.8)], [3, Vector3.ONE]]
	if _model_look().get("glow_mode", "") == "attack":        # Hydra extra passes (ZO:2140-2148)
		if mesh == 0 and _mesh_tex.has(6):
			out.append(["tex", _mesh_tex[6], Vector3.ONE, Vector2.ZERO, 1.0])
		elif mesh == 3:
			out.append([0, Vector3.ONE])
	return out


func _chrome_pass(mode: int, color: Vector3, tex = null) -> ShaderMaterial:
	var c := ShaderMaterial.new()
	c.shader = _chrome_shader
	c.set_shader_parameter("mode", mode)
	c.set_shader_parameter("color", color)
	c.set_shader_parameter("chrome_tex", tex if tex != null and mode == 0 else _tex_chrome)
	c.set_shader_parameter("chrome2_tex", tex if tex != null and (mode == 1 or mode == 3) else _tex_chrome2)
	c.set_shader_parameter("shiny_tex", tex if tex != null and mode == 2 else _tex_shiny)
	c.render_priority = 1
	_mats.append([c, "chrome", 1.0])
	return c


## Texture from data/fx/textures_MON.mub (look-only textures such as Effect/bab2).
static var _mon_texmub: Mub = null
func _mon_tex(name: String) -> Texture2D:
	if _mon_texmub == null:
		_mon_texmub = Mub.open("res://data/fx/textures_MON.mub")
	if _mon_texmub == null:
		return null
	var arr: Array = _mon_texmub.js["textures"]
	for i in arr.size():
		if String(arr[i]["name"]).get_file().get_basename().to_lower() == name.to_lower():
			return _mon_texmub.texture(i)
	return null


## Weapon with its +level passes, as MuCharacter._material (ZzzObject.cpp RenderPartObjectEffect).
func _item_material(e: Dictionary, lvl: int, glow) -> Material:
	if e["blend"] == "add":
		return _add_material(e["tex"])
	var m := ShaderMaterial.new()
	m.shader = _base_shader
	m.set_shader_parameter("albedo_tex", e["tex"])
	m.set_shader_parameter("alpha_mask", e["blend"] == "mask")
	var gc := Vector3(glow[0], glow[1], glow[2])
	var body := Vector3.ONE
	var passes := []
	if lvl >= 7:
		body = Vector3.ONE * (0.8 if lvl < 9 else 0.9)
		if lvl >= 13:
			passes = [[1, body], [2, gc], [0, gc]]
		elif lvl >= 11:
			passes = [[3, body], [2, gc], [0, gc]]
		elif lvl >= 9:
			passes = [[0, gc], [2, gc]]
		else:
			passes = [[0, gc]]
	elif lvl >= 5:
		body = Vector3(0.5, 0.7, 1.0) * 0.8
	elif lvl >= 3:
		body = Vector3(1.0, 0.6, 0.6) * 0.8
	m.set_shader_parameter("body_light", body)
	_mats.append([m, "base", 1.0])
	var last: Material = m
	for p in passes:
		var c := _chrome_pass(int(p[0]), p[1])
		last.next_pass = c
		last = c
	return m


## Alpha() clamps BlendMeshLight <= Alpha every tick (AI:102-103): glow meshes fade with the body.
func set_alpha(a: float) -> void:
	_alpha = clampf(a, 0.0, 1.0)
	for rec in _mats:
		var m: ShaderMaterial = rec[0]
		match String(rec[1]):
			"base":
				m.shader = _base_shader if _alpha >= 0.999 else _fade_shader
				m.set_shader_parameter("alpha", _alpha)
			"add":
				m.set_shader_parameter("glow", minf(_alpha, float(rec[2])))
			"chrome":
				m.set_shader_parameter("intensity", _alpha)
	if _look_fx != null and _look_fx.has_method("set_alpha"):
		_look_fx.set_alpha(_alpha)


## Per-tick BlendMeshLight drivers (MODEL_LOOK glow_mode).
func _look_tick() -> void:
	if _glow_mats.is_empty():
		return
	var mode := String(_model_look().get("glow_mode", ""))
	var g := 1.0
	if mode == "flicker":
		g = randi_range(0, 9) * 0.1
	elif mode == "attack":
		_glow_level = clampf(_glow_level + (0.1 if _anim in ["attack1", "attack2"] else -0.1), 0.0, 1.0)
		g = _glow_level
	for m in _glow_mats:
		m.set_shader_parameter("glow", minf(g, _alpha))
		for rec in _mats:
			if rec[0] == m:
				rec[2] = g


# ------------------------------------------------------------------ head turn
var _head_bone: int:
	get:
		return int(def.get("head_bone", -1)) if skel != null and int(def.get("head_bone", -1)) < skel.get_bone_count() else -1


## The character the head follows (the client's TargetCharacter). face_point() sets it too.
func look_at_point(world: Vector3) -> void:
	_look_world = world
	_has_look = true


## MoveHead (AI:396-421) + the idle re-roll (ZC:5627-5632) + SmoothHeadAngles (AI:424-445), once per tick.
func _head_tick() -> void:
	if _head_bone < 0:
		return
	if not _dead:
		match _anim:
			"stop1":
				if randi() % 32 == 0:
					_head_target = Vector2(randf_range(-64, 63), randf_range(-16, 31))
			"walk":
				_head_target = _look_at_target() if _has_look else Vector2.ZERO
			_:
				_head_target = Vector2.ZERO
		if randi() % 32 == 0:              # any living non-hero character (ZC:5627-5632)
			_head_target = Vector2(randi() % 128 - 64, randi() % 32 - 16)
	for i in 2:
		var d := wrapf(_head_target[i] - _head_angle[i], -180.0, 180.0)
		_head_angle[i] = wrapf(_head_angle[i] + d * 0.2, -180.0, 180.0)


## LookAtTarget (AI:363-393; LookViewDegrees 90, LookEyeHeight 50, LookPitchPerUnit 0.2 from Movement/LookAt.h):
## turn = body yaw - bearing to the target when it is within 90 deg, nod = (target z - (z + 50)) * 0.2.
func _look_at_target() -> Vector2:
	var l := mu_frame().affine_inverse() * _look_world
	var rel := rad_to_deg(atan2(l.x, -l.y))
	if absf(rel) >= 90.0:
		return Vector2.ZERO
	return Vector2(-rel, (l.z - 50.0) * 0.2)


## End of the die action (ZC:3517-3521 -> CreateBlood, BlurSpark.cpp:458-481).
func _on_die_end() -> void:
	if _fx_script == null or get_parent() == null:
		return
	var fxo = _fx_script.new()
	if not fxo.has_method("blood_pool"):
		return
	var lib := FxLib.new()
	lib.mu_xform_on_ready = false
	get_parent().add_child(lib)
	lib.global_transform = mu_frame()
	lib.set_meta("fx", fxo)
	fxo.lib = lib
	fxo.mon = self
	fxo.blood_pool()


# ------------------------------------------------------------------ animation
func has_anim(anim: String) -> bool:
	return _anims().has(anim) and mub.has_action(int(_anims()[anim]))


func current_anim() -> String:
	return _anim


func speed(anim: String) -> float:
	return float(def.get("speeds", {}).get(anim, 0.25))


func anim_duration(anim: String) -> float:
	if not has_anim(anim):
		return 0.0
	var sp := speed(anim)
	if sp <= 0.0:
		return 0.0
	var id := int(_anims()[anim])
	var nk := int(mub.action(id)["keys"])
	if anim == "die" or anim in def.get("hold_last", []):
		return (nk - 1) / (sp * TPS)
	return _loop_keys(id, nk) / (sp * TPS)


## BMD::PlayAnimation (ZzzBMD.cpp:1187-1190): an action loops over NumKeys keys, or NumKeys-1 when its root
## positions are locked (the last key repeats the first). A one-shot action ends when the frame passes that.
func _loop_keys(id: int, nk: int) -> int:
	var e: Dictionary = mub.js["actions"].get(str(id), {})
	return nk - 1 if int(e.get("lock", 0)) == 1 else nk


func play(anim: String, loop := true) -> void:
	if _dead and anim != "die":
		return
	if not has_anim(anim):
		match anim:
			"stop2": anim = "stop1"
			"attack2", "attack3", "attack4", "attack5": anim = "attack1"
			_: return
		if not has_anim(anim):
			return
	if _anim != "":
		_prev_pos = PackedVector3Array()
		_prev_rot = []
		for b in skel.get_bone_count():
			_prev_pos.append(skel.get_bone_pose_position(b))
			_prev_rot.append(skel.get_bone_pose_rotation(b))
		_fade = XFADE
	_anim = anim
	_loop = loop and not (anim in ONE_SHOT)
	_t = 0.0
	_kps = speed(anim) * TPS
	_act = mub.action(int(_anims()[anim]))
	_act_lock = int(mub.js["actions"][str(int(_anims()[anim]))].get("lock", 0)) == 1


func is_busy() -> bool:
	return _anim.begins_with("attack") or _anim == "appear"


func is_dead() -> bool:
	return _dead


func height_m() -> float:
	return float(def.get("box_max_z", 150.0)) * mu_scale * 0.01


func face_point(world: Vector3) -> void:
	look_at_point(world)
	var p := global_position
	if Vector2(world.x - p.x, world.z - p.z).length() < 0.001:
		return
	rotation.y = atan2(world.x - p.x, world.z - p.z)


func _process(delta: float) -> void:
	if mub == null or _act.is_empty():
		return
	_tick_acc += delta
	while _tick_acc >= 1.0 / TPS:
		_tick_acc -= 1.0 / TPS
		_look_tick()
		_head_tick()
	if _dead and _die_t >= 0.0:
		_death_tick(delta)
		if not is_instance_valid(self) or is_queued_for_deletion():
			return
	_t += delta
	_fade = maxf(0.0, _fade - delta)
	var nk: int = _act["keys"]
	var kl := nk - 1 if _act_lock else nk
	var f: float = _t * _kps
	var k0: int
	var k1: int
	if _anim == "die" or (not _loop and _anim in def.get("hold_last", [])):
		# holdLastFrame: the frame stops at NumKeys - 0.01 (ZzzBMD.cpp:1178-1180): the last key is held
		if f >= nk - 1:
			f = nk - 1
			if _anim == "die" and not _blood_done:
				_blood_done = true
				_on_die_end()
		k0 = int(f)
		k1 = mini(k0 + 1, nk - 1)
	else:
		if not _loop and f >= kl:
			play("stop1", true)          # monster range: back to stop1 after attacks, shock, stop2 (monster-data.md)
			return
		f = fmod(f, float(kl))
		k0 = int(f) % nk
		k1 = (k0 + 1) % nk
	var t: float = f - floor(f)
	var nb := skel.get_bone_count()
	var hb := _head_bone
	var w := 1.0 - (_fade / XFADE)
	w = w * w * (3.0 - 2.0 * w)
	_update_hover(delta)
	for b in nb:
		var p: Vector3 = _act["pos"][k0 * nb + b].lerp(_act["pos"][k1 * nb + b], t)
		var q: Quaternion = (_act["rot"][k0 * nb + b] as Quaternion).slerp(_act["rot"][k1 * nb + b], t)
		if b == 0 and _act_lock:       # LockPositions: root x/y stay at key 0 (ZzzBMD.cpp:532-536, 600-604)
			var r0: Vector3 = _act["pos"][0]
			p.x = r0.x
			p.y = r0.y
		if w < 1.0 and _prev_pos.size() == nb:
			p = _prev_pos[b].lerp(p, w)
			q = (_prev_rot[b] as Quaternion).slerp(q, w)
		if b == hb and _head_angle != Vector2.ZERO:
			# key Euler angle[0] -= HeadAngle[0] (turn), angle[2] -= HeadAngle[1] (nod) (ZzzBMD.cpp:333-336, 403-411):
			# with AngleQuaternion = Rz*Ry*Rx that is Rz(-nod) * q * Rx(-turn).
			q = Quaternion(Vector3(0, 0, 1), deg_to_rad(-_head_angle.y)) * q * Quaternion(Vector3(1, 0, 0), deg_to_rad(-_head_angle.x))
		if b == 0:
			p.z += _hover
		skel.set_bone_pose_position(b, p)
		skel.set_bone_pose_rotation(b, q)


## Budge Dragon: while it walks, Position[2] += -|sin(Timer)|*70 + 70, Timer += 0.15 per tick
## (ZzzCharacter.cpp:6415-6419); it settles back on the ground otherwise.
func _update_hover(delta: float) -> void:
	if not String(def.get("model_file", "")).ends_with("Monster03.bmd"):
		return
	if _anim == "walk" and not _dead:
		_hover_timer += 0.15 * TPS * delta
		_hover = (-absf(sin(_hover_timer)) * 70.0 + 70.0) / maxf(mu_scale, 0.01)   # world units -> bone space
	else:
		_hover = move_toward(_hover, 0.0, 70.0 * 4.0 * delta)


# ------------------------------------------------------------------ combat
## Plays the next attack of the client's pattern and runs the attack effect (FxLib per cast, parented to
## fx_parent, in this monster's MU frame at cast time). Returns seconds until the hit lands on `target`.
func attack(target: Node3D, fx_parent: Node3D) -> float:
	if _dead:
		return 0.0
	var pattern: Array = def.get("attack_anims", ["attack1", "attack2", "attack2"])
	var anim: String = pattern[_attack_count % pattern.size()]
	_attack_count += 1
	if target != null:
		face_point(target.global_position)
	play(anim, false)
	var sp := speed(_anim)
	var hit_tick := LIMIT_ATTACK_TIME - 1        # AttackTime 1 at the start, reaches 15 after 14 ticks
	if sp > 0.0 and int(_act["keys"]) > int(HIT_FRAME):
		hit_tick = mini(hit_tick, int(ceil(HIT_FRAME / sp)))
	var hit_s := hit_tick / TPS
	if fx_parent == null or _fx_script == null:
		return hit_s
	var lib := FxLib.new()
	lib.mu_xform_on_ready = false
	fx_parent.add_child(lib)
	lib.global_transform = mu_frame()
	var fxo = _fx_script.new()
	fxo.lib = lib
	fxo.mon = self
	lib.set_meta("fx", fxo)          # keeps the effect object (and its tick callables) alive with its FxLib
	var tgt_feet := Vector3(0, -200, 0)
	var tgt_scale := 1.0
	if target != null:
		tgt_feet = lib.global_transform.affine_inverse() * target.global_position
		tgt_feet.z = 0.0
		if target.has_method("height_m"):
			tgt_scale = 1.0
	var ctx := {"anim": _anim, "hit_tick": hit_tick, "target": tgt_feet,
		"target_body": tgt_feet + Vector3(0, 0, 100.0 * tgt_scale), "target_node": target, "boss": bool(def.get("boss", false)),
		# bosses alternate normal attacks (Skill 0) with their AT_SKILL_BOSS cast (WS:3711-3714, 5074-5076)
		"skill": not bool(def.get("boss", false)) or (_attack_count % 2 == 1)}
	var fx_name := "cast_" + String(def.get("attack_fx", ""))
	var impact := hit_s
	if String(def.get("attack_fx", "")) != "" and fxo.has_method(fx_name):
		var r = fxo.call(fx_name, ctx)
		if r is float and r > 0.0:
			impact = maxf(hit_s, r)
	if fxo.has_method("on_hit"):
		lib.after(hit_tick - 1, func(): fxo.on_hit(ctx))
	return impact


func hurt() -> void:
	if _dead or is_busy():
		return
	play("shock", false)


func die() -> void:
	if _dead:
		return
	_dead = true
	_die_t = 0.0
	if has_anim("die"):
		play("die", false)
	else:
		_anim = "die"
	if _look_fx != null and _look_fx.has_method("on_die"):
		_look_fx.on_die()
	var fn := "die_" + String(def.get("key", ""))
	if _fx_script != null and get_parent() != null:
		var fxo = _fx_script.new()
		if fxo.has_method(fn):
			var lib := FxLib.new()
			lib.mu_xform_on_ready = false
			get_parent().add_child(lib)
			lib.global_transform = mu_frame()
			lib.set_meta("fx", fxo)
			fxo.lib = lib
			fxo.mon = self
			fxo.call(fn)


## Current animation frame (keys), as AnimationFrame.
func anim_frame() -> float:
	return _t * _kps


## Death fade (ZC:3238-3262, AI:87-91): Rot += 0.02 per tick from the death; after 50 ticks (2 s) the drawn alpha
## is min(1, 2.05 - Rot), so the body fades over the next 2 s while sinking 0.4 units per update; then freed.
## The die action itself holds its last frame meanwhile (holdLastFrame).
func _death_tick(delta: float) -> void:
	_die_t += delta
	var rot := _die_t * TPS * 0.02
	if rot >= 1.0:
		set_alpha(minf(1.0, 2.05 - rot))
		mu_root.position.y -= 0.4 * 0.01 * delta * TPS
	if 2.0 - rot < 0.01:
		_die_t = -1000.0
		gone.emit()
		queue_free()


## Called by effects that remove the body at once (Stone Golem, Ice Monster: MONSTERS.md §5).
func vanish() -> void:
	_die_t = -1000.0
	gone.emit()
	queue_free()


# ------------------------------------------------------------------ effect helpers (used by fx_monsters.gd)
## This monster's MU frame without its scale (effects are world-sized): Godot global transform.
func mu_frame() -> Transform3D:
	return global_transform * Transform3D(Basis(Vector3.RIGHT, -PI / 2).scaled(Vector3.ONE * 0.01), Vector3.ZERO)


## Global position of bone b with a MU-unit offset in the bone's frame (BMD::TransformPosition).
func bone_global(b: int, offset := Vector3.ZERO) -> Vector3:
	if b < 0 or b >= skel.get_bone_count():
		return mu_root.global_transform * Vector3(0, 0, 100)
	return skel.global_transform * (skel.get_bone_global_pose(b) * offset)


func link_bone(hand: int) -> int:
	var lb: Array = def.get("link_bones", [33, 42])
	return int(lb[mini(hand, lb.size() - 1)])


## Golden variants share their base monster's always-on effects (the client keys them by model).
const LOOK_ALIAS := {"golden_lizard_king": "lizard_king", "golden_wheel": "iron_wheel", "golden_tantalos": "tantalos"}


func _start_look() -> void:
	if _fx_script == null:
		return
	var probe = _fx_script.new()
	var key := String(def.get("key", ""))
	var fns: Array = []
	if probe.has_method("look_" + String(LOOK_ALIAS.get(key, key))):
		fns.append("look_" + String(LOOK_ALIAS.get(key, key)))
	if def.get("look", {}).has("aura") and probe.has_method("look_aura"):
		fns.append("look_aura")
	if fns.is_empty():
		return
	var lib := FxLib.new()
	lib.mu_xform_on_ready = false
	lib.name = "LookFx"
	add_child(lib)
	lib.transform = Transform3D(Basis(Vector3.RIGHT, -PI / 2).scaled(Vector3.ONE * 0.01), Vector3.ZERO)
	probe.lib = lib
	probe.mon = self
	for fn in fns:
		probe.call(fn)
	_look_fx = probe
