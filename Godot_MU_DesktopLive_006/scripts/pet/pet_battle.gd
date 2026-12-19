## Waves of MU monsters walking in over the ground from every side of the screen, and the hero's automatic
## fighting, idle roaming and walk mode. Everything moves on the ground (x, z) inside the visible region
## (main.inside / keep_inside), with feet on main.ground_y.
## Monster definitions: data/monsters/monsters.json (see _analysis/desktop_live/DESIGN.md);
## hero skill timing/range/area: data/skill_combat.json.
extends Node

const MU_M := 0.01                 # MU units -> metres
const WALK_MPS := 3.0              # hero walking speed (m/s)
const STAY_MIN := 60.0             # walk mode: seconds the hero strolls around one map spot before moving on
const STAY_MAX := 90.0
const FLY_MPS := 4.2
const HP_MULT := 2.5              # monsters.json hp is in hits; area skills hit several, so scale up
const HERO_R := 0.35               # hero body radius (m) for spacing
const ACT_WALK := 15
const ACT_WALK_F := 16
const ACT_FLY := 34
const ACT_FLY_XBOW := 35
const ACT_SHOCK := 230          # PLAYER_SHOCK enum 236 - 6 (player.mub lacks the 6 riding actions 186-191)
const SIDES := ["left", "right", "far", "near"]

var main                           # pet_main.gd
var defs: Array = []
var maps: Array = []
var combat := {}
var monsters: Array = []           # MuMonster nodes (alive or dying)
var queue: Array = []              # pending spawns {t, def, side}
var next_wave := 8.0
var fx_root: Node3D

var hero_busy := 0.0
var hero_moving := false
var _pending := {}                 # skill chosen while walking into range
var _buff_t := 20.0
var _cbuff_t := 10.0               # DW: seconds of fighting until the next mid-fight buff
var _recent: Array = []            # keys of the last attack skills cast (newest first), for variety
var _roam_t := 4.0
var _roam_to = null                # Vector3 idle stroll target
var _stuck := 0.0
var _path := PackedVector3Array()  # walk mode
var _path_i := 0
var _stay := 0.0                   # walk mode: seconds left at the current map spot
var _pause := 0.0
var _traveling := false
var _rng := RandomNumberGenerator.new()
var _warm: Node3D = null           # fx_warm.gd: the hero's skill effects loading ahead of the first cast


func _ready() -> void:
	_rng.randomize()
	if FileAccess.file_exists("res://data/monsters/monsters.json"):
		var js: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/monsters/monsters.json"))
		defs = js.get("monsters", [])
		maps = js.get("maps", [])
	if FileAccess.file_exists("res://data/skill_combat.json"):
		combat = JSON.parse_string(FileAccess.get_file_as_string("res://data/skill_combat.json"))
	fx_root = Node3D.new()
	fx_root.name = "Fx"
	main.add_child.call_deferred(fx_root)
	_schedule()
	on_walk_mode.call_deferred()
	warm_fx.call_deferred()


## Loads the hero's skill effects (and the monsters') ahead of their first cast (fx_warm.gd).
func warm_fx() -> void:
	if is_instance_valid(_warm):
		_warm.queue_free()
	_warm = null
	if main.ch != null:
		_warm = preload("res://scripts/fx/fx_warm.gd").start(main, [String(main.ch.catalog["class"]), "monsters"])


func _schedule() -> void:
	var a := float(main.S.d["wave_min"])
	var b := maxf(a, float(main.S.d["wave_max"]))
	next_wave = _rng.randf_range(a, b)


func walk_mode() -> bool:
	return bool(main.S.d["walk"])


func on_hero_changed() -> void:
	hero_busy = 0.0
	hero_moving = false
	_pending = {}
	_roam_to = null
	warm_fx()


## Camera / window / terrain changed: re-ground every actor and bring the hero back into view.
func on_layout() -> void:
	var hero: MuCharacter = main.ch
	_path = PackedVector3Array()
	_roam_to = null
	_pending = {}
	if hero != null:
		var p: Vector3 = main.snap(hero.position)
		if walk_mode() and main.terrain != null:
			_new_path()
			if _path.size() > 0:
				p = _path[0]
		if not main.inside(p, main.HERO_H, main.HERO_HW) or not main.walkable(p):
			p = main.home
		hero.position = main.snap(p)
		_stop_walk()
	for m in monsters:
		if is_instance_valid(m):
			m.position = main.snap(m.position)


## Walk mode on: no waves, the alive monsters fade away.
func on_walk_mode() -> void:
	_path = PackedVector3Array()
	_pause = 0.0
	_stay = _rng.randf_range(STAY_MIN, STAY_MAX)
	if not walk_mode():
		return
	_clear_monsters()
	_pending = {}


## No more spawns; the alive monsters fade away.
func _clear_monsters() -> void:
	queue.clear()
	for m in alive():
		m.set_meta("leaving", true)
		var tw: Tween = m.create_tween()
		tw.tween_method(func(a: float): _set_actor_alpha(m, a), 1.0, 0.0, 0.7)
		tw.tween_callback(m.vanish)


