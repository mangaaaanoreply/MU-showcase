## Fairy Elf skill effects (spec: _analysis/fx_specs/DK_ELF.md sections 6-11). MU space, 25 Hz ticks.
## Tick numbering: the cast is tick 0 (AttackTime = 1); at(n, fn) runs fn during the n-th tick after the cast,
## i.e. when the client's AttackTime reaches n+1. The limit switch (arrows, buffs) therefore fires at tick 14.
extends FxClass

const LIMIT_TICK := 14                 # g_iLimitAttackTime 15 (default branch; frame 5 comes later at 0.30 speed)
const BUFF_TICKS := 150                 # how long the viewer keeps a persistent buff aura (6 s)

## arrow model per bow/crossbow item index (CreateArrow switch); unknown indices fall back to Arrow01/ArrowSteel01
const ARROW_MODEL := {0: "Arrow01", 1: "Arrow01", 2: "ArrowV01", 3: "Arrow01", 4: "Arrow01", 5: "Arrow01",
	6: "ArrowNature01", 8: "ArrowSteel01", 9: "ArrowSteel01", 10: "ArrowSaw01", 11: "ArrowLaser01",
	12: "ArrowThunder01", 13: "ArrowWing01", 16: "ArrowDouble01", 18: "kcross", 19: "Carow",
	20: "LaceArrow", 21: "Arrow_Spark", 22: "CW_Bow_Skill", 23: "sketbows_arrows", 24: "gamble_arrows01"}
## meshes drawn additive (BlendMesh); the rest are drawn as normal unlit textured meshes
const ARROW_ADD := {"Arrow01": [1], "ArrowThunder01": [0], "ArrowLaser01": [0], "ArrowV01": [0], "ArrowWing01": [0]}
const FIVE_FAN := [18, 19, 22, 23, 24]   # Divine CB, Great Reign CB, Albatross, Dark Stinger, Air Lyn

const SPRITE_CODE := """
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled;
uniform sampler2D tex : source_color, filter_linear, repeat_disable;
uniform vec3 color = vec3(1.0);
uniform float size_m = 0.64;
uniform float aspect = 1.0;
uniform float rotation = 0.0;
uniform vec4 uv_rect = vec4(0.0, 0.0, 1.0, 1.0);
void vertex() {
	vec4 center = MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0);
	float c = cos(rotation), s = sin(rotation);
	vec2 q = mat2(vec2(c, s), vec2(-s, c)) * (VERTEX.xy * vec2(size_m, size_m * aspect));
	POSITION = PROJECTION_MATRIX * (center + vec4(q, 0.0, 0.0));
}
void fragment() {
	ALBEDO = texture(tex, uv_rect.xy + UV * uv_rect.zw).rgb * color;
}
"""
static var _sprite_shader: Shader


## Every shader of this file (FxWarm compiles them before the first cast).
static func warm_shaders() -> Array:
	return [_strip_shader()]


static func _strip_shader() -> Shader:
	if _sprite_shader == null:
		_sprite_shader = Shader.new()
		_sprite_shader.code = MuGamma.patch(SPRITE_CODE.replace("void fragment() {", "void fragment() {\n\tALPHA = 0.0;"))
	return _sprite_shader


## Elf default target (feet) is 600 ahead; the desktop app overrides TARGET / target_node per cast.
## Arrows leave along target_yaw() (the archer faces the target in the client); Ice Arrow freezes target_now().
func _init() -> void:
	TARGET = Vector3(0, -600, 0)


# ================================================================== primitives
func at(tick: int, fn: Callable) -> void:
	lib.after(tick - 1, fn)


## MU billboard (FxLib sprite: texW*scale x texH*scale). frames > 1: horizontal strip (Fire01/Fire03), drawn
## with a frame-sized quad and o.frame selecting the frame (FxLib sprites have no UV rect, so a local shader is used).
func sprite(tex_name: String, o: Dictionary, frames := 1) -> Dictionary:
	o = lib.spawn_sprite(tex_name, o)
	o["frames"] = frames
	if frames <= 1:
		return o
	var t := lib.texture(tex_name)
	var m := ShaderMaterial.new()
	m.shader = _strip_shader()
	m.set_shader_parameter("tex", t)
	m.render_priority = 4
	var w := float(t.get_width()) / frames if t else 64.0
	m.set_shader_parameter("aspect", float(t.get_height()) / w if t else 1.0)
	o["tex_w"] = w
	o["node"].material_override = m
	o["mats"] = [m]
	_frame(o)
	return o


func _frame(o: Dictionary) -> void:
	var n := int(o["frames"])
	if n > 1:
		o["mats"][0].set_shader_parameter("uv_rect", Vector4(float(clampi(int(o.get("frame", 0)), 0, n - 1)) / n, 0, 1.0 / n, 1))


