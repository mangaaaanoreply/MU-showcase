class_name MuWeaponFx
extends Node3D
## Client effects of an equipped hand weapon / shield, ported from RenderLinkObject (ZzzCharacter.cpp, the
## "switch(Type)" after RenderPartObjectEffect): CreateSprite flares at weapon bones, CreateParticle sparks / smoke /
## fire, and the CreateJoint BITMAP_JOINT_ENERGY ribbon that trails behind the head of Grand Viper Staff, Platina
## Staff, Deadly Staff and Thunder Blade. One node per equipped slot, created by MuCharacter.equip().
##
## Frame: the client draws hand weapons with Link = false, so the weapon model space is the player link bone
## (33 right / 42 left) and BoneTransform[n] * p = bone(link) * weapon_bones[n] * p (data/weapon_bones.json, the
## weapon's own skeleton at action 0 frame 0, the pose its baked meshes are in).
## Timing: the client recreates every sprite each frame from rand() and WorldTime (ms); here random numbers are
## reseeded every client tick (25 / s) so flicker runs at the client rate while positions follow every frame.
## Particles and joint tails advance once per tick like MoveParticles / MoveJoints.
## Drawing: one MultiMesh per texture (instances in global space, mu_weapon_sprite.gdshader) and one fixed mesh
## per joint ribbon whose points are shader uniforms (mu_joint_ribbon.gdshader); nothing per sprite.
##
## MESH_PASSES: the extra mesh passes of ZzzObject.cpp RenderPartObjectBody for these weapons (bright / chrome /
## swept-texture passes), applied by MuCharacter._material().
##
## Newer weapons (not in the client source): data/weapon_looks.json (_analysis/export_weapon_looks.py) gives, per
## item, "spots" on the artist's effect helper bones (N_Flare / N_Glow / N_EyeGlow / N_Particle / Elec_Lightning...,
## drawn by _auto), "layers" (the "<texture>_render" bright passes, see MuCharacter._material), "chrome" passes and
## "anim" (the weapon's own animation, played by MuCharacter; spots then follow the live bones of `wskel`) and
## "adds" (tint / glow / scroll of meshes that are already additive, see mesh_look).

const TICK := 0.04
const MAX_SPRITES := 512
const MAX_PARTICLES := 160

static var _bones := {}
static var _looks := {}
static var prof_usec := 0        # CPU time spent in _process of every MuWeaponFx (skill_test --perf reads / resets it)
var _sprite_shader: Shader = preload("res://shaders/mu_weapon_sprite.gdshader")
var _ribbon_shader: Shader = preload("res://shaders/mu_joint_ribbon.gdshader")
var _quad: QuadMesh

## item id -> effect function of the client case (MODEL_* in the comment)
const FX := {
	"4_4": "_bow4", "4_5": "_bow4", "4_6": "_bow6", "4_17": "_bow17",     # BOW+4/5/6/17
	"4_19": "_bow19", "4_20": "_bow20", "4_21": "_bow21", "4_22": "_bow22", "4_23": "_bow23", "4_24": "_bow24",
	"5_10": "_staff10", "5_11": "_staff11", "5_12": "_staff12", "5_13": "_staff13",
	"5_30": "_staff30", "5_31": "_staff31", "5_33": "_staff33",
	"0_19": "_sword19", "0_20": "_sword20", "0_21": "_sword21", "0_22": "_sword22", "0_23": "_sword23",
	"0_24": "_sword24", "0_25": "_sword25", "0_26": "_sword26", "0_27": "_sword27", "0_28": "_sword28",
	"0_31": "_sword21",
	"2_7": "_mace7", "2_8": "_mace8", "2_9": "_mace9", "2_10": "_mace10", "2_11": "_mace11", "2_12": "_mace12",
	"2_13": "_mace13", "2_14": "_mace14", "2_15": "_mace15", "2_16": "_mace16", "2_17": "_mace17", "2_18": "_mace18",
	"3_10": "_spear10", "3_11": "_spear11",
	"6_15": "_shield15", "6_17": "_shield17", "6_18": "_shield18", "6_20": "_shield20", "6_21": "_shield21",
}

## Extra mesh passes (ZzzObject.cpp RenderPartObjectBody), by item id then mesh index:
##  "add": the mesh is drawn as the BlendMesh (additive, its own texture unless "tex") instead of its normal pass;
##  "passes": additive passes drawn on top. Keys of both: tex (sprite name, "" = the mesh's texture), tint, glow,
##  wave = [from, to, seconds] sine of the light, bounce = |sin| (glow_bounce), scroll = UV per second,
##  ramp = uv_ramp (texture swept from -> to every "seconds"), clamp (GL_CLAMP texture), chrome = mu_chrome mode
##  (RENDER_CHROME 0 / CHROME4 1 with "tex" as the chrome texture).
const MESH_PASSES := {
	"5_12": {0: {"passes": [{"tex": "energy01", "ramp": Vector4(-0.3, 0.1, 2.0, 0), "clamp": true}]}},   # STAFF+12
	"4_21": {0: {"passes": [{"tex": "Chrome06", "ramp": Vector4(-0.3, 0.5, 4.0, 0), "clamp": true, "tint": Vector3(0.7, 0.7, 0.7)}]}},
	"2_14": {0: {"passes": [{"tex": "Chrome06", "ramp": Vector4(-0.3, 0.5, 4.0, 0), "clamp": true, "tint": Vector3(0.7, 0.7, 0.7)}]}},
	"0_22": {0: {"passes": [{"tex": "Chrome07", "ramp": Vector4(-0.7, 0.9, 4.0, 1), "clamp": true, "tint": Vector3(1.0, 0.7, 0.4)}]}},
	"4_19": {0: {"passes": [{"chrome": 0, "tex": "bab2"}]}},
	"0_31": {2: {"add": {"wave": Vector3(0.0, 1.0, 6.2831853), "scroll": Vector2(0.1, -0.5)}},
		0: {"passes": [{"chrome": 0}]}, 1: {"passes": [{"tex": "", "wave": Vector3(-1.0, 1.0, 0.6283185)}]}},
	"3_10": {1: {"add": {"scroll": Vector2(0.1, 0.5)}}},
	"2_7": {2: {"add": {"wave": Vector3(-0.2, 0.8, 6.2831853), "scroll": Vector2(1.0, -0.5)}}},
	"2_8": {0: {"passes": [{"tex": "", "wave": Vector3(-0.2, 1.0, 6.2831853)}]}},
	"2_9": {0: {"passes": [{"tex": "", "tint": Vector3(0.1, 0.3, 1.0), "wave": Vector3(-0.2, 1.0, 6.2831853)}]},
		1: {"passes": [{"tex": "Chrome01", "tint": Vector3(0.6, 0.8, 1.0), "scroll": Vector2(0.0, 0.3)}]}},
	"2_10": {2: {"add": {"scroll": Vector2(0.5, 0.5)}}},
	"2_11": {2: {"add": {"scroll": Vector2(0.8, 0.0)}}, 1: {"passes": [{"chrome": 0, "tint": Vector3(0.7, 0.7, 0.7)}]}},
	"2_12": {1: {"passes": [{"tex": ""}]}, 3: {"passes": [{"tex": ""}]}},
	"0_20": {1: {"passes": [{"tex": ""}]}, 2: {"passes": [{"tex": "", "wave": Vector3(-0.2, 1.2, 7.8539816)}]},
		3: {"passes": [{"chrome": 0, "tint": Vector3(0.43, 0.14, 0.6)}]}},
	"0_21": {0: {"passes": [{"tex": "", "scroll": Vector2(0.5, 0.5)}]}, 1: {"add": {"scroll": Vector2(0.0, 0.5)}}},
	"0_23": {0: {"passes": [{"tex": ""}]}},
	"0_25": {1: {"add": {"scroll": Vector2(0.0, 0.9), "glow": 0.7}, "passes": [{"tex": "lava", "glow": 0.5}]}},
	"5_13": {1: {"add": {"scroll": Vector2(0.9, 0.9)}}},
	"4_22": {1: {"add": {}}, 2: {"passes": [{"tex": ""}]}},
	"0_26": {1: {"add": {"tint": Vector3(1.0, 0.0, 0.2)}, "passes": [{"chrome": 0}]}, 3: {"add": {}}, 4: {"add": {}}},
	"0_27": {1: {"passes": [{"chrome": 0}]}},
	"0_28": {1: {"passes": [{"tex": "", "wave": Vector3(-0.2, 1.0, 6.2831853)}]}},
	"2_16": {2: {"passes": [{"tex": ""}]}},
	"5_30": {1: {"add": {"tint": Vector3(1.0, 0.5, 0.5)}}},
	"5_31": {0: {"passes": [{"tex": "soketmagic_stape02", "glow": 3.0, "bounce": Vector3(0.1, 1.1, 3.1415927)}]}},
	"6_17": {2: {"passes": [{"chrome": 0}]}},
	"6_19": {1: {"add": {}}, 2: {"add": {"bounce": Vector3(0.0, 1.0, 3.1415927)}}},
	"6_20": {1: {"passes": [{"tex": ""}]}},
	"6_21": {1: {"passes": [{"chrome": 0}]}, 2: {"add": {}}},
	"2_18": {1: {"add": {"glow": 0.5}}},
	"5_11": {0: {"passes": [{"tex": "", "wave": Vector3(-1.0, 1.0, 1.2566371)}, {"chrome": 1}]},
		1: {"passes": [{"chrome": 0, "tint": Vector3(0.2, 0.2, 0.2)}]}},
	"6_15": {2: {"add": {"wave": Vector3(0.2, 1.0, 6.2831853), "scroll": Vector2(0.1, 0.5)}, "passes": [{"chrome": 0}]}},
	"6_16": {2: {"add": {"scroll": Vector2(0.5, 0.0)}}},
}

