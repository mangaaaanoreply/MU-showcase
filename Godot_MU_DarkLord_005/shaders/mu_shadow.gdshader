// MU character / monster ground shadow (BMD::RenderBodyShadow): the skinned model again, every vertex sheared
// away from the light and flattened onto the ground, drawn untextured in black.
// Client (sven-n/MuMain 2f5e176): ZzzBMD.cpp:2415-2466
//   P = V - BodyOrigin;  P.x += P.z * (P.x + sx) / (P.z - sy);  P.z = 5;  P += BodyOrigin   (sx 2000, sy 4000 cm)
// The shear acts along MU world +X, so the shadow falls towards -X (screen up-left under the client camera).
// Here: Godot metres (sx 20, sy 40), the axis is MU +X mapped like mu_world_dir() = Godot (0.707, 0, 0.707),
// optionally turned by axis_deg. Overlapping triangles (and overlapping actors) darken once: the stencil lets
// only the first shadow fragment of a pixel through (the modern client does the same with a MIN-blended mask).
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, world_vertex_coords, fog_disabled;
stencil_mode read, write, compare_not_equal, 77;

uniform vec3 origin = vec3(0.0);       // BodyOrigin: the actor's feet (Godot world)
uniform float ground_y = 0.0;
uniform float lift = 0.004;            // client: terrain + 5 cm; small here to sit just above the ground
uniform float shear_x = 20.0;          // sx 2000 cm (2500 in Battle Castle)
uniform float shear_h = 40.0;          // sy 4000 cm
uniform float axis_deg = 0.0;          // extra turn of the shear axis around Y (0 = client direction)
uniform float alpha = 1.0;           // client: opaque black (ZzzObject.cpp:9361-9362); Atlans 0.2
uniform vec3 color = vec3(0.0);

void vertex() {
	float a = radians(-45.0 + axis_deg);   // MU +X in Godot = (cos 45, 0, sin 45) -> angle -45 about Y
	vec2 axis = vec2(cos(a), -sin(a));
	vec3 rel = VERTEX - origin;
	float h = rel.y;
	float along = dot(rel.xz, axis);
	float shift = h * (along + shear_x) / (h - shear_h);
	rel.xz += axis * shift;
	VERTEX = vec3(origin.x + rel.x, ground_y + lift, origin.z + rel.z);
}

void fragment() {
	ALBEDO = color;
	ALPHA = alpha;
}