## Effect model. `add` = mesh indices drawn additive (BlendMesh); the other meshes are drawn normal by a twin
## object (blend "normal", same mesh file) that follows the main one. add == null: every mesh additive.
## Client effects Move with LifeTime N first, so inside update the client's LifeTime is o.life + 1.
func model(stem: String, o: Dictionary, add = null) -> Dictionary:
	if add == null:
		return lib.spawn_model(stem, o)
	var adds := []
	var norms := []
	for e in lib.model_meshes(stem):
		(adds if int(e["index"]) in add else norms).append(int(e["index"]))
	var main_o := o.duplicate()
	main_o["meshes"] = adds if not adds.is_empty() else norms
	if adds.is_empty():
		main_o["blend"] = "normal"
	var m := lib.spawn_model(stem, main_o)
	if not adds.is_empty() and not norms.is_empty():
		var tw := o.duplicate()
		tw.erase("update")
		tw["meshes"] = norms
		tw["blend"] = "normal"
		tw["vel"] = Vector3.ZERO
		tw["life"] = int(o.get("life", 20)) + 1
		tw = lib.spawn_model(stem, tw)
		tw["update"] = func(t: Dictionary) -> void:
			t["pos"] = m["pos"]
			t["angle"] = m["angle"]
			t["scale"] = m["scale"]
			if int(m["life"]) <= 0:
				t["life"] = 0
	return m


## CreateJoint ribbon: tail points (newest first) kept in o.tail, max `max_tails`; drawn as a camera-facing strip,
## batched per texture (FxLib.spawn_batch_beam: Infinity Arrow keeps ~360 alive).
func joint(tex_name: String, o: Dictionary, max_tails: int) -> Dictionary:
	o["life"] = int(o.get("life", 20)) + 1    # joints die below 0: LifeTime + 1 moves
	o["tail"] = PackedVector3Array()
	o["max_tails"] = max_tails
	o["points"] = PackedVector3Array()
	return lib.spawn_batch_beam(tex_name, o)


func push_tail(o: Dictionary, p: Vector3) -> void:
	var t: PackedVector3Array = o["tail"]
	t.insert(0, p)
	if t.size() > int(o["max_tails"]):
		t.resize(int(o["max_tails"]))
	o["tail"] = t
	o["points"] = t
	var length := 0.0
	for i in t.size() - 1:
		length += t[i].distance_to(t[i + 1])
	o["tex_len"] = maxf(1.0, length)    # u = j / (MaxTails-1): texture spans the whole tail


func rot(a: Vector3, v: Vector3) -> Vector3:
	return FxLib.angle_basis(a) * v


## Display density (FxLib.density, 30 % above the client): n client spawns -> FxLib.dense(n); a single spawn
## gets an extra one with probability density - 1, so the average is n * density for every n.
func dn(n: int) -> int:
	if n == 1:
		return 2 if lib.rng.randf() < FxLib.density - 1.0 else 1
	return FxLib.dense(n)


## MoveHumming: turn pitch (a.x) and yaw (a.z) toward `target` by at most `turn` degrees.
func humming(pos: Vector3, a: Vector3, target: Vector3, turn: float) -> Vector3:
	var d := (target - pos).normalized()
	var want_p := rad_to_deg(asin(clampf(-d.z, -1.0, 1.0)))
	var want_y := rad_to_deg(atan2(d.x, -d.y))
	a.x += clampf(wrapf(want_p - a.x, -180.0, 180.0), -turn, turn)
	a.z += clampf(wrapf(want_y - a.z, -180.0, 180.0), -turn, turn)
	return a


# ================================================================== bow machinery (spec 6)
## -> {"cross": bool, "index": item index or -1}
func _weapon() -> Dictionary:
	var r: Dictionary = ch.equipped.get("right", {})
	if not r.is_empty() and int(r["group"]) == 4:
		return {"cross": true, "index": int(r["index"])}
	var l: Dictionary = ch.equipped.get("left", {})
	if not l.is_empty() and int(l["group"]) == 4:
		return {"cross": int(l["index"]) >= 8 and int(l["index"]) <= 19 and not int(l["index"]) in [15, 17], "index": int(l["index"])}
	return {"cross": false, "index": -1}


## SetPlayerAttack bow mapping (6.1): BOW 50 / CROSSBOW 51, with wings FLY_BOW 52 / FLY_CROSSBOW 53.
## main.gd already started action/action_fly (the bow ids); switch to the crossbow variant when needed.
func _attack_action() -> void:
	var id := (53 if _weapon()["cross"] else 52) if ch.has_wing() else (51 if _weapon()["cross"] else 50)
	if ch.action_id != id:
		ch.play(id, false)


## CreateArrow (6.2 / 6.3 / 6.4) at owner yaw `yaw`. sub 2 = Penetration. on_move(o) is called after each move.
func arrow(yaw: float, sub := 0, on_move := Callable()) -> Dictionary:
	var w := _weapon()
	var stem: String = ARROW_MODEL.get(w["index"], "ArrowSteel01" if w["cross"] else "Arrow01")
	var a := Vector3(0, 0, yaw)
	var o := model(stem, {"pos": rot(a, Vector3(-10, -60, 135)), "angle": a, "scale": 0.8, "life": 30,
		"vel": rot(a, Vector3(0, -70, 0))}, ARROW_ADD.get(stem, []))
	var fire := stem == "Arrow01"
	o["update"] = func(ar: Dictionary) -> void:
		if fire:
			for k in dn(1):
				_fire_particle(ar["pos"], ar["angle"], 0, rand_i(128, 191) / 100.0)
		if on_move.is_valid():
			on_move.call(ar)
	if sub == 2:
		_piercing(o)
	return o