var ch: MuCharacter
var slot := "right"
var id := ""
var link_bone := 33
var link_xf := Transform3D.IDENTITY   # weapon model space in the link bone (the back link matrix while on the back)
var _wb: Array = []          # Transform3D per weapon bone (MU units, weapon model space)
var _fn: Callable
var _wt := 0.0               # WorldTime, ms
var _tick := 0
var _acc := 0.0
var _new_tick := false
var _rng := RandomNumberGenerator.new()
var _salt := 0
var _xf := Transform3D.IDENTITY   # global <- weapon model space (link bone)
var _unit := 0.01                 # metres per MU unit
var _batches := {}                # texture name -> _Batch
var _parts: Array = []            # live particles (Dictionary)
var _joints := {}                 # key -> {"mi", "mat", "hist", "head", "col", "seen"}
var _state := {}                  # per-weapon statics of the client code (Sword+25 walker...)
var wskel: Skeleton3D             # the weapon's own animated skeleton (weapon_looks "anim"), else static _wb
var _spots: Array = []            # weapon_looks "spots": [bone, kind, [r, g, b], size]


class _Batch:
	var mm: MultiMesh
	var mi: MultiMeshInstance3D
	var buf := PackedFloat32Array()   # cap * 20 floats: 3x4 transform, colour, custom (width, rotation, height)
	var n := 0
	var cap := 0
	var w := 64.0     # texture size, px
	var h := 64.0

	func add(p: Vector3, sw: float, sh: float, rot: float, c: Vector3) -> void:
		if n >= cap:
			cap = maxi(16, cap * 2)
			buf.resize(cap * 20)
		var o := n * 20
		buf[o] = 1.0; buf[o + 1] = 0.0; buf[o + 2] = 0.0; buf[o + 3] = p.x
		buf[o + 4] = 0.0; buf[o + 5] = 1.0; buf[o + 6] = 0.0; buf[o + 7] = p.y
		buf[o + 8] = 0.0; buf[o + 9] = 0.0; buf[o + 10] = 1.0; buf[o + 11] = p.z
		buf[o + 12] = clampf(c.x, 0.0, 1.0); buf[o + 13] = clampf(c.y, 0.0, 1.0)
		buf[o + 14] = clampf(c.z, 0.0, 1.0); buf[o + 15] = 1.0
		buf[o + 16] = sw; buf[o + 17] = rot; buf[o + 18] = sh; buf[o + 19] = 0.0
		n += 1

	func flush() -> void:
		if cap == 0:
			return
		if mm.instance_count != cap:
			mm.instance_count = cap
		mm.buffer = buf
		mm.visible_instance_count = n
		n = 0


static func has_fx(item_id: String) -> bool:
	return FX.has(item_id) or not look(item_id).get("spots", []).is_empty()


## data/weapon_looks.json entry of an item ({} = none).
static func look(item_id: String) -> Dictionary:
	if _looks.is_empty():
		var js = JSON.parse_string(FileAccess.get_file_as_string("res://data/weapon_looks.json"))
		_looks = js if js is Dictionary else {}
		_looks["_"] = {}
	return _looks.get(item_id, {})


static func weapon_bones(item_id: String) -> Array:
	if _bones.is_empty():
		var f := FileAccess.open("res://data/weapon_bones.json", FileAccess.READ)
		var js = JSON.parse_string(f.get_as_text()) if f != null else null
		_bones["_"] = []
		if js is Dictionary:
			for k in js:
				var arr: Array = []
				for m in js[k]:
					arr.append(Transform3D(Basis(Vector3(m[0], m[4], m[8]), Vector3(m[1], m[5], m[9]),
						Vector3(m[2], m[6], m[10])), Vector3(m[3], m[7], m[11])))
				_bones[k] = arr
	if not _bones.has(item_id) and look(item_id).has("bones"):
		var arr: Array = []
		for m in look(item_id)["bones"]:
			arr.append(Transform3D(Basis(Vector3(m[0], m[4], m[8]), Vector3(m[1], m[5], m[9]),
				Vector3(m[2], m[6], m[10])), Vector3(m[3], m[7], m[11])))
		_bones[item_id] = arr
	return _bones.get(item_id, [])


static func create(c: MuCharacter, s: String, item_id: String) -> MuWeaponFx:
	var fx := MuWeaponFx.new()
	fx.ch = c
	fx.slot = s
	fx.id = item_id
	fx.link_bone = int(c.catalog["bones"][s])
	fx._wb = weapon_bones(item_id)
	fx._fn = Callable(fx, String(FX.get(item_id, "_auto")))
	if not FX.has(item_id):
		fx._spots = look(item_id).get("spots", [])
	fx._salt = 7 if s == "left" else 0
	fx.name = "WeaponFx_" + s
	return fx


func _ready() -> void:
	visible = ch.effects_enabled


# ---------------------------------------------------------------------------------------------- frame loop

func _process(delta: float) -> void:
	if ch == null or ch.skel == null or not is_visible_in_tree():
		_clear()
		return
	var t0 := Time.get_ticks_usec()
	_frame(delta)
	prof_usec += Time.get_ticks_usec() - t0


func _frame(delta: float) -> void:
	_wt += delta * 1000.0
	_acc += delta
	_new_tick = false
	if _acc >= TICK:
		var steps := mini(int(_acc / TICK), 3)
		_acc = fmod(_acc, TICK)
		for i in steps:
			_tick += 1
			_move_particles()
		_new_tick = true
	_rng.seed = hash(_tick * 7919 + _salt)
	_xf = ch.skel.global_transform * ch.skel.get_bone_global_pose(link_bone) * link_xf
	_unit = ch.skel.global_basis.x.length()
	for k in _joints:
		_joints[k]["seen"] = false
	_fn.call()
	for p in _parts:
		_spr(p["tex"], p["pos"], p["scale"], p["col"] * float(p.get("alpha", 1.0)), p["rot"])
	for b in _batches.values():
		if b != null:
			(b as _Batch).flush()
	_draw_joints()


func _clear() -> void:
	_parts.clear()
	for b in _batches.values():
		if b != null:
			(b as _Batch).n = 0
			(b as _Batch).flush()
	for k in _joints:
		_joints[k]["hist"].clear()
		(_joints[k]["mat"] as ShaderMaterial).set_shader_parameter("count", 0)


# ---------------------------------------------------------------------------------------------- helpers

## Global position of weapon bone `b` + offset `off` (MU units, weapon bone space): BoneTransform[b] * off.
func _p(b: int, off := Vector3.ZERO) -> Vector3:
	if wskel != null and b < wskel.get_bone_count():
		return wskel.global_transform * (wskel.get_bone_global_pose(b) * off)
	if b < _wb.size():
		return _xf * ((_wb[b] as Transform3D) * off)
	return _xf * off


func _ri(n: int) -> int:
	return _rng.randi() % n


