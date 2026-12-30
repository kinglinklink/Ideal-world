#pragma once
// Native copy of spawner.gd's wheel blocks (Build 81, _run_wheels,
// _steer_wheel, _wheel_drive, _solve_wheels): each wheel's steering,
// motor, retraction, its look down the suspension for the ground and its
// spring, then each body's tyres, motors and brakes solved together, and the
// forces put on. Same sums in the same order as the GDScript, so the same
// answers to the last bit.

#include "links.h"
#include <godot_cpp/classes/physics_ray_query_parameters3d.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/object.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/basis.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/vector3.hpp>

#include <cstdint>
#include <vector>

namespace iw {

class WheelKernel : public godot::RefCounted {
	GDCLASS(WheelKernel, godot::RefCounted)

public:
	struct Wheel {
		int64_t uid, piece;
		godot::Dictionary links;
		uint32_t linked;   // which of PORTS are linked (Build 91): an unlinked one reads 0 without a look in links
		bool resolved;     // sources filled on the first run (they need the records)
		Links::Source sources[11];   // the linked ports' sources, by PORTS index
		// steering
		bool steers, steer_hold_idle, has_angle, reverse, inverted, level_retract, latched;
		double s_default, s_positive, s_negative, s_speed, s_easing;
		// motor
		double max_torque, max_speed, acceleration, hub_friction;
		bool idle_free, throttle;
		// spring
		double stiffness, damping;
		godot::Vector3 mount, axle, up, rest;
		double retract_from, retract_to;
		double radius, spin_inertia, tyre_friction, built, rest_length, up_travel, down_travel, retract_up, retract_rate;
		// state
		double spin, rate, setpoint, steer_rate, hold, travel, load, slip, retracted;
		bool grounded;
		godot::Vector3 centre, velocity;
		godot::Basis basis;
		bool gone;
	};
	std::vector<Wheel> wheels;

	void setup(const godot::Array &p_wheels);
	void set_exclude(const godot::Array &p_rids);
	// One tick. p_apply off (the cross-check): nothing is put on any body and
	// no output written; the forces it would have put on come back from
	// last_forces(). Returns the indices of wheels whose part has gone (to
	// break off), in order.
	godot::PackedInt32Array run(godot::Object *p_spawner, double p_delta, bool p_stressed, godot::Dictionary p_applied, bool p_apply);
	// Per wheel: spin, rate, setpoint, steer_rate, hold, travel, load, slip,
	// retracted, grounded, latched (11 a wheel).
	godot::PackedFloat64Array state() const;
	void set_state(const godot::PackedFloat64Array &p_state);
	// Per wheel: centre, velocity, basis x, y, z (5 a wheel), for a wheel
	// that breaks off.
	godot::PackedVector3Array poses() const;
	// What the last run put on (or would have): per push, the body's
	// instance id, a kind (0 force, 1 torque), the vector, the offset.
	godot::Array last_forces() const { return forces; }

protected:
	static void _bind_methods();

private:
	godot::Array exclude;
	// One ray query kept between ticks and set with its own setters (Build 91),
	// not made and set by name each tick.
	godot::Ref<godot::PhysicsRayQueryParameters3D> ray;
	godot::Array forces;
};

} // namespace iw
