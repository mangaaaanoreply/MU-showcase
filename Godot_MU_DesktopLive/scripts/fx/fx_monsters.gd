## Monster attack effects (MuMain Engine_Object_ZzzCharacter.cpp AttackEffect :1619 and the hit-time switch of
## MoveCharacter :4164-5308), ported to FxLib. Spec with citations: _analysis/fx_specs/MONSTERS.md.
## [Z] = D:/MU-Online/_dl/mumain_gh/Engine_Object_ZzzCharacter.cpp, [E] = Render_Effects_ZzzEffect.cpp,
## [MH] = Render_Effects_Behaviors_MoveHandlers.cpp, [J] = Render_Effects_ZzzEffectJoint.cpp,
## [P] = Render_Effects_ZzzEffectParticle.cpp, [D] = Render_Effects_EffectDraw.cpp (all in _dl/mumain_gh/).
##
## Space: the FxLib instance sits in the monster's MU frame at cast time (origin = monster feet, facing -Y,
## Z up, MU units, NOT scaled by the monster's size). Ticks are 25 Hz client ticks; tick 0 = AttackTime 1.
## cast_<fx>(ctx) is called when the attack starts. ctx: {anim, hit_tick, target (feet, MU-local),
## target_body (+100 z), target_node, boss}. It returns the seconds after the cast at which its effect reaches
## the target (0 = at the hit tick). Shared primitives are ported from fx_DW.gd (same numbers, DW.md).
extends RefCounted

var lib: FxLib
var mon               # MuMonster

