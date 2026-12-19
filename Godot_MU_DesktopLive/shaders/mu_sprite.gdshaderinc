// Shared body of mu_sprite.gdshader (additive) and mu_sprite_sub.gdshader (subtractive, CreateSprite SubType 1).
// MU CreateSprite/RenderSprite: camera-facing quad, size = texture width/height * Scale (MU units), rotated in screen.
// Shapes of scale and colour (from -> to over "seconds"):
//   0 bounce: from + (to - from) * |sin(pi * t / seconds)|
//   1 wave:   from + (to - from) * (0.5 + 0.5 * sin(2 pi * t / seconds))
//   2 random: a new value in [from, to] every client tick (25 per second)
// A negative scale (client sin() scales) draws the mirrored quad, i.e. the same size: |scale| is used.
#include "res://shaders/mu_gamma.gdshaderinc"

uniform sampler2D tex : filter_linear, repeat_disable;
uniform vec2 scale_range = vec2(1.5, 1.7);
uniform int scale_shape = 0;
uniform float scale_seconds = -1.0;   // < 0: same as seconds
uniform vec3 color_from = vec3(0.1, 0.1, 0.9);
uniform vec3 color_to = vec3(0.1, 0.1, 0.9);
uniform int color_shape = 0;
uniform float seconds = 1.047197551;
uniform float tex_width_m = 0.64;     // 64 px * 0.01 m per MU unit
uniform float tex_height_m = -1.0;    // < 0: square (tex_width_m)
uniform float rotation_deg = 0.0;     // CreateSprite Rotation
uniform float rotation_speed = 0.0;   // degrees per second ("rotation": {"shape": "scroll"})
uniform float intensity = 1.0;
uniform float seed = 0.0;

varying vec3 v_col;

float spr_hash(float n) { return fract(sin(n * 12.9898 + 78.233) * 43758.5453); }

float spr_shape(int shape, float secs, float salt) {
	if (shape == 1) {
		return 0.5 + 0.5 * sin(6.2831853 * TIME / secs);
	} else if (shape == 2) {
		return spr_hash(floor(TIME * 25.0) + salt);
	}
	return abs(sin(3.14159265 * TIME / secs));
}

void vertex() {
	vec4 center = MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0);
	float salt = seed + dot(NODE_POSITION_WORLD, vec3(13.1, 71.7, 37.3));
	float ss = scale_seconds > 0.0 ? scale_seconds : seconds;
	float s = abs(mix(scale_range.x, scale_range.y, spr_shape(scale_shape, ss, salt)));
	v_col = mix(color_from, color_to, spr_shape(color_shape, seconds, salt + 5.0));
	vec2 size = vec2(tex_width_m, tex_height_m > 0.0 ? tex_height_m : tex_width_m) * s;
	vec2 q = VERTEX.xy * size;
	float r = radians(rotation_deg + rotation_speed * TIME);
	q = vec2(q.x * cos(r) - q.y * sin(r), q.x * sin(r) + q.y * cos(r));
	// billboard: keep the node origin, build the quad in view space
	POSITION = PROJECTION_MATRIX * (center + vec4(q, 0.0, 0.0));
}

void fragment() {
	vec3 c = texture(tex, UV).rgb * v_col * intensity;
#ifdef MU_SPRITE_SUB
	// EnableAlphaBlendMinus: dst * (1 - src); blend_mul keeps the window alpha
	ALBEDO = mu_out(clamp(vec3(1.0) - c, 0.0, 1.0));
#else
	ALPHA = 0.0;  // additive light: premultiplied with alpha 0 adds colour without covering a transparent window
	ALBEDO = mu_fx(mu_out(c));
#endif
}
