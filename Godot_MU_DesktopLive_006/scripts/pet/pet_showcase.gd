## Showcase mode ("Trưng bày"): the classes chosen in setting "showcase_classes" (any of DW DK ELF DL MG, in its
## order, left to right) stand in one row facing the viewer, each in the equipment / levels saved for that class
## (settings "equip" / "levels"). Nobody walks.
## One character at a time, every few seconds, casts one of its class's support skills (skill_combat.json
## "use": "buff", with its real effect) or does a chat emote (every one of the client's, EMOTES) -- never two at once,
## never the same action twice in a row. pet_main pauses the battle / walk mode and hides the hero while this node
## lives (pet_main.set_showcase).
##
## Emotes: the client's chat gestures. Chat text holding one of the words of a row of UI::Chat::CheckChatText
## (MuMain src/source/UI/Chat/ChatInput.cpp; words case-sensitive, English Game.en.resx) plays its PLAYER_* action
## (SetActionClass; other players: WSclient.cpp ReceiveAction AT_* -> SetAction). Female classes (ELF) use the
## _FEMALE1 variant except RESPECT1..RUSH1, which have none (ZzzInterface.cpp SetActionClass); "/dance" is
## PLAYER_POINT_DANCE (UI::Chat::IsDanceCommand). Not chat emotes, left out: SCISSORS / ROCK / PAPER and
## KOREA_HANDCLAP (no chat word), JACK / SANTA (transformation rings), SIT / POSE / HEALING (seats / objects).
## player.mub (_dl/mumain_bin/player.bmd) was built without the 6
## riding skill actions of YDG_ADD_SKILL_RIDING_ANIMATIONS (PLAYER_SKILL_GIGANTICSTORM_UNI .. ATTACK_SKILL_WHEEL_FENRIR,
## enum 186..191), so from PLAYER_DEFENSE1 on its action index is the enum value - 6 (284 actions = 290 - 6; checked on
## the poses: RESPECT1 217 kneels, SALUTE1 218 raises the hand to the head, SCISSORS/ROCK/PAPER 219-221 are 8 keys
## each, POINT_DANCE 227 is the 100-key dance, DIE1 231 falls to the ground).
## PlaySpeed 0.32 keys/tick (ZzzOpenData.cpp: PLAYER_DEFENSE1..PLAYER_SHOCK). The client blocks chat emotes while
## riding (CanUseChatEmote), so a mounted character only casts its buffs and attack skills.
## Weapons on the back: the client carries them on the back during PLAYER_GREETING1..PLAYER_SALUTE1 (bye, clap, cry,
## cold, respect, salute; newer sources also the point dance) and in safe zones during every action
## (ZzzCharacter.cpp RenderCharacterBackItem). The showcase plays the emotes as in town: weapons on the back
## (MuCharacter.set_weapons_on_back) for PLAYER_GREETING1..PLAYER_SALUTE1 and the point dance; the others (/hustle,
## /come on, /look around, cheers, /rush) keep them in hand as outside a safe zone ("back": false).
##
## Attack skills: now and then (ATTACK_CHANCE of a turn) a character casts one of its class's most spectacular attack
## skills (SHOW_SKILLS) through the battle's code path (pet_battle.cast_fx / chain_casts), still facing the viewer,
## at an invisible point TARGET_FWD ahead of it -- no monsters, no hits, no damage numbers.
## Normal attacks: NORMAL_CHANCE of a turn is a plain attack combo of 1-3 swings (SetPlayerAttack's action for the
## weapons, SwordCount stepping), so the weapons' attack trails (MuWeaponBlur) show; a bow / crossbow shoots one arrow
## per swing like the skills' arrows (fx_ELF.arrow). Mounted: the mount's attack action (Dark Horse / Fenrir).
## Synchronized moment ("đồng diễn", setting showcase_sync = % of the turns, showcase_sync_kind both / emote / skill):
## instead of one character's turn, all of them act on the same frame -- either the same emote (EMOTES "w": /rush
## most often, then the greeting /hello /hi /welcome; a mounted character, which the client lets do no emote outside
## town, casts one of its buffs meanwhile) or each a random one of its attack skills and buffs (at most once per
## SYNC_SKILL_GAP s: ~10-20 fps less while they play). Test: --showcase_all_at=t1,t2 (app seconds),
## --showcase_all_pick=emote:rush | emote | skill | DW:nova,DK:impale (forces the kind / emote / skills),
## --showcase_sync=N, --showcase_sync_kind=emote (override the settings for this run).
extends Node3D

const Battle := preload("res://scripts/pet/pet_battle.gd")

const CLASSES := ["DW", "DK", "ELF", "DL", "MG"]   # every class the showcase can show (setting showcase_classes)
const GAP := 0.0                # metres between the stance boxes of two neighbours: idle wings / weapons at most touch
const GAP_MOBILE := -0.4        # narrow phone screen: neighbours' wing tips may overlap a little (bigger characters)
const STEP_MIN := 1.0           # metres between two neighbours' feet at least
const PX_MIN := 20.0             # never zoom out further than this many pixels per metre (a degenerate camera hangs the GPU)
const ZOOM_MIN := 0.3           # setting showcase_zoom: the user's size, times the size that just fits the window
const ZOOM_MAX := 2.5
const EDGE_PX := 6.0            # free margin around the row, pixels (as pet_main.EDGE_PX) ...
const EDGE_FRAC := 0.015        # ... plus this share of the shorter window side
const BOX_PAD := 0.05           # metres added around a measured box (key interpolation)
const REACH_FRAC := 0.05        # share of its size added to a reach box (poses between the sampled keys)
const POSE_SAMPLES := 6         # poses sampled per action at least when measuring the boxes
const CLOCK_PHASES := 64        # poses sampled at most of a part looping on its own clock (wing, animated weapon, mount)
const WATCH_S := 0.1            # s between two live checks of one character's model box against its reach box
const EMOTE_KPS := 0.32 * 25.0  # client PlaySpeed 0.32 keys/tick at 25 ticks/s
const GAP_MIN := 1.0            # seconds of rest between two actions
const GAP_MAX := 2.4
const BUFF_CHANCE := 0.5        # a class with support skills: share of its other turns spent on them (rest: emotes)
const ATTACK_CHANCE := 0.3      # share of a character's other turns spent on one of its SHOW_SKILLS
const NORMAL_CHANCE := 0.18     # share of a character's turns spent on a normal attack combo (taken from the others)
const NORMAL_MAX := 3           # swings per normal attack turn at most (1..NORMAL_MAX)
const SYNC_DEFAULT := 10        # setting showcase_sync when missing: % of the turns that are a synchronized moment
const SYNC_SKILL_GAP := 30.0    # s at least between two synchronized skill moments (heavy: many effects at once)
const SYNC_EMOTE_SHARE := 0.5   # showcase_sync_kind "both": share of the synchronized moments that are emotes
## SHOW_SKILLS left out of the group moment: Nova alone is ~3000 sprites (group 46 -> 36 fps overlay, 31 -> 24 fps
## scenery on the Iris Xe test laptop) and blasts at 2.2 s, after the others are over. It still comes in solo turns.
const GROUP_SKIP := ["nova"]
## SHOW_SKILLS whose action is left out of the camera fit: their high jumps (DW Meteor Storm / Hellfire, DK Strike of
## Destruction leap ~1.5 m) would zoom a wide, low window out by a quarter; the user prefers the character to jump out
## of view for a moment and the row to keep its size.
const FIT_SKIP := ["meteor_storm", "hellfire", "strike_of_destruction"]
const MAKE_MS := 10.0           # the row's build: a character's items go on in the next frame past this many ms ...
const MEASURE_MS := 12.0        # ... and its measuring past these (_measure spread over frames)
const TARGET_FWD := 250.0       # MU units ahead (towards the viewer) of the invisible target of an attack skill
## Formations (setting showcase_formation, _place_formation): the row's feet on the ground, x along the window's right,
## depth away from the viewer (on screen: higher up). Letters as read on screen: "v" the middle character nearest the
## viewer and both arms going back, "inv_v" (Λ) the middle furthest back, "m" / "w" two arms each, "o" a ring (an
## ellipse wider than deep, evenly spaced, a pair in front), "pentagon" a regular polygon with a corner towards the
## viewer, "line" the plain row. The letters keep the line's sideways spacing (no one hides a neighbour) and step
## back by a depth computed from the camera pitch; the rings are made just large enough that everyone stays visible.
const FORMATIONS := ["v", "inv_v", "m", "w", "o", "pentagon", "line"]
const FORMATION_DEFAULT := "v"
const RISE_FRAC := 0.3          # letters: one step back lifts the feet on screen by this share of the mean stance height
const ARM_MIN := 15.0           # letters: arm angle on the ground from the row line, degrees, at least (steep camera) ...
const ARM_MAX := 45.0           # ... and at most (low camera: a deep formation shrinks the back characters a lot)
const O_SCREEN := 0.6           # "o": depth / width of its ellipse in the window (a flat O; a regular pentagon: ~0.95 x sin pitch)
const O_ASPECT_MIN := 0.75      # ... from a ground ellipse this many times as deep as wide at least (steep camera) ...
const O_ASPECT_MAX := 1.2       # ... and at most (low camera: deeper, the back one gets tiny in perspective)
const CORE_HW := 0.35           # metres: half the width of a character's head and upper body ...
const CORE_LO := 0.95           # ... from this height above the feet ...
const CORE_HI := 1.95           # ... up to the top of the head (pet_main.CHAR_H_M 1.9 plus a helmet)
const CORE_COVER := 0.2         # rings: share of a back character's head / upper body nearer stance boxes may cover ...
const BOX_COVER := 0.5          # ... and of its whole stance box (its wings stay mostly visible)
const RING_CLEAR := 1.2         # rings: metres between two characters' feet at least
## The attack skills each class shows (skill keys of its catalog): picked by eye in the showcase for big, readable
## effects that need no monster and stay near the row (left out: Evil Spirit / Chaotic Diseier / Decay / Soul Seeker
## look like dark smudges without a target, Aqua Beam / Twister / most arrows shoot off the screen at the viewer,
## Flame hides its caster, the plain slashes are faint).
const SHOW_SKILLS := {
	"DW": ["nova", "hellfire", "meteor_storm", "cometfall", "inferno"],
	"DK": ["rageful_blow", "strike_of_destruction", "impale", "death_stab"],
	"ELF": ["penetration"],                        # arrows fly at the viewer end-on (coils): only its big glow
	"DL": ["fire_burst", "fire_scream", "earthshake", "electric_spike"],
	"MG": ["gigantic_storm", "flame_strike", "spiral_slash", "twisting_slash"],
}
## key, chat words (CheckChatText), player.mub id (male / female, -1 = same; enum - 6, see above), plays per turn,
## longest turn (s), weapons on the back while it plays (see above), weight in a synchronized emote moment
const EMOTES := [
	{"key": "hello", "cmd": "/hello /hi /welcome /thanks", "id": 187, "f": 188, "plays": 2, "max": 4.0, "back": true, "w": 4.0},   # PLAYER_GREETING1 193 / _FEMALE1 (bow)
	{"key": "bye", "cmd": "/bye /enjoy the game", "id": 189, "f": 190, "plays": 2, "max": 4.0, "back": true, "w": 0.5},   # PLAYER_GOODBYE1 195 / _FEMALE1 (wave)
	{"key": "good", "cmd": "/good /wow /nice", "id": 191, "f": 192, "plays": 2, "max": 4.0, "back": true, "w": 0.5},      # PLAYER_CLAP1 197 / _FEMALE1
	{"key": "great", "cmd": "/great /oh yeah /beat it", "id": 193, "f": 194, "plays": 2, "max": 4.0, "back": true, "w": 0.5},   # PLAYER_CHEER1 199 / _FEMALE1
	{"key": "there", "cmd": "/there /that", "id": 195, "f": 196, "plays": 2, "max": 4.0, "back": true, "w": 0.5},         # PLAYER_DIRECTION1 201 / _FEMALE1 (points)
	{"key": "come", "cmd": "/here /come", "id": 197, "f": 198, "plays": 2, "max": 4.0, "back": true, "w": 0.5},           # PLAYER_GESTURE1 203 / _FEMALE1 (beckons)
	{"key": "no", "cmd": "/not /never /do not", "id": 199, "f": 200, "plays": 2, "max": 4.0, "back": true, "w": 0.5},     # PLAYER_UNKNOWN1 205 / _FEMALE1
	{"key": "cry", "cmd": "/cry /sad T_T", "id": 201, "f": 202, "plays": 2, "max": 4.0, "back": true, "w": 0.5},          # PLAYER_CRY1 207 / _FEMALE1
	{"key": "sorry", "cmd": "/sorry ;", "id": 203, "f": 204, "plays": 2, "max": 4.0, "back": true, "w": 0.5},             # PLAYER_AWKWARD1 209 / _FEMALE1
	{"key": "huh", "cmd": "/huh /pooh -.-", "id": 205, "f": 206, "plays": 2, "max": 4.0, "back": true, "w": 0.5},         # PLAYER_SEE1 211 / _FEMALE1
	{"key": "win", "cmd": "/win /victory", "id": 207, "f": 208, "plays": 2, "max": 4.0, "back": true, "w": 0.5},          # PLAYER_WIN1 213 / _FEMALE1
	{"key": "haha", "cmd": "/haha /hehe ^^", "id": 209, "f": 210, "plays": 2, "max": 4.0, "back": true, "w": 0.5},        # PLAYER_SMILE1 215 / _FEMALE1
	{"key": "sleep", "cmd": "/sleep /tired", "id": 211, "f": 212, "plays": 2, "max": 4.0, "back": true, "w": 0.5},        # PLAYER_SLEEP1 217 / _FEMALE1
	{"key": "cold", "cmd": "/cold /hurt", "id": 213, "f": 214, "plays": 2, "max": 4.0, "back": true, "w": 0.5},           # PLAYER_COLD1 219 / _FEMALE1 (shiver)
	{"key": "again", "cmd": "/again /ok", "id": 215, "f": 216, "plays": 3, "max": 4.0, "back": true, "w": 0.5},           # PLAYER_AGAIN1 221 / _FEMALE1 (7 keys)
	{"key": "respect", "cmd": "/respect /defeated", "id": 217, "f": -1, "plays": 1, "max": 4.0, "back": true, "w": 0.5},  # PLAYER_RESPECT1 223 (kneel)
	{"key": "sir", "cmd": "/sir", "id": 218, "f": -1, "plays": 1, "max": 4.0, "back": true, "w": 0.5},                    # PLAYER_SALUTE1 224
	{"key": "hustle", "cmd": "/hustle", "id": 222, "f": -1, "plays": 2, "max": 4.0, "back": false, "w": 0.5},             # PLAYER_HUSTLE 228 (pelvic thrust; weapon kept in hand outside town, as the client)
	{"key": "comeon", "cmd": "/come on", "id": 223, "f": -1, "plays": 1, "max": 4.0, "back": false, "w": 0.5},            # PLAYER_PROVOCATION 229
	{"key": "look", "cmd": "/look around", "id": 224, "f": -1, "plays": 1, "max": 4.0, "back": false, "w": 0.5},          # PLAYER_LOOK_AROUND 230
	{"key": "cheers", "cmd": "/great (cheers)", "id": 225, "f": -1, "plays": 1, "max": 4.0, "back": false, "w": 0.5},     # PLAYER_CHEERS 231 (its word is "Great", which CHEER1 takes first in CheckChatText)
	{"key": "dance", "cmd": "/dance", "id": 227, "f": -1, "plays": 1, "max": 6.5, "back": true, "w": 0.5},                # PLAYER_POINT_DANCE 233
	{"key": "rush", "cmd": "/rush /go go", "id": 228, "f": -1, "plays": 1, "max": 4.0, "back": false, "w": 6.0},          # PLAYER_RUSH1 234 (weapon forward)
]

