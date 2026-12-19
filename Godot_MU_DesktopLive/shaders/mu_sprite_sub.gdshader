// MU CreateSprite SubType 1: subtractive camera-facing quad (Wing of Storm clouds), see mu_sprite.gdshaderinc.
shader_type spatial;
render_mode unshaded, blend_mul, depth_draw_never, cull_disabled, shadows_disabled;
#define MU_SPRITE_SUB
#include "res://shaders/mu_sprite.gdshaderinc"
