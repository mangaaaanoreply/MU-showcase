// MU world object blend mesh / RENDER_BRIGHT pass (ZzzBMD.cpp:1189-1205): additive ONE,ONE, unlit,
// colour = clamp(BodyLight * BlendMeshLight). Premultiplied with ALPHA = 0 so it only adds light (transparent window rule).
// light_mode/light_expr: see mu_blend_light(); the per-instance phase is angle z * light_phase_k (Tarkan type 7).
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled;
#include "res://shaders/mu_gamma.gdshaderinc"
#include "res://shaders/mu_terrain_common.gdshaderinc"

uniform sampler2D tex : filter_linear_mipmap, repeat_enable;
uniform vec2 uv_scroll = vec2(0.0);
uniform float light_mode = 0.0;
uniform vec4 light_expr = vec4(1.0, 0.0, 0.0, 0.0);
uniform float light_phase_k = 0.0;
uniform bool use_water = false;
uniform sampler2DArray water_tex : filter_linear_mipmap, repeat_enable;

varying vec3 v_col;

void vertex() {
	if (animated) {
		vec4 r0;
		vec4 r1;
		vec4 r2;
		mu_bone_rows(int(UV2.x + 0.5), TIME * INSTANCE_CUSTOM.x, r0, r1, r2);
		VERTEX = mu_xf_point(r0, r1, r2, VERTEX);
	}
	float bl = mu_blend_light(light_expr, light_mode, TIME, float(INSTANCE_ID) * 0.137,
			INSTANCE_CUSTOM.y * light_phase_k);
	v_col = clamp(COLOR.rgb * bl, vec3(0.0), vec3(1.0)) * INSTANCE_CUSTOM.z;
	UV += fract(uv_scroll * TIME);
}

void fragment() {
	vec4 c = use_water ? texture(water_tex, vec3(UV, mod(floor(TIME * 25.0), 32.0))) : texture(tex, UV);
	ALBEDO = mu_out(c.rgb * v_col);
	ALPHA = 0.0;
}