## BITMAP_FIRE (Fire01, sub 0) / BITMAP_FIRE+2 (Fire03, sub 10): 4-frame strip, rises and shrinks, LT 24.
func _fire_particle(p: Vector3, a: Vector3, _sub: int, sc: float, tex := "Fire01", light := Color(1, 1, 1)) -> void:
	var o := sprite(tex, {"pos": p, "scale": sc, "life": 24, "rotation": rand_f(0, 360),
		"vel": rot(a, Vector3(0, -rand_i(32, 47) * 0.1, 0)), "light": light}, 4)
	o["g"] = 0.0
	o["update"] = func(f: Dictionary) -> void:
		var lt := float(f["life"])          # particles decrement LifeTime before moving
		f["g"] += 0.004
		f["pos"].z += f["g"] * 10.0
		f["scale"] = maxf(0.0, f["scale"] - 0.04)
		var lum := lt / 24.0
		f["light"] = Color(light.r * lum, light.g * lum, light.b * lum)
		f["frame"] = int((23.0 - lt) / 6.0)
		_frame(f)


# ================================================================== 7. Triple Shot
func cast_triple_shot(_s: Dictionary) -> void:
	_attack_action()
	at(LIMIT_TICK, func() -> void:
		# with a target: CreateArrows(to, Skill 0) = centre arrow, then CreateArrows(NULL, Skill 1) = the fan
		var ty := target_yaw()
		arrow(ty)
		if int(_weapon()["index"]) in FIVE_FAN:
			for y in [5.0, 15.0, -5.0, -15.0]:
				arrow(ty + y)
		else:
			for y in [0.0, 15.0, -15.0]:
				arrow(ty + y))


# ================================================================== 8. Multi-Shot
func cast_multi_shot(_s: Dictionary) -> void:
	_attack_action()
	var face := Vector3(0, 0, target_yaw())      # the whole volley is laid out along the facing to the target
	var back := rot(face, Vector3(0, 20, 0))
	for spec in [["multishot03", back, 0.25, 12, 2], ["multishot01", Vector3.ZERO, 0.2, 16, 3],
			["multishot02", back, 0.3, 13, 2]]:
		for k in spec[4]:
			var o := model(spec[0], {"pos": spec[1], "angle": face, "scale": 0.0, "life": spec[3]}, null)
			var inc: float = spec[2]
			o["update"] = func(m: Dictionary) -> void:
				m["scale"] += inc
				m["alpha"] = (float(m["life"]) + 1.0) / 18.0
	# MODEL_BLADE_SKILL sub 1: the tornado that fires six volleys (LT 14, 12, ..., 4)
	var blade := model("bladetonedo", {"pos": rot(face, Vector3(0, -120, 145)), "angle": face, "scale": 1.0, "life": 14}, null)
	blade["last"] = -1
	blade["update"] = func(b: Dictionary) -> void:
		var lt := int(b["life"]) + 1      # client LifeTime during Move (FxLib decrements first)
		b["alpha"] = lt / 14.0
		if lt < 3 or lt % 2 != 0:
			return
		var ran := rand_i(0, 5)
		while ran == int(b["last"]):
			ran = rand_i(0, 5)
		b["last"] = ran
		var yaw: float = [7.0, 21.0, 35.0, -7.0, -21.0, -35.0][ran] + face.z
		var oa := Vector3(0, 0, yaw)
		for i in dn(3):
			var p: Vector3 = b["pos"] + rot(face, Vector3(0, rand_i(0, 199) - 100, rand_i(0, 199) - 100))
			sprite("Shiny02", {"pos": p, "scale": rand_i(8, 15) * 0.2, "light": Color(0.2, 0.3, 1), "rotation": rand_f(0, 360)})
			sprite("Shiny02", {"pos": p, "scale": rand_i(8, 15) * 0.07, "rotation": rand_f(0, 360)})
			_spark_joint(Vector3(0, 0, rand_i(0, 79) - 40 + 200), oa)
		arrow(yaw)                         # one arrow per volley (outside the 3x loop in MoveHandlers.cpp:416)


## BITMAP_SPARK+1 joint sub 1: flies along the owner's (volley) yaw, speeding up, fading by 1/1.1 per tick.
func _spark_joint(p: Vector3, a: Vector3) -> void:
	var o := joint("Spark03", {"pos": p, "angle": a, "width": 18.7, "life": rand_i(8, 17)}, 4)
	o["v"] = float(rand_i(14, 68))
	o["l"] = 1.0
	push_tail(o, p)
	o["update"] = func(j: Dictionary) -> void:
		j["v"] += 0.1
		j["l"] /= 1.1
		j["light"] = Color(j["l"], j["l"], j["l"])
		j["pos"] += rot(j["angle"], Vector3(0, -j["v"], 0))
		push_tail(j, j["pos"])


# ================================================================== 9. Penetration
func cast_penetration(_s: Dictionary) -> void:
	_attack_action()
	at(3, _gathering)                      # AttackTime 3
	at(4, func() -> void: arrow(target_yaw(), 2))   # g_iLimitAttackTime = 5