## Showcase mode (pet_showcase.gd) on: the monsters fade away, no waves, the hero stops and the fight / walk mode
## pause (this node stops processing). Off: everything resumes as before, the next wave after the usual wait.
func set_paused(on: bool) -> void:
	if on:
		_clear_monsters()
		_stop_walk()
		_pending = {}
		_roam_to = null
		process_mode = Node.PROCESS_MODE_DISABLED
		return
	process_mode = Node.PROCESS_MODE_INHERIT
	hero_busy = 0.0
	_schedule()
	on_walk_mode()
	on_layout()


func _set_actor_alpha(m, a: float) -> void:
	if not is_instance_valid(m):
		return
	m.set_alpha(a)
	var sh = m.get_node_or_null("MuShadow")
	if sh != null:
		sh.set_alpha(a)


# ------------------------------------------------------------------ waves
func enabled_maps() -> Array:
	var on: Array = main.S.d["maps"]
	var out := []
	for m in maps:
		if on.is_empty() or m["key"] in on:
			out.append(m["key"])
	if out.is_empty():                # saved keys of maps that are no longer in the roster: all maps
		for m in maps:
			out.append(m["key"])
	return out


## A wave comes from 2..4 sides of the screen at once (left, right, far side, near side), a few monsters
## per side, at random places along each edge. The monsters come from one map; now and then (boss_chance) a boss
## of that map ends the wave, a little after the others. Golden monsters only come in the "golden" map's waves
## (a golden invasion, whose boss is a golden boss) or, with golden_chance, as one special in another wave.
func start_wave(map_key: String) -> void:
	if defs.is_empty() or walk_mode() or main.showcase != null:
		return
	var keys := enabled_maps()
	if map_key == "" and not keys.is_empty():
		map_key = keys[_rng.randi() % keys.size()]
	var normal := []
	var bosses := []
	var golden := []
	for d in defs:
		if bool(d.get("golden", false)) and not bool(d.get("boss", false)):
			golden.append(d)
		if map_key == "" or d.get("map", "") == map_key:
			(bosses if d.get("boss", false) else normal).append(d)
	if normal.is_empty():
		normal = bosses
	if normal.is_empty():
		return
	var n := int(main.S.d["wave_size"])
	var special := -1
	if map_key != "golden" and not golden.is_empty() and _rng.randf() < float(main.S.d.get("golden_chance", 0.0)):
		special = _rng.randi() % n
	var sides: Array = SIDES.duplicate()
	sides.shuffle()
	sides = sides.slice(0, clampi(_rng.randi_range(2, 4), 1, maxi(1, n)))
	var t := 0.0
	for i in n:
		var d: Dictionary = normal[_rng.randi() % normal.size()]
		if i == special:
			d = golden[_rng.randi() % golden.size()]
		if i == n - 1 and not bosses.is_empty() and _rng.randf() < float(main.S.d["boss_chance"]):
			d = bosses[_rng.randi() % bosses.size()]
			t += 1.5
		var side: String = sides[i % sides.size()] if i < sides.size() else sides[_rng.randi() % sides.size()]
		queue.append({"t": t, "def": d, "side": side})
		t += _rng.randf_range(0.15, 0.8)


## Test: a wave of the given monster keys ("kundun,medusa"), one each, from alternating sides.
func spawn_keys(list: String) -> void:
	var t := 0.0
	var i := 0
	for k in list.split(","):
		for d in defs:
			if d["key"] == k:
				queue.append({"t": t, "def": d, "side": SIDES[i % 2]})
				t += 0.3
				i += 1


func _mon_h(d: Dictionary) -> float:
	return float(d.get("box_max_z", 150.0)) * float(d.get("scale", 1.0)) * 0.01


func _mon_hw(d: Dictionary) -> float:
	return 0.45 * maxf(1.0, float(d.get("scale", 1.0)))


## Ground point just outside the visible region on `side`, so the monster walks in.
func _spawn_point(d: Dictionary, side: String) -> Vector3:
	var vs: Vector2 = main.view_size()
	var regs: Array = main.regions()
	var vr := Rect2(Vector2.ZERO, vs)
	var cb: Basis = main.cam.global_transform.basis
	var right := Vector3(cb.x.x, 0, cb.x.z).normalized()
	var fwd := Vector3(-cb.z.x, 0, -cb.z.z).normalized()
	var out := Vector3.ZERO
	var best := Vector3.ZERO
	for i in 8:
		match side:
			"left":
				out = -right
			"right":
				out = right
			"far":
				out = fwd
			_:
				out = -fwd
		var px: Vector2
		if regs.size() == 1:
			px = _edge_px(vr, side)
		else:
			# spanning: in over that edge of the hero's monitor, straight from off screen or from a dead corner; where
			# that edge borders another monitor, in over the window's edge instead (never seen popping up mid-screen)
			var hr: Rect2 = regs[main.region_at(main.to_px(main.ch.global_position))]
			px = _edge_px(hr, side)
			var probe := Vector2(px.x, hr.position.y - 20.0) if side == "far" else px
			if main.on_screen(probe):
				px = _edge_px(_edge_region(regs, side), side)
		var p: Vector3 = main.ground_at_px(px) + out * (_mon_hw(d) + 1.0)
		if main.terrain != null:
			var b: AABB = main.terrain.bounds()
			p.x = clampf(p.x, b.position.x + 0.6, b.end.x - 0.6)
			p.z = clampf(p.z, b.position.z + 0.6, b.end.z - 0.6)
		best = main.snap(p)
		if main.walkable(best):
			break
	return best


