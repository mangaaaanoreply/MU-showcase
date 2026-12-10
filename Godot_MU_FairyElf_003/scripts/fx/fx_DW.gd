## Dark Wizard skill effects, following _analysis/fx_specs/DW.md (MuMain source). MU space, 25 Hz ticks.
## Target skills land on target_now() (FxClass: TARGET, default 500 units in front, or the live target_node);
## Lightning and Soul Seeker re-read it every tick. Extra primitives live here:
## custom sprite shader (atlas cells, non-square quads, subtract), subtractive ribbon shader, lit opaque
## model shader and a subtract model shader. They replace the material of objects made by FxLib.
## Nova cast chain: action 72 (HELL_BEGIN, looped) for CHARGE_TICKS while the charge count rises 0 -> 5,
## then action 73 (HELL_START); the release fires 14 ticks later (attack clock, spec 4.1).
extends FxClass

const TERRAIN := 0.8          # stand-in for the terrain light that MU adds to effect-model BodyLight (spec 2, 9.9)
const CLOCK := 13             # lib.after(13) fires on tick 14 = AttackTime 15 for the HAND1/2 casts
const CHARGE_TICKS := 37      # ~1.5 s Nova charge
const NOVA_COUNT := 5
const SPARK_VIS := 2.5        # Spark02 is 4x4 px; enlarged so the sparks are visible (spec 9.10)

static var _sh := {}

const _SPR := """shader_type spatial;
render_mode unshaded, %s, depth_draw_never, cull_disabled, shadows_disabled;
uniform sampler2D tex : source_color, filter_linear, repeat_disable;
uniform vec3 color = vec3(1.0);
uniform float size_m = 0.64;
uniform float rotation = 0.0;
uniform vec4 uv_rect = vec4(0.0, 0.0, 1.0, 1.0);
uniform vec2 quad = vec2(1.0);
uniform vec2 uv_offset = vec2(0.0);
void vertex() {
	vec4 c = MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0);
	float cs = cos(rotation), sn = sin(rotation);
	vec2 q = mat2(vec2(cs, sn), vec2(-sn, cs)) * (VERTEX.xy * quad * size_m);
	POSITION = PROJECTION_MATRIX * (c + vec4(q, 0.0, 0.0));
}
void fragment() {
	vec3 t = texture(tex, uv_rect.xy + UV * uv_rect.zw).rgb * clamp(color, 0.0, 1.0);
	ALBEDO = %s;
}
"""
const _MDL := """shader_type spatial;
render_mode unshaded, %s, depth_draw_never, cull_disabled, shadows_disabled;
uniform sampler2D tex : source_color, filter_linear, repeat_enable;
uniform vec3 color = vec3(1.0);
uniform vec2 uv_offset = vec2(0.0);
uniform bool additive = true;
void fragment() {
	vec3 t = texture(tex, %s + uv_offset).rgb * clamp(color, 0.0, 1.0);
	ALBEDO = %s;
}
"""
const _LIT := """shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;
uniform sampler2D tex : source_color, filter_linear, repeat_enable;
uniform vec3 color = vec3(1.0);
uniform vec2 uv_offset = vec2(0.0);
uniform bool additive = false;
void fragment() {
	float l = 0.45 + 0.55 * max(dot(NORMAL, normalize(vec3(0.3, 0.8, 0.5))), 0.0);
	ALBEDO = texture(tex, UV + uv_offset).rgb * clamp(color, 0.0, 1.0) * l;
}
"""


# ================================================================== primitives
func _shader(kind: String) -> Shader:
	if not _sh.has(kind):
		var s := Shader.new()
		match kind:
			"spr_add": s.code = _SPR % ["blend_premul_alpha", "t"]
			"spr_sub": s.code = _SPR % ["blend_mul", "vec3(1.0) - t"]
			"beam_add": s.code = _MDL % ["blend_premul_alpha", "UV", "t"]
			"beam_sub": s.code = _MDL % ["blend_mul", "UV", "vec3(1.0) - t"]
			"mdl_sub": s.code = _MDL % ["blend_mul", "UV", "vec3(1.0) - t"]
			"lit": s.code = _LIT
		if "blend_premul_alpha" in s.code:   # additive light on a transparent window: add colour, keep alpha
			s.code = s.code.replace("void fragment() {", "void fragment() {\n\tALPHA = 0.0;")
		s.code = MuGamma.patch(s.code)
		_sh[kind] = s
	return _sh[kind]