var main                        # pet_main.gd
var order: Array = []           # class keys shown, left to right (setting showcase_classes, at least one)
var chars: Array = []           # MuCharacter per order index (null while still loading)
var fx_root: Node3D
var ready_all := false
var px_cap := INF               # pixels per metre of the camera while the showcase is on (fit x showcase_zoom)
var _fit_px := -1.0             # pixels per metre that just fit the row in the window (< 0: not fitted yet)
var _fit_t := Vector2.ZERO      # window point of the row's feet anchor at that fit
var _fit_vs := Vector2.ZERO     # window size of that fit
## Boxes per order index (view space, see _view_basis; metres, feet at the origin) around everything the character
## draws as a model (body, armour, weapons, shield, wings / cape, mount): stance over its idle loop (spaces the row),
## reach also over its buff casts and emotes (zooms the camera). Measured once per gear, so the camera stays still
## while the characters act (the live check in _process only ever grows a reach box).
var stance: Array = []
var reach: Array = []
## Per order index: the few sampled pose boxes that decide the row's window rectangle (the reach box combines the
## farthest x of one pose with the nearest z of another; projected with perspective, that wastes room at the sides)
var _keys: Array = []
var _nofit: Array = []          # per order index: action ids of FIT_SKIP skills (no live reach check while they play)
var _view := Basis()
var _offs: Array = []           # per order index: feet offset along the row (metres; the row's boxes centred on 0)
var _deps: Array = []           # per order index: feet offset away from the viewer (metres, the nearest at 0; formation)
var _form_note := ""            # --print_fit: how the formation was laid out
var _ring_dist := INF           # rings: camera distance for the perspective of _hidden (INF: orthographic, layout's 1st pass)
var _sym := false               # a symmetric formation (all but "line"): its axis (x = 0) stands at the window centre
var _axis_c := Vector3.ZERO     # ground point of that axis in the last _row_at (offset 0, depth 0)
var _watch := 0.0
var _remeasure_t := 0.0        # > 0: seconds until the boxes are measured again for a new camera pitch
var _watch_i := 0

var _rng := RandomNumberGenerator.new()
var _combat := {}
var _buffs := {}                # class -> [[skill, combat entry]...]
var _attacks := {}              # class -> [[skill, combat entry]...] of its SHOW_SKILLS
var _queue: Array = []          # chained casts still to come: [seconds left, character, skill, aim]
var _swings: Array = []         # normal attack swings still to come: [seconds left, character, action id]
var _sword_count := {}          # index -> SwordCount (SetPlayerAttack's combo counter) of that character
var _sync_skill_t := -INF       # main._elapsed of the last synchronized skill moment
var _sync_last_emote := ""      # key of the last synchronized emote (not twice in a row)
var _emote_ends: Array = []     # synchronized emote: [seconds left, character] until it goes back to idle
var _group_at: Array = []       # test --showcase_all_at: app seconds of forced synchronized moments
var _group_pick := {}           # test --showcase_all_pick=DW:nova,...: class -> skill key in the group moment
var _sync_force := ""           # test --showcase_all_pick=emote[:key] / skill: kind of the forced moments
var _sync_force_emote := ""     # ... and the emote key
var _group_due := ""            # kind ("emote" / "skill") of a forced synchronized moment waiting for the current action
var _group_left := 0.0          # seconds until the synchronized moment's actions end
var _perf := {}                 # --print_perf: frame times over the current action {label, left, n, sum, max}
var _shots: Array = []          # test --showcase_shots=0.5,1.2: [app time, file] screenshots after each action start
var _shot_n := 0
var _actor := -1                # index of the character acting now (-1 = nobody)
var _act_left := 0.0            # seconds until the current action ends
var _emote_end := false         # the current action is a looping emote: back to idle when it ends
var _wait := 1.5                # seconds until the next action starts
var _last_actor := -1
var _last_key := ""
var _last_by := {}              # index -> last action key of that character
var _bag: Array = []            # shuffled order of the next actors
var _forced: Array = []         # test --showcase_seq=DW:soul_barrier,ELF:dance,...: [index, key] played first
var _prefetch := -1             # WorkerThreadPool group task reading the characters' model files ahead (-1: none)
var _jobs: Array = []           # _read_ahead's jobs and results (catalogs, sprite bitmaps held until the row is built)
var _mgen: Array = []           # per order index: measure count (a newer _measure stops one spread over frames)
static var _prefetch_owner := 0 # instance id of the showcase whose files Mub holds read ahead


func _ready() -> void:
	name = "Showcase"
	_rng.randomize()
	if main.args.has("seed"):
		_rng.seed = int(main.args["seed"])
	if FileAccess.file_exists("res://data/skill_combat.json"):
		_combat = JSON.parse_string(FileAccess.get_file_as_string("res://data/skill_combat.json"))
	if main.args.has("showcase_gap"):
		_wait = float(main.args["showcase_gap"])
	order = classes_of(main.S.d.get("showcase_classes", CLASSES))
	for e in String(main.args.get("showcase_seq", "")).split(",", false):
		var kv: PackedStringArray = e.split(":")
		if kv.size() == 2 and order.has(kv[0]):
			_forced.append([order.find(kv[0]), kv[1]])
	for t in String(main.args.get("showcase_all_at", "")).split(",", false):
		_group_at.append(float(t))
	for e in String(main.args.get("showcase_all_pick", "")).split(",", false):
		var kv: PackedStringArray = e.split(":")
		if kv[0] == "emote" or kv[0] == "skill":
			_sync_force = kv[0]
			if kv.size() == 2:
				_sync_force_emote = kv[1]
		elif kv.size() == 2:
			_group_pick[kv[0]] = kv[1]
			if _sync_force == "":
				_sync_force = "skill"
	fx_root = Node3D.new()
	fx_root.name = "ShowcaseFx"
	main.add_child(fx_root)
	chars.resize(order.size())
	stance.resize(order.size())
	reach.resize(order.size())
	_keys.resize(order.size())
	_nofit.resize(order.size())
	_mgen.resize(order.size())
	_mgen.fill(0)
	_view = _view_basis()
	_build()


func _exit_tree() -> void:
	if is_instance_valid(fx_root):
		fx_root.queue_free()
	_end_prefetch()


## The valid class keys of a showcase_classes value in its order, without repeats; all CLASSES when none is left.
static func classes_of(v) -> Array:
	var out := []
	if v is Array or v is PackedStringArray:
		for k in v:
			if CLASSES.has(String(k)) and not out.has(String(k)):
				out.append(String(k))
	return out if not out.is_empty() else CLASSES.duplicate()


## Builds the row a step at a time, so entering the mode never holds a frame for long (all at once it held ~2 s):
## worker threads read ahead what the characters need (_read_ahead: catalogs, model files with their textures and
## vertex arrays, sprite bitmaps), then each character is built over a frame or two (MAKE_MS) and measured over the
## next frames (MEASURE_MS), while the effects' warm-up pauses. The row shows when all are measured.
func _build() -> void:
	var t_build := Time.get_ticks_msec()
	var warm: GDScript = preload("res://scripts/fx/fx_warm.gd")
	warm.start(self, order)         # skill effects load meanwhile (first-cast hitch)
	_jobs = []
	for cls in order:
		var eq: Dictionary = main.S.equip_of(cls)
		_jobs.append([cls, eq.duplicate(), main.mount_def(String(eq.get("mount", ""))), {}, []])
	_prefetch_owner = get_instance_id()
	_prefetch = WorkerThreadPool.add_group_task(_read_ahead.bind(_jobs), _jobs.size() + 1, -1, true, "showcase read-ahead")
	while not WorkerThreadPool.is_group_task_completed(_prefetch):
		await get_tree().process_frame
		if not is_inside_tree():
			return
	WorkerThreadPool.wait_for_group_task_completion(_prefetch)
	_prefetch = -1
	for i in order.size():
		warm.quiet_frame = Engine.get_process_frames() + 1   # the warm-up leaves the next frame to this character
		await get_tree().process_frame
		if not is_inside_tree():
			return
		var c: MuCharacter = await _make(i)
		if not is_inside_tree() or not is_instance_valid(c):
			return
		chars[i] = c
		_buffs[order[i]] = _skills(c)
		_attacks[order[i]] = _show_attacks(c)
		await get_tree().process_frame
		if not is_inside_tree():
			return
		var t0 := Time.get_ticks_usec()
		await _measure(i, true)
		if not is_inside_tree():
			return
		if main.args.has("print_fit"):
			print("showcase %s stance %s reach %s (%.1f ms)" % [order[i], stance[i], reach[i], (Time.get_ticks_usec() - t0) / 1000.0])
		if main.args.has("print_back"):
			_print_back(c, int(main.args["print_back"]))
	_end_prefetch()
	ready_all = true
	layout()
	if main.args.has("print_fit") or main.args.has("print_perf"):
		print("showcase row shown %d ms after the start" % (Time.get_ticks_msec() - t_build))