const TERRAIN := 0.8          # stand-in for the terrain light MU adds to effect-model BodyLight (DW.md §2)
const SPARK_VIS := 2.5        # Spark02 is 4x4 px; enlarged so sparks stay visible (DW.md §9.10)
const TPS := 25.0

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
	vec4 s = texture(tex, uv_rect.xy + UV * uv_rect.zw);
	vec3 t = s.rgb * clamp(color, 0.0, 1.0);
	%s
}
"""
const _MDL := """shader_type spatial;
render_mode unshaded, %s, depth_draw_never, cull_disabled, shadows_disabled;
uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_enable;
uniform vec3 color = vec3(1.0);
uniform vec2 uv_offset = vec2(0.0);
void fragment() {
	vec3 t = texture(tex, UV + uv_offset).rgb * clamp(color, 0.0, 1.0);
	ALBEDO = %s;
}
"""
const _LIT := """shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;
uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_enable;
uniform vec3 color = vec3(1.0);
uniform vec2 uv_offset = vec2(0.0);
void fragment() {
	float l = 0.45 + 0.55 * max(dot(NORMAL, normalize(vec3(0.3, 0.8, 0.5))), 0.0);
	ALBEDO = texture(tex, UV + uv_offset).rgb * clamp(color, 0.0, 1.0) * l;
}
"""


# ================================================================== primitives (from fx_DW.gd)
## Every shader of this file (FxWarm compiles them before the first cast).
static func warm_shaders() -> Array:
	var out := [_DECAL]
	for k in ["spr_add", "spr_sub", "spr_alpha", "spr_blend", "beam_add", "beam_sub", "mdl_sub", "lit"]:
		out.append(_shader(k))
	return out


static func _shader(kind: String) -> Shader:
	if not _sh.has(kind):
		var s := Shader.new()
		match kind:
			"spr_add": s.code = _SPR % ["blend_premul_alpha", "ALBEDO = t; ALPHA = 0.0;"]
			"spr_sub": s.code = _SPR % ["blend_mul", "ALBEDO = vec3(1.0) - t;"]
			"spr_alpha": s.code = _SPR % ["blend_mix", "ALBEDO = t; ALPHA = 0.4 * s.a * clamp(color.r + color.g + color.b, 0.0, 1.0);"]
			"spr_blend": s.code = _SPR % ["blend_mix", "ALBEDO = t; ALPHA = s.a;"]
			"beam_add": s.code = _MDL % ["blend_premul_alpha", "t"]
			"beam_sub": s.code = _MDL % ["blend_mul", "vec3(1.0) - t"]
			"mdl_sub": s.code = _MDL % ["blend_mul", "vec3(1.0) - t"]
			"lit": s.code = _LIT
		if "blend_premul_alpha" in s.code:   # additive light on a transparent window: add colour, keep alpha
			s.code = s.code.replace("void fragment() {", "void fragment() {\n\tALPHA = 0.0;")
		_sh[kind] = s
	return _sh[kind]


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


func _sprite(tex: String, o: Dictionary, quad := Vector2.ONE, kind := "spr_add") -> Dictionary:
	return _swap(lib.spawn_sprite(tex, o), kind, {"quad": quad})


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


func rand_i(a: int, b: int) -> int:
	return lib.rng.randi_range(a, b)


func rand_f(a: float, b: float) -> float:
	return lib.rng.randf_range(a, b)


## MoveHumming: turn yaw (a.z) and pitch (a.x) toward `tgt` by at most `maxd` degrees.
func _humming(a: Vector3, pos: Vector3, tgt: Vector3, maxd: float) -> Vector3:
	var d := tgt - pos
	var yaw := rad_to_deg(atan2(d.x, -d.y))
	var pitch := rad_to_deg(-atan2(d.z, Vector2(d.x, d.y).length()))
	a.z += clampf(wrapf(yaw - a.z, -180.0, 180.0), -maxd, maxd)
	a.x += clampf(wrapf(pitch - a.x, -180.0, 180.0), -maxd, maxd)
	return a


## CreateAngle2D-style yaw (degrees) from p toward t, MU convention (forward = -Y).
func _yaw_to(p: Vector3, t: Vector3) -> float:
	return rad_to_deg(atan2(t.x - p.x, -(t.y - p.y)))


## Invisible tick-driven object that other primitives follow.
func _holder(o: Dictionary) -> Dictionary:
	var n := Node3D.new()
	lib.add_child(n)
	var d := {"pos": Vector3.ZERO, "angle": Vector3.ZERO, "scale": 1.0, "light": Color(1, 1, 1), "alpha": 1.0, "life": 20,
		"age": 0, "vel": Vector3.ZERO, "rotation": 0.0, "width": 30.0, "uv_scroll": 0.0, "kind": "model", "node": n, "mats": []}
	d.merge(o, true)
	lib.objects.append(d)
	return d


## A sprite that follows `owner` each tick; fn(s, owner) may restyle it every tick.
func _follow(tex: String, owner: Dictionary, o: Dictionary, fn := Callable(), quad := Vector2.ONE, kind := "spr_add") -> Dictionary:
	o["life"] = 100000
	o["pos"] = owner["pos"]
	o["update"] = func(s):
		if owner["life"] <= 0:
			s["life"] = 0
			return
		s["pos"] = owner["pos"]
		if fn.is_valid():
			fn.call(s, owner)
	return _sprite(tex, o, quad, kind)


## Ribbon made of the owner's last `tails` positions (CreateJoint tails).
func _tail_beam(tex: String, owner: Dictionary, width: float, tails: int, sub := false, light := Color(1, 1, 1)) -> Dictionary:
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
		var pts := PackedVector3Array(hist)
		b["points"] = pts
		var length := 0.0
		for i in pts.size() - 1:
			length += pts[i].distance_to(pts[i + 1])
		b["tex_len"] = maxf(1.0, length)
		if owner.has("beam_light"):
			b["light"] = owner["beam_light"]
		elif owner.has("light"):
			b["light"] = _cl(owner["light"])
	return _beam(tex, o, sub)


# ------------------------------------------------------------------ bones / monster
## MU-local (this cast's frame) position of a monster bone with an offset in the bone frame
## (BMD::TransformPosition(BoneTransform[b], p, out, true): includes the monster's scale).
func bone(b: int, offset := Vector3.ZERO) -> Vector3:
	return lib.global_transform.affine_inverse() * mon.bone_global(b, offset)


func link(hand: int) -> int:
	return mon.link_bone(hand)


## Monster yaw in this frame (0 at cast; the monster may keep turning toward its target).
func mon_yaw() -> float:
	var f: Transform3D = lib.global_transform.affine_inverse() * mon.mu_frame()
	var fwd := f.basis * Vector3(0, -1, 0)
	return rad_to_deg(atan2(fwd.x, -fwd.y))


## Run fn(tick) each tick while AttackTime is 1..hit_tick (the AttackEffect window, [Z]:4157-4162).
func _attack_ticks(ctx: Dictionary, fn: Callable) -> void:
	var last: int = ctx["hit_tick"]
	lib.every_tick(func(t: int) -> bool:
		if not is_instance_valid(mon) or mon.is_dead():
			return false
		fn.call(t)
		return t < last)


# ================================================================== shared particles / effects (DW.md)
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


## BITMAP_FIRE family (Fire01 / Fire03 4-frame strip). "shrink" = sub 0/5/7, "grow" = stone trail default.
func _fire(tex: String, pos: Vector3, vel_world: Vector3, light: Color, scale: float, life: int, mode := "shrink", spin := 0.0) -> Dictionary:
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
	var s := _sprite(tex, o, Vector2(0.25, 0.25))
	upd.call(s)
	return s


## BITMAP_SMOKE sub 0: rising puff.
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


## BITMAP_ENERGY particle (Thunder01): sub 0 = hand flash (life 2), sub 1 = ice spark.
func _energy(pos: Vector3, sub: int, scale_arg := 1.0, light := Color(1, 1, 1)) -> void:
	var o := {"pos": pos, "rotation": rand_f(0, 360), "scale": scale_arg * rand_i(6, 13) * 0.1, "life": 2 if sub == 0 else 10,
		"light": _cl(light) if sub == 0 else _grey(0.5)}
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
			s["pos"] += s["dir"] * 2.0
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
			if rand_i(0, 9) == 0 and not model.begins_with("Snow") and not model.begins_with("Big"):     # trail only for ice / stones (MH:4006-4012)
				if model == "Ice02":
					_smoke0(s["pos"])
				else:
					var st := rand_i(1, 3)
					_fire("Fire01", s["pos"], Vector3.ZERO, Color(1, 1, 1), rand_i(10, 13) * 0.01 if st == 1 else 1.0,
						24 if st == 1 else 2, "grow")
		else:
			s["grav"] += 0.5
	if model == "Ice02":            # MODEL_ICE_SMALL: BlendMesh 0, BlendMeshLight 0.3 -> additive (ZE:2259-2262)
		o["light"] = _body(Color(0, 0, 0), 0.3)
		_model(model, o)
	else:
		_model(model, o, "lit")


## MODEL_FIRE sub 0: meteor rock falling from +400 with (-17.1, 0, -47) per tick (DW.md §6).
## Returns the ticks until it lands.
func _meteor(tgt: Vector3, on_hit := Callable()) -> int:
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
		var lum := rand_i(7, 10) * 0.1          # BITMAP_FIRE sub 5 trail light = (Lum, 0.1 Lum, 0) (ZE:5795-5800, 7111, 7126)
		_fire("Fire01", r["pos"], _rot(ang, Vector3(0, -rand_i(32, 47) * 0.1, 0)), Color(lum, 0.1 * lum, 0), rand_i(128, 191) * 0.01, 24, "shrink", 5.0)
	return int(ceil(400.0 / 47.0))


# ================================================================== hit-time extras
## Generic hit splash when the attack lands ([Z]:4873-4884): 10 x BITMAP_BLOOD+1 at the target.
## BITMAP_BLOOD+1 (PT:2798-2811, 6575-6582, 9127-9130): blood.OZT 2x2 atlas, alpha-blended, light (0.1, 0, 0),
## LT 12, scale 0.40-0.55, frame (12-LT)/3, velocity 8-23 along the attacker's facing, *0.95 per tick.
func on_hit(ctx: Dictionary) -> void:
	if not is_instance_valid(mon) or mon.is_dead():
		return
	var t: Vector3 = ctx["target"]
	var yaw := _yaw_to(Vector3.ZERO, t)
	for i in 10:
		var o := {"pos": t + Vector3(rand_i(-32, 31), rand_i(-32, 31), rand_i(90, 153)), "life": 12,
			"scale": rand_i(8, 11) * 0.05, "light": Color(0.1, 0, 0),
			"vel": _rot(Vector3(0, 0, yaw), Vector3(0, -rand_i(8, 23), rand_i(-3, 2)))}
		var upd := func(b):
			var f := clampi(int((12 - b["life"]) / 3), 0, 3)
			_cell(b, Rect2((f % 2) * 0.5, (f / 2) * 0.5, 0.5, 0.5))
			b["vel"] *= 0.95
		o["update"] = upd
		upd.call(_sprite("blood", o, Vector2.ONE, "spr_blend"))


# ================================================================== LICH: AT_SKILL_METEO ([Z]:5014-5017)
## OpenMU gives the Lich SkillNumber.Meteorite. At the hit tick the client creates MODEL_FIRE (sub 0) on the
## target: a meteor that falls from 400 units above-behind it (same effect as the DW Meteorite, DW.md §6).
func cast_meteorite(ctx: Dictionary) -> float:
	var hit: int = ctx["hit_tick"]
	lib.after(hit - 1, func(): _meteor(ctx["target"]))
	return (hit + 9) / TPS


# ================================================================== joints (JT = Render_Effects_ZzzEffectJoint.cpp)
## Joints here live 2 ticks (LifeTime 2, JT:1161-1167 / 1132-1159) and are re-spawned every AttackEffect tick, so
## two generations overlap. The path is built once at creation (on its 2nd tick the client only appends 1-2
## tails at the target end, JT:4727-4793 / 4838-5052). Start tail at the spawn point (JT:247-260).

## BITMAP_JOINT_THUNDER sub 0 (white) / sub 2 (red, light (1,0.1,0) JT:1177-1181): step 50 (preamble + per
## step), MoveHumming <= 50 deg toward target + 80 z (JT:4838-4847), jitter (rand%1024-512)/Scale deg on x,z
## not accumulated (JT:5000-5004), stop when 3D distance < 75 (JT:5029). Tip (Scale 50): BITMAP_ENERGY with the
## joint light, 1/8 BITMAP_SMOKE sub 0 (JT:5031-5052). U = 2(N-j)/49 - S (JT:7239-7280) -> tex_len 1225.
func _thunder(start: Vector3, a0: Vector3, target: Vector3, width: float, sub := 0) -> void:
	var tgt := target + Vector3(0, 0, 80)
	var light := Color(1, 1, 1) if sub == 0 else Color(1, 0.1, 0)
	var a := a0
	var p := start + FxLib.forward(a, 50.0)
	var pts := PackedVector3Array([start])
	for k in 50:
		a = _humming(a, p, tgt, 50.0)
		var jit := a + Vector3((rand_i(0, 1023) - 512) / width, 0, (rand_i(0, 1023) - 512) / width)
		pts.append(p)
		if p.distance_to(tgt) < 75.0:
			if width >= 50.0:
				_energy(p, 0, 1.0, light)
				if rand_i(0, 7) == 0:
					_smoke0(p)
			break
		p += FxLib.forward(jit, 50.0)
	var s := (Time.get_ticks_msec() % 1000) * 0.001
	_beam("JointThunder01", {"life": 2, "width": width, "light": light, "points": pts, "tex_len": 50.0 * 49.0 / 2.0,
		"uv_off": Vector2(-s, 0)})


## BITMAP_JOINT_LASER+1 sub 0 (Devil, Beam Knight) and BITMAP_BLUR+1 sub 1 (Vepar) share one move (JT:4727-4793):
## preamble step 40, then per step MoveHumming 25 deg toward target + 80 z, Direction += (rand%256-128)/60 on x,z
## and *= 0.8 (persists), tail, stop when distance <= 80, step 40 along Angle + Direction. Width is always 60
## (JT:1132-1159). LASER+1: JointLaser02 tiled every 8 segments, scrolling 2 tiles/s; BLUR+1: motion_blur,
## U = (N-j)/49, light (0, 0.3, 1). At the tip: 1/2 BITMAP_FIRE sub 0 with the joint light.
func _laser(start: Vector3, a0: Vector3, target: Vector3, blur := false) -> void:
	var tgt := target + Vector3(0, 0, 80)
	var light := Color(0, 0.3, 1) if blur else Color(1, 1, 1)
	var a := a0
	var dir := Vector3.ZERO
	var p := start + FxLib.forward(a, 40.0)
	var pts := PackedVector3Array([start])
	for j in 50:
		a = _humming(a, p, tgt, 25.0)
		dir.x += (rand_i(0, 255) - 128) / 60.0
		dir.z += (rand_i(0, 255) - 128) / 60.0
		dir *= 0.8
		pts.append(p)
		if p.distance_to(tgt) <= 80.0:
			if rand_i(0, 1) == 0:
				_fire("Fire01", p, Vector3.ZERO, light, rand_i(128, 191) * 0.01, 24)
			break
		p += FxLib.forward(a + dir, 40.0)
	var o := {"life": 2, "width": 60.0, "light": light, "points": pts}
	if blur:
		o["tex_len"] = 40.0 * 49.0
		_beam("motion_blur", o)
	else:
		o["tex_len"] = 40.0 * 8.0
		o["uv_off"] = Vector2(-2.0 * (Time.get_ticks_msec() % 1000) * 0.001, 0)
		_beam("JointLaser02", o)


# ================================================================== THUNDER LICH: AT_SKILL_LIGHTNING default ([Z]:2422-2441)
## Every AttackEffect tick (AttackTime 1..14): BITMAP_JOINT_THUNDER sub 0, widths 50 and 10, from weapon link
## bone 41 at (0,-130,0) (staff tip), Angle (-60, 0, yaw), to the target; BITMAP_ENERGY flash at the start.
func cast_lightning(ctx: Dictionary) -> float:
	_attack_ticks(ctx, func(_t: int):
		var p := bone(link(0), Vector3(0, -130, 0))
		var a := Vector3(-60, 0, mon_yaw())
		_thunder(p, a, ctx["target"], 50.0)
		_thunder(p, a, ctx["target"], 10.0)
		_energy(p, 0))
	return 0.0


# ================================================================== LIZARD KING: AT_SKILL_LIGHTNING ([Z]:2365-2379)
## Every AttackEffect tick: 6 x (red thunder sub 2, widths 50 and 10) from link bones 52 (i < 3) / 65, each pair
## with a random yaw (pitch 0).
func cast_lizard_king(ctx: Dictionary) -> float:
	_attack_ticks(ctx, func(_t: int):
		for i in 6:
			var p := bone(link(0 if i < 3 else 1))
			var a := Vector3(0, 0, rand_i(0, 359))
			_thunder(p, a, ctx["target"], 50.0, 2)
			_thunder(p, a, ctx["target"], 10.0, 2))
	return 0.0


# ================================================================== DEVIL: AT_SKILL_ENERGYBALL ([Z]:2238-2256)
## Every AttackEffect tick: 4 x BITMAP_JOINT_LASER+1 from link bones 16 (i < 2) / 25, random yaw. The client also
## spawns BITMAP_FIRE at each hand with o->Light, which is (0,0,0) for monsters ([Z]:12605): invisible, omitted.
func cast_devil(ctx: Dictionary) -> float:
	_attack_ticks(ctx, func(_t: int):
		for i in 4:
			_laser(bone(link(0 if i < 2 else 1)), Vector3(0, 0, rand_i(0, 359)), ctx["target"]))
	return 0.0


# ================================================================== VEPAR: AT_SKILL_ENERGYBALL ([Z]:2218-2236)
## Every AttackEffect tick (1..10 at attack speed 0.5): 4 x 2 BITMAP_BLUR+1 sub 1 (blue, width 60) from link bones
## 30 (i < 2) / 39. The client starts them at world yaw 0; here at the monster's own facing (no world frame).
func cast_vepar(ctx: Dictionary) -> float:
	_attack_ticks(ctx, func(_t: int):
		for i in 4:
			var p := bone(link(0 if i < 2 else 1))
			_laser(p, Vector3(0, 0, mon_yaw()), ctx["target"], true)
			_laser(p, Vector3(0, 0, mon_yaw()), ctx["target"], true))
	return 0.0


# ================================================================== BEAM KNIGHT ([Z]:1839, 1867-1878, 2187-2216)
## AttackTime 1: MODEL_SKILL_INFERNO sub 0 at its feet ([Z]:1867-1878). Every AttackEffect tick: 6 x red thunder
## pairs (as Lizard King) and 4 x JOINT_LASER+1 (as Devil) from link bones 55 (first half) / 70.
func cast_beam_knight(ctx: Dictionary) -> float:
	_inferno(Vector3.ZERO)
	_attack_ticks(ctx, func(_t: int):
		for i in 6:
			var p := bone(link(0 if i < 3 else 1))
			var a := Vector3(0, 0, rand_i(0, 359))
			_thunder(p, a, ctx["target"], 50.0, 2)
			_thunder(p, a, ctx["target"], 10.0, 2)
		for i in 4:
			_laser(bone(link(0 if i < 2 else 1)), Vector3(0, 0, rand_i(0, 359)), ctx["target"]))
	return 0.0


# ================================================================== PHANTOM KNIGHT: AT_SKILL_BOSS ([Z]:1740-1762)
## At AttackTime 14: 36 x BITMAP_JOINT_SPIRIT sub 1 from the chest (+100 z), Angle random on all three axes.
## Sub 1 (JT:710-727, 3907-3911): Subtract ribbon, width 60, 6 tails, 70 units per tick straight (no homing),
## life 49; each tick a 4.0-scale flare01 sprite (0.8, 0.4, 1.0) at its head.
func cast_phantom_knight(ctx: Dictionary) -> float:
	if not ctx["skill"]:
		return 0.0
	lib.after(13, func():
		for i in 36:
			var a := Vector3(rand_i(0, 359), rand_i(0, 359), rand_i(0, 359))
			var h := _holder({"pos": Vector3(0, 0, 100), "angle": a, "life": 49})
			h["update"] = func(o):
				o["pos"] += FxLib.forward(o["angle"], 70.0)
			_tail_beam("JointSpirit01", h, 60.0, 6, true)
			_follow("flare01", h, {"scale": 4.0, "light": Color(0.8, 0.4, 1.0)}, func(sp, _o): sp["rotation"] = rand_f(0, 360)))
	return 0.0


# ================================================================== HYDRA ([Z]:1936-1963)
## Every attack, AttackTime 1, 6, 11: BITMAP_BOSS_LASER+1 from bone 63 along the Hydra's facing. Boss skill,
## AttackTime 1: 9 x BITMAP_BOSS_LASER from +50 z at yaw +60, +100 ... +380. BOSS_LASER (ZE:732-771, 7670-7715,
## 8723-8757): no motion, life 20, Direction = 50 units forward; drawn as 20 Spark03 sprites (scale 16 = 512
## units, Glow) at pos + j*Direction; light (0.5, 0.7, 1) / +1: (1, 0.4, 0.2).
func cast_hydra(ctx: Dictionary) -> float:
	for t in [0, 5, 10]:
		lib.after(t, func():
			if is_instance_valid(mon) and not mon.is_dead():
				_boss_laser(bone(63), mon_yaw(), Color(1, 0.4, 0.2)))
	if ctx["skill"]:
		var yaw := mon_yaw() + 20.0
		for i in 9:
			yaw += 40.0
			_boss_laser(Vector3(0, 0, 50), yaw, Color(0.5, 0.7, 1))
	return 0.0


func _boss_laser(pos: Vector3, yaw: float, light: Color) -> void:
	var d := FxLib.forward(Vector3(0, 0, yaw), 50.0)
	for j in 20:
		_sprite("Spark03", {"pos": pos + d * j, "scale": 16.0, "life": 19, "light": light})


# ================================================================== fire / AoE (ZE = Render_Effects_ZzzEffect.cpp)
## MODEL_SKILL_INFERNO sub 0 (DW.md 3.1, ZE:1032-1041): Inferno01 ring, scale 0.9, life 15, light forced 0.8.
func _inferno_ring(pos: Vector3) -> void:
	var ring := _model("Inferno01", {"pos": pos, "scale": 0.9, "life": 15})
	ring["update"] = func(o): o["light"] = _body(Color(0.8, 0.8, 0.8), o["life"] / 20.0)
	ring["light"] = _body(Color(0.8, 0.8, 0.8), 0.75)


## CreateInferno (ZE:5585-5626): 8 points at radius 220, yaw j*45: CreateBomb + one rising and one thrown stone.
func _create_inferno(pos: Vector3) -> void:
	for j in 8:
		var p := pos + _rot(Vector3(0, 0, j * 45), Vector3(0, -220, 0))
		_bomb(p)
		_stone(p, 1)
		_stone(p, 0)


func _inferno(pos: Vector3) -> void:
	_inferno_ring(pos)


## BITMAP_FIRE sub 5 (PT:416-426, 4579-4587): LT 24, scale arg*(1.28..1.91), velocity (0, -(3.2..4.7), 0)
## rotated by Angle, shrink 0.04 and spin 5 per tick, constant light.
func _fire5(pos: Vector3, angle: Vector3, light: Color, scale_arg := 1.0) -> void:
	_fire("Fire01", pos, _rot(angle, Vector3(0, -rand_i(32, 47) * 0.1, 0)), light, scale_arg * rand_i(128, 191) * 0.01, 24, "shrink", 5.0)


## MODEL_FIRE sub 0 meteor rain around the caster: one per AttackEffect tick at (x +- 512, y +- 512)
## ([Z]:1982-1988, 2018-2024). Each falls 9 ticks (DW.md 6).
func _meteor_rain(ctx: Dictionary) -> void:
	_attack_ticks(ctx, func(_t: int):
		_meteor(Vector3(rand_i(0, 1023) - 512, rand_i(0, 1023) - 512, 0)))


## MODEL_FIRE sub 2 (ZE:2076-2092, 6962-7027, 7092-7126): Fire01 rock, scale 1.0-1.7, life 40, flies along
## rotate((0,0,-50), Angle). Its glow mesh has BlendMeshLight 0 (not drawn); Light = Lum*(1, 0.1, 0), one
## orange BITMAP_FIRE sub 5 per tick. Ground: 6 stones with that light + BITMAP_EXPLOTION at +80.
func _breath_rock(pos: Vector3, angle: Vector3) -> void:
	var vel := _rot(angle, Vector3(0, 0, -50))
	var r := _model("Fire01", {"pos": pos, "angle": angle, "scale": rand_i(10, 17) * 0.1, "life": 40, "meshes": [0],
		"light": _body(Color(0, 0, 0), 1.0)}, "lit")
	r["update"] = func(o):
		var lum := rand_i(7, 10) * 0.1
		if o["life"] < 5:
			lum -= (5 - o["life"]) * 0.2
		var light := Color(lum, 0.1 * lum, 0)
		if o["pos"].z < 0.0:
			o["pos"].z = 0.0
			for i in 6:
				_stone(o["pos"], 0, light)
			_explosion(o["pos"] + Vector3(0, 0, 80), Color(1, 1, 1))
			o["life"] = 0
			return
		_fire5(o["pos"], angle, light)
		o["pos"] += vel


# ================================================================== RED DRAGON: AT_SKILL_BOSS ([Z]:1966-1990)
## Tick 1: 3 x MODEL_FIRE sub 2 from bone 11 (mouth) at (pitch-20, yaw-30), (pitch-30, yaw), (pitch-20, yaw+30).
## Every tick 1..14: meteor rain around the dragon. Normal attacks (Skill 0) have no effect.
func cast_red_dragon(ctx: Dictionary) -> float:
	if not ctx["skill"]:
		return 0.0
	var p := bone(11)
	var y := mon_yaw()
	_breath_rock(p, Vector3(-20, 0, y - 30))
	_breath_rock(p, Vector3(-30, 0, y))
	_breath_rock(p, Vector3(-20, 0, y + 30))
	_meteor_rain(ctx)
	return 0.0


# ================================================================== DEATH GORGON: AT_SKILL_BOSS ([Z]:1991-2004)
## Tick 1: 18 x MODEL_FIRE sub 1 at its feet, yaw i*20. Sub 1 has no create case: in its first move it emits one
## BITMAP_FIRE sub 5 (radially outward), CheckTargetRange (owner in range) throws 2 stones and the effect dies
## before it is drawn (ZE:302-341, 7092-7146). The puff light uses a stale LifeTime (often black); here it uses
## the intended Lum 0.7-1.0 (orange).
func cast_death_gorgon(ctx: Dictionary) -> float:
	if not ctx["skill"]:
		return 0.0
	for i in 18:
		var lum := rand_i(7, 10) * 0.1
		_fire5(Vector3.ZERO, Vector3(0, 0, i * 20), Color(lum, 0.1 * lum, 0))
		_stone(Vector3.ZERO, 0, Color(lum, 0.1 * lum, 0))
		_stone(Vector3.ZERO, 0, Color(lum, 0.1 * lum, 0))
	return 0.0


# ================================================================== BALROG: AT_SKILL_BOSS ([Z]:2006-2025)
## Tick 1: MODEL_CIRCLE + MODEL_CIRCLE_LIGHT sub 0 (the DW Hellfire rings without the caster aura, MH:3789-3893);
## every tick 1..14 the Red Dragon meteor rain.
func cast_balrog(ctx: Dictionary) -> float:
	if not ctx["skill"]:
		return 0.0
	var c1 := _model("Circle01", {"scale": 0.9, "life": 45})
	c1["update"] = func(o): o["light"] = _body(Color(0, 0, 0), o["life"] * 0.1)
	c1["light"] = _body(Color(0, 0, 0), 4.5)
	var c2 := _model("Circle02", {"scale": 0.9, "life": 40, "light": Color(0, 0, 0)})
	c2["update"] = func(o):
		var lt: int = o["life"]
		o["light"] = _body(Color(0, 0, 0), (40 - lt) * 0.1 if lt >= 30 else lt * 0.1)
		o["uv_off"] = Vector2(-lt * 0.01, 0)
		if rand_i(0, 3) == 0:
			_stone(_rot(Vector3(0, 0, rand_i(0, 359)), Vector3(0, -rand_i(0, 299), 0)), 1, Color(0, 0, 0))
	_meteor_rain(ctx)
	return 0.0


# ================================================================== TANTALOS ([Z]:1910-1930)
## Every attack, tick 1: CreateInferno at its feet (8 bombs + stones at radius 220; no ring model).
func cast_tantalos(_ctx: Dictionary) -> float:
	_create_inferno(Vector3.ZERO)
	return 0.0


# ================================================================== DRAKAN ([Z]:1764-1812)
## ATTACK1, tick 11: CreateInferno + MODEL_SKILL_INFERNO ring + 5 x MODEL_PIERCING+1 sub 1 from 500 above random
## points within +-500. Other attacks, tick 13: one MODEL_PIERCING+1 from bone 11 (head) at (-50, 100, 0).
func cast_drakan(ctx: Dictionary) -> float:
	if ctx["anim"] == "attack1":
		lib.after(10, func():
			_create_inferno(Vector3.ZERO)
			_inferno_ring(Vector3.ZERO)
			for i in 5:
				_piercing(Vector3(rand_i(0, 1000) - 500, rand_i(0, 1000) - 500, 500), mon_yaw()))
	else:
		lib.after(12, func():
			if is_instance_valid(mon) and not mon.is_dead():
				_piercing(bone(11, Vector3(-50, 100, 0)), mon_yaw()))
	return 0.0


## MODEL_PIERCING+1 sub 1 (ZE:1170-1182, 6748-6757, 7706): invisible carrier, Angle (45, 0, yaw), start offset
## rotate((-10,-60,135)), life 30, 70 units per tick along Angle (dives 45 deg), no collision. Per tick: 1/2
## BITMAP_SMOKE sub 0, 2 x BITMAP_FIRE sub 5 (white). Child MODEL_PIERCING sub 1 (MH:4401-4437): a Shiny02 star
## sprite per tick (scale 1.6-3.0) and 4 BITMAP_FLARE+1 helix joints (JT:2132-2171, 6253-6291): flare02, width
## 40, light (1, 0.5, 0), radius 36 around the path, phases 0/90/180/240, 3 tails per tick at +30 deg roll each,
## 50 tails, light /1.5 per tick when LT < 15.
func _piercing(pos: Vector3, yaw: float) -> void:
	var ang := Vector3(45, 0, yaw)
	var c := _holder({"pos": pos + _rot(ang, Vector3(-10, -60, 135)), "angle": ang, "life": 30, "gravity": 0.0,
		"start": Vector3.ZERO})
	c["start"] = c["pos"]
	var step := _rot(ang, Vector3(0, -70, 0))
	var helix := []
	for ph in [0.0, 90.0, 180.0, 240.0]:
		helix.append(_beam("flare02", {"life": 30, "width": 40.0, "light": Color(1, 0.5, 0), "points": PackedVector3Array(),
			"phase": ph, "tails": [], "tex_len": 50.0 * 70.0 / 3.0}))
	c["update"] = func(o):
		if rand_i(0, 1) == 0:
			_smoke0(o["pos"])
		for k in 2:
			_fire5(o["pos"], ang, Color(1, 1, 1))
		o["start"] = o["pos"]
		o["pos"] += step
		o["gravity"] += 90.0
		_sprite("Shiny02", {"pos": o["pos"], "scale": rand_i(8, 15) * 0.2, "life": 1, "rotation": rand_f(0, 360)},
			Vector2(1, 2))
		var third: Vector3 = (o["pos"] - o["start"]) / 3.0
		for h in helix:
			var tp: Vector3 = o["start"]
			var a := Vector3(ang.x, o["gravity"] + h["phase"] - 90.0, ang.z)
			for n in 3:
				a.y += 30.0
				tp += third
				h["tails"].push_front(tp + _rot(a, Vector3(36, 0, 0)))
			while h["tails"].size() > 50:
				h["tails"].pop_back()
			h["points"] = PackedVector3Array(h["tails"])
			if o["life"] < 15:
				h["light"] = h["light"] / 1.5


# ================================================================== projectiles (ZC = [Z], hit-time switch [Z]:4164+)
## CheckTargetRange (ZE:302-379): impact when the 2D distance to the target is <= 100.
func _in_range(p: Vector3, t: Vector3) -> bool:
	return Vector2(p.x - t.x, p.y - t.y).length() <= 100.0


## YETI: AT_SKILL_ENERGYBALL -> MODEL_SNOW1 ([Z]:5131-5134; ZE:1763-1772, 6585-6588, 353-362).
## At the hit tick: Snow01 (lit, scale 1.2) at rotate((0,-40,150)) toward the target, Direction (0,-40,10),
## Direction.z -= 2.5 per tick, no homing, life 20. Within 100 (2D): 2 x (Snow02/03 chunk + BITMAP_SMOKE sub 0).
func cast_snowball(ctx: Dictionary) -> float:
	var hit: int = ctx["hit_tick"]
	var t: Vector3 = ctx["target"]
	var yaw := _yaw_to(Vector3.ZERO, t)
	var d := Vector2(t.x, t.y).length()
	lib.after(hit - 1, func():
		var ang := Vector3(0, 0, yaw)
		var o := {"pos": _rot(ang, Vector3(0, -40, 150)), "angle": ang, "scale": 1.2, "life": 20, "dir": Vector3(0, -40, 10),
			"light": _body(Color(0, 0, 0), 1.0)}
		o["update"] = func(b):
			b["dir"].z -= 2.5
			if _in_range(b["pos"], t):
				for j in 2:
					_stone(b["pos"], 0, Color(0, 0, 0), "Snow02" if rand_i(0, 1) == 0 else "Snow03")
					_smoke0(b["pos"])
				b["life"] = 0
				return
			b["pos"] += _rot(ang, b["dir"])
		_model("Snow01", o, "lit"))
	return (hit + maxf(1.0, ceil((d - 100.0) / 40.0))) / TPS


## ICE QUEEN: AT_SKILL_POWERWAVE ([Z]:5051-5061; ZE:1567-1574; MH:3374-3411): at the hit tick 3 x MODEL_MAGIC2
## (additive Magic02, scale 0.9, life 20) at yaw +10, -10, 0 from the target bearing; 60 units per tick,
## BlendMeshLight = LT*0.1, U scroll -LT*0.2, 4 x BITMAP_SMOKE sub 3 (pale blue) per tick. No hit test.
func cast_ice_queen(ctx: Dictionary) -> float:
	var hit: int = ctx["hit_tick"]
	var t: Vector3 = ctx["target"]
	var yaw := _yaw_to(Vector3.ZERO, t)
	lib.after(hit - 1, func():
		for dy in [10.0, -10.0, 0.0]:
			var ang := Vector3(0, 0, yaw + dy)
			var o := {"angle": ang, "scale": 0.9, "life": 20, "light": _body(Color(0, 0, 0), 2.0)}
			o["update"] = func(w):
				var lt: int = w["life"]
				w["light"] = _body(Color(0, 0, 0), lt * 0.1)
				w["uv_off"] = Vector2(-lt * 0.2, 0)
				for k in 4:
					_smoke3(w["pos"])
				w["pos"] += FxLib.forward(ang, 60.0)
			_model("Magic02", o))
	return (hit + Vector2(t.x, t.y).length() / 60.0) / TPS


## BITMAP_SMOKE sub 3 (PT:1261-1267, 5355-5360): LT 10, scale 0.80-1.11, Angle (rand -45..44, 0, rand 360),
## velocity 40-47 along it, *0.4 per tick, light (0.8L, 0.8L, L) with L = LT/8, scale +0.1.
func _smoke3(pos: Vector3) -> void:
	var a := Vector3(rand_i(-45, 44), 0, rand_i(0, 359))
	_sprite("smoke01", {"pos": pos, "life": 10, "scale": rand_i(80, 111) * 0.01, "vel": _rot(a, Vector3(0, -rand_i(40, 47), 0)),
		"update": func(o):
			var l: float = o["life"] / 8.0
			o["light"] = _cl(Color(0.8 * l, 0.8 * l, l))
			o["vel"] *= 0.4
			o["scale"] += 0.1})


## ICE MONSTER: AT_SKILL_ICE ([Z]:4962-4976; ZE:1727-1734, 6803-6826): at the hit tick MODEL_ICE at the target's
## feet (Ice01, additive white, scale 0.8, attacker yaw, spikes grow over 5 ticks then hold; 1/2 smoke per tick)
## + 5 MODEL_ICE_SMALL shards (Ice02 stones). The client's alpha fade is ignored on additive meshes (pops off at
## ~tick 26); here the light fades over ticks 6-26.
func cast_ice(ctx: Dictionary) -> float:
	var hit: int = ctx["hit_tick"]
	var t: Vector3 = ctx["target"]
	lib.after(hit - 1, func():
		var ice := _model("Ice01_k5", {"pos": t + Vector3(0, 0, -120), "angle": Vector3(0, 0, mon_yaw()), "scale": 0.8, "life": 26,
			"light": Color(1, 1, 1), "age2": 0})
		ice["update"] = func(o):
			o["age2"] += 1
			var a: int = o["age2"]
			if a <= 5:
				o["pos"].z = t.z - 120.0 + 24.0 * a          # key 0 -> key 5 (baked at key 5)
			else:
				o["light"] = _grey(1.0 - (a - 5) * 0.05)
				if rand_i(0, 1) == 0:
					_smoke0(o["pos"] + Vector3(rand_i(-32, 31), rand_i(-32, 31), rand_i(32, 159)))
		for i in 5:
			_stone(t + Vector3(0, 0, 50), 0, Color(0, 0, 0), "Ice02"))
	return 0.0


## LARVA: AT_SKILL_POISON ([Z]:4999-5012): 10 x BITMAP_SMOKE sub 1 on the target at the hit tick (PT:1285-1296,
## 3897-3913, 5387-5392): LT 50, scale 0.80-1.11 (+0.05/tick), offset (+-32, +-32, 32..95), velocity 40-47 in a
## random direction (pitch +-45) *0.4 per tick, light (0.5L, L, 0.8L) with L = LT/50 (mint green).
func cast_poison(ctx: Dictionary) -> float:
	var hit: int = ctx["hit_tick"]
	var t: Vector3 = ctx["target"]
	lib.after(hit - 1, func():
		for i in 10:
			var a := Vector3(rand_i(-45, 44), 0, rand_i(0, 359))
			_sprite("smoke01", {"pos": t + Vector3(rand_i(-32, 31), rand_i(-32, 31), rand_i(32, 95)), "life": 50,
				"scale": rand_i(80, 111) * 0.01, "vel": _rot(a, Vector3(0, -rand_i(40, 47), 0)), "light": Color(0.5, 1, 0.8),
				"update": func(o):
					var l: float = o["life"] / 50.0
					o["light"] = Color(0.5 * l, l, 0.8 * l)
					o["vel"] *= 0.4
					o["scale"] += 0.05}))
	return 0.0


## HUNTER: CreateArrows ([Z]:4868-4871; ZE:1279-1292, 1373-1377): at the hit tick one MODEL_ARROW_SAW (ArrowSaw01,
## lit, scale 0.8) from rotate((-10,-60,135)) along the monster's yaw, 70 units per tick, life 30. Monster arrows
## do not collide with the local hero (ZE:98): it flies through.
func cast_arrow(ctx: Dictionary) -> float:
	var hit: int = ctx["hit_tick"]
	var t: Vector3 = ctx["target"]
	lib.after(hit - 1, func():
		var ang := Vector3(0, 0, mon_yaw())
		_model("ArrowSaw01", {"pos": _rot(ang, Vector3(-10, -60, 135)), "angle": ang, "scale": 0.8, "life": 30,
			"vel": FxLib.forward(ang, 70.0), "light": _body(Color(0, 0, 0), 1.0)}, "lit"))
	return (hit + maxf(1.0, ceil((Vector2(t.x, t.y).length() - 60.0) / 70.0))) / TPS


## IRON WHEEL: MODEL_ARROW_BOMB ([Z]:1889-1908; ZE:1427-1448, 5403-5416; MH:4827-4853): every attack, tick 1,
## 3 bombs at yaw +0, +20, -20 from rotate((-10,-60,135)): additive ArrowBomb01, Direction (0,-30,0), Gravity -10,
## life 40. Per tick: 2 flare01 sprites (scale 1 and 2, light (1, 0.6, 0.4)), 4 BITMAP_BUBBLE sub 1, MoveJump
## (z += G, G -= 1, bounce G = -0.4 G, speed *0.4); CreateBomb at LifeTime 1. It never hits the local hero
## (ZE:98), so it explodes after 40 ticks about 600 units out.
func cast_arrow_bomb(_ctx: Dictionary) -> float:
	var yaw := mon_yaw()
	for dy in [0.0, 20.0, -20.0]:
		var ang := Vector3(0, 0, yaw + dy)
		var o := {"pos": _rot(ang, Vector3(-10, -60, 135)), "angle": ang, "scale": 1.0, "life": 40, "g": -10.0, "speed": 30.0,
			"light": _body(Color(0, 0, 0), 1.0)}
		o["update"] = func(b):
			for sc in [1.0, 2.0]:
				_sprite("flare01", {"pos": b["pos"], "scale": sc, "life": 1, "light": Color(1, 0.6, 0.4),
					"rotation": (Time.get_ticks_msec() * 0.1) * (1.0 if sc == 1.0 else -1.0)})
			for k in 4:
				_bubble(b["pos"] + Vector3(rand_i(-8, 7), rand_i(-8, 7), rand_i(-8, 7)))
			b["pos"].z += b["g"]
			b["g"] -= 1.0
			if b["pos"].z < 0.0:
				b["pos"].z = 0.0
				b["g"] = -0.4 * b["g"]
				b["speed"] *= 0.4
			if b["life"] == 1:
				_bomb(b["pos"])
			b["pos"] += FxLib.forward(ang, b["speed"])
		_model("ArrowBomb01", o)
	return 0.0


## BITMAP_BUBBLE sub 1 (PT:205-213, 4183-4189, 9009-9012): Object8/drop01 64x48 3x3 atlas (cells 0.25), additive,
## LT 30-39, scale 0.12-0.27 (+0.002/tick), jitters +-15*scale in x/y and rises (10..29)*0.3*scale per tick.
func _bubble(pos: Vector3) -> void:
	var o := {"pos": pos, "life": rand_i(30, 39), "scale": rand_i(4, 9) * 0.03, "frame": 0}
	var upd := func(b):
		b["frame"] += 1
		var f: int = b["frame"] % 9
		_cell(b, Rect2((f % 3) * 0.25 + 0.005, (f / 3) * 0.25 + 0.005, 0.24, 0.24))
		var sc: float = b["scale"]
		b["pos"] += Vector3((rand_i(0, 29) - 15) * sc, (rand_i(0, 29) - 15) * sc, rand_i(10, 29) * 0.3 * sc)
		b["scale"] += 0.002
	o["update"] = upd
	upd.call(_sprite("drop01", o, Vector2(1.0, 0.75)))


# ================================================================== always-on looks (MONSTERS.md §4)
## look_<key>() runs once in the monster's LookFx (child FxLib in its unscaled MU frame) and keeps emitting
## every tick while the monster is alive (MoveCharacterVisual, [Z]:5700-6210, 8785-8860, 10547-10566).
var _stopped := false


func on_die() -> void:
	_stopped = true


func set_alpha(a: float) -> void:
	for o in lib.objects:
		if o.has("base_light"):
			o["light"] = o["base_light"] * a


func _every(fn: Callable) -> void:
	lib.every_tick(func(t: int) -> bool:
		if _stopped or not is_instance_valid(mon):
			lib.clear()
			return false
		fn.call(t)
		return true)


## SpawnBoneLight colour (L, 0.6L, 0.4L), L = sin(WorldTime*0.002)*0.3 + 0.7 ([Z]:8785-8795).
func _bone_light() -> Color:
	var l := sin(Time.get_ticks_msec() * 0.002) * 0.3 + 0.7
	return Color(l, 0.6 * l, 0.4 * l)


## A sprite re-created every tick at a bone (the client's per-tick CreateSprite), kept as one persistent node.
func _bone_sprite(tex: String, b: int, offset: Vector3, scale: float, color: Callable, quad := Vector2.ONE) -> void:
	var o := {"pos": bone(b, offset), "scale": scale, "life": 1000000, "light": color.call()}
	o["update"] = func(s):
		if _stopped:
			s["life"] = 0
			return
		s["pos"] = bone(b, offset)
		s["light"] = color.call()
	_sprite(tex, o, quad)


## BITMAP_SMOKE+1 (PT:1676-1712, 7081-7099, 9093-9096): smoke02.tga alpha-blended, ground level, LT 32 (sub 0) /
## 40 (sub 1), scale 0.32-0.63 (+0.08/tick), light LT/32; sub 0 drifts 3 units/tick (*0.9).
func _smoke_ground(pos: Vector3, sub := 0) -> void:
	var life := 32 if sub == 0 else 40
	var a := Vector3(0, 0, rand_i(0, 359))
	_sprite("smoke02", {"pos": pos, "life": life, "scale": rand_i(32, 63) * 0.01, "rotation": rand_f(0, 360),
		"vel": _rot(a, Vector3(0, -3, 0)) if sub == 0 else Vector3.ZERO,
		"update": func(o):
			o["light"] = _grey(o["life"] / 32.0)
			o["scale"] += 0.08
			o["vel"] *= 0.9}, Vector2.ONE, "spr_alpha")


## 1 tick in 4: BITMAP_SMOKE+1 at pos + (+-32, +-32, +-16) (Budge Dragon, Larva, Chain Scorpion: [Z]:6154-6188).
func _look_puffs() -> void:
	_every(func(_t: int):
		if rand_i(0, 3) == 0:
			_smoke_ground(Vector3(rand_i(-32, 31), rand_i(-32, 31), rand_i(-16, 15))))


func look_budge_dragon() -> void:
	_look_puffs()
	_every(func(_t: int):       # attack1, frame <= 4: BITMAP_FIRE sub 1 at bone 7 ([Z]:6155-6162)
		if mon.current_anim() == "attack1" and mon.anim_frame() <= 4.0:
			_fire("Fire01", bone(7, Vector3(0, rand_i(32, 63), 0)), Vector3.ZERO, Color(1, 1, 1), rand_i(10, 13) * 0.01, 24, "grow"))


func look_golden_budge() -> void:
	look_budge_dragon()


func look_larva() -> void:
	_look_puffs()


func look_chain_scorpion() -> void:
	_look_puffs()
	# flare01 at bone 7, (Lum, 0.4 Lum, 0.2 Lum), Lum = (rand%8+2)*0.1 per tick ([Z]:6166-6172, 5710)
	_bone_sprite("flare01", 7, Vector3.ZERO, 1.0, func():
		var l := rand_i(2, 9) * 0.1
		return Color(l, 0.4 * l, 0.2 * l))


func look_yeti() -> void:
	_every(func(_t: int):       # breath: 1 in 4, BITMAP_SMOKE sub 0 at bone 22 "Box03" ([Z]:6196-6205)
		if rand_i(0, 3) == 0:
			_smoke0(bone(22)))


func look_death_gorgon() -> void:
	_every(func(_t: int):       # 10 x BITMAP_FIRE sub 0 at random bones per tick ([Z]:6078-6091)
		for i in 10:
			var p := bone(rand_i(0, mon.skel.get_bone_count() - 1))
			_fire("Fire01", p, Vector3(0, -rand_i(32, 47) * 0.1, 0), Color(1, 1, 1), rand_i(128, 191) * 0.01, 24))


func look_hydra() -> void:     # bone 63 (0,0,20): lightning2 x1 + Shiny03 x4 in the bone light ([Z]:8838-8841)
	_bone_sprite("lightning2", 63, Vector3(0, 0, 20), 1.0, _bone_light)
	_bone_sprite("Shiny03", 63, Vector3(0, 0, 20), 4.0, _bone_light, Vector2(1, 0.125))


func look_vepar() -> void:     # bones 30, 39 (0,0,-5): lightning2 0.5, Spark02 4, Shiny03 2 ([Z]:8842-8849)
	for b in [30, 39]:
		_bone_sprite("lightning2", b, Vector3(0, 0, -5), 0.5, _bone_light)
		_bone_sprite("Spark02", b, Vector3(0, 0, -5), 4.0, _bone_light)
		_bone_sprite("Shiny03", b, Vector3(0, 0, -5), 2.0, _bone_light, Vector2(1, 0.125))


func look_lizard_king() -> void:   # eye lights 42/43 + bones 26, 31, 36, 41 sparks ([Z]:8797-8812, 8850-8860)
	var eye := func():
		return _grey(sin(Time.get_ticks_msec() * 0.002) * 0.3 + 0.8)
	_bone_sprite("eye01", 42, Vector3(5, 0, 0), 1.0, eye, Vector2(1, 0.5))
	_bone_sprite("eye01", 43, Vector3(-5, 0, 0), 1.0, eye, Vector2(1, 0.5))
	for b in [26, 31, 36, 41]:
		_bone_sprite("Spark02", b, Vector3.ZERO, 2.0, _bone_light)
		_bone_sprite("Shiny03", b, Vector3.ZERO, 1.0, _bone_light, Vector2(1, 0.125))


## spawnEffects BITMAP_JOINT_ENERGY sub 2/3 (MSA:244-250; JT:347-356, 3150-3175): eye trails following the
## left / right eye bones, 20 / 8 tails, width 30, JointLaser01, additive white.
func _eye_trails(right: int, left: int) -> void:
	for pair in [[left, 20], [right, 8]]:
		var h := _holder({"pos": bone(pair[0]), "life": 1000000})
		h["update"] = func(o):
			if _stopped:
				o["life"] = 0
				return
			o["pos"] = bone(pair[0])
		_tail_beam("JointLaser01", h, 30.0, pair[1])


## Sand smoke while walking: BITMAP_SMOKE+1 sub 0 at pos + (+-100, +-100, 0) per tick ([Z]:5534-5565).
func _sand_smoke() -> void:
	_every(func(_t: int):
		if mon.current_anim() == "walk":
			_smoke_ground(Vector3(rand_i(-100, 99), rand_i(-100, 99), 0)))


func look_iron_wheel() -> void:
	_eye_trails(8, 9)
	_sand_smoke()


func look_tantalos() -> void:
	_eye_trails(24, 25)
	_sand_smoke()


func look_beam_knight() -> void:
	_eye_trails(8, 9)
	_sand_smoke()
	_every(func(_t: int):       # arm flames: BITMAP_FLAME sub 1 at bones 62 / 77 along 55->62 / 70->77 ([Z]:5944-5967)
		var l := sin(Time.get_ticks_msec() * 0.002) * 0.3 + 0.7
		for pr in [[55, 62], [70, 77]]:
			var p := bone(pr[1])
			var d := (p - bone(pr[0])).normalized()
			_sprite("Flame01", {"pos": p, "life": 15, "scale": 0.2 + rand_i(32, 63) * 0.01, "light": Color(l, 0.5 * l, 0.5 * l),
				"vel": d * rand_f(0.6, 1.05), "rotation": rand_f(0, 360),
				"update": func(o): o["light"] = _cl(o["light"] - Color(0.05, 0.05, 0.05, 0))}))


func look_drakan() -> void:    # flare01 x0.8 (0.1, 0.1, 1) on bones 13-26 and 52-58 ([Z]:10547-10566)
	var blue := func(): return Color(0.1, 0.1, 1)
	for b in range(13, 27) + range(52, 59):
		_bone_sprite("flare01", b, Vector3.ZERO, 0.8, blue)


## Boss aura (not in the client: marks the rarer wave bosses and golden bosses, look.aura = colour): a pulsing
## additive Flare glow on the ground under the boss, plus a few sparks rising around it.
func look_aura() -> void:
	var c: Array = mon.def["look"]["aura"]
	var col := Color(c[0], c[1], c[2])
	var bmin: Array = mon.def.get("box_min", [-80, -80, 0])
	var bmax: Array = mon.def.get("box_max", [80, 80, 150])
	var r: float = clampf(maxf(maxf(-float(bmin[0]), float(bmax[0])), maxf(-float(bmin[1]), float(bmax[1]))), 60.0, 160.0) * float(mon.mu_scale)
	var g := lib.spawn_ground("Flare", {"pos": Vector3(0, 0, 3), "scale": r * 3.0, "life": 1000000, "light": col * 0.6})
	g["update"] = func(o):
		if _stopped:
			o["life"] = 0
			return
		var k: float = 0.45 + 0.2 * sin(Time.get_ticks_msec() * 0.003)
		o["light"] = col * k
		o["rotation"] += 1.0
	_every(func(_t: int):
		if rand_i(0, 2) == 0:
			var a := deg_to_rad(rand_f(0, 360))
			var p: Vector3 = Vector3(cos(a), sin(a), 0) * r * rand_f(0.5, 1.1) + Vector3(0, 0, rand_i(10, 60))
			_sprite("Spark03", {"pos": p, "scale": rand_f(1.5, 3.0), "life": rand_i(16, 28), "light": col,
				"vel": Vector3(0, 0, rand_f(4, 9)),
				"update": func(o): o["light"] = _cl(col * (o["life"] / 20.0))}))


# ================================================================== special deaths (MONSTERS.md §5)
## Stone Golem ([Z]:1516-1525): vanishes at once (no die animation) and throws 8 BigStone01 + 8 BigStone02.
func die_stone_golem() -> void:
	for i in 16:
		_stone(Vector3(0, 0, 50), 0, Color(0, 0, 0), "BigStone01" if i < 8 else "BigStone02")
	mon.vanish()
	lib.after(60, lib.queue_free)


## Ice Monster (BlurSpark.cpp:463-467): when the die animation ends it vanishes into 10 MODEL_ICE_SMALL shards.
func die_ice_monster() -> void:
	var ticks := int(ceil(mon.anim_duration("die") * TPS))
	lib.after(ticks, func():
		for i in 10:
			_stone(Vector3(0, 0, 50), 0, Color(0, 0, 0), "Ice02")
		if is_instance_valid(mon):
			mon.vanish())
	lib.after(ticks + 60, lib.queue_free)


# ================================================================== blood pool (BlurSpark.cpp:458-481, ZzzEffectPointer.cpp)
## CreateBlood at the end of the die action: models with a headBone, except the Ice Queen (the Ice Monster
## vanishes into shards instead, die_ice_monster). 2 x BITMAP_BLOOD pointer (Effect/blood01.tga): at the head bone
## + (+-50, +-50, 0) in its frame, on the ground; random rotation; size 0.8-1.2 tiles (x100 units) growing
## 0.004/tick; light (0.1, 0, 0); LifeTime 50..80, Alpha = LifeTime*0.02 below 50; alpha-tested decal.
const _DECAL := preload("res://shaders/mu_monster_decal.gdshader")

func blood_pool() -> void:
	var hb := int(mon.def.get("head_bone", -1))
	var model := String(mon.def.get("model_file", ""))
	if hb < 0 or model.ends_with("Monster19.bmd") or model.ends_with("Monster16.bmd"):
		lib.queue_free()
		return
	var quad := QuadMesh.new()
	quad.size = Vector2(100, 100)
	for i in 2:
		var p := bone(hb, Vector3(rand_f(-50, 50), rand_f(-50, 50), 0))
		p.z = 1.0                       # on the ground (pet ground y = 0), just above it
		var mi := MeshInstance3D.new()
		mi.mesh = quad
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var m := ShaderMaterial.new()
		m.shader = _DECAL
		m.set_shader_parameter("tex", lib.texture("blood01"))
		m.render_priority = -1
		mi.material_override = m
		lib.add_child(mi)
		var o := {"pos": p, "angle": Vector3(0, 0, -rand_f(0, 360)), "scale": rand_f(0.8, 1.2), "life": 50 + rand_i(0, 30),
			"light": Color(0.1, 0, 0), "alpha": 1.0, "blend": "normal", "age": 0, "vel": Vector3.ZERO, "rotation": 0.0,
			"width": 0.0, "uv_scroll": 0.0, "kind": "model", "node": mi, "mats": [m]}
		o["update"] = func(d):
			d["scale"] += 0.004
			if d["life"] < 50:
				d["alpha"] = d["life"] * 0.02
		lib.objects.append(o)
		lib._apply(o)
	lib.after(90, lib.queue_free)
