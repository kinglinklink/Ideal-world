shader_type spatial;
render_mode cull_disabled, diffuse_lambert, specular_disabled;

// Every native plant of the Flathead (Build 64, overhaul package 4b), from
// tools/make_plants.py. Vertex colours say what each part is (alpha: stem
// 0.1, leaf 0.3, flower 0.5, fruit 0.7, seed head 0.85, far card 1.0) and
// its own colour; UV2.x is the species, UV2.y which of its three shapes
// the vertex belongs to (-1 on the far cards). An instance keeps the shape
// its custom data asks for and collapses the others. Its season comes from
// the species' row in the arrays below, which plants.gd fills from
// plants/species.json: it greens up later higher up, flowers in its own
// window, cures to gold (the bunchgrasses), turns in autumn, goes bare or
// dies back in winter, and the small ones vanish under snow.

#define SPECIES 48
#define STEM 0
#define LEAF 1
#define FLOWER 2
#define FRUIT 3
#define SEED 4
#define CARD 5

uniform sampler2D atlas : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec4 sp_flower[SPECIES];   // flower colour (far cards)
uniform vec4 sp_centre[SPECIES];   // a daisy's centre
uniform vec4 sp_berry[SPECIES];    // berries (far cards), or plumes
uniform vec4 sp_autumn[SPECIES];   // rgb autumn or cured colour; a: winter 0 evergreen, 1 bare, 2 cured, 3 dies back
uniform vec4 sp_winter[SPECIES];   // rgb winter colour of evergreens (Oregon grape reddens); a: 1 if it changes
uniform vec4 sp_time[SPECIES];     // bloom start and end, fruit start and end, in the game's year (0 = 20 March)
uniform vec4 sp_habit[SPECIES];    // x cures in summer, y greens again in autumn, z follows the snow, w blooms in mass years
uniform float plant_year = 0.0;    // counts the game's years, for beargrass' mass blooms
uniform float base_elevation = 880.0;
uniform vec3 map_shift = vec3(0.0);   // map = world + map_shift (origin.gd)

global uniform vec4 tree_wind;     // x, z the way it blows, its speed, gusts (weather.gd)
global uniform float tree_sway;    // 0 with Low effects
global uniform vec4 plant_season;  // year (0 to 1), autumn, cold, snow line (game metres)
global uniform vec4 grass_season;  // autumn, spring, cold, snow lying (grass.gd)

varying vec3 colour;
varying flat int part;
varying flat int species;
varying float bloom;
varying float fruiting;

float hash1(float n) {
	return fract(sin(n * 12.9898) * 43758.5453);
}

// True inside [a, b] of the year, also where the window runs past its end.
float inside(float f, float a, float b) {
	if (a < 0.0) {
		return 0.0;
	}
	return max(step(a, f) * step(f, b), step(a, f + 1.0) * step(f + 1.0, b));
}