## Worker thread (one group task element each): job i < jobs.size() ([class, saved equip, mount def, out: catalog,
## out: textures]) parses class i's catalog and reads the model files of its saved set and mount ahead
## (Mub.read_ahead) and loads the sprite bitmaps its items name; the last element reads the files all share.
static func _read_ahead(i: int, jobs: Array) -> void:
	var dir := "res://data/"
	if i >= jobs.size():
		for f in ["player.mub", "player_local.mub", "items/class15.mub"]:
			Mub.read_ahead(dir + f)
		return
	var cls: String = jobs[i][0]
	var eq: Dictionary = jobs[i][1]
	var cat = JSON.parse_string(FileAccess.get_file_as_string(dir + "classes/%s/catalog.json" % cls))
	if not cat is Dictionary:
		return
	jobs[i][3] = cat
	var items := {}
	for slot in cat.get("slots", {}):
		for it in cat["slots"][slot]:
			items[String(it["id"])] = it
	var body: Dictionary = cat.get("body_default", {})
	var looks: Array = [["light", "Magic_Ground1", "flareRed", "shiny05", "pin_lights"]]   # +level effects
	for slot in MuCharacter.SLOTS:   # the items MuCharacter.setup(eq) equips, and the files equip() opens for them
		var id := ""
		if eq.has(slot) and (String(eq[slot]) == "" or items.has(String(eq[slot]))):
			id = String(eq[slot])
		elif cat.get("default", {}).get(slot) != null:
			id = String(cat["default"][slot])
		if not items.has(id):
			id = ""
		if id != "":
			Mub.read_ahead(dir + "items/%s.mub" % id)
			looks.append_array([items[id], MuCharacter.WING_LOOKS.get(id, {}), MuCharacter.ITEM_LOOKS.get(id, {})])
		if slot in MuCharacter.BODY_SLOTS and body.has(slot) and (id == "" or id in MuCharacter.SKIN_UNDER):
			Mub.read_ahead(dir + "items/%s.mub" % body[slot])
	var mount: Dictionary = jobs[i][2]
	if not mount.is_empty():
		Mub.read_ahead(dir + "mounts/" + String(mount.get("file", "")))
	var files: Dictionary = cat.get("sprite_files", {})
	var names := {}
	_sprite_names(looks, files, names)
	for n in names:   # MuCharacter.sprite_texture loads these: from the resource cache once loaded here
		var path := dir + String(files[n])
		if ResourceLoader.exists(path):
			jobs[i][4].append(load(path))


## Every string of v (nested arrays / dictionaries, keys too) that names a sprite of files.
static func _sprite_names(v, files: Dictionary, out: Dictionary) -> void:
	if v is String or v is StringName:
		if files.has(String(v)):
			out[String(v)] = true
	elif v is Array:
		for x in v:
			_sprite_names(x, files, out)
	elif v is Dictionary:
		for k in v:
			_sprite_names(k, files, out)
			_sprite_names(v[k], files, out)


## Waits for the read-ahead (if still running) and drops what it read.
func _end_prefetch() -> void:
	if _prefetch >= 0:
		WorkerThreadPool.wait_for_group_task_completion(_prefetch)
		_prefetch = -1
	_jobs = []
	if _prefetch_owner == get_instance_id():
		Mub.clear_prefetch()
		_prefetch_owner = 0


## Builds character i (class order[i]) in its saved set, levels, mount and look, over a frame or two (MAKE_MS).
func _make(i: int) -> MuCharacter:
	var cls: String = order[i]
	var c := MuCharacter.new()
	c.data_dir = "res://data/"
	c.catalog_file = "res://data/classes/%s/catalog.json" % cls
	c.name = "Show" + cls
	c.visible = false               # shown once layout() has placed it
	if i < _jobs.size() and not (_jobs[i][3] as Dictionary).is_empty():
		c.catalog = _jobs[i][3]     # parsed by _read_ahead
	add_child(c)
	c.scene_light = main.hero_light # the look of _apply_look, so the materials are built once, in setup
	c.effects_enabled = bool(main.S.d["effects"])
	c.excellent = bool(main.S.d["excellent"])
	var eq: Dictionary = main.S.equip_of(cls)
	await c.setup(eq, main.S.levels_of(cls), MAKE_MS)   # the saved set (and levels) in place of the class defaults
	if not is_instance_valid(c):
		return null
	var mid := String(eq.get("mount", ""))
	if mid != "":
		c.equip_mount(mid, main.mount_def(mid))
	if not c.effects_enabled:
		c.set_effects(false)        # also hides the weapon / wing effect nodes built visible
	_apply_shadow(c)
	c.play_idle()
	return c


## Effects / excellent / scene light / shadow settings on one character (also after a settings change).
func _apply_look(c: MuCharacter) -> void:
	c.scene_light = main.hero_light
	c.set_effects(bool(main.S.d["effects"]))
	c.excellent = bool(main.S.d["excellent"])
	c._refresh_excellent()
	_apply_shadow(c)


func _apply_shadow(c: MuCharacter) -> void:
	var sh := c.enable_shadow(bool(main.S.d["shadow"]), main.shadow_opts())
	if sh != null:
		sh.set_shadow_alpha(main.shadow_alpha())
		sh.set_ground_y(c.global_position.y if c.is_inside_tree() else 0.0)


func refresh_look() -> void:
	for c in chars:
		if c != null:
			_apply_look(c)


func char_of(cls: String) -> MuCharacter:
	var i := order.find(cls)
	return chars[i] if i >= 0 else null


## pet_main.equip / set_level / equip_mount changed the saved set of `cls`: show it on that character too.
func equip(cls: String, slot: String, id: String) -> void:
	var c := char_of(cls)
	if c == null:
		return
	if _actor == order.find(cls):
		_end_action()
	c.equip(slot, id)
	if c.shadow != null:
		c.shadow.refresh()
	_buffs[cls] = _skills(c)
	_remeasure(order.find(cls))


func set_level(cls: String, slot: String, lvl: int) -> void:
	var c := char_of(cls)
	if c != null:
		c.set_level(slot, lvl)


func equip_mount(cls: String, id: String) -> void:
	var c := char_of(cls)
	if c == null:
		return
	if _actor == order.find(cls):
		_end_action()
	c.equip_mount(id, main.mount_def(id))
	if c.shadow != null:
		c.shadow.refresh()
	_remeasure(order.find(cls))


# ------------------------------------------------------------------ boxes
## Turn from a character's space to its "view space": x = the window's right, y = the window's up, z = towards the
## camera (the characters face the camera, so only the camera pitch is in it). Boxes are measured in view space,
## so a staff pointing at the camera or wings spreading backwards do not inflate the height they take on screen.
func _view_basis() -> Basis:
	var rel: Basis = Basis(Vector3.UP, main.face_cam_yaw()).inverse() * main.cam.global_transform.basis
	return rel.orthonormalized()


## Box (view space, metres, feet at the origin) around everything the character draws as a model in its current
## pose: body and armour, weapons, shield, wings / cape, mount. Skinned parts are bounded bone by bone through the
## skeletons' current poses (_bone_points), so the box follows the animation; glow sprites, particles, weapon fx and
## skill effects are left out. Works right after the bones were posed (bone attachments are followed through the
## skeleton, not through their not yet updated transforms).
## envs (optional, _clock_envelopes): skeleton -> its points over its whole loop, standing in for its current pose.
func _model_box(c: MuCharacter, envs := {}) -> AABB:
	var out := AABB()
	var have := false
	var memo := {c: Transform3D(_view.inverse(), Vector3.ZERO)}
	var stack: Array = [c]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for k in n.get_children():
			if not (k is Node3D) or k.is_queued_for_deletion() or not (k as Node3D).visible:
				continue
			if k is MuWeaponFx or k is CPUParticles3D:
				continue
			if envs.has(k):
				var w := _points_box(_xf(k, memo) * (envs[k] as PackedVector3Array))
				out = out.merge(w) if have else w
				have = true
				continue
			if k is MeshInstance3D and k.has_meta("mu_entry") and (k as MeshInstance3D).mesh != null:
				var b := _mesh_box(k, memo)
				out = out.merge(b) if have else b
				have = true
			stack.append(k)
	return out


func _mesh_box(mi: MeshInstance3D, memo: Dictionary) -> AABB:
	var pts := _bone_points(mi.mesh)
	var sk := mi.get_parent() as Skeleton3D
	var out := AABB()
	var have := false
	if pts.has(-1) or mi.skin == null or sk == null:
		for j in pts:
			var b := _points_box(_xf(mi, memo) * (pts[j] as PackedVector3Array))
			out = out.merge(b) if have else b
			have = true
		return out
	var base := _xf(sk, memo)
	for j in pts:
		if j >= mi.skin.get_bind_count():
			continue
		var bone := mi.skin.get_bind_bone(j)
		if bone < 0 or bone >= sk.get_bone_count():
			continue
		var xf := base * sk.get_bone_global_pose(bone) * mi.skin.get_bind_pose(j)
		var b := _points_box(xf * (pts[j] as PackedVector3Array))
		out = out.merge(b) if have else b
		have = true
	return out


static func _points_box(p: PackedVector3Array) -> AABB:
	var lo := p[0]
	var hi := p[0]
	for q in p:
		lo = lo.min(q)
		hi = hi.max(q)
	return AABB(lo, hi - lo)


## The few vertices of a mesh that bound it at any rotation, per bone (-1: not skinned): for each of 7 directions
## (the axes and the 4 cube diagonals) the lowest and the highest vertex along it. Built once from the vertex copy
## Mub.build_meshes keeps ("mu_src", released here) and cached on the mesh.
static func _bone_points(mesh: Mesh) -> Dictionary:
	if mesh.has_meta("mu_bone_pts"):
		return mesh.get_meta("mu_bone_pts")
	var out := {}
	var src = mesh.get_meta("mu_src", null)
	if src == null:
		var a := mesh.get_aabb()
		var c := PackedVector3Array()
		for k in 8:
			c.append(a.get_endpoint(k))
		out[-1] = c
	else:
		var v: PackedVector3Array = src[0]
		var bi: PackedInt32Array = src[1]
		var skinned := bi.size() == v.size()
		var n := v.size()
		var i := 0
		while i < n:   # vertices come in runs of one bone
			var b := bi[i] if skinned else -1
			var j := i + 1
			while j < n and (not skinned or bi[j] == b):
				j += 1
			var e := _extremes(v.slice(i, j))
			out[b] = _extremes((out[b] as PackedVector3Array) + e) if out.has(b) else e
			i = j
		mesh.remove_meta("mu_src")
	mesh.set_meta("mu_bone_pts", out)
	return out


## Transform of node n into the view space of its character (memo holds the character itself; bone attachments
## take the bone's current pose).
func _xf(n: Node3D, memo: Dictionary) -> Transform3D:
	if memo.has(n):
		return memo[n]
	var p := n.get_parent() as Node3D
	if p == null:
		return n.transform
	var local := n.transform
	if n is BoneAttachment3D and p is Skeleton3D:
		var sk := p as Skeleton3D
		var att := n as BoneAttachment3D
		var b := sk.find_bone(att.bone_name) if att.bone_name != "" else att.bone_idx
		if b >= 0 and b < sk.get_bone_count():
			local = sk.get_bone_global_pose(b)
	var x := _xf(p, memo) * local
	memo[n] = x
	return x


