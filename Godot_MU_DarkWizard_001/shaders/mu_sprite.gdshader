// MU CreateSprite/RenderSprite: camera-facing additive quad, size = texture width * Scale (MU units).
// Used for the Wing of Eternal "light" sprites on wing bones (Data/Effects/Effects.json "wingOfEternal").
// "bounce" values: from + (to - from) * |sin(pi * t / seconds)|.
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled;
#include "res://shaders/mu_gamma.gdshaderinc"

uniform sampler2D tex : filter_linear, repeat_disable;  // Effect/flare01 (BITMAP_LIGHT)
uniform vec2 scale_range = vec2(1.5, 1.7);
uniform vec3 color_from = vec3(0.1, 0.1, 0.9);
uniform vec3 color_to = vec3(0.1, 0.1, 0.9);
uniform float seconds = 1.047197551;
uniform float tex_width_m = 0.64;   // 64 px * 0.01 m per MU unit
uniform float intensity = 1.0;

varying float v_b;

void vertex() {
	v_b = abs(sin(3.14159265 * TIME / seconds));
	float s = mix(scale_range.x, scale_range.y, v_b) * tex_width_m;
	// billboard: keep the node origin, build the quad in view space
	vec4 center = MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0);
	POSITION = PROJECTION_MATRIX * (center + vec4(VERTEX.xy * s, 0.0, 0.0));
}

void fragment() {
	ALPHA = 0.0;  // additive light: premultiplied with alpha 0 adds colour without covering a transparent window
	ALBEDO = mu_out(texture(tex, UV).rgb * mix(color_from, color_to, v_b) * intensity);
}
