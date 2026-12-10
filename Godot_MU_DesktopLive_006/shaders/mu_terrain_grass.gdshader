// MU terrain grass billboards (TERRAIN_MAP_GRASS pass, classic ZzzLodTerrain.cpp:1611-1677).
// One quad per pure-layer-1 grass cell along the cell diagonal, top corners at +texHeight*2 and -50 in MU x;
// the top corners sway along MU y by TerrainGrassWind of their column.
// Blend state = EnableAlphaTest (ZzzOpenglUtil.cpp:395-420): glBlendFunc(SRC_ALPHA, ONE_MINUS_SRC_ALPHA) AND alpha test
// GREATER 0.25, no culling, depth write on. The TileGrass strips have soft alpha (Noria TileGrass01: 93 % of the drawn
// texels are < 255, mean 0.64), so the client's blades are see-through; a pure alpha scissor made them a solid wall.
// Deviation*: Godot draws this blended pass after the opaque actors, so actors behind a blade show through it by
// (1 - alpha); the client draws grass before characters, so there the depth test hides them behind the blended blade.
// VERTEX is MU space; UV = (x*0.25 + rand row offset, 0/1); UV2 = tile coords of the corner whose light is used;
// COLOR = BackTerrainLight of that corner; CUSTOM0 = (wind column, is_top, 0, 0).
shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix, depth_draw_always, shadows_disabled;
#include "res://shaders/mu_gamma.gdshaderinc"
#include "res://shaders/mu_terrain_common.gdshaderinc"

uniform sampler2D grass_tex : filter_nearest, repeat_enable;
uniform float wind_x = 5.0;
uniform float wind_scale = 10.0;
uniform float wind_speed = 2.0;            // WindSpeed = (WT % 720000) * 0.002 -> 2 rad/s

varying vec3 v_light;

void vertex() {
	if (CUSTOM0.y > 0.5) {
		VERTEX.y += sin(TIME * wind_speed + CUSTOM0.x * wind_x) * wind_scale;
	}
	v_light = min(COLOR.rgb + mu_dyn_light(UV2, TIME), vec3(1.0));
}

void fragment() {
	vec4 c = texture(grass_tex, UV);
	if (c.a <= 0.25) {
		discard;          // glAlphaFunc(GL_GREATER, 0.25)
	}
	ALPHA = c.a;
	ALBEDO = mu_out(c.rgb * v_light);
}