## rand()%30+70)*0.005: the Luminosity every weapon case starts from
func _lum() -> float:
	return float(_ri(30) + 70) * 0.005


func _batch(tex: String) -> _Batch:
	if _batches.has(tex):
		return _batches[tex]
	var t := ch.sprite_texture(tex)
	if t == null:
		_batches[tex] = null
		return null
	if _quad == null:
		_quad = QuadMesh.new()
	var b := _Batch.new()
	b.w = float(t.get_width())
	b.h = float(t.get_height())
	b.mm = MultiMesh.new()
	b.mm.transform_format = MultiMesh.TRANSFORM_3D
	b.mm.use_colors = true
	b.mm.use_custom_data = true
	b.mm.mesh = _quad
	var m := ShaderMaterial.new()
	m.shader = _sprite_shader
	m.set_shader_parameter("tex", t)
	m.render_priority = 2
	b.mi = MultiMeshInstance3D.new()
	b.mi.multimesh = b.mm
	b.mi.material_override = m
	b.mi.top_level = true
	b.mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	b.mi.extra_cull_margin = 16384.0
	add_child(b.mi)
	b.mi.global_transform = Transform3D.IDENTITY
	_batches[tex] = b
	return b


## CreateSprite(tex, pos, Scale, Light, o, Rotation): quad of texture width x height * Scale MU units.
func _spr(tex: String, pos: Vector3, scale: float, col: Vector3, rot := 0.0) -> void:
	var b := _batch(tex)
	if b == null or b.n >= MAX_SPRITES:
		return
	var s := absf(scale) * _unit
	b.add(pos, s * b.w, s * b.h, deg_to_rad(rot), col)


## _spr with separate width / height scales (an ellipse of a ring sprite, a stretched star).
func _spr2(tex: String, pos: Vector3, sx: float, sy: float, col: Vector3, rot := 0.0) -> void:
	var b := _batch(tex)
	if b == null or b.n >= MAX_SPRITES:
		return
	b.add(pos, absf(sx) * _unit * b.w, absf(sy) * _unit * b.h, deg_to_rad(rot), col)


## Direction of the character's MU axes in global space (metres per MU unit): particles move in o->Angle space.
func _dir(v: Vector3) -> Vector3:
	return ch.skel.global_basis * v


## CreateParticle(kind) on the frames that start a client tick (the client spawns once per frame at 25 fps).
func _part(kind: String, pos: Vector3, col: Vector3, scale := 1.0) -> void:
	if not _new_tick or _parts.size() >= MAX_PARTICLES:
		return
	var p := {"kind": kind, "pos": pos, "col": col, "rot": 0.0, "scale": scale, "life": 30, "vel": Vector3.ZERO}
	match kind:
		"spark11":     # BITMAP_SPARK+1 sub 11 (Spark03)
			p["tex"] = "Spark03"
			p["vel"] = _dir(Vector3(-4.0 + _ri(8), _ri(4), _ri(4)))
			p["scale"] = float(_ri(5)) / 10.0 + 1.0
		"spark14":     # BITMAP_SPARK+1 sub 14: only every other call
			if _ri(2) != 0:
				return
			p["tex"] = "Spark03"
			p["vel"] = _dir(Vector3(-4.0 + _ri(4), _ri(4), _ri(4)))
			p["scale"] = float(_ri(5)) / 10.0 + 0.4
		"water12":     # BITMAP_WATERFALL_4 sub 12
			p["tex"] = "waterFall4"
			p["rot"] = float(_ri(360))
			p["life"] = _ri(2) - 1 + 5
			p["scale"] = scale + float(_ri(20) - 10) / 2.0 * scale * 0.15
			p["pos"] = pos + _dir(Vector3(_ri(20) - 10, _ri(20) - 10, _ri(20) - 10))
		"cloud9":      # BITMAP_CLUD64 sub 9 (half of them BITMAP_SMOKE; cloud64 here)
			p["tex"] = "cloud64"
			p["life"] = 40
			p["alpha"] = 0.5
			p["scale"] = scale + float(_ri(20) - 10) / 2.0 * scale * 0.05
			p["rot"] = float(_ri(360))
			p["vel"] = _dir(Vector3((_ri(20) - 10) * 0.03, (_ri(20) - 10) * 0.03, -(1.2 + (_ri(20) - 10) * 0.025)))
		"shiny6":      # BITMAP_SHINY+6 sub 1
			p["tex"] = "shiny05"
			p["life"] = _ri(3) + 10
			p["scale"] = 0.3
			p["pos"] = pos + _dir(Vector3(_ri(50) - 25, _ri(50) - 25, _ri(50) - 25))
			p["rot"] = float(_ri(20) - 10)
		"fire1", "fire2", "fire3":   # BITMAP_FIRE_HIK1 sub 0 / FIRE_CURSEDLICH sub 4 / FIRE_HIK3 sub 0
			p["tex"] = {"fire1": "firehik01", "fire2": "firehik02", "fire3": "firehik03"}[kind]
			p["life"] = {"fire1": _ri(5) + 27, "fire2": _ri(5) + 12, "fire3": _ri(5) + 17}[kind]
			p["fade_at"] = 10 if kind == "fire2" else 15
			p["scale"] = float(_ri(72) + 72) * 0.01 * scale
			p["rot"] = float(_ri(360))
			p["grav"] = float(_ri(24) + 64) * 0.1
			p["alpha"] = 0.0
			p["force"] = col
			p["col"] = Vector3.ZERO
		"twinkle":     # weapon_looks "spark" spot: a small star that pops up near the bone and fades
			p["tex"] = "shiny05"
			p["life"] = _ri(5) + 8
			p["scale"] = scale * (0.18 + float(_ri(10)) * 0.012)
			p["pos"] = pos + _dir(Vector3(_ri(16) - 8, _ri(16) - 8, _ri(16) - 8))
			p["rot"] = float(_ri(360))
			p["vel"] = _dir(Vector3(0, 0, 0.6 + float(_ri(10)) * 0.08))
		"wisp":        # weapon_looks "wisp" spot: a soft smoke puff drifting up off the bone
			p["tex"] = "cloud64"
			p["life"] = _ri(6) + 16
			p["scale"] = scale * (0.6 + float(_ri(10)) * 0.03)
			p["pos"] = pos + _dir(Vector3(_ri(12) - 6, _ri(12) - 6, _ri(6)))
			p["rot"] = float(_ri(360))
			p["vel"] = _dir(Vector3((_ri(10) - 5) * 0.08, (_ri(10) - 5) * 0.08, 1.6 + float(_ri(10)) * 0.08))
			p["force"] = col
			p["col"] = col * 0.2
			p["age"] = 0
	_parts.append(p)


func _move_particles() -> void:
	var keep: Array = []
	for p in _parts:
		p["life"] -= 1
		if p["life"] <= 0:
			continue
		p["pos"] += p["vel"]
		match String(p["kind"]):
			"spark11":
				p["col"] /= 1.05
				p["scale"] -= 0.04
			"spark14":
				p["col"] /= 1.05
				p["scale"] -= 0.01
			"water12":
				p["rot"] += float(int(_wt) % 360) * 0.01
				p["scale"] *= 0.92
				p["col"] *= 0.92
			"cloud9":
				p["scale"] *= 0.98 + (_ri(20) - 10) * 0.002
				p["col"] *= 0.95 + (_ri(20) - 10) * 0.002
			"shiny6":
				p["scale"] -= 0.01
				p["rot"] -= 5.0
			"fire1", "fire2", "fire3":
				if p["life"] < p["fade_at"]:
					p["alpha"] -= 0.2
				else:
					p["alpha"] = minf(1.0, p["alpha"] + (_ri(2) + 2) * 0.1)
				if p["alpha"] < 0.1 and p["life"] < p["fade_at"]:
					continue
				p["col"] = p["force"] * maxf(p["alpha"], 0.0)
				p["scale"] -= (_ri(3) + 5) * 0.01
				if p["scale"] <= 0.0:
					continue
				p["pos"] += _dir(Vector3(0, 0, p["grav"]))
				p["rot"] += 3.0
			"twinkle":
				p["col"] *= 0.86
				p["rot"] += 6.0
			"wisp":
				p["age"] += 1
				var a := minf(1.0, float(p["age"]) / 4.0) * minf(1.0, float(p["life"]) / 8.0)
				p["col"] = p["force"] * (0.8 * a)
				p["scale"] *= 1.035
				p["rot"] += 2.0
		keep.append(p)
	_parts = keep