## Poses the body at key f of action a, like MuCharacter._process without the blend.
func _pose(c: MuCharacter, a: Dictionary, f: int) -> void:
	var nb := c.skel.get_bone_count()
	var nk := int(a["keys"])
	if nk < 1 or (a["pos"] as PackedVector3Array).size() < nk * nb:
		return
	var k := clampi(f, 0, nk - 1)
	for b in nb:
		var p: Vector3 = a["pos"][k * nb + b]
		if b == 0:
			p.z += c._lift
		c.skel.set_bone_pose_position(b, p)
		c.skel.set_bone_pose_rotation(b, a["rot"][k * nb + b])


## The parts that loop on their own clock, apart from the body's actions -- the wing / cape flapping, the animated
## weapons (orbiting parts), the mount -- as skeleton -> points (that skeleton's space) bounding the part over its
## whole loop, so every sampled body pose is measured with all their phases at once.
func _clock_envelopes(c: MuCharacter) -> Dictionary:
	var out := {}
	var memo := {c: Transform3D(_view.inverse(), Vector3.ZERO)}
	if c._wing_skel != null and c._wing_mub != null:
		var acts: Dictionary = c._wing_mub.js.get("actions", {})
		_add_envelope(out, c._wing_skel, c._wing_mub.action(int(acts.keys()[0])) if not acts.is_empty() else {}, memo)
	for slot in c._weapon_anim:
		var w: Dictionary = c._weapon_anim[slot]
		if is_instance_valid(w["skel"]):
			_add_envelope(out, w["skel"], (w["mub"] as Mub).action(int(w["action"])), memo)
	if c._mount_skel != null and c._mount_mub != null:
		var want := int(c._mount_def.get("anim_idle", 0))
		if not c._mount_mub.has_action(want):
			var acts: Dictionary = c._mount_mub.js.get("actions", {})
			want = int(acts.keys()[0]) if not acts.is_empty() else -1
		_add_envelope(out, c._mount_skel, c._mount_mub.action(want) if want >= 0 else {}, memo)
	return out


## Points of the meshes skinned to sk over its loop a, sampled every half key (between two keys a big part swings
## along an arc, outside both keys' poses), or its current pose without a loop. The few kept are the extreme ones
## along the view axes as sk is turned now (memo: _xf of the character), so they stay extreme while the body moves
## (extremes along sk's own axes miss the wing tips once turned into view space). Leaves sk in the last sampled pose
## (MuCharacter._process poses it again next frame).
func _add_envelope(out: Dictionary, sk: Skeleton3D, a: Dictionary, memo: Dictionary) -> void:
	if not sk.visible or sk.is_queued_for_deletion():
		return
	var all := PackedVector3Array()
	var nk := int(a.get("keys", 0))
	var nb := sk.get_bone_count()
	var ok := nk > 0 and (a["pos"] as PackedVector3Array).size() >= nk * nb
	var phases := mini(nk * 2, CLOCK_PHASES) if ok else 1
	for ph in phases:
		if ok:
			var f := float(ph) * nk / phases
			var k0 := int(f) % nk
			var k1 := (k0 + 1) % nk
			var t: float = f - floor(f)
			for b in nb:
				sk.set_bone_pose_position(b, (a["pos"][k0 * nb + b] as Vector3).lerp(a["pos"][k1 * nb + b], t))
				sk.set_bone_pose_rotation(b, (a["rot"][k0 * nb + b] as Quaternion).slerp(a["rot"][k1 * nb + b], t))
		for mi in sk.get_children():
			if not (mi is MeshInstance3D) or not mi.has_meta("mu_entry") or not mi.visible or mi.mesh == null \
					or mi.is_queued_for_deletion():
				continue
			var pts := _bone_points(mi.mesh)
			for j in pts:
				var xf: Transform3D = mi.transform
				if mi.skin != null and j >= 0 and j < mi.skin.get_bind_count():
					var bone: int = mi.skin.get_bind_bone(j)
					if bone >= 0 and bone < nb:
						xf = sk.get_bone_global_pose(bone) * mi.skin.get_bind_pose(j)
				all.append_array(xf * (pts[j] as PackedVector3Array))
	if not all.is_empty():
		var turn := Transform3D(_xf(sk, memo).basis.orthonormalized(), Vector3.ZERO)
		out[sk] = turn.affine_inverse() * _extremes(turn * all)


## The points of p that are lowest / highest along the axes and the 4 cube diagonals (unrolled: runs per vertex).
static func _extremes(p: PackedVector3Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	if p.is_empty():
		return out
	var lo0 := INF
	var hi0 := -INF
	var lp0 := p[0]
	var hp0 := p[0]
	var lo1 := INF
	var hi1 := -INF
	var lp1 := p[0]
	var hp1 := p[0]
	var lo2 := INF
	var hi2 := -INF
	var lp2 := p[0]
	var hp2 := p[0]
	var lo3 := INF
	var hi3 := -INF
	var lp3 := p[0]
	var hp3 := p[0]
	var lo4 := INF
	var hi4 := -INF
	var lp4 := p[0]
	var hp4 := p[0]
	var lo5 := INF
	var hi5 := -INF
	var lp5 := p[0]
	var hp5 := p[0]
	var lo6 := INF
	var hi6 := -INF
	var lp6 := p[0]
	var hp6 := p[0]
	for q in p:
		var d0 := q.x
		if d0 < lo0:
			lo0 = d0
			lp0 = q
		if d0 > hi0:
			hi0 = d0
			hp0 = q
		var d1 := q.y
		if d1 < lo1:
			lo1 = d1
			lp1 = q
		if d1 > hi1:
			hi1 = d1
			hp1 = q
		var d2 := q.z
		if d2 < lo2:
			lo2 = d2
			lp2 = q
		if d2 > hi2:
			hi2 = d2
			hp2 = q
		var d3 := q.x + q.y + q.z
		if d3 < lo3:
			lo3 = d3
			lp3 = q
		if d3 > hi3:
			hi3 = d3
			hp3 = q
		var d4 := q.x + q.y - q.z
		if d4 < lo4:
			lo4 = d4
			lp4 = q
		if d4 > hi4:
			hi4 = d4
			hp4 = q
		var d5 := q.x - q.y + q.z
		if d5 < lo5:
			lo5 = d5
			lp5 = q
		if d5 > hi5:
			hi5 = d5
			hp5 = q
		var d6 := -q.x + q.y + q.z
		if d6 < lo6:
			lo6 = d6
			lp6 = q
		if d6 > hi6:
			hi6 = d6
			hp6 = q
	for q in [lp0, hp0, lp1, hp1, lp2, hp2, lp3, hp3, lp4, hp4, lp5, hp5, lp6, hp6]:
		if not out.has(q):
			out.append(q)
	return out


## Measures character i, sampling its model box pose by pose (with the parts on their own clock over their whole
## loop, _clock_envelopes): stance[i] over its idle loop (what it shows most: spaces the row), reach[i] also over its
## buff casts, normal attacks and its emotes as far as the showcase plays them (a cast swings the staff out, the dance
## steps aside: keeps the row inside the window; emotes with the weapons where they play them, on the back or in hand).
## Leaves it in its idle pose. spread: at most MEASURE_MS per frame (the character stays paused in between; a newer
## measure of it stops this one).
func _measure(i: int, spread := false) -> void:
	_mgen[i] += 1
	var gen: int = _mgen[i]
	var c: MuCharacter = chars[i]
	var was_paused := c.paused
	var t := Time.get_ticks_usec()
	c.play_idle()
	var idle := c.action_id
	var ids := [idle]
	var last := [INF]           # last key each action reaches in the showcase (emotes are cut at their "max" s)
	var skip := []
	for b in _buffs.get(order[i], []) + _attacks.get(order[i], []):
		var id := Battle.skill_act(c, b[0])
		if FIT_SKIP.has(String(b[0]["key"])):
			if not skip.has(id):
				skip.append(id)
		elif not ids.has(id):   # skills often share an action
			ids.append(id)
			last.append(INF)
	for id in ids:              # an action a measured skill also plays stays measured
		skip.erase(id)
	_nofit[i] = skip
	for id in normal_acts(c):
		if not ids.has(id):
			ids.append(id)
			last.append(INF)
	var backs := []             # per ids index: played with the weapons on the back
	backs.resize(ids.size())
	backs.fill(false)
	if not c.mounted():
		for e in EMOTES:
			ids.append(_emote_id(c, e))
			last.append(float(e["max"]) * EMOTE_KPS)
			backs.append(bool(e.get("back", false)))
	var envs := _clock_envelopes(c)
	var box := _model_box(c, envs)
	var st := box
	var poses := [box]
	for j in ids.size():
		var id: int = ids[j]
		if not c.has_act(id):
			continue
		c.play(id, true)        # its hover lift (MuCharacter._lift)
		c.set_weapons_on_back(backs[j])
		var a := c.act(id)
		var nk := int(minf(float(a["keys"]), float(last[j]) + 1.0))
		var per := mini(nk, clampi(int(ceil(nk / 2.0)), POSE_SAMPLES, 32))   # about every 2nd key
		var keys := []
		for s in per:
			keys.append(int(round(float(s) * (nk - 1) / maxf(1.0, per - 1))))
		var ab := AABB()
		for k in keys:
			if spread and Time.get_ticks_usec() - t > MEASURE_MS * 1000.0:
				c.paused = true     # keeps the pose / weapons of this action until the next sample
				await get_tree().process_frame
				if not is_inside_tree() or not is_instance_valid(c) or chars[i] != c or _mgen[i] != gen:
					if is_instance_valid(c):
						c.paused = was_paused
					return
				t = Time.get_ticks_usec()
			_pose(c, a, k)
			var mb := _model_box(c, envs)
			box = box.merge(mb)
			ab = mb if ab.size == Vector3.ZERO else ab.merge(mb)
			poses.append(mb)
			if j == 0:
				st = st.merge(mb)
		if main.args.has("print_fit"):
			print("showcase %s action %d box %s" % [order[i], id, ab])
	c.set_weapons_on_back(false)
	c.paused = was_paused
	c.play_idle()
	c._fade = 0.0               # no blend out of the last sampled pose
	c.action_t = 0.0
	stance[i] = st.grow(BOX_PAD)
	reach[i] = _pad(box)
	_keys[i] = _key_poses(poses)


## A sampled box made safe for the poses between the samples: BOX_PAD plus REACH_FRAC of its size (big wings turn
## with the back between two keys and sweep an arc beyond both).
static func _pad(b: AABB) -> AABB:
	return AABB(b.position - b.size * REACH_FRAC * 0.5, b.size * (1.0 + REACH_FRAC)).grow(BOX_PAD)


## The pose boxes that are extreme on screen: lowest / highest x and y, also weighted with their nearness to the
## camera (perspective pushes near points away from the window centre), and the nearest one.
static func _key_poses(poses: Array) -> Array:
	var best := {}
	for b: AABB in poses:
		var near := b.end.z
		var m := [-b.position.x, b.end.x, -b.position.y, b.end.y, near,
			-b.position.x + near * 0.15, b.end.x + near * 0.15, -b.position.y + near * 0.15, b.end.y + near * 0.15]
		for k in m.size():
			if not best.has(k) or m[k] > best[k][0]:
				best[k] = [m[k], b]
	var out := []
	for k in best:
		var b := _pad(best[k][1])
		if not out.has(b):
			out.append(b)
	return out


## Test --print_back=<action>: the vertex centroid / extent of each hand item in the character's MU space (bone
## space of the skeleton, no hover lift) at key 0 of that action, in the hand and on the back -- the numbers of
## scratchpad back.py, which poses the client BMDs with the client's formulas.
func _print_back(c: MuCharacter, act_id: int) -> void:
	if not c.has_act(act_id):
		return
	c.play(act_id, true)
	c._lift = 0.0
	if c == chars[0]:   # the left-hand cross (sheared R_ConcatTransforms) of a sword, no character needed
		print("print_back link left 0_0 ", MuCharacter.back_transform({"group": 0, "index": 0}, false))
	_pose(c, c.act(act_id), 0)
	for on in [false, true]:
		c.set_weapons_on_back(on)
		for slot in ["right", "left"]:
			var it: Dictionary = c.equipped.get(slot, {})
			if it.is_empty():
				continue
			var pts := PackedVector3Array()
			for n in c._nodes.get(slot, []):
				if not (n is BoneAttachment3D):
					continue
				var bone := c.skel.find_bone((n as BoneAttachment3D).bone_name)
				var xf := c.skel.get_bone_global_pose(bone) * (n.get_node("Hold") as Node3D).transform
				for mi in c._meshes_under(n):
					if not mi.has_meta("mu_entry") or mi.mesh == null:
						continue
					var mx := xf
					if mi.get_parent() is Skeleton3D:   # animated weapon: its rest pose = the baked vertices
						mx = xf * (mi.get_parent() as Skeleton3D).transform
					else:
						mx = xf * mi.transform
					for si in mi.mesh.get_surface_count():
						pts.append_array(mx * (mi.mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX] as PackedVector3Array))
			if pts.is_empty():
				continue
			var b := _points_box(pts)
			var bone := c.skel.find_bone((c._nodes[slot][0] as BoneAttachment3D).bone_name)
			var org: Vector3 = (c.skel.get_bone_global_pose(bone) * (c._nodes[slot][0].get_node("Hold") as Node3D).transform).origin
			print("print_back %s %s %s %s act %d origin %s min %s max %s" % [c.catalog["class"], slot, it["id"],
				"back" if on else "hand", act_id, org.snapped(Vector3.ONE * 0.1), b.position.round(), b.end.round()])
	c.set_weapons_on_back(false)
	c.play_idle()
	c._fade = 0.0


