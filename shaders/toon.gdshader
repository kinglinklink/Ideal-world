shader_type spatial;
// The player character (player_look.gd): flat colour from the vertex
// colours, lit in hard bands like a cartoon, with a soft rim of light
// round its edge. Works in every renderer.
render_mode cull_back, specular_disabled;

uniform float rim_strength = 0.35;

// Vertex colours are written as ordinary (sRGB) colours, but the renderer
// lights in linear space, so turn them into linear first or they wash out.
vec3 to_linear(vec3 c) {
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(0.04045, c));
}

void fragment() {
	ALBEDO = to_linear(COLOR.rgb);
	ROUGHNESS = 1.0;
}

void light() {
	float facing = dot(NORMAL, LIGHT);
	// Two tones with a narrow soft edge, and a little lift where the light
	// hits head-on.
	float lit = smoothstep(0.0, 0.07, facing) * 0.82 + smoothstep(0.55, 0.62, facing) * 0.18;
	DIFFUSE_LIGHT += lit * ATTENUATION * LIGHT_COLOR / PI;
	// The rim: the edge of the figure glows a little where the light reaches.
	float edge = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 4.0);
	DIFFUSE_LIGHT += smoothstep(0.5, 0.6, edge) * smoothstep(-0.3, 0.2, facing) * rim_strength * ATTENUATION * LIGHT_COLOR / PI;
}
