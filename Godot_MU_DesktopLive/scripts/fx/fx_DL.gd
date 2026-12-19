## Dark Lord skill effects, rebuilt from the MuMain client numbers in _analysis/fx_specs/MG_DL.md (Dark Lord part).
## MU space: Z up, character at the origin facing -Y (yaw 0). Ticks are 25 Hz client ticks; "tick n" = n ticks after
## the cast packet (AttackTime 1). Target effects use FxClass target_now() (TARGET, default 500 ahead, or the live
## target_node; Fire Burst darts re-read it every tick) and the forward-firing skills turn to target_yaw().
## Extra primitives defined here (no shared-file edits): subtract (RENDER_DARK) models/sprites, an atlas sprite,
## MU joints (crossed-quad ribbons with per-tail rotation, ZzzEffectJoint.cpp) and the weapon blur (CreateWeaponBlur).
extends FxClass

const W_BONE := 33                # Weapon[0].LinkBone (right hand)

static var _shaders := {}

const _HEAD := "shader_type spatial;\nrender_mode unshaded, %s, depth_draw_never, cull_disabled, shadows_disabled;\n"
const _SPRITE_VTX := """
uniform float size_m = 0.64;
uniform float rotation = 0.0;
uniform float aspect = 1.0;
void vertex() {
	vec4 center = MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0);
	float c = cos(rotation), s = sin(rotation);
	vec2 q = mat2(vec2(c, s), vec2(-s, c)) * (VERTEX.xy * vec2(1.0, aspect)) * size_m;
	POSITION = PROJECTION_MATRIX * (center + vec4(q, 0.0, 0.0));
}
"""
const _CODE := {
	# RENDER_DARK / alphaBlendMinus: glBlendFunc(ZERO, ONE_MINUS_SRC_COLOR) -> dst * (1 - src)
	"model_sub": "blend_mul|uniform sampler2D tex : source_color, filter_linear, repeat_enable;\nuniform vec3 color = vec3(1.0);\nuniform vec2 uv_offset = vec2(0.0);\nvoid fragment() { ALBEDO = vec3(1.0) - clamp(texture(tex, UV + uv_offset).rgb * color, 0.0, 1.0); }",
	"sprite_sub": "blend_mul|uniform sampler2D tex : source_color, filter_linear, repeat_disable;\nuniform vec3 color = vec3(1.0);\n" + _SPRITE_VTX + "void fragment() { ALBEDO = vec3(1.0) - clamp(texture(tex, UV).rgb * color, 0.0, 1.0); }",
	"sprite_atlas": "blend_premul_alpha|uniform sampler2D tex : source_color, filter_linear, repeat_disable;\nuniform vec3 color = vec3(1.0);\nuniform vec4 uv_rect = vec4(0.0, 0.0, 1.0, 1.0);\n" + _SPRITE_VTX + "void fragment() { ALBEDO = texture(tex, uv_rect.xy + UV * uv_rect.zw).rgb * color; }",
	# joints / blur: texture * Light * vertex colour, GL_REPEAT
	"rib_add": "blend_premul_alpha|uniform sampler2D tex : source_color, filter_linear, repeat_enable;\nuniform vec3 color = vec3(1.0);\nvoid fragment() { ALBEDO = texture(tex, UV).rgb * color * COLOR.rgb; }",
	"rib_sub": "blend_mul|uniform sampler2D tex : source_color, filter_linear, repeat_enable;\nuniform vec3 color = vec3(1.0);\nvoid fragment() { ALBEDO = vec3(1.0) - clamp(texture(tex, UV).rgb * color * COLOR.rgb, 0.0, 1.0); }",
}


# ================================================================== primitives
## Every shader of this file (FxWarm compiles them before the first cast).
static func warm_shaders() -> Array:
	var out := []
	for k in _CODE:
		out.append(_shader(k))
	return out


static func _shader(kind: String) -> Shader:
	if not _shaders.has(kind):
		var parts: PackedStringArray = String(_CODE[kind]).split("|", true, 1)
		var s := Shader.new()
		s.code = _HEAD % parts[0] + parts[1]
		if parts[0] == "blend_premul_alpha":   # additive light on a transparent window: add colour, keep alpha
			s.code = s.code.replace("void fragment() {", "void fragment() { ALPHA = 0.0;")
		s.code = MuGamma.patch(s.code)
		_shaders[kind] = s
	return _shaders[kind]


## Run fn on client tick n after the cast (n >= 1). Timer spawns are updated in the same tick, so give them life+1.
func _at(n: int, fn: Callable) -> void:
	lib.after(maxi(n - 1, 0), fn)


func _reshade(o: Dictionary, kind: String) -> Dictionary:
	for m in o["mats"]:
		var t = m.get_shader_parameter("tex")
		m.shader = _shader(kind)
		m.set_shader_parameter("tex", t)
	lib._apply(o)
	return o


func _model(name: String, o: Dictionary, blend := "add") -> Dictionary:
	if blend == "normal":
		o["blend"] = "normal"
	var r := lib.spawn_model(name, o)
	return _reshade(r, "model_sub") if blend == "sub" else r


func _sprite(tex: String, o: Dictionary, kind := "") -> Dictionary:
	var r := lib.spawn_sprite(tex, o)
	if kind != "":
		_reshade(r, kind)
		var t := lib.texture(tex)
		for m in r["mats"]:
			m.set_shader_parameter("aspect", float(t.get_height()) / float(t.get_width()) if t else 1.0)
	return r


## Object drawn by our own ImmediateMesh (joints, blur). Redrawn from its update.
func _custom(kind: String, tex: String, o: Dictionary) -> Dictionary:
	o = lib._defaults(o)
	o["kind"] = "custom"
	var mi := MeshInstance3D.new()
	mi.mesh = ImmediateMesh.new()
	mi.extra_cull_margin = 4000.0
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var m := ShaderMaterial.new()
	m.shader = _shader(kind)
	m.set_shader_parameter("tex", lib.texture(tex))
	m.render_priority = 4
	mi.material_override = m
	lib.add_child(mi)
	o["node"] = mi
	o["mats"] = [m]
	lib.objects.append(o)
	lib._apply(o)
	return o


