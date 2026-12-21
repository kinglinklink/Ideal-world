#pragma once
// Native copy of spawner.gd's _run_aero panel loop, reading each body's
// state straight from the physics server and putting the forces back on
// there: the whole tick of wing forces, engine calls included.

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/rid.hpp>
#include <godot_cpp/variant/typed_array.hpp>
#include <godot_cpp/variant/vector3.hpp>
#include <godot_cpp/variant/basis.hpp>

#include <vector>
#include <cstdint>

namespace iw {

class AeroKernel : public godot::RefCounted {
	GDCLASS(AeroKernel, godot::RefCounted)

public:
	struct Panel {
		int32_t body;
		godot::Vector3 arm;      // panel[1]
		godot::Vector3 normal;   // panel[2]
		double area;             // panel[3]
		bool no_drag;            // panel[4]
		bool skin;               // panel[5]
	};
	struct Body {
		godot::RID rid;
		godot::Vector3 local_centre;  // RigidBody3D.center_of_mass
		double mass;
		// this tick
		godot::Basis basis;
		godot::Vector3 origin, centre, velocity, spin, wind;
		double density;
		bool active;
		godot::Vector3 push, twist;
	};
	std::vector<Panel> panels;
	std::vector<Body> bodies;
	std::vector<godot::Vector3> winds;   // per body, set from outside (the weather)
	void set_winds(const godot::PackedVector3Array &p_winds) { winds.assign(p_winds.ptr(), p_winds.ptr() + p_winds.size()); }
	double lift_slope = 4.0, stall_low = 0, stall_high = 0, skin_max = 2.0, skin_hold = 0, skin_fade = 1.0;
	double sea_level_air = 1.225, base_elevation = 0.0, scale_height = 8500.0;

	void setup(const godot::TypedArray<godot::RID> &p_rids, const godot::PackedVector3Array &p_centres,
			const godot::PackedFloat64Array &p_masses, const godot::PackedInt32Array &p_panel_body,
			const godot::PackedVector3Array &p_arms, const godot::PackedVector3Array &p_normals,
			const godot::PackedFloat64Array &p_areas, const godot::PackedInt32Array &p_flags,
			const godot::PackedFloat64Array &p_constants);
	// Reads every body from the physics server and works out the push and
	// twist; returns them, two per body.
	godot::PackedVector3Array compute(double delta);
	godot::Array debug_body(int i);
	// compute(), then the forces put on through the physics server.
	void tick(double delta);
	double run_ticks(int ticks, double delta);

protected:
	static void _bind_methods();

private:
	void gather();
	void forces(double delta);
};

} // namespace iw