## Window pixel just past the `side` edge of rectangle `vr` (far: its top strip, pushed out along the view later).
func _edge_px(vr: Rect2, side: String) -> Vector2:
	match side:
		"left":
			return Vector2(vr.position.x - 20.0, vr.position.y + _rng.randf_range(0.3, 0.95) * vr.size.y)
		"right":
			return Vector2(vr.end.x + 20.0, vr.position.y + _rng.randf_range(0.3, 0.95) * vr.size.y)
		"far":
			return vr.position + Vector2(_rng.randf_range(0.08, 0.92) * vr.size.x, _rng.randf_range(0.0, 0.12) * vr.size.y)
	return Vector2(vr.position.x + _rng.randf_range(0.12, 0.88) * vr.size.x, vr.end.y + 20.0)


## A monitor region touching the window's `side` edge (a random one when several do).
func _edge_region(regs: Array, side: String) -> Rect2:
	var keys := []
	for r: Rect2 in regs:
		match side:
			"left": keys.append(r.position.x)
			"right": keys.append(-r.end.x)
			"far": keys.append(r.position.y)
			_: keys.append(-r.end.y)
	var lo: float = keys.min()
	var cand := []
	for i in regs.size():
		if float(keys[i]) <= lo + 1.0:
			cand.append(regs[i])
	return cand[0] if cand.size() == 1 else cand[_rng.randi() % cand.size()]


func _spawn(d: Dictionary, side: String) -> void:
	if not ResourceLoader.exists("res://scripts/mu_monster.gd"):
		return
	var m = load("res://scripts/mu_monster.gd").new()
	main.add_child(m)
	m.setup(d)
	m.position = _spawn_point(d, side)
	m.set_meta("hp", float(d.get("hp", 3)) * HP_MULT)
	m.set_meta("hp_max", float(d.get("hp", 3)) * HP_MULT)
	m.set_meta("cd", _rng.randf_range(0.2, 0.8))
	m.set_meta("side", side)
	m.face_point(main.ch.global_position)
	m.play("walk", true)
	m.gone.connect(func(): monsters.erase(m))
	if bool(main.S.d["shadow"]):
		_attach_shadow(m)
	if bool(main.S.d["hp_bars"]):
		_add_hp_bar(m)
	monsters.append(m)
	# spawned where it can already be seen (far side at a low pitch): fade in instead of popping up
	var px: Vector2 = main.to_px(m.global_position + Vector3.UP * _mon_h(d) * 0.5)
	if not main.cam.is_position_behind(m.global_position) and main.on_screen(px):
		_set_actor_alpha(m, 0.0)
		var tw: Tween = m.create_tween()
		tw.tween_method(func(a: float): _set_actor_alpha(m, a), 0.0, 1.0, 0.8)


func _attach_shadow(m) -> void:
	var o: Dictionary = main.shadow_opts()
	o["min_actor_alpha"] = 0.3
	MuShadow.attach(m, m, o)


func alive() -> Array:
	var out := []
	for m in monsters:
		if is_instance_valid(m) and not m.is_dead() and not m.has_meta("leaving"):
			out.append(m)
	return out


# ------------------------------------------------------------------ frame
func _process(delta: float) -> void:
	if main.ch == null:
		return
	if queue.is_empty() and alive().is_empty() and not walk_mode():
		if bool(main.S.d["waves"]) and not defs.is_empty():
			next_wave -= delta
			if next_wave <= 0.0:
				start_wave("")
				_schedule()
	for q in queue.duplicate():
		q["t"] -= delta
		if q["t"] <= 0.0:
			queue.erase(q)
			_spawn(q["def"], q["side"])
	for m in monsters.duplicate():
		if is_instance_valid(m) and not m.is_dead() and not m.has_meta("leaving"):
			_monster_ai(m, delta)
	if not main.is_dragging() and not _traveling:
		if walk_mode():
			_walk_ai(delta)
		else:
			_hero_ai(delta)
	_ground_shadows()
	_update_hp_bars()
	for c in fx_root.get_children():
		if c is FxLib:
			c.set_meta("age", float(c.get_meta("age", 0.0)) + delta)
			if c.get_meta("age") > 1.0 and c.idle():
				c.queue_free()


## Shadows are flattened onto the plane at each actor's feet (terrain height in scenery mode).
func _ground_shadows() -> void:
	var hero: MuCharacter = main.ch
	if hero.shadow != null:
		hero.shadow.set_ground_y(hero.global_position.y)
	for m in monsters:
		if is_instance_valid(m):
			var sh = m.get_node_or_null("MuShadow")
			if sh != null:
				sh.set_ground_y(m.global_position.y)


static func _flat(v: Vector3) -> Vector2:
	return Vector2(v.x, v.z)


