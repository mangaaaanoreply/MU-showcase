## Dark Wizard skill effects, following _analysis/fx_specs/DW.md (MuMain source). MU space, 25 Hz ticks.
## Target skills land on target_now() (FxClass: TARGET, default 500 units in front, or the live target_node);
## Lightning and Soul Seeker re-read it every tick. Extra primitives live here:
## custom sprite shader (atlas cells, non-square quads, subtract), subtractive ribbon shader, lit opaque
## model shader and a subtract model shader. They replace the material of objects made by FxLib.
## Nova cast chain: action 72 (HELL_BEGIN, looped) for CHARGE_TICKS while the charge count rises 0 -> 5,
## then action 73 (HELL_START); the release fires 14 ticks later (attack clock, spec 4.1).
## Twister / Flame / Aqua Beam / Cometfall / Teleport / Teleport Ally / Soul Barrier / Expansion of Wizardry follow
## the client source directly (MuMain ZzzCharacter / ZzzEffect / MoveHandlers / Joint / Particle; see the comment
## above each cast_*). Display density: particle / sprite / debris counts and per-tick spawn chances are scaled by
## FxLib.density (_dn / _chance / _share / FxLib.dense); skill timing, structure (rings, joints, meteors) and
## hit carriers keep the client counts.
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
## Every shader of this file (FxWarm compiles them before the first cast).
static func warm_shaders() -> Array:
	var out := []
	for k in ["spr_add", "spr_sub", "beam_add", "beam_sub", "mdl_sub", "lit"]:
		out.append(_shader(k))
	return out


static func _shader(kind: String) -> Shader:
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


## Additive beams go through FxLib's per-texture batch (same "beam_add" look: colour clamped to 0..1).
func _beam(tex: String, o: Dictionary, sub := false) -> Dictionary:
	if not sub:
		return lib.spawn_batch_beam(tex, o, true)
	return _swap(lib.spawn_beam(tex, o), "beam_sub")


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


## Display density (FxLib.density, 30 % above the client): a per-tick emitter of n objects spawns n * density on
## average (stochastic rounding, so a 1-per-tick trail becomes 1.3 per tick). One-shot bursts use FxLib.dense(n).
func _dn(n: float) -> int:
	var x := n * FxLib.density
	var k := int(floor(x))
	return k + (1 if lib.rng.randf() < x - k else 0)


## Per-tick chance "rand() % m == 0" scaled by the display density.
func _chance(m: int) -> bool:
	return lib.rng.randf() < FxLib.dense_p(1.0 / m)


## Share of FxLib.dense(per * n) objects that slot i of n gets (extras spread evenly over the slots).
func _share(per: int, i: int, n: int) -> int:
	var total := FxLib.dense(per * n)
	return (i + 1) * total / n - i * total / n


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
## batch: draw through FxLib's shared MultiMesh (additive, square quad only).
func _follow(tex: String, owner: Dictionary, o: Dictionary, fn := Callable(), quad := Vector2.ONE, sub := false,
		batch := false) -> Dictionary:
	o["life"] = 100000
	o["pos"] = owner["pos"]
	o["update"] = func(s):
		if owner["life"] <= 0 and not owner.get("keep_followers", false):
			s["life"] = 0
			return
		s["pos"] = owner["pos"]
		if fn.is_valid():
			fn.call(s, owner)
	if batch and not sub and quad == Vector2.ONE:
		return lib.spawn_batch_sprite(tex, o)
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
	for i in FxLib.dense(20):
		var a := Vector3(rand_i(150, 209), 0, rand_i(0, 359))
		var v := _rot(a, Vector3(0, rand_i(20, 39) * 0.3, 0))
		var sp := {"pos": pos, "scale": rand_i(4, 7) * 0.2 * SPARK_VIS, "life": rand_i(24, 39), "grav": float(rand_i(6, 21)),
			"vel": v, "vel2": _rot(a, v)}
		sp["update"] = func(o):
			o["pos"] += o["vel2"]          # second move: generic MovePosition re-rotates the rotated Velocity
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
func _fire(tex: String, pos: Vector3, vel_world: Vector3, light: Color, scale: float, life: int, mode := "shrink", spin := 0.0,
		rot := -1.0) -> void:
	var o := {"pos": pos, "vel": vel_world, "light": _cl(light), "scale": scale, "life": life, "grav": 0.0,
		"rotation": rand_f(0, 360) if rot < 0.0 else rot}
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
	var ice := model == "Ice02"       # MODEL_ICE_SMALL: BlendMesh 0, BlendMeshLight 0.3 (additive), Light = owner's
	var o := {"pos": pos, "angle": a, "scale": rand_i(8, 11) * 0.1, "life": rand_i(32, 47), "grav": float(rand_i(8, 23)),
		"dir": dir, "light": _body(light, 0.3) if ice else _cl(Color(TERRAIN, TERRAIN, TERRAIN) + light)}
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
			if _chance(10):
				if ice:
					_smoke0(s["pos"])
				elif light.r + light.g + light.b > 0.0:   # BITMAP_FIRE with the stone's Light (black = invisible)
					var st := rand_i(1, 3)    # sub 2/3 have no create case: life 2, scale 1 (spec 9.7)
					_fire("Fire01", s["pos"], Vector3.ZERO, light, rand_i(10, 13) * 0.01 if st == 1 else 1.0,
						24 if st == 1 else 2, "grow", 0.0, fposmod(s["angle"].x, 360.0))
		else:
			s["grav"] += 0.5
	_model(model, o, "add" if ice else "lit")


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
			for i in FxLib.dense(6):
				_stone(r["pos"], 0, Color(0, 0, 0))   # o->Light of MODEL_FIRE = caster light (0,0,0)
			_explosion(r["pos"] + Vector3(0, 0, 80), Color(1, 1, 1))
			if on_hit.is_valid():
				on_hit.call(r["pos"])
			r["life"] = 0
			return
		# BITMAP_FIRE sub 5 trail, local Light = (L, 0.1 L, 0), L = Luminosity (ZzzEffect.cpp MODEL_FIRE sub 0)
		var L := rand_i(7, 10) * 0.1 - maxf(0.0, (5 - r["life"]) * 0.2)
		for k in _dn(1):
			_fire("Fire01", r["pos"], _rot(ang, Vector3(0, -rand_i(32, 47) * 0.1, 0)), Color(L, 0.1 * L, 0), rand_i(128, 191) * 0.01, 24, "shrink", 5.0)


