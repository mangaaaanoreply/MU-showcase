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


## Sprite with the texture's aspect ratio and an optional flipbook cell.
func _sprite(tex: String, o: Dictionary, cell := Vector4(0, 0, 1, 1)) -> Dictionary:
	if _sprite_sh == null:
		_sprite_sh = Shader.new()
		_sprite_sh.code = MuGamma.patch(SPRITE_SHADER.replace("void fragment() {", "void fragment() {\n\tALPHA = 0.0;"))
	o = lib.spawn_sprite(tex, o)
	var t := lib.texture(tex)
	var m := ShaderMaterial.new()
	m.shader = _sprite_sh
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
	return lib.spawn_beam(tex, o)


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
	if _ghost_sh == null:
		_ghost_sh = Shader.new()
		_ghost_sh.code = MuGamma.patch(GHOST_SHADER)
	for mi in ch.item_copy("right"):
		if alpha < 0.999:
			var m: Material = mi.material_override
			if m is ShaderMaterial and (m as ShaderMaterial).shader.code.contains("albedo_tex"):
				var g := ShaderMaterial.new()
				g.shader = _ghost_sh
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
			_smoke(gp)
			for j in 4:
				var a: Vector3 = Vector3(rand_i(0, 59) + 60 - 90, 0, rand_i(0, 29) + 90) + w["angle"]
				var sp := gp + Vector3(rand_i(-10, 9), rand_i(-10, 9), 0)
				_joint_spark(sp, a)
				if rand_i(0, 3) == 0:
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
				if p[1] > 0 and rand_i(0, p[1] - 1) == 0:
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
	for j in 8:
		var a: Vector3 = Vector3(rand_i(0, 59) - 60, 0, rand_i(0, 29) + 90) + st["angle"]
		var p := start + Vector3(rand_i(-10, 9), rand_i(-10, 9), 0)
		_joint_spark(p, a)
		if rand_i(0, 7) == 0:
			_spark(p)
	_wave(start)
	start.z -= 27.0
	st["start"] = start
	pieces.append([_quake(3, start, Vector3.ZERO, 1.5), 0])
	pieces.append([_quake(1, start, Vector3.ZERO, 1.5), 0])
	pieces.append([_quake(2, start, Vector3.ZERO, 1.5), 10])
	for i in 5:
		var p := start + _rot(Vector3(0, rand_i(100, 249), 0), Vector3(0, 0, st["sub"] + i * 72.0))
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
			for k in 3:
				var p := _origin() + Vector3(0, 0, 120) + Vector3(rand_i(-300, 299), rand_i(-300, 299), rand_i(-300, 299))
				p.y += 1400.0                              # 1400 units backward
				_wind_streak(p, st)
		if at >= 6 and at <= 12:
			for k in 2:
				_spear_carrier(wb + Vector3(0, -(100 + (at - 8) * 10), 0), 12, 100.0, Color(0.1, 0.1, 1.0))
		if combo and at == 12:
			_combo(_origin())
		return at < 12)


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
			for k in 2:
				_spear_carrier(o + Vector3(0, -50, 110), 4, 50.0, Color(1, 1, 1))
		if at == 13 or at == 14:
			for k in 3:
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
	for k in 60:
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