## Monsters walk to a ring around the hero at their attack reach, keep apart from each other, stay inside the
## visible region once they have entered it, then attack.
func _monster_ai(m, delta: float) -> void:
	var d: Dictionary = m.def
	var hero: MuCharacter = main.ch
	var hp := _flat(hero.position)
	var mp := _flat(m.position)
	var to_hero := hp - mp
	var dist := to_hero.length()
	var reach: float = float(d.get("attack_range", 180)) * MU_M + HERO_R
	var dir := -to_hero / dist if dist > 0.01 else Vector2(1, 0)
	var goal := hp + dir * reach * 0.85
	var mh := _mon_h(d)
	var mhw := _mon_hw(d) * 0.8
	if not main.inside(main.snap(Vector3(goal.x, 0, goal.y)), mh, mhw):
		# that slot around the hero is off screen (hero near an edge): take the nearest slot that is visible
		var a0 := atan2(dir.y, dir.x)
		var found := false
		for k in range(1, 10):
			for sg in [1.0, -1.0]:
				var a: float = a0 + sg * k * 0.35
				var c := hp + Vector2(cos(a), sin(a)) * reach * 0.85
				if main.inside(main.snap(Vector3(c.x, 0, c.y)), mh, mhw):
					goal = c
					found = true
					break
			if found:
				break
	var move := goal - mp
	var speed: float = float(d.get("move_speed", 10.0)) * 25.0 * MU_M
	var vel := Vector2.ZERO
	var hidden: bool = main.in_dead_area(m.position, mh, mhw)   # spanning: partly in a dead corner, step out of it
	if (dist > reach * 0.9 or move.length() > 0.3 or hidden) and move.length() > 0.03:
		vel = move.normalized() * speed
	# spacing: push apart from the other monsters (and off the hero)
	var sep := Vector2.ZERO
	var my_r: float = _mon_hw(d)
	for o in monsters:
		if o == m or not is_instance_valid(o) or o.is_dead():
			continue
		var dv: Vector2 = mp - _flat(o.position)
		var gap: float = (my_r + _mon_hw(o.def)) * 0.8
		var l := dv.length()
		if l < gap:
			sep += (dv / l if l > 0.001 else Vector2(_rng.randf_range(-1, 1), _rng.randf_range(-1, 1)).normalized()) * (gap - l)
	if dist < HERO_R + my_r * 0.6:
		sep += dir * (HERO_R + my_r * 0.6 - dist)
	vel += sep * 2.5
	if vel.length() > speed * 1.2:
		vel = vel.normalized() * speed * 1.2
	var walking := false
	if vel.length() > 0.05:
		var step := vel * delta
		var to: Vector3 = m.position + Vector3(step.x, 0, step.y)
		var np: Vector3 = main.keep_inside(m.position, to, mh, mhw)
		walking = _flat(np - m.position).length() > speed * delta * 0.2
		m.position = np
	if walking and (dist > reach + 0.05 or move.length() > 0.3):
		m.face_point(m.global_position + Vector3(vel.x, 0, vel.y))
		if m.current_anim() != "walk":
			m.play("walk", true)
		return
	m.face_point(hero.global_position)
	if dist > reach + 0.05:
		if m.current_anim() == "walk":
			m.play("stop1", true)
		return
	if m.current_anim() == "walk":
		m.play("stop1", true)
	var cd: float = m.get_meta("cd") - delta
	if cd <= 0.0 and not m.is_busy():
		var hit_in: float = m.attack(hero, fx_root)
		var tmr := get_tree().create_timer(maxf(0.05, hit_in))
		tmr.timeout.connect(_hero_hit.bind(m))
		cd = hit_in + _rng.randf_range(1.2, 2.6)
	m.set_meta("cd", cd)


func _hero_hit(m) -> void:
	if main.ch == null or walk_mode() or main.showcase != null:
		return
	var tier := 1
	if is_instance_valid(m):
		tier = int(m.def.get("tier", 1))
	_number(main.ch.global_position + Vector3(0, 2.0, 0), str(_rng.randi_range(20, 60) * tier), Color(1, 0.25, 0.2), 0.8)
	if hero_busy <= 0.0 and not hero_moving and main.ch.has_act(ACT_SHOCK):
		main.ch.play(ACT_SHOCK, false)
		hero_busy = 0.35


# ------------------------------------------------------------------ hero
func _skills(use: String) -> Array:
	var out := []
	var cls: String = main.ch.catalog["class"]
	var table: Dictionary = combat.get(cls, {})
	for s in main.ch.catalog.get("skills", []):
		var c: Dictionary = table.get(s["key"], {})
		if c.is_empty():
			c = {"use": "attack", "range": 600, "area": "around_target", "radius": 150, "hits": [0.9], "weight": 1}
		if String(c.get("use", "attack")) == use and float(c.get("weight", 1)) > 0.0:
			out.append([s, c])
	return out


## Player action of skill s on character `who`: its flying variant while winged, the mount's attack while riding.
## (Shared with pet_showcase.gd, like chain_casts and cast_fx.)
static func skill_act(who: MuCharacter, s: Dictionary) -> int:
	var a := int(s["action"])
	if who.has_wing() and s.has("action_fly"):
		a = int(s["action_fly"])
	return who.attack_action(a)


