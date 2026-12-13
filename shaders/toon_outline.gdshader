shader_type spatial;
// The character's ink outline (player_look.gd): the shell of each part,
// pushed out along NORMAL (which here holds the push, not the lighting)
// and drawn from the inside, in a dark shade of the part's own colour.
// It keeps about the same width on screen as you zoom out, up to a point.
render_mode unshaded, cull_front, shadows_disabled;

uniform float width = 0.011;   // metres at arm's length (the model's own size)

vec3 to_linear(vec3 c) {
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(0.04045, c));
}

void vertex() {
	vec4 seen = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	float far = clamp(-seen.z / 4.0, 1.0, 5.0);
	VERTEX += NORMAL * width * far;
}

void fragment() {
	ALBEDO = to_linear(COLOR.rgb * 0.3);
}
