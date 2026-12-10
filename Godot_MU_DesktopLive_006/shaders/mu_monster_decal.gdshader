// MU terrain decal (RenderTerrainAlphaBitmap) drawn with Blend::AlphaTest for RGBA bitmaps (ZzzEffectPointer.cpp
// RenderPointers): colour = texture * Light, alpha = texture alpha * Alpha, alpha test > 0.25 (GL:608).
// blend_mix with alpha so the dark blood shows on a transparent desktop window.
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;

uniform sampler2D tex : source_color, filter_linear, repeat_disable;
uniform vec3 color = vec3(1.0);
uniform float alpha = 1.0;

void fragment() {
	vec4 c = texture(tex, UV);
	float a = c.a * alpha;
	if (a <= 0.25) { discard; }
	ALBEDO = c.rgb * clamp(color, 0.0, 1.0);
	ALPHA = a;
}