## The casts of skill s with its skill_combat.json entry c as [[delay s, skill]...]: one, or with "chain": n, n back
## to back at "anim_speed" x the animation speed ("chain_pairs" is handed to the effect per cast).
static func chain_casts(who: MuCharacter, s: Dictionary, c: Dictionary) -> Array:
	var n: int = int(c.get("chain", 1))
	if n <= 1:
		return [[0.0, s]]
	var sp: float = maxf(1.0, float(c.get("anim_speed", 1.0)))
	var period: float = maxf(0.3, who.action_duration(skill_act(who, s)) / sp)
	var pairs: Array = c.get("chain_pairs", [])
	var out := []
	for k in n:
		var sk := s.duplicate()
		sk["anim_speed"] = sp
		sk["chain_k"] = k
		if k < pairs.size():
			sk["pairs"] = int(pairs[k])
		out.append([period * k, sk])
	return out


## Plays skill s on `who` and starts its effect under `root`, aimed at `target`: a node (live target), a Vector3
## (fixed feet point in the caster's MU frame, forward = -Y) or null (the effect's own default target).
## Returns the action's length (s) at the skill's "anim_speed".
static func cast_fx(who: MuCharacter, s: Dictionary, root: Node, target = null) -> float:
	var act := skill_act(who, s)
	var sp: float = maxf(1.0, float(s.get("anim_speed", 1.0)))
	who.play(act, false)
	who.action_kps *= sp
	var fx = load("res://scripts/fx/skill_fx.gd").new()
	fx.mu_xform_on_ready = false
	fx.character = who
	root.add_child(fx)
	fx.global_transform = who.mu_root.global_transform
	fx.setup()
	if fx.impl != null and target is Node3D:
		fx.impl.TARGET = fx.global_transform.affine_inverse() * (target as Node3D).global_position
		fx.impl.target_node = target
	elif fx.impl != null and target is Vector3:
		fx.impl.TARGET = target
	fx.cast(s)
	return maxf(0.4, who.action_duration(act) / sp)


func _hero_ai(delta: float) -> void:
	var hero: MuCharacter = main.ch
	if _cbuff_t > 0.0 and not monsters.is_empty():
		_cbuff_t -= delta
	if hero_busy > 0.0:
		hero_busy -= delta
		return
	var foes := _visible_foes()
	if foes.is_empty():
		_pending = {}
		_idle(delta)
		return
	_roam_to = null
	var target = foes[0]
	var hp := _flat(hero.position)
	for f in foes:
		if hp.distance_to(_flat(f.position)) < hp.distance_to(_flat(target.position)):
			target = f
	var dist: float = hp.distance_to(_flat(target.position))
	if _pending.is_empty() and _combat_buff():
		return
	if _pending.is_empty():
		_pending = _choose(target, foes)
		if _pending.is_empty():
			return
	var rng_m: float = _reach(_pending["c"], target)
	if dist > rng_m:
		var tp := _flat(target.position)
		var dir := (hp - tp).normalized() if dist > 0.01 else Vector2(1, 0)
		var w2 := tp + dir * rng_m * 0.85
		var want: Vector3 = main.snap(Vector3(w2.x, 0, w2.y))
		# keep room around the hero for the monsters' ring: fight no closer to the screen edges than this
		if not main.inside(want, main.HERO_H * 1.7, 2.2):
			want = main.keep_inside(main.home, want, main.HERO_H * 1.7, 2.2)
		if _flat(want).distance_to(hp) > 0.3 and _walk_to(want, 0.05, delta):
			return
	_stop_walk()
	_cast(_pending["s"], _pending["c"], target)
	_pending = {}


## DW casts its buffs (Soul Barrier, Expansion of Wizardry, Teleport...) now and then during a fight too,
## not only while idle. Returns true when a buff was cast this frame.
func _combat_buff() -> bool:
	if String(main.ch.catalog["class"]) != "DW" or _cbuff_t > 0.0:
		return false
	_cbuff_t = _rng.randf_range(9.0, 16.0)
	var buffs := _skills("buff")
	if buffs.is_empty():
		return false
	var b: Array = buffs[_rng.randi() % buffs.size()]
	_stop_walk()
	_cast(b[0], b[1], null)
	return true


## Monsters the hero may fight: alive and at least partly on screen (the ones still walking in are ignored).
func _visible_foes() -> Array:
	var out := []
	for m in alive():
		var c: Vector3 = m.global_position + Vector3.UP * minf(m.height_m() * 0.5, 1.2)
		if not main.cam.is_position_behind(c) and main.on_screen(main.to_px(c), -20.0) \
				and c.distance_to(main.cam.global_position) < main.max_dist:
			out.append(m)
	return out


