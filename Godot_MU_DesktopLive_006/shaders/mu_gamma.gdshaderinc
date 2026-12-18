// MU client colour space. The client (OpenGL 1.x, 8-bit RGB framebuffer, no sRGB conversion) multiplies and blends
// raw texture bytes: glColor * texel, glBlendFunc(ONE, ONE) adds the raw values. Our shaders sample textures raw
// (no source_color), compute exactly that in "gamma space" and hand the result to mu_out():
//  - mu_gamma_blend = false: output srgb->linear(result); Godot's linear->sRGB output gives the raw value back,
//    so every opaque pass matches the client exactly; additive layers are summed in linear light (dimmer).
//  - mu_gamma_blend = true (MuGamma.set_client_gamma): output the raw value; blending then happens on raw values
//    like the client, and the Environment's colour-correction LUT (sRGB->linear) cancels Godot's output encoding.
global uniform bool mu_gamma_blend;
// Bloom feed of light-emitting passes (MuCharacter additive meshes, sprites, wing particles), set by the viewer's
// "bloom" setting (0 = off). The viewer's Environment glows only above 1.0, which opaque passes never reach
// (texel x light, clamped); mu_fx() pushes the brightest texels of a light pass past it so they get a soft halo,
// like the bloom of the newer clients, while dim parts of the same pass are left as they are.
global uniform float mu_fx_bloom;

vec3 mu_out(vec3 g) {
	if (mu_gamma_blend) {
		return g;
	}
	g = max(g, vec3(0.0));
	return mix(pow((g + vec3(0.055)) * (1.0 / 1.055), vec3(2.4)), g * (1.0 / 12.92), lessThan(g, vec3(0.04045)));
}

// Godot world direction -> MU world axes. The default camera looks along Godot -Z like the client's camera
// (CameraAngle[2] = -45, ZzzScene.cpp): MU +X = Godot (0.707, 0, 0.707), MU +Y = (0.707, 0, -0.707), MU +Z = up.
vec3 mu_world_dir(vec3 g) {
	return vec3((g.x + g.z) * 0.70710678, (g.x - g.z) * 0.70710678, g.y);
}

// out = mu_out() of a light pass -> same colour, its bright texels raised above the glow threshold (see mu_fx_bloom).
vec3 mu_fx(vec3 c) {
	if (mu_fx_bloom <= 0.0) {
		return c;
	}
	float m = max(c.r, max(c.g, c.b));
	return c * (1.0 + mu_fx_bloom * smoothstep(0.3, 1.0, m));
}
