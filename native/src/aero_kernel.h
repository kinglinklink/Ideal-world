#pragma once
// Native copy of spawner.gd's _run_aero panel loop and _run_body_drag,
// reading each body's state straight from the physics server and putting
// the forces back on there, in the same order as the GDScript. Same sums,
// same order, so the same forces to the last bit.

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
		bool has_panels;
		bool valid = false;
		bool frozen = false;
		bool asleep = false;
		// ground effect this tick: on, surface height, span, aspect ratio, flatness
		bool ground;
		double surface, span, aspect, flat;
		// this tick
		godot::Basis basis;
		godot::Vector3 origin, centre, velocity, spin, wind;
		double density;
		bool active;
		godot::Vector3 push, twist;
	};
	struct Drag {
		int32_t body;
		double area[3];
		godot::Vector3 point[3];   // each with its own axis's component set to the centre of mass's
	};
	std::vector<Panel> panels;
	std::vector<Body> bodies;
	std::vector<Drag> drags;
	double body_drag = 1.0;
	// Ground effect constants (spawner.gd, aero.gd)
	double ge_level_low = 0.5, ge_level_high = 0.85, ge_reach = 1.0, ge_lowest = 0.02, ge_max_gain = 1.6;
	double ge_rough_low = 0.05, ge_rough_high = 0.2;
	// Results of the last run()
	std::vector<godot::Vector3> panel_force;
	std::vector<uint8_t> panel_pushed;
	std::vector<int32_t> woken;
	std::vector<godot::Vector3> drag_log;   // force, arm, per drag push (only with p_log)
	std::vector<int32_t> drag_log_body;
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

	// The game's tick (Build 70): the drag outlines, then each tick run()
	// with the wind at each body and its ground effect (5 per body: on,
	// surface, span, aspect, flatness). With p_apply the forces go on
	// through the physics server; with p_log each panel's force and each
	// drag push are kept for the stress model and the cross-check.
	void set_masses(const godot::PackedVector3Array &p_centres, const godot::PackedFloat64Array &p_masses);
	void refresh_masses(const godot::Array &p_bodies);
	void set_drag(const godot::PackedInt32Array &p_body, const godot::PackedFloat64Array &p_areas,
			const godot::PackedVector3Array &p_points, double p_body_drag);
	void set_ground_constants(const godot::PackedFloat64Array &p_constants);
	void run(double delta, const godot::PackedVector3Array &p_winds, const godot::PackedFloat64Array &p_ground,
			bool p_apply, bool p_log);
	// The game's tick: as run(), but each body's state as its node has it,
	// which is what the GDScript reads (a node can lag its physics body for
	// a tick: one just made, one that has just gone to sleep). 6 Vector3 a
	// body in p_states: basis columns x, y, z, origin, linear and angular
	// velocity; p_flags 1 a body frozen, 2 asleep, 4 gone (not a valid node).
	void step(double delta, const godot::PackedVector3Array &p_winds, const godot::PackedFloat64Array &p_ground,
			const godot::PackedByteArray &p_flags, const godot::PackedVector3Array &p_states, bool p_apply, bool p_log);
	// The same tick in parts, with the ground effect worked out here
	// (spawner.gd _ground_effect): load() the bodies; if any craft is low,
	// ground_begin() with the first low body of each craft (in body order)
	// gives the five points under each craft whose surface heights
	// ground_end() takes; then finish().
	void load(const godot::PackedVector3Array &p_winds, const godot::PackedByteArray &p_flags,
			const godot::PackedVector3Array &p_states);
	// Which craft (bodies joined to each other) each body with panels is in.
	void set_crafts(const godot::PackedInt32Array &p_craft_of, int p_count);
	godot::PackedVector3Array ground_begin(const godot::PackedInt32Array &p_first_low);
	// The same as the GDScript's loop before load() (spawner.gd
	// _air_kernel_tick): each body read from its node, the wind at it
	// (weather.gd wind_at, with Weather.native_state()), then load(); and
	// with terrain, the first low body of each craft, as the GDScript picks
	// them, for ground_begin (empty when none is low).
	godot::PackedInt32Array load_nodes(const godot::Array &p_bodies, const godot::Array &p_weather,
			godot::Object *p_spawner, bool p_terrain, int64_t p_aero_count, double p_look);
	void ground_end(const godot::PackedFloat64Array &p_heights);
	void finish(double delta, bool p_apply, bool p_log);
	// Panels that got a force in the last run, and their forces.
	godot::PackedInt32Array pushed_panels() const;
	godot::PackedVector3Array panel_forces() const;
	// Every body's push and twist from the wings, two per body.
	godot::PackedVector3Array body_pushes() const;
	// Bodies the drag pushed (spawner.gd wakes them), in order.
	godot::PackedInt32Array woken_bodies() const;
	// Each drag push: force and arm (two per push) and its body.
	godot::PackedVector3Array drag_pushes() const;
	godot::PackedInt32Array drag_push_bodies() const;
protected:
	static void _bind_methods();

private:
	void gather();
	void take_inputs(const godot::PackedVector3Array &p_winds, const godot::PackedFloat64Array &p_ground);
	struct Craft {
		bool made = false;
		godot::Vector3 side, ahead;
		double low = 0.0, high = 0.0, level_area = 0.0, area = 0.0;
		godot::Vector3 weighted;
		bool sampled = false;
		godot::Vector3 middle;
		double span = 0.0, aspect = 0.0;
		bool on = false;
		double surface = 0.0, flat = 0.0;
	};
	std::vector<int32_t> craft_of;
	std::vector<Craft> crafts;
	std::vector<int32_t> sampled;   // crafts in ground_begin's order
	void forces(double delta);
	void drag(bool p_apply, bool p_log);
	bool ground_on = false;
};

} // namespace iw