## BITMAP_GATHERING sub 0: 100 forward, 150 up, LT 10; each tick 3 glows + 3 sparks sucked into the archer's feet.
func _gathering() -> void:
	var c := rot(Vector3(0, 0, target_yaw()), Vector3(0, -100, 150))
	var n := [10]
	lib.every_tick(func(_t: int) -> bool:
		for i in dn(3):
			sprite("Shiny02", {"pos": c, "scale": rand_i(8, 15) * 0.3, "rotation": rand_f(0, 360)})
			var p := c + Vector3(rand_f(-1, 1), rand_f(-1, 1), rand_f(-1, 1)).normalized() * 120.0
			var sp := sprite("Spark03", {"pos": p, "scale": rand_i(10, 59) / 100.0, "life": 15,
				"vel": (Vector3.ZERO - p) / 10.0})
			sp["update"] = func(s: Dictionary) -> void:
				var l := float(s["life"]) / 5.0
				s["light"] = Color(l, l, l)
				s["scale"] += 0.05
		n[0] -= 1
		return n[0] > 0)


## MODEL_PIERCING riding the arrow + 4 BITMAP_FLARE+1 corkscrew ribbons (radius 18, phases 0/90/180/240).
func _piercing(ar: Dictionary) -> void:
	var pc := model("Piercing", {"pos": ar["pos"], "angle": ar["angle"], "life": 100}, [0])
	pc["update"] = func(m: Dictionary) -> void:
		if int(ar["life"]) <= 0:
			m["life"] = 0
			return
		m["pos"] = ar["pos"]
		m["angle"] = ar["angle"]
	var spin := [0.0]                      # Gravity += 90 per tick, written to HeadAngle[1]
	var prev := [ar["pos"]]
	var flares := []
	for ph in [0.0, 90.0, 180.0, 240.0]:
		var j := joint("flare02", {"pos": ar["pos"], "width": 20.0, "life": 30, "light": Color(0.5, 0.5, 0.5)}, 50)
		j["phase"] = ph
		flares.append(j)
	lib.every_tick(func(_t: int) -> bool:
		if int(ar["life"]) <= 0:
			for j in flares:
				j["life"] = 0
			return false
		spin[0] += 90.0
		# [AMBIG] the client re-adds thirds of the whole travel from StartPosition; drawn here as the intended
		# corkscrew: 3 sub-steps between last and current arrow position, +30 deg roll per sub-step.
		var d: Vector3 = (ar["pos"] - prev[0]) / 3.0
		for j in flares:
			var tp: Vector3 = prev[0]
			var ang: Vector3 = ar["angle"]
			ang.y = spin[0] + float(j["phase"]) - 90.0
			for k in 3:
				ang.y += 30.0
				tp += d
				push_tail(j, tp + rot(ang, Vector3(18, 0, 0)))
			if int(j["life"]) < 15:
				j["light"] = j["light"] / 1.5
		prev[0] = ar["pos"]
		return true)


# ================================================================== 10. Ice Arrow
func cast_ice_arrow(_s: Dictionary) -> void:
	_attack_action()
	at(LIMIT_TICK, func() -> void:
		arrow(target_yaw(), 0, func(ar: Dictionary) -> void:
			# hit radius 100 on the target (100 short of it along the flight): the arrow dies and the target
			# freezes (WSclient.cpp:4723)
			var fwd := rot(ar["angle"], Vector3(0, -1, 0))
			if (ar["pos"] - target_now()).dot(fwd) >= -100.0 and int(ar["life"]) > 0:
				ar["life"] = 0
				_ice(1)
				_ice(2)))


## MODEL_ICE sub 1 / 2 (Ice01.bmd, additive, BML 0.5): held while the target is hardened, then Alpha -= 0.05.
## Sits on the target (target_now(), followed every tick).
func _ice(sub: int) -> void:
	var hold := 50
	var tgt := target_now()
	var o := model("Ice01", {"pos": tgt, "angle": Vector3(-20, 0, 180.0 if sub == 2 else 0.0), "scale": 0.8,
		"life": hold + 20, "light": Color(0.5, 0.5, 0.5)}, [0])
	o["head"] = float(rand_i(0, 359))
	for i in dn(3):
		var sm := sprite("smoke01", {"pos": tgt + Vector3(rand_i(-32, 32), rand_i(-32, 32), rand_i(32, 159)),
			"scale": rand_i(48, 79) / 100.0, "life": 16, "vel": Vector3(0, 0, 1)})
		sm["update"] = func(s: Dictionary) -> void:
			var l := float(s["life"]) / 16.0
			s["light"] = Color(l, l, l)
	o["update"] = func(m: Dictionary) -> void:
		m["pos"] = target_now()
		if int(m["age"]) > hold:
			m["alpha"] = maxf(0.0, m["alpha"] - 0.05)
			if m["alpha"] <= 0.0:
				m["life"] = 0
			return
		if sub == 1:                       # orbiting frost
			m["head"] += 20.0
			var g := sin(float(m["age"]) * 40.0 * 0.01) * 20.0 + 30.0   # WorldTime ms = 40 per tick
			var p: Vector3 = m["pos"] + rot(Vector3(0, 0, m["head"]), Vector3(60, 0, 0)) + Vector3(0, 0, g)
			for k in dn(1):
				_fire_particle(p, Vector3(0, 0, m["head"]), 10, 2.0, "Fire03")


# ================================================================== 11. Greater Defense / Greater Damage
func cast_greater_defense(_s: Dictionary) -> void:
	at(LIMIT_TICK, func() -> void:
		_magic_circle(Color(0.4, 1, 0.6))
		_defense_aura())


