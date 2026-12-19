## Magic Gladiator skill effects, rebuilt from _analysis/fx_specs/MG_DL.md (MuMain client source).
## MU space (Z up, character at origin facing -Y, caster yaw 0), 25 Hz ticks: lib.after(k - 1, f) = tick k after
## the cast packet (AttackTime 1 == tick 1). Power Slash fans out along target_yaw() (FxClass target); the other MG
## skills are melee / caster-centred and follow the caster's facing as in the client. Joint ribbons / weapon blurs are drawn by this file into beam nodes
## whose kind is switched to "mesh" (MU UVs: U along the trail, V across; crossed faces like DescribeJoint).
## Re-checked against the client source (Dec 2026): thunder jitter +-512/Scale with crawling SubType 3 bolts, blur
## linger, shine only on UseSkillWarrior skills, upright constant-light fire, ghost-weapon alpha, exact joint
## sparks, skinned Flame Strike tip, no (scale-0) Gigantic Storm debris, sliding Spiral Slash flares. Impale runs
## the Dark Knight code. Display density: particle counts / spawn chances x FxLib.density (_dn / _chance /
## FxLib.dense); fans, joints, wheels, pillars and flares keep the client counts.
extends FxClass

const RIGHT := 33
const WHITE := Color(1, 1, 1)

# FlameStrike.bmd bone Y offsets (bone-local -Y = blade) per key of its 14-key action (bones 5/6 = tip end,
# 8/9 = hilt end, all X = Z = 0), computed with mu_anim.pose from Data/Effect/FlameStrike.bmd.
const FS_TIP6 := [-162.8, -357.0, -357.0, -357.0, -357.0, -357.0, -357.0, -357.0, -357.0, -357.0, -162.8, -162.8, -162.8, -162.8]
const FS_TIP5 := [-153.0, -347.2, -347.2, -347.2, -347.2, -347.2, -347.2, -347.2, -347.2, -347.2, -153.0, -153.0, -153.0, -153.0]
const FS_HILT9 := -44.8
const FS_HILT8 := -34.6

var _rect_cache := {}


# ================================================================== helpers
func _frame(action: int) -> float:
	return ch.action_t * ch.action_kps if ch.action_id == action else -1.0


func _rz(deg: float) -> Basis:
	return FxLib.angle_basis(Vector3(0, 0, deg))


func _lum() -> float:          # Luminosity = rand(7..10) * 0.1
	return rand_i(7, 10) * 0.1


## Display density (FxLib.density, 30 % above the client): a per-tick emitter of n objects spawns n * density on
## average (stochastic rounding). One-shot bursts use FxLib.dense(n), per-tick chances FxLib.dense_p(p).
func _dn(n: float) -> int:
	var x := n * FxLib.density
	var k := int(floor(x))
	return k + (1 if lib.rng.randf() < x - k else 0)


func _chance(p: float) -> bool:
	return lib.rng.randf() < FxLib.dense_p(p)


## Quad mesh for sprite sub-rects (flipbook frames): w/h in units of size_m (height is also scaled by the aspect).
func _rect(w: float, h: float, uv: Rect2 = Rect2(0, 0, 1, 1)) -> Mesh:
	var key := "%f_%f_%s" % [w, h, uv]
	if _rect_cache.has(key):
		return _rect_cache[key]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var v := [Vector3(-w / 2, h / 2, 0), Vector3(w / 2, h / 2, 0), Vector3(w / 2, -h / 2, 0), Vector3(-w / 2, -h / 2, 0)]
	var t := [uv.position, Vector2(uv.end.x, uv.position.y), uv.end, Vector2(uv.position.x, uv.end.y)]
	for i in [0, 1, 2, 0, 2, 3]:
		st.set_uv(t[i])
		st.add_vertex(v[i])
	var m := st.commit()
	_rect_cache[key] = m
	return m


## Sprite / particle (random screen rotation unless given). `aspect` is informational only.
func _spr(tex: String, o: Dictionary, aspect := 1.0) -> Dictionary:
	if not o.has("rotation"):
		o["rotation"] = rand_f(0, 360)
	return lib.spawn_sprite(tex, o)       # FxLib applies the texture aspect itself


## Empty node in the fx runtime (ribbons draw into its ImmediateMesh; children may be attached).
func _mesh_obj(tex: String, o: Dictionary = {}) -> Dictionary:
	if not o.has("life"):
		o["life"] = 100000
	var r := lib.spawn_beam(tex, o)
	r["kind"] = "mesh"
	return r


## edges: Array of [p_v0, p_v1]; us: U per edge. Draws quads between consecutive edges (range a..b inclusive).
func _strip(im: ImmediateMesh, edges: Array, us: Array, a := 0, b := -1) -> void:
	if b < 0:
		b = edges.size() - 1
	for j in range(a, b):   # two triangles per segment, written out (no temporary arrays: bolts redraw every tick)
		var e0: Array = edges[j]
		var e1: Array = edges[j + 1]
		var u0: float = us[j]
		var u1: float = us[j + 1]
		im.surface_set_uv(Vector2(u0, 0.0))
		im.surface_add_vertex(e0[0])
		im.surface_set_uv(Vector2(u0, 1.0))
		im.surface_add_vertex(e0[1])
		im.surface_set_uv(Vector2(u1, 1.0))
		im.surface_add_vertex(e1[1])
		im.surface_set_uv(Vector2(u0, 0.0))
		im.surface_add_vertex(e0[0])
		im.surface_set_uv(Vector2(u1, 1.0))
		im.surface_add_vertex(e1[1])
		im.surface_set_uv(Vector2(u1, 0.0))
		im.surface_add_vertex(e1[0])


