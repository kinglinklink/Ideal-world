// The far blocks of Montana's towns (montana_blocks.gd, Build 97): one box
// per building, coloured per instance. A block hides when the middle of its
// 1 km square (the instance's custom data, from the MultiMesh's own origin)
// is within hide_within of the camera, where towns.gd builds the real
// buildings, and past show_within.
shader_type spatial;
render_mode cull_back;

uniform float hide_within = 3712.0;
uniform float show_within = 24000.0;

varying vec3 tint;

void vertex() {
	vec3 square_middle = (MODEL_MATRIX * vec4(INSTANCE_CUSTOM.x, 0.0, INSTANCE_CUSTOM.y, 1.0)).xyz;
	vec3 eye = INV_VIEW_MATRIX[3].xyz;
	float gap = distance(square_middle.xz, eye.xz);
	if (gap < hide_within || gap > show_within) {
		VERTEX = vec3(0.0);
	}
	tint = COLOR.rgb;
}

void fragment() {
	// A little darker on the sides than on the roof.
	float up = clamp(dot(NORMAL, (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz), 0.0, 1.0);
	ALBEDO = tint * (0.78 + 0.22 * up);
	ROUGHNESS = 0.9;
}
