shader_type spatial;
// A building part's surface: the colour picked, times the material's
// pattern (wood grain, weave, brushed metal...), with its bumps, roughness
// and shine. See part.gdshaderinc for how the pattern is laid on.
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

#include "res://shaders/part.gdshaderinc"
#include "res://shaders/clouds.gdshaderinc"

uniform vec4 albedo : source_color = vec4(1.0);
uniform float metallic = 0.0;
uniform float roughness = 0.5;
uniform float gain = 1.0;          // puts the pattern's average back to 1
uniform float pattern = 1.0;       // 0 plain colour (paint), 1 full pattern
uniform float rough_var = 0.0;     // darker parts of the pattern are rougher by this much
uniform float painted = 0.0;       // 1 for a metal given a colour of its own: worn edges show the metal
uniform vec3 bare : source_color = vec3(0.6);   // that metal's own colour

// Build 62, wear (Settings > Display > Ground > Wear; MaterialLibrary.set_wear):
// worn edges, grime underneath and in streaks, a little difference from part
// to part, and the weather on the parts. 0 off, 0.5 light, 1 heavy.
global uniform float part_wear;
// wet (0 to 1), snow lying (0 to 1), the snow line's world height, 0 (daylight.gd)
global uniform vec4 part_weather;
// Each part on its own (not merged into its body's mesh): a number from its
// place in the build, and how damaged it is (damage_fx.gd), 0 to 1.
instance uniform float part_seed = 0.0;
instance uniform float part_damage = 0.0;

varying vec3 at;
varying vec3 facing;
varying vec3 stretch;
varying vec3 longest;   // for a merged body mesh: which body axis the part's longest side runs along
varying vec3 offset;    // from the part's middle, in metres along the mesh's axes
varying vec3 reach;     // the part's half size along those axes; 0 when not known
varying float seed;

void vertex() {
	// A body's merged mesh (spawner.gd) is already in metres; its vertex
	// colour, alpha 0, says which way the part's grain runs.
	if (COLOR.a < 0.5) {
		stretch = vec3(1.0);
		longest = COLOR.rgb;
		// spawner.gd puts each part's middle and size in CUSTOM0 and CUSTOM1
		// while wear is on (zeros otherwise: no wear).
		offset = CUSTOM0.xyz;
		reach = CUSTOM1.xyz;
		seed = CUSTOM1.w;
	} else {
		stretch = part_stretch(MODEL_MATRIX);
		longest = vec3(-1.0);
		offset = VERTEX * stretch;
		reach = stretch * 0.5;
		seed = part_seed;
	}
	at = VERTEX * stretch;
	facing = normalize(NORMAL / stretch);
}

float part_hash(float x) {
	return fract(sin(x * 12.9898 + 4.1414) * 43758.5453);
}