## CreateJoint(BITMAP_JOINT_ENERGY, pos, pos, o->Angle, sub, o, width) called every frame with the head in
## o->EyeLeft (sub 17) / EyeRight (sub 47): each tick a new joint (LifeTime 12) is born at the head and every live
## joint lays one tail per tick, so the newest segment is covered by ~11 joints and the oldest by one. Drawn as one
## ribbon of the head history (world space: it stays behind a moving hero) with the overlap count as brightness.
## Cross-section of DescribeJoint: two faces, along the character's MU X and Z axes, width MU units wide.
func _joint(key: String, pos: Vector3, col: Vector3, width: float) -> void:
	if not _joints.has(key):
		var m := ShaderMaterial.new()
		m.shader = _ribbon_shader
		m.set_shader_parameter("tex", ch.sprite_texture("JointLaser01"))
		m.render_priority = 2
		var mi := MeshInstance3D.new()
		mi.mesh = _ribbon_mesh()
		mi.material_override = m
		mi.top_level = true
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.extra_cull_margin = 16384.0
		mi.set_meta("mu_sprite", true)
		add_child(mi)
		mi.global_transform = Transform3D.IDENTITY
		_joints[key] = {"mi": mi, "mat": m, "hist": []}
	var j: Dictionary = _joints[key]
	var hw := width * 0.5 * _unit
	var head := [pos, ch.skel.global_basis.x.normalized() * hw, ch.skel.global_basis.z.normalized() * hw]
	var hist: Array = j["hist"]
	if not hist.is_empty() and (hist[0][0] as Vector3).distance_to(pos) > 300.0 * _unit:
		hist.clear()   # teleport (new wave, window move): no streak across the screen
	if _new_tick or hist.is_empty():
		hist.push_front(head)
		while hist.size() > 12:
			hist.pop_back()
	j["head"] = head
	j["col"] = col
	j["seen"] = true


## JointLaser01 along U (rows 7-8, U = 0, 1/8 .. 1): dark teal at U = 0, bright at U = 1.
const _JL := [Vector3(0.02, 0.157, 0.133), Vector3(0.025, 0.186, 0.155), Vector3(0.039, 0.243, 0.196),
	Vector3(0.073, 0.322, 0.255), Vector3(0.102, 0.394, 0.308), Vector3(0.127, 0.473, 0.351),
	Vector3(0.182, 0.547, 0.433), Vector3(0.276, 0.627, 0.522), Vector3(0.329, 0.645, 0.561)]
## MaxTails of sub 17 / 47 is never set (the joint slot keeps a previous joint's value); 20, the value of the
## neighbouring JOINT_ENERGY cases, gives the blue ribbon of the reference video (U = (NumTails - j) / 19).
const _JOINT_MAX_TAILS := 20
static var _jsum: Array = []


## Sum of the texels the overlapping joints put on a tail point k ticks old: joints aged k..11 reach it at their
## tail index k, U = (age + 1 - k) / (MaxTails - 1). Returned relative to the texel at U = 1 (what the ribbon samples).
static func _joint_sum(k: int) -> Vector3:
	if _jsum.is_empty():
		for kk in 14:
			var sum := Vector3.ZERO
			for m in range(1, 12 - kk + 1):
				var u := minf(float(m) / (_JOINT_MAX_TAILS - 1), 1.0) * 8.0
				var i := mini(int(u), 7)
				sum += (_JL[i] as Vector3).lerp(_JL[i + 1], u - i)
			_jsum.append(sum / (_JL[8] as Vector3))
	return _jsum[clampi(k, 0, 13)]


func _draw_joints() -> void:
	for k in _joints:
		var j: Dictionary = _joints[k]
		var m: ShaderMaterial = j["mat"]
		var hist: Array = j["hist"]
		if not j["seen"]:
			hist.clear()
		var n := hist.size() + 1 if j["seen"] else 0   # ribbon points: this frame's head, then one per tick
		m.set_shader_parameter("count", n if n >= 2 else 0)
		if n < 2:
			continue
		var light: Vector3 = j["col"]
		var pts := PackedVector3Array()
		var ax := PackedVector3Array()
		var az := PackedVector3Array()
		var cols := PackedVector3Array()
		pts.resize(13)
		ax.resize(13)
		az.resize(13)
		cols.resize(13)
		for i in n:
			var pt: Array = j["head"] if i == 0 else hist[i - 1]
			pts[i] = pt[0]
			ax[i] = pt[1]
			az[i] = pt[2]
			cols[i] = light * _joint_sum(i) if i < n - 1 else Vector3.ZERO
		m.set_shader_parameter("pts", pts)
		m.set_shader_parameter("ax", ax)
		m.set_shader_parameter("az", az)
		m.set_shader_parameter("col", cols)


## The fixed mesh of mu_joint_ribbon.gdshader: vertices (point 0..12, face 0/1, side -1/+1), two quad strips.
func _ribbon_mesh() -> ArrayMesh:
	var verts := PackedVector3Array()
	var idx := PackedInt32Array()
	for f in 2:
		for i in 13:
			verts.append(Vector3(i, f, -1.0))
			verts.append(Vector3(i, f, 1.0))
			if i < 12:
				var o := (f * 13 + i) * 2
				idx.append_array(PackedInt32Array([o, o + 2, o + 3, o, o + 3, o + 1]))
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_INDEX] = idx
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	am.custom_aabb = AABB(Vector3(-8192, -8192, -8192), Vector3(16384, 16384, 16384))
	return am


func _wave(k: float, amp: float, base: float) -> float:   # sinf(WorldTime * k) * amp + base
	return sin(_wt * k) * amp + base


func _rot(k := 0.0006) -> float:                       # (WorldTime * k) * 360
	return _wt * k * 360.0


## Spots of a newer weapon (weapon_looks.json): no client code to port, so each kind is a modest, steady effect:
##  glow  soft light breathing (2-3 s); flare  light + rotating Shiny02 cross, twinkling; eye  small flare
##  flickering per tick; spark  tiny stars popping off the bone; elec  a lightning flash on some ticks;
##  wisp  smoke puffs rising off the bone; orb  a bounded violet ball of swirling smoke, rings and a white star
##  (_orb, Imperial Wizard Staff head). size scales the sprite (light / flare / cloud64 are 64 px: 1.0 = 64 MU units).
func _auto() -> void:
	var t := _wt * 0.001
	for i in _spots.size():
		var s: Array = _spots[i]
		var c := Vector3(float(s[2][0]), float(s[2][1]), float(s[2][2]))
		var sz := float(s[3])
		var ph := float(i) * 1.7
		var pos := _p(int(s[0]))
		match String(s[1]):
			"glow":
				var f := 0.8 + 0.2 * sin(t * 2.6 + ph)
				_spr("light", pos, sz * (0.92 + 0.12 * sin(t * 2.1 + ph)), c * f)
			"flare":
				var f := 0.75 + 0.25 * sin(t * 3.8 + ph)
				var r := t * 45.0 + ph * 30.0
				_spr("light", pos, sz * 0.7, c * f)
				_spr("Shiny02", pos, sz * f, c, r)
				_spr("Shiny02", pos, sz * 0.75 * f, c, 90.0 + r)
			"eye":
				_spr("flare", pos, sz * (0.85 + float(_ri(30)) * 0.005), c * (0.85 + float(_ri(15)) * 0.01))
			"spark":
				if _ri(5) == 0:
					_part("twinkle", pos, c, sz)
			"elec":
				if _ri(3) == 0:
					_spr("lighting_mega0%d" % (1 + _ri(3)), pos, sz, c * 0.9, float(_ri(360)))
			"wisp":
				if _ri(2) == 0:
					_part("wisp", pos, c, sz)
			"orb":
				_orb(pos, c, sz, t, ph)


