// Batched MU CreateSprite / CreateParticle quads of the weapon effects (MuWeaponFx): one MultiMesh per texture,
// instances in global space. Each instance is a camera-facing additive quad like mu_sprite.gdshaderinc:
// INSTANCE_CUSTOM.x / .z = width / height (metres, texture size * Scale * MU unit), .y = rotation (radians),
// COLOR = light (already clamped to 0..1 like the client's glColor).
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled;
#include "res://shaders/mu_gamma.gdshaderinc"

uniform sampler2D tex : filter_linear, repeat_disable;

varying vec3 v_col;

void vertex() {
	vec4 center = MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0);
	float r = INSTANCE_CUSTOM.y;
	vec2 q = VERTEX.xy * INSTANCE_CUSTOM.xz;
	q = vec2(q.x * cos(r) - q.y * sin(r), q.x * sin(r) + q.y * cos(r));
	POSITION = PROJECTION_MATRIX * (center + vec4(q, 0.0, 0.0));
	v_col = COLOR.rgb;
}

void fragment() {
	ALPHA = 0.0;  // additive light (see mu_sprite.gdshaderinc)
	ALBEDO = mu_fx(mu_out(texture(tex, UV).rgb * v_col));
}