## MU joint: o.tails = [[pos, Basis], ...] newest first. Each tail is a cross of two quads spanning the tail's local
## X and local Z by +-width/2 (SetNewestTail). o.u_of(j, n) -> U, optional o.col_of(j, n) -> vertex colour.
func _draw_ribbon(o: Dictionary) -> void:
	var im: ImmediateMesh = o["node"].mesh
	im.clear_surfaces()
	var tails: Array = o["tails"]
	var n := tails.size()
	if n < 2:
		return
	var w := float(o["width"]) * 0.5
	for face in 2:
		im.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
		for j in n:
			var p: Vector3 = tails[j][0]
			var b: Basis = tails[j][1]
			var ax: Vector3 = (b.x if face == 0 else b.z) * w
			var u: float = o["u_of"].call(j, n)
			var c: float = o["col_of"].call(j, n) if o.has("col_of") else 1.0
			im.surface_set_color(Color(c, c, c))
			im.surface_set_uv(Vector2(u, 0))
			im.surface_add_vertex(p - ax)
			im.surface_set_color(Color(c, c, c))
			im.surface_set_uv(Vector2(u, 1))
			im.surface_add_vertex(p + ax)
		im.surface_end()


## Basis whose local -Y points along dir (MU "forward"), for joints laid between two points.
static func _dir_basis(dir: Vector3) -> Basis:
	var y := -dir.normalized()
	var x := y.cross(Vector3(0, 0, 1))
	if x.length() < 0.01:
		x = Vector3(1, 0, 0)
	x = x.normalized()
	return Basis(x, y, x.cross(y))


## CreateWeaponBlur, BlurType 1 / BITMAP_BLUR+2 (motion_blur_r), Light (1,1,1), Glow: segment bone33*(0,-20,0) ..
## bone33*(0,-120,0), sampled while from_tick <= tick <= to_tick. The client pushes 10 sub-samples per frame into 30
## slots (~3 ticks of motion); here one sample per tick, 4 kept and subdivided. U = seg/N, V 1 at P1, fade (N-j)/N.
func _weapon_trail(from_tick: int, to_tick: int) -> void:
	var o := _custom("rib_add", "motion_blur_r", {"life": to_tick + 6, "samples": []})
	o["update"] = func(d: Dictionary) -> void:
		var s: Array = d["samples"]
		if d["age"] >= from_tick and d["age"] <= to_tick:
			s.push_front([bone_point(W_BONE, Vector3(0, -20, 0)), bone_point(W_BONE, Vector3(0, -120, 0))])
		elif not s.is_empty():
			s.pop_back()
		while s.size() > 4:
			s.pop_back()
		var im: ImmediateMesh = d["node"].mesh
		im.clear_surfaces()
		if s.size() < 2:
			return
		var pts: Array = []
		for i in s.size() - 1:
			for k in 4:
				var t := k / 4.0
				pts.append([s[i][0].lerp(s[i + 1][0], t), s[i][1].lerp(s[i + 1][1], t)])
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


## Display density (FxLib.density, 30 % above the client): n client spawns -> FxLib.dense(n); a single spawn
## gets an extra one with probability density - 1, so the average is n * density for every n.
func _dn(n: int) -> int:
	if n == 1:
		return 2 if lib.rng.randf() < FxLib.density - 1.0 else 1
	return FxLib.dense(n)


# ------------------------------------------------------------------ MU angle maths (AngleMath.cpp)
static func _turn(a: float, target: float, d: float) -> float:          # TurnAngle2 / StepTowardsAngle
	var delta := fposmod(target - a + 180.0, 360.0) - 180.0
	if absf(delta) <= d:
		return fposmod(target, 360.0)
	return fposmod(a + signf(delta) * d, 360.0)


static func _create_angle(x1: float, y1: float, x2: float, y2: float) -> float:
	var dx := x2 - x1
	var dy := y2 - y1
	if absf(dx) < 1e-6 and absf(dy) < 1e-6:
		return 0.0
	return fposmod(rad_to_deg(atan2(dx, -dy)), 360.0)


## MoveHumming (ZzzAI.cpp:46): yaw and pitch turn toward target by at most `turn` degrees.
static func _humming(o: Dictionary, target: Vector3, turn: float) -> void:
	var a: Vector3 = o["angle"]
	var p: Vector3 = o["pos"]
	a.z = _turn(a.z, _create_angle(p.x, p.y, target.x, target.y), turn)
	var dist := Vector2(p.x - target.x, p.y - target.y).length()
	a.x = _turn(a.x, 360.0 - _create_angle(p.z, dist, target.z, 0.0), turn)
	o["angle"] = a


# ------------------------------------------------------------------ shared particles
## BITMAP_EXPLOTION sub 0: LifeTime 20, frame (20-LifeTime)/2 of a 4x4 atlas, Glow, 256 px * scale.
func _explosion(p: Vector3, scale: float, light: Color, in_tick := true) -> void:
	var o := _sprite("Explotion01", {"pos": p, "scale": scale, "light": light, "life": 20 + (1 if in_tick else 0)}, "sprite_atlas")
	o["update"] = func(d: Dictionary) -> void:
		var f := clampi(int((20 - int(d["life"])) / 2), 0, 15)
		for m in d["mats"]:
			m.set_shader_parameter("uv_rect", Vector4((f % 4) * 0.25, (f / 4) * 0.25, 0.25, 0.25))
	o["update"].call(o)


# ================================================================== Fire Burst (AT_SKILL_FIREBURST 61)
## PLAYER_ATTACK_STRIKE 80 @0.25; impact on tick 12 (frame 3, AttackStage forces AttackTime 15).
func cast_fire_burst(_s: Dictionary) -> void:
	_weapon_trail(12, 24)
	_at(12, func() -> void:
		var p := bone_point(0, Vector3(40, 0, 10))
		var ty := target_yaw()           # TARGET_H: target BoundingBoxMax[2] stand-in (aim heights h and h/2)
		_pier_dart(p, ty + 90.0, Vector3(0, 0, TARGET_H))
		_pier_dart(p, ty, Vector3(0, 0, TARGET_H * 0.5))
		_pier_dart(p, ty - 90.0, Vector3(0, 0, TARGET_H * 0.5))
		# MODEL_DARKLORD_SKILL sub 0/1: world-fixed (45, +-45, 0), scale 0.2, Light (1,0.6,0.3), 10 ticks
		for a in [Vector3(45, 45, 0), Vector3(45, -45, 0)]:
			lib.spawn_model("DarkLordSkill", {"pos": p, "angle": a, "scale": 0.2, "light": Color(1, 0.6, 0.3), "life": 11})
	)


