// Wing particles (MuCharacter WING_LOOKS "particles": embers, sparkles drifting off the wing, CPUParticles3D quads):
// camera-facing additive quad like CreateParticle/CreateSprite; colour = texture x particle colour (alpha = fade).
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled;
#include "res://shaders/mu_gamma.gdshaderinc"

uniform sampler2D tex : filter_linear, repeat_disable;
uniform bool spin = false;                 // rotate the quad in screen by the particle angle (INSTANCE_CUSTOM.x)
uniform vec4 strip = vec4(0.0);            // x > 0: texture split in x columns; frame y, from life phase w on frame z

void vertex() {
	if (spin) {
		float r = INSTANCE_CUSTOM.x;
		VERTEX.xy = vec2(VERTEX.x * cos(r) - VERTEX.y * sin(r), VERTEX.x * sin(r) + VERTEX.y * cos(r));
	}
	if (strip.x > 0.0) {
		float fr = INSTANCE_CUSTOM.y < strip.w ? strip.y : strip.z;
		UV.x = (fr + UV.x) / strip.x;
	}
	// billboard keeping the particle's scale (StandardMaterial3D BILLBOARD_PARTICLES)
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	MODELVIEW_MATRIX = MODELVIEW_MATRIX * mat4(vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0),
		vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0), vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0),
		vec4(0.0, 0.0, 0.0, 1.0));
	MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
}

void fragment() {
	ALPHA = 0.0;  // additive light: premultiplied with alpha 0 adds colour without covering a transparent window
	ALBEDO = mu_fx(mu_out(texture(tex, UV).rgb * COLOR.rgb * COLOR.a));
}