## Joint cross-section edges: face 0 = head local X +-w/2, face 1 = local Z +-w/2. rows: [pos, basis].
func _face_edges(rows: Array, w: float, face: int) -> Array:
	var out := []
	for r in rows:
		var bs: Basis = r[1]
		var ax: Vector3 = (bs.x if face == 0 else bs.z).normalized() * (w * 0.5)
		out.append([r[0] - ax, r[0] + ax])
	return out


func _draw_joint(r: Dictionary, rows: Array, w: float, faces: Array, us: Array, shift := [0.0, 0.0], umul := [1.0, 1.0]) -> void:
	var im: ImmediateMesh = r["node"].mesh
	im.clear_surfaces()
	if rows.size() < 2:
		return
	im.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	for f in faces:
		var u2 := []
		for u in us:
			u2.append(float(u) * umul[f] + shift[f])
		_strip(im, _face_edges(rows, w, f), u2)
	im.surface_end()


## Fading strip: `parts` mesh objects, segment j (0 = newest) gets colour base * fade(j). Segments are grouped
## into contiguous bands (one band per part) because fx vertex colours are uniform per node.
func _draw_faded(parts: Array, edges: Array, us: Array, base: Color, fade: Callable) -> void:
	var nseg := edges.size() - 1
	var nb := parts.size()
	for b in nb:
		var im: ImmediateMesh = parts[b]["node"].mesh
		im.clear_surfaces()
		if nseg < 1:
			continue
		var j0 := int(floor(float(b) * nseg / nb))
		var j1 := int(floor(float(b + 1) * nseg / nb))
		if j1 <= j0:
			continue
		var f: float = fade.call((j0 + j1) * 0.5)
		parts[b]["light"] = Color(base.r * f, base.g * f, base.b * f)
		im.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
		_strip(im, edges, us, j0, j1)
		im.surface_end()


func _kill(objs: Array) -> void:
	for o in objs:
		o["life"] = 1


## Basis whose local -Y points along d (joint head heading).
func _basis_dir(d: Vector3) -> Basis:
	var y := -d.normalized()
	var ref := Vector3(0, 0, 1) if absf(y.z) < 0.9 else Vector3(1, 0, 0)
	var x := ref.cross(y).normalized()
	return Basis(x, y, x.cross(y).normalized())


## Lightning path like MoveJoint THUNDER: the heading turns toward e by at most 50 deg per step (MoveHumming) and
## each step goes along that heading plus a random offset of +-jitter deg (Direction = (rand%1024-512)/Scale);
## `step` units per tail. Stops on arrival unless `stop` is false.
func _bolt_rows(s: Vector3, e: Vector3, step: float, jitter: float, max_tails: int, stop := true) -> Array:
	var rows := []
	var p := s
	var h := (e - s).normalized()
	rows.append([p, _basis_dir(h)])
	for i in max_tails:
		h = _steer(h, (e - p).normalized())
		var d := _jit(h, jitter)
		p += d * step
		rows.append([p, _basis_dir(d)])
		if stop and p.distance_to(e) < step * 1.5:
			break
	return rows


func _steer(h: Vector3, want: Vector3) -> Vector3:
	var ang := h.angle_to(want)
	return h.slerp(want, minf(1.0, deg_to_rad(50.0) / maxf(ang, 0.0001))).normalized()


func _jit(h: Vector3, jitter: float) -> Vector3:
	return (Basis(Vector3(1, 0, 0), deg_to_rad(rand_f(-jitter, jitter))) * Basis(Vector3(0, 0, 1), deg_to_rad(rand_f(-jitter, jitter))) * h).normalized()


## BITMAP_JOINT_THUNDER ribbon (JointThunder01, crossed faces, U*2 - scroll / U*2 + 2*scroll), path built once
## and kept (SubType 16 stops on arrival: Gigantic Storm).
func _thunder(s: Vector3, e: Vector3, o: Dictionary) -> void:
	var w: float = o.get("width", 10.0)
	var rows := _bolt_rows(s, e, o.get("step", 10.0), 512.0 / w, o.get("max_tails", 10))
	var mt: int = o.get("max_tails", 10)
	var us := []
	for j in rows.size():
		us.append(float(rows.size() - 1 - j) / float(mt - 1))
	var r := _mesh_obj("JointThunder01", {"life": o.get("life", 10), "light": o.get("light", WHITE)})
	r["update"] = func(x: Dictionary) -> void:
		var sc := fmod(Time.get_ticks_msec(), 1000.0) * 0.001
		_draw_joint(x, rows, w, [0, 1], us, [-sc, 2.0 * sc], [2.0, 2.0])
	r["update"].call(r)


