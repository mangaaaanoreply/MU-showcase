class_name MuWeaponBlur
extends Node3D
## Weapon swing trail of the player (CreateWeaponBlur, ZzzCharacter.cpp; CreateBlur / MoveBlurs / RenderBlurs,
## ZzzEffectBlurSpark.cpp). From animation frame 3 of the attack actions below, the segment (0,-20,0)..(0,-120,0)
## (BlurType 3 of spears: (0,-100,0)..(0,-120,0)) of the weapon link bone (33, or 42 for the left-hand sword
## attacks 41 / 42) is sampled 10 times per client tick; the trail keeps up to 29 samples (MAX_BLUR_TAILS 30),
## head first, U = j / Number, V = 1 at the inner point, light * (Number - j) / Number, additive (Owner->Level 0).
## The blur lives 15 ticks from its first sample (Short); every tick MoveBlurs shifts it one sample toward the tail
## (Number - 1), and once its life is over takes one more each tick until it is gone.
## Texture by BlurMapping: 0 blur01, 1 motion_blur, 2 motion_blur_r, 6 motion_blur_r3; light white except
## mapping 0 (by weapon level) and Sword+13 / Mace+6 / Spear+9 (red).
## Actions whose blur the skill effects already draw are left to them: 80 (fx_DL _weapon_trail), 136 / 145
## (fx_MG _weapon_blur), 176 (fx_DK _weapon_blur).

const TEX := {0: "blur01", 1: "motion_blur", 2: "motion_blur_r", 6: "motion_blur_r3"}
const SKIP := [80, 136, 145, 176]
const MAX_TAILS := 30
const TICK := 0.04

var _trail_shader: Shader = preload("res://shaders/mu_trail.gdshader")

var ch: MuCharacter
var _p1 := PackedVector3Array()   # head first
var _p2 := PackedVector3Array()
var _live := false
var _life := 0
var _light := Vector3.ONE
var _mapping := -1
var _acc := 0.0
var _sub := 0.0
var _prev: Array = []
var _mi: MeshInstance3D
var _im: ImmediateMesh
var _mat: ShaderMaterial


func _ready() -> void:
	name = "WeaponBlur"
	_im = ImmediateMesh.new()
	_mi = MeshInstance3D.new()
	_mi.mesh = _im
	_mat = ShaderMaterial.new()
	_mat.shader = _trail_shader
	_mat.set_shader_parameter("clamp_uv", true)
	_mat.render_priority = 4
	_mi.material_override = _mat
	_mi.top_level = true
	_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mi.extra_cull_margin = 16384.0
	_mi.set_meta("mu_sprite", true)
	add_child(_mi)
	_mi.global_transform = Transform3D.IDENTITY


## [link bone, Pos1, Pos2, mapping, light] of the current action, [] = no blur (CreateWeaponBlur's player branch).
func _rule() -> Array:
	var a := ch.action_id
	if a < 0 or a in SKIP:
		return []
	var f := ch.action_t * ch.action_kps
	if f < 3.0:
		return []
	var hand := "left" if a == 41 or a == 42 else "right"
	if ch.equipped.get("right", {}).is_empty() and ch.equipped.get("left", {}).is_empty():
		return []
	var it: Dictionary = ch.equipped.get(hand, {})
	var g := -1
	var i := -1
	if not it.is_empty():
		var parts := String(it.get("id", "")).split("_")
		if parts.size() == 2:
			g = int(parts[0])
			i = int(parts[1])
	var bt := 0
	var mp := 0
	if a == 136 or a == 137:                       # ONE_FLASH / RUSH
		bt = 1; mp = 2
	elif a >= 61 and a <= 63:                      # SKILL_SWORD2..4
		bt = 1
		mp = 1 if g == 0 and i in [14, 21, 31] else 2
	elif a == 80:                                  # STRIKE
		bt = 1; mp = 2
	elif a >= 164 and a <= 167:                    # LIGHTNING_ORB (+ mounts)
		bt = 1; mp = 1
	elif a == 176:                                 # BLOW_OF_DESTRUCTION, frames 2..8
		if f <= 8.0:
			bt = 1; mp = 2
	elif a == 64:                                  # SKILL_SWORD5
		bt = 1
		mp = 1 if g == 2 and i == 5 else 2
	elif g == 0:
		if (a >= 39 and a <= 45) or a == 145:      # SWORD_RIGHT1..TWO_HAND_SWORD3, TWO_HAND_SWORD_TWO
			bt = 1
			if i == 17:
				mp = 6
			elif a == 45 or a == 145:
				mp = 2 if i == 25 else 1
	elif (g == 1 and (i == 3 or i >= 5)) or g == 2:
		if a >= 60 and a <= 64:
			bt = 1; mp = 2
	elif g == 3:
		if a >= 46 and a <= 49:                    # SPEAR1, SCYTHE1..3
			bt = 3
			if i == 10:
				bt = 1; mp = 0
			elif a == 49:
				mp = 1
	if bt == 0:
		return []
	var light := Vector3.ONE
	if (g == 0 and i == 13) or (g == 2 and i == 6) or (g == 3 and i == 9):
		light = Vector3(1.0, 0.2, 0.2)
	elif mp == 0:
		var lvl: int = ch.levels.get(hand, 0)
		if lvl >= 7:
			light = Vector3(1.0, 0.6, 0.2)
		elif lvl >= 5:
			light = Vector3(0.2, 0.4, 1.0)
		elif lvl >= 3:
			light = Vector3(1.0, 0.2, 0.2)
		else:
			light = Vector3(0.8, 0.8, 0.8)
	var p1 := Vector3(0, -100, 0) if bt == 3 else Vector3(0, -20, 0)
	return [int(ch.catalog["bones"][hand]), p1, Vector3(0, -120, 0), mp, light]