# ================================================================== INFERNO (spec 3)
func cast_inferno(_s: Dictionary) -> void:
	lib.after(7, func():       # key 5 of action 153 at PlaySpeed 0.6 = tick 8.3
		var ring := _model("Inferno01", {"scale": 0.9, "life": 15})
		ring["update"] = func(o): o["light"] = _body(Color(0.8, 0.8, 0.8), o["life"] / 20.0)
		ring["light"] = _body(Color(0.8, 0.8, 0.8), 0.75)
		for j in 8:
			var p := _rot(Vector3(0, 0, j * 45), Vector3(0, -220, 0))
			_bomb(p)
			for k in _share(1, j, 8):
				_stone(p, 1)
			for k in _share(1, j, 8):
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
		for k in FxLib.dense(n + 1):
			var o := {"pos": bp, "light": Color(0.3, 0.3, 1.0), "scale": rand_i(50, 99) / 100.0 * S, "life": rand_i(10, 19)}
			o["update"] = func(p):
				p["pos"] += Vector3(rand_i(-1000, 1000) * 0.0002, rand_i(-1000, 1000) * 0.0002, 2.5)
				p["scale"] *= 0.95
				p["light"] *= 0.95
				if p["scale"] <= 0.1:
					p["life"] = 0
			lib.spawn_batch_sprite("flare01", o)     # ~2000 alive at full charge: one MultiMesh, not 2000 nodes
	for k in FxLib.dense(3):       # CreateForce: 3 BITMAP_JOINT_HEALING sub 8 streaks homing on the chest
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
		_follow("flare01", j, {"scale": 1.0}, func(s, w): s["light"] = _cl(w["light"]), Vector2.ONE, false, true)
		_tail_beam("JointEnergy01", j, 10.0, 3)


func _nova_release() -> void:
	var count := _nova_count
	lib.every_tick(func(t: int) -> bool:   # MODEL_CIRCLE sub 1 emitter (hidden mesh)
		var lt := 45 - t
		var rays := FxLib.dense(36)
		if lt > 44 - count:
			for i in rays:
				_nova_ray(Vector3(-10, 0, i * (10 + rand_i(0, 9))), 6)
		if lt == 45 - count:
			for i in rays:
				_nova_ray(Vector3(-10, 0, i * 360.0 / rays), 7)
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
		s["light"] = _cl(w["light"]), Vector2.ONE, false, true)
	if sub == 6 and _chance(5):
		_tail_beam("JointSpirit01", j, 60.0, 5)


## Invisible tick-driven object (a CreateJoint / hidden effect) that other primitives follow.
func _holder(o: Dictionary) -> Dictionary:
	var n = null              # nothing to draw: no node (FxLib skips null nodes)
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
		for k in _dn(1):
			_smoke0(b["pos"])
		for k in _dn(1):       # 50/50 ice spark or frost flame (BITMAP_FIRE+2 sub 7 with local Light white)
			if rand_i(0, 1) == 0:
				_energy(b["pos"], 1, 0.5)
			else:
				_fire("Fire03", b["pos"], Vector3(0, -rand_i(-16, 15) * 0.1, 0), Color(1, 1, 1), rand_i(128, 191) * 0.008 + 0.5, 24)
		b["lt"] += 0.1
		b["light"] = _body(Color(b["lt"], b["lt"], b["lt"]), 1.0)
		if b["pos"].z < 0.0:
			var gp := Vector3(b["pos"].x, b["pos"].y, 0)
			for k in FxLib.dense(1):
				_smoke11(gp + Vector3(0, 0, 50), Color(0.24, 0.28, 0.8), rand_i(80, 111) * 0.025)
			if _chance(5):       # MODEL_ICE_SMALL at impact +50, its create adds another +50
				_stone(gp + Vector3(0, 0, 100), 0, Color(b["lt"], b["lt"], b["lt"]), "Ice02")
			var burst := _model("blizzard", {"pos": gp, "scale": 0.9, "life": 20, "bml": 1.0, "lt": b["lt"]})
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
		for i in FxLib.dense(10):      # BITMAP_FIRE sub 0 is drawn at Angle[0] (= 0): upright
			var p := bone_point(rand_i(0, ch.skel.get_bone_count() - 1), Vector3(-15, 0, 0))
			_fire("Fire01", p, Vector3(0, -rand_i(32, 47) * 0.1, 0), Color(1, 1, 1), rand_i(128, 191) * 0.01, 24, "shrink", 0.0, 0.0)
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
			if _chance(4):
				_stone(_rot(Vector3(0, 0, rand_i(0, 359)), Vector3(0, -rand_i(0, 299), 0)), 1))


