// MU world object drawn translucent (o->Alpha < 1, e.g. Aida type 41, Lorencia fish): EnableAlphaTest blend path.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_always, blend_mix, shadows_disabled;

#define MU_FADE
#include "res://shaders/mu_terrain_obj.gdshaderinc"