## Character i's gear changed: measure it again and re-place the row.
func _remeasure(i: int) -> void:
	if i < 0 or chars[i] == null:
		return
	_measure(i)
	layout()


## Live safety net: a pose outside the measured reach box (a key between two samples) grows the box; the row is
## re-placed only if it no longer fits. Boxes never shrink, so the camera does not move back and forth.
func _check_reach(i: int) -> void:
	var c: MuCharacter = chars[i]
	if c == null or not c.visible or reach[i] == null:
		return
	if _nofit[i] != null and (_nofit[i] as Array).has(c.action_id):
		return                  # a FIT_SKIP jump: may leave the window for a moment
	var b := _model_box(c)
	var r: AABB = reach[i]
	if r.grow(0.01).encloses(b):
		return
	reach[i] = r.merge(_pad(b))
	_keys[i].append(_pad(b))
	if main.args.has("print_fit"):
		print("showcase reach %s grew to %s" % [order[i], reach[i]])
	var pos := []
	for k in chars:
		pos.append((k as Node3D).position)
	var vs: Vector2 = main.view_size()
	if vs.x >= 64.0 and vs.y >= 64.0 and not _avail(vs).encloses(_screen_box(pos)):   # still inside: nothing moves
		layout()


# ------------------------------------------------------------------ layout
## Feet offsets along the row: each neighbour as close as both stance boxes allow (plus GAP) -- a long staff or
## wide wings push only their own neighbours away; the union of the reach boxes centred on 0.
func _row_offsets() -> Array:
	var gap := GAP_MOBILE if main.mobile else GAP
	var x := [0.0]
	for i in range(1, order.size()):
		var a: AABB = stance[i - 1]
		var b: AABB = stance[i]
		x.append(float(x[i - 1]) + maxf(STEP_MIN, a.end.x - b.position.x + gap))
	return _centred(x)


## Sideways feet offsets x shifted so that the union of the reach boxes is centred on 0.
func _centred(x: Array) -> Array:
	var lo := INF
	var hi := -INF
	for i in order.size():
		lo = minf(lo, float(x[i]) + (reach[i] as AABB).position.x)
		hi = maxf(hi, float(x[i]) + (reach[i] as AABB).end.x)
	for i in order.size():
		x[i] = float(x[i]) - (lo + hi) * 0.5
	return x


## Sideways feet offsets of a symmetric formation, mirror-symmetric about its axis x = 0 (the middle character, or
## the middle of the middle pair): the step between ranks k and k + 1 from the centre is the larger of the two the
## line needs there on the left and on the right (stance boxes, GAP), so the shape is symmetric on the ground.
func _sym_offsets() -> Array:
	var n := order.size()
	var gap := GAP_MOBILE if main.mobile else GAP
	var st := []
	for i in range(1, n):
		var a: AABB = stance[i - 1]
		var b: AABB = stance[i]
		st.append(maxf(STEP_MIN, a.end.x - b.position.x + gap))
	var x := [0.0]
	for i in range(n - 1):
		x.append(float(x[i]) + maxf(float(st[i]), float(st[n - 2 - i])))
	var mid := (float(x[0]) + float(x[n - 1])) * 0.5
	for i in n:
		x[i] = float(x[i]) - mid
	return x


## Setting showcase_formation (FORMATION_DEFAULT when missing or unknown).
func formation() -> String:
	var f := String(main.S.d.get("showcase_formation", FORMATION_DEFAULT))
	return f if FORMATIONS.has(f) else FORMATION_DEFAULT


## Window metres up per metre of depth (sin of the camera pitch) and per metre of height (its cos).
func _rise_per_m() -> Vector2:
	var cb: Basis = main.cam.global_transform.basis
	return Vector2(maxf(0.05, cb.y.dot(_row_axes()[1])), cb.y.y)


## Feet offsets of the chosen formation: _offs sideways (centred as the line), _deps in depth (the nearest at 0).
## Letters: the line's sideways steps, and a step back of depth d chosen on screen: it lifts the feet by RISE_FRAC of
## the mean stance height (clearly higher, yet the formation adds little height to fit: two steps of the V add about
## one character height), d = rise / sin(pitch); the arm angle atan(d / mean step) is kept within ARM_MIN..ARM_MAX
## (a low camera would otherwise put the back characters far away and small). The outer strokes of M and W rise one
## step like the V's arms, their middle half a step. 4 characters: V / Λ with two at the point, M / W a zigzag;
## 2: the second half a step behind the first; 1: just stands. Rings (3+ characters): _place_ring.
func _place_formation() -> void:
	var n := order.size()
	var f := formation()
	_offs = _row_offsets()
	_deps = []
	_deps.resize(n)
	_deps.fill(0.0)
	_form_note = "line"
	_sym = f != "line"
	if not _sym:
		return
	_offs = _sym_offsets()
	if n < 2:
		return
	var rise := _rise_per_m()
	if (f == "o" or f == "pentagon") and n >= 3:
		_place_ring(f, n, rise)
		return
	var c := (n - 1) * 0.5
	var pat := []
	for i in n:
		var v := absf(i - c)                    # V: depth grows with the distance from the middle
		if n == 2:
			v = 0.5 if (i == 0) == (f == "inv_v" or f == "w") else 0.0
		elif f == "inv_v":
			v = c - v
		elif f == "m" or f == "w":
			v = [0.0, 1.0, 0.5, 1.0, 0.0][i] if n == 5 else float(i % 2)   # M; W is its mirror in depth
			if f == "w":
				v = 1.0 - v
		pat.append(v)
	var lo: float = pat.min()
	var hs := 0.0
	for i in n:
		hs += (stance[i] as AABB).size.y
	hs /= n
	var step := (float(_offs[n - 1]) - float(_offs[0])) / (n - 1)   # mean sideways step (_sym_offsets)
	var d := RISE_FRAC * hs / rise.x
	var arm := clampf(rad_to_deg(atan2(d, step)), ARM_MIN, ARM_MAX)
	d = step * tan(deg_to_rad(arm))
	for i in n:
		_deps[i] = (float(pat[i]) - lo) * d
	_form_note = "%s step back %.2f m per %.2f m sideways: arm %.1f deg on the ground, %.1f deg in the window (feet %.2f m higher, stance height %.2f m), hidden %.2f" % [
		f, d, step, arm, rad_to_deg(atan2(d * rise.x, step)), d * rise.x, hs, _hidden(_offs, _deps, rise)]


## Rings: the unit shape (_ring_shape) scaled from the size where two feet are RING_CLEAR apart up by 3 % steps until
## every character further back shows its head and upper body (at most CORE_COVER of it behind nearer characters'
## stance boxes, in the window) and most of its stance box (BOX_COVER): as small as it can be while nobody hides.
## Perspective (_ring_dist, from layout's first fit) shrinks the back characters towards the window centre, so a low
## camera needs a larger ring. A ring never gets wider than the line's feet (its size where the least is hidden then).
func _place_ring(f: String, n: int, rise: Vector2) -> void:
	var asp := clampf(O_SCREEN / rise.x, O_ASPECT_MIN, O_ASPECT_MAX)
	var u := _ring_shape(f, n, asp)
	var ux := 0.0
	for p: Vector2 in u:
		ux = maxf(ux, absf(p.x))
	var s_max := (float(_offs[n - 1]) - float(_offs[0])) / (2.0 * ux)   # _offs: still the letters' (_sym_offsets)
	var dmin := INF
	for i in n:
		for j in range(i + 1, n):
			dmin = minf(dmin, (u[i] as Vector2).distance_to(u[j]))
	var s0 := RING_CLEAR / maxf(dmin, 0.01)
	var s := s0
	var hid := INF
	for k in 120:
		var t := s0 * pow(1.03, k)
		if k > 0 and t > s_max:
			break
		var xs := []
		var ds := []
		for p: Vector2 in u:
			xs.append(p.x * t)
			ds.append(p.y * t)
		var h := _hidden(xs, ds, rise, _ring_dist)
		if h <= 1.0 or h < hid - 0.02:   # visible enough; else the smallest of about the least hidden sizes
			hid = h
			s = t
		if h <= 1.0:
			break
	var x := []
	var dp := []
	for p: Vector2 in u:
		x.append(p.x * s)
		dp.append(p.y * s)
	var lo: float = dp.min()
	for i in n:
		_deps[i] = float(dp[i]) - lo
	_offs = x                   # the shape is symmetric about x = 0 (its front corner / pair centred)
	_form_note = "%s size %.2f m (%s), width %.2f m, depth %.2f m, hidden %.2f (cap %.2f m%s)" % [f, s, "circumradius" if f == "pentagon" else "half width, depth / width %.2f" % asp,
		float(x.max()) - float(x.min()), float(dp.max()) - lo, hid, s_max, ", perspective %.1f m" % _ring_dist if is_finite(_ring_dist) else ""]


## Unit ring for n characters, [x, depth] left to right (an order index each). "pentagon": the regular n-gon of
## circumradius 1 with a corner nearest the viewer. "o": n points evenly spaced (equal arc length) on the ellipse of
## half width 1 and half depth asp; odd n: one at the back, so a pair stands in front (a flat front, unlike the
## pentagon's corner); even n: a pair at the back and a pair in front (mirror-symmetric; _place_ring makes it large
## enough that the back pair shows above the front one).
static func _ring_shape(f: String, n: int, asp: float) -> Array:
	var pts := []
	if f == "pentagon":
		for k in n:
			var a := TAU * k / n
			pts.append(Vector2(sin(a), -cos(a)))
	else:
		const M := 360
		var cum := [0.0]            # arc length from t = 0 (the point nearest the viewer)
		var prev := Vector2(0.0, -asp)
		for k in range(1, M + 1):
			var t := TAU * k / M
			var p := Vector2(sin(t), -asp * cos(t))
			cum.append(float(cum[k - 1]) + p.distance_to(prev))
			prev = p
		var total: float = cum[M]
		var start := 0.5 + (0.0 if n % 2 == 1 else 0.5 / n)   # share of the perimeter: 0.5 = the back point
		for k in n:
			var l := fmod(total * (start + float(k) / n), total)
			var j := clampi(cum.bsearch(l), 1, M)
			var w := (l - float(cum[j - 1])) / maxf(float(cum[j]) - float(cum[j - 1]), 1e-9)
			var t := TAU * (j - 1 + w) / M
			pts.append(Vector2(sin(t), -asp * cos(t)))
	pts.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x < b.x - 1e-4 or (absf(a.x - b.x) <= 1e-4 and a.y < b.y))
	return pts


