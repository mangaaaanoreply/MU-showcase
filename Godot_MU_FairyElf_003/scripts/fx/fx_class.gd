## Base for per-class skill effects (fx_DW.gd, fx_DK.gd, ...). All positions are MU space: Z up, ~cm units,
## character root at the origin facing -Y (forward = (0,-1,0)). Ticks are 25 Hz client ticks.
class_name FxClass
extends RefCounted

var lib: FxLib            # spawn_model / spawn_sprite / spawn_ground / spawn_beam / after / texture / rng
var ch: MuCharacter       # bones, equipped items, item materials

## Target feet in the caster's MU frame (caster at the origin facing -Y). The builders keep the default
## (an imaginary target ahead); the desktop app sets it per cast before calling cast_<fx>().
var TARGET := Vector3(0, -500, 0)
var TARGET_H := 150.0             # target height (BoundingBoxMax[2] stand-in): aim points at h / h/2
## Optional live target (its root at the feet). Effects that home or track read target_now() every tick.
var target_node: Node3D = null


## Live MU-local feet position of target_node, else TARGET. The last live position is kept in TARGET, so
## effects in flight still land where the target was if the node is freed mid-cast.
func target_now() -> Vector3:
	if target_node != null and is_instance_valid(target_node) and target_node.is_inside_tree() and lib.is_inside_tree():
		TARGET = lib.global_transform.affine_inverse() * target_node.global_position
	return TARGET


## MU yaw (degrees, Angle[2]) that turns the forward axis -Y from `from` toward the target; 0 for the default target.
func target_yaw(from := Vector3.ZERO) -> float:
	var d := target_now() - from
	if absf(d.x) < 0.001 and absf(d.y) < 0.001:
		return 0.0
	return rad_to_deg(atan2(d.x, -d.y))


## MU-space position of a player bone (skeleton space == MU space).
func bone(b: int) -> Vector3:
	return ch.skel.get_bone_global_pose(b).origin


## MU-space point at `offset` in the local frame of player bone b (e.g. weapon tip: bone(33) offset (0,-120,0)).
func bone_point(b: int, offset: Vector3) -> Vector3:
	return ch.skel.get_bone_global_pose(b) * offset


func right_hand_tip(offset := Vector3(0, -120, 0)) -> Vector3:
	return bone_point(int(ch.catalog["bones"]["right"]), offset)


func rand_i(a: int, b: int) -> int:     # inclusive, like MU rand()%n ranges
	return lib.rng.randi_range(a, b)


func rand_f(a: float, b: float) -> float:
	return lib.rng.randf_range(a, b)