# ================================================================== EVIL SPIRIT (spec 6)
## Client: 4 spirit pairs (wide + thin ribbon) at 0/90/180/270 deg. The pet app may chain casts at a faster
## animation speed (skill keys "anim_speed", "pairs", "chain_k" set by pet_battle): the release comes earlier and
## a follow-up cast with fewer pairs spreads them evenly, offset from the previous cast's directions.
func cast_evil_spirit(s: Dictionary) -> void:
	var sp: float = maxf(1.0, float(s.get("anim_speed", 1.0)))
	var pairs: int = int(s.get("pairs", 4))
	var off: float = 45.0 if int(s.get("chain_k", 0)) % 2 == 1 else 0.0
	lib.after(roundi(CLOCK / sp), func():
		for i in pairs:
			for w in [80.0, 20.0]:
				_spirit(Vector3(0, 0, off + i * 360.0 / pairs), w, Vector3(0, 0, 80), true, Color(1, 1, 1), 49))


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
				r["light"] = _body(Color(0, 0.5, 0), r["life"] / 20.0)
			ring["light"] = _body(Color(0, 0.5, 0), 0.6)
			for i in FxLib.dense(15):
				_smoke11(p + Vector3(rand_i(-80, 79), rand_i(-100, 59), 50), green, rand_i(80, 111) * 0.025)
			for i in FxLib.dense(6):
				_stone(p, 0, green)
			_explosion(p + Vector3(0, 0, 80), green)
			o["life"] = 0
			return
		var L := rand_i(7, 10) * 0.1 - maxf(0.0, (5 - o["life"]) * 0.2)   # local Light (0.1 L, L, 0), x jitter +-25
		for k in _dn(2):
			_fire("Fire01", o["pos"] + Vector3(rand_i(-25, 24), 0, 0), _rot(ang, Vector3(0, -rand_i(32, 47) * 0.1, 0)),
				Color(0.1 * L, L, 0), rand_i(128, 191) * 0.01, 24, "shrink", 5.0)
	_follow("flare01", b, {"scale": 3.0, "light": Color(0.5, 0.5, 1)})
	_follow("Shiny02", b, {"scale": 3.0}, func(s, w): s["rotation"] = rand_f(0, 360), Vector2(1, 2), true)
	_follow("Shiny02", b, {"scale": 4.0, "light": light}, func(s, w): s["rotation"] = rand_f(0, 360), Vector2(1, 2))
	# BITMAP_SMOKE joint: 100-wide Flare ribbon, 20 tails, LifeTime 20 from its creation; it follows the bolt while
	# that lives, then keeps pushing tails at the impact point, so the ribbon shrinks into it until it dies.
	var trail := _holder({"pos": pos, "life": 21})
	trail["src"] = b
	trail["update"] = func(t):
		if b["life"] > 0:
			t["pos"] = b["pos"]
	_tail_beam("Flare", trail, 100.0, 20, false, Color(1, 1, 1), true)