## How hidden the row at feet offsets x (sideways) / dp (depth) would be: for each character, the share of its head
## and upper body (CORE_*) and of its stance box covered in the window by the stance boxes of nearer characters
## (rise = _rise_per_m; seen from `dist` metres before the nearest feet, a character further back shrinks towards
## the window centre; INF: orthographic), over CORE_COVER / BOX_COVER; the worst one (<= 1: everyone visible enough).
func _hidden(x: Array, dp: Array, rise: Vector2, dist := INF) -> float:
	var worst := 0.0
	var rc := []                # per character: [stance rectangle, head / upper body rectangle] in the window (metres)
	for i in x.size():
		var k := 1.0 if is_inf(dist) else dist / (dist + float(dp[i]) * rise.y)
		var b: AABB = stance[i]
		var o := Vector2(float(x[i]), float(dp[i]) * rise.x) * k
		rc.append([Rect2(o + Vector2(b.position.x, b.position.y) * k, Vector2(b.size.x, b.size.y) * k),
			Rect2(o + Vector2(-CORE_HW, CORE_LO * rise.y) * k, Vector2(CORE_HW * 2.0, (CORE_HI - CORE_LO) * rise.y) * k)])
	for j in x.size():
		var fronts := []
		for i in x.size():
			if i != j and float(dp[i]) < float(dp[j]) - 0.05:
				fronts.append(rc[i][0])
		if not fronts.is_empty():
			worst = maxf(worst, maxf(_covered(rc[j][1], fronts) / CORE_COVER, _covered(rc[j][0], fronts) / BOX_COVER))
	return worst


## Share of rectangle r inside any of the rectangles `by` (sampled on a grid).
static func _covered(r: Rect2, by: Array) -> float:
	const G := 8
	var hit := 0
	for a in G:
		for b in G:
			var p := r.position + r.size * Vector2((a + 0.5) / G, (b + 0.5) / G)
			for q: Rect2 in by:
				if q.has_point(p):
					hit += 1
					break
	return float(hit) / (G * G)


## Window area the row's boxes must stay inside: the whole window, or with the window spanning several monitors
## one monitor's part of it (main.showcase_region), so the row never straddles a bezel or a dead corner.
func _avail(vs: Vector2) -> Rect2:
	var r: Rect2 = main.showcase_region() if main.spanning() else Rect2(Vector2.ZERO, vs)
	return r.grow(-(EDGE_PX + EDGE_FRAC * minf(r.size.x, r.size.y)))


## Places the row so that every character's reach box -- weapons and wings included -- is inside the window:
## zoom (px_cap) from the boxes' size, then centred sideways and moved up / down only as far as needed (the feet
## stay near the saved home height); a perspective check zooms out step by step until the projected boxes fit.
## Scenery: the row on walkable ground near that spot.
func layout() -> void:
	if not ready_all:
		return
	var vs: Vector2 = main.view_size()
	var fy := 0.74 if main.mobile else clampf(float(main.S.d["home_y"]), 0.55, 0.85)
	var reg: Rect2 = main.showcase_region() if main.spanning() else Rect2(Vector2.ZERO, vs)
	var target := reg.position + Vector2(reg.size.x * 0.5, reg.size.y * fy)
	main._update_camera()
	var vb := _view_basis()
	_fit_px = -1.0
	if not vb.is_equal_approx(_view):
		# camera pitch changed: turn the boxes into the new view space at once (a little larger than measured) and
		# measure them again once the pitch has stopped changing (a settings slider sends every step)
		var turn := Transform3D(vb.inverse() * _view, Vector3.ZERO)
		for i in order.size():
			stance[i] = turn * (stance[i] as AABB)
			reach[i] = turn * (reach[i] as AABB)
			var ks := []
			for b: AABB in _keys[i]:
				ks.append(turn * b)
			_keys[i] = ks
		_view = vb
		_remeasure_t = 0.6
	_place_formation()
	var pos: Array = []
	if vs.x < 64.0 or vs.y < 64.0:   # window not laid out yet (Android start): no limit until it is
		px_cap = INF
		main._update_camera()
		pos = _row_at(main.ground_at_px(target))
	else:
		var av := _avail(vs)
		var lo := Vector2(INF, INF)
		var hi := -lo
		var up: float = _rise_per_m().x   # a formation's characters further back stand higher in the window
		for i in order.size():
			var r: AABB = reach[i]
			lo = lo.min(Vector2(r.position.x + float(_offs[i]), r.position.y + float(_deps[i]) * up))
			hi = hi.max(Vector2(r.end.x + float(_offs[i]), r.end.y + float(_deps[i]) * up))
		if _sym:                 # the axis at the centre: the side sticking out more sets the width
			var hx := maxf(-lo.x, hi.x)
			lo.x = -hx
			hi.x = hx
		var sz := (hi - lo).max(Vector2(0.5, 0.5))
		px_cap = maxf(PX_MIN, minf(av.size.x / sz.x, av.size.y / sz.y))
		var best := -1.0         # largest pixels per metre found that fits
		var best_t := target
		for attempt in 12:
			var r := _place(target, av, vs)
			pos = r[0]
			var bb: Rect2 = r[1]
			target = r[2]
			var fits: bool = av.encloses(bb) and _row_ok(pos)
			var sc := 0.9
			if bb.size.x > 0.0 and bb.size.y > 0.0:
				sc = minf(av.size.x / bb.size.x, av.size.y / bb.size.y)
			if fits:
				if main.px_per_m > best:
					best = main.px_per_m
					best_t = target
				if sc < 1.03:        # fills the window
					break
			elif main.px_per_m <= PX_MIN:
				break
			px_cap = maxf(PX_MIN, main.px_per_m * clampf(sc * 0.99, 0.5, 2.0))
			if best > 0.0 and px_cap <= best:   # zooming in overshot: the best fitting zoom is near enough
				px_cap = best
				pos = _place(best_t, av, vs)[0]
				break
		if best > 0.0 and absf(main.px_per_m - best) > 0.01:   # the last try did not fit: back to the best one
			px_cap = best
			pos = _place(best_t, av, vs)[0]
		_fit_px = main.px_per_m
		_fit_t = best_t if best > 0.0 else target
		_fit_vs = vs
		if is_inf(_ring_dist) and _form_note.begins_with(formation() + " size"):
			# a ring: once more with the perspective of this fit's camera (always from the orthographic pass: the same
			# window gives the same ring)
			_ring_dist = main.cam_dist
			layout()
			_ring_dist = INF
			return
		if main.args.has("print_fit"):
			print("showcase fit %s px/m %.1f box %s avail %s" % [vs, main.px_per_m, _screen_box(pos), av])
			print("showcase formation %s" % _form_note)
			var fx := []
			for q in pos:
				fx.append(int(round(main.to_px(q).x - av.get_center().x)))
			print("showcase feet x from the centre %s px (centre x %.0f)" % [fx, av.get_center().x])
		if not is_equal_approx(zoom(), 1.0):
			pos = _zoomed(av, vs)
	_set_row(pos)


## Yaw of every character: towards the camera (test --showcase_yaw=deg turns them, e.g. 180 to see their backs).
func _facing() -> float:
	return main.face_cam_yaw() + deg_to_rad(float(main.args.get("showcase_yaw", 0.0)))


## The user's size factor (setting showcase_zoom, 1 = the row just fits the window).
func zoom() -> float:
	return clampf(float(main.S.d.get("showcase_zoom", 1.0)), ZOOM_MIN, ZOOM_MAX)


## Setting showcase_zoom changed: the fit stays, only the camera distance and the row's place change (a slider
## sends every step, so the fit search is not run again).
func apply_zoom() -> void:
	if not ready_all:
		return
	var vs: Vector2 = main.view_size()
	if _fit_px <= 0.0 or not vs.is_equal_approx(_fit_vs) or vs.x < 64.0 or vs.y < 64.0:
		layout()
		return
	_set_row(_zoomed(_avail(vs), vs))


## Row positions at the fitted size times zoom(), centred from the fit's anchor (bigger than the window: centred,
## parts of it outside).
func _zoomed(av: Rect2, vs: Vector2) -> Array:
	px_cap = maxf(PX_MIN, _fit_px * zoom())
	var r := _place(_fit_t, av, vs)
	if main.args.has("print_fit"):
		print("showcase zoom %.2f px/m %.1f box %s" % [zoom(), main.px_per_m, r[1]])
	return r[0]


func _set_row(pos: Array) -> void:
	for i in chars.size():
		var c: MuCharacter = chars[i]
		c.position = pos[i]
		c.rotation.y = _facing()
		c.visible = true
		if c.shadow != null:
			c.shadow.set_ground_y(c.global_position.y)


## Row positions at the current px_cap, centred from the window point `target`: [positions, window box, target].
func _place(target: Vector2, av: Rect2, vs: Vector2) -> Array:
	main._update_camera()
	var pos: Array = []
	var bb := Rect2()
	for k in 4:
		pos = _row_at(main.ground_at_px(target))
		bb = _fit_box(_screen_box(pos))
		var nt := _recentre(target, bb, av, vs)
		if nt.distance_to(target) < 0.5:
			break
		target = nt
	if main.terrain != null:
		pos = _row_on_ground(target, av)
		bb = _fit_box(_screen_box(pos))
	return [pos, bb, target]


## The window box the row must fit in: a symmetric formation's box made mirror-symmetric about its axis (the window x
## of _axis_c), so centring it puts the middle character (middle pair) at the window centre and whichever side sticks
## out more decides the zoom. The line: its own box.
func _fit_box(bb: Rect2) -> Rect2:
	if not _sym or bb.size.x > 1e5:
		return bb
	var ax: float = main.to_px(_axis_c).x
	var h := maxf(ax - bb.position.x, bb.end.x - ax)
	return Rect2(ax - h, bb.position.y, h * 2.0, bb.size.y)


## Next window point for the row's feet anchor: the boxes centred sideways; vertically moved only as far as needed
## to be inside (centred when taller than the window).
func _recentre(target: Vector2, bb: Rect2, av: Rect2, vs: Vector2) -> Vector2:
	var t := target
	t.x += av.get_center().x - bb.get_center().x
	if bb.size.y > av.size.y:
		t.y += av.get_center().y - bb.get_center().y
	elif bb.position.y < av.position.y:
		t.y += av.position.y - bb.position.y
	elif bb.end.y > av.end.y:
		t.y -= bb.end.y - av.end.y
	t.x = clampf(t.x, -vs.x, vs.x * 2.0)
	t.y = clampf(t.y, vs.y * 0.05, vs.y * 1.5)
	return t


## Window rectangle covering the key pose boxes of the row standing at pos (huge when a corner is behind the camera).
func _screen_box(pos: Array) -> Rect2:
	var bs := Basis(Vector3.UP, main.face_cam_yaw()) * _view
	var cam: Camera3D = main.cam
	var r := Rect2()
	var have := false
	for i in pos.size():
		for e: AABB in _keys[i]:
			for k in 8:
				var q: Vector3 = pos[i] + bs * e.get_endpoint(k)
				if cam.is_position_behind(q):
					return Rect2(-1e6, -1e6, 2e6, 2e6)
				var px := cam.unproject_position(q)
				r = r.expand(px) if have else Rect2(px, Vector2.ZERO)
				have = true
	return r


## Every foot on the map and within the camera's range.
func _row_ok(pos: Array) -> bool:
	for p in pos:
		if not main.in_bounds(p) or (p as Vector3).distance_to(main.cam.global_position) > main.max_dist:
			return false
	return true


func _row_axes() -> Array:
	var cb: Basis = main.cam.global_transform.basis
	var right := Vector3(cb.x.x, 0, cb.x.z).normalized()
	var fwd := Vector3(-cb.z.x, 0, -cb.z.z).normalized()
	return [right, fwd]


## Feet of the row (formation) around the ground point `centre`: _offs along the window's right, _deps away from it.
func _row_at(centre: Vector3) -> Array:
	var axes := _row_axes()
	var right: Vector3 = axes[0]
	_axis_c = centre
	var out := []
	for i in order.size():
		var p: Vector3 = centre + right * float(_offs[i])
		if float(_deps[i]) != 0.0:
			p += (axes[1] as Vector3) * float(_deps[i])
		out.append(main.snap(p))
	return out