## Replace the FxLib materials of `o` with one of our shaders (texture kept).
func _swap(o: Dictionary, kind: String, params := {}) -> Dictionary:
	var sh := _shader(kind)
	var mats := []
	var nodes: Array = [o["node"]] if o["node"] is MeshInstance3D else o["node"].get_children()
	for mi in nodes:
		var old: ShaderMaterial = mi.material_override
		var m := ShaderMaterial.new()
		m.shader = sh
		m.set_shader_parameter("tex", old.get_shader_parameter("tex"))
		m.render_priority = old.render_priority
		for k in params:
			m.set_shader_parameter(k, params[k])
		mi.material_override = m
		mats.append(m)
	o["mats"] = mats
	lib._apply(o)
	return o


func _sprite(tex: String, o: Dictionary, quad := Vector2.ONE, sub := false) -> Dictionary:
	return _swap(lib.spawn_sprite(tex, o), "spr_sub" if sub else "spr_add", {"quad": quad})


func _beam(tex: String, o: Dictionary, sub := false) -> Dictionary:
	return _swap(lib.spawn_beam(tex, o), "beam_sub" if sub else "beam_add")


func _model(name: String, o: Dictionary, kind := "add") -> Dictionary:
	var m := lib.spawn_model(name, o)
	return m if kind == "add" else _swap(m, kind)


func _cell(o: Dictionary, r: Rect2) -> void:
	for m in o["mats"]:
		m.set_shader_parameter("uv_rect", Vector4(r.position.x, r.position.y, r.size.x, r.size.y))


func _strip_frame(o: Dictionary, f: int) -> void:          # BITMAP_FIRE 4-frame horizontal strip
	_cell(o, Rect2((f % 4) * 0.25, 0, 0.25, 1))


func _grey(v: float) -> Color:
	v = clampf(v, 0.0, 1.0)
	return Color(v, v, v)


func _cl(c: Color) -> Color:
	return Color(clampf(c.r, 0, 1), clampf(c.g, 0, 1), clampf(c.b, 0, 1))


## Effect-model colour: clamp((terrain + o->Light) * BlendMeshLight).
func _body(light: Color, bml: float, terrain := TERRAIN) -> Color:
	return _cl(Color(terrain + light.r, terrain + light.g, terrain + light.b) * bml)


func _rot(a: Vector3, v: Vector3) -> Vector3:
	return FxLib.angle_basis(a) * v


## MoveHumming: turn yaw (a.z) and pitch (a.x) toward `tgt` by at most `maxd` degrees.
func _humming(a: Vector3, pos: Vector3, tgt: Vector3, maxd: float) -> Vector3:
	var d := tgt - pos
	var yaw := rad_to_deg(atan2(d.x, -d.y))
	var pitch := rad_to_deg(-atan2(d.z, Vector2(d.x, d.y).length()))
	a.z += clampf(wrapf(yaw - a.z, -180.0, 180.0), -maxd, maxd)
	a.x += clampf(wrapf(pitch - a.x, -180.0, 180.0), -maxd, maxd)
	return a


## A sprite that follows `owner` each tick (MU re-creates one-tick sprites; we keep one and re-pose it).
## fn(s, owner) may restyle it every tick.
func _follow(tex: String, owner: Dictionary, o: Dictionary, fn := Callable(), quad := Vector2.ONE, sub := false) -> Dictionary:
	o["life"] = 100000
	o["pos"] = owner["pos"]
	o["update"] = func(s):
		if owner["life"] <= 0 and not owner.get("keep_followers", false):
			s["life"] = 0
			return
		s["pos"] = owner["pos"]
		if fn.is_valid():
			fn.call(s, owner)
	return _sprite(tex, o, quad, sub)


## Ribbon made of the owner's last `tails` positions (CreateJoint FollowTail).
func _tail_beam(tex: String, owner: Dictionary, width: float, tails: int, sub := false, light := Color(1, 1, 1), skip_first := false) -> Dictionary:
	var hist: Array = [owner["pos"]]
	var o := {"life": 100000, "width": width, "light": light, "points": PackedVector3Array()}
	o["update"] = func(b):
		if owner["life"] <= 0 and not owner.get("keep_followers", false):
			b["life"] = 0
			return
		if not owner.get("frozen", false):
			hist.push_front(owner["pos"])
			if hist.size() > tails:
				hist.pop_back()
		var pts := PackedVector3Array(hist.slice(1 if skip_first and hist.size() > 2 else 0))
		b["points"] = pts
		var length := 0.0
		for i in pts.size() - 1:
			length += pts[i].distance_to(pts[i + 1])
		b["tex_len"] = maxf(1.0, length)
		if owner.has("light"):
			b["light"] = _cl(owner["light"]) if not owner.has("beam_light") else owner["beam_light"]
	return _beam(tex, o, sub)