## The Imperial Wizard Staff sphere (video TOESveUg3SA 25-35 s): a clearly bounded translucent violet ball, not a
## haze. Deep violet cloud64 body turning both ways over a lightmarks fill, a sharp Magic_Ground1 shell over a
## soft ShockWave rim, three Magic_Ground1 rings spinning round tilted axes (ellipses |cos| wide) as the bright
## swirl streaks, energy02 strands and a white shiny05 star stretched sideways at the core. sz 1.0 = 64 MU across.
func _orb(pos: Vector3, c: Vector3, sz: float, t: float, ph: float) -> void:
	var f := 0.93 + 0.07 * sin(t * 2.3 + ph)
	var d := 64.0 * sz * f                       # ball diameter, MU
	var rim := c + Vector3(0.2, 0.18, 0.0)       # lavender of the shell and streaks
	_spr("lightmarks", pos, d / 128.0 * 0.9, c)
	_spr("cloud64", pos, d / 64.0 * 0.97, c, t * 50.0 + ph * 30.0)
	_spr("cloud64", pos, d / 64.0 * 0.9, c, 180.0 - t * 40.0)
	_spr("cloud64", pos, d / 64.0 * 0.8, c, 120.0 - t * 70.0)
	_spr("cloud64", pos, d / 64.0 * 0.6, c * 0.8, 240.0 + t * 90.0)
	_spr("ShockWave", pos, d / 128.0 * 1.1, c * 0.6, t * 30.0)
	_spr("Magic_Ground1", pos, d / 128.0 * 1.04, rim * 0.55)
	for k in 3:
		var a := t * (1.3 + 0.4 * float(k)) + float(k) * 2.1 + ph
		var w := d / 128.0 * 0.92
		_spr2("Magic_Ground1", pos, w * maxf(absf(cos(a)), 0.06), w, rim * 0.6, float(k) * 62.0 + 25.0 + t * 12.0)
	_spr("energy02", pos, d / 64.0 * 0.9, rim * 0.75, t * 110.0)
	var s := d / 64.0 * (0.85 + 0.1 * sin(t * 3.1 + ph))
	_spr2("shiny05", pos, s * 1.5, s * 0.65, Vector3(1.0, 0.95, 1.0))
	_spr2("shiny05", pos, s * 0.8, s * 0.45, Vector3(1.0, 0.95, 1.0))
	_spr("light", pos, d / 64.0 * 0.35, Vector3(0.6, 0.5, 0.9))


# ---------------------------------------------------------------------------------------------- weapons

func _bow4() -> void:          # BOW+4 / BOW+5
	var l := _lum()
	var c := Vector3(l, l * 0.6, l * 0.2)
	_spr("Shiny02", _p(2), 1.0, c)
	_spr("Shiny02", _p(6), 1.0, c)


func _bow6() -> void:
	var l := _lum()
	for i in range(13, 19):
		_spr("Shiny02", _p(i), 1.0, Vector3(l * 0.6, l, l * 0.8))


func _bow17() -> void:
	var l := _lum()
	var c := Vector3(l * 0.5, l * 0.5, l * 0.8)
	for i in range(13, 19):
		_spr("Shiny02", _p(i), 1.0, c)
	for i in range(5, 9):
		_spr("Shiny02", _p(i), 1.0, c)


func _staff10() -> void:
	var l := _lum()
	for i in 10:
		var pos := _p(0, Vector3(i * 30.0 - 180.0, -40.0, 0.0))
		if _ri(3) == 0:
			_spr("Shiny02", pos, 0.6, Vector3(0.4, 0.4, 0.4), float(_ri(360)))
		_spr("light", pos, 2.0, Vector3(l, l * 0.3, l * 0.1))


func _bow21() -> void:
	if _ri(2) == 1:
		_part("spark11", _p(4), Vector3(0.8, 0.8, 0.2))
		_part("spark11", _p(12), Vector3(0.8, 0.8, 0.2))
	_spr("light", _p(7), 2.0, Vector3(0.5, 0.5, 0.1))
	_spr("light", _p(15), 2.0, Vector3(0.5, 0.5, 0.1))
	var pos := _p(0, Vector3(20, 0, 0))
	for s in [0.8, 1.3, 2.0]:
		_spr("light", pos, s, Vector3(1.0, 1.0, 0.4))


func _mace14() -> void:
	var c := Vector3(1.0, 0.3, 0.0)
	var r := float(_ri(60)) / 20.0 - 1.5
	var s := float(_ri(10)) / 20.0 + 1.4
	var pos := _p(0, Vector3(0, -100.0 + r, r))
	_spr("Shiny02", pos, s, c)
	_spr("Shiny02", pos, s - 0.3, c, 20.0)
	r = float(_ri(60)) / 20.0 - 1.5
	s = float(_ri(10)) / 20.0 + 1.0
	_spr("light", _p(0, Vector3(0, -100.0 + r, r)), s + 0.3, c)
	r = float(_ri(40)) / 20.0 - 1.0
	s = float(_ri(8)) / 20.0 + 0.4
	pos = _p(0, Vector3(0, 100.0 + r, r))
	_spr("Shiny02", pos, s, c)
	_spr("Shiny02", pos, s - 0.2, c, 90.0)


func _sword22() -> void:
	var f := _wave(0.4, 0.25, 0.7)
	var c := Vector3(f, f - 0.5, f - 0.5)
	_spr("Impack03", _p(0, Vector3(5, -22, -10)), 0.75, c)
	_spr("Impack03", _p(0, Vector3(-5, -22, -10)), 0.75, c)


func _sword23() -> void:
	var r := float(_ri(60)) / 20.0 - 1.5
	var s := float(_ri(30)) / 20.0 + 1.5
	var c := Vector3(0.2, 0.2, _wave(0.7, 0.2, 0.5))
	var pos := _p(4, Vector3(0, r, r))
	_spr("Shiny02", pos, s, c, _rot())
	_spr("Shiny02", pos, s - 0.4, c, 90.0 + _rot())
	_spr("light", pos, 2.3, c)
	_spr("light", _p(4, Vector3(30, 0, 0)), 2.0, c)
	_spr("light", _p(6), 2.0, c)
	_spr("light", _p(7), 2.0, c)
	_spr("light", _p(8), 1.0, c)


func _staff12() -> void:       # Grand Viper Staff
	var r := float(_ri(60)) / 20.0 - 1.5
	var s := float(_ri(15)) / 20.0 + 1.8
	var pos := _p(0, Vector3(0, -170.0 + r, r))
	_spr("Spark03", pos, s, Vector3(0.4, 0.4, 0.4))
	_joint("eye", pos, Vector3(0.8, 0.2, 1.0), 30.0)
	_ri(60)                                   # the client re-rolls the offset but keeps Position
	s = float(_ri(15)) / 20.0 + 1.0
	var c := Vector3(1.0, 0.4, 1.0)
	_spr("light", pos, s, c)
	_spr("Shiny02", pos, s, c)
	_spr("Shiny02", pos, s - 0.3, c, 90.0)
	_part("spark11", pos, c)
	var f := _wave(0.7, 0.2, 0.5)
	c = Vector3(f - 0.1, 0.1, f - 0.1)
	var rot := _rot()
	pos = _p(2, Vector3(0, 10, 0))
	_spr("Shiny02", pos, 1.5, c, rot)
	_spr("Shiny02", pos, 1.2, c, 90.0 + rot)
	pos = _p(1, Vector3(-40, -10, 0))
	_spr("Shiny02", pos, 1.0, c, rot)
	_spr("Shiny02", pos, 0.7, c, 90.0 + rot)
	pos = _p(1, Vector3(-160, -5, 0))
	_spr("Shiny02", pos, 1.2, c, rot)
	_spr("Shiny02", pos, 1.0, c, 90.0 + rot)


func _sword24() -> void:
	var c := Vector3(0.6, 0.6, 0.6)
	_spr("Impack03", _p(2, Vector3(0, 0, 3)), 0.45, c)
	_spr("Impack03", _p(2, Vector3(0, 0, -3)), 0.45, c)
	var pos := _p(2)
	_spr("Shiny02", pos, 0.7, c)
	_spr("Shiny02", pos, 0.5 + float(_ri(100)) / 180.0, c, _rot())
	var f := _wave(0.4, 0.25, 0.6)
	_spr("light", pos, 3.0, Vector3(f, f, f))


