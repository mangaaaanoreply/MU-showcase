## MU character assembled at runtime from data/*.mub (written by _analysis/export_builder.py).
## Slots: helm, armor, pants, gloves, boots (skinned to player.bmd bones), right/left (rigid, on hand bones),
## wing (own skeleton + animation on the back bone). Each slot has its own item level 0..15 which drives the
## client's +level passes (ZzzObject.cpp RenderPartObjectEffect), see _material().
class_name MuCharacter
extends Node3D

signal action_finished(id: int)

const DATA := "res://data/"
var data_dir := DATA          # shared assets (player.mub, items/, sprites/)
var catalog_file := DATA + "catalog.json"
const KEYS_PER_TICK_FPS := 25.0      # MU animation/effect tick rate (PlaySpeed is keys per tick)
const XFADE := 0.2
const BODY_SLOTS := ["helm", "armor", "pants", "gloves", "boots"]
const SLOTS := ["helm", "armor", "pants", "gloves", "boots", "right", "left", "wing"]
const CHROME := 0
const CHROME4 := 1
const METAL := 2
const CHROME2 := 3
# PartObjectColor2 (ZzzObject.cpp:6785-6866, 2f5e176): tint of the CHROME2 / CHROME4 pass (+11..+15).
# 0 = white x BodyLight, 1 = orange (1, 0.5, 0) x BodyLight, 2 = blue (0, 0.5, 1) x BodyLight, 3 = plain white 1.0.
const SHINE_TINTS := [Vector3(1, 1, 1), Vector3(1, 0.5, 0), Vector3(0, 0.5, 1)]
const SHINE_ARMOR := {4: 1, 14: 1, 15: 1, 17: 1, 18: 2, 21: 3, 39: 1, 40: 1, 41: 1, 42: 1, 43: 2, 44: 3}  # groups 7..11
const SHINE_ITEMS := {"4_5": 2, "4_13": 2, "0_14": 2, "5_5": 2, "0_18": 0}
## Shared effect textures of the newer weapons, by texture name. frames = sprite sheet the mesh UVs show one cell of
## (cols x rows, count = cells used); scroll = UV/s of streaming strips. A mesh's own "frames"/"scroll" in its .mub wins.
## Effect textures (black background) that some newer items ship on "opaque" meshes; the client draws them as
## blend meshes. Drawn opaque they show as solid slabs (gradient blades, a floating quad), so they are always additive.
const FORCE_ADDITIVE := ["gra", "gra2", "gra2_2", "gra3", "gra3_w", "gra4", "blue", "fire_01", "elec_light01_1x5"]
## Body items whose model leaves skin bare (no mesh there): the class's own body part is drawn underneath.
## 9_286 Apocalypse Elf Pants is only a skirt; without this the Elf's thighs are empty between skirt and boots.
## Helms the client draws over the class's own head (SetCharacterScale, ZzzCharacter.cpp: MODEL_HELM, MODEL_PAD_HELM,
## +63, +65, +68, +70, MODEL_VINE_HELM..MODEL_SPIRIT_HELM): open hoods and circlets, hollow without the head.
const SKIN_UNDER := ["9_286", "7_0", "7_2", "7_10", "7_11", "7_12", "7_13", "7_63", "7_65", "7_68", "7_70"]
## Effect meshes left out: s195 (Apocalypse gloves) is a 60 cm flat flame card hanging off the forearm, a blade in any frame.
const HIDDEN_TEXTURES := ["s195"]
const ADDITIVE_RULES := {
	"lightning_4sq": {"frames": Vector2i(4, 1), "fps": 12.0},
	"fire_sq": {"frames": Vector2i(4, 4), "count": 13, "fps": 15.0},      # Apocalypse gloves: smoke
	"elec_light01_1x5": {"frames": Vector2i(1, 5), "fps": 15.0},
	"elec_light": {"frames": Vector2i(6, 1), "fps": 15.0},
	"fire_15frame": {"frames": Vector2i(4, 4), "count": 15, "fps": 12.0},
	"fire_15fmono": {"frames": Vector2i(4, 4), "count": 15, "fps": 12.0},
	"fire_15fmono_blue": {"frames": Vector2i(4, 4), "count": 15, "fps": 12.0},
	"fireb00_4x4_mono": {"frames": Vector2i(4, 4), "fps": 12.0},
	"fire_01": {"frames": Vector2i(4, 4), "fps": 12.0},
	"fire_01mono": {"frames": Vector2i(4, 4), "fps": 12.0},
	"firea00_4x3_mono": {"frames": Vector2i(4, 3), "fps": 12.0},
	"lightning00_4x4_blue": {"frames": Vector2i(4, 1), "fps": 12.0},   # 4 columns of 2 bolts; meshes show a column
	"flamestani": {"frames": Vector2i(1, 4), "fps": 12.0},
	"alpha_line2": {"scroll": Vector2(0.0, -0.9)},
	"alpha_line2mono2": {"scroll": Vector2(0.0, -0.9)},
	"alpha_line2_red": {"scroll": Vector2(0.0, -0.9)},
	"alpha_line3_mono": {"scroll": Vector2(0.0, -0.9)},
	"blur02_mono": {"scroll": Vector2(0.0, -0.6)},
	"blur02_mono_long_magum01": {"scroll": Vector2(0.0, -0.6)},
	"blur_aura002": {"scroll": Vector2(0.0, -0.3)},
}

## Item looks of the older weapons (client Items/Models Group*.json "effect" + Effects.json valuesBefore).
## glow = mesh drawn as the BMD BlendMesh (additive, unlit) instead of its normal pass, -2 = every mesh;
## strength = 1, [from, to, seconds] sine wave, or {"random": [from, to]} (step 0.1 each tick);
## uv_random = scrollU/V random 0..max; hide = HiddenMesh (not drawn). The hidden meshes of Rune Blade, Elemental
## Mace, Dragon Spear and Elemental Shield are drawn only as their scrolling BlendMesh (MuWeaponFx.MESH_PASSES).
const ITEM_LOOKS := {
	"0_5": {"glow": 1},                                                      # Blade: glowingMesh
	"0_10": {"glow": 1, "strength": [0.4, 1.0, 1.5707963]},                  # Light Saber: pulsingGlow
	"0_13": {"glow": 1},                                                     # Double Blade: glowingMesh
	"0_14": {"glow": 1, "strength": [0.4, 1.0, 1.5707963], "uv_random": Vector2(0.9, 0)},  # Lightning Sword: shimmeringPulse
	"2_4": {"glow": 1, "strength": [0.6, 1.0, 1.5707963]},                   # Crystal Morning Star
	"2_5": {"glow": 0},                                                      # Crystal Sword
	"2_6": {"glow": 1, "strength": [0.4, 1.0, 1.5707963]},                   # Chaos Dragon Axe
	"3_0": {"glow": 1, "strength": [0.4, 1.0, 1.5707963]},                   # Light Spear
	"4_6": {"glow": -2, "strength": [0.4, 1.0, 1.5707963]},                  # Chaos Nature Bow
	"4_13": {"glow": -2, "strength": [0.4, 1.0, 1.5707963]},                 # Bluewing Crossbow
	"4_14": {"glow": -2, "strength": [0.4, 1.0, 1.5707963]},                 # Aquagold Crossbow
	"4_16": {"glow": -2, "strength": [0.7, 1.1, 1.5707963]},                 # Saint Crossbow
	"5_5": {"glow": 2, "uv_random": Vector2(0.9, 0.9)},                      # Legendary Staff: shimmeringGlow
	"5_6": {"glow": -2, "strength": [0.4, 1.0, 1.5707963]},                  # Staff of Resurrection
	"5_7": {"glow": 1, "strength": {"random": [0.0, 1.0]}},                  # Chaos Lightning Staff: flickeringGlow
	"5_8": {"glow": -2, "strength": [0.7, 1.1, 1.5707963]},                  # Staff of Destruction
	"5_9": {"glow": 1},                                                      # Dragon Soul Staff
	"5_11": {"glow": 2, "strength": [0.4, 1.0, 1.5707963]},                  # Staff of Kundun
	"6_11": {"glow": 1, "strength": [0.4, 1.0, 1.5707963]},                  # Serpent Shield
	"6_12": {"glow": 1, "strength": [0.4, 1.0, 1.5707963]},                  # Bronze Shield
	"6_13": {"glow": 1, "strength": [0.4, 1.0, 1.5707963]},                  # Dragon Shield
	"6_14": {"glow": 1, "uv_random": Vector2(0.9, 0.9)},                     # Legendary Shield: shimmeringGlow
}