# ================================================================== shared particles / effects
## CreateBomb: 20 BITMAP_SPARK sub 2 + BITMAP_EXPLOTION (light 0.7) at pos + 80 z.
func _bomb(pos: Vector3) -> void:
	pos.z += 80
	for i in 20:
		var a := Vector3(rand_i(150, 209), 0, rand_i(0, 359))
		var sp := {"pos": pos, "scale": rand_i(4, 7) * 0.2 * SPARK_VIS, "life": rand_i(24, 39), "grav": float(rand_i(6, 21)),
			"vel": _rot(a, Vector3(0, rand_i(20, 39) * 0.3, 0))}
		sp["update"] = func(o):
			o["light"] = _grey(o["life"] / 16.0)
			o["pos"].z += o["grav"]
			o["grav"] -= 2.0
			if o["pos"].z < 0.0:
				o["pos"].z = 0.0
				o["grav"] = -o["grav"] * 0.6
				o["life"] -= 4
		_sprite("Spark02", sp)
	_explosion(pos, Color(0.7, 0.7, 0.7))


## BITMAP_EXPLOTION: 256-unit 4x4 atlas, frame (20-LT)/2.
func _explosion(pos: Vector3, light: Color, scale := 1.0) -> void:
	var o := _sprite("Explotion01", {"pos": pos, "life": 20, "light": light, "scale": scale})
	var upd := func(e):
		var f := clampi(int((20 - e["life"]) / 2), 0, 15)
		_cell(e, Rect2((f % 4) * 0.25 + 0.005, (f / 4) * 0.25 + 0.005, 0.24, 0.24))
	o["update"] = upd
	upd.call(o)


## BITMAP_FIRE family (Fire01 / Fire03 4-frame strip). mode "shrink" = sub 0/5/7 (Scale -= 0.04),
## "grow" = default branch of the stone trail (Scale += Gravity, Velocity *= 0.98).
func _fire(tex: String, pos: Vector3, vel_world: Vector3, light: Color, scale: float, life: int, mode := "shrink", spin := 0.0) -> void:
	var o := {"pos": pos, "vel": vel_world, "light": _cl(light), "scale": scale, "life": life, "grav": 0.0, "rotation": rand_f(0, 360)}
	var upd := func(p):
		p["grav"] += 0.004
		if mode == "shrink":
			p["scale"] = maxf(0.0, p["scale"] - 0.04)
		else:
			p["scale"] += p["grav"]
			p["vel"] *= 0.98
		p["pos"].z += p["grav"] * 10.0
		p["rotation"] += spin
		_strip_frame(p, clampi(int((23 - p["life"]) / 6), 0, 3))
	o["update"] = upd
	upd.call(_sprite(tex, o, Vector2(0.25, 0.25)))


## BITMAP_SMOKE sub 0: 31-51 unit puff rising.
func _smoke0(pos: Vector3) -> void:
	_sprite("smoke01", {"pos": pos, "life": 16, "scale": rand_i(48, 79) * 0.01, "grav": 0.0, "rotation": rand_f(0, 360),
		"update": func(o):
			o["light"] = _grey(o["life"] / 8.0)
			o["grav"] += 0.2
			o["pos"].z += o["grav"]
			o["scale"] += 0.05})


## BITMAP_SMOKE sub 11: coloured impact cloud.
func _smoke11(pos: Vector3, base: Color, scale: float) -> void:
	pos += Vector3(rand_i(-32, 31), rand_i(-32, 31), rand_i(32, 95))
	var a := Vector3(rand_i(-45, 44), 0, rand_i(0, 359))
	_sprite("smoke01", {"pos": pos, "life": 50, "scale": scale, "rotation": rand_f(0, 360), "light": base,
		"vel": _rot(a, Vector3(0, -rand_i(40, 47), 0)),
		"update": func(o):
			o["light"] = _cl(base * (o["life"] / 50.0))
			o["vel"] *= 0.4
			o["scale"] += 0.05
			o["pos"].z -= 1.0})


## BITMAP_ENERGY (Thunder01): sub 0 = hand flash (life 2), sub 1 = ice spark.
func _energy(pos: Vector3, sub: int, scale_arg := 1.0) -> void:
	var o := {"pos": pos, "rotation": rand_f(0, 360), "scale": scale_arg * rand_i(6, 13) * 0.1, "life": 2 if sub == 0 else 10,
		"light": _grey(1.0 if sub == 0 else 0.5)}
	o["update"] = func(p):
		p["rotation"] += 20.0
		if sub == 1:
			p["light"] = _grey(p["life"] / 15.0)
			p["scale"] += 0.1
	_sprite("Thunder01", o)


