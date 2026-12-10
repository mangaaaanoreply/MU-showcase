// MU world object mesh (BMD::RenderMesh RENDER_TEXTURE, ZzzBMD.cpp:946-1340), drawn per model type as a MultiMesh in
// MU space. Instance COLOR.rgb = BodyLight = RequestTerrainLight(position) + o->Light (ZzzObject.cpp:196-215);
// INSTANCE_CUSTOM = (keys per second, angle z (deg), alpha, 0).
// Lit vertex colour = clamp(BodyLight * max(0.2, dot(N_world, (1.3, 0, 2)) * 0.8 + 0.4)) (ZzzBMD.cpp:174-258);
// StreamMesh: flat BodyLight; Elbeland backdrop: IntensityTransform forced to flat_lum.
// UV2.x = bone index (animated models; vertices are bone-local, MU stores them that way).
#include "res://shaders/mu_gamma.gdshaderinc"
#include "res://shaders/mu_terrain_common.gdshaderinc"

uniform sampler2D tex : filter_linear_mipmap, repeat_enable;
uniform bool alpha_mask = false;             // TGA (4-component) texture -> EnableAlphaTest (GREATER 0.25)
uniform bool lit = true;
uniform float flat_lum = 0.0;
uniform vec2 uv_scroll = vec2(0.0);          // per second (BlendMeshTexCoordU/V on stream meshes)
uniform bool use_water = false;              // mesh textured wtNN.jpg -> BITMAP_WATER + WaterTextureNumber
uniform sampler2DArray water_tex : filter_linear_mipmap, repeat_enable;

varying vec3 v_col;
varying float v_alpha;

// ---------------------------------------------------------------- occlusion fade (desktop pet only, NOT in the client*)
// The pet's camera looks over map spots where trees / walls can stand between the camera and the fight. Object
// fragments that are nearer to the camera than an actor and fall inside the actor's screen ellipse are thinned out
// with a 4x4 ordered dither (screen-door transparency keeps the opaque pass and its depth writes).
// mu_occ (RGBAF, set by pet_main.gd): row 0 texel i = (centre.xy, radius.xy) in viewport fractions,
// row 1 texel i = (actor view depth in m, kept fraction at the centre, min world y, 0); mu_occ_n = actor count (0 = off).
// Fragments below "min world y" (the actor's feet + 0.4 m: flowers, path stones, floor decals) are never thinned.
global uniform sampler2D mu_occ : filter_nearest;
global uniform int mu_occ_n;

float mu_occ_keep(vec2 frag_px, vec2 vp, float depth, float wy) {
	float keep = 1.0;
	for (int i = 0; i < mu_occ_n; i++) {
		vec4 q = texelFetch(mu_occ, ivec2(i, 1), 0);
		if (depth >= q.x || wy < q.z) {
			continue;
		}
		vec4 r = texelFetch(mu_occ, ivec2(i, 0), 0);
		float e = length((frag_px / vp - r.xy) / r.zw);
		keep = min(keep, mix(q.y, 1.0, smoothstep(0.55, 1.0, e)));
	}
	return keep;
}

bool mu_occ_discard(vec2 frag_px, vec2 vp, float depth, float wy) {
	if (mu_occ_n <= 0) {
		return false;
	}
	float keep = mu_occ_keep(frag_px, vp, depth, wy);
	if (keep >= 0.999) {
		return false;
	}
	ivec2 p = ivec2(frag_px) & ivec2(3);
	int b[16] = int[](0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5);
	return (float(b[p.y * 4 + p.x]) + 0.5) / 16.0 > keep;
}

void vertex() {
	vec3 n = NORMAL;
	if (animated) {
		vec4 r0;
		vec4 r1;
		vec4 r2;
		mu_bone_rows(int(UV2.x + 0.5), TIME * INSTANCE_CUSTOM.x, r0, r1, r2);
		VERTEX = mu_xf_point(r0, r1, r2, VERTEX);
		n = mu_xf_dir(r0, r1, r2, n);
	}
	float lum = 1.0;
	if (lit) {
		if (flat_lum > 0.0) {
			lum = flat_lum;
		} else {
			mat3 m = mat3(MODEL_MATRIX);
			vec3 nw = normalize(m * n) * sign(determinant(m));
			// MU light (1.3, 0, 2) in Godot world axes (x, z, -y)
			lum = max(dot(nw, vec3(1.3, 2.0, 0.0)) * 0.8 + 0.4, 0.2);
		}
	}
	v_col = clamp(COLOR.rgb * lum, vec3(0.0), vec3(1.0));
	v_alpha = INSTANCE_CUSTOM.z;
	UV += fract(uv_scroll * TIME);
}

void fragment() {
	if (mu_occ_discard(FRAGCOORD.xy, VIEWPORT_SIZE, -VERTEX.z, (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).y)) {
		discard;
	}
	vec4 c = use_water ? texture(water_tex, vec3(UV, mod(floor(TIME * 25.0), 32.0))) : texture(tex, UV);
	ALBEDO = mu_out(c.rgb * v_col);
#ifdef MU_FADE
	float a = (alpha_mask ? c.a : 1.0) * v_alpha;
	if (alpha_mask && c.a <= 0.25) {
		discard;
	}
	ALPHA = a;
#else
	if (alpha_mask) {
		ALPHA = c.a;
		ALPHA_SCISSOR_THRESHOLD = 0.25;
	}
#endif
}
