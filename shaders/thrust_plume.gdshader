// Build 96: the afterburner plume (scripts/thrust_plume.gd). A unit
// cylinder along +Y, the nozzle at -0.5 and the tip at +0.5, pinched in
// here into a flame. Glows by itself (added to what is behind it, so it
// takes no light and casts no shadow); brightest face-on, so the middle
// reads as thick hot gas and the edges fade. Each plume sets its own colour
// and shape through instance uniforms, so they all share one material.
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

instance uniform vec4 tint : source_color = vec4(1.0, 0.5, 0.1, 1.0);   // rgb colour, a how bright
instance uniform vec4 shape = vec4(0.0, 0.0, 0.0, 0.0);   // x how far the tip pinches in, y shock diamonds along it, z seed, w white-hot core

varying float v_t;

void vertex() {
	v_t = clamp(VERTEX.y + 0.5, 0.0, 1.0);
	// Wide at the nozzle, narrowing to the tip, with a little ripple.
	float pinch = 1.0 - shape.x * pow(v_t, 1.3);
	float ripple = 1.0 + 0.05 * sin(TIME * 37.0 + v_t * 23.0 + shape.z) * v_t;
	VERTEX.xz *= pinch * ripple;
}

void fragment() {
	float t = v_t;
	float facing = abs(dot(normalize(NORMAL), normalize(VIEW)));
	float body = pow(facing, 1.1);
	float fade = (1.0 - smoothstep(0.4, 1.0, t)) * smoothstep(0.0, 0.03, t);
	float diamonds = 0.0;
	if (shape.y > 0.5) {
		diamonds = pow(max(cos(t * shape.y * 6.2831853), 0.0), 10.0) * (1.0 - smoothstep(0.15, 0.95, t));
	}
	float flicker = 0.88 + 0.12 * sin(TIME * 53.0 + t * 41.0 + shape.z * 3.0);
	float hot = clamp(shape.w * (1.0 - t) * facing + diamonds * 0.85, 0.0, 1.0);
	vec3 colour = mix(tint.rgb, vec3(1.0, 0.94, 0.88), hot);
	float glow = tint.a * body * fade * flicker * (1.0 + diamonds * 1.8);
	ALBEDO = colour * glow;
	ALPHA = 1.0;
}
