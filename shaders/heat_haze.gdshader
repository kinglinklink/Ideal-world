// Build 66 (overhaul package 5): heat haze. The picture behind this mesh
// shimmers: what is seen through it is taken from the screen a little to
// one side, by a pattern rising along the mesh. vfx.gd puts it behind jet
// and rocket exhausts (a tube along the flame), volcano.gd over the lava.
// It fades out toward the mesh's ends and edges, so nothing shows of the
// mesh itself.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;

uniform sampler2D screen : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform float strength = 0.006;   // how far the picture is moved, as a share of the screen
uniform float rise = 3.0;         // how fast the ripples run along the mesh

varying float facing;

void vertex() {
	// Edge-on parts of the tube fade, so its outline never shows.
	vec3 normal_view = normalize((MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	facing = abs(normal_view.z);
}

void fragment() {
	float along = UV.y;
	float ends = smoothstep(0.0, 0.25, along) * (1.0 - smoothstep(0.6, 1.0, along));
	float fade = ends * smoothstep(0.1, 0.6, facing);
	vec2 wave = vec2(
		sin(along * 38.0 - TIME * rise * 6.0 + UV.x * 25.0),
		cos(along * 29.0 - TIME * rise * 4.7 + UV.x * 19.0));
	vec2 shift = wave * strength * fade;
	ALBEDO = textureLod(screen, SCREEN_UV + shift, 0.0).rgb;
	ALPHA = fade;
}
