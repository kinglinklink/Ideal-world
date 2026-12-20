// Build 66 (overhaul package 5): a soft glow round the sun and a few faint
// lens ghosts along the line from it through the middle of the screen,
// added over the picture (camera_fx.gd sets where the sun is and how strong).
shader_type canvas_item;
render_mode blend_add, unshaded;

uniform vec2 sun_uv = vec2(0.5, 0.5);
uniform float strength = 0.0;
uniform float aspect = 1.7778;

float disc(vec2 uv, vec2 centre, float radius, float soft) {
	vec2 d = (uv - centre) * vec2(aspect, 1.0);
	return 1.0 - smoothstep(radius * (1.0 - soft), radius, length(d));
}

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 d = (uv - sun_uv) * vec2(aspect, 1.0);
	float r = length(d);
	// The glow: wide and faint, then a brighter core.
	float glow = exp(-r * 5.5) * 0.22 + exp(-r * 22.0) * 0.35;
	// A thin, faint horizontal streak.
	float streak = exp(-abs(d.y) * 160.0) * exp(-abs(d.x) * 3.0) * 0.08;
	vec3 colour = vec3(1.0, 0.92, 0.78) * (glow + streak);
	// Ghosts mirrored through the middle of the screen.
	vec2 axis = vec2(0.5) - sun_uv;
	colour += vec3(0.55, 0.75, 1.0) * disc(uv, sun_uv + axis * 1.4, 0.035, 0.6) * 0.045;
	colour += vec3(1.0, 0.7, 0.45) * disc(uv, sun_uv + axis * 1.8, 0.08, 0.8) * 0.03;
	colour += vec3(0.6, 1.0, 0.7) * disc(uv, sun_uv + axis * 0.6, 0.02, 0.5) * 0.04;
	colour += vec3(0.8, 0.6, 1.0) * disc(uv, sun_uv + axis * 2.3, 0.14, 0.9) * 0.02;
	COLOR = vec4(colour * strength, 1.0);
}
