// MU Online base pass (BMD::RenderMesh RENDER_TEXTURE): texel * clamp(BodyLight * Luminosity), no PBR.
// Client sources (sven-n/MuMain 2f5e176, Source Main 5.2):
//  - ZzzBMD.cpp:178/195-210  HighLight = true -> light vector (1.3, 0, 2) in MU WORLD space (not normalised).
//  - ZzzBMD.cpp:274-281      Luminosity = dot(worldNormal, light) * 0.8 + 0.4, min 0.2 (no upper clamp).
//  - ZzzBMD.cpp:1157,1469    glColor3fv(BodyLight * Luminosity) per vertex; GL clamps vertex colours to [0, 1].
//  - ZzzObject.cpp:10206-10290 BodyLight per item level (set by mu_character.gd); +3..+6 pulse with g_Luminosity
//    = sin(WorldTime * 0.004) * 0.15 + 0.6 (ZzzScene.cpp:2794).
//  - Textures: level 0 only, GL_LINEAR, no mipmaps (GlobalBitmap.cpp); alpha test GL_GREATER 0.25 (ZzzOpenglUtil.cpp:665).
shader_type spatial;
// Opaque meshes are one-sided: the client culls back faces unless it alpha-tests (DisableAlphaBlend -> EnableCullFace,
// EnableAlphaTest -> DisableCullFace, ZzzOpenglUtil.cpp); drawing the inside made armour joints look hollow.
render_mode unshaded, cull_front, depth_draw_opaque;   // the converted meshes wind the other way: cull_front drops their back faces
#include "res://shaders/mu_base.gdshaderinc"
