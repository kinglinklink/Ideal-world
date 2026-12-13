shader_type spatial;
render_mode unshaded, cull_disabled;

// One cell of the carrier's IFLOLS "meatball" lens (Build 50). The lens is a
// column of five cells; seen from the glide slope only the middle one is
// lit. INSTANCE_CUSTOM.r is the angle (degrees above the deck, from the
// lens) the cell is lit for, .g half the band it covers (0 = a datum light,
// always on), .b 1 for the bottom cell (red), .a 1 for the top and bottom
// cells, which stay lit beyond their band.

varying vec3 tint;

void vertex() {
	vec3 centre = MODEL_MATRIX[3].xyz;
	vec3 up = normalize(MODEL_MATRIX[1].xyz);
	vec3 to_eye = CAMERA_POSITION_WORLD - centre;
	float above = dot(to_eye, up);
	float angle = degrees(atan(above, length(to_eye - up * above)));
	float centre_angle = INSTANCE_CUSTOM.r;
	float band = INSTANCE_CUSTOM.g;
	bool lit;
	if (band <= 0.0) {
		lit = true;
	} else if (INSTANCE_CUSTOM.a > 0.5) {
		// The top cell stays lit above, the bottom one below.
		lit = INSTANCE_CUSTOM.b > 0.5 ? angle < centre_angle + band : angle > centre_angle - band;
	} else {
		lit = abs(angle - centre_angle) <= band;
	}
	vec3 on = band <= 0.0 ? vec3(0.15, 1.7, 0.35) : (INSTANCE_CUSTOM.b > 0.5 ? vec3(1.8, 0.1, 0.06) : vec3(1.9, 1.1, 0.15));
	tint = lit ? on : vec3(0.05, 0.05, 0.05);
	float grow = clamp(length(to_eye) / 700.0, 1.0, 8.0);
	VERTEX *= grow;
}

void fragment() {
	ALBEDO = tint;
}