## BITMAP_JOINT_THUNDER SubType 3 (Fire Slash bolts): it never stops at its target. Every tick it lays MaxTails (10)
## new 10-unit steps from its head (steered toward e, +-512/Scale deg jitter) and keeps the last 10 points, so a
## ~90-unit bolt keeps crawling round the target for its whole life; it dies once more than 150 units away.
func _thunder_crawl(s: Vector3, e: Vector3, o: Dictionary) -> void:
	var w: float = o.get("width", 10.0)
	var mt := 10
	var h0 := (e - s).normalized()
	var st := {"p": s, "h": h0, "rows": [[s, _basis_dir(h0)]]}
	var r := _mesh_obj("JointThunder01", {"life": o.get("life", 10), "light": o.get("light", WHITE)})
	r["update"] = func(x: Dictionary) -> void:
		var rows: Array = st["rows"]
		var p: Vector3 = st["p"]
		var h: Vector3 = st["h"]
		for k in mt:
			h = _steer(h, (e - p).normalized())
			var d := _jit(h, 512.0 / w)
			p += d * 10.0
			rows.append([p, _basis_dir(d)])
		while rows.size() > mt:
			rows.pop_front()
		st["p"] = p
		st["h"] = h
		if p.distance_to(e) > 150.0:
			x["life"] = 0
			(x["node"].mesh as ImmediateMesh).clear_surfaces()
			return
		var us := []
		for j in rows.size():
			us.append(float(rows.size() - 1 - j) / float(mt - 1))
		var sc := fmod(Time.get_ticks_msec(), 1000.0) * 0.001
		_draw_joint(x, rows, w, [0, 1], us, [-sc, 2.0 * sc], [2.0, 2.0])
	r["update"].call(r)


## CreateWeaponBlur (BlurType 1): segment bone33 (0,-20,0)..(0,-120,0), ~30 samples = last 3 ticks (10/tick,
## here per-tick samples split 3x), U = seg/Number, V 1 at P1 / 0 at P2, colour (Number-j)/Number, Glow.
## The blur lives 15 ticks from its first sample (never renewed); it is fed while the action frame is in range,
## then MoveBlurs takes 2 of the ~10 per-tick samples off the old end per tick (frozen trail fading ~14 ticks).
func _weapon_blur(tex: String, action: int, from_frame: float) -> void:
	if action == 145 and equipped_group("right") != 0:     # 145: sword branch only; 136: any weapon
		return
	var hist := []
	var parts := []
	for i in 9:
		parts.append(_mesh_obj(tex))
	var st := {"born": -1, "drop": 0.0}
	lib.every_tick(func(_t: int) -> bool:
		var born: int = st["born"]
		var on := _frame(action) >= from_frame and (born < 0 or _t - born < 15)
		if on:
			if born < 0:
				st["born"] = _t
			hist.push_front([bone_point(RIGHT, Vector3(0, -120, 0)), bone_point(RIGHT, Vector3(0, -20, 0))])
			while hist.size() > 4:
				hist.pop_back()
		elif born >= 0 and _t - born >= 15:
			st["drop"] += 0.6                      # 2 of 10 samples per tick, on our ~3 edges per tick
		var edges := []
		for i in hist.size():
			if i == 0:
				edges.append(hist[0])
				continue
			for k in [1, 2, 3]:
				var t := float(k) / 3.0
				edges.append([(hist[i - 1][0] as Vector3).lerp(hist[i][0], t), (hist[i - 1][1] as Vector3).lerp(hist[i][1], t)])
		var keep := edges.size() - int(st["drop"])
		if (born >= 0 and not on and keep < 2) or (born < 0 and _t > 60):
			_kill(parts)
			return false
		edges = edges.slice(0, keep)
		var n := maxi(1, edges.size() - 1)
		var us := []
		for j in edges.size():
			us.append(float(j) / n)
		_draw_faded(parts, edges, us, WHITE, func(j: float) -> float: return (n - j) / n)
		return true)


func equipped_group(slot: String) -> int:
	var it: Dictionary = ch.equipped.get(slot, {})
	return int(it.get("group", -1)) if not it.is_empty() else -1


## UseSkillWarrior (hero only): BITMAP_SHINY+2 on the blade tip, LifeTime 18, Scale = sin(LifeTime*10deg)*3.
func _warrior_shine() -> void:
	var s := _spr("Shiny03", {"life": 18, "rotation": 0.0, "scale": 0.0, "pos": right_hand_tip()}, 16.0 / 128.0)
	s["update"] = func(o: Dictionary) -> void:
		o["pos"] = right_hand_tip()
		o["scale"] = sin(deg_to_rad(o["life"] * 10.0)) * 3.0


## BITMAP_SMOKE sub 3 (Power Slash / Twisting Slash trail smoke).
func _smoke3(p: Vector3) -> void:
	var a := Vector3(rand_i(-45, 44), 0, rand_i(0, 359))
	var s := _spr("smoke01", {"pos": p, "life": 10, "scale": rand_f(0.80, 1.11), "vel": FxLib.forward(a, rand_i(40, 47))})
	s["update"] = func(o: Dictionary) -> void:
		var l: float = o["life"] / 8.0
		o["light"] = Color(0.8 * l, 0.8 * l, l)
		o["vel"] *= 0.4
		o["scale"] += 0.1
	s["update"].call(s)