## No monsters: stand at home facing the viewer, now and then stroll a little around home, cast a buff.
func _idle(delta: float) -> void:
	var hero: MuCharacter = main.ch
	if _roam_to != null:
		if _walk_to(_roam_to, 0.08, delta):
			return
		_roam_to = null
		_roam_t = _rng.randf_range(4.0, 11.0)
	hero.rotation.y = lerp_angle(hero.rotation.y, main.face_cam_yaw() + deg_to_rad(float(main.S.d["hero_yaw"])), minf(1.0, delta * 4.0))
	_roam_t -= delta
	if _roam_t <= 0.0:
		# far from home (after a fight / a drag): go back; else a short stroll around home
		if _flat(hero.position).distance_to(_flat(main.home)) > 3.0:
			_roam_to = main.random_ground(_rng, main.HERO_H, main.HERO_HW, main.home, 1.0)
		else:
			_roam_to = main.random_ground(_rng, main.HERO_H, main.HERO_HW, main.home, 2.6)
		return
	_buff_t -= delta
	if _buff_t <= 0.0:
		_buff_t = _rng.randf_range(25.0, 50.0)
		var buffs := _skills("buff")
		if not buffs.is_empty():
			var b: Array = buffs[_rng.randi() % buffs.size()]
			_cast(b[0], b[1], null)


# ------------------------------------------------------------------ walk mode
## The hero strolls along MuTerrain.walk_path() through the spot, pausing now and then; after STAY_MIN..STAY_MAX
## seconds at a spot it finishes the current stroll and fades over to another spot or map.
## Without scenery it strolls over the visible ground.
func _walk_ai(delta: float) -> void:
	var hero: MuCharacter = main.ch
	_stay -= delta
	if hero_busy > 0.0:
		hero_busy -= delta
		return
	if _pause > 0.0:
		_pause -= delta
		hero.rotation.y = lerp_angle(hero.rotation.y, main.face_cam_yaw(), minf(1.0, delta * 2.0))
		return
	if _path_i >= _path.size():
		if main.terrain != null and _path.size() > 0 and _stay <= 0.0:
			_travel()
			return
		_new_path()
		if _path.is_empty():
			return
	var p: Vector3 = _path[_path_i]
	if not _walk_to(p, 0.15, delta):
		_path_i += 1
		if _rng.randf() < 0.3:
			_pause = _rng.randf_range(1.5, 4.0)


func _new_path() -> void:
	_path = PackedVector3Array()
	_path_i = 0
	var hero: MuCharacter = main.ch
	var pts := PackedVector3Array()
	if main.terrain != null:
		pts = main.terrain.walk_path(_rng)
	else:
		for i in 5:
			pts.append(main.random_ground(_rng, main.HERO_H, main.HERO_HW))
	var last := hero.position
	for q in pts:
		var c: Vector3 = main.keep_inside(main.home, main.snap(q), main.HERO_H, main.HERO_HW)
		if _flat(c).distance_to(_flat(last)) > 0.6:
			_path.append(c)
			last = c


func _travel() -> void:
	var ms: Array = main.terrain_maps()
	if ms.is_empty():
		_new_path()
		return
	var cands := []
	for m in ms:
		for sp in m.get("spots", []):
			if not (m["key"] == main.cur_map and sp["key"] == main.cur_spot):
				# same map: other spot; else another map (about half the time each)
				cands.append([m["key"], sp["key"], 1.0 if m["key"] == main.cur_map else 1.5 / maxf(1.0, float(m.get("spots", []).size()))])
	if cands.is_empty():
		_new_path()
		return
	var tot := 0.0
	for c in cands:
		tot += c[2]
	var r := _rng.randf() * tot
	var pick: Array = cands[-1]
	for c in cands:
		r -= c[2]
		if r <= 0.0:
			pick = c
			break
	_stop_walk()
	_traveling = true
	if main.args.has("print_walk"):
		print("walk: %.1f s  %s/%s -> %s/%s" % [main._elapsed, main.cur_map, main.cur_spot, pick[0], pick[1]])
	await main.travel(pick[0], pick[1])
	_traveling = false
	_pause = _rng.randf_range(0.5, 1.5)
	_stay = _rng.randf_range(STAY_MIN, STAY_MAX)


## Distance (m, on the ground) the hero must close to before casting: the skill's range, or its radius for
## self-centred area skills, plus the target's body size.
func _reach(c: Dictionary, target) -> float:
	var r: float = float(c.get("range", 600))
	if String(c.get("area", "target")) == "around_self":
		r = minf(r, float(c.get("radius", 200)))
	return r * MU_M * 0.85 + _body(target)


func _body(m) -> float:
	return 0.3 * maxf(1.0, float(m.def.get("scale", 1.0))) if is_instance_valid(m) else 0.3