## Scenery: the row on walkable ground (no actor inside a house / tree / water), as near the window point `target`
## as possible; candidates step away from it along the camera's forward and sideways axes.
func _row_on_ground(target: Vector2, av: Rect2) -> Array:
	var centre: Vector3 = main.ground_at_px(target)
	var axes := _row_axes()
	var best: Array = _row_at(centre)
	var best_c := centre
	var best_s := -INF
	for df in [0.0, -0.8, 0.8, -1.6, 1.6, -2.4, 2.4, -3.2, 3.2]:
		for dr in ([0.0] if _sym else [0.0, -0.9, 0.9, -1.8, 1.8]):   # a formation keeps its axis centred
			var c: Vector3 = centre + axes[1] * df + axes[0] * dr
			var pos := _row_at(c)
			var s := -absf(df) - absf(dr) * 0.7
			for p in pos:
				if main.walkable(p):
					s += 10.0
			var ys := []
			for p in pos:
				ys.append((p as Vector3).y)
			s -= (ys.max() - ys.min()) * 2.0          # prefer level ground
			if not av.encloses(_fit_box(_screen_box(pos))) or not _row_ok(pos):
				s -= 100.0
			if s > best_s:
				best_s = s
				best = pos
				best_c = c
		if best_s >= 50.0 - 0.01:
			break
	_axis_c = best_c
	return best


# ------------------------------------------------------------------ actions
func _skills(c: MuCharacter) -> Array:
	var out := []
	var table: Dictionary = _combat.get(String(c.catalog["class"]), {})
	for s in c.catalog.get("skills", []):
		var e: Dictionary = table.get(s["key"], {})
		if String(e.get("use", "attack")) == "buff" and float(e.get("weight", 1)) > 0.0:
			out.append([s, e])
	return out


## [skill, combat entry] of the class's SHOW_SKILLS (every attack skill of its catalog with all = true: tests).
func _show_attacks(c: MuCharacter, all := false) -> Array:
	var out := []
	var cls := String(c.catalog["class"])
	var table: Dictionary = _combat.get(cls, {})
	var keys: Array = SHOW_SKILLS.get(cls, [])
	for s in c.catalog.get("skills", []):
		var e: Dictionary = table.get(s["key"], {})
		if String(e.get("use", "attack")) == "attack" and (all or keys.has(s["key"])):
			out.append([s, e])
	return out


func _emote_id(c: MuCharacter, e: Dictionary) -> int:
	var id := int(e["id"])
	if bool(c.catalog.get("female", false)) and int(e["f"]) >= 0:
		id = int(e["f"])
	return id


## [buffs, emotes, attacks, normal] options of character i now, each [kind, key, payload] ("buff" / "attack" with
## [skill, entry], "emote" with the EMOTES entry, "normal" (key "attack") with no payload).
func _options(i: int) -> Array:
	var c: MuCharacter = chars[i]
	var emotes := []
	if not c.mounted():
		for e in EMOTES:
			if c.has_act(_emote_id(c, e)):
				emotes.append(["emote", e["key"], e])
	var casts := []
	for b in _buffs.get(order[i], []):
		casts.append(["buff", b[0]["key"], b])
	var attacks := []
	for b in _attacks.get(order[i], []):
		attacks.append(["attack", b[0]["key"], b])
	var normal := []
	if not normal_acts(c).is_empty():
		normal.append(["normal", "attack", null])
	return [casts, emotes, attacks, normal]


## Normal attack action of character c for its SwordCount n (ZzzCharacter.cpp SetPlayerAttack): by the hand items;
## two-handed = the item's idle is PLAYER_STOP_TWO_HAND_SWORD(_TWO) 5 / 142 or PLAYER_STOP_SCYTHE 7 (catalog stance,
## from the same ItemAttribute TwoHand as SetPlayerStop); mounted: the Dark Horse / Fenrir attacks. -1: none.
static func normal_act(c: MuCharacter, n: int) -> int:
	var r: Dictionary = c.equipped.get("right", {})
	var l: Dictionary = c.equipped.get("left", {})
	var rg := int(r.get("group", -1)) if not r.is_empty() else -1
	var lg := int(l.get("group", -1)) if not l.is_empty() else -1
	var ri := int(r.get("index", -1)) if not r.is_empty() else -1
	var li := int(l.get("index", -1)) if not l.is_empty() else -1
	var bow := lg == 4 and not (li >= 8 and li <= 19 and li != 15 and li != 17)   # as fx_ELF._weapon
	var xbow := rg == 4 or (lg == 4 and not bow)
	var id := 38                                    # PLAYER_ATTACK_FIST
	if c.mounted():
		if c.mount_id == "darkhorse":
			id = 85                                 # PLAYER_ATTACK_RIDE_HORSE_SWORD
		elif c.mount_id.begins_with("fenrir"):      # PLAYER_FENRIR_ATTACK_*
			if String(c.catalog["class"]) == "DL":
				id = 94
			elif rg == 3 and ri < 5:
				id = 100
			elif bow:
				id = 102
			elif xbow:
				id = 99
			elif rg >= 0 and lg >= 0:
				id = 97
			elif rg >= 0 or lg >= 0:
				id = 101
			else:
				id = 91
		else:
			return -1
		return id if c.has_act(id) else -1
	var st: Dictionary = c.catalog.get("stance", {})
	var ground := int(st.get("by_item", {}).get(String(r.get("id", "")),
		st.get("by_group", {}).get(str(rg), {"ground": 4})).get("ground", 4)) if rg >= 0 else 0
	if bow:                                         # a bow / crossbow shoots whatever the other hand holds (as the
		return 52 if c.has_wing() else 50           # battle's arrow skills; the client cannot hold both): (FLY_)BOW
	if xbow:
		return 53 if c.has_wing() else 51           # PLAYER_ATTACK_(FLY_)CROSSBOW
	if rg >= 0 and rg <= 2:                         # sword / axe / mace
		if ground == 142:
			id = 146                                # PLAYER_ATTACK_TWO_HAND_SWORD_TWO
		elif ground == 5:
			id = 43 + n % 3                         # PLAYER_ATTACK_TWO_HAND_SWORD1..3
		elif lg >= 0 and lg <= 2:
			id = [39, 41, 40, 42][n % 4]            # SWORD_RIGHT1, LEFT1, RIGHT2, LEFT2
		else:
			id = 39 + n % 2
	elif lg >= 0 and lg <= 2:
		id = 41 + n % 2                             # (client: rand() % 2)
	elif rg == 5:
		id = (149 if ground == 7 else 39) + n % 2   # PLAYER_SKILL_WEAPON1/2 two-handed, else SWORD_RIGHT1/2
	elif rg == 3:
		id = 46 if ri == 1 or ri == 2 else 47 + n % 3   # PLAYER_ATTACK_SPEAR1 / SCYTHE1..3
	return id if c.has_act(id) else -1


## Every normal attack action character c may play now (its whole combo), [] = none.
static func normal_acts(c: MuCharacter) -> Array:
	var out := []
	for n in 4:
		var id := normal_act(c, n)
		if id >= 0 and not out.has(id):
			out.append(id)
	return out


## Normal attack action `id` shoots an arrow (bow / crossbow attacks, also riding Fenrir).
static func _shoots(id: int) -> bool:
	return id in [50, 51, 52, 53, 99, 102]


func _pick_actor() -> int:
	if _bag.is_empty():
		for i in order.size():
			_bag.append(i)
		_bag.shuffle()
		if _bag[0] == _last_actor and _bag.size() > 1:
			_bag.push_back(_bag.pop_front())
	return _bag.pop_front()


## One turn of character i: a normal attack combo (NORMAL_CHANCE, never twice in a row), else an attack skill
## (ATTACK_CHANCE), else a buff (BUFF_CHANCE) or an emote.
func _choose(i: int) -> Array:
	var o := _options(i)
	var casts: Array = o[0]
	var emotes: Array = o[1]
	var attacks: Array = o[2]
	var normal: Array = o[3]
	if not normal.is_empty() and _last_by.get(i, "") != "attack" and _rng.randf() < NORMAL_CHANCE:
		return normal[0]
	var pool: Array = casts if not casts.is_empty() and (emotes.is_empty() or _rng.randf() < BUFF_CHANCE) else emotes
	if not attacks.is_empty() and (pool.is_empty() or _rng.randf() < ATTACK_CHANCE):
		pool = attacks
	if pool.is_empty():
		return []
	var fresh := []
	for a in pool:   # never the same action twice in a row, nor this character's previous one
		if a[1] != _last_key and a[1] != _last_by.get(i, ""):
			fresh.append(a)
	if fresh.is_empty():
		fresh = pool
	return fresh[_rng.randi() % fresh.size()]


## Test --showcase_seq: the next forced [index, action] (any attack skill of the class's catalog may be named).
func _forced_action() -> Array:
	while not _forced.is_empty():
		var f: Array = _forced.pop_front()
		var i := int(f[0])
		var o := _options(i)
		var all: Array = o[0] + o[1] + o[3]
		for b in _show_attacks(chars[i], true):
			all.append(["attack", b[0]["key"], b])
		for a in all:
			if a[1] == f[1]:
				return [i, a]
		push_warning("showcase: no action %s for %s" % [f[1], order[i]])
	return []


## Setting showcase_sync as a share 0..1 (test: --showcase_sync=N, pet_main's overrides).
func _sync_ratio() -> float:
	return clampf(float(main.S.d.get("showcase_sync", SYNC_DEFAULT)) / 100.0, 0.0, 1.0)


## Setting showcase_sync_kind: "both", "emote" or "skill" (test: --showcase_sync_kind=emote).
func _sync_kind() -> String:
	var k := String(main.S.d.get("showcase_sync_kind", "both"))
	return k if k in ["emote", "skill"] else "both"


## Whether the turn starting now is a synchronized moment, and which kind: "emote", "skill" or "" (a solo turn).
## A skill moment comes at most once per SYNC_SKILL_GAP s ("both" then takes an emote instead).
func _sync_roll(now: float) -> String:
	if order.size() < 2 or _rng.randf() >= _sync_ratio():
		return ""
	var kind := _sync_kind()
	var skill_ok := now - _sync_skill_t >= SYNC_SKILL_GAP
	if kind == "skill":
		return "skill" if skill_ok else ""
	if kind == "emote" or not skill_ok:
		return "emote"
	return "emote" if _rng.randf() < SYNC_EMOTE_SHARE else "skill"


## Kind of a forced moment (--showcase_all_at): --showcase_all_pick's, else by setting showcase_sync_kind.
func _forced_kind() -> String:
	if _sync_force != "":
		return _sync_force
	var kind := _sync_kind()
	if kind == "both":
		return "emote" if _rng.randf() < SYNC_EMOTE_SHARE else "skill"
	return kind


func _process(delta: float) -> void:
	for c in fx_root.get_children():   # finished casts (like pet_battle's fx cleanup)
		if c is FxLib:
			c.set_meta("age", float(c.get_meta("age", 0.0)) + delta)
			if c.get_meta("age") > 1.0 and c.idle():
				c.queue_free()
	if not ready_all:
		return
	if not _perf.is_empty():
		_perf_step(delta)
	if not _shots.is_empty() and float(main._elapsed) >= float(_shots[0][0]):
		_take_shot(_shots.pop_front()[1])
	for q in _queue.duplicate():   # chained casts (Evil Spirit x2)
		q[0] -= delta
		if q[0] <= 0.0:
			_queue.erase(q)
			if is_instance_valid(q[1]):
				Battle.cast_fx(q[1], q[2], fx_root, q[3])
	for q in _swings.duplicate():   # the next swing of a normal attack combo
		q[0] -= delta
		if q[0] <= 0.0:
			_swings.erase(q)
			if is_instance_valid(q[1]):
				_swing(q[1], int(q[2]))
	if _remeasure_t > 0.0:
		_remeasure_t -= delta
		if _remeasure_t <= 0.0:
			if _actor >= 0:
				_end_action()
			for i in order.size():
				_measure(i)
			layout()
	_watch -= delta
	if _watch <= 0.0:
		_watch = WATCH_S
		_watch_i = (_watch_i + 1) % order.size()
		_check_reach(_watch_i)
	for q in _emote_ends.duplicate():   # a synchronized emote played out: back to idle
		q[0] -= delta
		if q[0] <= 0.0:
			_emote_ends.erase(q)
			_emote_done(q[1])
	var now := float(main._elapsed)
	if not _group_at.is_empty() and now >= float(_group_at[0]):
		_group_at.pop_front()
		if _group_left <= 0.0:
			_group_due = _forced_kind()
	if _group_left > 0.0:
		_group_left -= delta
		if _group_left <= 0.0:
			_end_action()
		return
	if _actor >= 0:
		if _group_due != "" and _emote_end:   # an emote gives way at once (the casts blend out of its pose)
			_end_action()
		else:
			_act_left -= delta
			if _act_left <= 0.0:
				_end_action()
			if _actor >= 0:
				return
	if _group_due != "":
		_start_sync(_group_due)
		_group_due = ""
		return
	_wait -= delta
	if _wait > 0.0:
		return
	if _forced.is_empty():
		var kind := _sync_roll(now)
		if kind != "":
			_start_sync(kind)
			return
	var i := -1
	var a: Array = []
	var f := _forced_action()
	if not f.is_empty():
		i = f[0]
		a = f[1]
	else:
		for k in order.size():
			i = _pick_actor()
			a = _choose(i)
			if not a.is_empty():
				break
	if a.is_empty():
		_wait = 1.0
		return
	_start(i, a)


