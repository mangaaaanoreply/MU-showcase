// CreateJoint BITMAP_JOINT_ENERGY ribbon of a weapon (MuWeaponFx._joint): a fixed mesh of 2 faces x 13 points x 2
// sides whose vertices only carry (point, face, side); the points come in global space every frame as uniforms,
// so nothing is rebuilt on the CPU. VERTEX.x = point index (0 = head), .y = face (0: along the character's MU X,
// 1: along its Z, DescribeJoint's two quads), .z = side (-1 / +1).
// col[i] = light * texel sum of the overlapping joints (relative to the sampled column, see MuWeaponFx._joint_sum).
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled, skip_vertex_transform;
#include "res://shaders/mu_gamma.gdshaderinc"

uniform sampler2D tex : filter_linear, repeat_enable;
uniform int count = 0;
uniform vec3 pts[13];
uniform vec3 ax[13];
uniform vec3 az[13];
uniform vec3 col[13];

varying vec3 v_col;

void vertex() {
	int k = int(VERTEX.x + 0.5);
	float side = VERTEX.z;
	int i = min(k, max(count - 1, 0));
	vec3 d = VERTEX.y > 0.5 ? az[i] : ax[i];
	vec3 w = pts[i] + d * side;
	VERTEX = (VIEW_MATRIX * vec4(w, 1.0)).xyz;   // global space (skip_vertex_transform)
	v_col = k < count ? col[i] : vec3(0.0);
	UV = vec2(0.98, side * 0.5 + 0.5);
}

void fragment() {
	ALPHA = 0.0;  // additive light (see mu_sprite.gdshaderinc)
	ALBEDO = mu_fx(mu_out(clamp(texture(tex, UV).rgb * v_col, vec3(0.0), vec3(1.0))));
}