## Wing render styles of the client (ZzzObject.cpp wing branches of RenderPartObjectBodyColor / RenderObject,
## Group12 "glowingMesh"), by mesh index (-2 = every mesh). Wings take no +level, these are their only passes.
##  add: the mesh is the BlendMesh (additive, unlit, RENDER_BRIGHT) with this BodyLight; wave / bounce: its brightness
##  [from, to, seconds] (wave = sine, bounce = |sin|); frames + fps: texture U steps (cols x rows sheet);
##  body: BodyLight of the normal pass (above 1 lifts the dim side, clamped to 1); layer + layer_bounce: extra additive pass with another texture (sprite name);
##  chrome + chrome_color: RENDER_BRIGHT|RENDER_CHROME pass with a sprite texture drawn BEFORE the alpha-tested texture
##  pass, so it only shows where that texture is cut away. Textures named "*_R" are additive too (see _wing_look).
##  layer "self": the mesh's own texture redrawn additively (glowing membranes); layer_tint / layer_wave: colour and
##  [from, to, seconds] sine of the layer. add colours above 1 are allowed (hot glow; with the bloom setting the bright
##  texels get a halo, mu_fx()); add + frames / count / fps: sprite sheet steps. "particles" (key of the wing, not of
##  a mesh): embers / sparkles / CreateParticle streams on the wing, see _build_wing_particles. Other keys of the wing:
##  "joints" (CreateJoint ribbons between bone pairs, _build_wing_joints), "sprites" (extra on-bone sprites, catalog
##  format), "sprites_mul" ({scale, color} applied to every on-bone sprite). A layer over an alpha-tested mesh only
##  draws where that mesh is (newer wings' "<texture>_render" bright passes, exported by _analysis/export_wing_fx.py).
const WING_LOOKS := {
	"12_0": {-2: {"add": Vector3.ONE}},                                  # Wings of Elf: glowingMesh 0
	"12_3": {-2: {"add": Vector3.ONE}},                                  # Wings of Spirits: glowingMesh 0
	"12_132": {-2: {"add": Vector3.ONE}},                                # Small Wings of Elf: glowingMesh 0
	"12_4": {1: {"add": Vector3.ONE, "wave": [0.1, 2.1, TAU]}},          # Wings of Soul: sin(t * 0.001) + 1.1
	"12_5": {1: {"add": Vector3.ONE, "wave": [0.0, 0.5, TAU]}},          # Wings of Dragon: (sin(t * 0.001) + 1) / 4
	"12_6": {-2: {"chrome": "bab2", "chrome_color": Vector3(0.4, 0.3, 0.5)},   # Wings of Darkness: (0.8, 0.6, 1) x 0.5
		# JOINT_THUNDER (subtype 14, Light (0.3, 0.3, 1), width sin(t * 0.004) * 3 + 23; drawn ~1.4x as the game shows) between bones 30-i -> 22-i and
		# 11+i -> 7-i, i = 0..4 (ZzzObject.cpp:9864-9890), remade every frame
		"joints": [{"sprite": "JointThunder01", "color": Vector3(0.45, 0.45, 1.4), "width": [28.0, 36.0, 1.5707963],
			"pairs": [[30, 22], [29, 21], [28, 20], [27, 19], [26, 18], [11, 7], [12, 6], [13, 5], [14, 4], [15, 3]]}]},
	"12_36": {0: {"add": Vector3(1.0, 0.7, 0.5)},                        # Wing of Storm (ZzzObject.cpp:6941-6954)
		1: {"add": Vector3(0.9, 0.6, 0.3), "frames": Vector2i(4, 1), "fps": 6.25},
		2: {"body": Vector3(1.0, 0.7, 0.5)}},
	# Wing of Ruin: client 0.1 + |sin(t * 0.001)| * 0.3; the game (newer client) shows the plumes near white-pink
	# Wing of Eternal: client light sprites (ZzzObject.cpp:9953-9985); the game's blue haze under the feathers is
	# about twice their size and stronger
	"12_37": {"sprites_mul": {"scale": 1.6, "color": Vector3(1.5, 1.5, 1.8)}},
	"12_39": {0: {"add": Vector3(1.15, 1.0, 1.2), "bounce": [0.85, 1.0, PI]},
		1: {"layer": "msword01_r", "layer_bounce": [0.0, 0.3, PI]},      # client msword01_r x |sin(t * 0.001)| * 0.8: game blades stay steel
		# CHROME_ENERGY2 stream (ZzzObject.cpp:10022-10073, ZzzEffectParticle.cpp): one particle per tick on 38 bones,
		# Scale s x (1.28..1.92), 8 ticks, Scale -0.04 / tick, +5 deg / tick, Light (0.6, 0.4, 0.7) x 0.8 / tick,
		# drawn Width / 4 x Height with frame (23 - LifeTime) / 6 of energy02 (columns 2, then 3).
		"particles": [{"sprite": "energy02", "bones": [7, 16, 25, 57, 48, 39], "amount": 8, "life": 0.32, "size": [8.2, 12.3], "speed": 0.0, "radius": 0.5, "aspect": 0.25, "shrink": 64.0, "spin": 125.0, "strip": Vector4(4, 2, 3, 0.375), "decay": 0.0038, "color": Vector3(1.1, 0.75, 1.3)},
			{"sprite": "energy02", "bones": [11, 22, 31, 63, 54, 40, 10, 21, 30, 62, 53, 41], "amount": 8, "life": 0.32, "size": [24.6, 36.9], "speed": 0.0, "radius": 0.5, "aspect": 0.25, "shrink": 64.0, "spin": 125.0, "strip": Vector4(4, 2, 3, 0.375), "decay": 0.0038, "color": Vector3(1.1, 0.75, 1.3)},
			{"sprite": "energy02", "bones": [9, 20, 29, 61, 52, 42, 8, 19, 28, 60, 51, 43], "amount": 8, "life": 0.32, "size": [41.0, 61.4], "speed": 0.0, "radius": 0.5, "aspect": 0.25, "shrink": 64.0, "spin": 125.0, "strip": Vector4(4, 2, 3, 0.375), "decay": 0.0038, "color": Vector3(1.1, 0.75, 1.3)},
			{"sprite": "energy02", "bones": [18, 27, 59, 50, 17, 26, 58, 49], "amount": 8, "life": 0.32, "size": [57.3, 86.0], "speed": 0.0, "radius": 0.5, "aspect": 0.25, "shrink": 64.0, "spin": 125.0, "strip": Vector4(4, 2, 3, 0.375), "decay": 0.0038, "color": Vector3(1.1, 0.75, 1.3)}]},
	# Newer wings (no client source; looks matched to recordings of the game). The client ships a bright pass for
	# Wings of Conqueror: Effect/ChaWing_renderbright laid over the UVs of ChaWing.tga (flaming claw / spike edges).
	"12_266": {0: {"layer": "ChaWing_renderbright", "layer_tint": Vector3(1.1, 0.8, 0.65), "layer_wave": [0.6, 1.0, 1.7],
			"body": Vector3(1.7, 1.7, 1.7)},
		1: {"add": Vector3(1.1, 1.0, 0.8), "wave": [0.85, 1.15, 2.3]},     # ChaWingnal: the glowing feather fans
		"particles": [{"sprite": "Spark04_red", "tips": 8, "amount": 3, "life": 1.3, "size": [10.0, 22.0],
			"speed": 12.0, "rise": 45.0, "radius": 14.0, "color": Vector3(1.4, 0.9, 0.5)},
			{"sprite": "Flare_yellow", "tips": 5, "amount": 2, "life": 0.9, "size": [8.0, 16.0],
			"speed": 18.0, "rise": 60.0, "radius": 10.0, "color": Vector3(1.0, 0.7, 0.35)}]},
	# Newer wings with a "_render" texture (client Item/texture/<mesh texture>_render.jpg): the bright pass the game
	# lays over that mesh's UVs (glowing veins / feather edges), drawn here as an additive "layer".
	"12_181": {0: {"layer": "Fifth_Dknight_Wing_02_render", "layer_tint": Vector3(1.3, 1.0, 0.8),   # Destruction:
		"layer_wave": [0.7, 1.2, 1.9], "body": Vector3(1.6, 1.6, 1.6)},          # crimson membranes, veins glowing; a few embers
		"particles": [{"sprite": "Spark04_red", "tips": 8, "amount": 2, "life": 1.4, "size": [10.0, 18.0],
			"speed": 14.0, "rise": 50.0, "radius": 15.0, "color": Vector3(1.3, 0.6, 0.4)}]},
	"12_180": {0: {"layer": "Fifth_Magic_Wing_03_render", "layer_tint": Vector3(0.7, 0.7, 0.7),   # Virtue
		"layer_wave": [0.6, 1.0, 2.2]},
		3: {"layer": "Fifth_Magic_Wing_02_render", "layer_tint": Vector3(0.7, 0.7, 0.7), "layer_wave": [0.6, 1.0, 2.2]}},
	"12_414": {1: {"layer": "magicianwing4da_render", "layer_tint": Vector3(0.75, 0.75, 0.75),   # Elysium: glowing
		"layer_wave": [0.7, 1.0, 2.4]}},                                                       # cream feathers
	"12_418": {1: {"layer": "darklordwing4de_render", "layer_wave": [0.8, 1.3, 2.0]},   # Cloak of Dominator: blue
		2: {"layer": "darklordwing4dd_render", "layer_wave": [0.8, 1.3, 2.0]}},           # lightning on the cape
	"12_480": {0: {"layer": "season_wing_period_render", "layer_wave": [0.7, 1.2, 2.0]}},   # Authority: blue veins
	"12_415": {2: {"layer": "dknightwing4db_render", "layer_wave": [0.7, 1.2, 1.8]},   # Flame God: glowing veins
		"particles": [{"sprite": "Spark04_red", "tips": 8, "amount": 3, "life": 1.3, "size": [10.0, 20.0],
		"speed": 12.0, "rise": 40.0, "radius": 12.0, "color": Vector3(1.3, 0.7, 0.4)}]},   # Flame God: embers
	"12_416": {"particles": [{"sprite": "Spark05", "tips": 10, "amount": 3, "life": 1.8, "size": [8.0, 18.0],  # Celestial
		"speed": 10.0, "rise": 4.0, "radius": 20.0, "color": Vector3(0.85, 0.8, 1.3)},                     # Body: stars
		{"sprite": "Shiny02", "tips": 5, "amount": 1, "life": 1.2, "size": [20.0, 35.0], "speed": 0.0,
		"radius": 15.0, "color": Vector3(0.8, 0.8, 1.0), "fade_in": 0.5}]},
	# Wing of Illusion: client SHINY particles on bones 13 / 31, colour (0.8 + f, 0.8 + f, 0.3 + f) (ZzzCharacter.cpp)
	"12_38": {-2: {"add": Vector3.ONE},
		"particles": [{"sprite": "Shiny02", "bones": [13, 31], "amount": 8, "life": 0.8, "size": [20.0, 40.0],
		"speed": 20.0, "rise": -10.0, "radius": 20.0, "color": Vector3(0.85, 0.85, 0.35), "fade_in": 0.3}]},
	"12_417": {0: {"add": Vector3(0.55, 0.55, 0.55), "frames": Vector2i(4, 4), "count": 15, "fps": 12.0}},  # Annihilation:
	# pink flame cards behind the blades kept dim, the game shows crisp blades
	"12_264": {1: {"add": Vector3(0.7, 0.7, 0.7)},   # Wings of Magic: darkwings_R over the feathers, not blown out
		# the game shows a glowing red orb on each wing root (bones Bone22 / Bone24, leaf anchors off the wing chains)
		"sprites": [{"sprite": "flareRed", "bones": [8, 16], "scale": {"shape": "bounce", "from": 0.9, "to": 1.2,
			"seconds": 1.5707963}, "color": [1.0, 0.35, 0.25]}]},
	"12_182": {1: {"add": Vector3(1.25, 1.2, 1.25)},                    # Wings of Fantasy: blazing pink membranes
		2: {"add": Vector3(1.0, 0.45, 0.85), "wave": [0.6, 1.0, 2.5]},  # lightmarks: pink halo, not white
		"particles": [{"sprite": "Spark03_puple", "tips": 10, "amount": 3, "life": 2.0, "size": [12.0, 26.0],
			"speed": 14.0, "rise": 6.0, "radius": 25.0, "color": Vector3(1.3, 1.0, 1.4)}]},
}
const ACT_FLY := [34, 35]    # PLAYER_FLY, PLAYER_FLY_CROSSBOW: wings flap at PlaySpeed 1 (Storm 0.5), else 0.25

## +15 armour decorations (ZzzObject.cpp NextGradeObjectRender, each body piece at exactly +15): slot -> [class15
## model, player bone, AngleMatrix angle (deg), position] linked as bones[bone] * AngleMatrix(angle) + pos
## (ZzzCharacter.cpp RenderLinkObject). Models: data/items/class15.mub (_analysis/export_grade15.py).
const GRADE15_PARTS := {
	"helm": [["head", 20, Vector3(180, -90, 0), Vector3(28, 20, 0)]],
	"armor": [["bodyleft", 35, Vector3(0, -90, 0), Vector3(5, -20, 0)],
		["bodyright", 26, Vector3(0, -90, 0), Vector3(5, -20, 0)]],
	"pants": [["pantleft", 3, Vector3(0, 90, 180), Vector3(25, 5, -5)],
		["pantright", 10, Vector3(0, 90, 180), Vector3(25, 5, 5)]],
	"gloves": [["armleft", 36, Vector3(0, -90, 0), Vector3(30, 0, 20)],
		["armright", 27, Vector3(0, -90, 0), Vector3(30, 0, -20)]],
	"boots": [["bootleft", 4, Vector3(0, 90, 180), Vector3(20, 15, -10)],
		["bootright", 11, Vector3(0, 90, 180), Vector3(20, 15, 10)]],
}
static var _grade15_cache := {}   # data_dir -> {"mub": Mub, "parts": {name: mesh entry}, "rgb_mix": Texture2D}
## data/armour_looks.json (_analysis/export_armour_looks.py): per helm / armor / pants / gloves / boots item, how the
## client draws the meshes whose blend the .mub writer guessed wrong, and the "<texture>_render" glow passes of newer sets.
## "draw": {mesh: "opaque" | "mask" | "add" | "hide"}. The writer took every mostly-black texture after mesh 0 for an
## additive effect card, so dark cloth, leggings, skirts and skin were see-through (Lightning Elf pants: hollow legs);
## the client draws every body mesh normally except "hid*" textures (BITMAP_HIDE, not drawn). "layers": {mesh: layer}.
static var _armour_looks := {}

