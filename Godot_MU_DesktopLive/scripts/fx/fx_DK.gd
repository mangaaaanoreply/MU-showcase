## Dark Knight skill effects (spec: _analysis/fx_specs/DK_ELF.md sections 0-5).
## MU space (Z up, character at origin facing -Y), 25 Hz ticks. Each cast drives its client "AttackTime" clock from
## one every_tick hook (hook tick i == AttackStage with AttackTime i+1); child spawns are done from hooks, never from
## object update callables, so the FxLib object list is never appended to while it is being iterated.
## All DK skills are melee and caster-relative as in the client (weapon ghosts, wheel orbit, forward spear/helix,
## combo burst on the attacker): they do not read the FxClass target; the caller faces the caster to the target.
extends FxClass

const SPRITE_SHADER := """
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled;
uniform sampler2D tex : source_color, filter_linear, repeat_disable;
uniform vec3 color = vec3(1.0);
uniform float size_m = 0.64;
uniform float rotation = 0.0;
uniform float aspect = 1.0;          // texture height / width (MU sprites are texW*Scale x texH*Scale)
uniform vec4 cell = vec4(0.0, 0.0, 1.0, 1.0);   // flipbook cell: uv offset, uv size
void vertex() {
	vec4 center = MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0);
	float c = cos(rotation), s = sin(rotation);
	vec2 q = mat2(vec2(c, s), vec2(-s, c)) * (VERTEX.xy * vec2(1.0, aspect)) * size_m;
	POSITION = PROJECTION_MATRIX * (center + vec4(q, 0.0, 0.0));
	UV = cell.xy + UV * cell.zw;
}
void fragment() {
	ALBEDO = texture(tex, UV).rgb * color;
}
"""

