shader_type spatial;
render_mode cull_disabled, specular_schlick_ggx;

// The lake surface. Two sheets share this shader: a fine grid that follows
// the camera and carries the waves (near_grid on), and one huge flat sheet
// for the rest of the lake, which leaves a hole where the fine grid is.
// The water shows only over the lake itself, read from the surface kinds in
// the baked terrain pictures (kind 5 is lake), so low ground beyond the lake
// stays dry, except where a tsunami has pushed the water up over the land.
//
// The waves are four swells travelling with the wind; weather.gd works out
// the same heights for the buoyancy, so boats ride what is drawn.

#include "res://shaders/water.gdshaderinc"
