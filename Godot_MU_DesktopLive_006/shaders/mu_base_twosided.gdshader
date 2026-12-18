// mu_base.gdshader for alpha-tested meshes (RGBA textures: hair, feathers, cloth), which the client draws two-sided.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_opaque;
#define MU_TWO_SIDED
#include "res://shaders/mu_base.gdshaderinc"