## MODEL_PIER_PART sub 0: homing dart (MoveHandlers.cpp:5646-5685). Mesh 0 m_Piercing.tga, alpha-test, scale 1.2.
func _pier_dart(p: Vector3, yaw: float, off: Vector3) -> void:
	var o := _model("PierPart", {"pos": p, "angle": Vector3(0, 0, yaw), "scale": 1.2, "life": 21, "meshes": [0],
		"g": 2.0, "v": 10.0}, "normal")
	o["update"] = func(d: Dictionary) -> void:
		var tp := target_now() + off
		var mu_life := int(d["life"]) + 1
		var i := 1
		while i < float(d["g"]):
			var a: Vector3 = d["angle"]
			if lib.rng.randi() % 2 == 0:
				a.x = a.x + 20.0 if a.x < -90.0 else a.x - 20.0
				d["angle"] = a
			_humming(d, tp, float(d["v"]))
			d["v"] = float(d["v"]) + 0.4 + (0.1 if mu_life < 10 else 0.0)
			d["pos"] = d["pos"] + FxLib.forward(d["angle"], 26.0)
			_pier_puff(d["pos"], d["angle"], mu_life)
			i += 1
		d["g"] = float(d["g"]) + 0.1


## MODEL_PIER_PART sub 1: stationary puff (mesh 1 m_Piercing02), Alpha (20-LifeTime)/5 (clamped), fades below
## LifeTime 5; spawns one BITMAP_FIRE+1 particle.
func _pier_puff(p: Vector3, a: Vector3, mu_life: int) -> void:
	var o := _model("PierPart", {"pos": p, "angle": a, "scale": 0.5, "life": mu_life, "meshes": [1],
		"alpha": clampf((20.0 - mu_life) / 5.0, 0.0, 1.0)}, "normal")
	o["update"] = func(d: Dictionary) -> void:
		if d["life"] < 5:
			d["alpha"] = float(d["alpha"]) / 1.3
	for k in _dn(1):
		_fire_particle(p, a)


## BITMAP_FIRE+1 sub 0 (Fire02, 64 px): LifeTime 12, forward 9.6-11.7 *1.05/tick, Scale 0.8 += Gravity (+0.02/tick),
## rises Gravity*20, Light = LifeTime*0.2.
func _fire_particle(p: Vector3, a: Vector3) -> void:
	var o := _sprite("Fire02", {"pos": p, "scale": 0.8, "life": 12, "rotation": float(rand_i(0, 359)),
		"pv": Vector3(0, -rand_i(32, 39) * 0.3, 0), "ang": a, "g": 0.0, "light": Color(1, 1, 1)})
	o["update"] = func(d: Dictionary) -> void:
		var q: Vector3 = d["pos"] + FxLib.angle_basis(d["ang"]) * d["pv"]
		d["g"] = float(d["g"]) + 0.02
		d["scale"] = float(d["scale"]) + float(d["g"])
		d["pv"] = d["pv"] * 1.05
		q.z += float(d["g"]) * 20.0
		d["pos"] = q
		var l := minf(float(d["life"]) * 0.2, 1.0)    # vertex colour packing clamps the overbright Light
		d["light"] = Color(l, l, l)


# ================================================================== Earthshake (AT_SKILL_EARTHSHAKE 62)
## Horse-driven in the client (UpdateDarkHorseSkill, GOBoid.cpp:912-950). On foot here: the rider action 87 is a
## seated pose (root ~210 vs ~105 standing), so the DL raises the scepter (PLAYER_SKILL_WEAPON1 148, catalog action)
## and at tick 16 strikes (PLAYER_ATTACK_STRIKE 80, frame 3 = tick 28 = the fury impact, with its strike blur).
## The horse's ground effects are spawned at his feet on the horse timeline (tick n = horse WeaponLevel n): shock waves n=1,11,21,31; fury strike n=19 (impact n=28, cracks
## n=29); ground stones n=25 (r150) and n=27 (r300). No camera shake (SetEarthQuakeAt), no horse blur.
func cast_earthshake(_s: Dictionary) -> void:
	_at(16, func() -> void:
		ch.play(80, false)
	)
	_weapon_trail(28, 40)
	for n in [1, 11, 21, 31]:
		_at(n, _shock_wave)
	_at(28, _fury_impact)              # MODEL_SKILL_FURY_STRIKE Kind 2 made at n=19; invisible swing; LifeTime 11
	_at(25, _ground_stones.bind(150.0))
	_at(27, _ground_stones.bind(300.0))


## BITMAP_SHOCK_WAVE sub 0: terrain decal, Scale 20 cells (2000 units) shrinking 1 cell/tick; gone at <= 0.
func _shock_wave() -> void:
	var o := lib.spawn_ground("Shockwave", {"pos": Vector3(0, 0, 2), "scale": 2000.0, "life": 31, "sw": 20.0})
	o["update"] = func(d: Dictionary) -> void:
		d["sw"] = float(d["sw"]) - 1.0
		d["scale"] = maxf(float(d["sw"]), 0.001) * 100.0


## Fury strike impact (MoveHandlers.cpp:2982-3087). The Kind 2 swing puts StartPosition ~112 ahead, -25 on X.
func _fury_impact() -> void:
	var sp := Vector3(-25, -112, 0)
	_explosion(sp + Vector3(0, 0, 25), 0.5, Color(1, 1, 1))
	var base := sp + Vector3(0, 0, -2)       # z = terrain + 25 - 27
	_eq(3, base, Vector3.ZERO, 1.5)
	_eq(1, base, Vector3.ZERO, 1.5)
	_eq(2, base, Vector3.ZERO, 1.5)
	var st := rand_i(0, 99)
	var n_debris := _dn(5)                     # ground debris ring (client 5 at 72 deg)
	for i in n_debris:
		var p := sp + FxLib.angle_basis(Vector3(0, 0, st + 360.0 / n_debris * i)) * Vector3(0, rand_i(100, 249), 0)
		p.z = 3.0
		var sc := rand_i(40, 89) / 100.0
		var ang := Vector3(0, 0, 45 + rand_i(-15, 14))
		_eq(4, p, ang, sc)
		_eq(5, p, ang, sc)
	_at(1, _fury_cracks.bind(sp))


## LifeTime 10: 5 crack chains x 4 steps of 85-99 units; turn +,-,+,random by 50-79; +7/+8 at each step end.
func _fury_cracks(sp: Vector3) -> void:
	var pos := [sp, sp, sp, sp, sp]
	var ang := [0.0, 0.0, 0.0, 0.0, 0.0]
	var count := 0
	for j in 4:
		var step := Vector3(0, rand_i(85, 99), 0)
		if j >= 3:
			count = lib.rng.randi() % 1000
		for i in 5:
			var r := rand_i(50, 79)
			ang[i] += r if count % 2 == 0 else -r
			var yaw: float = ang[i] + i * rand_i(62, 71)
			var p: Vector3 = pos[i] + FxLib.angle_basis(Vector3(0, 0, yaw)) * step
			p.z = 3.0
			pos[i] = p
			_eq(7, p, Vector3(0, 0, yaw + 270.0), 1.0)
			_eq(8, p, Vector3(0, 0, yaw + 270.0), 1.0)
		count += 1