func cast_greater_damage(_s: Dictionary) -> void:
	at(LIMIT_TICK, func() -> void:
		_magic_circle(Color(1, 0.6, 0.4))
		_attack_aura())


## BITMAP_MAGIC+1: ground decal 0 -> 3 tiles over LT 20 + 3 homing healing dashes per tick.
func _magic_circle(col: Color) -> void:
	var g := lib.spawn_ground("Magic_Ground2", {"pos": Vector3(0, 0, 1), "scale": 0.0, "life": 21, "light": col})
	g["update"] = func(o: Dictionary) -> void:
		var lt := float(o["life"])
		var lum := 1.0 - ((5.0 - lt) * 0.2 if lt < 5.0 else 0.0)
		o["scale"] = (20.0 - lt) * 0.15 * 100.0
		o["light"] = col * lum
		for i in dn(3):
			_healing(col)


## BITMAP_JOINT_HEALING sub 2/3: from a 2 m upper hemisphere, accelerating (+4/tick) and homing 10 deg/tick to the
## chest (pos + 120 z); 2-point dash of JointEnergy01, brightening (12-LT)*0.1; a Shiny02 flash at LT 1.
func _healing(col: Color) -> void:
	var a := Vector3(rand_i(0, 89), 0, rand_i(0, 359))
	var start := Vector3.ZERO - rot(a, Vector3(0, -200, 0)) + Vector3(0, 0, 120)
	var j := joint("JointEnergy01", {"pos": start, "angle": a, "width": 5.0, "life": 12, "light": Color(0, 0, 0)}, 2)
	j["v"] = 0.0
	push_tail(j, start)
	j["update"] = func(o: Dictionary) -> void:
		var lt := int(o["life"])
		o["v"] += 4.0
		o["angle"] = humming(o["pos"], o["angle"], Vector3(0, 0, 120), 10.0)
		o["pos"] += rot(o["angle"], Vector3(0, -o["v"], 0))
		push_tail(o, o["pos"])
		o["light"] = col * ((12 - lt) * 0.1)
		if lt == 1:
			sprite("Shiny02", {"pos": o["pos"], "scale": rand_i(8, 15) * 0.2, "light": col})


## eBuff_Attack: every tick 3 red-orange Shiny02 glows (scale 1.5) on each weapon arm (LinkBone, -6, -7).
func _attack_aura() -> void:
	lib.every_tick(func(t: int) -> bool:
		for lb in [int(ch.catalog["bones"]["right"]), int(ch.catalog["bones"]["left"])]:
			var lum := rand_i(70, 99) / 100.0
			for b in [lb, lb - 6, lb - 7]:
				for k in dn(1):
					sprite("Shiny02", {"pos": bone(b), "scale": 1.5, "light": Color(1, 0.3, 0.2) * lum})
		return t < BUFF_TICKS)


## eBuff_Defense (SpawnDefenseAura): 5 green flareBlue ribbons (MaxTails 30, width 20) wandering on an
## 80 x 80 x 120 ellipsoid centred 1.2 m up (GetMagicScrewAt), one tail point per tick.
func _defense_aura() -> void:
	var base := rand_i(0, 4000)
	var t0 := float(rand_i(0, 100000))
	for k in dn(5):
		var idx := base + k
		var j := joint("flareBlue", {"width": 20.0, "life": BUFF_TICKS + 30, "light": Color(0.4, 0.8, 0.2)}, 30)
		j["update"] = func(o: Dictionary) -> void:
			var clock := float(o["age"]) + t0   # WorldTime_ms / 40 on the 25 Hz tick clock
			var f := (clock if idx % 2 == 1 else -clock) + idx * 53731.0
			var v := _screw(f)
			if int(o["life"]) > 30:
				push_tail(o, Vector3(v.x * 80.0, v.y * 80.0, 10.0 + 110.0 + v.z * 120.0))
			else:                          # buff over: drop the tail
				var t: PackedVector3Array = o["tail"]
				if t.size() > 0:
					t.resize(t.size() - 1)
				o["tail"] = t
				o["points"] = t


static func _screw(f: float) -> Vector3:
	var s0 := 0.048
	var s1 := 0.0613
	var s2 := 0.1113
	var tilt := sin((f + 55555.0) * s0)
	var t := Vector3(tilt * cos(f * s1), tilt * sin(f * s1), cos((f + 55555.0) * s0))
	var sa := sin((f + 11111.0) * s2)
	var ca := cos((f + 11111.0) * s2)
	return Vector3(ca * t.y - sa * t.z, sa * t.y + ca * t.z, t.x)


# ================================================================== 12. Heal (AT_SKILL_HEALING 26)
## PLAYER_SKILL_ELF1 (SetPlayerMagic), limit switch at tick 14: BITMAP_MAGIC+1 SubType 1 on the target (the hero
## here): the ground circle + 3 homing BITMAP_JOINT_HEALING sub 1 dashes per tick, colour (0.4, 0.6, 1) -- the same
## machinery as Greater Defense / Damage (ZzzCharacter.cpp:4929, ZzzEffect.cpp:9092-9180, ZzzEffectJoint.cpp:3707).
func cast_heal(_s: Dictionary) -> void:
	at(LIMIT_TICK, func() -> void:
		_magic_circle(Color(0.4, 0.6, 1.0)))


