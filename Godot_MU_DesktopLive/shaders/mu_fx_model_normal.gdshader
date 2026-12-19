// MU effect model drawn normally (lit stones, debris): texture * colour, alpha-blended with alpha test.
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_opaque, cull_disabled, shadows_disabled;
#include "res://shaders/mu_gamma.gdshaderinc"

uniform sampler2D tex : filter_linear, repeat_enable;
uniform vec3 color = vec3(1.0);
uniform float alpha = 1.0;
uniform vec2 uv_offset = vec2(0.0);

void fragment() {
	vec4 t = texture(tex, UV + uv_offset);
	ALBEDO = mu_out(t.rgb * color);
	ALPHA = t.a * alpha;
	ALPHA_SCISSOR_THRESHOLD = 0.1;
}