func _sword25() -> void:
	var pos := _p(1)
	_spr("light", pos, 1.0, Vector3(1.0, 0.1, 0.0))
	var s := float(_ri(30)) / 60.0 + 0.2
	var f := _wave(0.7, 0.2, 0.3)
	_spr("impack01", pos, s, Vector3(0.1 + f, 0.2, 0.0), _rot())
	# static fPosition walker: 1.5 MU per frame along a random bone 2..6, restarting at 20
	var fp: float = _state.get("fpos", 0.0)
	var bone: int = _state.get("bone", 2)
	if _new_tick:
		if fp >= 20.0:
			bone = _ri(5) + 2
			fp = 0.0
		else:
			fp += 1.5
		_state["fpos"] = fp
		_state["bone"] = bone
	pos = _p(bone, Vector3(0, fp, 0))
	_spr("waterFall4", pos, 0.7, Vector3(1.0 - f, 0.0, 0.0))
	_spr("waterFall2", pos, 0.3, Vector3(0.1, 0.1, 0.1))
	f = _wave(0.4, 0.25, 0.2)
	for i in 5:
		_spr("light", _p(2 + i), 1.1, Vector3(0.8 + f, 0.1, 0.0))


func _mace15() -> void:
	var l := _wave(0.002, 0.3, 0.1)
	var s := float(_ri(10)) / 30.0 + 1.7
	var pos := _p(1)
	_spr("Shiny02", pos, s, Vector3(0.8 + l, 0.5 + l, 0.1 + l))
	_spr("light", pos, 3.0, Vector3(0.7, 0.5, 0.3))
	_spr("light", _p(2), 1.5, Vector3(0.8, 0.6, 0.4))
	_spr("light", _p(3), 1.2, Vector3(0.8, 0.6, 0.4))


func _bow22() -> void:
	for b in [10, 28, 34, 16]:
		_spr("light", _p(b), 1.2, Vector3(0.0, 0.7, 0.0))
	if _ri(2) == 1:
		for b in [10, 28, 34, 16]:
			_part("spark14", _p(b), Vector3(0.3, 0.9, 0.2))


func _staff13() -> void:
	var f := _wave(0.7, 0.2, 0.3)
	var pos := _p(9)
	_spr("light", pos, 0.3 + float(_ri(10)) / 500.0, Vector3(0.7, 0.7, 0.7))
	_spr("light", pos, 4.0 + float(_ri(10)) / 500.0, Vector3(0.2, 0.6 + f, 0.2))
	var sc := float(_ri(30)) / 60.0
	_spr("Shiny02", pos, 1.2 + sc, Vector3(0.4, 0.5 + f, 0.4), -_rot(0.0004))
	sc = float(_ri(10)) / 500.0
	var rot := _rot()
	_spr("Magic_Ground1", pos, 0.25 + sc, Vector3(0.6, 1.0, 0.6), rot)
	for i in 4:
		_spr("light", _p(5 + i), 0.2, Vector3(0.1, 0.8, 0.1))
		_spr("light", _p(10 + i), 0.3, Vector3(0.5, 0.5, 0.5))
	_spr("Shiny02", _p(4), 0.6 + sc, Vector3(0.1, 0.8, 0.1), rot)
	sc = float(_ri(10)) / 500.0
	pos = _p(2)
	_spr("Magic_Ground1", pos, 0.15 + sc, Vector3(0.6, 1.0, 0.6), rot)
	_spr("light", pos, 0.7 + sc, Vector3(0.8, 0.8, 0.8), -rot)
	_spr("Shiny02", pos, 0.5 + sc, Vector3(0.1, 1.0, 0.1), rot)
	_spr("light", pos, 2.0 + sc, Vector3(0.2, 0.6 + f, 0.2))


func _blue_orbs(bones: Array, big: int, big_light: float, big_shiny: float) -> void:   # STAFF+11 / MACE+12
	var l := _wave(0.002, 0.3, 0.7)
	var rot := float(_ri(360))
	for b in bones:
		var pos := _p(b)
		var s1 := big_light if b == big else 1.0
		var s2 := big_shiny if b == big else 0.5
		_spr("light", pos, s1, Vector3(0.0, l * 0.5, l))
		_spr("Shiny02", pos, s2, Vector3(0.5, 0.5, 0.5), rot)
		_spr("Shiny02", pos, s2, Vector3(0.5, 0.5, 0.5), 360.0 - rot)


func _staff11() -> void:
	_blue_orbs([5, 6, 8], 8, 2.0, 1.0)


func _mace12() -> void:
	_blue_orbs([1], 1, 2.0, 1.0)


func _sword19() -> void:
	var l := _lum()
	for i in 7:
		var pos := _p(i + 2)
		if _ri(3) == 0:
			_spr("Shiny02", pos, 0.6, Vector3(0.4, 0.4, 0.4), float(_ri(360)))
		_spr("light", pos, 2.0, Vector3(l, l * 0.3, l * 0.1))


func _bow19() -> void:
	var l := _lum()
	for i in range(1, 6):
		var pos := _p(i, Vector3(0, 0, 10))
		_spr("Shiny02", pos, 1.0, Vector3(l * 0.5, l * 0.5, l * 0.8))
		_spr("light", pos, 2.0, Vector3.ONE if i == 5 else Vector3(l * 0.5, l * 0.5, l * 0.8))


func _shield15() -> void:
	var l := _lum()
	var c := Vector3(l * 0.6, l * 0.6, l * 2.0)
	var pos := _p(1, Vector3(15, -15, 0))
	_spr("Shiny02", pos, 1.5, c)
	_spr("light", pos, l + 1.5, c)


func _mace7() -> void:
	var l := _lum()
	var pos := _p(1)
	_spr("light", pos, 2.0, Vector3(l, l * 0.9, 0.0))
	_spr("light", pos, _wave(0.002, 1.0, 0.5), Vector3(0.5, 0.5, 0.5))


func _mace8() -> void:
	var l := _lum()
	var s := _wave(0.001, 1.0, 1.0)
	var c := Vector3(l * 0.2, l * 0.1, l * 3.0)
	_spr("light", _p(1, Vector3(-15, 0, 0)), s, c)
	var pos := _p(1, Vector3(10, 0, 0))
	_spr("light", pos, s, c)
	var r := sin(_wt * 0.01) * 360.0
	var g := _wave(0.001, 0.5, 0.5)
	_spr("Shiny02", pos, 0.6, Vector3(g, g, g), 360.0 - r)
	_spr("Shiny02", pos, 0.6, Vector3(g, g, g), r)


func _mace9() -> void:
	for i in range(1, 5):
		var l := _wave(0.002, 0.35, 0.65)
		var pos := _p(i + 1, Vector3(-10, 0, 0))
		_spr("light", pos, 1.0, Vector3(l * 0.6, l * 0.8, l))
		if i == 3:
			_spr("Shiny02", pos, 0.6, Vector3(0.5, 0.5, 0.5), float(_ri(360)))


func _mace10() -> void:
	var l := _wave(0.001, 0.5, 0.7)
	var c := Vector3(l, l * 0.8, l * 0.6)
	var pos := _p(2)
	_spr("light", pos, 1.5, c)
	_spr("Shiny02", pos, l * 0.5, c)
	var r := float(_ri(360))
	pos = _p(1, Vector3(l * -10.0, 0, 0))
	c = Vector3(0.6, 0.8, 1.0)
	_spr("light", pos, 0.7, c)
	_spr("Shiny02", pos, 0.5, c, r)
	_spr("Shiny02", pos, 0.4, c, 360.0 - r)


func _mace11() -> void:
	var c := Vector3(1.0, 0.6, 0.3)
	_spr("light", _p(1), 1.3, c)
	for i in 3:
		var pos := _p(2, Vector3(i * 15.0 - 10.0, 0, 0))
		_spr("light", pos, 1.3, c)
		_spr("Shiny02", pos, 0.4, c, float(_ri(360)))


func _mace13() -> void:
	var l := _lum()
	var pos := _p(0)
	if _ri(3) == 0:
		_spr("Shiny02", pos, 0.6, Vector3(0.4, 0.4, 0.4), float(_ri(360)))
	_spr("light", pos, 2.0, Vector3(l, l * 0.3, l * 0.1))


func _sword20() -> void:
	for i in 2:
		var pos := _p(i + 1)
		var l := _wave(0.002, 0.35, 0.65)
		_spr("light", pos, l * 0.9, Vector3(l * 0.43, l * 0.14, l * 0.6))
		_spr("light", pos, _wave(0.002, 0.5, 0.4), Vector3(0.3, 0.3, 0.3))


