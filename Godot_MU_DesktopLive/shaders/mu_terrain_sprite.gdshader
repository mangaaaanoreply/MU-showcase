// Object-attached glow sprites (CreateSprite BITMAP_LIGHT / SPARK / SHINY in RenderObjectVisual): a camera-facing quad
// at a bone of the object (following the animation), size = bitmap width * Scale (zzzeffectsprite.cpp DescribeSprite),
// additive (Blend::Glow), colour = Light * rand(lo..hi) per 25 fps tick. MultiMesh per (model type, sprite def):
// instance transform = the object's MU transform. QuadMesh of size 1.
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled, skip_vertex_transform;
#include "res://shaders/mu_gamma.gdshaderinc"
#include "res://shaders/mu_terrain_common.gdshaderinc"

uniform sampler2D tex : filter_linear, repeat_disable;
uniform int bone = -1;
uniform vec3 offset = vec3(0.0);
uniform vec3 rest_pos = vec3(0.0);           // bone position at key 0 (static models)
uniform float size_mu = 64.0;
uniform bool obj_scale = false;              // sprite scale multiplied by o->Scale
uniform vec3 color = vec3(1.0);
uniform vec2 flick = vec2(1.0, 1.0);
uniform float kps = 4.0;

varying vec3 v_col;

void vertex() {
	vec3 p = rest_pos + offset;
	if (animated && bone >= 0) {
		vec4 r0;
		vec4 r1;
		vec4 r2;
		mu_bone_rows(bone, TIME * kps, r0, r1, r2);
		p = mu_xf_point(r0, r1, r2, offset);
	}
	vec4 vp = MODELVIEW_MATRIX * vec4(p, 1.0);
	float s = size_mu * (obj_scale ? length(MODEL_MATRIX[0].xyz) : 0.01);
	vp.xy += VERTEX.xy * s;
	VERTEX = vp.xyz;
	NORMAL = vec3(0.0, 0.0, 1.0);
	float l = mix(flick.x, flick.y, mu_hash(vec2(floor(TIME * 25.0), float(INSTANCE_ID) * 0.731 + size_mu)));
	v_col = clamp(color * l, vec3(0.0), vec3(1.0));
}

void fragment() {
	ALBEDO = mu_out(texture(tex, UV).rgb * v_col);
	ALPHA = 0.0;
}