# ================================================================== MG-1 Power Slash (145)
## Power Slash goes through CompleteKnightCast (ClassAttack.cpp), not UseSkillWarrior: no blade-tip shine.
func cast_power_slash(_s: Dictionary) -> void:
	# BlurMapping of PLAYER_ATTACK_TWO_HAND_SWORD_TWO (CreateWeaponBlur): Sword+17 -> 6 (motion_blur_r3),
	# Sword+25 -> 2 (motion_blur_r), other swords -> 1 (motion_blur)
	var rid := String(ch.equipped.get("right", {}).get("id", ""))
	_weapon_blur({"0_17": "motion_blur_r3", "0_25": "motion_blur_r"}.get(rid, "motion_blur"), 145, 0.0)
	lib.after(0, func() -> void:
		var ty := target_yaw()
		for d in [-40.0, -20.0, 0.0, 20.0, 40.0]:
			_magic2(ty + d))


## MODEL_MAGIC2 sub 2: model hidden (HiddenMesh 0 on a 1-mesh BMD) -> only its emitters are visible.
## Display density: 4 -> dense(4) smoke sub 3 and 1 -> 1.3 smoke sub 11 per tick (the fan, sprites and flare stay).
func _magic2(yaw: float) -> void:
	var e := _mesh_obj("flare01", {"life": 20, "vel": _rz(yaw) * Vector3(0, -60, 0)})
	e["update"] = func(o: Dictionary) -> void:
		var p: Vector3 = o["pos"]
		var L := _lum()
		if o["life"] < 5:
			L -= (5 - o["life"]) * 0.2
		for i in FxLib.dense(4):
			_smoke3(p)
		var c := Color(0.3 * L, 0.6 * L, L)
		for k in _dn(1):
			var a := Vector3(rand_i(-45, 44), 0, rand_i(0, 359))
			var sm := _spr("smoke01", {"pos": p + Vector3(rand_i(-32, 32), rand_i(-32, 32), rand_i(32, 95)), "life": 50,
				"scale": rand_f(1.20, 1.67), "light": c, "vel": FxLib.forward(a, rand_i(40, 47)), "c0": c})
			sm["update"] = func(x: Dictionary) -> void:
				var kk: float = x["life"] / 50.0
				var c0: Color = x["c0"]
				x["light"] = Color(c0.r * kk, c0.g * kk, c0.b * kk)
				x["vel"] *= 0.4
				x["scale"] += 0.05
				x["pos"].z -= 1.0
		for i in 2:
			_spr("Shiny02", {"pos": p + Vector3(0, 0, 50), "life": 1, "scale": 1.5}, 2.0)
		_spr("flare01", {"pos": p + Vector3(0, 0, 50), "life": 1, "scale": 3.5, "light": c})
	e["update"].call(e)


# ================================================================== MG-2 Fire Slash (65)
func cast_fire_slash(_s: Dictionary) -> void:
	_warrior_shine()
	lib.after(0, _gathering)
	lib.after(1, _gathering)
	var fired := [false]
	lib.every_tick(func(t: int) -> bool:
		if fired[0] or t > 60:
			return false
		if _frame(65) >= 3.0:
			fired[0] = true
			lib.after(0, _joint_force)      # SWORD_FORCE spawns the joint on its first move tick
		return true)


## BITMAP_GATHERING sub 1: follows bone33*(0,0,10) for 20 ticks; 3 bolts/sparks (dense: 4) + 3 Shiny02 per tick.
func _gathering() -> void:
	var g := _mesh_obj("flare01", {"life": 20})
	g["update"] = func(o: Dictionary) -> void:
		var hand := bone_point(RIGHT, Vector3(0, 0, 10))
		o["pos"] = hand
		for j in FxLib.dense(3):
			var p := hand + FxLib.angle_basis(Vector3(rand_i(0, 359), 0, rand_i(0, 359))) * Vector3(0, 120, 0)
			if int(o["life"]) % 2 == 0:
				_thunder_crawl(p, hand, {"width": 10.0, "life": 10, "light": Color(0.5, 0.5, 1)})
			else:
				var sp := _spr("Spark03", {"pos": p, "life": 15, "scale": rand_f(0.10, 0.59), "vel": (hand - p) / 10.0})
				sp["update"] = func(x: Dictionary) -> void:
					var l := minf(1.0, x["life"] / 5.0)
					x["light"] = Color(l, l, l)
					x["scale"] += 0.05
		for j in 3:
			_spr("Shiny02", {"pos": hand, "life": 1, "scale": rand_f(1.6, 3.0)}, 2.0)
	g["update"].call(g)


