// Weapon swing trails built on the CPU every frame in global space (MuWeaponBlur): additive texture * vertex colour,
// clamped to 0..1 like the client's 8-bit framebuffer. COLOR = light (8-bit), UV2.x = its multiplier (the trail's
// (Number - j) / Number fade). clamp_uv: GL_CLAMP strips: the edge texel instead of wrapping.
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled;
#include "res://shaders/mu_gamma.gdshaderinc"

uniform sampler2D tex : filter_linear, repeat_enable;
uniform bool clamp_uv = false;

void fragment() {
	ALPHA = 0.0;  // additive light (see mu_sprite.gdshaderinc)
	vec2 uv = clamp_uv ? clamp(UV, vec2(0.0), vec2(1.0)) : UV;
	ALBEDO = mu_fx(mu_out(clamp(texture(tex, uv).rgb * COLOR.rgb * UV2.x, vec3(0.0), vec3(1.0))));
}