var catalog: Dictionary
var player: Mub             # MuMain reference animations: ids = PLAYER_* enum of the client source
var player_local: Mub        # installed client's player.bmd: ids 1000 + index (newer actions, other order)
var mu_root: Node3D          # MU space (Z up, units ~cm) -> Godot (Y up, metres)
var skel: Skeleton3D
var body_skin: Skin
var effects_enabled := true
var shine_color := Color(1, 1, 1)
var scene_light := Color(1, 1, 1)
var excellent := false       # excellent-option aura on equipped items

var equipped := {}           # slot -> item dict (or {} for none / class default body)
var levels := {}             # slot -> 0..15
var glow_override := {}      # slot -> Color
var _nodes := {}             # slot -> Array[Node]
## Capes the client hangs from a player bone through a fixed matrix instead of the back bone (ZzzCharacter.cpp
## IsLinkedCape -> LinkBone 19, PlaceLinkedPart Link branch: parent = bones[bone] * AngleMatrix(angle) + pos).
const LINKED_CAPES := {
	"12_40": {"bone": 19, "angle": Vector3(0, 90, 0), "pos": Vector3(-47, -7, 0)},   # Cape of Emperor
	"12_50": {"bone": 19, "angle": Vector3(0, 90, 0), "pos": Vector3(10, -15, 0)},   # Cape of Overrule
	# Newer Dark Lord cloaks (not in the client source) are modelled like Cape of Emperor: on the back bone they
	# hang in front of the chest, through its link they hang behind the shoulders.
	"12_184": {"bone": 19, "angle": Vector3(0, 90, 0), "pos": Vector3(-47, -7, 0)},  # Cloak of Authority
	"12_262": {"bone": 19, "angle": Vector3(0, 90, 0), "pos": Vector3(-47, -7, 0)},  # Cloak of Death
	"12_418": {"bone": 19, "angle": Vector3(0, 90, 0), "pos": Vector3(-47, -7, 0)},  # Cloak of Dominator
}
var _wing_skel: Skeleton3D
var _wing_particles := []    # CPUParticles3D of the equipped wing (WING_LOOKS "particles")
var _wing_joints := []       # WING_LOOKS "joints" of the equipped wing: [{"mesh": ImmediateMesh, "pairs": [[bone, bone]...]}]
var _wing_mub: Mub
var _weapon_anim := {}       # slot -> {"skel": Skeleton3D, "mub": Mub, "action": int, "speed": keys/tick, "t": keys}
var _wing_t := 0.0           # wing animation position, keys
var mount_id := ""
var _mount_def := {}
var _mount_skel: Skeleton3D
var _mount_mub: Mub
var _mount_t := 0.0
var ride_h := 0.0
var _items_by_id := {}
var shadow: MuShadow          # enable_shadow(true)

# animation state
var action_id := -1
var action_loop := true
var action_t := 0.0          # seconds since start
var action_kps := 6.25
var _prev_pos: PackedVector3Array
var _prev_rot: Array
var _fade := 0.0
var hover_offset := 0.0      # root lift applied to non-fly actions while wings are worn
var _lift := 0.0
var paused := false

var _base_shader: Shader = preload("res://shaders/mu_base.gdshader")
var _base_2s_shader: Shader = preload("res://shaders/mu_base_twosided.gdshader")
var _chrome_shader: Shader = preload("res://shaders/mu_chrome.gdshader")
var _add_shader: Shader = preload("res://shaders/mu_additive.gdshader")
var _sprite_shader: Shader = preload("res://shaders/mu_sprite.gdshader")
var _sprite_sub_shader: Shader = preload("res://shaders/mu_sprite_sub.gdshader")
var _particle_shader: Shader = preload("res://shaders/mu_particle.gdshader")
var _joint_shader: Shader = preload("res://shaders/mu_joint.gdshader")
var _fx_nodes := []          # +level effects of the whole character (+15 decorations, weapon / full-set sprites)
var _weapon_blur: MuWeaponBlur   # attack swing trails (CreateWeaponBlur), created with the first hand item
var _tex_chrome: Texture2D = preload("res://textures/chrome01.png")
var _tex_chrome2: Texture2D = preload("res://textures/chrome02.png")
var _tex_shiny: Texture2D = preload("res://textures/shiny01.png")
var _sprite_tex := {}
var _quad := QuadMesh.new()
var _building := false       # setup() equips the first set: the +level effects are built once at its end


## first: slot -> item id worn from the start instead of the class default ("" = none; unknown ids are skipped), lvls:
## slot -> level, so a saved set is built once (no default parts first, no material / +level rebuild per change).
## A catalog set before is used as it is (parsed elsewhere). budget_ms > 0: a coroutine (await it) that goes on in
## the next frame once a frame has taken that long, between two items.
func setup(first := {}, lvls := {}, budget_ms := 0.0) -> void:
	var t0 := Time.get_ticks_usec()
	if catalog.is_empty():
		catalog = JSON.parse_string(FileAccess.get_file_as_string(catalog_file))
	for slot in catalog["slots"]:
		for it in catalog["slots"][slot]:
			_items_by_id[it["id"]] = it
	# One level-glow colour per armour set: an estimated colour (from each piece's own texture) follows the armour's,
	# so a helm textured mostly in bronze does not glow orange on a purple set (Silver Heart, Manticore...).
	var set_glow := {}
	for it in catalog["slots"].get("armor", []):
		set_glow[int(it["index"])] = it.get("glow")
	for slot in BODY_SLOTS:
		for it in catalog["slots"].get(slot, []):
			if it.get("glow_src", "") == "estimated" and set_glow.get(int(it["index"])) != null:
				it["glow"] = set_glow[int(it["index"])]
	player = Mub.open(data_dir + "player.mub")
	if FileAccess.file_exists(data_dir + "player_local.mub"):
		player_local = Mub.open(data_dir + "player_local.mub")
	mu_root = Node3D.new()
	mu_root.name = "MU"
	mu_root.transform = Transform3D(Basis(Vector3.RIGHT, -PI / 2).scaled(Vector3.ONE * 0.01), Vector3.ZERO)
	add_child(mu_root)
	skel = player.build_skeleton(int(stance()["ground"]))
	skel.name = "Skeleton"
	mu_root.add_child(skel)
	body_skin = Skin.new()
	for b in skel.get_bone_count():
		body_skin.add_bind(b, Transform3D.IDENTITY)
	var fly := act(int(stance()["fly"]))
	var gnd := act(int(stance()["ground"]))
	if not fly.is_empty() and not gnd.is_empty():
		hover_offset = _mean_root_z(fly) - _mean_root_z(gnd)
	for s in SLOTS:
		levels[s] = clampi(int(lvls.get(s, 15)), 0, 15)
	var d: Dictionary = catalog["default"]
	_building = true
	for s in SLOTS:
		if budget_ms > 0.0 and Time.get_ticks_usec() - t0 > budget_ms * 1000.0 and is_inside_tree():
			await get_tree().process_frame
			t0 = Time.get_ticks_usec()
		if first.has(s) and (String(first[s]) == "" or not item(String(first[s])).is_empty()):
			equip(s, String(first[s]))
		else:
			equip(s, d.get(s) if d.get(s) != null else "")
	_building = false
	_refresh_level_fx()
	play_idle()


## Idle actions for the current weapons. catalog.stance = {"default": {ground, fly},
## "by_group": {"<item group>": {ground, fly}}, "by_item": {"<g>_<i>": {...}}} (right hand first, then left).
func stance() -> Dictionary:
	if mounted():
		var ms := mount_stance()
		if not ms.is_empty():
			return {"ground": ms["ground"], "fly": ms["fly"]}
	var st: Dictionary = catalog.get("stance", {})
	var d: Dictionary = st.get("default", {"ground": 10, "fly": 20})
	for slot in ["right", "left"]:
		var it: Dictionary = equipped.get(slot, {})
		if it.is_empty():
			continue
		if st.get("by_item", {}).has(it["id"]):
			return st["by_item"][it["id"]]
		if st.get("by_group", {}).has(str(int(it["group"]))):
			return st["by_group"][str(int(it["group"]))]
	return d


## Animation data for an action id (>= 1000 -> installed client's player.bmd).
func act(id: int) -> Dictionary:
	if id >= 1000:
		return player_local.action(id - 1000) if player_local else {}
	return player.action(id)


func has_act(id: int) -> bool:
	if id >= 1000:
		return player_local != null and player_local.has_action(id - 1000)
	return player.has_action(id)


func _mean_root_z(a: Dictionary) -> float:
	var nb := player.bone_count()
	var z := 0.0
	for k in a["keys"]:
		z += a["pos"][k * nb].z
	return z / max(1, a["keys"])


func item(id: String) -> Dictionary:
	return _items_by_id.get(id, {})


func has_wing() -> bool:
	return not equipped.get("wing", {}).is_empty()


# ------------------------------------------------------------------ mounts
func mounted() -> bool:
	return mount_id != ""


func mount_stance() -> Dictionary:
	if not mounted():
		return {}
	var st: Dictionary = _mount_def.get("stance", {})
	var weapon: bool = not equipped.get("right", {}).is_empty() or not equipped.get("left", {}).is_empty()
	return {
		"ground": int(st.get("ground_weapon" if weapon else "ground", 13)),
		"fly": int(st.get("fly", st.get("ground", 13))),
		"run": int(st.get("run_weapon" if weapon else "run", st.get("ground", 13))),
	}


## Equip/clear the rideable mount. `def` is an entry of data/mounts.json.
func equip_mount(id: String, def: Dictionary) -> void:
	for n in _nodes.get("mount", []):
		n.queue_free()
	_nodes["mount"] = []
	_mount_skel = null
	_mount_mub = null
	_mount_def = {}
	mount_id = ""
	ride_h = 0.0
	if skel != null:
		skel.position = Vector3.ZERO
	if id == "" or def.is_empty():
		play_idle()
		return
	var m := Mub.open(data_dir + "mounts/" + String(def.get("file", "")))
	if m == null:
		return
	_mount_def = def
	mount_id = id
	ride_h = float(def.get("ride_h", 0.0))
	var root := Node3D.new()
	root.name = "Mount"
	var sc := float(def.get("scale", 1.0))
	var yaw := deg_to_rad(float(def.get("yaw", 0.0)))
	var off: Array = def.get("offset", [0, 0, 0])
	root.transform = Transform3D(Basis(Vector3(0, 0, 1), yaw).scaled(Vector3.ONE * sc),
		Vector3(float(off[0]), float(off[1]), float(off[2])))
	mu_root.add_child(root)
	_nodes["mount"].append(root)
	_mount_mub = m
	_mount_skel = m.build_skeleton(int(def.get("anim_idle", 0)))
	root.add_child(_mount_skel)
	var mskin := Skin.new()
	for b in _mount_skel.get_bone_count():
		mskin.add_bind(b, Transform3D.IDENTITY)
	for e in m.build_meshes(true):
		var mi := _mesh_instance(e, "mount", false)
		mi.skin = mskin
		_mount_skel.add_child(mi)
		mi.skeleton = NodePath("..")
	# The rider sits on the saddle; the mount stays on the ground.
	skel.position = Vector3(0, 0, ride_h)
	play_idle()