const _EQ_LIFE := {1: 35, 2: 20, 3: 35, 4: 35, 5: 40, 7: 40, 8: 40}
const _EQ_SINK := {1: 10, 2: 5, 3: 13, 4: 10, 5: 15, 7: 10, 8: 15}

## MODEL_SKILL_FURY_STRIKE+k sub-effects (ZzzEffect.cpp:6261-6417): stationary, BlendMeshLight ramps, sink 0.5/tick.
func _eq(k: int, p: Vector3, a: Vector3, sc: float) -> void:
	var o := _model("EarthQuake0%d" % k, {"pos": p, "angle": a, "scale": sc, "life": int(_EQ_LIFE[k]) + 1},
		"normal" if k == 3 else "add")
	o["update"] = func(d: Dictionary) -> void:
		var lt := int(d["life"]) + 1          # client LifeTime before its decrement
		var bml := 1.0
		match k:
			1, 4, 7:
				bml = lt * 0.1 / 3.0
			2:
				bml = (20 - lt) * 0.1 if lt >= 10 else lt * 0.1
			5, 8:
				bml = (40 - lt) * 0.1 if lt >= 30 else lt * 0.1
		if k != 3:
			d["light"] = Color(bml, bml, bml)
		if k in [2, 5, 8]:
			d["uv_off"] = Vector2(-lt * 0.01, 0)
		if lt < int(_EQ_SINK[k]):
			var q: Vector3 = d["pos"]
			q.z -= 0.5
			d["pos"] = q
	o["update"].call(o)


## 6 MODEL_GROUND_STONE(2) on a ring (random start angle, +60 each). The exported BMD is the frame-0 pose (buried);
## the client's own animation (0.3 keys/tick) lifts bone 0 by 112 / 174 units in key 1, emulated as a z lift.
func _ground_stones(r: float) -> void:
	var a0 := rand_i(0, 359)
	var n_st := _dn(6)                         # client 6 at 60 deg
	for k in n_st:
		var p := FxLib.angle_basis(Vector3(0, 0, a0 + 360.0 / n_st * k)) * Vector3(0, -r, 0)
		var two := rand_i(0, 1) == 1
		var nm := "GroundStone2" if two else "GroundStone"
		var sc := (1.0 if two else 1.2) + rand_i(0, 29) / 100.0
		var lift := (174.0 if two else 112.0) * sc
		var ang := Vector3(0, 0, rand_i(0, 359))
		var body := _model(nm, {"pos": p, "angle": ang, "scale": sc, "life": 41, "meshes": [0]}, "normal")
		var glow := _model(nm, {"pos": p, "angle": ang, "scale": sc, "life": 41, "meshes": [1]})
		body["update"] = func(d: Dictionary) -> void:
			var f := float(d["age"]) * 0.3
			var z := lift * minf(f, 1.0) - (3.0 * sc if f >= 1.0 and int(f) % 2 == 1 else 0.0)
			d["pos"] = p + Vector3(0, 0, z)
			glow["pos"] = d["pos"]
			var lt := int(d["life"]) + 1
			if lt > 32 and lt < 37:
				for s_i in _dn(1):
					_stone_smoke(d["pos"] + Vector3(60, -60, 50))
			if lt < 8:
				d["alpha"] = float(d["alpha"]) / 1.3
				glow["light"] = glow["light"] * 0.5


## BITMAP_SMOKE sub 11 (not expanded in the spec): Glow smoke01, scale 2.0, Light (1,0.8,0.6); drifts up and fades.
func _stone_smoke(p: Vector3) -> void:
	var o := _sprite("smoke01", {"pos": p, "scale": 2.0, "life": 20, "light": Color(1, 0.8, 0.6) * 0.6,
		"rotation": float(rand_i(0, 359)), "vel": Vector3(0, 0, 2)})
	o["update"] = func(d: Dictionary) -> void:
		d["light"] = Color(1, 0.8, 0.6) * (0.6 * float(d["life"]) / 20.0)
		d["scale"] = float(d["scale"]) + 0.03


# ================================================================== Fire Scream (AT_SKILL_FIRE_SCREAM 78)
## PLAYER_ATTACK_STRIKE 80; no AttackStage case, impact on tick 14 (ZzzCharacter.cpp:4524-4559). The client also
## re-issues SetAction(80) at impact; not replayed here (same action already running).
func cast_fire_scream(_s: Dictionary) -> void:
	_weapon_trail(12, 24)
	_at(14, func() -> void:
		var ty := target_yaw()
		_scream(Vector3.ZERO, ty)
		_scream(FxLib.angle_basis(Vector3(0, 0, ty + 10)) * Vector3(80, 0, 0), ty + 10.0)
		_scream(FxLib.angle_basis(Vector3(0, 0, ty - 10)) * Vector3(-80, 0, 0), ty - 10.0)
	)


## MODEL_DARK_SCREAM (chainring3, alpha-test, 0.9 -0.04/tick) + MODEL_DARK_SCREAM_FIRE (Glow, 2.3 -0.14/tick):
## LifeTime 19, 35 units/tick forward on the ground (z = 3), one BITMAP_FLAME sub 8 per tick each;
## DARK_SCREAM also drags a BITMAP_JOINT_FORCE sub 7 ribbon (Inferno, width 150).
func _scream(base: Vector3, yaw: float) -> void:
	var a := Vector3(0, 0, yaw)
	var p := base + FxLib.angle_basis(a) * Vector3(-10, -60, 135)
	var v := FxLib.forward(a, 35.0)
	var upd := func(d: Dictionary) -> void:
		d["scale"] = float(d["scale"]) - float(d["shrink"])
		if d["scale"] < 0.1:
			d["scale"] = 0.0
		var q: Vector3 = d["pos"]
		q.z = 3.0
		d["pos"] = q
		for k in _dn(1):
			_flame(q, a, (float(d["scale"]) - 0.4) * 3.5)
	var fire := _model("darkfirescrem01", {"pos": p, "angle": a, "scale": 2.3, "shrink": 0.14, "life": 20, "vel": v})
	fire["update"] = upd
	var ring := _model("darkfirescrem02", {"pos": p, "angle": a, "scale": 0.9, "shrink": 0.04, "life": 20, "vel": v}, "normal")
	ring["update"] = upd
	# BITMAP_JOINT_FORCE sub 7 (ZzzEffectJoint.cpp:2437-2449, 6487-6506)
	var h := Vector3(p.x, p.y, 3.0)
	var j := _custom("rib_add", "inferno", {"life": 21, "width": 150.0, "head": h, "jv": 10.0, "jd": 1.0,
		"tails": [[h, FxLib.angle_basis(a)]]})
	j["u_of"] = func(jj: int, n: int) -> float: return float(n - jj) / 12.0
	j["update"] = func(d: Dictionary) -> void:
		var hh: Vector3 = d["head"] + FxLib.forward(a, float(d["jv"]))
		hh.z = 3.0
		d["head"] = hh
		d["jv"] = float(d["jv"]) + float(d["jd"])
		d["jd"] = float(d["jd"]) + (3.5 if int(d["age"]) == 1 else 0.5)
		if d["tails"].size() < 12:
			d["tails"].push_front([hh, FxLib.angle_basis(a)])
		if int(d["life"]) + 1 < 5:
			d["light"] = d["light"] / 1.3
		_draw_ribbon(d)


