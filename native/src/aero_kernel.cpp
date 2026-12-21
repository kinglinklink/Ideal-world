#include "aero_kernel.h"

#include <godot_cpp/classes/physics_server3d.hpp>
#include <godot_cpp/classes/physics_direct_body_state3d.hpp>
#include <godot_cpp/classes/time.hpp>
#include <godot_cpp/core/class_db.hpp>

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
}

void AeroKernel::gather() {
	PhysicsServer3D *server = PhysicsServer3D::get_singleton();
	for (size_t bi = 0; bi < bodies.size(); bi++) {
		Body &b = bodies[bi];
		PhysicsDirectBodyState3D *state = server->body_get_direct_state(b.rid);
		const Transform3D frame = state->get_transform();
		b.basis = frame.basis;
		b.origin = frame.origin;
		b.centre = frame.basis.xform(b.local_centre);
		b.velocity = state->get_linear_velocity();
		b.spin = state->get_angular_velocity();
		b.wind = bi < winds.size() ? winds[bi] : Vector3();
		b.density = sea_level_air * std::exp(-std::fmax((double)frame.origin.y + base_elevation, 0.0) / scale_height);
		b.active = !state->is_sleeping() && server->body_get_mode(b.rid) == PhysicsServer3D::BODY_MODE_RIGID;
		b.push = Vector3();
		b.twist = Vector3();
	}
}

void AeroKernel::forces(double delta) {
	for (const Panel &panel : panels) {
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
		const double sine = std::fmin(std::fabs(facing), 1.0);
		const double angle = std::asin(sine);
		double stalled;
		if (panel.skin) {
			stalled = angle <= skin_hold ? 0.0 : 1.0;
		} else {
			stalled = g_smoothstep(stall_low, stall_high, angle);
		}
		const double lift_gain = 1.0;
		const double drag_cut = 1.0;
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
				coefficient = angle <= skin_hold ? std::fmin(lift_slope * angle, skin_max) * gain
												 : skin_max * std::sin((3.1415926535897932384626433833 / 2.0 - angle) * skin_fade);
			} else {
				coefficient = g_lerp(lift_slope * angle * gain, std::sin(2.0 * angle), stalled);
			}
			force += lift_way * (real_t)(pressure * coefficient);
		}
		force = force.limit_length((real_t)(0.5 * b.mass * speed / delta));
		b.push += force;
		b.twist += from_mass_centre.cross(force);
	}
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
}

} // namespace iw
