shader_type spatial;
render_mode cull_back, diffuse_lambert;
// Ground clutter among the grass (Build 63, grass.gd): stones, wildflowers,
// ferns and fallen logs, sparser than the blades, in fields of their own in
// the same squares. Like the grass, each piece finds its own ground from the
// height pictures and stays away from roads, pads, water and snow. Stones
// lie anywhere a little, more on stony slopes; flowers in open meadows,
// most in spring and summer; ferns and logs under the trees. The kind is in
// the instance colour's alpha (grass.gd).

#include "res://shaders/terrain_lookup.gdshaderinc"
#include "res://shaders/clouds.gdshaderinc"

uniform float lake_y = -20.4;
uniform float base_elevation = 901.0;
uniform vec2 map_offset;
uniform float reach = 80.0;
uniform vec4 bare_box = vec4(0.0);   // map x, z min and max where nothing grows: the build pad (grass.gd)
uniform float tree_line = 2150.0;
uniform float snow_line = 2300.0;

global uniform vec4 tree_wind;
global uniform vec4 grass_season;   // autumn, spring, cold, snow lying

varying vec3 shade;
varying float keep;

float hash2(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

void vertex() {
	int kind = int(round(COLOR.a * 8.0));
	vec3 root_world = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	vec2 xz = root_world.xz + map_offset;
	float on_pad = step(bare_box.x, xz.x) * step(xz.x, bare_box.z) * step(bare_box.y, xz.y) * step(xz.y, bare_box.w);
	float r = hash2(xz * 1.7 + float(kind));
	float r2 = hash2(xz.yx * 2.3 + 5.0);
	vec4 made;
	float wooded;
	surface_shares(xz, made, wooded);
	float ground = terrain_height(xz);
	float sx = terrain_height(xz + vec2(1.0, 0.0)) - terrain_height(xz - vec2(1.0, 0.0));
	float sz = terrain_height(xz + vec2(0.0, 1.0)) - terrain_height(xz - vec2(0.0, 1.0));
	vec3 n = normalize(vec3(-sx, 2.0, -sz));
	float steep = 1.0 - n.y;
	float open = (1.0 - max(max(made.x, made.y), max(made.z, made.w))) * smoothstep(1.6, 2.6, ground - lake_y) * (1.0 - on_pad);
	float dist = length(root_world.xz - CAMERA_POSITION_WORLD.xz);
	float density = open * (1.0 - smoothstep(reach * 0.6, reach, dist)) * (1.0 - 0.9 * grass_season.w);
	float alpine = smoothstep(tree_line - 40.0, tree_line + 120.0, ground + base_elevation);
	vec3 c = vec3(0.5);
	float size = 1.0;
	if (kind == 3) {            // stones
		density *= 0.35 + 0.65 * smoothstep(0.15, 0.45, steep) + alpine;
		c = vec3(0.47, 0.45, 0.42) * (0.75 + 0.4 * r2);
		size = 0.5 + 1.6 * r2 * r2;
	} else if (kind == 4) {     // wildflowers in open meadow
		density *= (1.0 - smoothstep(0.05, 0.4, wooded)) * (1.0 - smoothstep(0.2, 0.4, steep)) * (1.0 - alpine)
				* (0.35 + 0.65 * grass_season.y) * (1.0 - grass_season.x) * (1.0 - smoothstep(0.4, 0.7, grass_season.z));
		float pick = hash2(floor(xz / 7.0));
		c = pick < 0.4 ? vec3(0.98, 0.85, 0.15) : (pick < 0.6 ? vec3(0.45, 0.55, 0.95)
				: (pick < 0.8 ? vec3(0.72, 0.42, 0.88) : vec3(0.97, 0.97, 0.94)));
		size = 0.7 + 0.6 * r2;
	} else if (kind == 5) {     // ferns in the shade of the woods
		density *= smoothstep(0.15, 0.6, wooded) * (1.0 - smoothstep(0.3, 0.5, steep)) * (1.0 - alpine);
		c = mix(vec3(0.18, 0.38, 0.12), vec3(0.55, 0.45, 0.2), grass_season.x * 0.8 + grass_season.z * 0.4);
		size = 0.7 + 0.8 * r2;
	} else {                    // a fallen log in the woods
		density *= smoothstep(0.3, 0.7, wooded) * (1.0 - smoothstep(0.2, 0.4, steep)) * 4.0;
		c = vec3(0.36, 0.28, 0.2) * (0.8 + 0.3 * r2);
		size = 0.7 + 0.5 * r2;
	}
	// None at all where nothing grows: the hash can come out exactly 0.
	keep = step(r, density) * step(0.0001, density);
	float a = r2 * 6.2832;
	vec3 local = VERTEX * size * keep;
	if (kind == 6) {
		local = vec3(local.y, local.x, local.z);   // the log lies down
		local.y += 0.15 * size;
	} else if (kind == 3) {
		local.y -= 0.05 * size;                     // stones sit a little into the ground
	}
	local.xz = mat2(vec2(cos(a), sin(a)), vec2(-sin(a), cos(a))) * local.xz;
	if (kind == 4 || kind == 5) {
		float sway = sin(TIME * 2.0 + dot(xz, vec2(0.4, 0.3))) * clamp(tree_wind.z / 15.0, 0.05, 1.2) * 0.06;
		local.xz += vec2(tree_wind.x, tree_wind.y) * sway * max(VERTEX.y, 0.0) * 3.0;
	}
	VERTEX = local + vec3(0.0, ground - root_world.y, 0.0);
	if (kind == 4 && UV.y > 0.9) {
		shade = c;                                  // the petals
	} else if (kind == 4) {
		shade = vec3(0.25, 0.45, 0.15);             // the stalk
	} else {
		shade = c;
	}
}

void fragment() {
	if (keep < 0.5) {
		discard;
	}
	vec3 world = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	ALBEDO = shade * (1.0 - cloud_shadow_at(world));
	ROUGHNESS = 0.9;
}
