// MuMonster base pass while fading (alpha < 1): blended with a depth pre-pass so the body does not see through itself.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_prepass_alpha, blend_mix;

#define MU_FADE
#include "res://shaders/mu_monster.gdshaderinc"
