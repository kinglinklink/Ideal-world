shader_type spatial;
render_mode cull_disabled, specular_schlick_ggx;

// The lake with effects on Medium and up (Build 63): the same surface and
// waves as water.gdshader, and what is under it seen through it (see
// water.gdshaderinc). Reading the screen behind costs a copy of it once a
// frame, hence not on Low.

#define DETAILED
#include "res://shaders/water.gdshaderinc"