func _process(delta: float) -> void:
	if ch == null or ch.skel == null:
		return
	_acc += delta
	while _acc >= TICK:
		_acc -= TICK
		_move()
	var r := _rule()
	if r.is_empty():
		_prev = []
		_sub = 0.0
	else:
		var bx := ch.skel.global_transform * ch.skel.get_bone_global_pose(int(r[0]))
		var a: Vector3 = bx * (r[1] as Vector3)
		var b: Vector3 = bx * (r[2] as Vector3)
		if not _live:
			_live = true
			_life = 15
			_p1.resize(0)
			_p2.resize(0)
		_light = r[4]
		if int(r[3]) != _mapping:
			_mapping = int(r[3])
			_mat.set_shader_parameter("tex", ch.sprite_texture(TEX[_mapping]))
		_sub += delta * 250.0               # 10 interpolated poses per tick
		var n := int(_sub)
		_sub -= n
		if _prev.is_empty():
			_add(a, b)
		else:
			for k in n:
				var t := float(k + 1) / n
				_add((_prev[0] as Vector3).lerp(a, t), (_prev[1] as Vector3).lerp(b, t))
		_prev = [a, b]
	_draw()


func _add(a: Vector3, b: Vector3) -> void:
	_p1.insert(0, a)
	_p2.insert(0, b)
	if _p1.size() > MAX_TAILS - 1:
		_p1.resize(MAX_TAILS - 1)
		_p2.resize(MAX_TAILS - 1)


func _move() -> void:   # MoveBlurs
	if not _live:
		return
	var n := maxi(_p1.size() - 1, 0)
	if n > 0:   # shift toward the tail: the head is kept twice, the old tail sample is dropped
		_p1.insert(0, _p1[0])
		_p2.insert(0, _p2[0])
	_p1.resize(n)
	_p2.resize(n)
	_life -= 1
	if _life <= 0:
		n = maxi(n - 1, 0)
		_p1.resize(n)
		_p2.resize(n)
		if n <= 0:
			_live = false
			_prev = []


func _draw() -> void:
	_im.clear_surfaces()
	var n := _p1.size()
	if not _live or n < 2:
		return
	var col := Color(_light.x, _light.y, _light.z)
	_im.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	for j in n:
		var fade := float(n - j) / n
		var u := float(j) / n
		_im.surface_set_color(col)
		_im.surface_set_uv(Vector2(u, 1.0))
		_im.surface_set_uv2(Vector2(fade, 0.0))
		_im.surface_add_vertex(_p1[j])
		_im.surface_set_color(col)
		_im.surface_set_uv(Vector2(u, 0.0))
		_im.surface_set_uv2(Vector2(fade, 0.0))
		_im.surface_add_vertex(_p2[j])
	_im.surface_end()
