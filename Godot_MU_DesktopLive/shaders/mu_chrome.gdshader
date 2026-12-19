// MU Online item-level shine pass (BMD::RenderMesh with RENDER_CHROME* | RENDER_BRIGHT), drawn additively
// (EnableAlphaBlend = glBlendFunc(ONE, ONE)) on top of the base pass. UVs come from the model-space normal
// (NormalTransform: rotated into MU world space, so the shine is world-fixed) and WorldTime exactly as in ZzzBMD.cpp; colour = BodyLight set by PartObjectColor / PartObjectColor2.
//   mode 0 = RENDER_CHROME  : Chrome01 (linear, repeat)   u = n.z*0.5 + wave,   v = n.y*0.5 + wave*2
//   mode 1 = RENDER_CHROME4 : Chrome02 (nearest, clamp)   light = (cos t, sin 2t, 1)
//   mode 2 = RENDER_METAL   : Shiny01  (linear, clamp)    u = n.z*0.5 + 0.2,    v = n.y*0.5 + 0.5
//   mode 3 = RENDER_CHROME2 : Chrome02 (nearest, clamp)   u = (n.z+n.x)*0.8 + wave2*2, v = (n.y+n.x) + wave2*3
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, depth_test_default, cull_disabled, shadows_disabled;
#include "res://shaders/mu_gamma.gdshaderinc"

uniform int mode = 0;
uniform vec3 color = vec3(1.0);               // BodyLight of the pass
uniform float intensity = 1.0;                // 0 disables (used for the on/off toggle)
uniform sampler2D chrome_tex : filter_linear, repeat_enable;   // Effect/Chrome01
uniform sampler2D chrome2_tex : filter_nearest, repeat_disable; // Effect/Chrome02
uniform sampler2D shiny_tex : filter_linear, repeat_disable;    // Effect/Shiny01
uniform float time_offset = 0.0;
uniform bool use_mask = false;                // the mesh is alpha-masked: no light where its texture is cut away
uniform sampler2D mask_tex : filter_linear, repeat_enable;
uniform bool mask_invert = false;             // light only where the texture is cut away: a pass drawn BEFORE the
                                              // alpha-tested texture pass, which covers it elsewhere (Wings of Darkness)

varying vec2 v_uv;

void vertex() {
	vec3 n = mu_world_dir(normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz));  // MU world space (ZzzBMD.cpp:273)
	float wt = (TIME + time_offset) * 1000.0;    // WorldTime in ms
	float wave = mod(floor(wt), 10000.0) * 0.0001;
	float wave2 = mod(floor(wt), 5000.0) * 0.00024 - 0.4;
	vec3 light = vec3(cos(wt * 0.001), sin(wt * 0.002), 1.0);
	if (mode == 1) {
		float d = dot(n, light);
		v_uv = vec2(d + n.y * 0.5 + light.y * 3.0, 1.0 - d - (n.z * 0.5 + wave * 3.0));
	} else if (mode == 2) {
		v_uv = vec2(n.z * 0.5 + 0.2, n.y * 0.5 + 0.5);
	} else if (mode == 3) {
		v_uv = vec2((n.z + n.x) * 0.8 + wave2 * 2.0, (n.y + n.x) + wave2 * 3.0);
	} else {
		v_uv = vec2(n.z * 0.5 + wave, n.y * 0.5 + wave * 2.0);
	}
}

void fragment() {
	if (use_mask && (texture(mask_tex, UV).a < 0.25) != mask_invert) {
		discard;
	}
	ALPHA = 0.0;  // additive light: premultiplied with alpha 0 adds colour without covering a transparent window
	vec3 t;
	if (mode == 1 || mode == 3) {
		t = texture(chrome2_tex, v_uv).rgb;
	} else if (mode == 2) {
		t = texture(shiny_tex, v_uv).rgb;
	} else {
		t = texture(chrome_tex, v_uv).rgb;
	}
	ALBEDO = mu_out(t * color * intensity);
}