## BITMAP_JOINT_FORCE sub 0: 18 tails on a radius-145 circle at +100 z, yaw 75 -> -112 (8 steps/tick, -11 deg),
## cross-sections all use the fixed yaw-75 matrix, face 1 only, width 150, colour 2*(Max-j)/Max * Light.
## Every step (the first from the joint's start at radius 180) lays 2 crawling thunder arcs (dense: 3) and, 50 %
## (dense 65 %), a fire particle lit with the joint's current Light (1.0 before its first update).
func _joint_force() -> void:
	var centre := Vector3(0, 0, 100)
	var fixed := _rz(75.0)
	var st := {"dir": 75.0, "rows": [], "prev": centre + _rz(75.0) * Vector3(0, -180, 0), "light": 1.0}
	var parts := []
	for i in 17:
		parts.append(_mesh_obj("motion_blur_r2", {"life": 21}))
	var j := _mesh_obj("flare01", {"life": 20})
	j["update"] = func(o: Dictionary) -> void:
		var rows: Array = st["rows"]
		for k in 8:
			if rows.size() >= 18:
				break
			var p := centre + _rz(st["dir"]) * Vector3(0, -145, 0)
			for n in FxLib.dense(2):
				_thunder_crawl(st["prev"], p, {"width": rand_f(5, 14) if n % 2 == 0 else rand_f(4, 11), "life": 5,
					"light": Color(0.5, 0.5, 1)})
			rows.push_front([p, fixed])
			st["prev"] = p
			st["dir"] -= 11.0
			if _chance(0.5):
				_fire(p, st["light"])
		var l: float = o["life"] / 30.0
		if o["life"] < 10:
			l = float(st["light"]) / 1.5
		st["light"] = l
		var edges := _face_edges(rows, 150.0, 0)
		var us := []
		for i in rows.size():
			us.append(float(rows.size() - i) / 17.0)
		_draw_faded(parts, edges, us, WHITE, func(jj: float) -> float: return 2.0 * (18.0 - jj) / 18.0 * l)
		if o["life"] <= 1:
			_kill(parts)
	j["update"].call(j)


## BITMAP_FIRE sub 0: Fire01 4-frame strip, quad = Width*0.25 x Height, drawn upright (rotation = Angle[0] = 0);
## its Light stays what it was given (the move computes a fade it never applies).
func _fire(p: Vector3, L := 1.0) -> void:
	var s := lib.spawn_sprite("Fire01", {"pos": p, "life": 24, "scale": rand_f(1.28, 1.91), "rotation": 0.0,
		"vel": FxLib.forward(Vector3(0, 0, 75), rand_f(3.2, 4.7)), "grav": 0.0, "light": Color(L, L, L)})
	s["update"] = func(o: Dictionary) -> void:
		o["grav"] += 0.004
		o["pos"].z += o["grav"] * 10.0
		o["scale"] = maxf(0.0, o["scale"] - 0.04)
		var fr: int = clampi(int((23 - o["life"]) / 6), 0, 3)
		o["node"].mesh = _rect(0.25, 1.0, Rect2(fr * 0.25, 0, 0.25, 1))   # x aspect 0.25 -> square frame
	s["update"].call(s)


# ================================================================== MG-3 Twisting Slash, MG version (65)
func cast_twisting_slash(_s: Dictionary) -> void:
	_warrior_shine()
	for i in 5:     # MODEL_SKILL_WHEEL1 (impact tick 14): one WHEEL2 per tick, SubType -1..3
		lib.after(13 + i, _wheel2.bind(i - 1))


## MODEL_SKILL_WHEEL2: weapon copy drawn with o->Alpha (RenderWheelWeapon -> RenderPartObject), SubType -1/0 = 1,
## 1/2/3 = 0.6/0.5/0.4; the flare sprite is always (1, 0.8, 0.6) at scale 2. Display density: smoke 1 -> 1.3/tick,
## sparks 4 -> dense(4).
func _wheel2(sub: int) -> void:
	var alpha: float = {1: 0.6, 2: 0.5, 3: 0.4}.get(sub, 1.0)
	var h := _mesh_obj("flare01", {"life": 25, "yaw": 0.0, "spin": 0.0})
	for m in _ghost_copy(alpha):
		h["node"].add_child(m)
	var radius := 180.0 if equipped_group("right") == 3 else 150.0
	h["update"] = func(o: Dictionary) -> void:
		o["pos"] = _rz(o["yaw"]) * Vector3(0, -radius, 0)
		var dy: float = o["yaw"] + o["spin"]
		o["node"].transform = Transform3D(FxLib.angle_basis(Vector3(0, 90, dy)), o["pos"] + Vector3(0, 0, 100))
		o["yaw"] -= 18.0
		o["spin"] -= 30.0
		var p: Vector3 = o["pos"]
		for k in _dn(1):
			_smoke3(p)
		for k in FxLib.dense(4):
			_joint_spark(p + Vector3(rand_i(-10, 10), rand_i(-10, 10), 0), Vector3(rand_i(-30, 29), 0, rand_i(90, 119) + o["yaw"]))
		_spr("flare01", {"pos": p + Vector3(0, 0, 20), "life": 1, "scale": 2.0, "light": Color(1, 0.8, 0.6)})
	h["update"].call(h)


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
static var _ghost_sh: Shader


## Every shader of this file (FxWarm compiles them before the first cast).
static func warm_shaders() -> Array:
	return [_ghost_shader()]


static func _ghost_shader() -> Shader:
	if _ghost_sh == null:
		_ghost_sh = Shader.new()
		_ghost_sh.code = MuGamma.patch(GHOST_SHADER)
	return _ghost_sh