# ================================================================== 13. Infinity Arrow (AT_SKILL_INFINITY_ARROW)
## PLAYER_RUSH1 (enum 234 = player.mub 228 @0.32). Everything is made on receipt (WSclient.cpp:5131): MODEL_INFINITY_ARROW sub 0 (invisible,
## follows bone 29) creates sub 1 (an invisible arrowsre01 skeleton whose 8 bones emit one BITMAP_FLARE+1 sub 16
## joint each per tick) and the drawn ARROW1-3 (arrowsre02-04 at the feet) and ARROW4 (arrowsre05 at bone 29).
## Animated models: data/fx/models/arrowsreNN.mub hold one mesh per animation key (0.3 keys per tick).
const INF_BONE := 29
## arrowsre01 bones 1-4, 6-9 (origins per animation key, model space) -- the joint emitters of sub 1.
const INF_BONES := [
	[Vector3(179.1, 175.0, 112.4), Vector3(-251.7, -194.9, -79.8), Vector3(-0.1, -47.3, -196.7), Vector3(35.3, -108.9, 320.4), Vector3(-252.6, -21.1, 90.2), Vector3(291.5, -63.6, -131.7), Vector3(18.3, -9.2, 235.7), Vector3(3.1, -36.7, -231.4)],
	[Vector3(152.0, 177.5, 100.3), Vector3(-205.4, -200.5, -62.8), Vector3(-12.1, -32.6, -183.9), Vector3(76.9, -114.6, 290.6), Vector3(-233.0, -32.3, 96.1), Vector3(278.9, -48.5, -131.5), Vector3(25.6, 13.8, 224.4), Vector3(-1.3, -53.6, -210.6)],
	[Vector3(83.4, 176.4, 58.8), Vector3(-94.0, -189.1, -16.9), Vector3(-43.4, -27.6, -140.0), Vector3(166.3, -66.9, 206.9), Vector3(-187.8, -49.9, 93.5), Vector3(251.2, -14.9, -111.6), Vector3(15.3, 67.7, 186.7), Vector3(11.8, -84.7, -152.5)],
	[Vector3(-7.5, 138.0, 0.9), Vector3(15.0, -110.5, 23.8), Vector3(-40.7, -57.1, -71.0), Vector3(173.8, 64.3, 95.1), Vector3(-136.2, -66.4, 60.2), Vector3(213.3, 37.5, -53.9), Vector3(-41.9, 95.6, 122.4), Vector3(49.9, -78.3, -75.4)],
	[Vector3(-47.9, 46.4, -28.9), Vector3(24.6, -11.6, 17.4), Vector3(4.9, -48.3, -13.8), Vector3(56.3, 124.7, 5.6), Vector3(-70.5, -77.6, 13.7), Vector3(133.6, 93.0, 14.4), Vector3(-91.0, 52.6, 51.2), Vector3(55.8, -28.1, -16.1)],
	[Vector3(-14.7, -1.8, -16.8), Vector3(-1.6, 3.7, -3.8), Vector3(9.6, -7.6, 2.6), Vector3(-21.5, 62.4, -27.3), Vector3(-7.1, -51.9, -9.3), Vector3(31.4, 87.0, 47.1), Vector3(-72.7, -6.6, 2.5), Vector3(21.8, 0.9, 3.5)],
	[Vector3(-1.7, 1.5, -3.5), Vector3(-1.7, 1.8, -4.9), Vector3(-1.6, -0.2, -2.2), Vector3(-13.4, 9.3, -17.0), Vector3(9.2, -11.2, -4.3), Vector3(-12.8, 34.1, 36.8), Vector3(-26.5, -19.2, -11.6), Vector3(4.7, 1.3, 2.0)],
	[Vector3(-1.2, 0.9, -3.9), Vector3(-1.0, 1.3, -5.3), Vector3(-0.6, -0.7, -2.6), Vector3(-1.1, 0.0, -5.2), Vector3(2.6, 1.3, 3.0), Vector3(-4.8, 5.1, 14.0), Vector3(-2.9, -5.3, -4.6), Vector3(3.6, 2.5, 3.0)],
	[Vector3(-1.0, 0.9, -4.0), Vector3(-0.8, 1.4, -5.3), Vector3(-0.2, -0.6, -2.7), Vector3(-0.6, 0.1, -5.3), Vector3(2.3, 1.4, 3.2), Vector3(3.5, 1.7, 3.9), Vector3(1.4, 2.0, 1.3), Vector3(3.1, 2.7, 3.3)],
	[Vector3(-1.0, 0.9, -4.0), Vector3(-0.8, 1.4, -5.3), Vector3(-0.2, -0.6, -2.7), Vector3(-0.6, 0.1, -5.3), Vector3(2.3, 1.4, 3.2), Vector3(3.5, 1.7, 3.9), Vector3(1.4, 2.0, 1.3), Vector3(3.1, 2.7, 3.3)],
	[Vector3(-1.0, 0.9, -4.0), Vector3(-0.8, 1.4, -5.3), Vector3(-0.2, -0.6, -2.7), Vector3(-0.6, 0.1, -5.3), Vector3(2.3, 1.4, 3.2), Vector3(3.5, 1.7, 3.9), Vector3(1.4, 2.0, 1.3), Vector3(3.1, 2.7, 3.3)]]


