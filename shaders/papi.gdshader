shader_type spatial;
render_mode unshaded, cull_disabled;

// A PAPI light unit (Build 47): white when seen from above its angle, red
// from below. INSTANCE_CUSTOM.r holds the angle in degrees (2.5 to 3.5 for
// the four units), so on a 3° approach you see two white and two red.

varying vec3 tint;

void vertex() {
	vec3 centre = MODEL_MATRIX[3].xyz;
	vec3 to_eye = CAMERA_POSITION_WORLD - centre;
	float angle = degrees(atan(to_eye.y, length(to_eye.xz)));
	tint = angle > INSTANCE_CUSTOM.r ? vec3(1.6, 1.6, 1.5) : vec3(1.8, 0.12, 0.08);
	// Grow with distance, so the bar reads from the final approach fix.
	float grow = clamp(length(to_eye) / 900.0, 1.0, 6.0);
	VERTEX *= grow;
}

void fragment() {
	ALBEDO = tint;
}