## MODEL_STONE1/2 (or MODEL_ICE_SMALL with model "Ice02"), Move_MODEL_ICE_SMALL. sub 1 = rising debris.
func _stone(pos: Vector3, sub: int, light := Color(1, 1, 1), model := "") -> void:
	if model == "":
		model = "Stone01" if rand_i(0, 1) == 0 else "Stone02"
	var a := Vector3(0, 0, rand_i(0, 359))
	var dir := Vector3.ZERO if sub == 1 else _rot(a, Vector3(0, rand_i(64, 319) * 0.1, 0))
	var o := {"pos": pos, "angle": a, "scale": rand_i(8, 11) * 0.1, "life": rand_i(32, 47), "grav": float(rand_i(8, 23)),
		"dir": dir, "light": _cl(Color(TERRAIN, TERRAIN, TERRAIN) + light)}
	o["update"] = func(s):
		if sub == 0:
			s["pos"] += s["dir"] * 2.0            # Direction + rotate(Direction) tail: moved twice (spec 9.6)
			s["dir"] *= 0.9
		s["pos"].z += s["grav"]
		if sub == 0:
			s["grav"] -= 3.0
			if s["pos"].z < 0.0:
				s["pos"].z = 0.0
				s["grav"] = -s["grav"] * 0.5
				s["life"] -= 4
				s["angle"].x -= s["scale"] * 128.0
			else:
				s["angle"].x -= s["scale"] * 32.0
			if rand_i(0, 9) == 0:
				if model == "Ice02":
					_smoke0(s["pos"])
				else:
					var st := rand_i(1, 3)    # sub 2/3 have no create case: life 2, scale 1 (spec 9.7)
					_fire("Fire01", s["pos"], Vector3.ZERO, Color(1, 1, 1), rand_i(10, 13) * 0.01 if st == 1 else 1.0,
						24 if st == 1 else 2, "grow")
		else:
			s["grav"] += 0.5
	_model(model, o, "lit")


## MODEL_FIRE sub 0: meteor rock falling from +400 with (-17.1, 0, -47) per tick. on_hit(pos) adds extras.
func _meteor(tgt: Vector3, on_hit := Callable()) -> void:
	var pos := tgt + Vector3(130 + rand_i(0, 31), 0, 400)
	var ang := Vector3(0, 20, 0)
	var o := {"pos": pos, "angle": ang, "scale": rand_i(10, 17) * 0.1, "life": 40, "vel": _rot(ang, Vector3(0, 0, -50))}
	var rock := _model("Fire01", o.merged({"meshes": [0], "light": _body(Color(0, 0, 0), 1.0)}), "lit")
	var glow := _model("Fire01", o.merged({"meshes": [1]}))
	glow["update"] = func(g):
		g["pos"] = rock["pos"]
		g["light"] = _body(Color(0, 0, 0), rand_i(4, 7) * 0.1)
		if rock["life"] <= 0:
			g["life"] = 0
	rock["update"] = func(r):
		if r["pos"].z < 0.0:
			r["pos"].z = 0.0
			for i in 6:
				_stone(r["pos"], 0)
			_explosion(r["pos"] + Vector3(0, 0, 80), Color(1, 1, 1))
			if on_hit.is_valid():
				on_hit.call(r["pos"])
			r["life"] = 0
			return
		# BITMAP_FIRE sub 5 trail; caster Light is (0,0,0) in source (invisible) -> drawn white (spec ambiguity)
		_fire("Fire01", r["pos"], _rot(ang, Vector3(0, -rand_i(32, 47) * 0.1, 0)), Color(1, 1, 1), rand_i(128, 191) * 0.01, 24, "shrink", 5.0)


# ================================================================== INFERNO (spec 3)
func cast_inferno(_s: Dictionary) -> void:
	lib.after(7, func():       # key 5 of action 153 at PlaySpeed 0.6 = tick 8.3
		var ring := _model("Inferno01", {"scale": 0.9, "life": 15})
		ring["update"] = func(o): o["light"] = _body(Color(0.8, 0.8, 0.8), o["life"] / 20.0)
		ring["light"] = _body(Color(0.8, 0.8, 0.8), 0.75)
		for j in 8:
			var p := _rot(Vector3(0, 0, j * 45), Vector3(0, -220, 0))
			_bomb(p)
			_stone(p, 1)
			_stone(p, 0))


# ================================================================== NOVA (spec 4)
var _nova_count := 0

