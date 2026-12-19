shader_type spatial;
render_mode unshaded, blend_mix, depth_test_disabled, depth_draw_never, cull_disabled, shadows_disabled;
// The volumetric clouds drawn over the land (Build 61, clouds.gd): a quad
// that covers the screen, marching each pixel's ray from the camera to the
// ground behind it through the cloud layer, so from above (or with a far
// mountain behind) the clouds show in front of the land. Where the ray
// never meets the layer, as on the ground under clear sky, it stops at once.
// The sky behind (no ground) is left to the sky shader.

#include "res://shaders/clouds.gdshaderinc"

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform int steps = 24;
uniform float extinction = 0.0022;
uniform vec3 sun_light = vec3(1.0);
uniform vec3 ambient = vec3(0.6, 0.7, 0.8);
uniform vec3 haze = vec3(0.7, 0.8, 0.9);     // far clouds fade to this

void vertex() {
	POSITION = vec4(VERTEX.xy * 2.0, 1.0, 1.0);
}

float jitter(vec2 at) {
	return fract(52.9829189 * fract(dot(at, vec2(0.06711056, 0.00583715))));
}

void fragment() {
	float depth = texture(depth_tex, SCREEN_UV).r;
	if (depth <= 0.0) {
		discard;   // sky: the sky shader draws the clouds there
	}
	vec4 view = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	view.xyz /= view.w;
	vec3 camera = (INV_VIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	vec3 ground = (INV_VIEW_MATRIX * vec4(view.xyz, 1.0)).xyz;
	vec3 eye = vec3(camera.x + cloud_motion.z, camera.y - cloud_layer.w, camera.z + cloud_motion.w);
	vec3 to = ground - camera;
	float reach = length(to);
	vec3 d = to / max(reach, 0.001);
	vec2 span = cloud_span(eye, d, cloud_layer.x, cloud_layer.y);
	if (span.x >= min(span.y, reach)) {
		discard;
	}
	vec4 c = cloud_march(eye, d, reach, steps, cloud_motion.xy, cloud_layer.x, cloud_layer.y, cloud_layer.z,
			extinction, normalize(cloud_sun), sun_light, ambient, jitter(FRAGCOORD.xy));
	float far = smoothstep(15000.0, 60000.0, span.x);
	float shown = 1.0 - c.a;
	ALBEDO = mix(c.rgb / max(shown, 0.001), haze, far);
	ALPHA = shown;
}
