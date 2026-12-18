// Shared body of mu_base.gdshader (one-sided, opaque meshes) and mu_base_twosided.gdshader (alpha-tested meshes).
#include "res://shaders/mu_gamma.gdshaderinc"

uniform sampler2D albedo_tex : filter_linear, repeat_enable;
uniform vec3 body_light = vec3(1.0);          // BodyLight (scene light x level factor), set by mu_character.gd
uniform vec3 mu_light = vec3(1.3, 0.0, 2.0);  // MU world space light vector (HighLight)
uniform bool level_pulse = false;             // +3..+6: BodyLight *= g_Luminosity
uniform bool alpha_mask = false;              // textures with alpha (wing feathers, hair)
uniform float alpha_cutoff = 0.25;

varying vec3 v_col;
#ifdef MU_TWO_SIDED
// Two-sided meshes: the newer clients light the back of a sheet (wing membranes, capes) with its flipped normal,
// so a sheet seen from behind is not stuck at the dark side of the front's lighting.
varying vec3 v_col_back;
#endif

void vertex() {
	vec3 n = mu_world_dir(normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz));
	float d = dot(n, mu_light) * 0.8;
	vec3 body = body_light;
	if (level_pulse) {
		body *= sin(TIME * 4.0) * 0.15 + 0.6;
	}
	v_col = min(body * max(d + 0.4, 0.2), vec3(1.0));
#ifdef MU_TWO_SIDED
	v_col_back = min(body * max(0.4 - d, 0.2), vec3(1.0));
#endif
}

void fragment() {
	vec4 c = texture(albedo_tex, UV);
	if (alpha_mask) {
		ALPHA = c.a;
		ALPHA_SCISSOR_THRESHOLD = alpha_cutoff;
	}
	vec3 col = v_col;
#ifdef MU_TWO_SIDED
	// The converted meshes wind the other way (mu_base.gdshader culls front): Godot's FRONT_FACING is the MU back.
	if (FRONT_FACING) {
		col = v_col_back;
	}
#endif
	ALBEDO = mu_out(c.rgb * col);
}