## Right-hand weapon copy with its +level materials; alpha < 1 draws it blended (RenderPartObject with Alpha).
func _ghost_copy(alpha: float) -> Array:
	var out := ch.item_copy("right")
	if alpha >= 0.999:
		return out
	for mi in out:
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
	return out


## BITMAP_JOINT_SPARK SubType 0 (Joint.cpp): Spark01, width 2, Velocity rand(6..25) along its local -Y, LifeTime
## rand(8..15) (alive while >= 0), MaxTails 2: one quad from last tick's head to this tick's, U 1 at the head.
## Plus 25 % (dense 32.5 %) a BITMAP_SPARK particle. Drawn batched: the two crossed faces of _draw_joint as fixed quads.
func _joint_spark(p: Vector3, a: Vector3) -> void:
	var b := FxLib.angle_basis(a)
	var v := b * Vector3(0, -rand_i(6, 25), 0)
	var ax := b.x.normalized()        # _face_edges, width 2: face 0 along local X, face 1 along local Z, +-1
	var az := b.z.normalized()
	var r := lib.spawn_batch_beam("Spark01", {"life": rand_i(8, 15) + 1, "head": p, "quad_u": Vector2(1, 0)})
	r["update"] = func(o: Dictionary) -> void:
		var prev: Vector3 = o["head"]
		var h: Vector3 = prev + v
		o["head"] = h
		o["quads"] = PackedVector3Array([h - ax, h + ax, prev - ax, prev + ax, h - az, h + az, prev - az, prev + az])
	r["update"].call(r)
	if _chance(0.25):
		_spark(p)


## BITMAP_SPARK particle SubType 0 (Spark02 4x4): Scale 0.4..0.7, LifeTime 24..39, random yaw, 2.0..3.9 per tick
## (moved twice: MovePosition re-rotates Velocity, then the case adds it), Gravity 6..21 (-2/tick) with a 0.6
## bounce (LifeTime -4) on the ground, Light min(1, LifeTime/16).
func _spark(p: Vector3) -> void:
	var a := Vector3(0, 0, rand_i(0, 359))
	var v := FxLib.angle_basis(a) * Vector3(0, rand_f(2.0, 3.9), 0)
	var s := _spr("Spark02", {"pos": p, "life": rand_i(24, 39), "scale": rand_f(0.4, 0.7), "vel": v,
		"v2": FxLib.angle_basis(a) * v, "grav": float(rand_i(6, 21))})
	s["update"] = func(o: Dictionary) -> void:
		o["pos"] += o["v2"]
		o["pos"].z += o["grav"]
		o["grav"] -= 2.0
		if o["pos"].z < 0.0:
			o["pos"].z = 0.0
			o["grav"] = -o["grav"] * 0.6
			o["life"] -= 4
		var l := minf(1.0, o["life"] / 16.0)
		o["light"] = Color(l, l, l)
	s["update"].call(s)


# ================================================================== MG-4 Flame Strike (184)
func cast_flame_strike(_s: Dictionary) -> void:
	lib.after(0, _flame_strike_model)


