shader_type spatial;
render_mode world_vertex_coords, cull_back;

// The ground of the whole map, drawn from the baked height pictures.
// terrain.gd keeps several square grids of vertices centred on the camera,
// each twice as coarse as the one inside it. Every vertex reads its height
// here, and each grid leaves a hole where the finer grid inside it is drawn.
//
// Each picture holds a 16-bit height in red (high byte) and green (low byte),
// and in blue the surface kind (low 3 bits) and how wooded the spot is (high
// 5 bits). The detailed picture covers the islands near the start; the coarse
// one covers the lake and the mountains round it; the far one (32 m) covers
// the wide country round all of that, out to the wall at the world's edge.

#include "res://shaders/terrain_lookup.gdshaderinc"
uniform float lake_y;
uniform float base_elevation;
uniform vec4 inner_box;     // the finer grid's square: centre x, centre z, half size, and 1 if there is one
uniform float vertex_step;  // this grid's vertex spacing, in metres
uniform vec2 map_offset;    // map = world + map_offset (see origin.gd)

uniform vec3 grass_dark : source_color = vec3(0.22, 0.44, 0.17);
uniform vec3 grass_mid : source_color = vec3(0.33, 0.58, 0.25);
uniform vec3 grass_light : source_color = vec3(0.46, 0.68, 0.30);
uniform vec3 grass_dry : source_color = vec3(0.64, 0.62, 0.34);
uniform vec3 forest_floor : source_color = vec3(0.13, 0.27, 0.13);
uniform vec3 rock : source_color = vec3(0.47, 0.44, 0.40);
uniform vec3 sand : source_color = vec3(0.70, 0.64, 0.50);
uniform vec3 lake_bed : source_color = vec3(0.42, 0.40, 0.33);
uniform vec3 asphalt : source_color = vec3(0.20, 0.20, 0.22);
uniform vec3 gravel : source_color = vec3(0.60, 0.55, 0.45);
uniform vec3 site : source_color = vec3(0.56, 0.54, 0.49);
uniform vec3 snow : source_color = vec3(0.93, 0.95, 0.98);

// The seasons and the weather (weather.gd), the volcano (disasters.gd) and
// the cave mouths (caves.gd).
uniform float snow_line = 2300.0;     // metres above sea level
uniform float tree_line = 2150.0;     // metres above sea level, where the forest gives way to rock
uniform float autumn = 0.0;           // 0 to 1
uniform float spring_green = 0.0;     // 0 to 1
uniform float cold = 0.0;             // 0 midsummer to 1 midwinter
uniform float wet = 0.0;              // rain darkens the ground
uniform vec4 volcano = vec4(0.0);     // crater centre x, z (map), crater radius, heat 0 to 1
uniform vec4 holes[8];                // cave mouths: a line from xy to zw (map)
uniform float hole_radius[8];
uniform int hole_count = 0;

// Texture quality (Settings > Display, set live by settings.gd):
// 0 Low (plainer ground, fewer picture reads), 1 Medium (the ground as it
// was before Build 56), 2 High (close-up grass and grit, bumps that catch
// the light, worn patches, layered rock on cliffs, speckled tarmac, and
// broad colour changes across the far country).
global uniform float texture_detail;
// Build 63: the close-up ground set (tools/make_textures.py --ground):
// grey patterns for grass, earth, rock and sand in the channels of
// ground_shade, their heights in ground_height. Medium textures and up,
// within CLOSE_TO metres; nothing changes past that.
uniform sampler2D ground_shade : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D ground_height : repeat_enable, filter_linear_mipmap_anisotropic;
uniform float use_ground_set = 0.0;
const float CLOSE_FROM = 60.0;
const float CLOSE_TO = 150.0;
const vec4 GROUND_MEAN = vec4(0.78, 0.82, 0.83, 0.9);   // the patterns' averages, so the colour stays the same on average
#include "res://shaders/clouds.gdshaderinc"

varying vec3 world_position;
varying vec3 world_normal;

void vertex() {
	vec2 xz = VERTEX.xz + map_offset;
	float e = vertex_step;
	VERTEX.y = terrain_height(xz);
	float slope_x = terrain_height(xz + vec2(e, 0.0)) - terrain_height(xz - vec2(e, 0.0));
	float slope_z = terrain_height(xz + vec2(0.0, e)) - terrain_height(xz - vec2(0.0, e));
	world_normal = normalize(vec3(-slope_x, 2.0 * e, -slope_z));
	NORMAL = world_normal;
	world_position = VERTEX;
}

