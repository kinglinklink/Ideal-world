// The ground's height and surface kinds from the baked height pictures,
// shared by the ground (terrain.gdshader) and the grass and clutter on it
// (grass.gdshader, Build 63), so a blade stands exactly on the ground drawn.
// terrain.gd sets these on its materials; grass.gd copies them.
//
// Each picture holds a 16-bit height in red (high byte) and green (low byte),
// and in blue the surface kind (low 3 bits) and how wooded the spot is (high
// 5 bits).

uniform sampler2D coarse_map : filter_nearest, repeat_disable;
uniform sampler2D detail_map : filter_nearest, repeat_disable;
uniform sampler2D far_map : filter_nearest, repeat_disable;
uniform sampler2D noise_map : repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec2 coarse_origin;
uniform float coarse_spacing;
uniform vec2 coarse_size;
uniform vec2 coarse_code;   // scale, offset: height = value / scale - offset
uniform vec2 detail_origin;
uniform float detail_spacing;
uniform vec2 detail_size;
uniform vec2 detail_code;
uniform vec2 far_origin;
uniform float far_spacing;
uniform vec2 far_size;
uniform vec2 far_code;
// Build 97: Montana beyond the far terrain, finest first (terrain.gd
// _extra): the city, the Helena area and the state. A size of zero means
// the layer is missing.
uniform sampler2D city_map : filter_nearest, repeat_disable;
uniform sampler2D helena_map : filter_nearest, repeat_disable;
uniform sampler2D state_map : filter_nearest, repeat_disable;
uniform vec2 city_origin;
uniform float city_spacing = 1.0;
uniform vec2 city_size;
uniform vec2 city_code;
uniform vec2 helena_origin;
uniform float helena_spacing = 1.0;
uniform vec2 helena_size;
uniform vec2 helena_code;
uniform vec2 state_origin;
uniform float state_spacing = 1.0;
uniform vec2 state_size;
uniform vec2 state_code;

float decode(vec4 texel, vec2 code) {
	float value = floor(texel.r * 255.0 + 0.5) * 256.0 + floor(texel.g * 255.0 + 0.5);
	return value / code.x - code.y;
}

float grid_height(sampler2D map, vec2 g, vec2 code) {
	vec2 corner = floor(g);
	vec2 f = g - corner;
	ivec2 p = ivec2(corner);
	float h00 = decode(texelFetch(map, p, 0), code);
	float h10 = decode(texelFetch(map, p + ivec2(1, 0), 0), code);
	float h01 = decode(texelFetch(map, p + ivec2(0, 1), 0), code);
	float h11 = decode(texelFetch(map, p + ivec2(1, 1), 0), code);
	return mix(mix(h00, h10, f.x), mix(h01, h11, f.x), f.y);
}

bool in_detail(vec2 g) {
	return g.x >= 0.0 && g.y >= 0.0 && g.x <= detail_size.x - 1.001 && g.y <= detail_size.y - 1.001;
}

bool in_coarse(vec2 g) {
	return g.x >= 0.0 && g.y >= 0.0 && g.x <= coarse_size.x - 1.001 && g.y <= coarse_size.y - 1.001;
}

bool in_grid(vec2 g, vec2 size) {
	return size.x > 0.5 && g.x >= 0.0 && g.y >= 0.0 && g.x <= size.x - 1.001 && g.y <= size.y - 1.001;
}

// Which Montana layer holds a spot beyond the far terrain: 0 none (the far
// terrain), 1 city, 2 Helena, 3 state; and the spot on its grid.
int montana_layer(vec2 xz, out vec2 g) {
	g = (xz - far_origin) / far_spacing;
	if (in_grid(g, far_size) || state_size.x < 0.5) {
		return 0;
	}
	g = (xz - city_origin) / city_spacing;
	if (in_grid(g, city_size)) {
		return 1;
	}
	g = (xz - helena_origin) / helena_spacing;
	if (in_grid(g, helena_size)) {
		return 2;
	}
	g = clamp((xz - state_origin) / state_spacing, vec2(0.0), state_size - 1.001);
	return 3;
}

