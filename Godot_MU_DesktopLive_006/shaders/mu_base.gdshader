// MU Online base pass (BMD::RenderMesh RENDER_TEXTURE): texel * clamp(BodyLight * Luminosity), no PBR.
// Client sources (sven-n/MuMain 2f5e176, Source Main 5.2):
//  - ZzzBMD.cpp:178/195-210  HighLight = true -> light vector (1.3, 0, 2) in MU WORLD space (not normalised).
//  - ZzzBMD.cpp:274-281      Luminosity = dot(worldNormal, light) * 0.8 + 0.4, min 0.2 (no upper clamp).
//  - ZzzBMD.cpp:1157,1469    glColor3fv(BodyLight * Luminosity) per vertex; GL clamps vertex colours to [0, 1].
//  - ZzzObject.cpp:10206-10290 BodyLight per item level (set by mu_character.gd); +3..+6 pulse with g_Luminosity
//    = sin(WorldTime * 0.004) * 0.15 + 0.6 (ZzzScene.cpp:2794).
//  - Textures: level 0 only, GL_LINEAR, no mipmaps (GlobalBitmap.cpp); alpha test GL_GREATER 0.25 (ZzzOpenglUtil.cpp:665).
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_opaque;
#include "res://shaders/mu_gamma.gdshaderinc"

uniform sampler2D albedo_tex : filter_linear, repeat_enable;
uniform vec3 body_light = vec3(1.0);          // BodyLight (scene light x level factor), set by mu_character.gd
uniform vec3 mu_light = vec3(1.3, 0.0, 2.0);  // MU world space light vector (HighLight)
uniform bool level_pulse = false;             // +3..+6: BodyLight *= g_Luminosity
uniform bool alpha_mask = false;              // textures with alpha (wing feathers, hair)
uniform float alpha_cutoff = 0.25;

varying vec3 v_col;

void vertex() {
	vec3 n = mu_world_dir(normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz));
	float lum = max(dot(n, mu_light) * 0.8 + 0.4, 0.2);
	vec3 body = body_light;
	if (level_pulse) {
		body *= sin(TIME * 4.0) * 0.15 + 0.6;
	}
	v_col = min(body * lum, vec3(1.0));
}

void fragment() {
	vec4 c = texture(albedo_tex, UV);
	if (alpha_mask) {
		ALPHA = c.a;
		ALPHA_SCISSOR_THRESHOLD = alpha_cutoff;
	}
	ALBEDO = mu_out(c.rgb * v_col);
}
