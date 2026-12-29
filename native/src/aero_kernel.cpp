#include "aero_kernel.h"

#include <godot_cpp/classes/engine.hpp>
#include <godot_cpp/classes/rigid_body3d.hpp>

#include <godot_cpp/classes/physics_server3d.hpp>
#include <godot_cpp/classes/physics_direct_body_state3d.hpp>
#include <godot_cpp/classes/time.hpp>
#include <godot_cpp/core/class_db.hpp>

#include <godot_cpp/variant/utility_functions.hpp>

#include <cmath>

using namespace godot;

namespace iw {

static inline double g_smoothstep(double from, double to, double s) {
	double t = (s - from) / (to - from);
	t = t < 0.0 ? 0.0 : (t > 1.0 ? 1.0 : t);
	return t * t * (3.0 - 2.0 * t);
}
static inline double g_lerp(double a, double b, double t) { return a + (b - a) * t; }
static inline double g_sign(double v) { return v > 0.0 ? 1.0 : (v < 0.0 ? -1.0 : 0.0); }
static inline double g_min(double a, double b) { return a < b ? a : b; }
static inline double g_max(double a, double b) { return a > b ? a : b; }
static const double G_PI = 3.1415926535897932384626433833;
static const double G_TAU = 6.2831853071795864769252867666;

// aero.gd's ground effect sums.
static inline double finite_lift_slope(double aspect) {
	return G_TAU * aspect / (2.0 + std::sqrt(aspect * aspect + 4.0));
}

void AeroKernel::setup(const TypedArray<RID> &p_rids, const PackedVector3Array &p_centres, const PackedFloat64Array &p_masses,
		const PackedInt32Array &p_panel_body, const PackedVector3Array &p_arms, const PackedVector3Array &p_normals,
		const PackedFloat64Array &p_areas, const PackedInt32Array &p_flags, const PackedFloat64Array &p_constants) {
	bodies.clear();
	for (int64_t i = 0; i < p_rids.size(); i++) {
		Body b;
		b.rid = p_rids[i];
		b.local_centre = p_centres[i];
		b.mass = p_masses[i];
		b.density = 0.0;
		b.active = true;
		b.has_panels = false;
		b.ground = false;
		b.surface = b.span = b.aspect = b.flat = 0.0;
		bodies.push_back(b);
	}
	panels.clear();
	for (int64_t i = 0; i < p_panel_body.size(); i++) {
		Panel p;
		p.body = p_panel_body[i];
		p.arm = p_arms[i];
		p.normal = p_normals[i];
		p.area = p_areas[i];
		p.no_drag = (p_flags[i] & 1) != 0;
		p.skin = (p_flags[i] & 2) != 0;
		panels.push_back(p);
		if (p.body >= 0 && p.body < (int32_t)bodies.size()) {
			bodies[p.body].has_panels = true;
		}
	}
	// lift slope, stall low, stall high, skin max, skin hold, skin fade, sea-level air, base elevation, scale height
	lift_slope = p_constants[0];
	stall_low = p_constants[1];
	stall_high = p_constants[2];
	skin_max = p_constants[3];
	skin_hold = p_constants[4];
	skin_fade = p_constants[5];
	sea_level_air = p_constants[6];
	base_elevation = p_constants[7];
	scale_height = p_constants[8];
	drags.clear();
	panel_force.assign(panels.size(), Vector3());
	panel_pushed.assign(panels.size(), 0);
}

// Build 77: a body's mass and centre of mass changed and nothing else
// (spawner.gd set_part_mass, a tank as it drains): the same as setting up
// again with them, without the rest.
void AeroKernel::set_masses(const PackedVector3Array &p_centres, const PackedFloat64Array &p_masses) {
	for (int64_t i = 0; i < p_centres.size() && i < (int64_t)bodies.size(); i++) {
		bodies[i].local_centre = p_centres[i];
		bodies[i].mass = p_masses[i];
	}
}

// The same, read from the bodies (p_bodies: spawner.gd _air_bodies, in the
// kernel's order), with each drag point's own axis moved to the new centre,
// as spawner.gd _set_up_air_kernel puts them.
void AeroKernel::refresh_masses(const Array &p_bodies) {
	for (int64_t i = 0; i < p_bodies.size() && i < (int64_t)bodies.size(); i++) {
		RigidBody3D *body = Object::cast_to<RigidBody3D>(p_bodies[i].get_validated_object());
		if (body == nullptr) {
			continue;
		}
		bodies[i].local_centre = body->get_center_of_mass();
		bodies[i].mass = body->get_mass();
	}
	for (Drag &d : drags) {
		if (d.body < 0 || d.body >= (int32_t)bodies.size()) {
			continue;
		}
		for (int axis = 0; axis < 3; axis++) {
			d.point[axis][axis] = bodies[d.body].local_centre[axis];
		}
	}
}

void AeroKernel::set_ground_constants(const PackedFloat64Array &p_constants) {
	// level low, level high, reach, lowest, max gain
	ge_level_low = p_constants[0];
	ge_level_high = p_constants[1];
	ge_reach = p_constants[2];
	ge_lowest = p_constants[3];
	ge_max_gain = p_constants[4];
	if (p_constants.size() > 6) {
		ge_rough_low = p_constants[5];
		ge_rough_high = p_constants[6];
	}
}

void AeroKernel::set_drag(const PackedInt32Array &p_body, const PackedFloat64Array &p_areas,
		const PackedVector3Array &p_points, double p_body_drag) {
	drags.clear();
	body_drag = p_body_drag;
	for (int64_t i = 0; i < p_body.size(); i++) {
		Drag d;
		d.body = p_body[i];
		for (int axis = 0; axis < 3; axis++) {
			d.area[axis] = p_areas[i * 3 + axis];
			d.point[axis] = p_points[i * 3 + axis];
		}
		drags.push_back(d);
	}
}

void AeroKernel::gather() {
	PhysicsServer3D *server = PhysicsServer3D::get_singleton();
	for (size_t bi = 0; bi < bodies.size(); bi++) {
		Body &b = bodies[bi];
		b.push = Vector3();
		b.twist = Vector3();
		PhysicsDirectBodyState3D *state = server->body_get_direct_state(b.rid);
		if (state == nullptr) {
			b.active = false;
			b.valid = false;
			continue;
		}
		b.valid = true;
		const Transform3D frame = state->get_transform();
		b.basis = frame.basis;
		b.origin = frame.origin;
		b.centre = frame.basis.xform(b.local_centre);
		b.velocity = state->get_linear_velocity();
		b.spin = state->get_angular_velocity();
		b.wind = bi < winds.size() ? winds[bi] : Vector3();
		// Aero.air_density
		b.density = sea_level_air * UtilityFunctions::exp(-g_max((double)frame.origin.y + base_elevation, 0.0) / scale_height);
		const PhysicsServer3D::BodyMode mode = server->body_get_mode(b.rid);
		b.frozen = mode == PhysicsServer3D::BODY_MODE_STATIC || mode == PhysicsServer3D::BODY_MODE_KINEMATIC;
		b.active = !(b.frozen || state->is_sleeping());
	}
}

void AeroKernel::forces(double delta) {
	for (size_t pi = 0; pi < panels.size(); pi++) {
		const Panel &panel = panels[pi];
		panel_pushed[pi] = 0;
		Body &b = bodies[panel.body];
		if (!b.active) {
			continue;
		}
		const Vector3 arm = b.basis.xform(panel.arm);
		const Vector3 from_mass_centre = arm - b.centre;
		const Vector3 moving = b.velocity + b.spin.cross(from_mass_centre) - b.wind;
		const double speed = moving.length();
		if (speed < 0.05) {
			continue;
		}
		const Vector3 normal = b.basis.xform(panel.normal);
		const Vector3 heading = moving / (real_t)speed;
		const double facing = heading.dot(normal);
		const double sine = g_min(std::fabs(facing), 1.0);
		const double angle = std::asin(sine);
		double stalled;
		if (panel.skin) {
			stalled = angle <= skin_hold ? 0.0 : 1.0;
		} else {
			stalled = g_smoothstep(stall_low, stall_high, angle);
		}
		double lift_gain = 1.0;
		double drag_cut = 1.0;
		if (ground_on && b.ground) {
			const double strength = g_smoothstep(ge_level_low, ge_level_high, std::fabs((double)normal.y)) * b.flat;
			const double high = ((double)b.origin.y + (double)arm.y - b.surface) / b.span;
			if (strength > 0.0 && high < ge_reach) {
				// Aero.ground_effect_drag_cut
				double cut = 1.0;
				if (!(high >= ge_reach)) {
					const double ratio = 16.0 * g_max(high, ge_lowest);
					cut = ratio * ratio / (1.0 + ratio * ratio);
				}
				drag_cut = 1.0 - (1.0 - cut) * strength;
				// Aero.ground_effect_lift_gain
				double gain_free = 1.0;
				if (!(cut >= 1.0)) {
					const double free = finite_lift_slope(b.aspect);
					gain_free = g_min(finite_lift_slope(b.aspect / g_max(cut, 0.01)) / free, ge_max_gain);
				}
				lift_gain = 1.0 + (gain_free - 1.0) * strength;
			}
		}
		const double pressure = 0.5 * b.density * speed * speed * panel.area;
		Vector3 force;
		if (!panel.no_drag) {
			force = -heading * (real_t)(pressure * (0.01 + 2.0 * sine * sine * g_lerp(drag_cut, 1.0, stalled)));
		}
		const Vector3 across = normal - heading * (real_t)facing;
		if ((double)across.length_squared() > 0.00000001) {
			const Vector3 lift_way = across.normalized() * (real_t)(-g_sign(facing));
			const double gain = lift_way.y > 0.0 ? lift_gain : 1.0;
			double coefficient;
			if (panel.skin) {
				coefficient = angle <= skin_hold ? g_min(lift_slope * angle, skin_max) * gain
												 : skin_max * UtilityFunctions::sin((G_PI / 2.0 - angle) * skin_fade);
			} else {
				coefficient = g_lerp(lift_slope * angle * gain, UtilityFunctions::sin(2.0 * angle), stalled);
			}
			force += lift_way * (real_t)(pressure * coefficient);
		}
		force = force.limit_length((real_t)(0.5 * b.mass * speed / delta));
		b.push += force;
		b.twist += from_mass_centre.cross(force);
		panel_force[pi] = force;
		panel_pushed[pi] = 1;
	}
}

// spawner.gd _run_body_drag, for the bodies that aren't ordnance.
void AeroKernel::drag(bool p_apply, bool p_log) {
	PhysicsServer3D *server = PhysicsServer3D::get_singleton();
	woken.clear();
	drag_log.clear();
	drag_log_body.clear();
	for (const Drag &d : drags) {
		const Body &b = bodies[d.body];
		if (!b.valid || b.frozen) {
			continue;
		}
		const Vector3 centre = b.basis.xform(b.local_centre);
		bool pushed = false;
		for (int axis = 0; axis < 3; axis++) {
			const double area = d.area[axis];
			if (area <= 0.0) {
				continue;
			}
			const Vector3 arm = b.basis.xform(d.point[axis]);
			const Vector3 direction = b.basis.get_column(axis).normalized();
			// Spawner.velocity_at
			const Vector3 from_mass_centre = arm - centre;
			const Vector3 velocity = b.velocity + b.spin.cross(from_mass_centre);
			const double speed = (velocity - b.wind).dot(direction);
			if (std::fabs(speed) < 0.5) {
				continue;
			}
			double force = 0.5 * b.density * body_drag * area * speed * std::fabs(speed);
			force = g_min(std::fabs(force), b.mass * std::fabs(speed) * (double)Engine::get_singleton()->get_physics_ticks_per_second() * 0.5) * g_sign(force);
			const Vector3 push = -direction * (real_t)force;
			if (p_apply) {
				server->body_apply_force(b.rid, push, arm);
			}
			if (p_log) {
				drag_log.push_back(push);
				drag_log.push_back(arm);
				drag_log_body.push_back(d.body);
			}
			pushed = true;
		}
		if (pushed) {
			woken.push_back(d.body);
		}
	}
}

void AeroKernel::take_inputs(const PackedVector3Array &p_winds, const PackedFloat64Array &p_ground) {
	winds.assign(p_winds.ptr(), p_winds.ptr() + p_winds.size());
	ground_on = false;
	for (size_t i = 0; i < bodies.size(); i++) {
		Body &b = bodies[i];
		if ((int64_t)(i * 5 + 4) < p_ground.size() && p_ground[i * 5] != 0.0) {
			b.ground = true;
			b.surface = p_ground[i * 5 + 1];
			b.span = p_ground[i * 5 + 2];
			b.aspect = p_ground[i * 5 + 3];
			b.flat = p_ground[i * 5 + 4];
			ground_on = true;
		} else {
			b.ground = false;
		}
	}
}

void AeroKernel::run(double delta, const PackedVector3Array &p_winds, const PackedFloat64Array &p_ground,
		bool p_apply, bool p_log) {
	take_inputs(p_winds, p_ground);
	gather();
	finish(delta, p_apply, p_log);
}

void AeroKernel::step(double delta, const PackedVector3Array &p_winds, const PackedFloat64Array &p_ground,
		const PackedByteArray &p_flags, const PackedVector3Array &p_states, bool p_apply, bool p_log) {
	load(p_winds, p_flags, p_states);
	take_inputs(p_winds, p_ground);
	finish(delta, p_apply, p_log);
}

void AeroKernel::load(const PackedVector3Array &p_winds, const PackedByteArray &p_flags, const PackedVector3Array &p_states) {
	winds.assign(p_winds.ptr(), p_winds.ptr() + p_winds.size());
	ground_on = false;
	for (size_t i = 0; i < bodies.size(); i++) {
		Body &b = bodies[i];
		b.ground = false;
		b.push = Vector3();
		b.twist = Vector3();
		const uint8_t flags = i < (size_t)p_flags.size() ? p_flags[i] : 4;
		if ((flags & 4) != 0 || (int64_t)(i * 6 + 5) >= p_states.size()) {
			b.valid = false;
			b.active = false;
			continue;
		}
		b.valid = true;
		b.frozen = (flags & 1) != 0;
		// spawner.gd: not ((body.freeze or body.sleeping) and body != held_body)
		b.active = !(b.frozen || (flags & 2) != 0);
		b.basis = Basis(p_states[i * 6], p_states[i * 6 + 1], p_states[i * 6 + 2]);   // columns x, y, z
		b.origin = p_states[i * 6 + 3];
		b.velocity = p_states[i * 6 + 4];
		b.spin = p_states[i * 6 + 5];
		b.centre = b.basis.xform(b.local_centre);
		b.wind = i < winds.size() ? winds[i] : Vector3();
		// Aero.air_density
		b.density = sea_level_air * UtilityFunctions::exp(-g_max((double)b.origin.y + base_elevation, 0.0) / scale_height);
	}
}


// weather.gd wind_at, from Weather.native_state(): [has an instance,
// tunnel_radius, tunnel_centre, tunnel_air, Origin.offset, the wind speed
// (the override or the weather's own), gust, wind_angle, _time, sources].
// Weather.native_state() read once (Build 86): the Array's items were read
// again for every body, which took most of the wings' upkeep.
struct WindState {
	bool has = false;
	double tunnel_radius = 0.0;
	Vector3 tunnel_centre, tunnel_air, offset;
	double base = 0.0, gust = 0.0, angle = 0.0, time = 0.0;
	Array sources;
	int64_t source_count = 0;
};

static WindState wind_state(const Array &p_weather) {
	WindState w;
	w.tunnel_radius = p_weather[1];
	w.offset = p_weather[4];
	if (w.tunnel_radius > 0.0) {
		w.tunnel_centre = p_weather[2];
		w.tunnel_air = p_weather[3];
	}
	w.has = p_weather[0];
	if (w.has) {
		w.base = p_weather[5];
		w.gust = p_weather[6];
		w.angle = p_weather[7];
		w.time = p_weather[8];
		w.sources = p_weather[9];
		w.source_count = w.sources.size();
	}
	return w;
}

static Vector3 wind_from(const Vector3 &p_world, const WindState &w) {
	if (w.tunnel_radius > 0.0) {
		if ((double)(p_world + w.offset).distance_to(w.tunnel_centre) < w.tunnel_radius) {
			return w.tunnel_air;
		}
	}
	if (!w.has) {
		return Vector3();
	}
	double height = g_max((double)p_world.y - (-20.40), 2.0);
	double rise = UtilityFunctions::pow(height / 10.0, 1.0 / 7.0);
	rise = rise < 0.6 ? 0.6 : (rise > 2.0 ? 2.0 : rise);
	Vector3 map = p_world + w.offset;
	double gusting = 1.0 + w.gust * (0.6 * UtilityFunctions::sin(0.31 * w.time + (double)map.x * 0.0021)
			+ 0.4 * UtilityFunctions::sin(0.83 * w.time + 1.7 + (double)map.z * 0.0033));
	double speed = w.base * gusting * rise;
	Vector3 wind = Vector3((real_t)UtilityFunctions::cos(w.angle), 0.0, (real_t)UtilityFunctions::sin(w.angle)) * (real_t)speed;
	for (int64_t i = 0; i < w.source_count; i++) {
		Variant item = w.sources[i];
		Object *source = item.get_validated_object();
		if (source != nullptr) {
			wind += (Vector3)source->call("wind_at", p_world);
		}
	}
	return wind;
}

Vector3 wind_at(const Vector3 &p_world, const Array &p_weather) {
	return wind_from(p_world, wind_state(p_weather));
}

PackedInt32Array AeroKernel::load_nodes(const Array &p_bodies, const Array &p_weather, Object *p_spawner, bool p_terrain,
		int64_t p_aero_count, double p_look) {
	int64_t count = p_bodies.size();
	PackedVector3Array winds;
	winds.resize(count);
	PackedByteArray flags;
	flags.resize(count);
	PackedVector3Array states;
	states.resize(count * 6);
	const WindState weather = wind_state(p_weather);
	for (int64_t i = 0; i < count; i++) {
		Variant item = p_bodies[i];
		Object *object = item.get_validated_object();
		RigidBody3D *body = object ? Object::cast_to<RigidBody3D>(object) : nullptr;
		if (body == nullptr) {
			flags[i] = 4;
			continue;
		}
		Transform3D frame = body->get_global_transform();
		Vector3 at = frame.origin;
		winds[i] = wind_from(at, weather);
		flags[i] = (body->is_freeze_enabled() ? 1 : 0) | (body->is_sleeping() ? 2 : 0);
		int64_t base = i * 6;
		states[base] = frame.basis.get_column(0);
		states[base + 1] = frame.basis.get_column(1);
		states[base + 2] = frame.basis.get_column(2);
		states[base + 3] = at;
		states[base + 4] = body->get_linear_velocity();
		states[base + 5] = body->get_angular_velocity();
	}
	load(winds, flags, states);
	PackedInt32Array first_low;
	if (!p_terrain) {
		return first_low;
	}
	std::vector<bool> made;
	for (int64_t i = 0; i < p_aero_count && i < count; i++) {
		if (flags[i] != 0) {
			continue;
		}
		int32_t craft = (size_t)i < craft_of.size() ? craft_of[i] : -1;
		if (craft >= 0 && (size_t)craft < made.size() && made[craft]) {
			continue;
		}
		Vector3 at = states[i * 6 + 3];
		if ((double)at.y - (double)p_spawner->call("surface_height", at) < p_look) {
			if (craft >= 0) {
				if ((size_t)craft >= made.size()) {
					made.resize(craft + 1, false);
				}
				made[craft] = true;
			}
			first_low.push_back((int32_t)i);
		}
	}
	return first_low;
}

void AeroKernel::set_crafts(const PackedInt32Array &p_craft_of, int p_count) {
	craft_of.assign(p_craft_of.ptr(), p_craft_of.ptr() + p_craft_of.size());
	crafts.assign(p_count > 0 ? p_count : 0, Craft());
}

// spawner.gd _ground_effect, up to the surface heights it reads.
PackedVector3Array AeroKernel::ground_begin(const PackedInt32Array &p_first_low) {
	for (Craft &craft : crafts) {
		craft = Craft();
	}
	sampled.clear();
	PackedVector3Array points;
	// A craft for each body that is the first low one of its craft.
	for (int64_t n = 0; n < p_first_low.size(); n++) {
		const int32_t i = p_first_low[n];
		if (i < 0 || i >= (int32_t)craft_of.size() || i >= (int32_t)bodies.size()) {
			continue;
		}
		const int32_t k = craft_of[i];
		if (k < 0 || k >= (int32_t)crafts.size() || crafts[k].made) {
			continue;
		}
		const Body &b = bodies[i];
		Craft &craft = crafts[k];
		craft.made = true;
		Vector3 flat_speed = b.velocity;
		flat_speed.y = 0.0;
		Vector3 ahead;
		if ((double)flat_speed.length() > 1.0) {
			ahead = flat_speed.normalized();
		} else {
			ahead = (b.basis.xform(Vector3(0, 0, -1)) * Vector3(1, 0, 1)).normalized();
		}
		if (ahead == Vector3()) {
			ahead = Vector3(0, 0, -1);
		}
		craft.side = Vector3(0, 1, 0).cross(ahead).normalized();
		craft.ahead = ahead;
		craft.low = INFINITY;
		craft.high = -INFINITY;
		craft.level_area = 0.0;
		craft.weighted = Vector3();
		craft.area = 0.0;
		sampled.push_back(k);
	}
	if (sampled.empty()) {
		return points;
	}
	// Each level panel's spread across the way the craft goes, and its area.
	for (const Panel &panel : panels) {
		if (panel.body < 0 || panel.body >= (int32_t)craft_of.size()) {
			continue;
		}
		const int32_t k = craft_of[panel.body];
		if (k < 0 || k >= (int32_t)crafts.size() || !crafts[k].made) {
			continue;
		}
		const Body &b = bodies[panel.body];
		Craft &craft = crafts[k];
		const Vector3 normal = b.basis.xform(panel.normal);
		const double level = std::fabs((double)normal.y);
		if (level < ge_level_low) {
			continue;
		}
		const Vector3 at = b.origin + b.basis.xform(panel.arm);
		const double area = panel.area;
		const double half = 0.5 * std::sqrt(area);
		const double along = at.dot(craft.side);
		craft.low = g_min(craft.low, along - half);
		craft.high = g_max(craft.high, along + half);
		craft.level_area = craft.level_area + area * level;
		craft.weighted = craft.weighted + at * (real_t)area;
		craft.area = craft.area + area;
	}
	// Five points under each: the middle, half a span to each side, ahead and behind.
	std::vector<int32_t> kept;
	for (int32_t k : sampled) {
		Craft &craft = crafts[k];
		if (craft.level_area <= 0.0) {
			continue;
		}
		craft.sampled = true;
		craft.span = g_max(craft.high - craft.low, 0.25);
		const double aspect = craft.span * craft.span / craft.level_area;
		craft.aspect = aspect < 0.5 ? 0.5 : (aspect > 30.0 ? 30.0 : aspect);
		craft.middle = craft.weighted / (real_t)craft.area;
		const Vector3 side = craft.side * (real_t)(0.5 * craft.span);
		const Vector3 ahead = craft.ahead * (real_t)(0.5 * craft.span);
		points.push_back(craft.middle);
		points.push_back(craft.middle + side);
		points.push_back(craft.middle - side);
		points.push_back(craft.middle + ahead);
		points.push_back(craft.middle - ahead);
		kept.push_back(k);
	}
	sampled = kept;
	return points;
}

void AeroKernel::ground_end(const PackedFloat64Array &p_heights) {
	for (size_t n = 0; n < sampled.size(); n++) {
		Craft &craft = crafts[sampled[n]];
		if ((int64_t)(n * 5 + 4) >= p_heights.size()) {
			continue;
		}
		double lowest = INFINITY;
		double highest = -INFINITY;
		double total = 0.0;
		for (int s = 0; s < 5; s++) {
			const double height = p_heights[n * 5 + s];
			lowest = g_min(lowest, height);
			highest = g_max(highest, height);
			total += height;
		}
		const double surface = total / 5.0;
		if ((double)craft.middle.y - surface > craft.span * ge_reach + 0.5 * craft.span) {
			continue;
		}
		const double flat = 1.0 - g_smoothstep(ge_rough_low, ge_rough_high, (highest - lowest) / craft.span);
		if (flat <= 0.0) {
			continue;
		}
		craft.on = true;
		craft.surface = surface;
		craft.flat = flat;
	}
	for (size_t i = 0; i < bodies.size() && i < craft_of.size(); i++) {
		const int32_t k = craft_of[i];
		Body &b = bodies[i];
		if (k >= 0 && k < (int32_t)crafts.size() && crafts[k].on) {
			b.ground = true;
			b.surface = crafts[k].surface;
			b.span = crafts[k].span;
			b.aspect = crafts[k].aspect;
			b.flat = crafts[k].flat;
			ground_on = true;
		} else {
			b.ground = false;
		}
	}
}

void AeroKernel::finish(double delta, bool p_apply, bool p_log) {
	forces(delta);
	if (p_apply) {
		PhysicsServer3D *server = PhysicsServer3D::get_singleton();
		for (const Body &b : bodies) {
			if (b.active && b.has_panels && b.push != Vector3()) {
				server->body_apply_central_force(b.rid, b.push);
				server->body_apply_torque(b.rid, b.twist);
			}
		}
	}
	drag(p_apply, p_log);
}

PackedInt32Array AeroKernel::pushed_panels() const {
	PackedInt32Array out;
	for (size_t i = 0; i < panels.size(); i++) {
		if (panel_pushed[i]) {
			out.push_back((int32_t)i);
		}
	}
	return out;
}

PackedVector3Array AeroKernel::panel_forces() const {
	PackedVector3Array out;
	for (size_t i = 0; i < panels.size(); i++) {
		if (panel_pushed[i]) {
			out.push_back(panel_force[i]);
		}
	}
	return out;
}

PackedVector3Array AeroKernel::body_pushes() const {
	PackedVector3Array out;
	out.resize(bodies.size() * 2);
	for (size_t i = 0; i < bodies.size(); i++) {
		out.set(i * 2, bodies[i].push);
		out.set(i * 2 + 1, bodies[i].twist);
	}
	return out;
}

PackedInt32Array AeroKernel::woken_bodies() const {
	PackedInt32Array out;
	for (int32_t i : woken) {
		out.push_back(i);
	}
	return out;
}

PackedVector3Array AeroKernel::drag_pushes() const {
	PackedVector3Array out;
	for (const Vector3 &v : drag_log) {
		out.push_back(v);
	}
	return out;
}

PackedInt32Array AeroKernel::drag_push_bodies() const {
	PackedInt32Array out;
	for (int32_t i : drag_log_body) {
		out.push_back(i);
	}
	return out;
}

PackedVector3Array AeroKernel::compute(double delta) {
	gather();
	forces(delta);
	PackedVector3Array out;
	out.resize(bodies.size() * 2);
	for (size_t i = 0; i < bodies.size(); i++) {
		out.set(i * 2, bodies[i].push);
		out.set(i * 2 + 1, bodies[i].twist);
	}
	return out;
}

Array AeroKernel::debug_body(int i) {
	gather();
	Body &b = bodies[i];
	Array out;
	out.push_back(Transform3D(b.basis, b.origin));
	out.push_back(b.centre);
	out.push_back(b.velocity);
	out.push_back(b.spin);
	out.push_back(b.wind);
	out.push_back(b.density);
	out.push_back(b.active);
	out.push_back(b.mass);
	return out;
}

void AeroKernel::tick(double delta) {
	gather();
	forces(delta);
	PhysicsServer3D *server = PhysicsServer3D::get_singleton();
	for (const Body &b : bodies) {
		if (b.active && b.push != Vector3()) {
			server->body_apply_central_force(b.rid, b.push);
			server->body_apply_torque(b.rid, b.twist);
		}
	}
}

double AeroKernel::run_ticks(int ticks, double delta) {
	const uint64_t started = Time::get_singleton()->get_ticks_usec();
	for (int t = 0; t < ticks; t++) {
		tick(delta);
	}
	return double(Time::get_singleton()->get_ticks_usec() - started) / 1000.0;
}

void AeroKernel::_bind_methods() {
	ClassDB::bind_method(D_METHOD("setup", "rids", "centres", "masses", "panel_body", "arms", "normals", "areas", "flags", "constants"), &AeroKernel::setup);
	ClassDB::bind_method(D_METHOD("compute", "delta"), &AeroKernel::compute);
	ClassDB::bind_method(D_METHOD("debug_body", "i"), &AeroKernel::debug_body);
	ClassDB::bind_method(D_METHOD("set_winds", "winds"), &AeroKernel::set_winds);
	ClassDB::bind_method(D_METHOD("tick", "delta"), &AeroKernel::tick);
	ClassDB::bind_method(D_METHOD("run_ticks", "ticks", "delta"), &AeroKernel::run_ticks);
	ClassDB::bind_method(D_METHOD("set_masses", "centres", "masses"), &AeroKernel::set_masses);
	ClassDB::bind_method(D_METHOD("refresh_masses", "bodies"), &AeroKernel::refresh_masses);
	ClassDB::bind_method(D_METHOD("set_drag", "body", "areas", "points", "body_drag"), &AeroKernel::set_drag);
	ClassDB::bind_method(D_METHOD("set_ground_constants", "constants"), &AeroKernel::set_ground_constants);
	ClassDB::bind_method(D_METHOD("run", "delta", "winds", "ground", "apply", "log"), &AeroKernel::run);
	ClassDB::bind_method(D_METHOD("step", "delta", "winds", "ground", "flags", "states", "apply", "log"), &AeroKernel::step);
	ClassDB::bind_method(D_METHOD("load", "winds", "flags", "states"), &AeroKernel::load);
	ClassDB::bind_method(D_METHOD("load_nodes", "bodies", "weather", "spawner", "terrain", "aero_count", "look"), &AeroKernel::load_nodes);
	ClassDB::bind_method(D_METHOD("set_crafts", "craft_of", "count"), &AeroKernel::set_crafts);
	ClassDB::bind_method(D_METHOD("ground_begin", "first_low"), &AeroKernel::ground_begin);
	ClassDB::bind_method(D_METHOD("ground_end", "heights"), &AeroKernel::ground_end);
	ClassDB::bind_method(D_METHOD("finish", "delta", "apply", "log"), &AeroKernel::finish);
	ClassDB::bind_method(D_METHOD("pushed_panels"), &AeroKernel::pushed_panels);
	ClassDB::bind_method(D_METHOD("panel_forces"), &AeroKernel::panel_forces);
	ClassDB::bind_method(D_METHOD("body_pushes"), &AeroKernel::body_pushes);
	ClassDB::bind_method(D_METHOD("woken_bodies"), &AeroKernel::woken_bodies);
	ClassDB::bind_method(D_METHOD("drag_pushes"), &AeroKernel::drag_pushes);
	ClassDB::bind_method(D_METHOD("drag_push_bodies"), &AeroKernel::drag_push_bodies);
}

} // namespace iw
