// Build 96: an afterburner's glowing trail (scripts/thrust_plume.gd): a
// ribbon through the points the nozzle passed in the last moment, turned to
// face the camera. Each vertex's COLOR.a fades it along its length; UV.x
// runs across it (0 to 1) for soft edges; `tint` is the trail's colour.
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

instance uniform vec4 tint : source_color = vec4(1.0, 0.5, 0.1, 1.0);   // rgb colour, a how bright

void fragment() {
	float across = 1.0 - abs(UV.x * 2.0 - 1.0);
	float soft = pow(clamp(across, 0.0, 1.0), 1.5);
	ALBEDO = tint.rgb * (tint.a * COLOR.a * soft);
	ALPHA = 1.0;
}