func cast_infinity_arrow(_s: Dictionary) -> void:
	var st := {"n": 40, "c": bone(INF_BONE)}
	# MODEL_INFINITY_ARROW sub 1 (LifeTime 40): follows bone 29, animation 0.3 keys/tick, joints from its bones
	lib.every_tick(func(i: int) -> bool:
		st["c"] = bone(INF_BONE)
		var f := fmod(i * 0.3, float(INF_BONES.size()))
		var k0 := int(f)
		var k1 := (k0 + 1) % INF_BONES.size()
		var picks := range(8)
		for _e in dn(8) - 8:                   # display density: extra emitters on random bones
			picks.append(rand_i(0, 7))
		for b in picks:
			var p: Vector3 = st["c"] + (INF_BONES[k0][b] as Vector3).lerp(INF_BONES[k1][b], f - k0)
			_inf_joint(p, st)
		st["n"] -= 1
		return st["n"] > 0)
	for stem in ["arrowsre02", "arrowsre03", "arrowsre04"]:      # ARROW1-3: at the feet, Light *0.95/tick
		var o := _keyed(stem, {"pos": Vector3(1, 1, 1), "life": 40, "tex_override": lib.texture("JointSpirit03")} if stem == "arrowsre04" else {"pos": Vector3(1, 1, 1), "life": 40})
		o["update"] = func(m: Dictionary) -> void:
			m["light"] = m["light"] * 0.95
			_key_frame(m)
	var a4 := _keyed("arrowsre05", {"pos": bone(INF_BONE), "life": 15, "light": Color(1, 0.5, 0.3)})
	a4["update"] = func(m: Dictionary) -> void:       # ARROW4: Scale *1.2, Light *0.9, follows bone 29
		m["scale"] = float(m["scale"]) * 1.2
		m["light"] = m["light"] * 0.9
		m["pos"] = bone(INF_BONE)
		_key_frame(m)


## Animated effect model: one mesh per key, the key shown is age * 0.3 (MU animation at Velocity 0.3, looping).
func _keyed(stem: String, o: Dictionary) -> Dictionary:
	var m := lib.spawn_model(stem, o)
	_key_frame(m)
	return m


func _key_frame(m: Dictionary) -> void:
	var kids: Array = (m["node"] as Node3D).get_children()
	if kids.is_empty():
		return
	var k := int(float(m["age"]) * 0.3) % kids.size()
	for i in kids.size():
		kids[i].visible = i == k


## BITMAP_FLARE+1 sub 16 (ZzzEffectJoint.cpp:2132, 6035): flare02, width 20, MaxTails 8, LifeTime 35, Velocity 7,
## Light (1, 0.5, 0.3). LifeTime >= 25: curls (yaw -10/tick, rises 2.5); then homes on the emitter (turn = Velocity
## deg/tick, Velocity +5 up to 30, braking near it) and below LifeTime 10 fades to grey (/1.2 per tick).
func _inf_joint(p: Vector3, st: Dictionary) -> void:
	var j := joint("flare02", {"pos": p, "angle": Vector3.ZERO, "width": 20.0, "life": 35, "light": Color(1, 0.5, 0.3)}, 8)
	j["v"] = 7.0
	push_tail(j, p)
	j["update"] = func(o: Dictionary) -> void:
		var lt := int(o["life"]) + 1
		o["pos"] += rot(o["angle"], Vector3(0, -float(o["v"]), 0))
		if lt >= 25:
			o["angle"].z -= 10.0
			o["pos"].z += 2.5
		else:
			o["v"] = minf(float(o["v"]) + 5.0, 30.0)
			var old: float = o["angle"].z
			var tgt: Vector3 = st["c"]
			o["angle"] = humming(o["pos"], o["angle"], tgt, float(o["v"]))
			if (o["pos"] as Vector3).distance_to(tgt) <= 70.0 and absf(wrapf(old - o["angle"].z, -180, 180)) > 20.0 and float(o["v"]) >= 20.0:
				o["v"] = float(o["v"]) - 10.0
			if lt < 10:
				var l: float = o["light"].r / 1.2
				o["light"] = Color(l, l, l)
		push_tail(o, o["pos"])


