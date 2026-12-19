// MU additive meshes (black-backed glow textures, glBlendFunc(ONE, ONE)): lightning planes, staff glow, skill FX.
// Optional sprite-sheet animation (cols x rows frames, mesh UVs cover one frame) and brightness pulse.
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled;
#include "res://shaders/mu_gamma.gdshaderinc"

uniform sampler2D tex : filter_linear, repeat_enable;
uniform float glow = 1.0;
uniform float pulse_hz = 0.0;
uniform ivec2 frames = ivec2(1, 1);
uniform int frame_count = 0;     // 0 = frames.x*frames.y; otherwise e.g. 15 frames in a 4x4 sheet
uniform float frame_fps = 0.0;
uniform vec2 scroll_speed = vec2(0.0);   // UV/s for streaming effect strips (alpha_line, blur, lightning)
uniform vec3 tint = vec3(1.0);
uniform vec3 tint_b = vec3(0.0);         // second tint for the excellent orange<->blue swing
uniform float tint_pulse_hz = 0.0;
// Item looks of the client (Effects.json valuesBefore, drawn as BMD BlendMesh):
uniform vec3 glow_wave = vec3(0.0);      // glowStrength "wave": from, to, seconds per cycle (0 = off)
uniform vec2 glow_random = vec2(-1.0);   // glowStrength "random": from, to, step 0.1, new value each tick (x < 0 = off)
uniform vec3 glow_bounce = vec3(0.0);    // from + (to - from) * |sin(pi * t / seconds)| (client absf(sinf(WorldTime * k))), z = 0 off
uniform vec2 uv_random = vec2(0.0);      // scrollU/V "random" 0..max, step 0.1, new value each tick
uniform vec2 u_bounce = vec2(0.0);       // BlendMeshTexCoordU = x * |sin(y * t)| (+15 decoration rgb_mix pass)
uniform bool use_alpha = false;         // RGBA sprite (flames on a transparent sheet): weight the colour by its alpha
uniform sampler2D mask_tex : filter_linear, repeat_enable;   // bright pass over an alpha-tested mesh: its texture,
uniform bool use_mask = false;          // drawn only where that mesh is (alpha test 0.25 like the base pass)
// Weapon bright passes of ZzzObject.cpp (MuWeaponFx.MESH_PASSES): a texture swept across the mesh UVs, e.g. the
// energy band of Grand Viper Staff: offset = mix(from, to, fract(t / seconds)) added to U (and V when w == 0).
uniform vec4 uv_ramp = vec4(0.0);       // from, to, seconds (0 = off), w: 0 = U and V, 1 = U only, 2 = V only
uniform bool clamp_uv = false;          // GL_CLAMP texture (energy01, Chrome06/07): edge texel outside 0..1

float tick_hash(float n) { return fract(sin(n * 12.9898 + 78.233) * 43758.5453); }
float tick_step(float from, float to, float n) {   // random value in [from, to] on a 0.1 grid
	return from + floor(tick_hash(n) * ((to - from) / 0.1 + 1.0)) * 0.1;
}

void fragment() {
	if (use_mask && texture(mask_tex, UV).a <= 0.25) {
		discard;
	}
	ALPHA = 0.0;  // additive light: premultiplied with alpha 0 adds colour without covering a transparent window
	float tick = floor(TIME * 25.0);   // the client's 25 logic ticks a second
	vec2 uv = UV + scroll_speed * TIME;
	if (uv_random.x > 0.0) uv.x += tick_step(0.0, uv_random.x, tick + 17.0);
	if (uv_random.y > 0.0) uv.y += tick_step(0.0, uv_random.y, tick + 41.0);
	uv.x += u_bounce.x * abs(sin(u_bounce.y * TIME));
	if (uv_ramp.z > 0.0) {
		float o = mix(uv_ramp.x, uv_ramp.y, fract(TIME / uv_ramp.z));
		if (uv_ramp.w < 1.5) uv.x += o;
		if (uv_ramp.w < 0.5 || uv_ramp.w > 1.5) uv.y += o;
	}
	if (clamp_uv) uv = clamp(uv, vec2(0.0), vec2(1.0));
	if (frame_fps > 0.0) {
		int n = frame_count > 0 ? frame_count : frames.x * frames.y;
		int f = int(TIME * frame_fps) % n;
		uv += vec2(float(f % frames.x) / float(frames.x), float(f / frames.x) / float(frames.y));
	}
	float g = glow;
	if (pulse_hz > 0.0) {
		g *= 0.7 + 0.3 * sin(TIME * 6.2831853 * pulse_hz);
	}
	if (glow_wave.z > 0.0) {
		g *= mix(glow_wave.x, glow_wave.y, 0.5 + 0.5 * sin(TIME * 6.2831853 / glow_wave.z));
	}
	if (glow_bounce.z > 0.0) {
		g *= mix(glow_bounce.x, glow_bounce.y, abs(sin(3.14159265 * TIME / glow_bounce.z)));
	}
	if (glow_random.x >= 0.0) {
		g *= tick_step(glow_random.x, glow_random.y, tick);
	}
	vec3 tc = tint;
	if (tint_pulse_hz > 0.0) {
		tc = mix(tint, tint_b, 0.5 + 0.5 * sin(TIME * 6.2831853 * tint_pulse_hz));
	}
	vec4 c = texture(tex, uv);
	ALBEDO = mu_fx(mu_out(c.rgb * (use_alpha ? c.a : 1.0) * g * tc));
}
