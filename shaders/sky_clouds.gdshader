shader_type sky;
render_mode use_quarter_res_pass;
// The sky with the volumetric clouds (Build 61, clouds.gd): sky.gdshaderinc
// with the clouds ray-marched at a quarter of the screen's resolution.

#define VOLUMETRIC_CLOUDS
#include "res://shaders/clouds.gdshaderinc"
#include "res://shaders/sky.gdshaderinc"