func _choose(target, foes: Array) -> Dictionary:
	var opts := _skills("attack")
	if opts.is_empty():
		return {}
	# DW: favour a varied rotation: skills cast recently are much less likely, and the crowd bonus of area
	# skills is capped so single-target spells still come up in big fights
	var varied := String(main.ch.catalog["class"]) == "DW"
	var total := 0.0
	var scored := []
	for o in opts:
		var c: Dictionary = o[1]
		var w: float = float(c.get("weight", 1))
		var area: String = c.get("area", "target")
		if area != "target":
			var r: float = float(c.get("radius", 150)) * MU_M
			var n := 0
			for f in foes:
				if _flat(f.position).distance_to(_flat(target.position)) <= r + 0.3:
					n += 1
			var bonus := 1.0 + 0.6 * float(n - 1)
			w *= minf(bonus, 1.6) if varied else bonus
		if varied:
			var age := _recent.find(String(o[0]["key"]))
			if age >= 0:
				w *= [0.03, 0.15, 0.35, 0.55, 0.75, 0.9][age]
		scored.append([w, o])
		total += w
	var pick := _rng.randf() * total
	var got: Array = scored[-1][1]
	for e in scored:
		pick -= e[0]
		if pick <= 0.0:
			got = e[1]
			break
	if varied:
		_recent.push_front(String(got[0]["key"]))
		if _recent.size() > 6:
			_recent.resize(6)
	return {"s": got[0], "c": got[1]}


## One step towards ground point p (x, z); keeps inside the visible region. Returns true while still walking
## (false once there, or when blocked for a moment).
func _walk_to(p: Vector3, tol: float, delta: float) -> bool:
	var hero: MuCharacter = main.ch
	var d := _flat(p) - _flat(hero.position)
	if d.length() <= tol:
		_stop_walk()
		return false
	var fly := hero.has_wing()
	var spd := FLY_MPS if fly else WALK_MPS
	var step := d.normalized() * minf(d.length(), spd * delta)
	var np: Vector3 = main.keep_inside(hero.position, hero.position + Vector3(step.x, 0, step.y), main.HERO_H, main.HERO_HW)
	var moved := _flat(np - hero.position).length()
	hero.position = np
	_stuck = _stuck + delta if moved < step.length() * 0.2 else 0.0
	if _stuck > 0.4:
		_stuck = 0.0
		_stop_walk()
		return false
	hero.rotation.y = lerp_angle(hero.rotation.y, atan2(d.x, d.y), minf(1.0, delta * 10.0))
	if not hero_moving:
		hero_moving = true
		var act := hero.walk_action(ACT_WALK)
		if fly and not hero.mounted():
			act = ACT_FLY
		elif not hero.mounted() and hero.catalog.get("female", false):
			act = ACT_WALK_F
		hero.play(act, true)
	return true


func _stop_walk() -> void:
	if hero_moving:
		hero_moving = false
		main.ch.play_idle()


## Cast `s` at `target` (null = no target: buff / flourish). A combat entry with "chain": n casts it n times
## back to back at "anim_speed" x the animation speed ("chain_pairs" is handed to the effect per cast).
func _cast(s: Dictionary, c: Dictionary, target) -> void:
	var casts := chain_casts(main.ch, s, c)
	if casts.size() <= 1:
		_cast_one(s, c, target)
		return
	var hero: MuCharacter = main.ch
	for e in casts:
		var sk: Dictionary = e[1]
		if float(e[0]) <= 0.0:
			_cast_one(sk, c, target)
		else:
			get_tree().create_timer(float(e[0])).timeout.connect(func():
				if main.ch == hero and is_instance_valid(hero):
					_cast_one(sk, c, target if is_instance_valid(target) else null))
	hero_busy = float(casts[1][0]) * casts.size() + 0.12   # n periods


func _cast_one(s: Dictionary, c: Dictionary, target) -> void:
	var hero: MuCharacter = main.ch
	if target != null:
		var d: Vector3 = target.global_position - hero.global_position
		hero.rotation.y = atan2(d.x, d.z)
	if main.args.has("print_cast"):   # test: log every cast (skill, chain index, time)
		print("cast %.1f %s k=%s pairs=%s" % [main._elapsed, s["key"], s.get("chain_k", "-"), s.get("pairs", "-")])
	var sp: float = maxf(1.0, float(s.get("anim_speed", 1.0)))
	hero_busy = cast_fx(hero, s, fx_root, target) + 0.12
	if target == null or String(c.get("use", "attack")) != "attack":
		return
	# projectile skills: hit times were measured at distance `ref` (MU units); shift by travel time at `speed`
	# a faster animation releases the effect earlier (DW casts release at 0.56 s at normal speed)
	var shift := -0.56 * (1.0 - 1.0 / sp) if sp > 1.0 else 0.0
	if c.has("ref") and c.has("speed") and float(c["speed"]) > 0.0:
		var dist_mu: float = _flat(target.position - hero.position).length() / MU_M
		shift += (dist_mu - float(c["ref"])) / float(c["speed"])
	for t in c.get("hits", [0.9]):
		var tmr := get_tree().create_timer(maxf(0.05, float(t) + shift))
		tmr.timeout.connect(_apply_hits.bind(c, target, hero.position, hero.rotation.y))