func cast_nova(_s: Dictionary) -> void:
	_nova_count = 0
	ch.play(72, true)
	var release_at := CHARGE_TICKS
	var end_fx := CHARGE_TICKS + int(ceil(7 / 0.3))   # charge FX keep running during HELL_START (spec 9.2)
	lib.every_tick(func(t: int) -> bool:
		if t < release_at:
			_nova_count = mini(NOVA_COUNT, t * (NOVA_COUNT + 1) / release_at)
		elif t == release_at:
			_nova_count = NOVA_COUNT
			ch.play(73, false)
			lib.after(13, _nova_release)
		_nova_charge_tick()
		return t < end_fx)


func _nova_charge_tick() -> void:
	var n := _nova_count
	var S := 1.3 + 0.08 * n
	for i in range(0, 40, 2):
		if i >= ch.skel.get_bone_count():
			break
		var bp := bone_point(i, Vector3(-15, 0, 0))
		for k in n + 1:
			var o := {"pos": bp, "light": Color(0.3, 0.3, 1.0), "scale": rand_i(50, 99) / 100.0 * S, "life": rand_i(10, 19)}
			o["update"] = func(p):
				p["pos"] += Vector3(rand_i(-1000, 1000) * 0.0002, rand_i(-1000, 1000) * 0.0002, 2.5)
				p["scale"] *= 0.95
				p["light"] *= 0.95
				if p["scale"] <= 0.1:
					p["life"] = 0
			_sprite("flare01", o)
	for k in 3:       # CreateForce: 3 BITMAP_JOINT_HEALING sub 8 streaks homing on the chest
		var a := Vector3(rand_i(0, 89), 0, rand_i(0, 359))
		var start := -_rot(a, Vector3(0, -500, 0)) + Vector3(0, 0, 120)
		var j := _holder({"pos": start, "angle": a, "life": 17, "speed": 0.0,
			"light": Color(0.5, 0.5, rand_i(0, 127) / 255.0 + 0.5)})
		j["update"] = func(o):
			o["speed"] += 4.0
			if o["life"] > 10:
				o["angle"] = _humming(o["angle"], o["pos"], Vector3(0, 0, 100), 10.0)
			if o["life"] < 6:
				o["light"] = o["light"] / 1.8
			o["pos"] += FxLib.forward(o["angle"], o["speed"])
		_follow("flare01", j, {"scale": 1.0}, func(s, w): s["light"] = _cl(w["light"]))
		_tail_beam("JointEnergy01", j, 10.0, 3)


func _nova_release() -> void:
	var count := _nova_count
	lib.every_tick(func(t: int) -> bool:   # MODEL_CIRCLE sub 1 emitter (hidden mesh)
		var lt := 45 - t
		if lt > 44 - count:
			for i in 36:
				_nova_ray(Vector3(-10, 0, i * (10 + rand_i(0, 9))), 6)
		if lt == 45 - count:
			for i in 36:
				_nova_ray(Vector3(-10, 0, i * 10), 7)
		return lt > 44 - count)


## BITMAP_JOINT_SPIRIT sub 6 (V 50, ribbon for 1 in 5) / sub 7 (V 10, sprites only).
func _nova_ray(a: Vector3, sub: int) -> void:
	var j := {"pos": Vector3(0, 0, 100), "angle": a, "life": 20, "speed": 50.0 if sub == 6 else 10.0,
		"light": Color(0.3, 0.3, 1.0)}
	j = _holder(j)
	j["update"] = func(o):
		o["pos"] += FxLib.forward(o["angle"], o["speed"])
		if o["life"] < 10:
			o["light"] = o["light"] / 1.2
		o["speed"] += 5.0
	_follow("flare01", j, {"scale": 4.0, "light": j["light"]}, func(s, w):
		s["scale"] = 4.0 + (20 - w["life"]) / 5.0
		s["rotation"] = rand_f(0, 360)
		s["light"] = _cl(w["light"]))
	if sub == 6 and rand_i(0, 4) == 0:
		_tail_beam("JointSpirit01", j, 60.0, 5)


## Invisible tick-driven object (a CreateJoint / hidden effect) that other primitives follow.
func _holder(o: Dictionary) -> Dictionary:
	var n := Node3D.new()
	lib.add_child(n)
	var d := {"pos": Vector3.ZERO, "angle": Vector3.ZERO, "scale": 1.0, "light": Color(1, 1, 1), "alpha": 1.0, "life": 20,
		"age": 0, "vel": Vector3.ZERO, "rotation": 0.0, "width": 30.0, "uv_scroll": 0.0, "kind": "model", "node": n, "mats": []}
	d.merge(o, true)
	lib.objects.append(d)
	return d


