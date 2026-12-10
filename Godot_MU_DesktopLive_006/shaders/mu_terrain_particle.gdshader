// Stateless GPU particles for MU map effects (no CPU work per frame). MultiMesh of size-1 quads in MU space:
// instance transform origin = emitter position, INSTANCE_CUSTOM = (slot, seed, 0, 0). Every slot replays a
// randomised life cycle derived from hash(slot, cycle), approximating the client's per-tick rand() spawning.
// kind 0 fire  : CreateFire(0) -> BITMAP_FIRE (Effect/Fire01.jpg 4-frame strip), 1/2 spawn chance per tick, life 24 ticks,
//                SubType rand 0..3, scale rand[1.28,1.91] - 0.04/tick, z += Gravity*10 with Gravity += 0.004/tick,
//                size 64*scale (width*0.25 of the strip), brightness LifeTime/24*, additive (ZzzEffectParticle.cpp:396-415, 4564-4577, 9142-9160)
// kind 1 leaf  : Lorencia/Noria leaves (alpha-tested tumbling 3x3 plane, World leaf01.tga), drifting with the wind toward -X *
// kind 2 snow  : Devias snow, camera-facing additive sprite (Scale 5 / 10), falling 8..23 u/tick tilted 30 deg
// kind 3 mote  : Atlans additive leaf01.jpg planes (Blend::Glow) drifting slowly
// kind 4 bubble: Atlans bubble emitter (type 22), drop01.jpg 3x3 atlas (0.25 cells), rising, on/off every 4 s *
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled, skip_vertex_transform;
#include "res://shaders/mu_gamma.gdshaderinc"
#include "res://shaders/mu_terrain_common.gdshaderinc"

uniform sampler2D tex : filter_linear, repeat_disable;
uniform int kind = 0;
uniform bool alpha_test = false;            // leaves: Blend::AlphaTest (alpha > 0.25) instead of additive
uniform vec3 box_min = vec3(-800.0, -500.0, 50.0);
uniform vec3 box_size = vec3(1600.0, 1400.0, 300.0);
uniform float period_ticks = 24.0;

varying vec3 v_col;
varying vec2 v_uv;
varying float v_alpha;

vec3 h3(float a, float b) {
	return vec3(mu_hash(vec2(a, b)), mu_hash(vec2(b + 3.1, a + 7.7)), mu_hash(vec2(a * 1.3 + 11.0, b * 0.7 + 5.0)));
}

void vertex() {
	float slot = INSTANCE_CUSTOM.x;
	float seed = INSTANCE_CUSTOM.y;
	float tick = TIME * 25.0 + seed * 97.0;
	float ph = (tick + slot * (period_ticks / max(1.0, INSTANCE_CUSTOM.z))) / period_ticks;
	float cyc = floor(ph);
	float age = fract(ph) * period_ticks;
	vec3 r = h3(cyc + slot * 13.0, seed + slot * 0.61);
	vec3 r2 = h3(cyc * 1.7 + slot, seed * 3.3 + 1.0);
	vec3 p = vec3(0.0);
	float size = 1.0;
	float rot = r.z * 6.2831;
	v_col = vec3(1.0);
	v_alpha = 1.0;
	v_uv = UV;
	bool alive = true;
	bool facing = true;
	vec3 plane_axis = vec3(0.0);
	if (kind == 0) {
		alive = r2.x < 0.5;
		float sub = floor(r2.y * 4.0);
		float life = period_ticks - age;
		float sc = 1.0;
		if (sub < 0.5) {
			sc = 1.28 + r.y * 0.63 - 0.04 * age;
		} else if (sub < 1.5) {
			sc = 0.1 + r.y * 0.03;
		}
		p = (r - 0.5) * 16.0;
		p.z += 10.0 * 0.004 * age * (age + 1.0) * 0.5;
		size = 64.0 * max(sc, 0.0);
		float frame = clamp(floor(age / 6.0), 0.0, 3.0);
		v_uv = vec2((UV.x + frame) * 0.25, UV.y);
		v_col = vec3(life / 24.0);
	} else if (kind == 1 || kind == 3) {
		p = box_min + r * box_size;
		vec3 v = kind == 1 ? vec3(-(6.4 + r2.x * 6.3), (r2.y - 0.5) * 3.2, (r2.z - 0.5) * 3.2)
				: vec3((r2.x - 0.5) * 3.2, (r2.y - 0.5) * 3.2, (r2.z - 0.5) * 1.6);
		p += v * age + vec3(sin(age * 0.11 + r.x * 9.0), cos(age * 0.13 + r.y * 7.0), sin(age * 0.09 + r.z * 5.0)) * 12.0;
		size = 8.0;
		facing = false;
		plane_axis = normalize(r2 - 0.5 + vec3(0.0, 0.0, 0.3));
		rot = r.z * 6.2831 + age * (r2.y - 0.5) * 0.11;
		float fade = clamp((period_ticks - age) / 20.0, 0.0, 1.0) * clamp(age / 5.0, 0.0, 1.0);
		v_col = vec3(kind == 3 ? fade : 1.0);
		v_alpha = fade;
	} else if (kind == 2) {
		p = box_min + r * box_size;
		float sp = 8.0 + r2.x * 15.0;
		p += vec3(0.0, -0.5, -0.866) * sp * age + vec3(sin(age * 0.2 + r.x * 9.0), cos(age * 0.17 + r.y * 5.0), 0.0) * 6.0;
		size = r2.y < 0.1 ? 10.0 : 5.0;
		float fall = box_size.z / max(sp * 0.866, 1.0);
		alive = age < fall + 20.0;
		v_col = vec3(clamp(1.0 - (age - fall) / 20.0, 0.0, 1.0));
		rot = 0.0;
	} else if (kind == 4) {
		alive = mod(floor(TIME * 2.5 + seed), 2.0) > 0.5 && r2.x < 0.6;
		p = vec3((r.x - 0.5) * 30.0, (r.y - 0.5) * 30.0, 0.0);
		p.z += (10.0 + r2.y * 19.0) * 2.5 * 0.4 * age;
		p.xy += vec2(sin(age * 0.5 + r.z * 6.0), cos(age * 0.4 + r.x * 6.0)) * 4.0;
		size = 16.0 + r2.z * 12.0;
		float fr = mod(floor(age * 0.5), 9.0);
		v_uv = vec2((UV.x + mod(fr, 3.0)) * 0.25, (UV.y + floor(fr / 3.0)) * 0.25);
		v_col = vec3(0.8);
	}
	if (!alive) {
		size = 0.0;
	}
	vec2 q = VERTEX.xy;
	q = vec2(q.x * cos(rot) - q.y * sin(rot), q.x * sin(rot) + q.y * cos(rot)) * size;
	vec4 vp;
	if (facing) {
		vp = MODELVIEW_MATRIX * vec4(p, 1.0);
		vp.xy += q * 0.01;
	} else {
		vec3 a = normalize(cross(plane_axis, vec3(0.0, 0.0, 1.0)) + vec3(1e-4, 0.0, 0.0));
		vec3 b = cross(plane_axis, a);
		vp = MODELVIEW_MATRIX * vec4(p + a * q.x + b * q.y, 1.0);
	}
	VERTEX = vp.xyz;
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	vec4 c = texture(tex, v_uv);
	if (alpha_test) {
		if (c.a * v_alpha <= 0.25) {
			discard;
		}
		ALBEDO = mu_out(c.rgb);
		ALPHA = 1.0;
	} else {
		ALBEDO = mu_out(c.rgb * v_col);
		ALPHA = 0.0;
	}
}