func _bow20() -> void:
	var l := _lum()
	var s := _wave(0.001, 1.0, 1.0)
	var c := Vector3(l * 3.0, l, l)
	_spr("light", _p(6), s * 0.8, c)
	_spr("light", _p(2), s * 0.8, c)
	var r := sin(_wt * 0.01) * 360.0
	var g := _wave(0.001, 0.3, 0.3)
	var pos := _p(9, Vector3(10, 0, 0))     # not in a safe zone (the pet never is)
	_spr("light", pos, s * 0.8, Vector3(g, g, g))
	_spr("Shiny02", pos, 0.8, Vector3(g * 3.0, g, g), 360.0 - r)
	_spr("Shiny02", pos, 0.8, Vector3(g * 3.0, g, g), r)


func _sword21() -> void:       # SWORD+21 / SWORD+31: sparks only while running with it (PLAYER_RUN_TWO_HAND_SWORD_TWO)
	if ch.action_id == 144 and _ri(2) == 0:
		var pos := _p(1) + _dir(Vector3(_ri(30) - 15, _ri(30) - 15, 20))
		for i in 4:
			_part("spark11", pos, Vector3.ONE)


func _spear10() -> void:
	var l := _lum()
	for i in range(1, 9):
		_spr("light", _p(i), 1.3, Vector3(l * 0.2, l * 0.1, l * 0.8))


func _sword26() -> void:
	var pos := _p(11)
	_spr("light", pos, 0.6, Vector3(0.8, 0.6, 0.2))
	_spr("light", pos, 0.6, Vector3(0.8, 0.6, 0.2))
	var c := Vector3(0.3, 0.8, 0.7)
	_spr("light", _p(12), 0.5, c)
	_spr("light", _p(13), 0.5, c)
	_spr("light", _p(12), 0.3, c)
	_spr("light", _p(13), 0.3, c)
	var sz := [0.8, 0.7, 0.7, 0.7, 0.6, 0.5, 0.5]
	for i in 7:
		_spr("lightmarks", _p(i + 1), sz[i], Vector3(0.9, 0.1, 0.1))


func _sword27() -> void:
	var c := Vector3(0.1, 0.9, 0.1)
	var sz := [0.6, 0.5, 0.5, 0.5, 0.4, 0.3, 0.3]
	for i in 7:
		_spr("lightmarks", _p(i + 1), sz[i], c)
	for i in range(1, 8):
		if _ri(4) != 0:
			continue
		_part("water12", _p(i), c, 0.5)


func _sword28() -> void:
	var s := float(_ri(15)) / 30.0 + 0.5
	var c := Vector3(0.1, 0.4, 0.9)
	var pos := _p(8)
	_spr("flareBlue", pos, 0.4, Vector3.ONE)
	_spr("shiny05", pos, s, c)
	_joint("eye", pos, Vector3(0.8, 0.2, 1.0), 25.0)
	pos = _p(9)
	_spr("flareBlue", pos, 0.4, Vector3.ONE)
	_spr("shiny05", pos, s, c)
	for b in [10, 11]:
		_spr("flareBlue", _p(b), 0.4, Vector3.ONE)
		_spr("shiny05", _p(b), 0.4, c)
	var sz := [1.0, 0.8, 0.6, 0.4, 0.2, 0.1]
	for i in 6:
		_spr("lightmarks", _p(i + 2), sz[i], Vector3(0.0, 0.3, 0.7))


func _mace16() -> void:
	var c := Vector3(0.5, 0.8, 0.5)
	_spr("shiny05", _p(11), 0.2, c)
	_spr("shiny05", _p(10), 0.2, c)
	c = Vector3(0.9, 0.1, 0.3)
	_spr("shiny05", _p(9), 0.2, c)
	_spr("shiny05", _p(8), 0.2, c)
	_spr("shiny05", _p(1), 0.2, c)
	_spr("light", _p(1), 0.8, c)
	c = Vector3(0.5, 0.8, 0.6)
	var pos := _p(24)
	_spr("shiny05", pos, 0.3, c)
	_spr("light", pos, 2.0, c)
	_spr("pin_lights", pos, 0.5, c, float(int(_wt * 0.04) % 360))
	_spr("pin_lights", pos, 0.7, c, -float(int(_wt * 0.03) % 360))
	_spr("pin_lights", pos, 0.9, c, float(int(_wt * 0.02) % 360))
	if _ri(3) != 0:
		_part("cloud9", pos - _dir(Vector3(0, 0, 15)), Vector3(0.5, 0.8, 0.8), 0.4)
	for b in range(12, 24):
		_spr("light", _p(b), 0.2 if b < 16 else (0.3 if b < 21 else 0.4), c)


func _mace17() -> void:
	var lum := absf(sin(_wt * 0.0008)) * 0.8 + 0.2
	var dl := Vector3(lum * 0.6, lum * 0.5, lum * 0.8)
	var p1 := _p(3)
	var p2 := _p(4)
	if (int(_wt) / 100) % 10 == 0 or not _state.has("anim"):   # new texture / offsets every second
		_state["anim"] = _ri(100)
		_state["e1"] = Vector3(_ri(10) - 5, _ri(10) - 5, _ri(10) - 5)
		_state["e2"] = Vector3(_ri(10) - 5, _ri(10) - 5, _ri(10) - 5) * 1.2
	var tex := "lighting_mega0%d" % (int(_state["anim"]) / 10 % 3 + 1)
	_spr("light", p1, float(_ri(10)) / 10.0 + 1.0, Vector3(0.6, 0.5, 0.8))
	_spr("Shiny02", p1, 0.5, dl)
	_spr(tex, p1 + _dir(_state["e1"]), float(_ri(11) - 20) / 100.0 + 0.5, Vector3(0.8, 0.8, 0.8), float(_ri(380)))
	_spr("light", p2, float(_ri(10)) / 5.0 + 1.5, Vector3(0.6, 0.5, 0.8))
	_spr("Shiny02", p2, 1.0, dl)
	_spr(tex, p2 + _dir(_state["e2"]), float(_ri(11) - 20) / 50.0 + 0.8, Vector3(0.8, 0.8, 0.8), float(_ri(380)))


func _mace18() -> void:
	var pos := _p(5)
	_spr("Shiny02", pos, 0.5, Vector3(0.5, 0.8, 0.9))
	_spr("lightmarks", pos, 1.0, Vector3(0.4, 0.7, 0.9))
	if _ri(14) == 0:
		_part("shiny6", pos, Vector3(0.4, 0.6, 0.9))
	_spr("Shiny02", _p(6), 1.1, Vector3(0.5, 0.6, 0.9))
	_spr("Shiny02", _p(2), 0.5, Vector3(0.8, 0.5, 0.2))
	_spr("Shiny02", _p(3), 0.5, Vector3(0.8, 0.5, 0.2))
	_spr("flare", _p(4), 0.5 * absf(sin(_wt * 0.0015)), Vector3.ONE)


func _bow23() -> void:         # feathers (MODEL_FEATHER at uninitialised positions in the source) not drawn
	for i in range(0, 44):
		if i != 1:
			_spr("light", _p(i), 0.8, Vector3(0.2, 0.25, 0.3))


func _quarter_size(rate: float, mod: int, add: int, k: float) -> Vector2:   # (theta, size) of the pulsing rings
	var qa := deg_to_rad(float(int(_wt * rate) % mod + add))
	return Vector2(absf(sin(qa + PI / 2.0)), absf(sin(qa)) * k)


func _bow24() -> void:
	for b in [7, 11]:
		var pos := _p(b)
		_spr("light", pos, 0.8, Vector3(0.2, 0.8, 0.5))
		_spr("light", pos, 0.8, Vector3(0.2, 0.8, 0.5))
		var q := _quarter_size(0.02, 90, 0, 0.3)
		_spr("ShockWave", pos, q.y, Vector3(0.2, 0.8, 0.5) * q.x)
		q = _quarter_size(0.05, 60, 30, 0.3)
		_spr("ShockWave", pos, q.y, Vector3(0.2, 0.8, 0.5) * q.x)
	if ch.action_id >= 38 and ch.action_id <= 155:   # attack actions (PLAYER_ATTACK_FIST..PLAYER_RIDE_SKILL)
		for i in 8:
			_spr("flare", _p(22 + i), 0.4, Vector3(0.2, 0.8, 0.5))


