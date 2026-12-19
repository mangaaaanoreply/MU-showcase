// MU monster body (BMD::RenderMesh RENDER_TEXTURE). Lit vertices: BodyLight * max(0.2, dot(n_world, L)*0.8 + 0.4)
// with L = (1.3, 0, 2) in MU world space, not normalised (ZzzBMD.cpp:697, 909-913; ModelLight.cpp:21), packed
// to [0, 1]. MU world (x, y, z-up) = Godot (x, -z, y), so L = (1.3, 2, 0) here. Alpha test > 0.25 (GL:608).
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform vec3 body_light = vec3(1.0);
uniform vec3 mu_light = vec3(1.3, 2.0, 0.0);
uniform bool alpha_mask = false;                     // .tga skins with alpha
uniform bool lit = true;                             // false: unlit (Models.json "light": false, StreamMesh)
uniform float alpha = 1.0;
uniform float alpha_cutoff = 0.25;
uniform vec2 uv_scroll = vec2(0.0);                  // texture coordinate scroll per second (StreamMesh)

varying float v_lum;

void vertex() {
	vec3 n = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_lum = lit ? max(0.2, dot(n, mu_light) * 0.8 + 0.4) : 1.0;
}

void fragment() {
	vec4 c = texture(albedo_tex, UV + uv_scroll * TIME);
	ALBEDO = c.rgb * clamp(body_light * v_lum, vec3(0.0), vec3(1.0));
#ifdef MU_FADE
	ALPHA = (alpha_mask ? c.a : 1.0) * alpha;
	if (alpha_mask && c.a < alpha_cutoff) { discard; }
#else
	if (alpha_mask) {
		ALPHA = c.a;
		ALPHA_SCISSOR_THRESHOLD = alpha_cutoff;
	}
#endif
}