void vertex() {
	species = clamp(int(UV2.x + 0.5), 0, SPECIES - 1);
	float kind = COLOR.a;
	part = kind < 0.2 ? STEM : (kind < 0.4 ? LEAF : (kind < 0.6 ? FLOWER : (kind < 0.78 ? FRUIT : (kind < 0.95 ? SEED : CARD))));
	vec3 root = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	vec3 root_map = root + map_shift;
	float seed = INSTANCE_CUSTOM.y;
	float keep = 1.0;
	// One shape of three.
	if (UV2.y > -0.5 && abs(UV2.y - INSTANCE_CUSTOM.x) > 0.5) {
		keep = 0.0;
	}
	float f = plant_season.x;
	float cold = plant_season.z;
	float above_sea = root_map.y + base_elevation;
	// Higher up, everything happens later in spring and earlier in autumn.
	float late = clamp((above_sea - 900.0) / 1000.0, 0.0, 1.2) * 0.05;
	float jitter = (seed - 0.5) * 0.03;
	vec4 t = sp_time[species];
	bloom = inside(f - late + jitter, t.x, t.y);
	fruiting = inside(f - late + jitter, t.z, t.w);
	vec4 habit = sp_habit[species];
	if (habit.z > 0.5) {
		// Glacier lilies: only as the snow line climbs past them.
		float line = plant_season.w + base_elevation;
		bloom *= step(above_sea, line) * step(line, above_sea + 450.0) * step(f, 0.45);
	}
	if (habit.w > 0.5) {
		// Beargrass blooms in mass every few years, patch by patch.
		vec2 patch = floor(root_map.xz / 300.0);
		bloom *= step(0.62, hash1(plant_year * 17.0 + patch.x * 3.1 + patch.y * 7.7));
	}
	float winter_mode = sp_autumn[species].a;
	// Leaves out from spring's green-up to winter.
	float leafy = 1.0;
	if (winter_mode > 0.5 && winter_mode < 1.5 || winter_mode > 2.5) {
		float up = smoothstep(0.0 + late, 0.06 + late, f + jitter) * (1.0 - smoothstep(0.66, 0.74, f - late * 0.5 + jitter));
		leafy = up;
	}
	// Under snow: everything small, and the forbs and grass until it melts.
	float snow = max(grass_season.w, step(plant_season.w, root_map.y) * smoothstep(0.35, 0.6, cold));
	float tall = step(0.9, INSTANCE_CUSTOM.w);     // INSTANCE_CUSTOM: shape, a random number, how far it's drawn, its height in metres
	float shown = 1.0;
	if (part == FLOWER) {
		shown = bloom;
	} else if (part == FRUIT) {
		shown = fruiting;
	} else if (part == SEED) {
		// Grass heads from flowering on, till the snow (cattail heads all winter).
		shown = max(bloom, step(t.x, f) * (1.0 - step(0.8, cold)) * step(f, 0.85));
		shown = max(shown, step(1.5, winter_mode) * step(winter_mode, 2.5) * fruiting);
	} else if (part == LEAF || part == CARD) {
		shown = (winter_mode > 2.5 || (winter_mode > 0.5 && winter_mode < 1.5)) ? step(0.02, leafy) : 1.0;
		if (part == CARD && winter_mode > 0.5 && winter_mode < 1.5) {
			shown = 1.0;   // a bare shrub far off still shows its twigs
		}
	} else if (part == STEM) {
		shown = winter_mode > 2.5 ? step(0.02, leafy) : 1.0;
	}
	shown *= 1.0 - snow * (1.0 - tall);
	// Small plants thin out and shrink toward the end of their range.
	float dist = length(root - CAMERA_POSITION_WORLD);
	float fade = 1.0 - smoothstep(INSTANCE_CUSTOM.z * 0.75, INSTANCE_CUSTOM.z, dist);
	keep *= step(0.5, shown) * step(0.01, fade);
	// Sway with the wind, more toward the top.
	vec3 local = VERTEX;
	float strength = clamp(tree_wind.z / 14.0, 0.05, 1.5) * tree_sway;
	float sway = (0.55 + sin(TIME * (1.4 + strength) + dot(root.xz, vec2(0.31, 0.23))) * (0.35 + 0.4 * tree_wind.w)) * strength;
	float h = max(local.y, 0.0);
	vec3 bend = vec3(tree_wind.x, 0.0, tree_wind.y) * sway * 0.12 * h * h / max(0.3, INSTANCE_CUSTOM.w);
	mat3 turn = mat3(MODEL_MATRIX);
	float scale = length(turn[0]);
	local += transpose(turn) * bend / max(scale * scale, 0.01);
	VERTEX = local * keep * fade;
	// Softly lit, as if the leaves faced up a little, so a clump reads as one.
	NORMAL = normalize(mix(NORMAL, vec3(0.0, 1.0, 0.0), 0.3));   // instances only turn about the vertical
	// The colour of the season.
	vec3 c = COLOR.rgb;
	vec4 autumn = sp_autumn[species];
	if (part == LEAF || part == CARD || part == SEED) {
		float green_up = smoothstep(0.0 + late, 0.08 + late, f + jitter);
		if (habit.x > 0.5) {
			// Bunchgrasses cure to gold and tan by midsummer, some green again in autumn.
			float cure = smoothstep(0.24 + late, 0.34 + late, f + jitter) * (1.0 - habit.y * 0.55 * smoothstep(0.5, 0.62, f));
			cure = max(cure, 1.0 - green_up);
			c = mix(c, autumn.rgb * (0.9 + 0.2 * seed), cure);
		} else if (winter_mode > 1.5 && winter_mode < 2.5) {
			c = mix(c, autumn.rgb, max(smoothstep(0.55, 0.7, f), 1.0 - green_up));
		} else if (winter_mode < 0.5) {
			c = mix(c, sp_winter[species].rgb, sp_winter[species].a * smoothstep(0.45, 0.85, cold));
		} else {
			float turning = smoothstep(0.15, 0.65, plant_season.y + (seed - 0.5) * 0.25);
			c = mix(c, autumn.rgb * (0.85 + 0.3 * seed), turning);
			// Fresh and pale as they come out in spring.
			c = mix(c * vec3(1.05, 1.12, 0.9), c, smoothstep(0.04 + late, 0.12 + late, f));
		}
	}
	if (part == STEM && winter_mode > 0.5 && winter_mode < 1.5) {
		c = mix(c, c * 0.8, smoothstep(0.5, 0.8, cold));
	}
	colour = c * (0.9 + 0.2 * seed);
}

void fragment() {
	vec4 tex = texture(atlas, UV);
	vec3 c = colour;
	if (part == FLOWER && tex.g < 0.7) {
		c = mix(sp_centre[species].rgb, c, smoothstep(0.2, 0.6, tex.g));
	} else if (part == CARD && tex.g > 0.5) {
		// Far off: the flowers or berries the outline marks, or just leaves.
		if (bloom > 0.5) {
			c = sp_flower[species].rgb;
		} else if (fruiting > 0.5) {
			c = sp_berry[species].rgb;
		}
	}
	ALBEDO = c * (0.32 + 0.4 * tex.r);
	ALPHA = tex.a;
	ALPHA_SCISSOR_THRESHOLD = 0.5;
	ROUGHNESS = part == FRUIT ? 0.45 : 0.85;
	if (part == LEAF || part == CARD || part == FLOWER) {
		BACKLIGHT = c * 0.2;
	}
}