## BITMAP_FLAME sub 8 (Flame01 64 px, Glow): LifeTime 33, rises Gravity/2, shrinks Gravity/95, Light /1.007.
func _flame(p: Vector3, a: Vector3, call_scale: float) -> void:
	var s := call_scale - rand_i(0, 19) / 100.0
	if s <= 0.0:
		return                                 # dies on its first move in the client
	var dd := rand_i(0, 1) * 0.5 * s
	var q := p + Vector3(dd, dd, 0)
	var g := (rand_i(0, 99) / 100.0 + 1.8) * s
	var f := (rand_i(0, 19) / 10.0 - 1.0) * s if rand_i(0, 9) < 7 else 0.0
	var o := _sprite("Flame01", {"pos": q, "scale": s, "life": 33, "rotation": float(rand_i(-180, 179)),
		"vel": FxLib.angle_basis(a) * Vector3(0, f, 0), "light": Color(1, 1, 1)})
	o["update"] = func(d: Dictionary) -> void:
		var r: Vector3 = d["pos"]
		d["rotation"] = float(d["rotation"]) + (2.0 if r.x > q.x else -2.0)
		r.z += g * 0.5
		d["pos"] = r
		d["scale"] = float(d["scale"]) - g / 95.0
		if d["scale"] <= 0.0:
			d["life"] = 0
		d["light"] = d["light"] / 1.007


# ================================================================== Chaotic Diseier (AT_SKILL_CHAOTIC_DISEIER 238)
## PLAYER_ATTACK_STRIKE 80; everything spawns on receipt (tick 0, WSclient.cpp:5243-5270).
func cast_chaotic_diseier(_s: Dictionary) -> void:
	_weapon_trail(12, 24)
	# 5 x BITMAP_SHINY+6 sub 3 emitters, 24 ticks: one Subtract shiny05 (scale 2.0, Light 0.5) per emitter per tick
	# at a random caster bone + 20 forward (client emits per rendered frame; ported per tick as the spec advises)
	lib.every_tick(func(i: int) -> bool:
		if i >= 24:
			return false
		for e in _dn(5):
			var b := rand_i(0, ch.skel.get_bone_count() - 1)
			_sprite("shiny05", {"pos": bone(b) + FxLib.forward(Vector3.ZERO, 20.0), "scale": 2.0,
				"light": Color(0.5, 0.5, 0.5), "life": 2, "rotation": 0.0}, "sprite_sub")
		return true
	)
	var ty := target_yaw()
	for k in _dn(8):
		_ghost(ty)
	_bomb(target_now())


## BITMAP_2LINE_GHOST sub 0 joint. Source quirk: the spawn spread is on world X only; the intended caster-relative X
## is used here (identical for the viewer's yaw 0), turned to the target yaw.
func _ghost(yaw: float) -> void:
	var p := FxLib.angle_basis(Vector3(0, 0, yaw)) * Vector3(-119 + rand_i(0, 239), 0, 0) + Vector3(0, 0, 49 + rand_i(0, 59))
	var desair := rand_i(0, 2) < 2
	var lt := 0.5 if desair else 1.0
	var j := _custom("rib_sub", "2line_gost", {"life": 67 if rand_i(0, 1) == 0 else 75, "width": 20.0 + rand_i(1, 200),
		"head": p, "ang": Vector3(0, 0, yaw), "jv": 40.0 + rand_i(0, 19), "light": Color(lt, lt, lt),
		"tails": [[p, Basis.IDENTITY]]})
	j["u_of"] = func(jj: int, n: int) -> float: return float(n - jj) / 25.0
	j["update"] = func(d: Dictionary) -> void:
		var a: Vector3 = d["ang"]
		a.z += 10.0 if (int(d["life"]) + 1) % 16 <= 7 else -10.0
		d["ang"] = a
		d["head"] = d["head"] + FxLib.forward(a, float(d["jv"]))
		var t: Array = d["tails"]
		t.push_front([d["head"], FxLib.angle_basis(a)])
		while t.size() > 26:
			t.pop_back()
		for k in _dn(1):
			_smoke59(d["head"])
		_draw_ribbon(d)
	if desair:
		# MODEL_DESAIR (Subtract, scale 1.4, LifeTime 52) rides the joint head; MODEL_FEATHER 2/3 when LifeTime%10==0
		var m := _model("desair", {"pos": p, "scale": 1.4, "life": 52}, "sub")
		m["update"] = func(d: Dictionary) -> void:
			d["pos"] = j["head"]
			d["angle"] = j["ang"]
			if (int(d["life"]) + 1) % 10 == 0:
				for k in _dn(2):
					_feather(d["pos"])


## BITMAP_SMOKE sub 59: Subtract smoke01, LifeTime 40, Scale 0.64-1.27 +0.09/tick, Light (LifeTime/40)*0.9.
func _smoke59(p: Vector3) -> void:
	var o := _sprite("smoke01", {"pos": p, "scale": rand_i(64, 127) / 100.0, "life": 40, "rotation": float(rand_i(0, 359)),
		"light": Color(0.9, 0.9, 0.9)}, "sprite_sub")
	o["update"] = func(d: Dictionary) -> void:
		var l := float(d["life"]) / 40.0 * 0.9
		d["light"] = Color(l, l, l)
		d["scale"] = float(d["scale"]) + 0.09


## MODEL_FEATHER sub 2/3 (darkwing_hetachi, Subtract): +-40 jitter, LifeTime 100, Alpha 0.6-0.78, random tumble
## (-5..4 deg/tick per axis), Light/Alpha/Scale *0.97 per tick. The int-truncated drift is 0, so no translation.
func _feather(p: Vector3) -> void:
	var spin := Vector3(rand_i(-5, 4), rand_i(-5, 4), rand_i(-5, 4))
	var o := _model("darkwing_hetachi", {"pos": p + Vector3(rand_i(-40, 40), rand_i(-40, 40), rand_i(-40, 40)),
		"angle": Vector3(rand_i(0, 359), rand_i(0, 359), rand_i(0, 359)), "scale": 1.4 * (1.0 + rand_i(-10, 9) * 0.03),
		"life": 100, "alpha": rand_i(60, 78) / 100.0}, "sub")
	o["update"] = func(d: Dictionary) -> void:
		d["light"] = d["light"] * 0.97
		d["alpha"] = float(d["alpha"]) * 0.97
		d["scale"] = float(d["scale"]) * 0.97
		d["angle"] = d["angle"] + spin