# ================================================================== ICE STORM (spec 5)
func cast_ice_storm(_s: Dictionary) -> void:
	lib.after(CLOCK, func():
		var tgt := target_now()
		for i in 10:
			var p := tgt + Vector3(rand_i(-150, 149) + 100, rand_i(-150, 149), rand_i(0, 49) * i + 600)
			_blizzard(p, i + 1))


func _blizzard(p: Vector3, key: int) -> void:
	var o := {"pos": p, "start": p, "life": rand_i(15, 29), "grav": -20.0 - rand_i(10, 39), "lt": 0.0, "scale": 0.5}
	o["light"] = _body(Color(0, 0, 0), 1.0)
	o["update"] = func(b):
		b["start"].x -= 10.0
		b["pos"] = Vector3(b["start"].x + sin(rand_f(0, 100)) * 10, b["start"].y + sin(rand_f(0, 100)) * 10, b["pos"].z + b["grav"])
		b["grav"] -= rand_i(0, 4)
		_smoke0(b["pos"])
		if rand_i(0, 1) == 0:
			_energy(b["pos"], 1, 0.5)
		else:
			var g: float = clampf(b["lt"], 0, 1)
			_fire("Fire03", b["pos"], Vector3(0, -rand_i(-16, 15) * 0.1, 0), Color(g, g, g), rand_i(128, 191) * 0.008 + 0.5, 24)
		b["lt"] += 0.1
		b["light"] = _body(Color(b["lt"], b["lt"], b["lt"]), 1.0)
		if b["pos"].z < 0.0:
			var gp := Vector3(b["pos"].x, b["pos"].y, 0)
			_smoke11(gp + Vector3(0, 0, 50), Color(0.24, 0.28, 0.8), rand_i(80, 111) * 0.025)
			if rand_i(0, 4) == 0:
				_stone(gp, 0, Color(1, 1, 1), "Ice02")
			var burst := _model("blizzard", {"pos": gp, "scale": 0.5, "life": 20, "bml": 1.0, "lt": b["lt"]})
			burst["update"] = func(u):
				u["bml"] /= 1.1
				u["light"] = _body(Color(u["lt"], u["lt"], u["lt"]), u["bml"])
			burst["light"] = _body(Color(b["lt"], b["lt"], b["lt"]), 1.0)
			b["life"] = 0
	var shard := _model("blizzard", o)
	_follow("Shiny02", shard, {"scale": 1.0}, func(s, w):
		s["scale"] = rand_i(4, 7) * 0.2
		s["rotation"] = rand_f(0, 360)
		s["light"] = _grey(w["lt"]), Vector2(1, 2))
	_follow("flare01", shard, {"scale": 1.0}, func(s, w):
		s["rotation"] = rand_f(0, 360)
		s["light"] = _grey(w["lt"]))


# ================================================================== METEORITE (spec 6)
func cast_meteorite(_s: Dictionary) -> void:
	lib.after(CLOCK, func(): _meteor(target_now()))


# ================================================================== HELLFIRE (spec 6)
func cast_hellfire(_s: Dictionary) -> void:
	var aura_ticks := int(ceil(ch.act(154)["keys"] / 0.5)) if ch.has_act(154) else 36
	lib.every_tick(func(t: int) -> bool:     # caster aura: 10 BITMAP_FIRE sub 0 at random bones per tick
		for i in 10:
			var p := bone_point(rand_i(0, ch.skel.get_bone_count() - 1), Vector3(-15, 0, 0))
			_fire("Fire01", p, Vector3(0, -rand_i(32, 47) * 0.1, 0), Color(1, 1, 1), rand_i(128, 191) * 0.01, 24)
		return t < aura_ticks)
	lib.after(9, func():       # key 5 at PlaySpeed 0.5 = tick 10
		var c1 := _model("Circle01", {"scale": 0.9, "life": 45})
		c1["update"] = func(o): o["light"] = _body(Color(0, 0, 0), o["life"] * 0.1)
		c1["light"] = _body(Color(0, 0, 0), 4.5)
		var c2 := _model("Circle02", {"scale": 0.9, "life": 40, "light": Color(0, 0, 0)})
		c2["update"] = func(o):
			var lt: int = o["life"]
			o["light"] = _body(Color(0, 0, 0), (40 - lt) * 0.1 if lt >= 30 else lt * 0.1)
			o["uv_off"] = Vector2(-lt * 0.01, 0)
			if rand_i(0, 3) == 0:
				_stone(_rot(Vector3(0, 0, rand_i(0, 359)), Vector3(0, -rand_i(0, 299), 0)), 1))