void fragment() {
	vec2 xz = world_position.xz + map_offset;
	if (inner_box.w > 0.5 && abs(xz.x - inner_box.x) < inner_box.z && abs(xz.y - inner_box.y) < inner_box.z) {
		discard;
	}
	for (int i = 0; i < hole_count; i++) {
		vec2 a = holes[i].xy;
		vec2 along = holes[i].zw - a;
		float t = clamp(dot(xz - a, along) / max(dot(along, along), 0.0001), 0.0, 1.0);
		if (length(xz - a - along * t) < hole_radius[i]) {
			discard;
		}
	}
	vec4 made;
	float wooded;
	surface_shares(xz, made, wooded);
	vec3 n = normalize(world_normal);
	float steep = 1.0 - n.y;
	float above_lake = world_position.y - lake_y;

	// Grass, mixed from one noise picture at three sizes.
	bool low = texture_detail < 0.5;
	bool high = texture_detail > 1.5;
	float fine = low ? 0.5 : texture(noise_map, xz / 2.7).r;
	float medium = texture(noise_map, xz / 31.0 + vec2(0.37, 0.11)).r;
	float broad = texture(noise_map, xz / 410.0 + vec2(0.71, 0.53)).r;
	float shade = medium * 0.65 + fine * 0.35;
	vec3 color = mix(grass_dark, grass_mid, smoothstep(0.25, 0.5, shade));
	color = mix(color, grass_light, smoothstep(0.5, 0.8, shade));
	color = mix(color, grass_dry, smoothstep(0.5, 0.85, broad) * 0.55);
	// Fresh green in spring, gold in autumn, dull and dry in winter.
	color = mix(color, grass_light * 1.08, spring_green * 0.35);
	// Wildflowers dotted through the open grass in spring.
	float bloom = spring_green * (1.0 - smoothstep(0.05, 0.4, wooded));
	if (!low && bloom > 0.0) {
		float dots = texture(noise_map, xz / 0.9 + vec2(0.13, 0.77)).r;
		float pick = texture(noise_map, xz / 23.0 + vec2(0.5, 0.2)).r;
		vec3 flower = pick < 0.42 ? vec3(0.98, 0.85, 0.15) : (pick < 0.55 ? vec3(0.45, 0.55, 0.95)
				: (pick < 0.68 ? vec3(0.72, 0.42, 0.88) : vec3(0.97, 0.97, 0.94)));
		color = mix(color, flower, smoothstep(0.7, 0.78, dots) * bloom * 0.8);
	}
	color = mix(color, vec3(0.66, 0.54, 0.26) * (0.85 + 0.3 * fine), autumn * 0.7);
	color = mix(color, vec3(0.52, 0.49, 0.36) * (0.85 + 0.3 * fine), smoothstep(0.55, 0.85, cold) * 0.6);

	// High: what you see close up and from far off.
	float near = 0.0;
	float grit = 0.5;
	float micro = 0.5;
	vec2 bump = vec2(0.0);
	if (high) {
		float dist = length(world_position - CAMERA_POSITION_WORLD);
		near = 1.0 - smoothstep(40.0, 260.0, dist);
		// Broad changes over kilometres, greener here and more straw there,
		// so the far country isn't one even green.
		float macro = texture(noise_map, xz / 2900.0 + vec2(0.21, 0.87)).r;
		color *= mix(vec3(0.9, 0.97, 0.88), vec3(1.1, 1.04, 0.92), smoothstep(0.3, 0.7, macro));
		// Worn earth showing through in patches across the open grass.
		float patches = texture(noise_map, xz / 9.0 + vec2(0.61, 0.29)).r;
		float worn = smoothstep(0.72, 0.82, patches * 0.7 + broad * 0.3) * (1.0 - smoothstep(0.05, 0.5, wooded));
		color = mix(color, vec3(0.42, 0.36, 0.26) * (0.85 + 0.3 * fine), worn * 0.4);
		if (near > 0.0) {
			// Tufts, from two turned copies of the picture at sizes that don't
			// divide evenly, so no repeat shows; and grit right underfoot.
			vec2 turned = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * xz;
			vec2 turned2 = mat2(vec2(0.28, -0.96), vec2(0.96, 0.28)) * xz;
			float m1 = texture(noise_map, turned / 1.7 + vec2(0.3, 0.9)).r;
			micro = m1 * 0.6 + texture(noise_map, turned2 / 0.73 + vec2(0.55, 0.12)).r * 0.4;
			float closest = 1.0 - smoothstep(4.0, 20.0, dist);
			if (closest > 0.0) {
				grit = texture(noise_map, xz / 0.21 + vec2(0.83, 0.41)).r;
			}
			color *= mix(1.0, 1.0 + 0.3 * (micro - 0.5) + 0.1 * (grit - 0.5) * closest, near);
			color = mix(color, grass_dark * 0.85, smoothstep(0.6, 0.72, micro) * near * 0.25);
			// Bumps that catch the light, from how fast the tufts change.
			float sx = texture(noise_map, (turned + vec2(0.12, 0.0)) / 1.7 + vec2(0.3, 0.9)).r;
			float sz = texture(noise_map, (turned + vec2(0.0, 0.12)) / 1.7 + vec2(0.3, 0.9)).r;
			bump = vec2(sx - m1, sz - m1) * 1.6 * near;
		}
	}

	// Under the trees, steep rock, beaches, the lake bed and high snow.
	color = mix(color, forest_floor * (0.85 + 0.3 * fine), smoothstep(0.05, 0.6, wooded));
	vec3 cliff = rock * (0.8 + 0.4 * fine);
	float rocky_share = smoothstep(0.35, 0.6, steep);
	if (high && rocky_share > 0.0) {
		// Layers in the rock, wavering, with warmer and cooler beds.
		float bed = world_position.y + base_elevation + (medium - 0.5) * 18.0 + (broad - 0.5) * 40.0;
		float layers = 0.5 + 0.5 * sin(bed * 0.85) * sin(bed * 0.23 + 1.7);
		cliff *= 0.78 + 0.3 * layers;
		cliff *= mix(vec3(1.06, 1.0, 0.92), vec3(0.94, 0.97, 1.03), broad);
		bump *= 1.0 + 1.5 * rocky_share;
	}
	color = mix(color, cliff, rocky_share);
	// Bare rock and scree above the tree line (Build 46), on the high peaks.
	float alpine = smoothstep(tree_line - 60.0, tree_line + 140.0,
			world_position.y + base_elevation + (medium - 0.5) * 220.0 + (broad - 0.5) * 120.0);
	color = mix(color, rock * (0.75 + 0.45 * fine) * vec3(1.02, 1.0, 0.97), alpine * 0.85);
	color = mix(color, sand * (0.9 + 0.2 * fine), 1.0 - smoothstep(0.6, 1.6, above_lake));
	if (above_lake < 0.0) {
		color = mix(sand, lake_bed, smoothstep(0.0, 6.0, -above_lake)) * (0.85 + 0.3 * fine);
	}
	float real_height = world_position.y + base_elevation;
	float snowy = smoothstep(snow_line - 150.0, snow_line, real_height + medium * 120.0) * (1.0 - smoothstep(0.55, 0.8, steep));
	if (above_lake < 0.3) {
		snowy = 0.0;
	}

	// The volcano: dark rock round the summit, and the crater glowing.
	vec3 glow = vec3(0.0);
	if (volcano.z > 0.0) {
		float from_crater = length(xz - volcano.xy);
		float rocky = 1.0 - smoothstep(volcano.z * 1.3, volcano.z * 7.0, from_crater);
		color = mix(color, vec3(0.17, 0.15, 0.14) * (0.8 + 0.4 * fine), rocky);
		snowy *= 1.0 - rocky * (0.4 + 0.6 * volcano.w);
		float inside = 1.0 - smoothstep(volcano.z * 0.55, volcano.z * 0.8, from_crater);
		vec3 lava = mix(vec3(1.0, 0.25, 0.03), vec3(1.0, 0.75, 0.2), fine * medium);
		color = mix(color, lava * 0.4, inside * volcano.w);
		glow = lava * inside * volcano.w * 3.0;
	}
	color = mix(color, snow, snowy);
	color *= 1.0 - 0.22 * wet * (1.0 - snowy);

	// Made ground.
	color *= 1.0 - 0.1 * made.w;   // beyond the wall
	vec3 tarmac = asphalt * (0.9 + 0.2 * fine);
	if (high) {
		// Aggregate in the surface, grit underfoot, and darker patched repairs.
		tarmac *= mix(1.0, 0.86 + 0.28 * micro + 0.25 * (grit - 0.5), near);
		float repairs = smoothstep(0.74, 0.78, texture(noise_map, xz / 23.0 + vec2(0.17, 0.66)).r);
		tarmac *= 1.0 - 0.18 * repairs;
	}
	color = mix(color, tarmac, made.x);
	color = mix(color, gravel * (0.85 + 0.3 * fine) * mix(1.0, 0.75 + 0.5 * micro, near * float(high)), made.y);
	bump *= 1.0 - 0.8 * made.x;
	color = mix(color, site * (0.85 + 0.3 * fine), made.z);

	// Build 63, close up on Medium textures and up: real-looking grass,
	// earth, rock and sand underfoot, blended by height so stones poke
	// through the earth, rock laid on cliffs from the side so it doesn't
	// stretch, and two sizes of the pattern mixed by a broad noise so no
	// repeat shows. The colour is the ground's own, only patterned.
	if (use_ground_set > 0.5 && !low) {
		float dist_g = length(world_position - CAMERA_POSITION_WORLD);
		float close = 1.0 - smoothstep(CLOSE_FROM, CLOSE_TO, dist_g);
		if (close > 0.0) {
			float pick = smoothstep(0.35, 0.65, broad);
			vec2 turned_g = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * xz;
			vec4 sh = mix(texture(ground_shade, xz / 4.0), texture(ground_shade, turned_g / 6.3), pick);
			vec4 ht = mix(texture(ground_height, xz / 4.0), texture(ground_height, turned_g / 6.3), pick);
			// On cliffs the rock is laid on from the side.
			if (rocky_share > 0.0) {
				vec3 wn = abs(n);
				vec2 side_uv = (wn.x > wn.z ? world_position.zy : world_position.xy) / 8.0;
				sh.b = mix(sh.b, texture(ground_shade, side_uv).b, rocky_share);
				ht.b = mix(ht.b, texture(ground_height, side_uv).b, rocky_share);
			}
			float worn_g = high ? smoothstep(0.7, 0.84, texture(noise_map, xz / 9.0 + vec2(0.61, 0.29)).r * 0.7 + broad * 0.3) : 0.0;
			vec4 share = vec4(1.0, max(max(wooded * 0.8, worn_g), max(made.y, made.z)), max(rocky_share, alpine),
					1.0 - smoothstep(0.6, 1.6, above_lake));
			share.x = max(1.0 - share.y - share.z - share.w, 0.0);
			// Height blend: each layer's height lifts its share; keep the top ones.
			vec4 lift = share + ht * 0.6;
			float top = max(max(lift.x, lift.y), max(lift.z, lift.w));
			vec4 w = max(lift - top + 0.25, vec4(0.0)) * step(vec4(0.001), share);
			w /= max(w.x + w.y + w.z + w.w, 0.0001);
			float pattern = dot(w, sh / GROUND_MEAN);
			float relief = dot(w, ht);
			pattern = mix(pattern, 1.0 + (sh.w / GROUND_MEAN.w - 1.0) * 0.3, snowy);   // snow keeps a faint grain
			color *= mix(1.0, pattern, close * (1.0 - made.x));
			// Bumps from the height, as the other close-up bumps.
			float hx = dot(w, mix(texture(ground_height, (xz + vec2(0.05, 0.0)) / 4.0), texture(ground_height, (turned_g + vec2(0.04, 0.03)) / 6.3), pick));
			float hz = dot(w, mix(texture(ground_height, (xz + vec2(0.0, 0.05)) / 4.0), texture(ground_height, (turned_g + vec2(-0.03, 0.04)) / 6.3), pick));
			bump += vec2(hx - relief, hz - relief) * 3.0 * close * (1.0 - made.x) * (1.0 - snowy);
		}
	}

	// Build 61: the volumetric clouds' shadows (none with flat clouds).
	ALBEDO = color * (1.0 - cloud_shadow_at(world_position));
	EMISSION = glow;
	ROUGHNESS = 1.0 - 0.4 * wet;
	SPECULAR = 0.1;
	// High: tilt the surface by the small bumps (none under snow or on water).
	vec3 lit = n;
	if (high || (use_ground_set > 0.5 && !low)) {
		bump *= (1.0 - snowy) * step(0.0, above_lake);
		lit = normalize(n + vec3(-bump.x, 0.0, -bump.y));
	}
	NORMAL = normalize((VIEW_MATRIX * vec4(lit, 0.0)).xyz);
}