## CreateBomb (local hero with a target): 20 BITMAP_SPARK sub 2 + 1 BITMAP_EXPLOTION (Light 0.7, scale 1.0), z+80.
func _bomb(at: Vector3) -> void:
	var p := at + Vector3(0, 0, 80)
	for i in _dn(20):
		_spark(p)
	_explosion(p, 1.0, Color(0.7, 0.7, 0.7), false)


## BITMAP_SPARK sub 2: Spark02 is a 4x4 streak texture, drawn here as a short velocity-aligned beam.
## The source applies the velocity twice (rotated at create and again in MovePosition); used once here.
func _spark(p: Vector3) -> void:
	var sc := 2.0 * rand_f(0.4, 0.7)
	var v := FxLib.angle_basis(Vector3(rand_i(150, 209), 0, rand_i(0, 359))) * Vector3(0, 3.0 * rand_f(2.0, 3.9), 0)
	var o := lib.spawn_batch_beam("Spark02", {"pos": p, "life": rand_i(24, 39), "width": 3.0 * sc, "sv": v,
		"g": float(rand_i(6, 21)), "points": PackedVector3Array([p, p - v * 2.0]), "tex_len": 1000.0})
	o["update"] = func(d: Dictionary) -> void:
		var q: Vector3 = d["pos"] + d["sv"]
		q.z += float(d["g"])
		d["g"] = float(d["g"]) - 2.0
		if q.z < 0.0:
			q.z = 0.0
			d["g"] = -0.6 * float(d["g"])
			d["life"] = int(d["life"]) - 4
		d["pos"] = q
		var l := minf(float(d["life"]) / 16.0, 1.0)
		d["light"] = Color(l, l, l)
		var tail: Vector3 = q - d["sv"] * 2.0 - Vector3(0, 0, float(d["g"]))
		d["points"] = PackedVector3Array([q, tail])


# ================================================================== Electric Spike (AT_SKILL_THUNDER_STRIKE 65)
## PLAYER_SKILL_FLASH 152 @0.4, halved while 1 < frame < 3 (ZzzCharacter.cpp:2473-2486, non-party caster), so
## frame 1.2 at tick 3, 3.0 at tick 12, 5.5 at tick 19. Gathering ticks 3-4 (frame 1.2-1.6), FLARE_FORCE impact
## tick 19 (frame >= 5.5), weapon flashes ticks 22-24 (frame 7-8).
func cast_electric_spike(_s: Dictionary) -> void:
	lib.every_tick(func(_i: int) -> bool:
		if ch.action_id != 152:
			return false
		var f: float = ch.action_t * ch.action_kps
		if f > 1.0 and f < 3.0:
			ch.action_t -= FxLib.TICK * 0.5
		return f < 3.5
	)
	_at(3, _gathering)
	_at(4, _gathering)
	_at(19, _flare_force)
	for n in [22, 23, 24]:
		_at(n, _weapon_flash)


## BITMAP_GATHERING sub 2 (MoveHandlers.cpp:1611-1660): 20 ticks at bone 33 + (0,0,10); per tick 3 random points at
## radius 120: a SHINY+1 sprite (Shiny02, scale 1.6-3.0) and, on even LifeTime, a JOINT_THUNDER sub 3 bolt
## (scale 10) from the point into the hand (sub 3 is not expanded in the spec: a 4-tick jagged bolt).
func _gathering() -> void:
	lib.every_tick(func(i: int) -> bool:
		if i >= 20:
			return false
		var c := bone(W_BONE) + Vector3(0, 0, 10)
		for k in _dn(3):
			var pt := c + Vector3(rand_f(-1, 1), rand_f(-1, 1), rand_f(-1, 1)).normalized() * 120.0
			if (20 - i) % 2 == 0:
				_bolt(pt, c, 10.0, 5)
			_sprite("Shiny02", {"pos": c, "scale": rand_i(8, 15) * 0.2, "life": 2, "rotation": float(rand_i(0, 359))})
		return true
	)


func _bolt(a: Vector3, b: Vector3, width: float, life: int) -> void:
	var o := _custom("rib_add", "JointThunder01", {"life": life, "width": width})
	o["u_of"] = func(j: int, n: int) -> float: return float(j) / float(n - 1)
	o["update"] = func(d: Dictionary) -> void:
		var t: Array = []
		var bs := _dir_basis(b - a)
		for k in 6:
			var q := a.lerp(b, k / 5.0)
			if k > 0 and k < 5:
				q += Vector3(rand_f(-1, 1), rand_f(-1, 1), rand_f(-1, 1)) * 12.0
			t.push_front([q, bs])
		d["tails"] = t
		_draw_ribbon(d)
	o["update"].call(o)


## BITMAP_FLARE_FORCE sub 0 spawner (ZzzEffect.cpp:2905-2916): CalcAddPosition (0,-90,-50), joints +150 z.
## The line runs along the caster's facing, turned here to target_yaw().
func _flare_force() -> void:
	var ty := target_yaw()
	var start := FxLib.angle_basis(Vector3(0, 0, ty)) * Vector3(0, -90, -50) + Vector3(0, 0, 150)
	_flare(start, 0, 250.0, ty)
	for sub in [1, 2, 3, 4]:
		_flare(start, sub, 100.0, ty)


