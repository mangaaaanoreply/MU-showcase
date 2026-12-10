// MU effect model / ground decal / beam: texture * colour (Light * Alpha).
// Additive = RENDER_BRIGHT (glBlendFunc ONE, ONE). Normal draws use mu_fx_model_normal.gdshader.
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled;
#include "res://shaders/mu_gamma.gdshaderinc"

uniform sampler2D tex : filter_linear, repeat_enable;
uniform vec3 color = vec3(1.0);
uniform vec2 uv_offset = vec2(0.0);

void fragment() {
	ALPHA = 0.0;  // additive light: premultiplied with alpha 0 adds colour without covering a transparent window
	vec4 t = texture(tex, UV + uv_offset);
	ALBEDO = mu_out(t.rgb * color);
}