func _apply_hits(c: Dictionary, target, from: Vector3, yaw: float) -> void:
	var area: String = c.get("area", "target")
	var r: float = float(c.get("radius", 150)) * MU_M
	var rng_m: float = float(c.get("range", 600)) * MU_M
	var centre := _flat(target.position if is_instance_valid(target) else from)
	var src := _flat(from)
	var victims := []
	for m in alive():
		var mp := _flat(m.position)
		match area:
			"target":
				if m == target:
					victims.append(m)
			"around_target":
				if mp.distance_to(centre) <= r + 0.25 + _body(m):
					victims.append(m)
			"around_self":
				if mp.distance_to(src) <= r + 0.35 + _body(m):
					victims.append(m)
			"line":
				var fwd := Vector2(sin(yaw), cos(yaw))
				var rel := mp - src
				var along := rel.dot(fwd)
				if along > -0.2 and along <= rng_m + 0.3 and (rel - fwd * along).length() <= r + 0.3 + _body(m):
					victims.append(m)
	for m in victims:
		_damage(m)


func _damage(m) -> void:
	var roll := _rng.randf()
	var dmg := 1.0
	var col := Color(1.0, 0.78, 0.28)
	var big := 1.0
	if roll < 0.12:
		dmg = 2.0
		col = Color(0.35, 0.95, 0.55)    # excellent
		big = 1.25
	elif roll < 0.25:
		dmg = 1.5
		col = Color(0.4, 0.65, 1.0)      # critical
		big = 1.12
	var hp: float = float(m.get_meta("hp")) - dmg
	m.set_meta("hp", hp)
	var lvl := 0
	for sl in main.ch.levels:
		lvl += int(main.ch.levels[sl])
	var shown := int((900 + lvl * 120 + _rng.randi_range(0, 900)) * dmg)
	_number(m.global_position + Vector3(0, m.height_m() + 0.1, 0), str(shown), col, big)
	if hp <= 0.0:
		m.die()
		# the client stops drawing a monster's shadow once it fades below alpha 0.3 (corpse fades after ~2 s)
		get_tree().create_timer(2.6).timeout.connect(_hide_shadow.bind(m.get_instance_id()))
	else:
		m.hurt()


func _hide_shadow(id: int) -> void:
	var m = instance_from_id(id)
	if m != null and m.has_node("MuShadow"):
		m.get_node("MuShadow").enabled = false


func set_shadows(on: bool) -> void:
	for m in alive():
		var s = m.get_node_or_null("MuShadow")
		if on and s == null:
			_attach_shadow(m)
		elif s != null:
			s.enabled = on
			s.set_shadow_alpha(main.shadow_alpha())


func hero_flourish() -> void:
	if hero_busy > 0.0 or main.ch == null or main.showcase != null:
		return
	var opts := _skills("attack")
	if opts.is_empty():
		return
	var o: Array = opts[_rng.randi() % opts.size()]
	main.ch.rotation.y = main.face_cam_yaw() + PI * 0.5 * (1.0 if _rng.randf() < 0.5 else -1.0)
	_cast(o[0], {"use": "show"}, null)


# ------------------------------------------------------------------ floating numbers / hp bars
func _number(at: Vector3, text: String, col: Color, big: float) -> void:
	if not bool(main.S.d["damage_numbers"]):
		return
	var l := Label3D.new()
	l.text = text
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.render_priority = 20
	l.outline_render_priority = 19
	l.font_size = int(30 * big)
	l.outline_size = 8
	l.modulate = col
	l.outline_modulate = Color(0, 0, 0, 0.85)
	l.pixel_size = 1.0 / main.px_per_m * clampf(main.px_per_m / 120.0, 0.7, 1.6)
	l.position = at + Vector3(_rng.randf_range(-0.2, 0.2), 0, 0)
	main.add_child(l)
	var tw := l.create_tween()
	tw.set_parallel(true)
	tw.tween_property(l, "position:y", at.y + 0.9, 1.1).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	tw.tween_property(l, "modulate:a", 0.0, 0.5).set_delay(0.65)
	tw.tween_property(l, "outline_modulate:a", 0.0, 0.5).set_delay(0.65)
	tw.chain().tween_callback(l.queue_free)


func _add_hp_bar(m) -> void:
	var root := Node3D.new()
	root.name = "HpBar"
	for i in 2:
		var mi := MeshInstance3D.new()
		var q := QuadMesh.new()
		q.size = Vector2(0.7, 0.06) if i == 0 else Vector2(0.66, 0.035)
		mi.mesh = q
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		mat.no_depth_test = true
		mat.render_priority = 10 + i
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.albedo_color = Color(0, 0, 0, 0.7) if i == 0 else Color(0.85, 0.08, 0.05)
		mi.material_override = mat
		mi.name = "Bg" if i == 0 else "Fill"
		root.add_child(mi)
	m.add_child(root)
	root.top_level = true


func _update_hp_bars() -> void:
	for m in monsters:
		if not is_instance_valid(m):
			continue
		var bar: Node3D = m.get_node_or_null("HpBar")
		if bar == null:
			continue
		if m.is_dead():
			bar.visible = false
			continue
		bar.global_position = m.global_position + Vector3(0, m.height_m() + 0.18, 0)
		var f: float = clampf(float(m.get_meta("hp")) / float(m.get_meta("hp_max")), 0.0, 1.0)
		var fill: MeshInstance3D = bar.get_node("Fill")
		(fill.mesh as QuadMesh).size.x = 0.66 * f
		(fill.mesh as QuadMesh).center_offset.x = -0.33 * (1.0 - f)
