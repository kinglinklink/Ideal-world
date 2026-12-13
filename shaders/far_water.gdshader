shader_type spatial;
render_mode specular_schlick_ggx, cull_disabled;

// The far lakes and rivers (Build 46, far_land.gd): flat water with ripples
// made from two drifting noise sums, a deeper blue looking down and the sky
// looking across. Cheap: no textures, no depth reads.

uniform vec3 shallow : source_color = vec3(0.17, 0.43, 0.56);
uniform vec3 deep : source_color = vec3(0.05, 0.19, 0.33);

float wave(vec2 p) {
	return sin(p.x) * cos(p.y * 0.8 + p.x * 0.3) + 0.5 * sin(p.x * 2.1 + p.y * 1.7);
}

void fragment() {
	vec3 world = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec2 at = world.xz / 9.0;
	float t = TIME * 0.6;
	float e = 0.15;
	vec2 a = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * at + vec2(t, t * 0.4);
	vec2 b = mat2(vec2(0.28, -0.96), vec2(0.96, 0.28)) * at * 1.9 - vec2(t * 0.3, t * 0.8);
	float h0 = wave(a) + 0.5 * wave(b);
	float hx = wave(a + vec2(e, 0.0)) + 0.5 * wave(b + vec2(e * 1.7, 0.0));
	float hz = wave(a + vec2(0.0, e)) + 0.5 * wave(b + vec2(0.0, e * 1.7));
	vec3 n_world = normalize(vec3(-(hx - h0) * 0.03 / e, 1.0, -(hz - h0) * 0.03 / e));
	NORMAL = normalize((VIEW_MATRIX * vec4(n_world, 0.0)).xyz);
	float facing = clamp(dot(normalize(VIEW), NORMAL), 0.0, 1.0);
	ALBEDO = mix(shallow, deep, facing);
	ROUGHNESS = 0.06;
	METALLIC = 0.0;
	SPECULAR = 0.6;
}