## MODEL_EFFECT_FLAME_STRIKE: parented to the right hand bone-33 matrix; mesh 0 firehik02 Glow*Alpha, mesh 1
## flamestani 4-frame V flipbook (80 ms/frame). The exported mesh is the static key-0 pose; the blade extension of
## its own action is skinned by hand: the vertices bound to the tip bone (all at y < -100 in the bind pose; the
## hilt-bound ones span -84..84) move by the tip bone's offset FS_TIP6(f) - FS_TIP6(0), the rest stay.
## Object blurs: bone 9 -> 6 motion_blur_r (added twice), bone 8 -> 5 lava, while owner frame in [5, 13]; the
## whole object blur lives 30 ticks from its first sample and one oldest sample is dropped per tick.
func _flame_strike_model() -> void:
	var st := {"alpha": 0.0, "sync": true, "f": 0.0, "pose": ch.skel.get_bone_global_pose(RIGHT)}
	var objs := []
	var skins := []          # per model: [MeshInstance3D, base arrays, tip vertex indices]
	for mi in [0, 1]:
		var m := lib.spawn_model("FlameStrike", {"meshes": [mi], "life": 35, "alpha": 0.0})
		m["kind"] = "mesh"
		objs.append(m)
		for c in m["node"].get_children():
			var arr: Array = (c.mesh as ArrayMesh).surface_get_arrays(0)
			var tips := PackedInt32Array()
			var vv: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			for i in vv.size():
				if vv[i].y < -100.0:
					tips.append(i)
			skins.append([c, arr, tips])
	var last_dy := [0.0]
	var first := [-1]
	var blur_a := []
	var blur_b := []
	for i in 10:
		blur_a.append(_mesh_obj("motion_blur_r", {"life": 100000}))
		blur_a.append(_mesh_obj("motion_blur_r", {"life": 100000}))
		blur_b.append(_mesh_obj("lava", {"life": 100000}))
	var samples := []       # [tick_born, p_hilt9, p_tip6, p_hilt8, p_tip5]
	var tick := [0]
	lib.every_tick(func(_t: int) -> bool:
		tick[0] += 1
		var f := _frame(184)
		var prev: Transform3D = st["pose"]
		var cur := ch.skel.get_bone_global_pose(RIGHT)
		if st["sync"]:
			if f < 0.0 or f > 13.0:
				st["sync"] = false
			else:
				var f0: float = st["f"]
				for k in 10:       # 10 sub-samples spanning the last tick
					var t := (k + 1) / 10.0
					var fs := lerpf(f0, f, t)
					if fs < 5.0 or fs > 13.0:
						continue
					var tr := Transform3D(prev.basis.slerp(cur.basis, t), prev.origin.lerp(cur.origin, t))
					samples.push_front([tick[0], tr * Vector3(0, FS_HILT9, 0), tr * Vector3(0, _key(FS_TIP6, fs), 0),
						tr * Vector3(0, FS_HILT8, 0), tr * Vector3(0, _key(FS_TIP5, fs), 0)])
				st["f"] = f
		st["pose"] = cur
		if first[0] < 0 and not samples.is_empty():
			first[0] = tick[0]
		if first[0] >= 0 and tick[0] - first[0] >= 30:
			samples.clear()
		elif not samples.is_empty():
			samples.pop_back()
		var ea := []
		var eb := []
		var us := []
		var n := maxi(1, samples.size() - 1)
		for i in samples.size():
			ea.append([samples[i][2], samples[i][1]])     # V 1 at the first point (hilt), 0 at the second
			eb.append([samples[i][4], samples[i][3]])
			us.append(float(i) / n)
		var fade := func(j: float) -> float: return (n - j) / n
		_draw_faded(blur_a.slice(0, 10), ea, us, WHITE, fade)
		_draw_faded(blur_a.slice(10), ea, us, WHITE, fade)
		_draw_faded(blur_b, eb, us, WHITE, fade)
		# model: fade in +0.1/tick, out -0.1/tick once LifeTime < 20; die at LifeTime < 20 && Alpha < 0.1
		var life: int = objs[0]["life"]
		var a: float = st["alpha"]
		a = a - 0.1 if life < 20 else minf(1.0, a + 0.1)
		st["alpha"] = a
		var fk := clampf(f, 0.0, 13.0) if st["sync"] else 13.0
		var dy: float = _key(FS_TIP6, fk) - FS_TIP6[0]
		if absf(dy - last_dy[0]) > 0.01:
			last_dy[0] = dy
			for sk in skins:
				if not is_instance_valid(sk[0]):
					continue
				var arr: Array = (sk[1] as Array).duplicate()
				var vv: PackedVector3Array = (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).duplicate()
				for i in sk[2]:
					vv[i].y += dy
				arr[Mesh.ARRAY_VERTEX] = vv
				var am := ArrayMesh.new()
				am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
				sk[0].mesh = am
		var xf := Transform3D(cur.basis * Basis.from_scale(Vector3(0.9, 0.9, 0.9)), cur.origin)
		var dead := life < 20 and a < 0.1
		for o in objs:
			o["alpha"] = a
			if is_instance_valid(o["node"]):    # the model may have run out of LifeTime and been freed already
				o["node"].transform = xf
			if dead:
				o["life"] = 1
		objs[1]["uv_off"] = Vector2(0, (int(Time.get_ticks_msec() * 0.05) % 16 / 4) * 0.25)
		if dead and samples.is_empty():
			_kill(blur_a + blur_b)
			return false
		if dead:
			for o in objs:
				if is_instance_valid(o["node"]):
					o["node"].visible = false
		return true)


func _key(track: Array, f: float) -> float:
	var k0 := clampi(int(f), 0, track.size() - 1)
	var k1 := mini(k0 + 1, track.size() - 1)
	return lerpf(track[k0], track[k1], f - floor(f))


# ================================================================== MG-5 Gigantic Storm (183)
func cast_gigantic_storm(_s: Dictionary) -> void:
	var fired := [false]
	lib.every_tick(func(t: int) -> bool:
		if fired[0] or t > 60:
			return false
		if _frame(183) > 7.0 or t >= 13:     # AttackTime forced to 15 at frame > 7 (natural fallback tick 14)
			fired[0] = true
			for i in 5:
				_storm_pillar(_rz(i * 72.0) * Vector3(0, 200, 0))
		return true)


