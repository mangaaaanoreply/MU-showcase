// MU CreateJoint ribbons between two wing bones (MuCharacter WING_LOOKS "joints", e.g. BITMAP_JOINT_THUNDER of Wings of
// Darkness): an additive strip facing the camera, built by mu_character.gd every frame from the bone positions.
// Each vertex sits on an end of its segment; NORMAL = segment direction (model space), UV2.x = side (-1 / +1).
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled;
#include "res://shaders/mu_gamma.gdshaderinc"

uniform sampler2D tex : filter_linear, repeat_enable;
uniform vec3 color = vec3(0.3, 0.3, 1.0);
uniform vec3 width_wave = vec3(20.0, 26.0, 1.5707963);   // ribbon width (MU units): from, to, seconds of a sine
uniform bool flicker = true;                             // new random U offset every client tick (25 / s)

float j_hash(float n) { return fract(sin(n * 12.9898 + 78.233) * 43758.5453); }

void vertex() {
	vec4 pv = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	vec3 dv = (MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz;
	vec3 perp = normalize(cross(dv, pv.xyz));
	float w = mix(width_wave.x, width_wave.y, 0.5 + 0.5 * sin(6.2831853 * TIME / width_wave.z)) * 0.01;
	pv.xyz += perp * UV2.x * w * 0.5;
	POSITION = PROJECTION_MATRIX * pv;
	if (flicker) {
		UV.x += j_hash(floor(TIME * 25.0) + float(VERTEX_ID / 6) * 7.0);
	}
}

void fragment() {
	ALPHA = 0.0;  // additive light (see mu_sprite.gdshaderinc)
	ALBEDO = mu_fx(mu_out(texture(tex, UV).rgb * color));
}
