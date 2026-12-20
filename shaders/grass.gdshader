shader_type spatial;
render_mode cull_disabled, diffuse_lambert, specular_disabled;
// Grass blades near the camera (Build 63, grass.gd). Every tile shares one
// field of blades laid out once; each blade finds its own ground here, from
// the same height pictures the ground is drawn from (terrain_lookup), so it
// never floats or sinks. Where nothing grows (roads, gravel, the pads and
// runways, water, cliffs, bare rock and snow above the tree line) a blade
// folds away to nothing; under trees most do. Blades sway with the weather's
// wind, take the seasons' colours, and shrink into the ground at the end of
// their range. They catch shadows but cast none (casting costs a great deal).

#include "res://shaders/terrain_lookup.gdshaderinc"
#include "res://shaders/clouds.gdshaderinc"

uniform float lake_y = -20.4;
uniform float base_elevation = 901.0;
uniform vec2 map_offset;          // map = world + map_offset (origin.gd)
uniform float reach = 80.0;       // metres: blades thin out and shrink toward this
uniform float sward = 1.0;        // Build 64: fewer blades where the native plants grow (plants.gd)
uniform vec4 bare_box = vec4(0.0);   // map x, z min and max where nothing grows: the build pad (grass.gd)
uniform float tree_line = 2150.0; // metres above sea level
uniform float snow_line = 2300.0;
uniform vec3 green_dark : source_color = vec3(0.20, 0.40, 0.14);
uniform vec3 green_light : source_color = vec3(0.46, 0.66, 0.26);
uniform vec3 straw : source_color = vec3(0.70, 0.62, 0.32);

global uniform vec4 tree_wind;    // the way it blows (x, z), its speed in m/s, how gusty
// autumn, spring green, cold (0 to 1), and how much snow lies (weather.gd)
global uniform vec4 grass_season;

varying float tip;      // 0 at the root, 1 at the tip
varying vec3 shade;
varying float keep;

float hash2(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

void vertex() {
	tip = UV.y;
	// Where this blade stands: the tile's corner plus its place in the
	// field (every tile has the same field; which blades grow, how tall and
	// which way they face come from where they are, so no two look alike).
	vec3 root_world = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	vec2 xz = root_world.xz + map_offset;
	float on_pad = step(bare_box.x, xz.x) * step(xz.x, bare_box.z) * step(bare_box.y, xz.y) * step(xz.y, bare_box.w);
	float r = hash2(floor(xz * 7.0) + float(INSTANCE_ID) * 0.013);
	float r2 = hash2(xz.yx * 3.1 + 17.0);
	float dist = length(root_world.xz - CAMERA_POSITION_WORLD.xz);
	// How much grows here.
	vec4 made;
	float wooded;
	surface_shares(xz, made, wooded);
	float ground = terrain_height(xz);
	float e = 1.0;
	float sx = terrain_height(xz + vec2(e, 0.0)) - terrain_height(xz - vec2(e, 0.0));
	float sz = terrain_height(xz + vec2(0.0, e)) - terrain_height(xz - vec2(0.0, e));
	float steep = 1.0 - normalize(vec3(-sx, 2.0 * e, -sz)).y;
	float real_height = ground + base_elevation;
	float density = (1.0 - max(max(made.x, made.y), max(made.z, made.w))) * (1.0 - on_pad);
	density *= 1.0 - smoothstep(0.25, 0.45, steep);                   // no grass on cliffs
	density *= mix(1.0, 0.25, smoothstep(0.1, 0.7, wooded));          // thin under the trees
	density *= smoothstep(1.6, 2.6, ground - lake_y);                 // none in the water or on the beach sand (terrain.gdshader: to 1.6 m)
	density *= 1.0 - smoothstep(tree_line - 40.0, tree_line + 120.0, real_height);
	density *= 1.0 - 0.85 * grass_season.w;                           // snowed under
	// Fewer and shorter toward the end of the range, so they fade into the ground.
	float far = smoothstep(reach * 0.45, reach, dist);
	density *= 1.0 - far * 0.75;
	density *= sward;
	// None at all where nothing grows: the hash can come out exactly 0.
	keep = step(r, density) * step(0.0001, density);
	float tall = (0.25 + 0.45 * r2) * (0.4 + 0.6 * (1.0 - wooded)) * (1.0 - far) * keep;
	// The blade, bent by the wind more toward its tip.
	float strength = clamp(tree_wind.z / 12.0, 0.05, 1.5);
	float phase = dot(xz, vec2(0.35, 0.27));
	float sway = (0.5 + sin(TIME * (1.5 + strength) + phase) * (0.4 + 0.4 * tree_wind.w)) * strength;
	vec3 local = VERTEX * vec3(1.0, tall, 1.0);
	vec3 bend = vec3(tree_wind.x, 0.0, tree_wind.y) * sway * 0.35 * tip * tip * tall;
	// Each blade turned its own way.
	float a = r2 * 6.2832;
	local.xz = mat2(vec2(cos(a), sin(a)), vec2(-sin(a), cos(a))) * local.xz;
	vec3 world = root_world + local + bend;
	world.y += ground - root_world.y;
	// The tiles and blades are only moved, never turned or scaled (grass.gd).
	VERTEX = world - root_world;
	NORMAL = normalize(vec3(-sx, 2.0, -sz));
	// The colour: greens that vary, gold in autumn, dull in winter, fresh in spring.
	vec3 c = mix(green_dark, green_light, r2 * 0.7 + hash2(xz * 0.05) * 0.3);
	c = mix(c, green_light * 1.1, grass_season.y * 0.4);
	c = mix(c, straw, grass_season.x * 0.75 + smoothstep(0.5, 0.9, grass_season.z) * 0.5);
	c = mix(c, c * vec3(0.6, 0.7, 0.6), smoothstep(0.1, 0.7, wooded));   // darker in the shade of the trees
	shade = c;
}

void fragment() {
	if (keep < 0.5) {
		discard;
	}
	vec3 world = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	// Darker at the root, where the blades shade each other.
	ALBEDO = shade * mix(0.45, 1.0, tip) * (1.0 - cloud_shadow_at(world));
	ROUGHNESS = 0.9;
	BACKLIGHT = vec3(0.25, 0.3, 0.1) * tip;   // light through the blade against the sun
	// Light the blade as if it were the ground it stands on, a little
	// toward its own face, so a field reads as a soft surface.
	NORMAL = normalize(mix(NORMAL, (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz, 0.6));
}
