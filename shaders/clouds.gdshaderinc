// The volumetric clouds' density (Build 61), shared by the sky (which draws
// them), the ground and the parts (which take their shadows). clouds.gd
// works out the same numbers in GDScript (density_at), for the fog inside a
// cloud: the hash is on whole numbers so both get exactly the same.
//
// Heights here are metres above the lake; x and z are map metres.

global uniform float cloud_shadow;     // how much a cloud's shadow darkens; 0 with flat clouds
global uniform vec4 cloud_layer;       // floor, ceiling (above the lake), coverage, the lake's world height
global uniform vec4 cloud_motion;      // drift x, z (m); origin.gd offset x, z
global uniform vec3 cloud_sun;         // toward the sun

float cloud_ihash(ivec3 c) {
	uint h = (uint(c.x) * 73856093u) ^ (uint(c.y) * 19349663u) ^ (uint(c.z) * 83492791u);
	h ^= h >> 13u;
	h *= 1540483477u;
	h ^= h >> 15u;
	return float(h & 16777215u) / 16777216.0;
}

float cloud_vnoise(vec3 p) {
	vec3 fl = floor(p);
	ivec3 i = ivec3(fl);
	vec3 f = p - fl;
	vec3 u = f * f * (3.0 - 2.0 * f);
	float a = mix(mix(cloud_ihash(i), cloud_ihash(i + ivec3(1, 0, 0)), u.x), mix(cloud_ihash(i + ivec3(0, 1, 0)), cloud_ihash(i + ivec3(1, 1, 0)), u.x), u.y);
	float b = mix(mix(cloud_ihash(i + ivec3(0, 0, 1)), cloud_ihash(i + ivec3(1, 0, 1)), u.x), mix(cloud_ihash(i + ivec3(0, 1, 1)), cloud_ihash(i + ivec3(1, 1, 1)), u.x), u.y);
	return mix(a, b, u.z);
}

// How dense the cloud is at a point, 0 to 1: noise over 2600 m, cut by the
// coverage, with flat-ish bases and rounded tops. More octaves, more detail.
float cloud_density(vec3 p, vec2 drift, float floor_y, float ceiling_y, float coverage, int octaves) {
	float h = (p.y - floor_y) / max(ceiling_y - floor_y, 1.0);
	if (h < 0.0 || h > 1.0) {
		return 0.0;
	}
	float shape = smoothstep(0.0, 0.12, h) * smoothstep(1.0, 0.55, h);
	vec3 q = vec3(p.x - drift.x, p.y, p.z - drift.y) / 2600.0;
	float n = cloud_vnoise(q) * 0.6;
	if (octaves > 1) {
		n += cloud_vnoise(q * 2.7 + vec3(3.1, 0.0, 7.4)) * 0.28;
	} else {
		n += 0.14;
	}
	if (octaves > 2) {
		n += cloud_vnoise(q * 7.9 + vec3(1.3, 5.2, 2.9)) * 0.12;
	} else {
		n += 0.06;
	}
	return clamp((n - (1.0 - coverage)) * 5.0, 0.0, 1.0) * shape;
}

// Where a ray from `eye` along `d` enters the cloud layer, and leaves it
// (heights above the lake); entry > exit when it never does.
vec2 cloud_span(vec3 eye, vec3 d, float floor_y, float ceiling_y) {
	if (eye.y < floor_y) {
		if (d.y <= 0.01) return vec2(1.0, 0.0);
		return vec2((floor_y - eye.y) / d.y, (ceiling_y - eye.y) / d.y);
	}
	if (eye.y > ceiling_y) {
		if (d.y >= -0.01) return vec2(1.0, 0.0);
		return vec2((ceiling_y - eye.y) / d.y, (floor_y - eye.y) / d.y);
	}
	return vec2(0.0, d.y > 0.01 ? (ceiling_y - eye.y) / d.y : (d.y < -0.01 ? (floor_y - eye.y) / d.y : 30000.0));
}

// Marches a ray through the cloud layer up to `t_max` metres (where it hits
// the ground, or far away for the sky): the light the clouds give, and how
// much of what is behind them still shows (in .a). `jitter` (0 to 1) moves
// the first step so the bands between steps don't show.
vec4 cloud_march(vec3 eye, vec3 d, float t_max, int steps, vec2 drift, float floor_y, float ceiling_y, float coverage,
		float extinction, vec3 light_dir, vec3 sun_light, vec3 ambient, float jitter) {
	vec2 span = cloud_span(eye, d, floor_y, ceiling_y);
	float t0 = span.x;
	float t1 = min(min(span.y, t_max), t0 + 25000.0);
	if (t0 >= t1 || t0 > 60000.0 || steps <= 0) {
		return vec4(0.0, 0.0, 0.0, 1.0);
	}
	float step_len = (t1 - t0) / float(steps);
	float t = t0 + step_len * jitter;
	float phase = 0.6 + 0.8 * pow(max(dot(d, light_dir), 0.0), 6.0);
	vec3 color = vec3(0.0);
	float through = 1.0;
	for (int i = 0; i < 64; i++) {
		if (i >= steps || through < 0.02) break;
		vec3 p = eye + d * t;
		float den = cloud_density(p, drift, floor_y, ceiling_y, coverage, 3);
		if (den > 0.001) {
			// Toward the sun: how much cloud the light comes through.
			float toward = cloud_density(p + light_dir * 250.0, drift, floor_y, ceiling_y, coverage, 2)
					+ cloud_density(p + light_dir * 700.0, drift, floor_y, ceiling_y, coverage, 2);
			float sunlit = exp(-toward * extinction * 900.0) * (1.0 - exp(-den * extinction * 1200.0) * 0.4);
			float height = clamp((p.y - floor_y) / max(ceiling_y - floor_y, 1.0), 0.0, 1.0);
			vec3 lit = sun_light * sunlit * phase * 1.3 + ambient * (0.6 + 0.6 * height);
			float absorb = exp(-den * extinction * step_len);
			color += through * (1.0 - absorb) * lit;
			through *= absorb;
		}
		t += step_len;
	}
	return vec4(color, through);
}

float cloud_entry(vec3 eye, vec3 d) {
	return max(cloud_span(eye, d, cloud_layer.x, cloud_layer.y).x, 0.0);
}

// The cloud shadow on a point of the ground or a part, from the shader
// globals clouds.gd sets: 0 in full sun, up to cloud_shadow under a cloud.
// world is the point's world position.

float cloud_shadow_at(vec3 world) {
	if (cloud_shadow <= 0.0) {
		return 0.0;
	}
	vec3 p = vec3(world.x + cloud_motion.z, world.y - cloud_layer.w, world.z + cloud_motion.w);
	float middle = (cloud_layer.x + cloud_layer.y) * 0.5;
	vec3 toward = normalize(vec3(cloud_sun.x, max(cloud_sun.y, 0.15), cloud_sun.z));
	vec3 q = p + toward * ((middle - p.y) / toward.y);
	float den = cloud_density(q, cloud_motion.xy, cloud_layer.x, cloud_layer.y, cloud_layer.z, 2);
	return cloud_shadow * smoothstep(0.0, 0.45, den);
}