void fragment() {
	vec3 n = normalize(facing);
	vec3 w = part_weights(n);
	bvec3 turns = longest.x < -0.5 ? part_turns(stretch) : bvec3(longest.z > 0.5, longest.x > 0.5, longest.x > 0.5);
	float shade = part_detail(at, w, turns) * gain;
	vec3 colour = albedo.rgb * mix(1.0, shade, pattern);
	float metal = metallic;
	float rough = clamp(roughness + (1.0 - shade) * rough_var * pattern, 0.02, 1.0);
	if (use_orm > 0.5) {
		// The detailed set's packed map (Build 62).
		vec3 packed = part_orm(at, w, turns);
		AO = packed.r;
		AO_LIGHT_AFFECT = 0.3;
		rough = clamp(rough + (packed.g - 0.5) * 0.6 * mix(0.3, 1.0, pattern), 0.02, 1.0);
		if (metallic > 0.5) {
			metal *= mix(1.0, packed.b, pattern);
		}
	}
	vec3 world = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	if (part_wear > 0.0 || part_damage > 0.0) {
		vec3 up = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);   // before the bumps
		mat3 axes = mat3(normalize(MODEL_MATRIX[0].xyz), normalize(MODEL_MATRIX[1].xyz), normalize(MODEL_MATRIX[2].xyz));
		vec3 spot = world + vec3(cloud_motion.z, 0.0, cloud_motion.w);   // map metres: steady through origin shifts
		float chip = cloud_vnoise(spot * 7.0 + seed * 3.1) * 0.6 + cloud_vnoise(spot * 29.0) * 0.4;
		// How far to the nearest edge: of the three distances to the faces,
		// this face's own is about 0, and the edge is the next smallest.
		float edge = 1.0e3;
		float low = 0.5;
		if (reach.x > 0.0) {
			vec3 d = max(reach - abs(offset), vec3(0.0));
			edge = d.x + d.y + d.z - min(d.x, min(d.y, d.z)) - max(d.x, max(d.y, d.z));
			float tall = dot(abs(vec3(axes[0].y, axes[1].y, axes[2].y)), reach);
			low = tall > 0.0 ? clamp(0.5 - 0.5 * (axes * offset).y / tall, 0.0, 1.0) : 0.5;
		}
		// Worn edges and corners: the paint thins to the metal under it.
		float worn = part_wear * (1.0 - edge / (0.015 + 0.05 * part_wear)) + (chip - 0.55) * 0.9;
		worn = smoothstep(0.25, 0.55, max(worn, part_damage * (chip + 0.25) - 0.35));
		if (painted > 0.5) {
			colour = mix(colour, bare * mix(1.0, shade, 0.6), worn);
			metal = mix(metal, 0.85, worn);
			rough = mix(rough, 0.35, worn);
		} else {
			colour *= 1.0 + 0.12 * worn;   // scuffed
		}
		// Grime: on faces that look down, low on the part, and in streaks
		// down the sides, as if rain had run down them.
		float under = smoothstep(0.0, -0.8, up.y);
		float side = 1.0 - abs(up.y);
		float streak = side * smoothstep(0.55, 0.85, cloud_vnoise(vec3((spot.x + spot.z) * 5.0, spot.y * 0.3, seed * 7.0)));
		float grime = part_wear * clamp(0.6 * under + 0.45 * low * low * cloud_vnoise(spot * 1.7) + 0.35 * streak, 0.0, 1.0);
		colour = mix(colour, colour * vec3(0.42, 0.38, 0.32), grime);
		rough = mix(rough, 1.0, grime * 0.4);
		// No two parts quite alike.
		float lot = min(part_wear * 2.0, 1.0);
		colour *= 1.0 + (part_hash(seed) - 0.5) * 0.08 * lot;
		rough = clamp(rough + (part_hash(seed + 1.7) - 0.5) * 0.12 * lot, 0.02, 1.0);
		// The weather (none with wear off): rain darkens and shines the tops
		// and sides; snow lies on what faces up.
		float wet = part_weather.x * (1.0 - under) * step(0.001, part_wear);
		colour *= 1.0 - 0.35 * wet * clamp(rough * 1.3 - 0.25, 0.0, 1.0);
		rough = mix(rough, 0.08, wet * 0.75);
		float snowy = max(part_weather.y, smoothstep(part_weather.z - 150.0, part_weather.z, world.y))
				* smoothstep(0.35, 0.8, up.y) * step(0.001, part_wear);
		snowy *= smoothstep(0.2, 0.5, cloud_vnoise(spot * 4.0) + snowy * 0.5);
		colour = mix(colour, vec3(0.92, 0.94, 0.97), snowy);
		metal = mix(metal, 0.0, snowy);
		rough = mix(rough, 0.85, snowy);
		// Badly damaged: darker and rougher, the metal showing.
		colour *= 1.0 - 0.45 * part_damage;
		rough = mix(rough, 1.0, part_damage * 0.5);
	}
	ALBEDO = colour;
	// Build 61: under a volumetric cloud's shadow the part is darker; its
	// colour is untouched (none of this with flat clouds).
	ALBEDO *= 1.0 - cloud_shadow_at(world);
	METALLIC = metal;
	ROUGHNESS = rough;
	if (bump > 0.0) {
		NORMAL = part_normal(at, n, w, turns, MODEL_MATRIX, VIEW_MATRIX);
	}
}
