// MU additive meshes (black-backed glow textures, glBlendFunc(ONE, ONE)): lightning planes, staff glow, skill FX.
// Optional sprite-sheet animation (cols x rows frames, mesh UVs cover one frame) and brightness pulse.
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled;
#include "res://shaders/mu_gamma.gdshaderinc"

uniform sampler2D tex : filter_linear, repeat_enable;
uniform float glow = 1.0;
uniform float pulse_hz = 0.0;
uniform ivec2 frames = ivec2(1, 1);
uniform float frame_fps = 0.0;

void fragment() {
	ALPHA = 0.0;  // additive light: premultiplied with alpha 0 adds colour without covering a transparent window
	vec2 uv = UV;
	if (frame_fps > 0.0) {
		int n = frames.x * frames.y;
		int f = int(TIME * frame_fps) % n;
		uv += vec2(float(f % frames.x) / float(frames.x), float(f / frames.x) / float(frames.y));
	}
	float g = glow;
	if (pulse_hz > 0.0) {
		g *= 0.7 + 0.3 * sin(TIME * 6.2831853 * pulse_hz);
	}
	ALBEDO = mu_out(texture(tex, uv).rgb * g);
}