## Player action for walking while mounted (the client uses PLAYER_RUN_RIDE* / FENRIR_RUN).
func walk_action(base: int) -> int:
	if not mounted():
		return base
	return int(mount_stance().get("run", base))


## Player action for attacks/skills while mounted.
func attack_action(base: int) -> int:
	if not mounted():
		return base
	return int(_mount_def.get("attack", base))


func _anim_mount(delta: float) -> void:
	if _mount_skel == null or _mount_mub == null:
		return
	var acts: Dictionary = _mount_mub.js.get("actions", {})
	if acts.is_empty():
		return
	var moving := action_id in [15, 16, 25, 26, 36, 37, 79, 110, 126]
	var want := int(_mount_def.get("anim_move", 0)) if moving else int(_mount_def.get("anim_idle", 0))
	if not _mount_mub.has_action(want):
		want = int(acts.keys()[0])
	var a := _mount_mub.action(want)
	var nk: int = a["keys"]
	_mount_t += delta
	var f: float = fmod(_mount_t * 0.3 * KEYS_PER_TICK_FPS, float(nk))
	var k0 := int(f) % nk
	var k1 := (k0 + 1) % nk
	var t: float = f - floor(f)
	var nb := _mount_skel.get_bone_count()
	for b in nb:
		_mount_skel.set_bone_pose_position(b, a["pos"][k0 * nb + b].lerp(a["pos"][k1 * nb + b], t))
		_mount_skel.set_bone_pose_rotation(b, (a["rot"][k0 * nb + b] as Quaternion).slerp(a["rot"][k1 * nb + b], t))


# ------------------------------------------------------------------ equipment
func equip(slot: String, id: String) -> void:
	for n in _nodes.get(slot, []):
		n.queue_free()
	_nodes[slot] = []
	_weapon_anim.erase(slot)
	if slot == "wing":
		_wing_skel = null
		_wing_mub = null
		_wing_particles.clear()
		_wing_joints.clear()
	var it := item(id)
	equipped[slot] = it
	var file := ""
	if not it.is_empty():
		file = "items/%s.mub" % it["id"]
	elif slot in BODY_SLOTS and catalog["body_default"].has(slot):
		file = "items/%s.mub" % catalog["body_default"][slot]
	if file == "":
		return
	var m := Mub.open(data_dir + file)
	if m == null:
		return
	if slot in BODY_SLOTS:
		var parts := [[m, not it.is_empty()]]
		if String(it.get("id", "")) in SKIN_UNDER and catalog["body_default"].has(slot):
			var under := Mub.open(data_dir + "items/%s.mub" % catalog["body_default"][slot])
			if under != null:
				parts.append([under, false])
		for p in parts:
			var al: Dictionary = armour_look(String(it.get("id", ""))) if p[1] else {}
			for e in (p[0] as Mub).build_meshes(true):
				var k := str(e["index"])
				var draw := String(al.get("draw", {}).get(k, e["blend"]))
				if draw == "hide":
					continue
				e["blend"] = draw
				if al.get("layers", {}).has(k):
					var l: Dictionary = al["layers"][k]
					var tn: Array = l.get("tint", [1, 1, 1])
					e["layer_look"] = {"layer": String(l["tex"]), "layer_tint": Vector3(tn[0], tn[1], tn[2]),
							"layer_wave": l.get("wave", [0.7, 1.0, 2.0])}
				var mi := _mesh_instance(e, slot, p[1])
				mi.skin = body_skin
				skel.add_child(mi)
				mi.skeleton = NodePath("..")
				_nodes[slot].append(mi)
	elif slot == "wing":
		var link: Dictionary = LINKED_CAPES.get(String(it.get("id", "")), {})
		var att := BoneAttachment3D.new()
		att.bone_name = skel.get_bone_name(int(link.get("bone", catalog["bones"]["back"])))
		skel.add_child(att)
		_nodes[slot].append(att)
		var holder: Node3D = att
		if not link.is_empty():
			holder = Node3D.new()
			holder.transform = _link_transform(link["angle"], link["pos"])
			att.add_child(holder)
		_wing_mub = m
		_wing_skel = m.build_skeleton(0)
		holder.add_child(_wing_skel)
		var wskin := Skin.new()
		for b in _wing_skel.get_bone_count():
			wskin.add_bind(b, Transform3D.IDENTITY)
		for e in m.build_meshes(true):
			var mi := _mesh_instance(e, slot, false)
			mi.skin = wskin
			_wing_skel.add_child(mi)
			mi.skeleton = NodePath("..")
		_build_sprites(it)
		_build_wing_particles(it)
		_build_wing_joints(it)
	else:
		var att := BoneAttachment3D.new()
		att.bone_name = skel.get_bone_name(int(catalog["bones"][slot]))
		skel.add_child(att)
		_nodes[slot].append(att)
		var hold := Node3D.new()   # identity in the hand, the client's back link matrix on the back (_place_weapon)
		hold.name = "Hold"
		att.add_child(hold)
		# weapons with their own animation (weapon_looks.json "anim": orbiting parts of the newer scepters / staffs,
		# idle action of the newer bows, the client's animated swords / maces): skinned to their own skeleton, whose
		# rest is action 0 frame 0 (the pose the vertices are baked in), so the binds are the inverse rest poses
		var wa: Dictionary = MuWeaponFx.look(String(it.get("id", ""))).get("anim", {})
		var wskel: Skeleton3D = null
		if not wa.is_empty() and m.bone_count() > 0 and m.has_action(int(wa["action"])):
			wskel = m.build_skeleton(0)
			hold.add_child(wskel)
			var wskin := Skin.new()
			for b in wskel.get_bone_count():
				wskin.add_bind(b, wskel.get_bone_global_rest(b).affine_inverse())
			for e in m.build_meshes(true):
				var mi := _mesh_instance(e, slot, true)
				mi.skin = wskin
				wskel.add_child(mi)
				mi.skeleton = NodePath("..")
			_weapon_anim[slot] = {"skel": wskel, "mub": m, "action": int(wa["action"]), "speed": float(wa["speed"]), "t": 0.0}
		else:
			for e in m.build_meshes(false):
				hold.add_child(_mesh_instance(e, slot, true))
		if MuWeaponFx.has_fx(String(it.get("id", ""))):   # client RenderLinkObject flares / particles / joints
			var wfx := MuWeaponFx.create(self, slot, String(it["id"]))
			wfx.wskel = wskel
			add_child(wfx)
			_nodes[slot].append(wfx)
		if weapons_on_back:
			_place_weapon(slot)
		if _weapon_blur == null:
			_weapon_blur = MuWeaponBlur.new()
			_weapon_blur.ch = self
			add_child(_weapon_blur)
	if player != null and (action_id < 0 or action_loop):
		play_idle()
	if not _building:
		_refresh_level_fx()
	if shadow != null:
		shadow.refresh()


## Link matrix of the client (RenderLinkObject): AngleMatrix(angle) (degrees, M = Rz(a.z) * Ry(a.y) * Rx(a.x)) + pos.
static func _link_transform(a: Vector3, pos: Vector3) -> Transform3D:
	var basis := Basis(Vector3(0, 0, 1), deg_to_rad(a.z)) * Basis(Vector3(0, 1, 0), deg_to_rad(a.y)) \
		* Basis(Vector3(1, 0, 0), deg_to_rad(a.x))
	return Transform3D(basis, pos)


# ------------------------------------------------------------------ weapons on the back
## The client carries the hand weapons on the back (ZzzCharacter.cpp RenderCharacterBackItem): in a safe zone, and
## anywhere during the chat gestures PLAYER_GREETING1..PLAYER_SALUTE1 (newer sources also PLAYER_POINT_DANCE). Each
## weapon hangs from the back bone 47 through RenderLinkObject's Link matrix (back_transform); its own animation stops
## at action 0 frame 0 (t_Part), its effects follow it. Switched by set_weapons_on_back (the showcase's emotes).
var weapons_on_back := false


func set_weapons_on_back(on: bool) -> void:
	if on == weapons_on_back:
		return
	weapons_on_back = on
	for slot in ["right", "left"]:
		_place_weapon(slot)


## Moves the hand item of `slot` to its hand bone or to the back (weapons_on_back), with its effects.
func _place_weapon(slot: String) -> void:
	var it: Dictionary = equipped.get(slot, {})
	var back := weapons_on_back and not it.is_empty()
	var bone := int(catalog["bones"]["back"] if back else catalog["bones"][slot])
	var xf := back_transform(it, slot == "right") if back else Transform3D.IDENTITY
	for n in _nodes.get(slot, []):
		if n is BoneAttachment3D:
			(n as BoneAttachment3D).bone_name = skel.get_bone_name(bone)
			var hold := n.get_node_or_null("Hold") as Node3D
			if hold != null:
				hold.transform = xf
		elif n is MuWeaponFx:
			(n as MuWeaponFx).link_bone = bone
			(n as MuWeaponFx).link_xf = xf
	if back and _weapon_anim.has(slot) and is_instance_valid(_weapon_anim[slot]["skel"]):
		(_weapon_anim[slot]["skel"] as Skeleton3D).reset_bone_poses()   # t_Part: action 0 frame 0 = the rest


## RenderLinkObject's Link matrix of hand item `it` on the back bone (right = Weapon[0], the right hand): per weapon
## type an AngleMatrix + offset; a left-hand item that is no shield (nor Arrow Viper Bow BOW+20, nor Dark Stinger
## BOW+23, which the client draws through its own call with the default bRightHandItem = true) is turned on by
## (145, 0, 275) + (0, 10, -30) through R_ConcatTransforms(Matrix, mNewRot, Matrix), whose output aliases its first
## input: every row is computed from its own entries already overwritten (the client's sheared cross; checked by
## posing the client BMDs, scratchpad back.py).
static func back_transform(it: Dictionary, right: bool) -> Transform3D:
	var g := int(it.get("group", -1))
	var i := int(it.get("index", -1))
	var m: Transform3D
	if g == 4 and ((i >= 8 and i < 15) or i == 16 or i == 18 or i == 19):   # crossbows
		m = _link_transform(Vector3(0, 20, 180), Vector3(-10, 8, 40))
	elif g == 4 and i == 20:
		m = _link_transform(Vector3(-60, 0, -80), Vector3(-5, 20, 0))
	elif g == 4 and i == 23:
		m = _link_transform(Vector3(-60, 0, -80), Vector3(-5, 20, -5))
	elif g == 4 and i == 24:
		m = _link_transform(Vector3(90, 0, -80), Vector3(10, 20, -5))
	elif g == 4:
		m = _link_transform(Vector3(70, 0, 90), Vector3(-10, 5, 10))
	elif g == 5 and i == 9:
		m = _link_transform(Vector3(110, 180, 90), Vector3(-10, 5, -10))
	elif g == 5 and i == 8:
		m = _link_transform(Vector3(70, 0, 90), Vector3(-10, 5, 10))
	elif g == 6 and i == 16:
		m = _link_transform(Vector3(30, 0, 90), Vector3(-20, 0, -20))
	elif g == 6 and (i == 14 or i == 15):
		m = _link_transform(Vector3(50, 0, 90), Vector3(-28, 0, -25))
	elif g == 6 and i == 6:
		m = _link_transform(Vector3(30, 0, 90), Vector3(-15, 0, -25))
	elif g == 6:
		m = _link_transform(Vector3(70, 0, 90), Vector3(-10, 0, 0))
	else:
		m = _link_transform(Vector3(70, 0, 90), Vector3(-20, 5, 40))
	if right or g == 6 or (g == 4 and (i == 20 or i == 23)):   # Dark Stinger: drawn with bRightHandItem's default
		return m
	var n := _link_transform(Vector3(145, 0, 275), Vector3(0, 10, -30))
	var a := [[], [], []]   # rows of m, 3x4
	for r in 3:
		a[r] = [m.basis.x[r], m.basis.y[r], m.basis.z[r], m.origin[r]]
	var b := [n.basis.x, n.basis.y, n.basis.z, n.origin]   # columns of n
	for r in 3:
		for c in 4:
			var v: float = a[r][0] * b[c][0] + a[r][1] * b[c][1] + a[r][2] * b[c][2]
			a[r][c] = v + (a[r][3] if c == 3 else 0.0)
	return Transform3D(Vector3(a[0][0], a[1][0], a[2][0]), Vector3(a[0][1], a[1][1], a[2][1]),
		Vector3(a[0][2], a[1][2], a[2][2]), Vector3(a[0][3], a[1][3], a[2][3]))


