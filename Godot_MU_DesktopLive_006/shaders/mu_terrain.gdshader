// MU terrain (classic ZzzLodTerrain.cpp RenderTerrainFace / FaceTexture / RenderFace*), one draw per chunk.
// Vertex: VERTEX = MU corner (x*100, y*100, h); UV = corner tile coords (x, y); COLOR = BackTerrainLight rgb + corner alpha;
// CUSTOM0 = (layer-1 array index, layer-2 array index or -1, flags, caustic) of the cell (x, y) (TerrainIndex1).
// flags: 2 = layer 1 is water (tile 5: WaterMove + wind wobble), 4 = layer 2 also water, 8 = Atlans caustics,
//        16 = layer 1 alpha-tested tile, 32 = layer 2 alpha-tested tile.
// out = (layer1 blended with layer2 by the interpolated vertex alpha when > 0.25) * (BackTerrainLight + dynamic lights)
// [+ Atlans: wt caustic frame * alpha, additive]. Unshaded; colours are raw client values (mu_out).
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_opaque, shadows_disabled;
#include "res://shaders/mu_gamma.gdshaderinc"
#include "res://shaders/mu_terrain_common.gdshaderinc"

uniform sampler2DArray tiles : filter_nearest_mipmap, repeat_enable;
uniform vec4 tile_rep[32];                 // per array layer: (64/width, 64/height) of the ORIGINAL texture
uniform sampler2DArray water_tex : filter_linear_mipmap, repeat_enable;   // BITMAP_WATER 32 frames (Atlans)
uniform float water_period = 20.0;         // WaterMove = (WT % (period*1000)) / (period*1000)
uniform float wind_x = 5.0;                // TerrainGrassWind = sin(WindSpeed + x * wind_x) * 10

varying vec3 v_light;
varying float v_alpha;
varying vec2 v_uv1;
varying vec2 v_uv2;
varying vec2 v_uvc;
varying flat vec4 v_cell;

void vertex() {
	vec2 tile = UV;
	vec4 cell = CUSTOM0;
	v_cell = cell;
	int f = int(cell.z + 0.5);
	float t = TIME;
	v_light = min(COLOR.rgb + mu_dyn_light(tile, t), vec3(1.0));
	v_alpha = COLOR.a;
	float wm = fract(t / water_period);
	float wobble = sin(t * 2.0 + tile.x * wind_x) * 10.0 * 0.002;
	v_uv1 = tile * tile_rep[int(cell.x + 0.5)].xy;
	if ((f & 2) != 0) {
		v_uv1 += vec2(wm, wobble);
	}
	v_uv2 = vec2(0.0);
	if (cell.y > -0.5) {
		v_uv2 = tile * tile_rep[int(cell.y + 0.5)].xy;
		if ((f & 4) != 0) {
			v_uv2 += vec2(wm, wobble);
		}
	}
	v_uvc = tile * 0.25;                   // FaceTexture(Scale = true): 16 / 64-px frame
}

void fragment() {
	int f = int(v_cell.z + 0.5);
	vec4 c1 = texture(tiles, vec3(v_uv1, v_cell.x));
	vec3 col = c1.rgb;
	bool hole = (f & 16) != 0 && c1.a <= 0.25;
	if (v_cell.y > -0.5) {
		vec4 c2 = texture(tiles, vec3(v_uv2, v_cell.y));
		float a = v_alpha * c2.a;
		if (a > 0.25) {                     // RenderFaceAlpha: EnableAlphaTest (GREATER 0.25) + SRC_ALPHA blend
			col = hole ? c2.rgb : mix(col, c2.rgb, a);
			hole = false;
		}
	}
	if (hole) {
		discard;
	}
	col *= v_light;
	if ((f & 8) != 0) {                     // RenderFaceBlend: additive ONE,ONE, vertex colour = alpha (grey)
		float fr = mod(floor(TIME * 25.0), 32.0);
		col += texture(water_tex, vec3(v_uvc, fr)).rgb * v_alpha;
	}
	ALBEDO = mu_out(min(col, vec3(1.0)));
}
