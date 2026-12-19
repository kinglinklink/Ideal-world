shader_type spatial;
// The first pass of a see-through part with effects on Medium and up
// (Build 62; part_tint.gdshader on Low): what is behind, seen through the
// part a little bent, as glass and acrylic do, and tinted by its colour.
// part_shine.gdshader draws the reflections on top. Reading what is behind
// costs a copy of the screen once a frame, hence not on Low.
render_mode blend_mix, depth_draw_never, cull_back, unshaded, shadows_disabled;

uniform vec4 albedo : source_color = vec4(1.0);
uniform float clarity = 1.0;       // 1 the colour as picked; less is murkier
uniform float bend = 0.02;         // how far the view behind shifts, as a share of the screen, face on to a 1 m pane
uniform sampler2D behind : hint_screen_texture, filter_linear_mipmap, repeat_disable;

void fragment() {
	// Toward the edges of a pane, and through thicker ones, the view behind
	// shifts more: the tilt of the surface to the eye, over the distance.
	vec2 shift = NORMAL.xy * bend / max(-VERTEX.z * 0.25, 1.0);
	vec3 through = textureLod(behind, clamp(SCREEN_UV - shift, vec2(0.0), vec2(1.0)), 0.0).rgb;
	ALBEDO = through * albedo.rgb * clarity;
	ALPHA = 1.0;
}
