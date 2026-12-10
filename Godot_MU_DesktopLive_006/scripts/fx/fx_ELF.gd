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
	if _sprite_shader == null:
		_sprite_shader = Shader.new()
		_sprite_shader.code = MuGamma.patch(SPRITE_CODE.replace("void fragment() {", "void fragment() {\n\tALPHA = 0.0;"))
	var t := lib.texture(tex_name)
	var m := ShaderMaterial.new()
	m.shader = _sprite_shader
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


## CreateJoint ribbon: tail points (newest first) kept in o.tail, max `max_tails`; drawn as a camera-facing strip.
func joint(tex_name: String, o: Dictionary, max_tails: int) -> Dictionary:
	o["life"] = int(o.get("life", 20)) + 1    # joints die below 0: LifeTime + 1 moves
	o["tail"] = PackedVector3Array()
	o["max_tails"] = max_tails
	o["points"] = PackedVector3Array()
	return lib.spawn_beam(tex_name, o)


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
		for i in 3:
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
		for i in 3:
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
	for i in 3:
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
		for i in 3:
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
				sprite("Shiny02", {"pos": bone(b), "scale": 1.5, "light": Color(1, 0.3, 0.2) * lum})
		return t < BUFF_TICKS)


## eBuff_Defense (SpawnDefenseAura): 5 green flareBlue ribbons (MaxTails 30, width 20) wandering on an
## 80 x 80 x 120 ellipsoid centred 1.2 m up (GetMagicScrewAt), one tail point per tick.
func _defense_aura() -> void:
	var base := rand_i(0, 4000)
	var t0 := float(rand_i(0, 100000))
	for k in 5:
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