## Meshes (with this slot's level materials) of the equipped item, for effects that draw a copy of the
## weapon (Twisting Slash, Rageful Blow...). -> Array of MeshInstance3D (unparented, MU units).
func item_copy(slot: String) -> Array:
	var it: Dictionary = equipped.get(slot, {})
	var out := []
	if it.is_empty():
		return out
	var m := Mub.open(data_dir + "items/%s.mub" % it["id"])
	if m == null:
		return out
	for e in m.build_meshes(false):
		out.append(_mesh_instance(e, slot, true))
	return out


func set_level(slot: String, lvl: int) -> void:
	levels[slot] = clampi(lvl, 0, 15)
	refresh_materials(slot)
	_refresh_level_fx()


func set_effects(on: bool) -> void:
	effects_enabled = on
	for s in SLOTS:
		refresh_materials(s)
	_refresh_level_fx()


func refresh_materials(slot: String) -> void:
	for n in _nodes.get(slot, []):
		if n is MuWeaponFx:
			n.visible = effects_enabled
		for mi in _meshes_under(n):
			if mi.has_meta("mu_entry"):
				mi.material_override = _material(mi.get_meta("mu_entry"), slot, mi.get_meta("mu_level_ok"))
			elif mi.has_meta("mu_sprite"):
				mi.visible = effects_enabled
	if slot == "wing":
		for p in _wing_particles:
			if is_instance_valid(p):
				p.visible = effects_enabled
				p.emitting = effects_enabled


func _meshes_under(n: Node) -> Array:
	var out := []
	if n is MeshInstance3D:
		out.append(n)
	for c in n.get_children():
		out += _meshes_under(c)
	return out


func _mesh_instance(e: Dictionary, slot: String, level_ok: bool) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = e["mesh"]
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 400.0
	var it: Dictionary = equipped.get(slot, {})
	var ok: bool = level_ok and not bool(it.get("no_level", false))
	mi.set_meta("mu_entry", e)
	mi.set_meta("mu_level_ok", ok)
	mi.material_override = _material(e, slot, ok)
	if int(_look(slot).get("hide", -1)) == int(e.get("index", -1)) \
			or String(e.get("texname", "")).to_lower().get_basename() in HIDDEN_TEXTURES:
		mi.visible = false
	return mi


func _look(slot: String) -> Dictionary:
	return ITEM_LOOKS.get(String(equipped.get(slot, {}).get("id", "")), {})


## The item's BlendMesh look: additive, unlit, its strength and UV jitter as the client animates them.
func _look_material(tex: Texture2D, look: Dictionary) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = _add_shader
	m.set_shader_parameter("tex", tex)
	m.set_shader_parameter("glow", 1.0)
	var st = look.get("strength", 1.0)
	if st is Array and effects_enabled:
		m.set_shader_parameter("glow_wave", Vector3(float(st[0]), float(st[1]), float(st[2])))
	elif st is Dictionary and effects_enabled:
		m.set_shader_parameter("glow_random", Vector2(float(st["random"][0]), float(st["random"][1])))
	elif st is Array:
		m.set_shader_parameter("glow", float(st[1]))
	if effects_enabled:
		m.set_shader_parameter("uv_random", look.get("uv_random", Vector2.ZERO))
	return m


func glow_color(slot: String) -> Color:
	if glow_override.has(slot):
		return glow_override[slot]
	var it: Dictionary = equipped.get(slot, {})
	var g: Array = it.get("glow", [1, 0.5, 0])
	return Color(g[0], g[1], g[2])


func _material(e: Dictionary, slot: String, level_ok: bool) -> Material:
	var tex: Texture2D = e["tex"]
	var wl := _wing_look(e) if slot == "wing" else {}
	if slot in ["right", "left"]:   # newer weapons: "<texture>_render" bright pass / glowing gems (weapon_looks.json)
		wl = MuWeaponFx.layer_look(String(equipped.get(slot, {}).get("id", "")), int(e.get("index", -1)))
	if e.has("layer_look"):   # armour "_render" pass (armour_looks.json)
		wl = e["layer_look"]
	if wl.has("add"):
		return _wing_add_material(tex, wl)
	var look := _look(slot)
	if look.has("glow") and (int(look["glow"]) == -2 or int(look["glow"]) == int(e.get("index", -1))):
		return _look_material(tex, look)
	var wp := {}
	if effects_enabled and slot in ["right", "left"]:
		wp = MuWeaponFx.mesh_look(String(equipped.get(slot, {}).get("id", "")), int(e.get("index", -1)))
	if e["blend"] == "add" or String(e["texname"]).to_lower().get_basename() in FORCE_ADDITIVE or wp.has("add"):
		var m := ShaderMaterial.new()
		m.shader = _add_shader
		m.set_shader_parameter("tex", tex)
		var key := String(e["texname"]).to_lower().get_basename()
		var r: Dictionary = ADDITIVE_RULES.get(key, {})
		var fr = e.get("frames")
		if fr != null and effects_enabled:
			m.set_shader_parameter("frames", Vector2i(int(fr[0]), int(fr[1])))
			m.set_shader_parameter("frame_count", int(e.get("frame_count", 0)))
			m.set_shader_parameter("frame_fps", float(e.get("fps", 12.0)))
		elif r.has("frames") and effects_enabled:
			m.set_shader_parameter("frames", r["frames"])
			m.set_shader_parameter("frame_count", int(r.get("count", 0)))
			m.set_shader_parameter("frame_fps", r["fps"])
		var scroll := Vector2(0.0, -0.5) if "mono2line" in key else Vector2.ZERO
		if r.has("scroll"):
			scroll = r["scroll"]
		var msc = e.get("scroll")
		if msc is Array and msc.size() >= 2:
			scroll = Vector2(float(msc[0]), float(msc[1]))
		if fr != null or r.has("frames"):
			scroll = Vector2.ZERO   # a sprite sheet steps through its cells; scrolling would slide across them
		m.set_shader_parameter("scroll_speed", scroll)
		m.set_shader_parameter("use_alpha", bool(r.get("alpha", false)))
		m.set_shader_parameter("glow", 1.0 if effects_enabled else 0.0)
		if wp.has("add"):
			MuWeaponFx.apply_add(m, wp["add"], self, tex)
		var lm: Material = m
		for pm in MuWeaponFx.pass_materials(self, e, wp, _add_shader, _chrome_shader, [_tex_chrome, _tex_chrome2, _tex_shiny]):
			lm.next_pass = pm
			lm = pm
		return m
	var base := ShaderMaterial.new()
	# Client RenderMesh: an RGBA texture (Components == 4, every .tga) is drawn alpha-tested and two-sided even when
	# fully opaque, so thin sheets like the membranes of Wings of Conqueror (ChaWing.tga) show from the front too.
	var two_sided: bool = e["blend"] == "mask" or String(e["texname"]).to_lower().ends_with(".tga")
	base.shader = _base_2s_shader if two_sided else _base_shader
	base.set_shader_parameter("albedo_tex", tex)
	base.set_shader_parameter("alpha_mask", e["blend"] == "mask")
	var light := Vector3(scene_light.r, scene_light.g, scene_light.b)
	var lvl: int = levels.get(slot, 0) if (level_ok and effects_enabled) else 0
	var gc := glow_color(slot)
	var glow := Vector3(gc.r, gc.g, gc.b)
	var passes := []
	var body := light
	if lvl >= 7:
		body = light * (0.8 if lvl < 9 else 0.9)
		var shine := Vector3(shine_color.r, shine_color.g, shine_color.b) * body
		var sc := shine_class(slot)
		if sc == 3:
			shine = Vector3(shine_color.r, shine_color.g, shine_color.b)
		elif sc > 0:
			shine *= SHINE_TINTS[sc]
		if lvl >= 13:
			passes = [[CHROME4, shine], [METAL, glow], [CHROME, glow]]
		elif lvl >= 11:
			passes = [[CHROME2, shine], [METAL, glow], [CHROME, glow]]
		elif lvl >= 9:
			passes = [[CHROME, glow], [METAL, glow]]
		else:
			passes = [[CHROME, glow]]
	elif lvl >= 5:   # ZzzObject.cpp:10213: Light x (0.5, 0.7, 1) x g_Luminosity (pulsing 0.45..0.75)
		body = light * Vector3(0.5, 0.7, 1.0)
	elif lvl >= 3:   # ZzzObject.cpp:10206: Light x (1, 0.6, 0.6) x g_Luminosity
		body = light * Vector3(1.0, 0.6, 0.6)
	if wl.has("body"):
		body = light * (wl["body"] as Vector3)
	base.set_shader_parameter("body_light", body)
	base.set_shader_parameter("level_pulse", lvl >= 3 and lvl < 7)
	var last: Material = base
	for p in passes:
		var c := ShaderMaterial.new()
		c.shader = _chrome_shader
		c.set_shader_parameter("mode", p[0])
		c.set_shader_parameter("color", p[1])
		c.set_shader_parameter("chrome_tex", _tex_chrome)
		c.set_shader_parameter("chrome2_tex", _tex_chrome2)
		c.set_shader_parameter("shiny_tex", _tex_shiny)
		if e["blend"] == "mask":
			c.set_shader_parameter("use_mask", true)
			c.set_shader_parameter("mask_tex", tex)
		c.render_priority = 1
		last.next_pass = c
		last = c
	var ltex: Texture2D = null
	if effects_enabled and wl.has("layer"):
		ltex = tex if wl["layer"] == "self" else sprite_texture(wl["layer"])
	if ltex != null:
		var ly := ShaderMaterial.new()
		ly.shader = _add_shader
		ly.set_shader_parameter("tex", ltex)
		if wl["layer"] == "self":
			ly.set_shader_parameter("use_alpha", e["blend"] == "mask")
		elif e["blend"] == "mask":   # a "_render" texture over an alpha-tested mesh: only where the mesh is
			ly.set_shader_parameter("use_mask", true)
			ly.set_shader_parameter("mask_tex", tex)
		ly.set_shader_parameter("tint", wl.get("layer_tint", Vector3.ONE))
		if wl.has("layer_wave"):
			var lw: Array = wl["layer_wave"]
			ly.set_shader_parameter("glow_wave", Vector3(lw[0], lw[1], lw[2]))
		else:
			var lb: Array = wl.get("layer_bounce", [1.0, 1.0, 1.0])
			ly.set_shader_parameter("glow_bounce", Vector3(lb[0], lb[1], lb[2]))
		ly.render_priority = 1
		last.next_pass = ly
		last = ly
	if effects_enabled and wl.has("chrome") and sprite_texture(wl["chrome"]) != null:
		var ch := ShaderMaterial.new()
		ch.shader = _chrome_shader
		ch.set_shader_parameter("mode", CHROME)
		ch.set_shader_parameter("color", wl.get("chrome_color", Vector3.ONE))
		ch.set_shader_parameter("chrome_tex", sprite_texture(wl["chrome"]))
		ch.set_shader_parameter("use_mask", true)
		ch.set_shader_parameter("mask_tex", tex)
		ch.set_shader_parameter("mask_invert", true)
		ch.render_priority = 1
		last.next_pass = ch
		last = ch
	for pm in MuWeaponFx.pass_materials(self, e, wp, _add_shader, _chrome_shader, [_tex_chrome, _tex_chrome2, _tex_shiny]):
		last.next_pass = pm
		last = pm
	if excellent and effects_enabled and not slot in ["wing", "mount"] \
			and not equipped.get(slot, {}).is_empty():
		# Excellent option (ExtOption): redraw the item's texture brighter, its light pulsing
		# orange (1, 0.3, 0) to blue (0, 0.3, 1) over ~3.1 s (ZzzObject.cpp RenderExcellentGlow).
		var ex := ShaderMaterial.new()
		ex.shader = _add_shader
		ex.set_shader_parameter("tex", tex)
		ex.set_shader_parameter("glow", 1.0)
		ex.set_shader_parameter("tint", Vector3(1.0, 0.3, 0.0))
		ex.set_shader_parameter("tint_b", Vector3(0.0, 0.3, 1.0))
		ex.set_shader_parameter("tint_pulse_hz", 0.318)
		ex.set_shader_parameter("use_alpha", e["blend"] == "mask")
		ex.render_priority = 1
		last.next_pass = ex
	return base