# ================================================================== EVIL SPIRIT (spec 6)
func cast_evil_spirit(_s: Dictionary) -> void:
	lib.after(CLOCK, func():
		for i in 4:
			for w in [80.0, 20.0]:
				_spirit(Vector3(0, 0, i * 90), w, Vector3(0, 0, 80), true, Color(1, 1, 1), 49))


## BITMAP_JOINT_SPIRIT sub 0 (subtract ribbon). Evil Spirit homes on the caster (orbit r~400);
## Soul Seeker (estimated) reuses it homing on the target, additive and tinted.
## tgt_fn (optional) returns the homing point each tick, overriding tgt.
func _spirit(a: Vector3, width: float, tgt: Vector3, sub: bool, tint: Color, life: int, turn := 10.0, on_hit := Callable(),
		tgt_fn := Callable()) -> Dictionary:
	var j := _holder({"pos": Vector3(0, 0, 100), "angle": a, "life": life, "dir": Vector3.ZERO, "light": _grey(4.9)})
	j["update"] = func(o):
		o["pos"] += FxLib.forward(o["angle"], 70.0)
		if width >= 80.0:        # MODEL_LASER sub 0 one-tick ghost head, colour = previous Light[0]
			var bml: float = o["light"].r
			var ghost := _model("Laser01", {"pos": o["pos"], "angle": o["angle"], "scale": 1.3, "life": 1,
				"light": _cl(Color(bml * tint.r, bml * tint.g, bml * tint.b))}, "mdl_sub" if sub else "add")
		var tg: Vector3 = tgt_fn.call() if tgt_fn.is_valid() else tgt
		o["angle"] = _humming(o["angle"], o["pos"], tg, turn)
		var d: Vector3 = o["dir"]
		d.x += rand_i(-16, 15) * 0.2
		d.z += rand_i(-16, 15) * 0.8
		o["angle"].x += d.x
		o["angle"].z += d.z
		d.x *= 0.6
		d.z *= 0.8
		if o["pos"].z < 100.0:
			d.x = 0
			o["angle"].x = -5.0
		elif o["pos"].z > 400.0:
			d.x = 0
			o["angle"].x = 5.0
		o["dir"] = d
		var g: float = o["life"] * 0.1
		o["light"] = Color(g, g, g)
		o["beam_light"] = _cl(Color(g * tint.r, g * tint.g, g * tint.b))
		if on_hit.is_valid() and o["pos"].distance_to(tg) < 90.0:
			on_hit.call(o["pos"])
			o["life"] = 0
	j["beam_light"] = _cl(tint)
	_tail_beam("JointSpirit01", j, width, 6, sub)
	return j


# ================================================================== DECAY (spec 6)
func cast_decay(_s: Dictionary) -> void:
	lib.after(CLOCK, func():
		var tgt := target_now()
		for i in 2:
			_decay_bolt(tgt, Color(0.8, 0.5, 0.1)))


func _decay_bolt(tgt: Vector3, light: Color) -> void:
	var pos := tgt + Vector3(rand_i(200, 299), rand_i(-50, 49), rand_i(500, 799))
	var ang := Vector3(0, 20, 0)
	var b := _holder({"pos": pos, "life": 40, "vel": _rot(ang, Vector3(0, 0, -50 - rand_i(0, 49))), "keep_followers": false})
	var green := Color(0.1, 0.5, 0.1)
	b["update"] = func(o):
		if o["pos"].z < 0.0:
			var p := Vector3(o["pos"].x, o["pos"].y, 0)
			var ring := _model("Inferno01", {"pos": p, "scale": 0.3, "life": 12, "meshes": [1]})
			ring["update"] = func(r):
				r["scale"] += 0.04
				r["light"] = _cl(Color(0, 0.5, 0) * (r["life"] / 20.0))
			ring["light"] = Color(0, 0.3, 0)
			for i in 15:
				_smoke11(p + Vector3(rand_i(-80, 79), rand_i(-100, 59), 50), green, rand_i(80, 111) * 0.025)
			for i in 6:
				_stone(p, 0, green)
			_explosion(p + Vector3(0, 0, 80), green)
			o["life"] = 0
			return
		for s in [-25, 25]:
			_fire("Fire01", o["pos"] + Vector3(s, 0, 0), _rot(ang, Vector3(0, -rand_i(32, 47) * 0.1, 0)), green, rand_i(128, 191) * 0.01, 24, "shrink", 5.0)
	_follow("flare01", b, {"scale": 3.0, "light": Color(0.5, 0.5, 1)})
	_follow("Shiny02", b, {"scale": 3.0}, func(s, w): s["rotation"] = rand_f(0, 360), Vector2(1, 2), true)
	_follow("Shiny02", b, {"scale": 4.0, "light": light}, func(s, w): s["rotation"] = rand_f(0, 360), Vector2(1, 2))
	# BITMAP_SMOKE joint: 100-wide Flare ribbon, 20 tails, outlives the bolt by its own 20-tick life
	var trail := _holder({"pos": pos, "life": 100000})
	trail["src"] = b
	trail["update"] = func(t):
		if b["life"] > 0:
			t["pos"] = b["pos"]
		else:
			t["frozen"] = true
			t["dead_for"] = t.get("dead_for", 0) + 1
			if t["dead_for"] > 20:
				t["life"] = 0
	_tail_beam("Flare", trail, 100.0, 20, false, Color(1, 1, 1), true)


