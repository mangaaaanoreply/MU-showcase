// MuMonster base pass: mu_base.gdshader (texture * BodyLight * per-vertex luminosity, ZzzBMD.cpp) plus
// an alpha uniform for the death fade / see-through monsters. Opaque variant: alpha-test only (mask meshes).
// mu_monster_fade.gdshader is the same code drawn blended (depth pre-pass) while alpha < 1.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_opaque;

#include "res://shaders/mu_monster.gdshaderinc"