## RenderPartObject with Alpha < 1: the weapon copy blended over the scene.
const GHOST_SHADER := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;
uniform sampler2D albedo_tex : source_color, filter_linear, repeat_enable;
uniform vec3 body_light = vec3(1.0);
uniform float alpha = 1.0;
void fragment() {
	vec4 t = texture(albedo_tex, UV);
	ALBEDO = t.rgb * body_light;
	ALPHA = alpha * step(0.25, t.a);
}
"""

static var _sprite_sh: Shader
static var _ghost_sh: Shader


## Every shader of this file (FxWarm compiles them before the first cast).
static func warm_shaders() -> Array:
	return [_sprite_shader(), _ghost_shader(), _blur_shader()]


static func _sprite_shader() -> Shader:
	if _sprite_sh == null:
		_sprite_sh = Shader.new()
		_sprite_sh.code = MuGamma.patch(SPRITE_SHADER.replace("void fragment() {", "void fragment() {\n\tALPHA = 0.0;"))
	return _sprite_sh


static func _ghost_shader() -> Shader:
	if _ghost_sh == null:
		_ghost_sh = Shader.new()
		_ghost_sh.code = MuGamma.patch(GHOST_SHADER)
	return _ghost_sh


static func _blur_shader() -> Shader:
	if _blur_sh == null:
		_blur_sh = Shader.new()
		_blur_sh.code = MuGamma.patch(BLUR_SHADER)
	return _blur_sh


# =================================================================== helpers
func _lift() -> float:
	## The builder lifts the body by hover_offset for skill actions while wings are worn; effects attached to the
	## body (weapon ghosts, streaks) follow it, terrain effects stay at z = 0.
	return ch.hover_offset if ch.has_wing() else 0.0


func _origin() -> Vector3:
	return Vector3(0, 0, _lift())


func _weapon_group() -> int:
	var it: Dictionary = ch.equipped.get("right", {})
	return int(it.get("group", -1)) if not it.is_empty() else -1


func _rot(v: Vector3, a: Vector3) -> Vector3:
	return FxLib.angle_basis(a) * v


## Display density (FxLib.density, 30 % above the client): n client spawns -> FxLib.dense(n); a single spawn
## gets an extra one with probability density - 1, so the average is n * density for every n.
func _dn(n: int) -> int:
	if n == 1:
		return 2 if lib.rng.randf() < FxLib.density - 1.0 else 1
	return FxLib.dense(n)


## Client 1/n spawn chance, scaled by the display density.
func _chance(n: int) -> bool:
	return lib.rng.randf() < FxLib.dense_p(1.0 / n)


## Sprite with the texture's aspect ratio and an optional flipbook cell.
func _sprite(tex: String, o: Dictionary, cell := Vector4(0, 0, 1, 1)) -> Dictionary:
	o = lib.spawn_sprite(tex, o)
	var t := lib.texture(tex)
	var m := ShaderMaterial.new()
	m.shader = _sprite_shader()
	m.set_shader_parameter("tex", t)
	m.set_shader_parameter("aspect", float(t.get_height()) / float(t.get_width()) * cell.w / cell.z if t else 1.0)
	m.set_shader_parameter("cell", cell)
	m.render_priority = 4
	o["node"].material_override = m
	o["mats"] = [m]
	return o


## Joint ribbon: o.points is the tail (oldest first). The whole tail spans the texture once (MU u = tail index).
func _ribbon(tex: String, o: Dictionary) -> Dictionary:
	o["points"] = PackedVector3Array()
	return lib.spawn_batch_beam(tex, o)


func _push_tail(o: Dictionary, p: Vector3, max_tails: int) -> void:
	var pts: PackedVector3Array = o["points"]
	pts.append(p)
	while pts.size() > max_tails:
		pts.remove_at(0)
	o["points"] = pts
	var l := 0.0
	for i in pts.size() - 1:
		l += pts[i].distance_to(pts[i + 1])
	o["tex_len"] = maxf(l, 1.0)


## A custom object (weapon copy) handled by FxLib's tick/lifetime but drawn by our own node.
func _node_obj(node: Node3D, o: Dictionary) -> Dictionary:
	var d := {"pos": Vector3.ZERO, "angle": Vector3.ZERO, "scale": 1.0, "light": Color(1, 1, 1), "alpha": 1.0,
		"life": 20, "age": 0, "vel": Vector3.ZERO, "rotation": 0.0, "width": 30.0, "uv_scroll": 0.0}
	d.merge(o, true)
	d["kind"] = "custom"
	d["node"] = node
	d["mats"] = []
	lib.add_child(node)
	lib.objects.append(d)
	return d


## Copy of the right-hand weapon with its +level materials; alpha < 1 draws it blended (RenderPartObject Alpha).
func _weapon_copy(alpha: float) -> Node3D:
	var root := Node3D.new()
	for mi in ch.item_copy("right"):
		if alpha < 0.999:
			var m: Material = mi.material_override
			if m is ShaderMaterial and (m as ShaderMaterial).shader.code.contains("albedo_tex"):
				var g := ShaderMaterial.new()
				g.shader = _ghost_shader()
				g.set_shader_parameter("albedo_tex", m.get_shader_parameter("albedo_tex"))
				g.set_shader_parameter("body_light", m.get_shader_parameter("body_light"))
				g.set_shader_parameter("alpha", alpha)
				g.render_priority = 1
				var src: Material = m.next_pass
				var dst: Material = g
				while src != null:          # chrome / metal level passes, additive: scale by alpha
					var c: ShaderMaterial = src.duplicate()
					var col = c.get_shader_parameter("color")
					if col is Vector3:
						c.set_shader_parameter("color", col * alpha)
					dst.next_pass = c
					dst = c
					src = src.next_pass
				mi.material_override = g
			elif m is ShaderMaterial:
				var a: ShaderMaterial = m.duplicate()
				var gl = a.get_shader_parameter("glow")
				a.set_shader_parameter("glow", (float(gl) if gl != null else 1.0) * alpha)
				mi.material_override = a
		root.add_child(mi)
	return root


func _set_xf(o: Dictionary, angle: Vector3, pos: Vector3, scale: float) -> void:
	(o["node"] as Node3D).transform = Transform3D(FxLib.angle_basis(angle).scaled(Vector3.ONE * scale), pos)


# ------------------------------------------------------------------ shared particles / joints
## BITMAP_JOINT_SPARK SubType 0: Spark01 (8x4) streak, width 2, 2 tails, rand(6..25)/tick along its -Y, life 8..15.
func _joint_spark(pos: Vector3, angle: Vector3) -> void:
	var step := _rot(Vector3(0, -rand_i(6, 25), 0), angle)
	var o := _ribbon("Spark01", {"pos": pos, "width": 2.0, "life": rand_i(8, 15) + 1, "light": Color(1, 1, 1)})
	_push_tail(o, pos, 2)
	o["update"] = func(s: Dictionary) -> void:
		s["pos"] += step
		_push_tail(s, s["pos"], 2)


## BITMAP_SPARK particle SubType 0: Spark02 (4x4) dot with gravity and terrain bounce.
func _spark(pos: Vector3) -> void:
	var yaw := Vector3(0, 0, rand_i(0, 359))
	var st := {"g": float(rand_i(6, 21))}
	var o := _sprite("Spark02", {"pos": pos, "scale": rand_i(4, 7) * 0.1, "life": rand_i(24, 39),
		"vel": _rot(Vector3(0, rand_i(20, 39) * 0.1, 0), yaw)})
	o["update"] = func(s: Dictionary) -> void:
		var l: float = s["life"] / 16.0
		s["light"] = Color(l, l, l)
		s["pos"].z += st["g"]
		st["g"] -= 2.0
		if s["pos"].z < 0.0:
			s["pos"].z = 0.0
			st["g"] = -0.6 * st["g"]
			s["life"] -= 4


## BITMAP_SMOKE particle SubType 3: smoke01 puff, bursts out, decelerates (x0.4/tick), grows 0.1/tick, life 10.
func _smoke(pos: Vector3) -> void:
	var a := Vector3(rand_i(-45, 44), 0, rand_i(0, 359))
	var o := _sprite("smoke01", {"pos": pos, "scale": rand_i(80, 111) * 0.01, "life": 10,
		"vel": _rot(Vector3(0, -rand_i(40, 47), 0), a), "rotation": rand_f(0, 360)})
	o["update"] = func(s: Dictionary) -> void:
		var l: float = s["life"] / 8.0
		s["light"] = Color(0.8 * l, 0.8 * l, l)
		s["vel"] *= 0.4
		s["scale"] += 0.1
	o["update"].call(o)


## BITMAP_SHINY+2 on every DK skill cast: Shiny03 (128x16) streak at the blade tip, Scale = sin(LT*10deg)*3, 18 ticks.
func _cast_shiny() -> void:
	var o := _sprite("Shiny03", {"pos": right_hand_tip(), "scale": 0.0, "life": 18})
	o["update"] = func(s: Dictionary) -> void:
		s["pos"] = right_hand_tip()
		s["scale"] = sin(deg_to_rad(s["life"] * 10.0)) * 3.0
	o["update"].call(o)


# =================================================================== 1. Twisting Slash
func cast_twisting_slash(_skill: Dictionary) -> void:
	_cast_shiny()
	# default AttackStage: limit switch at AttackTime 15 (hook tick 13; frame 5 of the 0.24 action comes later)
	lib.after(13, _wheel1)


func _wheel1() -> void:
	var r := 180.0 if _weapon_group() == 3 else 150.0
	var wheels: Array = []
	var st := {"lt": 5}
	# WHEEL1 (invisible, LifeTime 5) spawns one WHEEL2 per tick, SubType 4-LifeTime = -1, 0, 1, 2, 3
	lib.every_tick(func(_i: int) -> bool:
		if st["lt"] > 0:
			var sub: int = 4 - st["lt"]
			var alpha: float = {1: 0.6, 2: 0.5, 3: 0.4, 4: 0.3}.get(sub, 1.0)
			var w := _node_obj(_weapon_copy(alpha), {"life": 25, "angle": Vector3.ZERO, "alpha": alpha})
			wheels.append(w)
			st["lt"] -= 1
		var alive := false
		for w in wheels:
			if w["life"] <= 0:
				continue
			alive = true
			# Move_MODEL_SKILL_WHEEL2: follow the owner at radius r, yaw -18/tick
			w["pos"] = Vector3.ZERO + _rot(Vector3(0, -r, 0), w["angle"])
			w["angle"].z -= 18.0
			var gp: Vector3 = w["pos"]
			for k in _dn(1):
				_smoke(gp)
			for j in _dn(4):
				var a: Vector3 = Vector3(rand_i(0, 59) + 60 - 90, 0, rand_i(0, 29) + 90) + w["angle"]
				var sp := gp + Vector3(rand_i(-10, 9), rand_i(-10, 9), 0)
				_joint_spark(sp, a)
				if _chance(4):
					_spark(sp)
			_sprite("flare01", {"pos": gp + Vector3(0, 0, 20), "scale": 2.0, "life": 2, "light": Color(1, 0.8, 0.6)})
			# RenderWheelWeapon: Angle[1] = 90 (blade flat), z + 100, ItemObjectAttribute scale 0.8
			var ra: Vector3 = w["angle"]
			_set_xf(w, Vector3(ra.x, 90, ra.z), gp + Vector3(0, 0, 100 + _lift()), 0.8)
		return alive or st["lt"] > 0)


# =================================================================== 2. Rageful Blow
func cast_rageful_blow(_skill: Dictionary) -> void:
	_cast_shiny()
	# PLAYER_ATTACK_SKILL_FURY_STRIKE at 0.38: AnimationFrame >= 1 on the 3rd tick -> AttackTime = 15 -> limit switch
	lib.after(2, _fury_strike)


func _fury_strike() -> void:
	var start := _origin()
	var st := {"lt": 20, "grav": 50.0, "sub": rand_i(0, 99), "angle": Vector3(0, 0, 330), "pos": start,
		"start": start, "dir": Vector3.ZERO}
	var head := Vector3(80, 0, 180)
	var ghost := _node_obj(_weapon_copy(1.0), {"life": 1000})
	var pieces: Array = []      # [obj, stone_chance]
	lib.every_tick(func(_i: int) -> bool:
		var lt: int = st["lt"]
		if lt == 11:
			_fury_impact(st, pieces)
		elif lt == 10:
			_fury_cracks(st, pieces)
			st["lt"] = 0
		elif lt > 0:
			var count := float(lt)
			var add := 15.0
			if lt > 9 and lt < 16:
				count = 12.5
				add = 18.0
				if lt == 15:
					st["grav"] = -st["grav"]
			if lt == 13:
				_fury_tails(st["pos"])
			var ang := (20.0 - count) * add
			st["angle"].x += 80.0
			st["dir"] = Vector3(0, sin(deg_to_rad(ang)) * 260.0, 0)
			st["grav"] += 8.0 if count != 12.5 else -8.0
			st["pos"] = st["start"] + _rot(st["dir"], head) + Vector3(0, 0, st["grav"] + 200.0)
		if st["lt"] > 10:
			_set_xf(ghost, st["angle"], st["pos"], 0.8)
		elif ghost["life"] > 0:          # hide once; the node is freed at the end of this tick
			ghost["node"].visible = false
			ghost["life"] = 0
		st["lt"] -= 1
		# EarthQuake02/05/08: random stones while alive
		var alive: bool = st["lt"] > 0
		for p in pieces:
			if p[0]["life"] > 0:
				alive = true
				if p[1] > 0 and _chance(p[1]):
					_stone(p[0]["pos"])
		return alive)


## LT 13: two columns of 4 falling light shafts (MODEL_TAIL).
func _fury_tails(wpos: Vector3) -> void:
	var pos := wpos + Vector3(-25, -40, 0)
	for i in 4:
		_tail(Vector3(pos.x, pos.y, pos.z - i * 50))
	pos.x += rand_i(20, 49)
	pos.z += rand_i(-250, 249)
	for i in 4:
		_tail(Vector3(pos.x, pos.y, pos.z - i * 30))


func _tail(p: Vector3) -> void:
	var st := {"g": 80.0}
	var o := lib.spawn_model("tail", {"pos": p, "life": 6, "light": Color(0.5, 0.5, 0.5) * (6.0 / 20.0)})
	o["update"] = func(s: Dictionary) -> void:
		s["pos"].z -= st["g"]
		st["g"] += 60.0
		var b: float = 0.5 * s["life"] / 20.0
		s["light"] = Color(b, b, b)


func _fury_impact(st: Dictionary, pieces: Array) -> void:
	var start: Vector3 = st["pos"] + Vector3(-25, -80, 0)
	start.z = 25.0
	_explosion(start, 0.5)
	for j in _dn(8):
		var a: Vector3 = Vector3(rand_i(0, 59) - 60, 0, rand_i(0, 29) + 90) + st["angle"]
		var p := start + Vector3(rand_i(-10, 9), rand_i(-10, 9), 0)
		_joint_spark(p, a)
		if _chance(8):
			_spark(p)
	_wave(start)
	start.z -= 27.0
	st["start"] = start
	pieces.append([_quake(3, start, Vector3.ZERO, 1.5), 0])
	pieces.append([_quake(1, start, Vector3.ZERO, 1.5), 0])
	pieces.append([_quake(2, start, Vector3.ZERO, 1.5), 10])
	var n_debris := _dn(5)                 # ground debris ring (client 5 at 72 deg)
	for i in n_debris:
		var p := start + _rot(Vector3(0, rand_i(100, 249), 0), Vector3(0, 0, st["sub"] + i * 360.0 / n_debris))
		p.z = 3.0
		var sc := rand_i(40, 89) / 100.0
		var a := Vector3(0, 0, 45 + rand_i(-15, 14))
		pieces.append([_quake(4, p, a, sc), 0])
		pieces.append([_quake(5, p, a, sc), 15])


## LT 10: 5 crack chains of 4 steps, alternating turns.
func _fury_cracks(st: Dictionary, pieces: Array) -> void:
	var pos: Array = []
	var ang: Array = []
	for j in 5:
		pos.append(st["start"])
		ang.append(0.0)
	var count := 0
	for j in 4:
		var p := Vector3(0, rand_i(85, 99), 0)
		if j >= 3:
			count = rand_i(0, 32767)
		for i in 5:
			var rnd := rand_i(50, 79)
			if count % 2 != 0:
				rnd = -rnd
			ang[i] += rnd
			var a := Vector3(0, 0, ang[i] + i * rand_i(62, 71))
			pos[i] = pos[i] + _rot(p, a)
			pos[i].z = 3.0
			a.z += 270.0
			pieces.append([_quake(7, pos[i], a, 1.0), 0])
			pieces.append([_quake(8, pos[i], a, 1.0), 15])
		count += 1


## MODEL_SKILL_FURY_STRIKE + n (Skill/EarthQuakeNN.bmd), additive, BlendMeshLight per spec 2.3.
func _quake(n: int, p: Vector3, a: Vector3, sc: float) -> Dictionary:
	var life: int = {1: 35, 2: 20, 3: 35, 4: 35, 5: 40, 7: 40, 8: 40}[n]
	var o := lib.spawn_model("EarthQuake%02d" % n, {"pos": p, "angle": a, "scale": sc, "life": life, "light": Color(0, 0, 0)})
	o["update"] = func(s: Dictionary) -> void:
		var lt: int = s["life"]
		var bml := 0.0
		var sink := 0
		match n:
			1, 4, 7:
				bml = lt * 0.1 / 3.0
				sink = 10
			3:
				bml = lt * 0.1 / 10.0
				sink = 13
			2:
				bml = (20 - lt) * 0.1 if lt >= 10 else lt * 0.1
				sink = 5
				s["uv_off"] = Vector2(-lt * 0.01, 0)
			5, 8:
				bml = (40 - lt) * 0.1 if lt >= 30 else lt * 0.1
				sink = 15
				s["uv_off"] = Vector2(-lt * 0.01, 0)
		if lt < sink:
			s["pos"].z -= 0.5
		s["light"] = Color(bml, bml, bml)
	o["update"].call(o)
	return o


## MODEL_WAVE (Skill/flashing.bmd): shock ring, Scale +1.2/tick to 2, then +0.1 and fade LT/30.
func _wave(p: Vector3) -> void:
	var o := lib.spawn_model("flashing", {"pos": p + Vector3(0, 0, -15), "scale": 0.5, "life": 15,
		"light": Color(1.5, 1.5, 1.5)})
	o["update"] = func(s: Dictionary) -> void:
		if s["scale"] <= 2.0:
			s["scale"] += 1.2
		else:
			s["scale"] += 0.1
			var b: float = s["life"] / 30.0
			s["light"] = Color(b, b, b)
		s["pos"] += Vector3(-1.2, 0, -1.8)


## MODEL_STONE1/2: debris thrown out of the quake pieces.
func _stone(p: Vector3) -> void:
	var yaw := Vector3(0, 0, rand_i(0, 359))
	var h := _rot(Vector3(0, -rand_f(6.4, 31.9), 0), yaw)
	var o := lib.spawn_model("Stone0%d" % rand_i(1, 2), {"pos": p, "life": rand_i(32, 47), "scale": rand_f(0.8, 1.1),
		"angle": Vector3(rand_i(0, 359), 0, yaw.z), "vel": Vector3(h.x, h.y, rand_i(8, 23))})
	o["update"] = func(s: Dictionary) -> void:
		s["vel"].z -= 3.0
		s["angle"].x += 15.0
		if s["pos"].z < 0.0:
			s["pos"].z = 0.0
			s["vel"] = Vector3(s["vel"].x * 0.5, s["vel"].y * 0.5, -s["vel"].z * 0.5)


## BITMAP_EXPLOTION particle: Explotion01 4x4 flipbook, Frame = (20-LT)/2, life 20.
func _explosion(p: Vector3, scale: float) -> void:
	var o := _sprite("Explotion01", {"pos": p, "scale": scale, "life": 20}, Vector4(0.005, 0.005, 0.24, 0.24))
	o["update"] = func(s: Dictionary) -> void:
		var f: int = (20 - int(s["life"])) / 2
		s["mats"][0].set_shader_parameter("cell", Vector4(f % 4 * 0.25 + 0.005, f / 4 * 0.25 + 0.005, 0.24, 0.24))


# =================================================================== 3. Death Stab
func cast_death_stab(_skill: Dictionary) -> void:
	_cast_shiny()
	_death_stab(false)


func _death_stab(combo: bool) -> void:
	var st := {"sword": Vector3.ZERO}
	lib.every_tick(func(i: int) -> bool:
		var at := i + 1                                   # AttackTime seen by AttackStage
		var wb := bone(int(ch.catalog["bones"]["right"]))
		if at <= 8:
			st["sword"] = wb + Vector3(0, -300, 0)        # m_vPosSword: weapon bone + 300 forward
		if at >= 2 and at <= 8:
			for k in _dn(3):
				var p := _origin() + Vector3(0, 0, 120) + Vector3(rand_i(-300, 299), rand_i(-300, 299), rand_i(-300, 299))
				p.y += 1400.0                              # 1400 units backward
				_wind_streak(p, st)
		if at >= 6 and at <= 12:
			for k in _dn(2):
				_spear_carrier(wb + Vector3(0, -(100 + (at - 8) * 10), 0), 12, 100.0, Color(0.1, 0.1, 1.0))
		if at == 10:                                      # 10 <= AttackTime: the target is marked m_byHurtByDeathstab = 35
			_hurt_by_deathstab()
		if combo and at == 12:
			_combo(_origin())
		return at < 12)


## m_byHurtByDeathstab (ZzzCharacter.cpp:2690, 4119-4143): for 35 ticks, with chance 1/2 per tick, one
## BITMAP_JOINT_THUNDER sub 7 bolt (LifeTime 1, Light (0.5,0.5,1), width 20) from every non-dummy bone of the
## victim to its parent, both ends jittered +-20. On a box stand-in (no skeleton) a 5-segment spine of TARGET_H.
func _hurt_by_deathstab() -> void:
	var st := {"n": 35}
	lib.every_tick(func(_i: int) -> bool:
		if lib.rng.randf() < FxLib.dense_p(0.5):
			for seg in _victim_bones():
				var a: Vector3 = seg[0] + Vector3(rand_i(-20, 19), rand_i(-20, 19), rand_i(-20, 19))
				var b: Vector3 = seg[1] + Vector3(rand_i(-20, 19), rand_i(-20, 19), rand_i(-20, 19))
				_thunder(a, b)
		st["n"] -= 1
		return st["n"] > 0)


## [child, parent] bone positions of the live target in this caster's MU frame.
func _victim_bones() -> Array:
	var out := []
	var t := target_now()
	var sk: Skeleton3D = null
	if target_node != null and is_instance_valid(target_node) and "skel" in target_node:
		sk = target_node.get("skel")
	if sk != null and sk.is_inside_tree() and lib.is_inside_tree():
		var to_lib := lib.global_transform.affine_inverse() * sk.global_transform
		for b in sk.get_bone_count():
			var par := sk.get_bone_parent(b)
			if par < 0:
				continue
			var p0 := to_lib * sk.get_bone_global_pose(b).origin
			var p1 := to_lib * sk.get_bone_global_pose(par).origin
			if p0.distance_to(p1) > 1.0:
				out.append([p0, p1])
		return out
	for k in 5:
		out.append([t + Vector3(0, 0, TARGET_H * k / 5.0), t + Vector3(0, 0, TARGET_H * (k + 1) / 5.0)])
	return out


## BITMAP_JOINT_THUNDER sub 7: one-tick zig-zag JointThunder01 bolt a -> b (MaxTails 3), width 20, additive.
func _thunder(a: Vector3, b: Vector3) -> void:
	var o := lib.spawn_batch_beam("JointThunder01", {"pos": a, "width": 20.0, "life": 2, "light": Color(0.5, 0.5, 1.0)})
	var mid := a.lerp(b, 0.5) + Vector3(rand_f(-1, 1), rand_f(-1, 1), rand_f(-1, 1)) * a.distance_to(b) * 0.25
	o["points"] = PackedVector3Array([a, mid, b])
	o["tex_len"] = maxf(a.distance_to(mid) + mid.distance_to(b), 1.0)


## MODEL_SPEARSKILL joint SubType 2: red NSkill streak converging from 14 m behind onto the sword point.
func _wind_streak(target: Vector3, st: Dictionary) -> void:
	var o := _ribbon("NSkill", {"pos": target, "life": 21, "width": 60.0, "light": Color(1, 0.3, 0.3)})
	var ph := rand_f(0, TAU)
	var step := func(s: Dictionary) -> void:
		var lt: int = s["life"] - 1
		s["width"] = lt * 3.0
		var f := clampf((lt - 10) / 10.0, 0.0, 1.0)
		var magic := target + Vector3(cos(ph + lt), sin(ph + lt), 0)   # GetMagicScrew (unit wobble)
		s["pos"] = (1.0 - f) * (st["sword"] as Vector3) + f * magic
		_push_tail(s, s["pos"], 5)
	o["update"] = step
	step.call(o)


## Invisible MODEL_SPEAR carrier (LifeTime 10) emitting one BITMAP_FLARE helix joint per tick.
func _spear_carrier(p: Vector3, sub: int, width: float, light: Color) -> void:
	var st := {"n": 10}
	lib.every_tick(func(_i: int) -> bool:
		_flare_helix(p, sub, width, light)
		st["n"] -= 1
		return st["n"] > 0)


## BITMAP_FLARE joint SubType 12 (Death Stab, blue, LT 70, 50 tails, 4/step, radius 26 sinking) or
## SubType 4 (Impale, white, LT 110, 200 tails, 2/step, radius (LT+40)*0.65). Sub-stepped until LT % 12 == 0.
func _flare_helix(p: Vector3, sub: int, width: float, light: Color) -> void:
	var lt0 := 70 if sub == 12 else 110
	var tails := 50 if sub == 12 else 200
	var spd := 4.0 if sub == 12 else 2.0
	var st := {"lt": lt0, "tgt": p, "ph": float(rand_i(0, 359))}
	var o := _ribbon("Flare", {"pos": p, "life": 1000, "width": width, "light": light})
	var step := func(s: Dictionary) -> void:
		while true:
			var lt: int = st["lt"]
			if lt <= 0:
				s["life"] = 0
				return
			var c: float = (st["ph"] + lt) * 0.1
			var v0: float
			var v1: float
			if sub == 12:
				v0 = -cos(c) * 26.0
				v1 = sin(c) * 26.0 - (90 - lt) * 0.3
			else:
				var r := maxf(lt + 40.0, 10.0) * 0.65
				v0 = -cos(c) * r
				v1 = sin(c) * r
			st["tgt"] += Vector3(0, -spd, 0)       # owner yaw 0: forward is -Y
			var t: Vector3 = st["tgt"]
			_push_tail(s, Vector3(t.x + v0, t.y, t.z + v1), tails)
			st["lt"] = lt - 1
			if st["lt"] % 12 == 0:
				break
	o["update"] = step
	step.call(o)


# =================================================================== 4. Impale
func cast_impale(_skill: Dictionary) -> void:
	_cast_shiny()
	lib.every_tick(func(i: int) -> bool:
		var at := i + 1
		var o := _origin()
		# AT 4: MODEL__SPEAR at the weapon bone -- an item model RenderEffects never draws (spec 4, AMBIG 3): nothing.
		if at == 8:
			for k in _dn(2):
				_spear_carrier(o + Vector3(0, -50, 110), 4, 50.0, Color(1, 1, 1))
		if at == 13 or at == 14:
			for k in _dn(3):
				var r := o + Vector3(0, -145, 110) + Vector3(rand_i(-30, 29), rand_i(-30, 29), rand_i(-30, 29))
				_riding_spear(r)
		return at < 14)


## MODEL_SPEARSKILL effect: Skill/RidingSpear01.bmd, scale 1.5, 5 units forward/tick, light 0.3 * LT * 0.05.
func _riding_spear(p: Vector3) -> void:
	var o := lib.spawn_model("RidingSpear01", {"pos": p, "scale": 1.5, "life": 20, "vel": Vector3(0, -5, 0),
		"light": Color(0.3, 0.3, 0.3)})
	o["update"] = func(s: Dictionary) -> void:
		var b: float = 0.3 * s["life"] * 0.05
		s["light"] = Color(b, b, b)


# =================================================================== 5. Combo
## The combo burst (MODEL_COMBO + 60 blue light rays) fires on the attacker when a skill combo lands; shown here
## on the hit of a Death Stab used as the combo finisher.
func cast_combo(_skill: Dictionary) -> void:
	_cast_shiny()
	_death_stab(true)


func _combo(pos: Vector3) -> void:
	var st := {"g": 0.1}
	var o := lib.spawn_model("combo", {"pos": pos + Vector3(0, 0, 50), "scale": 0.9, "life": 20})
	o["update"] = func(s: Dictionary) -> void:
		if s["life"] > 4:
			s["scale"] += st["g"]
			st["g"] += 0.1
		s["light"] = s["light"] * (1.0 / 1.4)
	for k in _dn(60):
		_light_ray(pos, rand_i(70, 109))


## BITMAP_LIGHT joint SubType 0: while LT > 16, 10 tails per tick along its heading; light fades /1.2 per tick.
func _light_ray(pos: Vector3, width: float) -> void:
	var a := Vector3(30 - rand_i(0, 39), 0, rand_i(0, 359))
	var v := _rot(Vector3(0, -rand_i(10, 19), 0), a)
	var o := _ribbon("flare01", {"pos": pos, "life": 20, "width": width, "light": Color(0.1, 0.5, 1.0)})
	var step := func(s: Dictionary) -> void:
		if s["life"] > 16:
			for k in 10:
				_push_tail(s, s["pos"], 30)
				s["pos"] += v
		s["light"] = s["light"] * (1.0 / 1.2)
	o["update"] = step
	step.call(o)


# =================================================================== 6. Greater Fortitude (Swell Life)
## AT_SKILL_SWELL_LIFE 48: PLAYER_SKILL_VITALITY (67 @0.34, half speed past frame 6, ZzzCharacter.cpp:2463). The buff
## aura (effect BITMAP_LIGHT sub 1) starts on receipt (WSclient.cpp:5047); the limit switch comes when AttackTime > 9
## (tick 9, ZzzCharacter.cpp:2855): 36 BITMAP_JOINT_SPIRIT sub 2 spokes + 2 BITMAP_MAGIC+1 sub 4 circles (:4215-4235).
const BUFF_TICKS := 150                 # how long the viewer keeps a persistent buff aura (6 s)
const UPPER_BONES := [25, 26, 27, 20, 34, 35, 36]   # g_byUpperBoneLocation (ZzzEffect.cpp:41)


func cast_greater_fortitude(_skill: Dictionary) -> void:
	_slow_action(67, 6.0)
	_life_aura()
	lib.after(8, _swell_life)


## PlaySpeed / 2 once the action passes `frame` (client SetAction speed tweak), while that action is still playing.
func _slow_action(id: int, frame: float) -> void:
	lib.every_tick(func(_i: int) -> bool:
		if ch.action_id != id:
			return false
		var f: float = ch.action_t * ch.action_kps
		if f > frame:
			ch.action_t -= FxLib.TICK * 0.5
		return f < float(ch.act(id).get("keys", 0)))


func _swell_life() -> void:
	var n := _dn(36)                       # client: 36 spokes, 10 deg apart
	var spokes: Array = []
	for i in n:
		var a := Vector3(-10, 0, i * 360.0 / n)
		var p := Vector3(0, 0, 100)
		var o := _ribbon("JointSpirit01", {"pos": p, "angle": a, "width": 60.0, "life": 21, "light": Color(0.5, 0.5, 0.5),
			"v": 50.0, "start": p})
		_push_tail(o, p, 3)
		spokes.append(o)
	for a in [0.0, 200.0]:                 # i % 20 == 0 -> spokes 0 and 20
		_magic_circle4(a)
	lib.every_tick(func(_i: int) -> bool:
		var alive := false
		for o in spokes:
			if o["life"] <= 0:
				continue
			alive = true
			var lt: int = o["life"]           # client LifeTime during Move (joints die below 0)
			o["pos"] += _rot(Vector3(0, -float(o["v"]), 0), o["angle"])
			var c := Color(1, 0.5, 0.1)
			if lt < 10:
				o["light"] = o["light"] * (1.0 / 1.2)
				c = o["light"]
			elif lt == 19:
				var s: Vector3 = o["start"]
				_flare_pillar(Vector3(s.x + rand_i(-100, 99), s.y + rand_i(-100, 99), s.z - 200))
			lib.spawn_sprite("flare01", {"pos": o["pos"], "scale": 4.0 + (20 - lt) / 5.0, "light": c, "life": 2,
				"rotation": rand_f(0, 360)})
			o["v"] = float(o["v"]) + 5.0
			_push_tail(o, o["pos"], 3)
		return alive)


## BITMAP_FLARE joint sub 2 (ZzzEffectJoint.cpp:1741, 5517): Flare, width 40, MaxTails 20, LifeTime 25..74; still until
## LifeTime 25, then shoots up (Direction z 35..54, +5 per tick).
func _flare_pillar(p: Vector3) -> void:
	var o := _ribbon("Flare", {"pos": p, "width": 40.0, "life": 25 + rand_i(0, 49) + 1, "dz": float(rand_i(35, 54))})
	_push_tail(o, p, 20)
	o["update"] = func(s: Dictionary) -> void:
		if s["life"] <= 25:
			s["dz"] = float(s["dz"]) + 5.0
			s["pos"].z += float(s["dz"])
		_push_tail(s, s["pos"], 20)


## BITMAP_MAGIC+1 sub 4: Magic_Ground2 decal, 2-4 tiles, LifeTime 40, colour (1, 0.5, 0.1) * (sin((60-LT)*0.05) + 0.5),
## fading over the last 5 ticks (ZzzEffect.cpp:9092-9180).
func _magic_circle4(angle: float) -> void:
	var g := lib.spawn_ground("Magic_Ground2", {"pos": Vector3(0, 0, 1), "scale": (rand_i(0, 49) + 50) / 100.0 * 4.0 * 100.0,
		"life": 40, "rotation": -angle, "light": Color(0, 0, 0)})
	g["update"] = func(o: Dictionary) -> void:
		var lt: int = int(o["life"]) + 1
		var lum := 1.0 - (5 - lt) * 0.2 if lt < 5 else sin((60 - lt) * 0.05) + 0.5
		o["light"] = Color(lum, lum * 0.5, lum * 0.1)
	g["update"].call(g)


## eBuff_Life (effect BITMAP_LIGHT sub 1, ZzzEffect.cpp:6160): every tick 2 BITMAP_LIGHT sub 4 particles on two upper
## bones -- flare01, scale 2 (-0.04..0.08/tick), (1, 0.5, 0.1) /1.35 per tick, rising (Gravity += 5.7..9.5 above the
## bone), LifeTime 10, sprite rotated by the bone index (ZzzEffectParticle.cpp:3216, 8086).
func _life_aura() -> void:
	lib.every_tick(func(t: int) -> bool:
		for pair in _dn(1):
			var idx := rand_i(0, 6)
			for b in [UPPER_BONES[idx], UPPER_BONES[6 - idx]]:
				var o := lib.spawn_sprite("flare01", {"pos": bone(b), "scale": 2.0, "life": 10, "light": Color(1, 0.5, 0.1),
					"rotation": float(b), "g": 0.0, "bone": b})
				o["update"] = func(s: Dictionary) -> void:
					s["g"] = float(s["g"]) + rand_i(60, 99) / 100.0 * 9.5
					s["scale"] = float(s["scale"]) - rand_i(400, 799) / 10000.0
					s["pos"] = bone(int(s["bone"])) + Vector3(0, 0, float(s["g"]))
					s["light"] = s["light"] * (1.0 / 1.35)
		return t < BUFF_TICKS)


# =================================================================== 7. Strike of Destruction
## AT_SKILL_STRIKE_OF_DESTRUCTION 232: PLAYER_SKILL_BLOW_OF_DESTRUCTION (176 @0.3), weapon blur (motion_blur_r) on frames
## 2-8. AttackStage forces the limit switch at once (ZzzCharacter.cpp:3015): MODEL_BLOW_OF_DESTRUCTION sub 0 100 ahead
## of the caster and sub 1 on the target tile (:4194-4203); both act from their LifeTime 24 (tick 16), the cracks and
## water splash land at LifeTime 23 (tick 17), the target freezes (eDeBuff_BlowOfDestruction -> MODEL_ICE).
## Quirks kept: the crack line covers ~55 % of the way (55-unit steps, len/100 + 1 pieces); the thrown stones are
## created with Scale 0 (invisible) and are omitted. Sub 1's absolute z = 150 (ground level on client maps) -> ground.
func cast_strike_of_destruction(_skill: Dictionary) -> void:
	_weapon_blur(7, 26)
	var yaw := target_yaw()
	var p0 := _rot(Vector3(-20, -100, 0), Vector3(0, 0, yaw))
	var tgt := target_now()
	var t1 := Vector3(tgt.x, tgt.y, 0)
	var st := {"lt": 40, "l0": 1.2, "l1": 1.2, "d0": {}, "d1": {}}
	lib.every_tick(func(_i: int) -> bool:
		var lt: int = st["lt"]
		if lt <= 24:
			if lt == 24:
				st["d0"] = lib.spawn_ground("flareBlue", {"pos": p0 + Vector3(0, 0, 1), "scale": 400.0, "life": 25,
					"rotation": -yaw})
				st["d1"] = lib.spawn_ground("flareBlue", {"pos": t1 + Vector3(0, 0, 1), "scale": 600.0, "life": 25,
					"rotation": -yaw})
			if lt == 23:
				_blow_hit0(p0, t1, yaw)
				_blow_hit1(t1, yaw)
			if lt >= 15:
				for k in _dn(15):
					var q := t1 + Vector3(rand_i(-150, 149), rand_i(-150, 149), rand_i(-150, 149))
					_waterfall(q)
					if lib.rng.randf() < FxLib.dense_p(0.5):
						_smoke55(q)
			st["l0"] = float(st["l0"]) / 1.05
			st["l1"] = float(st["l1"]) / 1.05
			var l0: float = st["l0"]
			var l1: float = st["l1"]
			st["d0"]["light"] = Color(l0, l0, l0)
			st["d1"]["light"] = Color(l1, l1, l1)
			lib.spawn_sprite("SwordEff_mono", {"pos": p0 + Vector3(0, 0, 65), "scale": 3.0 + rand_i(0, 9) * 0.011,
				"light": Color(0.5, 0.5, 1.0), "life": 2})
			lib.spawn_sprite("flare01", {"pos": t1 + Vector3(0, 0, 100), "scale": 5.0, "light": Color(l1 * 0.5, l1 * 0.5, l1),
				"life": 2})
		st["lt"] = lt - 1
		return st["lt"] > 0)


## LifeTime 23 at the caster: 2 MODEL_NIGHTWATER_01, MODEL_KNIGHT_PLANCRACK_A (1.2) and the PLANCRACK_B line.
func _blow_hit0(p0: Vector3, t1: Vector3, yaw: float) -> void:
	var lt := Color(0.3, 0.3, 1.0)
	for k in 2:
		_fading_model("nightwater01", p0, Vector3(0, 0, rand_i(0, 359)), 0.9, lt, 25)
	_fading_model("knight_plancrack_a", p0 + Vector3(0, 0, 10), Vector3(0, 0, rand_i(0, 359)), 1.2 + rand_i(0, 9) * 0.05, lt, 25, true)
	var d := t1 - p0
	d.z = 0.0
	var n := int(d.length() / 100.0) + 1
	var dir := d.normalized() if d.length() > 0.01 else _rot(Vector3(0, -1, 0), Vector3(0, 0, yaw))
	for i in n:
		var a := yaw + (rand_i(10, 29) if i % 2 == 0 else -rand_i(10, 29)) + 90.0
		_fading_model("knight_plancrack_b", p0 + dir * 55.0 * i + Vector3(0, 0, 15), Vector3(0, 0, a), 1.0, lt, 25, true)


## LifeTime 23 on the target: NIGHTWATER_01 x2 (scale 2.0 and 1.0) and MODEL_RAKLION_BOSS_CRACKEFFECT (crack grand, 1.2).
func _blow_hit1(t1: Vector3, _yaw: float) -> void:
	var lt := Color(0.3, 0.3, 1.0)
	_fading_model("nightwater01", t1, Vector3(0, 0, rand_i(0, 359)), 2.0, lt, 25)
	_fading_model("nightwater01", t1, Vector3(0, 0, rand_i(0, 359)), 1.0, lt, 25)
	var cr := _fading_model("knight_plancrack_grand", t1 + Vector3(0, 0, 30), Vector3(0, 0, rand_i(0, 359)), 1.2, lt, 40)
	cr["fade"] = 0.03
	_ice_lock(t1)


## Additive effect model, BodyLight = Light * Alpha with Alpha -0.04 per tick (NIGHTWATER / PLANCRACK move handlers);
## `scroll`: BlendMesh 1 V scroll -WorldTime % 2000 * 0.0001 (PLANCRACK render).
func _fading_model(stem: String, p: Vector3, a: Vector3, sc: float, light: Color, life: int, scroll := false) -> Dictionary:
	var o := lib.spawn_model(stem, {"pos": p, "angle": a, "scale": sc, "life": life, "light": light, "fade": 0.04,
		"base": light})
	o["update"] = func(s: Dictionary) -> void:
		s["alpha"] = maxf(float(s["alpha"]) - float(s["fade"]), 0.0)
		if scroll:
			s["uv_off"] = Vector2(0, -fmod(float(s["age"]) * 40.0, 2000.0) * 0.0001)
	return o


## BITMAP_WATERFALL_5 / _3 particle sub 8: rises then falls (Velocity z 1..3 / 5..9, -0.6 per tick), grows 0.05/tick,
## Light (0.5, 0.5, 1) /1.1 per tick, LifeTime 30.
func _waterfall(q: Vector3) -> void:
	var five := rand_i(0, 1) == 0
	var sc := (rand_i(5, 9) * 0.05 + 1.6 + rand_i(0, 9) * 0.1) if five else rand_i(10, 19) * 0.05
	var o := lib.spawn_sprite("WATERFALL5" if five else "WATERFALL3", {"pos": q, "scale": sc, "life": 30,
		"light": Color(0.5, 0.5, 1.0), "vz": float(rand_i(1, 3) if five else rand_i(5, 9)), "rotation": rand_f(0, 360)})
	o["update"] = func(s: Dictionary) -> void:
		s["pos"].z += float(s["vz"])
		s["vz"] = float(s["vz"]) - 0.6
		s["scale"] = float(s["scale"]) + 0.05
		s["light"] = s["light"] * (1.0 / 1.1)


## BITMAP_SMOKE particle sub 55: smoke01, LifeTime 30, rises (Gravity +0.1 per tick), grows 0.05/tick, /1.08 per tick.
func _smoke55(q: Vector3) -> void:
	var o := lib.spawn_sprite("smoke01", {"pos": q, "scale": 1.0 + rand_i(48, 79) * 0.01, "life": 30, "g": 0.0,
		"rotation": rand_f(0, 360)})
	o["update"] = func(s: Dictionary) -> void:
		s["g"] = float(s["g"]) + 0.1
		s["pos"].z += float(s["g"])
		s["scale"] = float(s["scale"]) + 0.05
		s["light"] = s["light"] * (1.0 / 1.08)


## eDeBuff_BlowOfDestruction -> MODEL_ICE sub 0 on the target (ZzzEffect.cpp:1727, 6803): Ice01 scale 0.8, spikes grow
## over 5 keys (Velocity 1), then Alpha -0.05 per tick with 1/2 smoke per tick (as fx_monsters cast_ice).
func _ice_lock(t: Vector3) -> void:
	var ice := lib.spawn_model("Ice01_k5", {"pos": t + Vector3(0, 0, -120), "angle": Vector3(0, 0, target_yaw()),
		"scale": 0.8, "life": 26})
	ice["update"] = func(o: Dictionary) -> void:
		var a: int = o["age"]
		if a <= 5:
			o["pos"].z = t.z - 120.0 + 24.0 * a
		else:
			var l := maxf(1.0 - (a - 5) * 0.05, 0.0)
			o["light"] = Color(l, l, l)
	lib.every_tick(func(i: int) -> bool:
		if i > 5 and lib.rng.randf() < FxLib.dense_p(0.5):
			var sm := lib.spawn_sprite("smoke01", {"pos": t + Vector3(rand_i(-32, 31), rand_i(-32, 31), rand_i(32, 159)),
				"scale": rand_i(48, 79) / 100.0, "life": 16, "vel": Vector3(0, 0, 1)})
			sm["update"] = func(s: Dictionary) -> void:
				var l: float = s["life"] / 16.0
				s["light"] = Color(l, l, l)
		return i < 26)


## CreateWeaponBlur BlurType 1 / BITMAP_BLUR+2 (motion_blur_r): bone point (0,-20,0) .. (0,-120,0) of the weapon link
## bone, sampled from tick a to tick b; 4 samples kept and subdivided, U = seg / N, faded toward the tail.
const BLUR_SHADER := """
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled;
uniform sampler2D tex : source_color, filter_linear, repeat_enable;
uniform vec3 color = vec3(1.0);
void fragment() {
	ALPHA = 0.0;
	ALBEDO = texture(tex, UV).rgb * color * COLOR.rgb;
}
"""
static var _blur_sh: Shader


func _weapon_blur(a: int, b: int) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = ImmediateMesh.new()
	mi.extra_cull_margin = 4000.0
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var m := ShaderMaterial.new()
	m.shader = _blur_shader()
	m.set_shader_parameter("tex", lib.texture("motion_blur_r"))
	m.render_priority = 4
	mi.material_override = m
	var wb := int(ch.catalog["bones"]["right"])
	var o := _node_obj(mi, {"life": b + 6, "samples": []})
	o["update"] = func(d: Dictionary) -> void:
		var s: Array = d["samples"]
		if d["age"] >= a and d["age"] <= b:
			s.push_front([bone_point(wb, Vector3(0, -20, 0)), bone_point(wb, Vector3(0, -120, 0))])
		elif not s.is_empty():
			s.pop_back()
		while s.size() > 4:
			s.pop_back()
		var im: ImmediateMesh = mi.mesh
		im.clear_surfaces()
		if s.size() < 2:
			return
		var pts: Array = []
		for i in s.size() - 1:
			for k in 4:
				pts.append([s[i][0].lerp(s[i + 1][0], k / 4.0), s[i][1].lerp(s[i + 1][1], k / 4.0)])
		pts.append(s[s.size() - 1])
		var nn := pts.size() - 1
		im.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
		for j in pts.size():
			var c := float(nn - j) / nn
			im.surface_set_color(Color(c, c, c))
			im.surface_set_uv(Vector2(float(j) / nn, 1))
			im.surface_add_vertex(pts[j][0])
			im.surface_set_color(Color(c, c, c))
			im.surface_set_uv(Vector2(float(j) / nn, 0))
			im.surface_add_vertex(pts[j][1])
		im.surface_end()
