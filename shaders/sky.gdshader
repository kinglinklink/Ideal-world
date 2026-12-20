shader_type sky;
// The sky with flat clouds (the clouds setting "flat"): the body is in
// sky.gdshaderinc. sky_clouds.gdshader is the same sky with the volumetric
// clouds and their quarter-resolution pass; daylight.gd swaps between them,
// so the flat sky costs exactly what it did before Build 61.

#include "res://shaders/clouds.gdshaderinc"
#include "res://shaders/sky.gdshaderinc"
