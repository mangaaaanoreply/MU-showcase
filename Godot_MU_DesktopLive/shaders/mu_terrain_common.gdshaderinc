// Shared code for the MU map scenery shaders (scripts/mu_terrain.gd). Spec: _analysis/fx_specs/TERRAIN.md.
// Geometry is drawn in MU space (x, y, z-up, 1 unit = 1 cm) under a parent with Basis(RIGHT, -PI/2).scaled(0.01).

// ---------------------------------------------------------------- hashing (per-frame rand() replacement)
float mu_hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

// ---------------------------------------------------------------- dynamic terrain light (AddTerrainLight)
// Each light: pos.xy = MU tile coords, pos.z = range (tiles), pos.w = mode (0 rand lo..hi per 25 fps tick,
// 1 sin: base + amp * sin((WT_ms + phase) * w)); col.rgb = colour, col.a = seed; par = (lo, hi) or (w, amp, base, phase).
// lf = (range - dist) / range per vertex, Buffer += colour * L * lf (ZzzLodTerrain.cpp AddTerrainLight).
uniform int light_count = 0;
uniform vec4 light_pos[32];
uniform vec4 light_col[32];
uniform vec4 light_par[32];

vec3 mu_dyn_light(vec2 tile, float t) {
	vec3 acc = vec3(0.0);
	float tick = floor(t * 25.0);
	for (int i = 0; i < light_count; i++) {
		vec4 p = light_pos[i];
		float lf = (p.z - distance(tile, p.xy)) / p.z;
		if (lf <= 0.0) {
			continue;
		}
		vec4 q = light_par[i];
		float l;
		if (p.w < 0.5) {
			l = mix(q.x, q.y, mu_hash(vec2(tick, light_col[i].a)));
		} else {
			l = q.z + q.y * sin((t * 1000.0 + q.w) * q.x);
		}
		acc += light_col[i].rgb * l * lf;
	}
	return acc;
}

// ---------------------------------------------------------------- bone animation (BMD::Animation, all instances in sync)
// bone_tex: RGBA32F, width = bones * 3 (rows of the 3x4 model-space bone matrix), height = keys.
// Keys are interpolated linearly between the two key matrices (the client slerps the bone quaternions) *.
uniform sampler2D bone_tex : filter_nearest, repeat_disable;
uniform bool animated = false;
uniform int keys = 1;
uniform float loop_keys = 1.0;        // NumKeys, or NumKeys - 1 with LockPositions (ZzzBMD.cpp PlayAnimation)

void mu_bone_rows(int b, float frame, out vec4 r0, out vec4 r1, out vec4 r2) {
	float f = mod(frame, loop_keys);
	int k0 = int(floor(f));
	int k1 = k0 + 1;
	if (k1 >= keys) {
		k1 = 0;
	}
	float t = f - floor(f);
	int x = b * 3;
	r0 = mix(texelFetch(bone_tex, ivec2(x, k0), 0), texelFetch(bone_tex, ivec2(x, k1), 0), t);
	r1 = mix(texelFetch(bone_tex, ivec2(x + 1, k0), 0), texelFetch(bone_tex, ivec2(x + 1, k1), 0), t);
	r2 = mix(texelFetch(bone_tex, ivec2(x + 2, k0), 0), texelFetch(bone_tex, ivec2(x + 2, k1), 0), t);
}

vec3 mu_xf_point(vec4 r0, vec4 r1, vec4 r2, vec3 v) {
	return vec3(dot(r0.xyz, v) + r0.w, dot(r1.xyz, v) + r1.w, dot(r2.xyz, v) + r2.w);
}

vec3 mu_xf_dir(vec4 r0, vec4 r1, vec4 r2, vec3 v) {
	return vec3(dot(r0.xyz, v), dot(r1.xyz, v), dot(r2.xyz, v));
}

// ---------------------------------------------------------------- blend light expressions (BlendMeshLight)
// mode 0: constant a; 1: rand a..b per tick (rand()%N * 0.1 steps); 2: c + b * sin((WT_ms + phase) * a)
float mu_blend_light(vec4 e, float mode, float t, float seed, float phase) {
	if (mode < 0.5) {
		return e.x;
	} else if (mode < 1.5) {
		return mix(e.x, e.y, mu_hash(vec2(floor(t * 25.0), seed)));
	}
	return e.z + e.y * sin((t * 1000.0 + phase) * e.x);
}
