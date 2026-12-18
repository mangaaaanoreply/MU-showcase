## MU planar ground shadow for any actor (MuCharacter, MuMonster): every MeshInstance3D under `meshes_root`
## (skinned body, weapons on BoneAttachment3D, wings with their own skeleton) gets a child copy that shares its
## mesh / skin / skeleton and draws with shaders/mu_shadow.gdshader (sheared + flattened onto the ground,
## black, blend_mix, stencil so overlaps darken once). Client: ZzzBMD.cpp RenderBodyShadow, ZzzObject.cpp
## RenderPartObjectEffect (EnableShadow), ZzzCharacter.cpp (players: Alpha >= 0.5, monsters: Alpha >= 0.3).
##
## Usage:
##   var sh := MuShadow.attach(actor, actor.mu_root)      # once the meshes exist
##   sh.refresh()                                         # after meshes were added / replaced (equip)
##   sh.set_alpha(a)                                      # actor fade (die); hides itself below min_actor_alpha
##   sh.enabled = false / sh.queue_free()
## Additive meshes (glow planes, sprites) cast nothing, like the client's BlendMesh.
class_name MuShadow
extends Node

const SHADER := preload("res://shaders/mu_shadow.gdshader")
const DEFAULT_ALPHA := 1.0   # client GL: DisableAlphaBlend + glColor3f(0,0,0) = opaque black (Atlans 0.2; 2025 cleanup 0.5)

var actor: Node3D
var root: Node
var material := ShaderMaterial.new()
var min_actor_alpha := 0.5       # client: players 0.5, monsters 0.3
var enabled := true:
	set(v):
		enabled = v
		_apply_visible()
var _actor_alpha := 1.0


## Creates the shadow (child of `actor`) and the copies; returns it. `opts`: alpha, ground_y, axis_deg, min_actor_alpha.
static func attach(actor_node: Node3D, meshes_root: Node, opts := {}) -> MuShadow:
	var s := MuShadow.new()
	s.name = "MuShadow"
	s.actor = actor_node
	s.root = meshes_root
	s.material.shader = SHADER
	s.material.render_priority = -1
	s.material.set_shader_parameter("alpha", float(opts.get("alpha", DEFAULT_ALPHA)))
	s.material.set_shader_parameter("ground_y", float(opts.get("ground_y", 0.0)))
	s.material.set_shader_parameter("axis_deg", float(opts.get("axis_deg", 0.0)))
	s.min_actor_alpha = float(opts.get("min_actor_alpha", 0.5))
	actor_node.add_child(s)
	s.refresh()
	return s


func set_shadow_alpha(a: float) -> void:
	material.set_shader_parameter("alpha", a)


## Turns the shear axis (degrees around Y; 0 = the client's direction, shadow to the left and away).
func set_axis_deg(d: float) -> void:
	material.set_shader_parameter("axis_deg", d)


func set_ground_y(y: float) -> void:
	material.set_shader_parameter("ground_y", y)


## The actor's own alpha (fade in / out): the shadow fades with it and disappears under min_actor_alpha.
func set_alpha(a: float) -> void:
	_actor_alpha = a
	_apply_visible()


## Adds copies for meshes that do not have one yet (call after equip / weapon changes). Copies are children of
## their mesh, so freeing an item frees its shadow too.
func refresh() -> void:
	if root == null:
		return
	for mi in _meshes(root):
		_copy(mi)
	_apply_visible()


func _meshes(n: Node) -> Array:
	var out := []
	for c in n.get_children():
		if c is MeshInstance3D and not c.has_meta("mu_shadow_copy"):
			out.append(c)
		out += _meshes(c)
	return out


func _casts(mi: MeshInstance3D) -> bool:
	if mi.has_meta("mu_sprite") or mi.mesh == null:
		return false
	if mi.has_meta("mu_entry"):
		var e: Dictionary = mi.get_meta("mu_entry")
		return e.get("blend", "") != "add" and not String(e.get("texname", "")).to_lower().get_basename() in MuCharacter.FORCE_ADDITIVE
	if mi.has_meta("mu_casts_shadow"):
		return bool(mi.get_meta("mu_casts_shadow"))
	var m := mi.material_override
	return not (m is ShaderMaterial and String((m as ShaderMaterial).shader.code).contains("blend_premul_alpha"))


func _copy(mi: MeshInstance3D) -> void:
	for c in mi.get_children():
		if c.has_meta("mu_shadow_copy"):
			return
	if not _casts(mi):
		return
	var s := MeshInstance3D.new()
	s.set_meta("mu_shadow_copy", true)
	s.mesh = mi.mesh
	s.skin = mi.skin
	s.material_override = material
	s.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	s.extra_cull_margin = 4000.0
	mi.add_child(s)
	if mi.skin != null and not mi.skeleton.is_empty():
		var sk := mi.get_node_or_null(mi.skeleton)
		if sk:
			s.skeleton = s.get_path_to(sk)


func _apply_visible() -> void:
	var on := enabled and _actor_alpha >= min_actor_alpha
	if root == null:
		return
	for mi in _meshes(root):
		for c in mi.get_children():
			if c.has_meta("mu_shadow_copy"):
				c.visible = on


func _process(_d: float) -> void:
	if actor:
		material.set_shader_parameter("origin", actor.global_position)