func _staff30() -> void:
	var c := Vector3(0.8, 0.3, 0.1)
	_spr("light", _p(4), 0.8, c)
	_spr("light", _p(5), 0.4, c)
	_spr("light", _p(6), 0.8, c)
	_spr("light", _p(7), 0.8, c)
	_spr("light", _p(8), 2.0, c)
	_spr("light", _p(9), 0.8, c)
	var lum := absf(sin(_wt * 0.001)) * 0.8 + 0.2
	var dl := Vector3(lum * 0.8, lum * 0.1, lum * 0.3)
	var s := float(_ri(10)) / 20.0 + 0.8
	var pos := Vector3.ZERO
	for b in [2, 3]:
		pos = _p(b)
		_spr("light", pos, 2.0, dl)
		_spr("shiny05", pos, s, Vector3(0.8, 0.2, 0.4))
	_joint("eye", pos, Vector3(0.9, 0.0, 0.0), 25.0)    # sub 47 (EyeRight), Red02


func _staff31() -> void:
	var c := Vector3(0.3, 0.3, 0.9)
	_spr("light", _p(2), 2.0, c)
	_spr("light", _p(2), 2.0, c)
	_spr("light", _p(3), 2.5, c)
	_spr("light", _p(3), 2.5, c)
	_spr("light", _p(4), 3.0, c)
	var pos := _p(5)
	_spr("light", pos, 2.0, Vector3(0.7, 0.1, 0.2))
	c = Vector3(0.9, 0.3, 0.5)
	_spr("shiny05", pos, 0.8, c)
	var s := float(_ri(15)) / 20.0 + 1.0
	_spr("Shiny02", pos, s, c)
	_spr("Shiny02", pos, s - 0.3, c, 90.0)
	_part("spark11", pos, c)
	_joint("eye", pos, Vector3(0.8, 0.2, 1.0), 30.0)
	_spr("Shiny03", pos, 2.0, Vector3(0.7, 0.7, 0.7))


func _staff33() -> void:       # MODEL_MOONHARVEST_MOON (an effect model) not drawn
	var pos := _p(8)
	_spr("light", pos, 3.5, Vector3(0.9, 0.1, 0.4))
	var a := absf(sin(_wt * 0.0008))
	_spr("Magic_Ground1", pos, 0.3, Vector3(0.1 + 0.8 * a, 0.1 * a, 0.1 + 0.4 * a))
	_spr("Shiny02", pos, 1.0, Vector3(0.8, 0.8, 0.2))
	for i in range(1, 8):
		pos = _p(i)
		_spr("light", pos, 0.6, Vector3(0.8, 0.1, 0.4))
		_spr("Magic_Ground1", pos, 0.12, Vector3(0.8, 0.1, 0.4))
		_spr("Shiny02", pos, 0.3, Vector3(0.8, 0.8, 0.2))


func _shield17() -> void:
	for b in range(4, 11):
		_spr("light", _p(b), 1.5, Vector3(0.8, 0.6, 0.2))
	var f := absf(sin(_wt * 0.0005))
	_spr("flareRed", _p(1), 0.5, Vector3(f, f, f))
	_spr("flareRed", _p(2), 0.3, Vector3(f, f, f))
	_spr("flareRed", _p(3), 0.3, Vector3(f, f, f))


func _shield18() -> void:
	var pos := _p(1)
	_spr("light", pos, 2.0, Vector3(0.9, 0.0, 0.2))
	match _ri(3):
		0: _part("fire1", pos, Vector3.ONE, 0.7)
		1: _part("fire2", pos, Vector3.ONE, 0.7)
		2: _part("fire3", pos, Vector3.ONE, 0.7)


func _shield20() -> void:
	var f := absf(sin(_wt * 0.001)) + 0.1
	for b in range(1, 10):
		_spr("light", _p(b), 1.5, Vector3(0.8 * f, 0.3 * f, 0.8 * f))


func _shield21() -> void:
	var f := absf(sin(_wt * 0.001)) + 0.1
	for b in range(4, 8):
		_spr("light", _p(b), 1.2, Vector3(0.2 * f, 0.2 * f, 0.8 * f))
	for b in range(8, 14):
		_spr("light", _p(b), 1.4, Vector3(0.2 * f, 0.6 * f, 0.6 * f))


func _spear11() -> void:
	var c := Vector3(0.9, 0.2, 0.7)
	for b in [3, 4]:
		_spr("shiny05", _p(b), 0.8, c)
		_spr("shiny05", _p(b), 0.3, c)
	_spr("light", _p(5), 1.5, Vector3(0.2, 0.9, 0.1))


# ---------------------------------------------------------------------------------------------- mesh passes

## MESH_PASSES entry of mesh `index` of item `item_id` ({} = none).
static func mesh_look(item_id: String, index: int) -> Dictionary:
	if MESH_PASSES.has(item_id):
		return MESH_PASSES[item_id].get(index, {})
	var cr: Array = look(item_id).get("chrome", {}).get(str(index), [])
	if not cr.is_empty():   # newer "*crom*" textures: RENDER_CHROME with the mesh's own texture
		return {"passes": [{"chrome": 0, "own": true, "tint": Vector3(cr[0], cr[1], cr[2])}]}
	var ad: Dictionary = look(item_id).get("adds", {}).get(str(index), {})
	if not ad.is_empty():   # keys of an already additive mesh (tint / glow / scroll), e.g. the Imperial staff rings
		var spec := {}
		if ad.has("tint"):
			spec["tint"] = Vector3(ad["tint"][0], ad["tint"][1], ad["tint"][2])
		if ad.has("glow"):
			spec["glow"] = float(ad["glow"])
		if ad.has("scroll"):
			spec["scroll"] = Vector2(ad["scroll"][0], ad["scroll"][1])
		return {"add": spec}
	return {}


## weapon_looks "layers" entry of a mesh as a WING_LOOKS-style layer ({} = none): MuCharacter._material draws it.
static func layer_look(item_id: String, index: int) -> Dictionary:
	var l: Dictionary = look(item_id).get("layers", {}).get(str(index), {})
	if l.is_empty():
		return {}
	var tn: Array = l.get("tint", [1, 1, 1])
	return {"layer": String(l["tex"]), "layer_tint": Vector3(tn[0], tn[1], tn[2]), "layer_wave": l.get("wave", [0.7, 1.0, 2.0])}


## Applies the keys of a pass spec to an mu_additive material.
static func apply_add(m: ShaderMaterial, spec: Dictionary, c: MuCharacter, own_tex: Texture2D) -> void:
	var tex: Texture2D = own_tex
	if String(spec.get("tex", "")) != "":
		tex = c.sprite_texture(String(spec["tex"]))
	m.set_shader_parameter("tex", tex)
	m.set_shader_parameter("glow", float(spec.get("glow", 1.0)))
	m.set_shader_parameter("tint", spec.get("tint", Vector3.ONE))
	if spec.has("wave"):
		m.set_shader_parameter("glow_wave", spec["wave"])
	if spec.has("bounce"):
		m.set_shader_parameter("glow_bounce", spec["bounce"])
	if spec.has("scroll"):
		m.set_shader_parameter("scroll_speed", spec["scroll"])
	if spec.has("ramp"):
		m.set_shader_parameter("uv_ramp", spec["ramp"])
	m.set_shader_parameter("clamp_uv", bool(spec.get("clamp", false)))


## Extra pass materials of a mesh (MESH_PASSES "passes"), chained by the caller.
static func pass_materials(c: MuCharacter, e: Dictionary, spec: Dictionary, add_shader: Shader,
		chrome_shader: Shader, chrome_defaults: Array) -> Array:
	var out := []
	for ps in spec.get("passes", []):
		var m := ShaderMaterial.new()
		if ps.has("chrome"):
			m.shader = chrome_shader
			m.set_shader_parameter("mode", int(ps["chrome"]))
			m.set_shader_parameter("color", ps.get("tint", Vector3.ONE))
			var ct: Texture2D = chrome_defaults[0]
			if ps.get("own", false) and e["tex"] != null:
				ct = e["tex"]
			elif String(ps.get("tex", "")) != "" and c.sprite_texture(String(ps["tex"])) != null:
				ct = c.sprite_texture(String(ps["tex"]))
			m.set_shader_parameter("chrome_tex", ct)
			m.set_shader_parameter("chrome2_tex", chrome_defaults[1])
			m.set_shader_parameter("shiny_tex", chrome_defaults[2])
		else:
			m.shader = add_shader
			apply_add(m, ps, c, e["tex"])
		if e["blend"] == "mask":
			m.set_shader_parameter("use_mask", true)
			m.set_shader_parameter("mask_tex", e["tex"])
		m.render_priority = 1
		out.append(m)
	return out