## WING_LOOKS entry of a mesh of the equipped wing ({} = normal passes).
func _wing_look(e: Dictionary) -> Dictionary:
	var looks: Dictionary = WING_LOOKS.get(String(equipped.get("wing", {}).get("id", "")), {})
	var l: Dictionary = looks.get(int(e.get("index", -1)), looks.get(-2, {}))
	if l.is_empty() and String(e.get("texname", "")).get_basename().ends_with("_R"):
		l = {"add": Vector3.ONE}   # "_R" textures are the wings' BlendMesh (NEWW_R, NDW_R, elfwing3d_R...)
	return l


func _wing_add_material(tex: Texture2D, wl: Dictionary) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = _add_shader
	m.set_shader_parameter("tex", tex)
	m.set_shader_parameter("tint", wl["add"])
	if not effects_enabled:   # still: the brightest point of its wave
		var st: Array = wl.get("wave", wl.get("bounce", [1.0, 1.0, 1.0]))
		m.set_shader_parameter("glow", maxf(float(st[0]), float(st[1])))
		return m
	if wl.has("wave"):
		var w: Array = wl["wave"]
		m.set_shader_parameter("glow_wave", Vector3(w[0], w[1], w[2]))
	if wl.has("bounce"):
		var b: Array = wl["bounce"]
		m.set_shader_parameter("glow_bounce", Vector3(b[0], b[1], b[2]))
	if wl.has("frames"):
		m.set_shader_parameter("frames", wl["frames"])
		m.set_shader_parameter("frame_count", int(wl.get("count", 0)))
		m.set_shader_parameter("frame_fps", float(wl.get("fps", 12.0)))
	return m


## Excellent option: the glow is a pass of _material(); changing the option rebuilds the materials.
func _refresh_excellent() -> void:
	for s in SLOTS:
		refresh_materials(s)


## PartObjectColor2 colour class of the equipped item (see SHINE_ARMOR): 0 white, 1 orange, 2 blue, 3 full white.
func shine_class(slot: String) -> int:
	var it: Dictionary = equipped.get(slot, {})
	if it.is_empty():
		return 0
	var id := String(it["id"])
	if SHINE_ITEMS.has(id):
		return SHINE_ITEMS[id]
	var g := int(it.get("group", -1))
	if g >= 7 and g <= 11:
		return SHINE_ARMOR.get(int(id.get_slice("_", 1)), 0)
	return 0


# ------------------------------------------------------------------ ground shadow (MuShadow)
## Client planar shadow of body, weapons and wings. opts: see MuShadow.attach (alpha, axis_deg, ground_y).
func enable_shadow(on: bool, opts := {}) -> MuShadow:
	if on and shadow == null:
		shadow = MuShadow.attach(self, mu_root, opts)
	elif shadow != null:
		shadow.enabled = on
	return shadow


# ------------------------------------------------------------------ wing sprites (Effects.json "onBones")
## data/armour_looks.json entry of a body item ({} = every mesh as the .mub says).
static func armour_look(item_id: String) -> Dictionary:
	if _armour_looks.is_empty():
		var txt := FileAccess.get_file_as_string(DATA + "armour_looks.json")
		var js = JSON.parse_string(txt) if txt != "" else null
		_armour_looks = js if js is Dictionary else {}
		_armour_looks["_"] = {}
	return _armour_looks.get(item_id, {})


func sprite_texture(name: String) -> Texture2D:
	if _sprite_tex.has(name):
		return _sprite_tex[name]
	var rel: String = catalog.get("sprite_files", {}).get(name, "")
	var tex: Texture2D = null
	if rel != "":
		# Exported builds (exe / APK) only carry the imported texture (lossless, no mipmaps): reading the .jpg bytes
		# there returns nothing and every wing sprite / layer / particle would be missing. Raw bytes are the fallback
		# for files that have not been imported yet.
		if ResourceLoader.exists(data_dir + rel):
			tex = load(data_dir + rel) as Texture2D
		else:
			var img := Image.new()
			if img.load_jpg_from_buffer(FileAccess.get_file_as_bytes(data_dir + rel)) == OK:
				tex = ImageTexture.create_from_image(img)
	_sprite_tex[name] = tex
	return tex


const SHAPES := {"bounce": 0, "wave": 1, "random": 2}


## number or {"shape": "bounce"|"wave", "from", "to", "seconds"} -> [from, to, seconds, shape id]
func _range(v) -> Array:
	if v is Dictionary:
		return [float(v["from"]), float(v["to"]), float(v.get("seconds", 1.0)), int(SHAPES.get(String(v.get("shape", "bounce")), 0))]
	return [float(v), float(v), 1.0, 0]


## Material of a CreateSprite quad. p: scale = [from, to, seconds, shape] (or a number), color_from, color_to,
## color_shape, seconds, rotation (deg), rotation_speed (deg/s), sub (subtractive, SubType 1).
func _sprite_material(tex: Texture2D, p: Dictionary) -> ShaderMaterial:
	var sc: Array = p["scale"] if p.get("scale") is Array else [float(p.get("scale", 1.0)), float(p.get("scale", 1.0)), 1.0, 0]
	var mat := ShaderMaterial.new()
	mat.shader = _sprite_sub_shader if p.get("sub", false) else _sprite_shader
	mat.render_priority = 2
	mat.set_shader_parameter("tex", tex)
	mat.set_shader_parameter("scale_range", Vector2(sc[0], sc[1]))
	mat.set_shader_parameter("scale_seconds", float(sc[2]))
	mat.set_shader_parameter("scale_shape", int(sc[3]))
	var c0: Vector3 = p.get("color_from", Vector3.ONE)
	mat.set_shader_parameter("color_from", c0)
	mat.set_shader_parameter("color_to", p.get("color_to", c0))
	mat.set_shader_parameter("color_shape", int(p.get("color_shape", 0)))
	mat.set_shader_parameter("seconds", float(p.get("seconds", 1.0)))
	mat.set_shader_parameter("tex_width_m", tex.get_width() * 0.01)
	mat.set_shader_parameter("tex_height_m", tex.get_height() * 0.01)
	mat.set_shader_parameter("rotation_deg", float(p.get("rotation", 0.0)))
	mat.set_shader_parameter("rotation_speed", float(p.get("rotation_speed", 0.0)))
	return mat


func _sprite_node(mat: Material, pos := Vector3.ZERO) -> MeshInstance3D:
	_quad.size = Vector2(1, 1)
	var mi := MeshInstance3D.new()
	mi.mesh = _quad
	mi.material_override = mat
	mi.extra_cull_margin = 16.0
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = pos
	mi.set_meta("mu_sprite", true)
	return mi


func _build_sprites(it: Dictionary) -> void:
	if _wing_skel == null:
		return
	# WING_LOOKS "sprites_mul": {"scale", "color"} on every catalog sprite of the wing (the newer clients' glow is
	# larger / stronger than the client source's numbers on some wings)
	var mul: Dictionary = WING_LOOKS.get(String(it.get("id", "")), {}).get("sprites_mul", {})
	var smul := float(mul.get("scale", 1.0))
	var cmul: Vector3 = mul.get("color", Vector3.ONE)
	# + WING_LOOKS "sprites" (same format as the catalog's): glows the game shows that no client source gives
	for g in it.get("sprites", []) + WING_LOOKS.get(String(it.get("id", "")), {}).get("sprites", []):
		var tex := sprite_texture(g["sprite"])
		if tex == null:
			continue
		var sc := _range(g.get("scale", 1.0))
		sc[0] *= smul
		sc[1] *= smul
		var col = g.get("color", [1, 1, 1])
		var c0 := Vector3.ONE
		var c1 := Vector3.ONE
		var secs: float = sc[2]
		var cshape := 0
		if col is Array:
			for k in 3:
				var r := _range(col[k])
				c0[k] = r[0]; c1[k] = r[1]
				if col[k] is Dictionary:
					secs = r[2]
					cshape = r[3]
		c0 *= cmul
		c1 *= cmul
		var rot = g.get("rotation", 0.0)
		var mat := _sprite_material(tex, {"scale": sc, "color_from": c0, "color_to": c1, "color_shape": cshape,
			"seconds": secs, "sub": int(g.get("subType", 0)) == 1,
			"rotation": float(rot) if not rot is Dictionary else 0.0,
			"rotation_speed": float(rot.get("perSecond", 0.0)) if rot is Dictionary else 0.0})
		for b in g["bones"]:
			if int(b) >= _wing_skel.get_bone_count():
				continue
			var att := BoneAttachment3D.new()
			att.bone_idx = int(b)
			_wing_skel.add_child(att)
			var mi := _sprite_node(mat)
			mi.visible = effects_enabled
			att.add_child(mi)


