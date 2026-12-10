// MU glow mesh (BlendMesh: glBlendFunc(ONE, ONE), unlit, colour = BodyLight * BlendMeshLight, ZzzBMD.cpp:2059-2072,
// 2125-2126) and BRIGHT texture layers. Premultiplied with alpha 0 so it adds light over a transparent window.
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled;

uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_enable;
uniform vec3 color = vec3(1.0);
uniform float glow = 1.0;                 // BlendMeshLight (also clamped to the body alpha)
uniform vec2 uv_scroll = vec2(0.0);       // per second
uniform float pulse = 0.0;                // Hydra: glow * (sin(WorldTime*0.002)*0.3 + 0.5) when 1

void fragment() {
	ALPHA = 0.0;
	float g = glow;
	if (pulse > 0.5) {
		g *= sin(TIME * 2.0) * 0.3 + 0.5;
	}
	ALBEDO = texture(tex, UV + uv_scroll * TIME).rgb * clamp(color * g, vec3(0.0), vec3(1.0));
}
