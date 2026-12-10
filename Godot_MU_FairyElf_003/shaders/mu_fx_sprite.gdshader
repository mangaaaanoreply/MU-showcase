// MU RenderSprite: camera-facing additive quad, size in metres = texture width * Scale * 0.01, optional rotation.
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled;
#include "res://shaders/mu_gamma.gdshaderinc"

uniform sampler2D tex : filter_linear, repeat_disable;
uniform vec3 color = vec3(1.0);
uniform float size_m = 0.64;
uniform float rotation = 0.0;
uniform float aspect = 1.0;   // texture height / width (client sprites are texW*Scale x texH*Scale)

void vertex() {
	vec4 center = MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0);
	float c = cos(rotation), s = sin(rotation);
	vec2 q = mat2(vec2(c, s), vec2(-s, c)) * (VERTEX.xy * vec2(1.0, aspect)) * size_m;
	POSITION = PROJECTION_MATRIX * (center + vec4(q, 0.0, 0.0));
}

void fragment() {
	ALPHA = 0.0;  // additive light: premultiplied with alpha 0 adds colour without covering a transparent window
	ALBEDO = mu_out(texture(tex, UV).rgb * color);
}