## FLARE_FORCE joints (ZzzEffectJoint.cpp:2560-2733): JointThunder01 Glow ribbons, LifeTime 20 (+delay), Light
## (1,0.8,1) /1.3 per tick below LifeTime 10. Per tick MultiUse-1 steps (0,2,4,...): tail, advance 3,5,7.. forward,
## until 29 tails (~960 units). Subs 1-4 corkscrew around the axis: roll -20/step, radius 80 -2.5/step;
## subs 1/2 delayed 2-4 ticks, subs 3/4 mirrored. U = (NumTails-j)/14 - scroll(1/s), colour (NumTails-1-j)/30*2.
func _flare(start: Vector3, sub: int, width: float, yaw := 0.0) -> void:
	var delay := 2 + rand_i(0, 2) if sub in [1, 2] else 0
	var A := Vector3(0, 0, yaw)
	var tp := Vector2(80.0, 180.0 if sub in [1, 3] else -180.0)
	var head := start
	if sub != 0:
		head = start + FxLib.angle_basis(Vector3(80, tp.y, A.z)) * Vector3(0, 0, 80)
	var o := _custom("rib_add", "JointThunder01", {"life": 21 + delay, "width": width, "light": Color(1, 0.8, 1),
		"tails": [], "sp": start, "head": head, "jv": -3.0, "mu": 1, "delay": delay, "tp": tp})
	o["u_of"] = func(j: int, n: int) -> float: return float(n - j) / 14.0 - float(Time.get_ticks_msec() % 1000) * 0.001
	o["col_of"] = func(j: int, n: int) -> float: return float(n - 1 - j) / 30.0 * 2.0
	o["update"] = func(d: Dictionary) -> void:
		var t: Array = d["tails"]
		if int(d["delay"]) > 0:
			d["delay"] = int(d["delay"]) - 1
		elif t.size() < 29:
			for k in range(1, int(d["mu"])):
				t.push_front([d["head"], FxLib.angle_basis(A)])
				d["sp"] = d["sp"] + FxLib.angle_basis(A) * Vector3(0, float(d["jv"]), 0)
				if sub == 0:
					d["head"] = d["sp"]
				else:
					var q: Vector2 = d["tp"]
					q.y -= 20.0
					var off := FxLib.angle_basis(Vector3(0, q.y, A.z)) * Vector3(0, 0, q.x)
					d["head"] = d["sp"] + off if sub in [1, 2] else d["sp"] - off
					q.x -= 2.5
					d["tp"] = q
				d["jv"] = float(d["jv"]) - 2.0
				if t.size() >= 29:
					break
			d["mu"] = int(d["mu"]) + 2
		if int(d["life"]) + 1 < 10:
			d["light"] = d["light"] / 1.3
		_draw_ribbon(d)


## MODEL_DARKLORD_SKILL sub 2 x2 at the weapon link bone (offset p uninitialised in the source -> (0,0,0)):
## angles (180,45,0) and (0,0,yaw), Light (0.8,0.5,1), scale 0.2, LifeTime 12.
func _weapon_flash() -> void:
	var p := bone(W_BONE)
	for a in [Vector3(180, 45, 0), Vector3.ZERO]:
		lib.spawn_model("DarkLordSkill", {"pos": p, "angle": a, "scale": 0.2, "light": Color(0.8, 0.5, 1), "life": 13})


# ================================================================== Summon (AT_SKILL_PARTY_TELEPORT)
## PLAYER_ATTACK_TELEPORT 81 @0.28, PlaySpeed /10 past frame 5.5 (ZzzCharacter.cpp:2467) -- the long hold of the cast.
## Limit switch when AttackTime > 5 (tick 5, :2904): MODEL_CIRCLE sub 2 (Circle01 + Magic_b) and MODEL_CIRCLE_LIGHT
## sub 3 (Circle02, falling blue flares), both 250 ticks (:4409). While the hold lasts, one BITMAP_LIGHT sub 0 per tick
## rises from the left hand (bone 42, :4146). The client then teleports the party to the caster: no extra actors here.
const L_BONE := 42


func cast_summon(_s: Dictionary) -> void:
	lib.every_tick(func(_i: int) -> bool:
		if ch.action_id != 81:
			return false
		var f: float = ch.action_t * ch.action_kps
		if f > 5.5:
			ch.action_t -= FxLib.TICK * 0.9           # PlaySpeed / 10
			for k in _dn(1):
				_hand_light(bone(L_BONE))
		return f < float(ch.act(81).get("keys", 8)) - 0.05)
	_at(5, func() -> void:
		_magic_emblem()
		_circle_light())


## BITMAP_LIGHT particle sub 0 (ZzzEffectParticle.cpp:3182, 7970): flare01, LifeTime 10..19, Scale 0.5..1.0, drifts
## (+-0.2 xy) and rises 2.5/tick, Scale -0.05/tick, Light = (Scale, Scale, Scale) after the first move (blue (0.3,0.5,1)
## only on the first tick); dies at Scale <= 0.1.
func _hand_light(p: Vector3) -> void:
	var o := _sprite("flare01", {"pos": p, "scale": rand_i(50, 99) / 100.0, "life": rand_i(10, 19) + 1,
		"light": Color(0.3, 0.5, 1.0)})
	o["update"] = func(d: Dictionary) -> void:
		var q: Vector3 = d["pos"]
		q.x += (rand_i(0, 2000) - 1000) * 0.0004 * 0.5
		q.y += (rand_i(0, 2000) - 1000) * 0.0004 * 0.5
		q.z += 2.5
		d["pos"] = q
		d["scale"] = float(d["scale"]) - 0.05
		var s := float(d["scale"])
		d["light"] = Color(s, s, s)
		if s <= 0.1:
			d["life"] = 0


## MODEL_CIRCLE sub 2 (MoveHandlers.cpp:3793, ZzzObject.cpp:804): Circle01 (8 m disc) with the Magic_b emblem texture,
## additive BlendMesh at BlendMeshLight = LT*0.1 ((250-LT)*0.1 over the first 10 ticks), saturating at 1.
func _magic_emblem() -> void:
	var o := lib.spawn_model("Circle01", {"pos": Vector3.ZERO, "scale": 1.0, "life": 251, "light": Color(0, 0, 0),
		"tex_override": lib.texture("Magic_b")})
	o["update"] = func(d: Dictionary) -> void:
		var lt := int(d["life"]) + 1
		var bml := minf((250 - lt) * 0.1 if lt > 240 else lt * 0.1, 1.0)
		d["light"] = Color(bml, bml, bml)
	o["update"].call(o)


## MODEL_CIRCLE_LIGHT sub 3 (MoveHandlers.cpp:3896, ZzzObject.cpp:797): Circle02 light column, BML min(0.5, ramp), U
## scroll -LT*0.01; while LifeTime > 30, with chance 1/2 per tick at a random point within 2 m: a rising BITMAP_FLARE_BLUE
## particle and (LifeTime > 40) a BITMAP_FLARE_BLUE joint sub 19 falling from 6 m.
func _circle_light() -> void:
	var o := lib.spawn_model("Circle02", {"pos": Vector3.ZERO, "scale": 1.0, "life": 251, "light": Color(0, 0, 0)})
	o["update"] = func(d: Dictionary) -> void:
		var lt := int(d["life"]) + 1
		var bml := minf((250 - lt) * 0.1 if lt >= 240 else lt * 0.1, 0.5)
		d["light"] = Color(bml, bml, bml)
		d["uv_off"] = Vector2(-lt * 0.01, 0)
	o["update"].call(o)
	var st := {"lt": 250}
	lib.every_tick(func(_i: int) -> bool:
		var lt: int = st["lt"]
		if lt > 30 and lib.rng.randf() < FxLib.dense_p(0.5):
			var p := FxLib.angle_basis(Vector3(0, 0, rand_i(0, 359))) * Vector3(0, rand_i(0, 199), 0)
			_flare_blue_dot(p)
			if lt > 40:
				_flare_blue_fall(p + Vector3(0, 0, 600))
		st["lt"] = lt - 1
		return st["lt"] > 0)