## One Gigantic Storm pillar (20 ticks). Per tick, independent rolls (rand_fps_check) scaled by the display density:
## 50 % a bolt from +800, 50 % (while LT > 10) a Magic_Ground2 ring, 25 % a rising smoke, 20 % (LT > 5) a chrome
## energy decal. The client's MODEL_STONE sub 13 debris has Scale (rand%13+3)*0.08 * 0 = 0: invisible, not drawn.
func _storm_pillar(pos: Vector3) -> void:
	var start := pos + Vector3(0, 0, 800)
	var p := _mesh_obj("flare01", {"life": 20, "pos": pos})
	p["update"] = func(o: Dictionary) -> void:
		var s := start + Vector3(rand_i(-50, 50), rand_i(-50, 50), 0)
		var e := pos + Vector3(rand_i(-50, 50), rand_i(-50, 50), 0)
		if _chance(0.5):
			_thunder(s, e, {"width": rand_f(10.0, 49.9), "life": rand_i(2, 3), "max_tails": 50, "step": rand_f(20, 29)})
		if o["life"] > 10 and _chance(0.5):
			var g := lib.spawn_ground("Magic_Ground2", {"pos": e + Vector3(0, 0, 1), "life": 20, "scale": 0.0, "light": Color(0.45, 0.45, 0.7)})
			g["update"] = func(x: Dictionary) -> void:
				x["scale"] = (20 - x["life"]) * 0.15 * 100.0
				var L := 1.0 - maxf(0.0, (5 - x["life"]) * 0.2)
				x["light"] = Color(0.45 * L, 0.45 * L, 0.7 * L)
		if _chance(0.25):
			var sm := _spr("smoke01", {"pos": e, "life": 22, "scale": 2.8 + rand_f(0, 0.49), "light": Color(0.45, 0.45, 0.7), "grav": rand_f(2.5, 3.95)})
			sm["update"] = func(x: Dictionary) -> void:
				x["light"] = x["light"] / 1.02
				if x["light"].r <= 0.05:
					x["life"] = 0
				x["grav"] -= 0.05
				x["pos"].z += (x["scale"] + x["grav"]) * 1.5
				x["scale"] *= 1.01
		if o["life"] > 5 and _chance(0.2):
			var ce := lib.spawn_ground("energy02", {"pos": e + Vector3(0, 0, 2), "life": 30, "scale": 150.0, "light": Color(0.15, 0.15, 0.4), "rotation": rand_f(0, 360)})
			ce["update"] = func(x: Dictionary) -> void:
				if x["life"] < 10:
					x["light"] = x["light"] * 0.8


# ================================================================== MG-6 Spiral Slash (136)
func cast_spiral_slash(_s: Dictionary) -> void:
	_warrior_shine()        # Spiral Slash is cast through UseSkillWarrior (ZzzInterface.cpp / SkillCast.cpp)
	_weapon_blur("motion_blur_r", 136, 3.0)
	var stage := [0]
	lib.every_tick(func(t: int) -> bool:
		var f := _frame(136)
		if stage[0] == 0 and f > 2.3 and f < 2.6:
			stage[0] = 1
			_flare(2); _flare(3)
		if stage[0] < 2 and f > 5.0:
			stage[0] = 2
			_flare(0); _flare(1); _flare(4)
			return false
		return t < 80)


## BITMAP_FLARE sub 23 (Flare.OZJ, width 40, MaxTails 15): idles while LifeTime >= 20, then traces an
## accelerating arc on a 200-unit sphere around StartPosition (CreateTail before the full check: once its 15 points
## are laid it keeps sliding one step per tick, dropping the oldest); LifeTime < 8: shrinks from the tail end.
func _flare(k: int) -> void:
	var yaw: float = [90.0, 90.0, -90.0, -90.0, 180.0][k]
	var h: float = [200.0, 10.0, 200.0, 10.0, 100.0][k]
	var st := {"head": Vector3(0, 0, yaw), "d1": 5.0, "d2": 1, "rows": []}
	var start := Vector3(0, 0, h)
	var r := _mesh_obj("Flare", {"life": 20 + (4 - k) + 1})
	r["update"] = func(o: Dictionary) -> void:
		var life: int = o["life"]          # client LifeTime at this tick
		var rows: Array = st["rows"]
		if life >= 8 and life < 20:
			for i in int(st["d2"]):
				st["d1"] = minf(15.0, st["d1"] + 1.5)
				var hd: Vector3 = st["head"]
				hd.x += 3.0 if k == 0 or k == 2 else (-3.0 if k == 1 or k == 3 else 0.0)
				hd.z += -st["d1"] if k in [0, 1, 4] else st["d1"]
				st["head"] = hd
				var b := FxLib.angle_basis(hd)
				rows.push_front([start + b * Vector3(0, -200, 0), b])
				if rows.size() > 15:
					rows.pop_back()
				if rows.size() >= 15:
					break
			st["d2"] += 4
		elif life < 8 and not rows.is_empty():
			rows.pop_back()
		var us := []
		for j in rows.size():
			us.append(float(rows.size() - j) / 14.0)
		_draw_joint(o, rows, 40.0, [0, 1], us)
	r["update"].call(r)


# ================================================================== MG-7 Impale (70)
## AT_SKILL_IMPALE is class-independent in the client (PLAYER_ATTACK_SKILL_SPEAR, same AttackStage / effect code
## for every caster), so the MG plays the Dark Knight implementation unchanged: fx_DK.gd cast_impale() runs on this
## cast's FxLib with this caster (weapon shine, 2 white Flare helix carriers at AT 8, 3 riding spears at AT 13-14).
var _dk: FxClass = null        # kept alive with this cast: its tick callables are bound to it

func cast_impale(skill: Dictionary) -> void:
	var dk: FxClass = load("res://scripts/fx/fx_DK.gd").new()
	_dk = dk
	dk.lib = lib
	dk.ch = ch
	dk.TARGET = TARGET
	dk.TARGET_H = TARGET_H
	dk.target_node = target_node
	dk.cast_impale(skill)