# ================================================================== LIGHTNING (spec 6)
func cast_lightning(_s: Dictionary) -> void:
	lib.every_tick(func(t: int) -> bool:     # AttackEffect while AttackTime 1..14
		var hand := bone(int(ch.catalog["bones"]["right"]))
		_thunder(hand, 50.0)
		_thunder(hand, 10.0)
		_energy(hand, 0)
		return t < 13)


## BITMAP_JOINT_THUNDER sub 0: path rebuilt each tick in up to 50 steps of 50 units toward the live target + 80 z.
func _thunder(start: Vector3, width: float) -> void:
	var o := {"life": 3, "width": width, "light": Color(1, 1, 1), "points": PackedVector3Array()}
	var build := func(b):
		var tgt := target_now() + Vector3(0, 0, 80)
		var a := Vector3(-60, 0, 0)
		var p := start + FxLib.forward(a, 50.0)
		var pts := PackedVector3Array([start, p])
		for k in 50:
			a = _humming(a, p, tgt, 50.0)
			var jit := a + Vector3((rand_i(0, 1023) - 512) / width, 0, (rand_i(0, 1023) - 512) / width)
			if p.distance_to(tgt) < 75.0:
				if width >= 50.0:
					_energy(p, 0)
					if rand_i(0, 7) == 0:
						_smoke0(p)
				break
			p += FxLib.forward(jit, 50.0)
			pts.append(p)
		b["points"] = pts
		b["tex_len"] = 50.0 * 49.0 / 2.0            # U = 2*(N-j)/49: texture repeats every 24.5 segments
		b["uv_off"] = Vector2(-(Time.get_ticks_msec() % 1000) * 0.001, 0)
	o["update"] = build
	var bo := _beam("JointThunder01", o)
	build.call(bo)
	lib._apply(bo)


# ================================================================== METEOR STORM (ESTIMATED, spec 8)
## Guess: Meteorite rocks raining around the caster (r 150-500), 8 over ~1.2 s, each impact also a CreateBomb.
func cast_meteor_storm(_s: Dictionary) -> void:
	for k in 8:
		lib.after(9 + k * 4, func():
			var p := _rot(Vector3(0, 0, rand_i(0, 359)), Vector3(0, -rand_i(150, 500), 0))
			_meteor(p, func(hit: Vector3): _bomb(hit)))


# ================================================================== SOUL SEEKER (ESTIMATED, spec 8)
## Guess: 4 Evil Spirit ribbons (additive violet instead of subtract) that leave the caster fanned out,
## curve onto the target (re-aimed at target_now() every tick) and burst there (explosion + Decay-style ring + smoke, violet).
func cast_soul_seeker(_s: Dictionary) -> void:
	var violet := Color(0.55, 0.25, 1.0)
	var aim := func() -> Vector3: return target_now() + Vector3(0, 0, 80)
	lib.after(CLOCK, func():
		for i in 4:
			var a := Vector3(-10, 0, -105 + i * 70)
			for w in [60.0, 20.0]:
				_spirit(a, w, aim.call(), false, violet, 30, 9.0,
					(func(hit: Vector3): _soul_burst(hit, violet)) if w == 60.0 else Callable(), aim))


func _soul_burst(p: Vector3, c: Color) -> void:
	p.z = 0
	_explosion(p + Vector3(0, 0, 80), c)
	var ring := _model("Inferno01", {"pos": p, "scale": 0.25, "life": 12, "meshes": [1]})
	ring["update"] = func(r):
		r["scale"] += 0.03
		r["light"] = _cl(c * (r["life"] / 15.0))
	for i in 5:
		_smoke11(p, c * 0.6, rand_i(60, 90) * 0.025)