## WING_LOOKS "particles" of the wing: one small CPUParticles3D per emitting spot of the wing, particles in the
## spot's bone space (MU units, they follow the flapping wing), drawn by mu_particle.gdshader. Spec keys (MU units, cm; seconds):
##  sprite (catalog sprite_files), color (Vector3, may exceed 1), bones (explicit wing bone list) or tips (that many spots
##  spread over the wing, see _spread_spots; mesh = only that mesh), amount (per spot), life, size [min, max], speed (random direction),
##  rise (acceleration up, negative = falls), radius (emission sphere), fade_in (part of the life).
func _build_wing_particles(it: Dictionary) -> void:
	var specs: Array = WING_LOOKS.get(String(it.get("id", "")), {}).get("particles", [])
	if _wing_skel == null or specs.is_empty():
		return
	for sp in specs:
		var tex := sprite_texture(String(sp["sprite"]))
		if tex == null:
			continue
		var mat := ShaderMaterial.new()
		mat.shader = _particle_shader
		mat.render_priority = 2
		mat.set_shader_parameter("tex", tex)
		var quad := QuadMesh.new()
		quad.material = mat
		quad.size = Vector2(float(sp.get("aspect", 1.0)), 1.0)
		var col: Vector3 = sp.get("color", Vector3.ONE)
		var life := float(sp.get("life", 1.2))
		var grad := Gradient.new()
		if sp.has("decay"):   # light x decay^seconds from birth (client Light *= 0.8 per tick), no fade-in
			var k := float(sp["decay"])
			grad.offsets = PackedFloat32Array([0.0, 0.5, 1.0])
			grad.colors = PackedColorArray([Color(col.x, col.y, col.z, 1.0),
				Color(col.x, col.y, col.z, pow(k, life * 0.5)), Color(col.x, col.y, col.z, pow(k, life))])
		else:
			var fi := float(sp.get("fade_in", 0.2))
			grad.offsets = PackedFloat32Array([0.0, fi, 1.0])
			grad.colors = PackedColorArray([Color(col.x, col.y, col.z, 0.0), Color(col.x, col.y, col.z, 1.0),
				Color(col.x, col.y, col.z, 0.0)])
		if sp.has("spin"):
			mat.set_shader_parameter("spin", true)
		if sp.has("strip"):
			mat.set_shader_parameter("strip", sp["strip"])
		var size: Array = sp.get("size", [10.0, 20.0])
		var shrink: Curve = null
		if sp.has("shrink"):   # size - shrink x age (MU units / s); past 0 the client draws the mirrored quad: |size|
			var s0 := (float(size[0]) + float(size[1])) * 0.5
			shrink = Curve.new()
			shrink.max_value = 2.0
			for i in 11:
				shrink.add_point(Vector2(i / 10.0, absf(1.0 - float(sp["shrink"]) * life * i / 10.0 / s0)))
		var spots := []
		if sp.has("bones"):
			for b in sp["bones"]:
				if int(b) < _wing_skel.get_bone_count():
					spots.append([int(b), Vector3.ZERO])
		else:
			spots = _spread_spots(int(sp.get("tips", 6)), int(sp.get("mesh", -1)))
		for spot in spots:
			var att := BoneAttachment3D.new()
			att.bone_idx = spot[0]
			_wing_skel.add_child(att)
			var p := CPUParticles3D.new()
			p.position = spot[1]
			p.mesh = quad
			p.amount = int(sp.get("amount", 3))
			p.lifetime = life
			p.preprocess = p.lifetime
			p.randomness = 0.5
			p.local_coords = true
			p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
			p.emission_sphere_radius = float(sp.get("radius", 10.0))
			p.direction = Vector3(0, 0, 1)
			p.spread = 180.0
			p.initial_velocity_min = float(sp.get("speed", 10.0)) * 0.3
			p.initial_velocity_max = float(sp.get("speed", 10.0))
			p.set_meta("mu_rise", float(sp.get("rise", 0.0)))   # world up; gravity follows the bone, see _animate_wing
			p.damping_min = 0.0
			p.scale_amount_min = float(size[0])
			p.scale_amount_max = float(size[1])
			if shrink != null:
				p.scale_amount_curve = shrink
			if sp.has("spin"):   # random start angle, turning spin degrees / s (INSTANCE_CUSTOM.x, mu_particle)
				p.angle_min = 0.0
				p.angle_max = 360.0
				p.angular_velocity_min = float(sp["spin"])
				p.angular_velocity_max = float(sp["spin"])
			p.color_ramp = grad
			p.emitting = effects_enabled
			p.visible = effects_enabled
			att.add_child(p)
			_wing_particles.append(p)


## WING_LOOKS "joints": CreateJoint ribbons between pairs of wing bones (mu_joint.gdshader), one ImmediateMesh per spec
## rebuilt every frame from the animated bones (_update_wing_joints). Spec: sprite, color, width [from, to, seconds], pairs.
func _build_wing_joints(it: Dictionary) -> void:
	for sp in WING_LOOKS.get(String(it.get("id", "")), {}).get("joints", []):
		var tex := sprite_texture(String(sp["sprite"]))
		if tex == null or _wing_skel == null:
			continue
		var pairs := []
		for pr in sp["pairs"]:
			if maxi(int(pr[0]), int(pr[1])) < _wing_skel.get_bone_count():
				pairs.append([int(pr[0]), int(pr[1])])
		var mat := ShaderMaterial.new()
		mat.shader = _joint_shader
		mat.render_priority = 2
		mat.set_shader_parameter("tex", tex)
		mat.set_shader_parameter("color", sp.get("color", Vector3.ONE))
		var w: Array = sp.get("width", [20.0, 20.0, 1.0])
		mat.set_shader_parameter("width_wave", Vector3(w[0], w[1], w[2]))
		var im := ImmediateMesh.new()
		var mi := MeshInstance3D.new()
		mi.mesh = im
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.extra_cull_margin = 400.0
		mi.set_meta("mu_sprite", true)   # shown / hidden with the effects setting (refresh_materials)
		mi.visible = effects_enabled
		_wing_skel.add_child(mi)
		_wing_joints.append({"mesh": im, "pairs": pairs})


func _update_wing_joints() -> void:
	for j in _wing_joints:
		var im: ImmediateMesh = j["mesh"]
		im.clear_surfaces()
		if j["pairs"].is_empty():
			continue
		im.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
		for pr in j["pairs"]:
			var a := _wing_skel.get_bone_global_pose(pr[0]).origin
			var b := _wing_skel.get_bone_global_pose(pr[1]).origin
			var d := b - a
			if d.length_squared() < 1e-6:
				d = Vector3.UP
			for v in [[a, 0.0, -1.0], [b, 1.0, -1.0], [b, 1.0, 1.0], [a, 0.0, -1.0], [b, 1.0, 1.0], [a, 0.0, 1.0]]:
				im.surface_set_normal(d.normalized())
				im.surface_set_uv(Vector2(v[1], 0.5 + 0.5 * v[2]))
				im.surface_set_uv2(Vector2(v[2], 0.0))
				im.surface_add_vertex(v[0])
		im.surface_end()


## n emitter spots spread over the wing: [bone, bone-local point] = centroid of the vertices skinned to that bone
## (the mesh stores vertices bone-local), picked by farthest-point sampling from the spot farthest from the wing root
## (rest pose) so they cover the tips and edges. mesh >= 0: only that mesh's vertices. Bones without vertices (link /
## effect dummies, sometimes far off the wing) are never picked.
func _spread_spots(n: int, mesh := -1) -> Array:
	var sum := {}
	var cnt := {}
	for c in _wing_skel.get_children():
		if not (c is MeshInstance3D and c.has_meta("mu_entry")):
			continue
		var e: Dictionary = c.get_meta("mu_entry")
		if mesh >= 0 and int(e.get("index", -1)) != mesh:
			continue
		var arr: Array = (e["mesh"] as Mesh).surface_get_arrays(0)
		var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var bs = arr[Mesh.ARRAY_BONES]
		if bs == null:
			continue
		for i in vs.size():
			var bi: int = bs[i * 4]
			sum[bi] = sum.get(bi, Vector3.ZERO) + vs[i]
			cnt[bi] = cnt.get(bi, 0) + 1
	var spots := []
	var pts := []
	for bi in sum:
		if int(cnt[bi]) < 6 or int(bi) >= _wing_skel.get_bone_count():
			continue
		var local: Vector3 = sum[bi] / float(cnt[bi])
		spots.append([int(bi), local])
		pts.append(_wing_skel.get_bone_global_rest(int(bi)) * local)
	var out := []
	if pts.is_empty():
		return out
	var best := 0
	for i in pts.size():
		if (pts[i] as Vector3).length() > (pts[best] as Vector3).length():
			best = i
	var dmin := []
	dmin.resize(pts.size())
	dmin.fill(INF)
	while out.size() < mini(n, pts.size()):
		out.append(spots[best])
		var far := -1.0
		var p0: Vector3 = pts[best]
		for i in pts.size():
			dmin[i] = minf(dmin[i], (pts[i] as Vector3).distance_to(p0))
			if dmin[i] > far:
				far = dmin[i]
				best = i
	return out


# ------------------------------------------------------------------ +level effects (+9 full set, +15 items)
## Level of the full set (helm..boots of the same index, each >= +9; the MG has no helm), 0 = none
## (ZzzCharacter.cpp FullSetOf: the set level is the lowest piece).
func full_set_level() -> int:
	var idx := -1
	var lv := 15
	for s in BODY_SLOTS:
		if s == "helm" and catalog["slots"].get("helm", []).is_empty():
			continue
		var it: Dictionary = equipped.get(s, {})
		if it.is_empty():
			return 0
		if idx >= 0 and int(it["index"]) != idx:
			return 0
		idx = int(it["index"])
		var l := int(levels.get(s, 0))
		if l < 9:
			return 0
		lv = mini(lv, l)
	return lv


func _fx_level(slot: String) -> int:
	var it: Dictionary = equipped.get(slot, {})
	if it.is_empty() or bool(it.get("no_level", false)):
		return 0
	return int(levels.get(slot, 0))


## A node on a player bone (MU units of the bone), freed with the other +level effects.
func _fx_bone(bone: int, xf := Transform3D.IDENTITY) -> Node3D:
	var att := BoneAttachment3D.new()
	att.bone_idx = bone
	skel.add_child(att)
	_fx_nodes.append(att)
	if xf == Transform3D.IDENTITY:
		return att
	var holder := Node3D.new()
	holder.transform = xf
	att.add_child(holder)
	return holder


func _fx_sprite(parent: Node3D, name: String, p: Dictionary, pos := Vector3.ZERO) -> void:
	var tex := sprite_texture(name)
	if tex != null:
		parent.add_child(_sprite_node(_sprite_material(tex, p), pos))