## BITMAP_FLARE_BLUE particle sub 0 (ZzzEffectParticle.cpp:176, 3981): Scale 0.2, rises 0..2 +0.4/tick (max 8),
## LifeTime 30..39, Light *0.98 below LifeTime 5.
func _flare_blue_dot(p: Vector3) -> void:
	var o := _sprite("flareBlue", {"pos": p, "scale": 0.2, "life": 30 + rand_i(0, 9), "vz": rand_i(0, 99) / 50.0})
	o["update"] = func(d: Dictionary) -> void:
		d["vz"] = minf(float(d["vz"]) + 0.4, 8.0)
		var q: Vector3 = d["pos"]
		q.z += float(d["vz"])
		d["pos"] = q
		if int(d["life"]) < 5:
			d["light"] = d["light"] * 0.98


## BITMAP_FLARE_BLUE joint sub 19 (ZzzEffectJoint.cpp:1917, 5593): flareBlue ribbon, width 40, MaxTails 20, LifeTime
## 25..74; hangs until LifeTime 25, then falls (Direction z -(35..54), -5 per tick).
func _flare_blue_fall(p: Vector3) -> void:
	var o := lib.spawn_batch_beam("flareBlue", {"pos": p, "width": 40.0, "life": 25 + rand_i(0, 49) + 1,
		"dz": -float(rand_i(35, 54)), "points": PackedVector3Array([p])})
	o["update"] = func(d: Dictionary) -> void:
		var q: Vector3 = d["pos"]
		if int(d["life"]) <= 25:
			d["dz"] = float(d["dz"]) - 5.0
			q.z = maxf(q.z + float(d["dz"]), 0.0)
			d["pos"] = q
		var pts: PackedVector3Array = d["points"]
		pts.insert(0, q)
		if pts.size() > 20:
			pts.resize(20)
		d["points"] = pts
		var l := 0.0
		for i in pts.size() - 1:
			l += pts[i].distance_to(pts[i + 1])
		d["tex_len"] = maxf(l, 1.0)


# ================================================================== Critical Damage (AT_SKILL_ADD_CRITICAL)
## PLAYER_SKILL_HAND1 146 @0.29, default limit switch (tick 14): MODEL_DARKLORD_SKILL sub 0 at the right weapon bone and
## sub 1 at the left one (no shield there), Light (1,0.6,0.3) (ZzzCharacter.cpp:4391). The buff
## (eBuff_AddCriticalDamage, registered on receipt) bursts every 1.2 s at each held weapon: BITMAP_FLARE_FORCE sub 1 ->
## 3 FLARE_FORCE joints (sub 5/6/7) spiralling out along the weapon, 1 in 20 times plus a DARKLORD_SKILL
## (UpdateHeldWeaponEffects, :10407-10450). Shown for BUFF_TICKS.
const BUFF_TICKS := 150


func cast_critical_damage(_s: Dictionary) -> void:
	_at(14, func() -> void:
		_lord_skill(bone(W_BONE), 0)
		if not _left_is_shield():
			_lord_skill(bone(L_BONE), 1))
	lib.every_tick(func(i: int) -> bool:
		if i % 30 == 0:                                # CritDamageEffectInterval 1200 ms
			var wave := lib.rng.randi() % 20 == 0
			if not ch.equipped.get("right", {}).is_empty():
				_flare_force_burst(W_BONE)
				if wave:
					_lord_skill(bone(W_BONE), 0)
			var l: Dictionary = ch.equipped.get("left", {})
			if not l.is_empty() and not _left_is_shield():
				_flare_force_burst(L_BONE)
				if wave:
					_lord_skill(bone(L_BONE), 1)
		return i < BUFF_TICKS)


func _left_is_shield() -> bool:
	var l: Dictionary = ch.equipped.get("left", {})
	return not l.is_empty() and int(l.get("group", -1)) == 6


## MODEL_DARKLORD_SKILL sub 0/1: DarkLordSkill.bmd, world-fixed angle (45, +-45, 0), scale 0.2, LifeTime 10.
func _lord_skill(p: Vector3, sub: int) -> void:
	lib.spawn_model("DarkLordSkill", {"pos": p, "angle": Vector3(45, -45.0 if sub == 1 else 45.0, 0), "scale": 0.2,
		"light": Color(1, 0.6, 0.3), "life": 11})


## FLARE_FORCE joints sub 5/6/7 (ZzzEffectJoint.cpp:2560-2644, 6591): rebuilt every tick from the weapon bone point
## (0,20,0): N segments (N = 1, 2, 3 ... +1 per tick, max 30), each stepping along the bone's (0,-4,0) (-0.1 more per
## step) while rolling +-40 deg about X on a radius 30 that shrinks 0.15 per segment (kept across ticks); Fire04
## ribbon width 20, Light (1,0.8,1) /1.5 per tick below LifeTime 7, a Flare sprite (scale 0.5) on every 2nd segment.
func _flare_force_burst(lb: int) -> void:
	for sub: int in [5, 6, 7]:
		var o := lib.spawn_batch_beam("Fire04", {"pos": Vector3.ZERO, "width": 20.0, "life": 16, "light": Color(1, 0.8, 1),
			"n": 1, "r": 30.0, "points": PackedVector3Array()})
		o["update"] = func(d: Dictionary) -> void:
			var bx: Transform3D = ch.skel.get_bone_global_pose(lb)
			var sp := bx * Vector3(0, 20, 0)
			var dir := Vector3(0, -4, 0)
			var ang: float = sub * 90.0
			var pts := PackedVector3Array()
			var n := mini(int(d["n"]), 30)
			for i in n:
				sp += bx.basis * dir
				ang += 40.0 if sub % 2 == 1 else -40.0
				pts.append(sp + FxLib.angle_basis(Vector3(ang, 0, 0)) * Vector3(0, 0, float(d["r"])))
				d["r"] = float(d["r"]) - 0.15
				dir.y -= 0.1
				if i % 2 == 0:
					_sprite("Flare", {"pos": sp, "scale": d["light"].r * 0.5, "light": d["light"], "life": 1})
			d["n"] = int(d["n"]) + 1
			d["points"] = pts
			var l := 0.0
			for i in pts.size() - 1:
				l += pts[i].distance_to(pts[i + 1])
			d["tex_len"] = maxf(l, 1.0)
			if int(d["life"]) + 1 < 7:
				d["light"] = d["light"] / 1.5
