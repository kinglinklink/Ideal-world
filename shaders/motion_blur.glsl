#[compute]
#version 450

// Build 66 (overhaul package 5): motion blur on things that move on the
// screen by themselves (a jet going past, a spinning rotor or wheel), from
// the renderer's motion vectors. The camera's own movement is taken out:
// for each pixel, where it was last frame if it stood still is worked out
// from the depth and last frame's view; a pixel whose motion matches that
// is scenery and is left sharp. Moving pixels are blurred along their own
// motion, capped, by averaging samples along it from a copy of the picture.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(rgba16f, set = 0, binding = 0) uniform image2D color_image;
layout(set = 0, binding = 1) uniform sampler2D color_copy;
layout(set = 0, binding = 2) uniform sampler2D velocity_texture;
layout(set = 0, binding = 3) uniform sampler2D depth_texture;
layout(rgba16f, set = 0, binding = 5) uniform image2D copy_image;
layout(set = 0, binding = 4, std430) restrict readonly buffer Views {
	mat4 inverse_view_projection;   // this frame: screen and depth to world
	mat4 previous_view_projection;  // last frame: world to screen
} views;

layout(push_constant, std430) uniform Params {
	vec2 size;          // pixels
	float strength;     // share of a frame's motion to smear over
	float max_pixels;   // the longest smear
	float threshold;    // pixels of own motion before any blur
	float mode;         // 0: copy the picture into copy_image; 1: blur
	float pad1;
	float pad2;
} params;

const int SAMPLES = 12;

void main() {
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	if (pixel.x >= int(params.size.x) || pixel.y >= int(params.size.y)) {
		return;
	}
	if (params.mode < 0.5) {
		// The renderer's picture can't be copied directly, so the first pass
		// copies it here, for the blur to read neighbours from.
		imageStore(copy_image, pixel, imageLoad(color_image, pixel));
		return;
	}
	vec2 uv = (vec2(pixel) + 0.5) / params.size;
	vec2 motion = texture(velocity_texture, uv).xy;   // screen fraction a frame (sign not assumed)
	float depth = texture(depth_texture, uv).r;
	// Where this point would have been last frame if it stood still.
	vec4 world = views.inverse_view_projection * vec4(uv * 2.0 - 1.0, depth, 1.0);
	world /= world.w;
	vec4 before = views.previous_view_projection * world;
	vec2 still = uv - (before.xy / before.w * 0.5 + 0.5);
	// The renderer's sign and units: take whichever reading of the camera's
	// motion leaves the least over (scenery then comes out at about zero).
	vec2 own = motion - still;
	vec2 other = motion + still;
	if (dot(other, other) < dot(own, own)) {
		own = other;
	}
	vec2 own_pixels = own * params.size;
	float length_pixels = length(own_pixels);
	if (length_pixels < params.threshold || depth == 0.0) {
		return;
	}
	vec2 smear = motion * params.size * params.strength;
	float smear_length = length(smear);
	if (smear_length > params.max_pixels) {
		smear *= params.max_pixels / smear_length;
	}
	// Fade the blur in over a few pixels above the threshold.
	float amount = clamp((length_pixels - params.threshold) / 6.0, 0.0, 1.0);
	vec4 total = vec4(0.0);
	for (int i = 0; i < SAMPLES; i++) {
		float t = (float(i) + 0.5) / float(SAMPLES) - 0.5;
		total += texture(color_copy, uv + smear * t / params.size);
	}
	vec4 original = texture(color_copy, uv);
	imageStore(color_image, pixel, mix(original, total / float(SAMPLES), amount));
}