## Rebuilds the +level effects that hang on the body: +15 armour decorations, +15 weapon sparks, full-set lights.
## Follows levels[], the equipped items and effects_enabled (nothing when off).
func _refresh_level_fx() -> void:
	for n in _fx_nodes:
		if is_instance_valid(n):
			n.queue_free()
	_fx_nodes.clear()
	if skel == null or catalog.is_empty() or not effects_enabled:
		return
	for slot in BODY_SLOTS:
		if _fx_level(slot) >= 15:
			for part in GRADE15_PARTS[slot]:
				_add_grade15(part[0], part[1], _link_transform(part[2], part[3]))
	# +15 weapons (ZzzObject.cpp SpawnNextGradeWeaponEffects): bows use the right arm whatever their hand
	for i in 2:
		var slot: String = ["right", "left"][i]
		if _fx_level(slot) < 15:
			continue
		var bow := int(equipped[slot].get("group", -1)) == 4
		var b1 := 27 if (bow or i == 0) else 36
		var arm := _fx_bone(b1)
		for x in [0.0, 10.0, 20.0]:
			_fx_sprite(arm, "light", {"scale": 0.6, "color_from": Vector3(1.0, 0.6, 0.0)}, Vector3(x, 0, 0))
		var hand := _fx_bone(b1 + 1)
		_fx_sprite(hand, "Magic_Ground1", {"scale": 0.35, "color_from": Vector3(0.3, 0.1, 0.0),
			"color_to": Vector3(1.0, 0.2, 0.0), "seconds": PI / 2.0}, Vector3(10, 0, 0))   # 0.7|sin(t*0.002)|+0.3
		_fx_sprite(hand, "flareRed", {"scale": [0.4, 0.754, 1.0, 2]}, Vector3(10, 0, 0))     # 0.6 * rand(0..0.59) + 0.4
	# full set (ZzzCharacter.cpp:11086-11316)
	var fs := full_set_level()
	if fs >= 9:
		var g := glow_color("boots")
		var c := Vector3(g.r, g.g, g.b) * 0.5   # PartObjectColor(boots, 0.5)
		for b in [int(catalog["bones"]["right"]), int(catalog["bones"]["left"])]:
			for d in [0, 6, 7]:   # weapon link bone, -6, -7: hand, forearm, upper arm
				_fx_sprite(_fx_bone(b - d), "light", {"scale": 1.3, "color_from": c})
	if fs == 15:
		var head := _fx_bone(20)
		for side in [[3.0, 100.0], [-3.0, 80.0]]:
			var pos := Vector3(13, 10, side[0])
			_fx_sprite(head, "shiny05", {"scale": [-0.5, 0.5, PI, 1], "color_from": Vector3(0.2, 0.4, 0.8)}, pos)
			_fx_sprite(head, "pin_lights", {"scale": [-0.8, 1.8, PI, 1], "color_from": Vector3(0.1, 0.15, 1.0),
				"rotation": side[1]}, pos)


## data/items/class15.mub: shared meshes of the +15 decorations.
func _grade15() -> Dictionary:
	if _grade15_cache.has(data_dir):
		return _grade15_cache[data_dir]
	var d := {}
	var m := Mub.open(data_dir + "items/class15.mub")
	if m != null:
		var meshes := m.build_meshes(false)
		var parts := {}
		var ex: Dictionary = m.js.get("extra", {})
		for k in ex.get("parts", {}):
			parts[k] = meshes[int(ex["parts"][k])]
		d = {"parts": parts, "rgb_mix": m.texture(int(ex.get("rgb_mix", -1)))}
	_grade15_cache[data_dir] = d
	return d


## One +15 decoration: class15 model on a player bone + its three sprites at the model's origin
## (ZzzCharacter.cpp:7382-7405).
func _add_grade15(part: String, bone: int, xf: Transform3D) -> void:
	var g := _grade15()
	var e: Dictionary = g.get("parts", {}).get(part, {})
	if e.is_empty():
		return
	var holder := _fx_bone(bone, xf)
	var mi := MeshInstance3D.new()
	mi.mesh = e["mesh"]
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 100.0
	mi.set_meta("mu_casts_shadow", false)
	mi.material_override = _grade15_material(e["tex"], g.get("rgb_mix"))
	holder.add_child(mi)
	_fx_sprite(holder, "Magic_Ground1", {"scale": 0.12, "color_from": Vector3.ZERO, "color_to": Vector3(0.2, 0.4, 1.0),
		"seconds": PI / 10.0})   # x |sin(t * 0.01)|
	_fx_sprite(holder, "shiny05", {"scale": 0.4, "color_from": Vector3(0.4, 0.7, 1.0)})
	_fx_sprite(holder, "pin_lights", {"scale": 0.6, "color_from": Vector3(0.1, 0.3, 1.0), "rotation": 90.0})


## mumain_classic ZzzObject.cpp:8667-8683, f = 0.8 - |sin(t * 0.0018)| * 0.5: own texture additive x (f - 0.1),
## rgb_mix additive x (f - 0.3) with U = |sin(t * 0.0005)|, then RENDER_CHROME4 (Chrome02).
func _grade15_material(tex: Texture2D, rgb_mix: Texture2D) -> Material:
	var secs := PI / 1.8
	var p1 := ShaderMaterial.new()
	p1.shader = _add_shader
	p1.set_shader_parameter("tex", tex)
	p1.set_shader_parameter("glow_bounce", Vector3(0.7, 0.2, secs))
	var last := p1
	if rgb_mix != null:
		var p2 := ShaderMaterial.new()
		p2.shader = _add_shader
		p2.set_shader_parameter("tex", rgb_mix)
		p2.set_shader_parameter("glow_bounce", Vector3(0.5, 0.0, secs))
		p2.set_shader_parameter("u_bounce", Vector2(1.0, 0.5))
		p2.render_priority = 1
		last.next_pass = p2
		last = p2
	var p3 := ShaderMaterial.new()
	p3.shader = _chrome_shader
	p3.set_shader_parameter("mode", CHROME4)
	p3.set_shader_parameter("color", Vector3(scene_light.r, scene_light.g, scene_light.b))
	p3.set_shader_parameter("chrome_tex", _tex_chrome)
	p3.set_shader_parameter("chrome2_tex", _tex_chrome2)
	p3.set_shader_parameter("shiny_tex", _tex_shiny)
	p3.render_priority = 1
	last.next_pass = p3
	return p1


# ------------------------------------------------------------------ animation
func play_idle() -> void:
	var fly := act(int(stance()["fly"]))
	var gnd := act(int(stance()["ground"]))
	if not fly.is_empty() and not gnd.is_empty():
		hover_offset = _mean_root_z(fly) - _mean_root_z(gnd)
	if mounted():
		play(int(stance()["ground"]), true)
		return
	play(int(stance()["fly"]) if has_wing() else int(stance()["ground"]), true)


func action_speed(id: int) -> float:
	var sp: Dictionary = catalog.get("play_speed", {})
	return float(sp.get(str(id), 0.25)) * KEYS_PER_TICK_FPS


func play(id: int, loop: bool) -> void:
	if not has_act(id):
		return
	if action_id >= 0:
		_prev_pos = PackedVector3Array()
		_prev_rot = []
		for b in skel.get_bone_count():
			_prev_pos.append(skel.get_bone_pose_position(b))
			_prev_rot.append(skel.get_bone_pose_rotation(b))
		_fade = XFADE
	action_id = id
	action_loop = loop
	action_t = 0.0
	action_kps = action_speed(id)
	# lift ground actions while wings are worn; actions already airborne (fly variants) keep their own height
	_lift = 0.0
	if has_wing() and not mounted() and id != int(stance()["fly"]):
		var gnd := act(int(stance()["ground"]))
		if not gnd.is_empty() and _mean_root_z(act(id)) < _mean_root_z(gnd) + hover_offset * 0.5:
			_lift = hover_offset


func action_duration(id: int) -> float:
	if not has_act(id):
		return 0.0
	return act(id)["keys"] / action_speed(id)


func _process(delta: float) -> void:
	if paused or player == null or action_id < 0:
		return
	action_t += delta
	_fade = maxf(0.0, _fade - delta)
	var a := act(action_id)
	var nk: int = a["keys"]
	var f: float = action_t * action_kps
	if not action_loop and f >= nk - 1:
		var done := action_id
		play_idle()
		action_finished.emit(done)
		return
	if action_loop:
		f = fmod(f, float(nk))
	var k0 := int(f) % nk
	var k1 := (k0 + 1) % nk if action_loop else mini(k0 + 1, nk - 1)
	var t: float = f - floor(f)
	var nb := skel.get_bone_count()
	var lift := _lift
	var w := 1.0 - (_fade / XFADE if XFADE > 0.0 else 0.0)
	w = w * w * (3.0 - 2.0 * w)
	for b in nb:
		var p: Vector3 = a["pos"][k0 * nb + b].lerp(a["pos"][k1 * nb + b], t)
		var q: Quaternion = a["rot"][k0 * nb + b].slerp(a["rot"][k1 * nb + b], t)
		if b == 0:
			p.z += lift
		if w < 1.0 and _prev_pos.size() == nb:
			p = _prev_pos[b].lerp(p, w)
			q = (_prev_rot[b] as Quaternion).slerp(q, w)
		skel.set_bone_pose_position(b, p)
		skel.set_bone_pose_rotation(b, q)
	_animate_wing(delta)
	_animate_weapons(delta)
	_anim_mount(delta)


## Weapon models with their own animation loop their action at the client's weapon PlaySpeed (keys per tick).
func _animate_weapons(delta: float) -> void:
	if weapons_on_back:   # held at the rest pose on the back (_place_weapon)
		return
	for slot in _weapon_anim:
		var w: Dictionary = _weapon_anim[slot]
		var sk: Skeleton3D = w["skel"]
		if not is_instance_valid(sk):
			continue
		var a: Dictionary = (w["mub"] as Mub).action(int(w["action"]))
		var nk: int = a["keys"]
		if nk < 2:
			continue
		w["t"] = fmod(float(w["t"]) + delta * float(w["speed"]) * KEYS_PER_TICK_FPS, float(nk))
		var f: float = w["t"]
		var k0 := int(f) % nk
		var k1 := (k0 + 1) % nk
		var t: float = f - floor(f)
		var nb := sk.get_bone_count()
		for b in nb:
			sk.set_bone_pose_position(b, a["pos"][k0 * nb + b].lerp(a["pos"][k1 * nb + b], t))
			sk.set_bone_pose_rotation(b, (a["rot"][k0 * nb + b] as Quaternion).slerp(a["rot"][k1 * nb + b], t))


func _animate_wing(delta: float) -> void:
	if _wing_skel == null or _wing_mub == null:
		return
	var acts: Dictionary = _wing_mub.js.get("actions", {})
	if acts.is_empty():
		return
	var a := _wing_mub.action(int(acts.keys()[0]))
	var nk: int = a["keys"]
	# PlaySpeed (ZzzCharacter.cpp:14813-14827): 1 while flying (Wing of Storm 0.5), 0.25 otherwise
	var speed := 0.25
	if action_id in ACT_FLY and not mounted():
		speed = 0.5 if String(equipped.get("wing", {}).get("id", "")) == "12_36" else 1.0
	_wing_t = fmod(_wing_t + delta * speed * KEYS_PER_TICK_FPS, float(nk))
	var f: float = _wing_t
	var k0 := int(f) % nk
	var k1 := (k0 + 1) % nk
	var t: float = f - floor(f)
	var nb := _wing_skel.get_bone_count()
	for b in nb:
		_wing_skel.set_bone_pose_position(b, a["pos"][k0 * nb + b].lerp(a["pos"][k1 * nb + b], t))
		_wing_skel.set_bone_pose_rotation(b, (a["rot"][k0 * nb + b] as Quaternion).slerp(a["rot"][k1 * nb + b], t))
	_update_wing_joints()
	for p in _wing_particles:   # rise / fall along the world's up axis whatever the bone's orientation
		var cp := p as CPUParticles3D
		if cp.is_inside_tree():
			cp.gravity = cp.global_transform.basis.inverse() * Vector3(0, float(cp.get_meta("mu_rise")) * 0.01, 0)


## Global position (Godot space) of a player bone, for effects.
func bone_global(b: int) -> Vector3:
	return skel.global_transform * skel.get_bone_global_pose(b).origin


## MU-space -> Godot global helpers for effects (MU units, Z up, character faces -Y).
func mu_to_global(p: Vector3) -> Vector3:
	return mu_root.global_transform * p