func _start(i: int, a: Array) -> void:
	var c: MuCharacter = chars[i]
	_actor = i
	_last_actor = i
	_last_key = a[1]
	_last_by[i] = a[1]
	c.rotation.y = _facing()
	if main.args.has("print_cast"):
		print("showcase %.1f %s %s %s" % [main._elapsed, order[i], a[0], a[1]])
	if a[0] == "emote":
		_act_left = _play_emote(c, a[2])
		_emote_end = true
	elif a[0] == "normal":
		_act_left = _normal_attack(i)
		_emote_end = false
	else:
		_act_left = _cast(c, a[2][0], a[2][1], a[0] == "attack")
		_emote_end = false
	_perf_begin("%s %s" % [order[i], a[1]], _act_left + 1.0)
	_shots_begin("%s_%s" % [order[i], a[1]])


## Emote e on character c (its male / female action, looping, weapons where the client has them). Returns how long it
## plays (s): "plays" times its action, at most "max".
func _play_emote(c: MuCharacter, e: Dictionary) -> float:
	var id := _emote_id(c, e)
	c.play(id, true)
	c.action_kps = EMOTE_KPS
	c.set_weapons_on_back(bool(e.get("back", false)))
	return minf(c.act(id)["keys"] / EMOTE_KPS * int(e["plays"]) - 0.05, float(e["max"]))


func _emote_done(c: MuCharacter) -> void:
	if is_instance_valid(c):
		c.set_weapons_on_back(false)
		c.play_idle()


## A synchronized moment of the given kind ("emote" / "skill") starting now.
func _start_sync(kind: String) -> void:
	if kind == "emote":
		_start_sync_emote(_pick_sync_emote())
	else:
		_sync_skill_t = float(main._elapsed)
		_start_group()


## The emote of a synchronized moment: by the EMOTES weights "w", not the previous one again (test: the forced key).
func _pick_sync_emote() -> Dictionary:
	var pool := []
	var sum := 0.0
	for e in EMOTES:
		if e["key"] == _sync_force_emote:
			return e
		if e["key"] != _sync_last_emote:
			pool.append(e)
			sum += float(e.get("w", 1.0))
	var r := _rng.randf() * sum
	for e in pool:
		r -= float(e.get("w", 1.0))
		if r <= 0.0:
			return e
	return pool[-1]


## Everyone the same emote e on the same frame; a mounted character (no emotes while riding outside town:
## CanUseChatEmote) casts one of its buffs meanwhile, else does a normal attack.
func _start_sync_emote(e: Dictionary) -> void:
	_sync_last_emote = String(e["key"])
	var longest := 0.0
	var names := []
	for i in order.size():
		var c: MuCharacter = chars[i]
		c.rotation.y = _facing()
		if not c.mounted() and c.has_act(_emote_id(c, e)):
			var t := _play_emote(c, e)
			_emote_ends.append([t, c])
			longest = maxf(longest, t)
			_last_by[i] = e["key"]
			continue
		var o := _options(i)
		if not (o[0] as Array).is_empty():
			var a: Array = o[0][_rng.randi() % (o[0] as Array).size()]
			longest = maxf(longest, _cast(c, a[2][0], a[2][1], false))
			names.append("%s:%s" % [order[i], a[1]])
			_last_by[i] = a[1]
		elif not (o[3] as Array).is_empty():
			longest = maxf(longest, _normal_attack(i))
			names.append("%s:attack" % order[i])
			_last_by[i] = "attack"
	_last_key = ""
	_actor = -1
	_group_left = maxf(longest, 0.5)
	var label := "sync %s%s" % [e["key"], (" + " + ",".join(names)) if not names.is_empty() else ""]
	if main.args.has("print_cast"):
		print("showcase %.1f %s" % [main._elapsed, label])
	_perf_begin(label, _group_left + 0.5)
	_shots_begin("sync_" + String(e["key"]))


## All five at once, each one of its attack skills or buffs at random (test: --showcase_all_pick).
func _start_group() -> void:
	var longest := 0.0
	var names := []
	for i in order.size():
		var c: MuCharacter = chars[i]
		var o := _options(i)
		var pool: Array = o[0]
		for b in o[2]:
			if not GROUP_SKIP.has(b[1]):
				pool.append(b)
		if pool.is_empty():
			continue
		var a: Array = pool[_rng.randi() % pool.size()]
		if _group_pick.has(order[i]):
			for b in pool + _forced_pool(i):
				if b[1] == _group_pick[order[i]]:
					a = b
					break
		c.rotation.y = _facing()
		longest = maxf(longest, _cast(c, a[2][0], a[2][1], a[0] == "attack"))
		names.append("%s:%s" % [order[i], a[1]])
		_last_by[i] = a[1]
	_last_key = ""
	_actor = -1
	_group_left = maxf(longest, 0.5)
	if main.args.has("print_cast"):
		print("showcase %.1f group %s" % [main._elapsed, ",".join(names)])
	_perf_begin("group " + ",".join(names), _group_left + 1.5)
	_shots_begin("group")


func _forced_pool(i: int) -> Array:
	var out := []
	for b in _show_attacks(chars[i], true):
		out.append(["attack", b[0]["key"], b])
	return out


func _end_action() -> void:
	if _actor >= 0 and _emote_end:
		var c: MuCharacter = chars[_actor]
		if c != null:
			c.set_weapons_on_back(false)
			c.play_idle()
	for q in _emote_ends:
		_emote_done(q[1])
	_emote_ends.clear()
	_swings.clear()
	_actor = -1
	_emote_end = false
	_group_left = 0.0
	_wait = float(main.args["showcase_gap"]) if main.args.has("showcase_gap") else _rng.randf_range(GAP_MIN, GAP_MAX)


## Normal attack combo of character i: 1..NORMAL_MAX swings back to back, each the next SwordCount's action
## (SetPlayerAttack), facing the viewer. Returns its length (s).
func _normal_attack(i: int) -> float:
	var c: MuCharacter = chars[i]
	var n := _rng.randi_range(1, NORMAL_MAX)
	var t := 0.0
	var ids := []
	for k in n:
		var sc := int(_sword_count.get(i, 0))
		_sword_count[i] = sc + 1
		var id := normal_act(c, sc)
		if id < 0:
			break
		if k == 0:
			_swing(c, id)
		else:
			_swings.append([t, c, id])
		ids.append(id)
		# the next swing blends in from the last key of this one (a one-shot action ends there, MuCharacter._process)
		t += maxf(0.3, (float(c.act(id)["keys"]) - 1.0) / c.action_speed(id) - 0.02)
	if main.args.has("print_cast"):
		print("showcase %s swings %s (%.2f s)" % [order[i], ids, t])
	return t + 0.1


## One swing of a normal attack: action id on c; a bow / crossbow also shoots an arrow at the invisible target
## TARGET_FWD ahead, released like the skills' arrows (fx_ELF LIMIT_TICK, CreateArrows).
func _swing(c: MuCharacter, id: int) -> void:
	c.play(id, false)
	if not _shoots(id):
		return
	var fx = load("res://scripts/fx/skill_fx.gd").new()
	fx.mu_xform_on_ready = false
	fx.character = c
	fx_root.add_child(fx)
	fx.global_transform = c.mu_root.global_transform
	fx.setup()
	if fx.impl != null and fx.impl.has_method("arrow"):
		fx.impl.TARGET = Vector3(0, -TARGET_FWD, 0)
		var impl = fx.impl
		impl.at(impl.LIMIT_TICK, func() -> void: impl.arrow(impl.target_yaw()))


## Skill s (combat entry e) on character c through the battle's cast path, with its chained repeats; an attack aims
## at the invisible point TARGET_FWD ahead (the viewer's side), a buff keeps its own default. Returns the length (s).
func _cast(c: MuCharacter, s: Dictionary, e: Dictionary, attack: bool) -> float:
	var aim = Vector3(0, -TARGET_FWD, 0) if attack else null
	var casts := Battle.chain_casts(c, s, e)
	var first := Battle.cast_fx(c, casts[0][1], fx_root, aim)
	for k in range(1, casts.size()):
		_queue.append([float(casts[k][0]), c, casts[k][1], aim])
	return first + float(casts[-1][0]) + 0.1


## Test --showcase_shots=0.5,1.2 (--shot_prefix=D:/x/s): screenshots that long after each action / group start,
## saved as <prefix>_<n>_<label>_<s>.png.
func _shots_begin(label: String) -> void:
	if not main.args.has("showcase_shots"):
		return
	_shot_n += 1
	for t in String(main.args["showcase_shots"]).split(",", false):
		_shots.append([float(main._elapsed) + float(t), "%s_%02d_%s_%s.png" % [main.args.get("shot_prefix", "sc"), _shot_n, label, t]])
	_shots.sort_custom(func(a, b): return a[0] < b[0])


func _take_shot(path: String) -> void:
	await RenderingServer.frame_post_draw
	if is_inside_tree():
		get_viewport().get_texture().get_image().save_png(path)


## --print_perf: average / worst frame time over one action (or the group moment) plus the effect's tail.
func _perf_begin(label: String, secs: float) -> void:
	if not main.args.has("print_perf"):
		return
	if not _perf.is_empty():
		_perf_print()
	_perf = {"label": label, "left": secs, "n": 0, "sum": 0.0, "max": 0.0, "objs": 0, "draws": 0,
		"t0": Time.get_ticks_usec(), "last": Time.get_ticks_usec(), "wmax": 0, "gpu": 0.0}
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	FxLib.prof_usec = 0


func _perf_step(delta: float) -> void:
	_perf["n"] += 1
	_perf["sum"] += delta
	_perf["max"] = maxf(_perf["max"], delta)
	var now := Time.get_ticks_usec()
	_perf["wmax"] = maxi(_perf["wmax"], now - int(_perf["last"]))
	var vp := get_viewport().get_viewport_rid()
	_perf["gpu"] += RenderingServer.viewport_get_measured_render_time_gpu(vp)
	_perf["last"] = now
	_perf["draws"] = maxi(_perf["draws"], int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)))
	var n := 0
	for f in fx_root.get_children():
		if f is FxLib:
			n += (f as FxLib).objects.size()
	_perf["objs"] = maxi(_perf["objs"], n)
	_perf["left"] -= delta
	if _perf["left"] <= 0.0:
		_perf_print()


func _perf_print() -> void:
	var n := maxi(1, int(_perf["n"]))
	var wall := (int(_perf["last"]) - int(_perf["t0"])) / 1000.0
	print("showcase perf %s: avg %.2f ms (%.0f fps)  worst %.2f ms  fx objects %d  | wall avg %.2f worst %.1f ms, fx cpu %.2f ms/frame, gpu %.2f ms/frame, draws max %d" % [
		_perf["label"], _perf["sum"] / n * 1000.0, n / maxf(0.001, _perf["sum"]), _perf["max"] * 1000.0, _perf["objs"],
		wall / n, int(_perf["wmax"]) / 1000.0, FxLib.prof_usec / 1000.0 / n, _perf["gpu"] / n, _perf["draws"]])
	_perf = {}