float terrain_height(vec2 xz) {
	vec2 g = (xz - detail_origin) / detail_spacing;
	if (in_detail(g)) {
		return grid_height(detail_map, g, detail_code);
	}
	g = (xz - coarse_origin) / coarse_spacing;
	if (in_coarse(g)) {
		return grid_height(coarse_map, g, coarse_code);
	}
	int m = montana_layer(xz, g);
	if (m == 1) {
		return grid_height(city_map, g, city_code);
	} else if (m == 2) {
		return grid_height(helena_map, g, helena_code);
	} else if (m == 3) {
		return grid_height(state_map, g, state_code);
	}
	g = clamp((xz - far_origin) / far_spacing, vec2(0.0), far_size - 1.001);
	return grid_height(far_map, g, far_code);
}

// Adds one sample's blue byte (surface kind and woods) to the running
// shares, weighted: made.x asphalt, .y gravel, .z levelled site, .w beyond
// the wall; and how wooded.
void add_surface(float byte_value, float weight, inout vec4 made, inout float wooded) {
	float kind = mod(byte_value, 8.0);
	wooded += weight * floor(byte_value / 8.0) / 31.0;
	if (kind > 0.5 && kind < 1.5) {
		made.x += weight;
	} else if (kind > 1.5 && kind < 2.5) {
		made.y += weight;
	} else if (kind > 2.5 && kind < 3.5) {
		made.z += weight;
	} else if (kind > 3.5 && kind < 4.5) {
		made.w += weight;
	}
}

float blue_byte(sampler2D map, ivec2 p) {
	return floor(texelFetch(map, p, 0).b * 255.0 + 0.5);
}

// The surface kinds and woods round a spot, blended from the four nearest
// samples, so the edges of runways and clearings run smoothly instead of in
// steps the size of the samples.
void surface_shares(vec2 xz, out vec4 made, out float wooded) {
	made = vec4(0.0);
	wooded = 0.0;
	// 0 detail, 1 coarse, 2 far.
	int which = 0;
	vec2 g = (xz - detail_origin) / detail_spacing;
	if (!in_detail(g)) {
		which = 1;
		g = (xz - coarse_origin) / coarse_spacing;
		if (!in_coarse(g)) {
			which = 2;
			int m = montana_layer(xz, g);
			if (m > 0) {
				which = 2 + m;
			} else {
				g = clamp((xz - far_origin) / far_spacing, vec2(0.0), far_size - 1.001);
			}
		}
	}
	vec2 corner = floor(g);
	vec2 f = g - corner;
	ivec2 p = ivec2(corner);
	float b00;
	float b10;
	float b01;
	float b11;
	if (which == 0) {
		b00 = blue_byte(detail_map, p);
		b10 = blue_byte(detail_map, p + ivec2(1, 0));
		b01 = blue_byte(detail_map, p + ivec2(0, 1));
		b11 = blue_byte(detail_map, p + ivec2(1, 1));
	} else if (which == 1) {
		b00 = blue_byte(coarse_map, p);
		b10 = blue_byte(coarse_map, p + ivec2(1, 0));
		b01 = blue_byte(coarse_map, p + ivec2(0, 1));
		b11 = blue_byte(coarse_map, p + ivec2(1, 1));
	} else if (which == 3) {
		b00 = blue_byte(city_map, p);
		b10 = blue_byte(city_map, p + ivec2(1, 0));
		b01 = blue_byte(city_map, p + ivec2(0, 1));
		b11 = blue_byte(city_map, p + ivec2(1, 1));
	} else if (which == 4) {
		b00 = blue_byte(helena_map, p);
		b10 = blue_byte(helena_map, p + ivec2(1, 0));
		b01 = blue_byte(helena_map, p + ivec2(0, 1));
		b11 = blue_byte(helena_map, p + ivec2(1, 1));
	} else if (which == 5) {
		b00 = blue_byte(state_map, p);
		b10 = blue_byte(state_map, p + ivec2(1, 0));
		b01 = blue_byte(state_map, p + ivec2(0, 1));
		b11 = blue_byte(state_map, p + ivec2(1, 1));
	} else {
		b00 = blue_byte(far_map, p);
		b10 = blue_byte(far_map, p + ivec2(1, 0));
		b01 = blue_byte(far_map, p + ivec2(0, 1));
		b11 = blue_byte(far_map, p + ivec2(1, 1));
	}
	add_surface(b00, (1.0 - f.x) * (1.0 - f.y), made, wooded);
	add_surface(b10, f.x * (1.0 - f.y), made, wooded);
	add_surface(b01, (1.0 - f.x) * f.y, made, wooded);
	add_surface(b11, f.x * f.y, made, wooded);
	// Sharpen the blend back into a clean edge along the smooth line.
	made = smoothstep(vec4(0.35), vec4(0.65), made);
}

