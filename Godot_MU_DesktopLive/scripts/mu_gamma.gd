## MU client colour space switch (see shaders/mu_gamma.gdshaderinc).
## The client draws with OpenGL 1.x into an 8-bit framebuffer without sRGB conversion: lighting multiplies and
## glBlendFunc(ONE, ONE) adds raw texture bytes. Godot blends in linear light and encodes to sRGB at the end,
## which makes additive glow (chrome passes, skill effects) much dimmer than in the client.
## set_client_gamma(env, true): MU shaders output raw values (blending on raw values like the client) and the
## Environment gets an sRGB->linear colour-correction LUT that cancels Godot's final linear->sRGB encoding.
## Anything else drawn in 3D under that Environment (plain StandardMaterial3D, background colour, monster shaders that
## do not use mu_out()) then looks darker: pass its colours through raw_color(), or include the .gdshaderinc.
class_name MuGamma
extends RefCounted

const INCLUDE := "#include \"res://shaders/mu_gamma.gdshaderinc\"\n"
static var _lut: ImageTexture
static var enabled := false


## Turns client-style gamma blending on/off for every MU shader and sets the Environment's LUT.
static func set_client_gamma(env: Environment, on: bool) -> void:
	enabled = on
	RenderingServer.global_shader_parameter_set("mu_gamma_blend", on)
	if env == null:
		return
	env.adjustment_enabled = on
	env.adjustment_color_correction = lut() if on else null


## 1D LUT (256 x 1, float): sRGB-encoded value -> linear value, i.e. the inverse of Godot's output encoding.
static func lut() -> ImageTexture:
	if _lut == null:
		var img := Image.create(256, 1, false, Image.FORMAT_RGBF)
		for i in 256:
			var v := Color(i / 255.0, i / 255.0, i / 255.0).srgb_to_linear()
			img.set_pixel(i, 0, v)
		_lut = ImageTexture.create_from_image(img)
	return _lut


## A colour meant as raw client bytes (or as it should appear on screen) for plain Godot materials /
## backgrounds: under client gamma the LUT darkens everything, so pre-encode it.
static func raw_color(c: Color) -> Color:
	return c.linear_to_srgb() if enabled else c


## Makes an inline FX shader source gamma-aware: raw texture sampling (no source_color), mu_out() on ALBEDO.
static func patch(code: String) -> String:
	if code.contains("mu_out("):
		return code
	code = code.replace("source_color, ", "").replace(": source_color;", ";")
	var head := code.find("render_mode")
	var i := code.find(";", head if head >= 0 else code.find("shader_type")) + 1
	code = code.substr(0, i) + "\n" + INCLUDE + code.substr(i)
	var re := RegEx.create_from_string("ALBEDO\\s*=\\s*([^;]+);")
	return re.sub(code, "ALBEDO = mu_out($1);", true)