# ================================================================== LIGHTNING (spec 6)
func cast_lightning(_s: Dictionary) -> void:
	lib.every_tick(func(t: int) -> bool:     # AttackEffect while AttackTime 1..14
		var hand := bone(int(ch.catalog["bones"]["right"]))
		_thunder(hand, 50.0)
		_thunder(hand, 10.0)
		for e in _dn(1):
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
					for e in _dn(1):
						_energy(p, 0)
					if _chance(8):
						_smoke0(p)
					if Time.get_ticks_msec() % 1000 < 500 and _chance(16):
						_mini_thunder(tgt - Vector3(0, 0, 80))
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
	for i in FxLib.dense(5):
		_smoke11(p, c * 0.6, rand_i(60, 90) * 0.025)


# ================================================================== shared (new skills)
## BITMAP_JOINT_THUNDER path from `start` toward the fixed point `goal` (MoveHumming 50 deg, jitter +-512/width deg,
## 50-unit steps, stop within 75): the bolt is built in one tick and lives `life` ticks (Lightning rebuilds its own).
func _bolt(start: Vector3, goal: Vector3, width: float, life := 2, step := 50.0, max_steps := 50, jit := -1.0) -> void:
	var jd := 512.0 / width if jit < 0.0 else jit
	var d := goal - start
	var a := Vector3(rad_to_deg(-atan2(d.z, Vector2(d.x, d.y).length())), 0, rad_to_deg(atan2(d.x, -d.y)))
	var p := start
	var pts := PackedVector3Array([p])
	for k in max_steps:
		a = _humming(a, p, goal, 50.0)
		if p.distance_to(goal) < step * 1.5:
			break
		p += FxLib.forward(a + Vector3(rand_f(-jd, jd), 0, rand_f(-jd, jd)), step)
		pts.append(p)
	var o := _beam("JointThunder01", {"life": life, "width": width, "light": Color(1, 1, 1), "points": pts,
		"tex_len": 50.0 * 49.0 / 2.0})
	o["update"] = func(b): b["uv_off"] = Vector2(-(Time.get_ticks_msec() % 1000) * 0.001, 0)
	o["update"].call(o)


## Lightning extra (Joint.cpp THUNDER sub 0 reaching the target): mini bolt sub 28 (Scale 6..13, +-128 deg jitter)
## next to the target.
func _mini_thunder(tgt: Vector3) -> void:
	var c := tgt + Vector3(0, 0, 80)
	var s := c + Vector3(rand_i(-50, 49), rand_i(-50, 49), rand_i(-60, 59))
	_bolt(s, c + Vector3(rand_i(-50, 49), rand_i(-50, 49), rand_i(-60, 59)), 6.0 + rand_i(0, 7), 3, 20.0, 6, 128.0 / 3.0)


## BITMAP_SMOKE sub 3: smoke01 burst (pitch +-45, 40..47 out), x0.4/tick, grows 0.1/tick, light LT/8 * (0.8, 0.8, 1).
func _smoke3(pos: Vector3) -> void:
	var a := Vector3(rand_i(-45, 44), 0, rand_i(0, 359))
	var o := _sprite("smoke01", {"pos": pos, "life": 10, "scale": rand_i(80, 111) * 0.01, "rotation": 0.0,
		"vel": _rot(a, Vector3(0, -rand_i(40, 47), 0))})
	o["update"] = func(p):
		var l: float = p["life"] / 8.0
		p["light"] = _cl(Color(0.8 * l, 0.8 * l, l))
		p["vel"] *= 0.4
		p["scale"] += 0.1
	o["update"].call(o)


## MODEL_STONE1/2 sub 2 (Twister debris): flung out (moved twice per tick), spins 20 deg/tick, rises ever faster.
func _stone_rise(pos: Vector3) -> void:
	var a := Vector3(0, 0, rand_i(0, 359))
	var o := {"pos": pos, "angle": a, "scale": rand_i(8, 11) * 0.1, "life": rand_i(32, 47), "grav": float(rand_i(8, 23)),
		"dir": _rot(a, Vector3(0, rand_i(64, 319) * 0.1, 0)), "light": _cl(Color(TERRAIN + 1, TERRAIN + 1, TERRAIN + 1))}
	o["update"] = func(s):
		s["pos"] += _rot(s["angle"], s["dir"]) * 2.0
		s["dir"] *= 0.9
		s["pos"].z += s["grav"]
		s["angle"].z += 20.0
		s["grav"] += 0.5
	_model("Stone01" if rand_i(0, 1) == 0 else "Stone02", o, "lit")


# ================================================================== TWISTER (AT_SKILL_STORM 8)
## Cast with HAND1/2; on tick 14 MODEL_STORM (Skill/Storm01.bmd, typhoon additive) starts at the caster and travels
## 10 units/tick forward for 59 ticks (590 units). BlendMeshLight LT*0.1, U scroll 0.1/tick; its 30-key action spins
## it 12 deg/key at 0.3 keys/tick. Per tick: smoke sub 3 at the base, 50 % per side a thunder bolt from
## (+-200, 0, 700) onto the storm (+80), 25 % rising stone debris.
func cast_twister(_s: Dictionary) -> void:
	lib.after(CLOCK, func():
		var yaw := target_yaw()
		var st := _model("Storm01", {"pos": Vector3.ZERO, "angle": Vector3(0, 0, yaw), "scale": 0.9, "life": 59,
			"vel": _rot(Vector3(0, 0, yaw), Vector3(0, -10, 0))})
		var upd := func(o):
			var lt: int = o["life"] + 1          # handler sees LT before the decrement
			o["light"] = _body(Color(1, 1, 1), lt * 0.1)
			o["uv_off"] = Vector2(-lt * 0.1, 0)
			o["angle"].z += 3.6
			var p: Vector3 = o["pos"]
			for k in _dn(1):
				_smoke3(p)
			for side in [-200.0, 200.0]:
				if lib.rng.randf() < FxLib.dense_p(0.5):
					_bolt(p + _rot(Vector3(0, 0, yaw), Vector3(side, 0, 700)), p + Vector3(0, 0, 80), 10.0)
			if _chance(4):
				_stone_rise(p)
		st["update"] = upd
		upd.call(st))


# ================================================================== FLAME (AT_SKILL_FLAME 5)
## Cast with HAND1/2; on tick 14 BITMAP_FLAME sub 0 on the target tile for 40 ticks: a 200 x 200 Flame01 ground decal
## (additive, light 0.8..1.1 re-rolled every tick), 6 rising Flame01 particles per tick (+-25, 19..38 up per tick,
## life 20, no fade) and 1/8 per tick a stone (caster light 0: its fire flickers stay invisible).
func cast_flame(_s: Dictionary) -> void:
	lib.after(CLOCK, func():
		var tgt := target_now()
		tgt.z = 0.0
		var dec := lib.spawn_ground("Flame01", {"pos": tgt + Vector3(0, 0, 5), "scale": 200.0, "life": 40})
		var upd := func(o):
			var lum := rand_i(8, 11) * 0.1
			o["light"] = _cl(Color(lum, lum, lum))
			for i in FxLib.dense(6):
				_sprite("Flame01", {"pos": tgt + Vector3(rand_i(-25, 24), rand_i(-25, 24), 0), "life": 20,
					"vel": Vector3(0, 0, rand_i(128, 255) * 0.15), "scale": rand_i(64, 127) * 0.01, "rotation": 0.0})
			if _chance(8):
				_stone(tgt, 0, Color(0, 0, 0))
		dec["update"] = upd
		upd.call(dec))


# ================================================================== AQUA BEAM (AT_SKILL_FLASH 12)
## PLAYER_SKILL_FLASH (152, PlaySpeed 0.4): key 5 at tick 13 forces the attack clock. BITMAP_BOSS_LASER: from
## caster + rotate((-20, -90, 100)), 20 Spark03 sprites (Scale 16 = 512 units, light (0.5, 0.7, 1)) every 50 units
## forward, static, full strength for 20 ticks.
func cast_aqua_beam(_s: Dictionary) -> void:
	lib.after(12, func():
		var a := Vector3(0, 0, target_yaw())
		var start := _rot(a, Vector3(-20, -90, 100))
		var n := FxLib.dense(20)
		for j in n:
			var step := 50.0 * 20.0 / n             # same 950-unit span, more sprites
			_sprite("Spark03", {"pos": start + _rot(a, Vector3(0, -step * j, 0)), "scale": 16.0, "life": 20,
				"light": Color(0.5, 0.7, 1.0), "rotation": 0.0}))


# ================================================================== COMETFALL (AT_SKILL_BLAST 13)
## Cast with HAND1/2; on tick 14 two MODEL_SKILL_BLAST comets (Skill/Blast01.bmd streak, additive) start at the
## target + (200..299, -50..49, 300..799), tilted 20 deg about Y, falling (-0.342, 0, -0.94) * (50..99) per tick with
## a violet 100-wide JointLaser01 trail (10 tails). Impact: 6 stones, BITMAP_SHINY+4 ring and an explosion at +80.
func cast_cometfall(_s: Dictionary) -> void:
	lib.after(CLOCK, func():
		var tgt := target_now()
		tgt.z = 0.0
		for i in 2:
			_comet(tgt))


func _comet(tgt: Vector3) -> void:
	var ang := Vector3(0, 20, 0)
	var pos := tgt + Vector3(rand_i(200, 299), rand_i(-50, 49), rand_i(300, 799))
	var c := _model("Blast01", {"pos": pos, "angle": ang, "scale": rand_i(10, 17) * 0.1, "life": 30,
		"vel": _rot(ang, Vector3(0, 0, -50 - rand_i(0, 49))), "light": _body(Color(0, 0, 0), 1.0),
		"beam_light": Color(0.5, 0.1, 1.0)})
	c["update"] = func(o):
		if o["pos"].z < 0.0:
			var p := Vector3(o["pos"].x, o["pos"].y, 0)
			for k in FxLib.dense(6):
				_stone(p, 0, Color(0, 0, 0))
			var ring := _sprite("ring", {"pos": p + Vector3(0, 0, 80), "life": 20, "scale": 1.5, "rotation": 0.0})
			ring["update"] = func(r):
				r["scale"] = sin(deg_to_rad(r["life"] * 10.0)) * 3.0 + 2.0
				r["light"] = _grey(r["life"] / 5.0)
			_explosion(p + Vector3(0, 0, 80), Color(1, 1, 1))
			o["life"] = 0
	_tail_beam("JointLaser01", c, 100.0, 10)


# ================================================================== self / ally skills (buffs, teleport)
const BUFF_TICKS := 150       # how long the pet keeps a persistent buff aura on screen (6 s; the client: buff time)


## Buff visuals travel with the caster (the client re-reads the owner's position every tick): keep this cast's
## FxLib on the hero's MU root while `ticks` run.
func _ride_hero(ticks: int) -> void:
	lib.every_tick(func(t: int) -> bool:
		if is_instance_valid(ch) and ch.is_inside_tree() and lib.is_inside_tree():
			lib.global_transform = ch.mu_root.global_transform
		return t < ticks)


## BITMAP_SPARK+1 effect (LifeTime 10, never drawn): each tick, 18 BITMAP_SPARK+1 particles sub 1 up a column at
## z = 24, 48 .. 432, light LT*0.1; each flies 50 units in a random direction before it is drawn, exactly once,
## as a Spark03 flash of Scale 10 (the lowest) or 4 (32 px -> 320 / 128 units). Display density: dense(18) per tick
## over the same height.
func _spark_column(at: Vector3) -> void:
	lib.every_tick(func(t: int) -> bool:
		var L := (10 - t) * 0.1
		var n := FxLib.dense(18)
		for j in n:
			var z := 432.0 * (j + 1) / n
			var dir := Vector3(rand_f(-1, 1), rand_f(-1, 1), rand_f(-1, 1)).normalized()
			_sprite("Spark03", {"pos": at + Vector3(0, 0, z) + dir * 50.0, "life": 2, "scale": 10.0 if j == 0 else 4.0,
				"light": _grey(L), "rotation": rand_f(0, 360)})
		return t < 9)


# ------------------------------------------------------------------ TELEPORT (AT_SKILL_TELEPORT 6)
## PLAYER_SKILL_TELEPORT (151, PlaySpeed 0.3). CreateTeleportBegin: spark column at the feet, the hero fades out
## (own client: -0.15 alpha/tick -> gone after ~7 ticks); the server moves him and CreateTeleportEnd raises a second
## column where he appears. The pet keeps the hero in place: he vanishes at tick 7 and reappears with the arrival
## column at tick 12 (MuCharacter has no alpha: the fade is a hide / show).
func cast_teleport(_s: Dictionary) -> void:
	_spark_column(Vector3.ZERO)
	var hero := ch
	lib.after(6, func():
		if is_instance_valid(hero):
			hero.visible = false)
	lib.after(11, func():
		if is_instance_valid(hero):
			hero.visible = true
		_spark_column(Vector3.ZERO))
	# safety: never leave the hero hidden if this cast's FxLib is freed early (by id: the caster itself may be
	# freed meanwhile, e.g. the showcase row closing, and a freed lambda capture prints an error)
	var hid := hero.get_instance_id()
	hero.get_tree().create_timer(0.6).timeout.connect(func():
		var h = instance_from_id(hid)
		if h != null:
			h.visible = true)


# ------------------------------------------------------------------ TELEPORT ALLY (AT_SKILL_TELEPORT_ALLY 15)
## The caster gets CreateTeleportEnd at once (action 151 from key 5 + spark column at his feet); the ally fades out
## where it was and arrives on a random neighbour tile of the caster with its own column. The pet has no ally:
## the arrival column rises on a random neighbour tile after ~10 ticks.
func cast_teleport_ally(_s: Dictionary) -> void:
	if ch.action_id == 151:
		ch.action_t = 5.0 / maxf(0.01, ch.action_kps)
	_spark_column(Vector3.ZERO)
	var nb := []
	for dx in [-1, 0, 1]:
		for dy in [-1, 0, 1]:
			if dx != 0 or dy != 0:
				nb.append(Vector3(dx * 100.0, dy * 100.0, 0))
	var at: Vector3 = nb[rand_i(0, nb.size() - 1)]
	lib.after(10, func(): _spark_column(at))


# ------------------------------------------------------------------ SOUL BARRIER (AT_SKILL_SOUL_BARRIER 16)
## HAND1/2 cast; on tick 14: 5 MODEL_SPEARSKILL joints on the caster (flareBlue, width 20, 30 tails, additive)
## orbiting on GetMagicScrewAt (ellipsoid 80/80/120 centred 120 above the feet, slot parity reverses it), each with
## one flareBlue glow (Scale 0.7) at the middle of its tail, dark above 150. They last while the buff does (here
## BUFF_TICKS), then the tails run out. Display density: dense(5) strands.
func cast_soul_barrier(_s: Dictionary) -> void:
	lib.after(CLOCK, func():
		_ride_hero(BUFF_TICKS + 40)
		var base := rand_i(0, 4000)
		var t0 := float(rand_i(0, 100000))
		for k in FxLib.dense(5):
			_soul_strand(base + k, t0))


func _soul_strand(idx: int, t0: float) -> void:
	var life := BUFF_TICKS + 30
	var o := _beam("flareBlue", {"life": life, "width": 20.0, "points": PackedVector3Array(), "tex_len": 1.0})
	var glow := _sprite("flareBlue", {"life": life, "scale": 0.7, "light": Color(0, 0, 0)})
	o["update"] = func(b):
		var pts: PackedVector3Array = b["points"]
		if b["life"] > 30:
			var clock := float(b["age"]) + t0       # WorldTime_ms / 40 on the tick clock
			var v := _screw((clock if idx % 2 == 1 else -clock) + idx * 53731.0)
			pts.append(Vector3(v.x * 80.0, v.y * 80.0, 120.0 + v.z * 120.0))
			if pts.size() > 30:
				pts.remove_at(0)
		elif pts.size() > 0:
			pts.remove_at(0)
		b["points"] = pts
		var length := 0.0
		for i in pts.size() - 1:
			length += pts[i].distance_to(pts[i + 1])
		b["tex_len"] = maxf(1.0, length)
		if pts.size() > 0:
			var m: Vector3 = pts[pts.size() / 2]
			glow["pos"] = m
			glow["light"] = _grey(1.0 - maxf(0.0, (m.z - 50.0) * 0.01))
		else:
			glow["light"] = Color(0, 0, 0)


## GetMagicScrewAt(f, 1): a wandering unit vector (rates 0.048 / 0.0613 / 0.1113 per frame).
static func _screw(f: float) -> Vector3:
	var a := (f + 55555.0) * 0.048
	var t := Vector3(sin(a) * cos(f * 0.0613), sin(a) * sin(f * 0.0613), cos(a))
	var g := (f + 11111.0) * 0.1113
	return Vector3(cos(g) * t.y - sin(g) * t.z, sin(g) * t.y + cos(g) * t.z, t.x)


# ------------------------------------------------------------------ EXPANSION OF WIZARDRY (AT_SKILL 233)
## PLAYER_SKILL_SWELL_OF_MP (177, PlaySpeed 0.2) and MODEL_SWELL_OF_MAGICPOWER at once (no attack clock), 45 ticks:
## Effect/magic_powerup.bmd pillar (additive, BodyLight forced (0.7, 0.4, 0.9), BML x0.86/tick from LT 20, its
## action spins it -8.5 deg/key at 0.3 keys/tick until the last key); at t 0/10/20 two Shockwave decals (5 -> tiles,
## -0.15/tick) + a twlighthik01 decal (6 tiles, 10 deg/tick), light (0.4, 0.3, 0.9) ramped in / out; at t 0 two
## arrowsre06 hand glows; t 0..15: 2 BITMAP_2LINE_GHOST wisps per tick spiralling in from r 300 at z 200..299;
## LT <= 20: a flare01 glow on every bone. Then the buff aura (eBuff_SwellOfMagicPower): a slow purple pulse on
## every bone (Scale 1.8, (|sin t|+0.2)/2) and hand glows every 6 s, kept BUFF_TICKS.
## Display density: wisps 2 -> 2.6 per tick (the decals, hand glows and bone glows are structural).
func cast_expansion_of_wizardry(_s: Dictionary) -> void:
	_ride_hero(BUFF_TICKS + 10)
	var pil := _model("magic_powerup", {"scale": 0.9, "life": 45, "light": Color(0.7, 0.4, 0.9), "bml": 1.0})
	pil["update"] = func(o):
		if o["age"] <= 33:
			o["angle"].z -= 2.55
		if o["life"] + 1 <= 20:
			o["bml"] *= 0.86
		o["light"] = _cl(Color(0.7, 0.4, 0.9) * o["bml"])
	var bones := ch.skel.get_bone_count()
	lib.every_tick(func(t: int) -> bool:
		var lt := 45 - t
		if lt == 45 or lt == 35 or lt == 25:
			for k in 2:
				_swell_decal("Shockwave", 5.0, 0.0)
			_swell_decal("twlighthik01", 6.0, 10.0)
		if lt == 45:
			for b in [28, 37]:
				if b < bones:
					_hand_glow(b)
		if lt >= 30:
			for k in _dn(2):
				_ghost_wisp()
		if lt <= 20:
			for b in bones:
				_sprite("flare01", {"pos": bone(b), "life": 2, "scale": 1.5, "light": _cl(Color(0.7, 0.3, 0.9) * (lt * 0.05)),
					"rotation": 0.0})
		return t < 44)
	# persistent aura
	var aura := []
	for b in bones:
		aura.append(_sprite("flare01", {"pos": bone(b), "life": BUFF_TICKS, "scale": 1.8, "light": Color(0, 0, 0), "rotation": 0.0}))
	lib.every_tick(func(t: int) -> bool:
		var f := (absf(sin(t * 0.04)) + 0.2) * 0.5
		var fade := clampf((BUFF_TICKS - t) / 10.0, 0.0, 1.0)
		for b in aura.size():
			var s: Dictionary = aura[b]
			s["pos"] = bone(b)
			s["light"] = _cl(Color(0.7, 0.3, 0.9) * (f * fade))
		if t > 0 and t % 150 == 0:          # every 6000 ms
			for b in [28, 37]:
				if b < bones:
					_hand_glow(b)
		return t < BUFF_TICKS - 1)


## BITMAP_SHOCK_WAVE sub 14 / BITMAP_TWLIGHT sub 3: ground decal under the caster, `tiles` across shrinking
## 0.15 tiles/tick, life 30, light (0.4, 0.3, 0.9) * k*0.1 with k +1/tick for 11 ticks, held, -1/tick over the last 10.
func _swell_decal(tex: String, tiles: float, spin: float) -> void:
	var d := lib.spawn_ground(tex, {"pos": Vector3(0, 0, 5), "scale": tiles * 100.0, "life": 30, "light": Color(0, 0, 0), "k": 0})
	d["update"] = func(o):
		var lt: int = o["life"] + 1
		o["scale"] = maxf(0.0, o["scale"] - 15.0)
		o["rotation"] -= spin
		if lt >= 20:
			o["k"] += 1
		elif lt <= 10:
			o["k"] -= 1
		o["light"] = _cl(Color(0.4, 0.3, 0.9) * (o["k"] * 0.1))


## MODEL_ARROWSRE06 sub 1 on hand bone b, life 40: additive shiny05 blob (light (0.2, 0.2, 0.9)), Scale x1.05/tick
## while LT >= 15 then x0.95, two flare01 glows (Scale, 0.8 Scale) on it each tick, dimmed x0.8/tick in the last 10.
func _hand_glow(b: int) -> void:
	var g := _model("arrowsre06", {"pos": bone(b), "scale": 0.9, "life": 40, "light": Color(0.2, 0.2, 0.9), "bml": 1.0})
	var s1 := _sprite("flare01", {"pos": bone(b), "life": 40, "scale": 0.9, "light": Color(0.2, 0.2, 0.9), "rotation": 0.0})
	var s2 := _sprite("flare01", {"pos": bone(b), "life": 40, "scale": 0.72, "light": Color(0.2, 0.2, 0.9), "rotation": 0.0})
	g["update"] = func(o):
		o["pos"] = bone(b)
		o["scale"] *= 1.05 if o["life"] + 1 >= 15 else 0.95
		if o["life"] + 1 <= 10:
			o["bml"] *= 0.8
		o["light"] = _cl(Color(0.2, 0.2, 0.9) * o["bml"])
		for sp in [[s1, 1.0], [s2, 0.8]]:
			sp[0]["pos"] = o["pos"]
			sp[0]["scale"] = o["scale"] * sp[1]
			sp[0]["light"] = o["light"]


## BITMAP_2LINE_GHOST joint sub 1: 2line_gost ribbon (width 20..29, 15 tails, colour (0.3, 0.2, 0.9)), life 25..34,
## from r 300 at z 200..299 (feet-relative; the client uses an absolute z), Velocity 20..29 per tick, heading the
## bearing to the centre - 65 deg (spiral in); within 60 units horizontally it orbits (bearing - 90).
func _ghost_wisp() -> void:
	var yaw := float(rand_i(0, 359))
	var pos := _rot(Vector3(0, 0, yaw), Vector3(0, 300, 0))
	pos.z = rand_i(200, 299)
	var tgt := Vector3(0, 0, pos.z + (rand_i(1, 100) if rand_i(0, 1) == 0 else -rand_i(1, 100)))
	var spd := float(rand_i(20, 29))
	var w := _holder({"pos": pos, "angle": Vector3(0, 0, _bearing(pos, tgt)), "life": rand_i(25, 34),
		"light": Color(0.3, 0.2, 0.9)})
	w["update"] = func(o):
		o["pos"] += FxLib.forward(o["angle"], spd)
		var p: Vector3 = o["pos"]
		var hd := Vector2(tgt.x - p.x, tgt.y - p.y).length()
		if hd > 60.0:
			o["angle"].z = _bearing(p, tgt) - 65.0
			var want := rad_to_deg(-atan2(tgt.z - p.z, hd))
			o["angle"].x += clampf(wrapf(want - o["angle"].x, -180.0, 180.0), -3.0, 3.0)
		else:
			o["angle"].z = _bearing(p, tgt) - 90.0
	_tail_beam("2line_gost", w, rand_i(20, 29), 15, false, Color(0.3, 0.2, 0.9))


func _bearing(from: Vector3, to: Vector3) -> float:
	return rad_to_deg(atan2(to.x - from.x, -(to.y - from.y)))