# ================================================================== 14. Recovery (AT_SKILL_RECOVER 234)
## PLAYER_RECOVER_SKILL (enum 252 = player.mub 246 @0.33). On use the caster gets BITMAP_IMPACT (Light (0.7,0.6,0), ClassAttack.cpp:316); on
## receipt the target (the hero here) gets 19 BITMAP_FLARE sub 47 joints, MODEL_SUMMON (nightmaresum), 3 BITMAP_TWLIGHT
## ground decals and 2 BITMAP_FLARE sub 3 glows at random bones, all with Light (0.3,0.2,0.1) (WSclient.cpp:4428-4477).
func cast_recovery(_s: Dictionary) -> void:
	_impact(Color(0.7, 0.6, 0.0))
	var base := rand_i(0, 4000)
	var t0 := float(rand_i(0, 100000))
	for k in dn(19):
		_flare47(base + k, t0)
	var sm := model("nightmaresum", {"pos": Vector3.ZERO, "angle": Vector3(0, 0, rand_i(0, 359)), "scale": 0.7,
		"life": 60, "light": Color(0.3, 0.2, 0.1)}, null)
	sm["update"] = func(m: Dictionary) -> void:       # MODEL_SUMMON: Light *1.03 while LifeTime >= 30, then /1.08
		m["light"] = m["light"] * (1.03 if int(m["life"]) + 1 >= 30 else 1.0 / 1.08)
		m["angle"].z += 1.0
	for spin in [10.0, 5.0, 15.0]:                    # BITMAP_TWLIGHT sub 0/1/2: 8 tiles, -0.1 tile/tick, spinning
		var g := lib.spawn_ground("twlighthik01", {"pos": Vector3(0, 0, 2), "scale": 800.0, "life": 80,
			"light": Color(0.3, 0.2, 0.1), "sc": 8.0, "spin": spin})
		g["update"] = func(o: Dictionary) -> void:
			o["sc"] = float(o["sc"]) - 0.1
			o["scale"] = maxf(float(o["sc"]), 0.01) * 100.0
			o["rotation"] = float(o["rotation"]) - float(o["spin"])
	for i in 2:                                       # BITMAP_FLARE sub 3: LifeTime 60 at a random bone
		var bp := bone(rand_i(0, ch.skel.get_bone_count() - 1))
		var n := [60]
		lib.every_tick(func(_t: int) -> bool:
			for k in dn(1):
				var pt := sprite("flare01", {"pos": bp, "scale": 3.5 + (rand_i(0, 19) - 10) * 0.1, "life": 50,
					"light": Color(0.9, 0.4, 0.1)})
				pt["update"] = func(o: Dictionary) -> void:    # BITMAP_LIGHT particle sub 5
					o["light"] = o["light"] * 0.9
					o["scale"] = float(o["scale"]) * 0.95
			n[0] -= 1
			return n[0] > 0)


## BITMAP_IMPACT sub 0 (MoveHandlers.cpp:1763): 80 ticks, in front of the chest; per tick Impack03 + Shiny02 sprites
## (+ hikorora rings once Scale > 1 / > 2) at size Bk; Alpha -0.1 per tick from LifeTime 40 (gone at 30).
func _impact(light: Color) -> void:
	var st := {"lt": 80, "scale": 0.0, "alpha": 1.0}
	lib.every_tick(func(i: int) -> bool:
		var bk: float
		if st["scale"] < 2.0:
			st["scale"] += 0.1
			bk = st["scale"]
		else:
			st["scale"] = st["scale"] + 0.02 if st["scale"] < 2.4 else 2.0
			bk = 2.2 - (st["scale"] - 2.2) if st["scale"] >= 2.2 else st["scale"]
		if st["lt"] <= 40:
			st["alpha"] -= 0.1
		var l: Color = light * maxf(float(st["alpha"]), 0.0)
		var p := rot(Vector3.ZERO, Vector3(-10, -30, 0)) + Vector3(0, 0, 130)
		var spin := -float(i) * 40.0 * 0.08            # WorldTime (40 ms per tick) * 0.08 deg
		if l.r + l.g + l.b > 0.01:
			sprite("Impack03", {"pos": p, "scale": bk, "light": l, "life": 2})
			sprite("Shiny02", {"pos": p, "scale": bk, "light": l, "life": 2, "rotation": spin})
			if st["scale"] > 1.0:
				sprite("hikorora", {"pos": p, "scale": bk, "light": l, "life": 2, "rotation": spin})
			if st["scale"] > 2.0:
				sprite("hikorora", {"pos": p, "scale": bk, "light": l, "life": 2, "rotation": -spin})
		st["lt"] -= 1
		return st["lt"] > 0)


## BITMAP_FLARE joint sub 47 (ZzzEffectJoint.cpp:1739, 5682): Flare, width 30, MaxTails 15, LifeTime 30 + m (m 0..9),
## Light (0.7,0.7,1). Swirls out on a GetMagicScrewAt sphere (radius up to 150, 1 m up), then collapses into the
## target with a 25-unit wobble; /1.3 per tick below LifeTime 10.
func _flare47(idx: int, t0: float) -> void:
	var m := rand_i(0, 9)
	var tp := Vector3.ZERO                                # TargetPosition = spawn point; Target->Position = the hero
	var j := joint("Flare", {"pos": tp + Vector3(0, 0, 100), "width": 30.0, "life": 30 + m, "light": Color(0.7, 0.7, 1.0)}, 15)
	j["update"] = func(o: Dictionary) -> void:
		var lt := float(o["life"]) + 1.0
		var clock := float(o["age"]) + t0
		var frame := (clock if idx % 2 == 1 else -clock) + idx * 53731.0
		var v := _screw(frame)
		var fl := lt * 40.0 / 30.0
		var fpos := (fl * 7.0 if fl < 10.0 else fl + 60.0) / (30.0 + m) * 30.0
		var circ := minf(maxf(0.0, 40.0 - fl) * 15.0, 150.0)
		var p := tp + v * circ
		for k in 3:
			var w := 25.0 * cos((idx * 51231.0 + k * 3711.0 + frame / 10.0) * 0.01)
			p[k] = (fpos * p[k] + (100.0 - fpos) * (Vector3.ZERO[k] + w)) * 0.01
		p.z += 100.0
		if lt < 10.0:
			o["light"] = o["light"] / 1.3
		o["pos"] = p
		push_tail(o, p)
