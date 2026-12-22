#pragma once
// Native copy of stress.gd's _check_body (phase D of native/BRIEF.md): each
// part's own load, the forces put on it, the contacts, then the loads handed
// in along the load tree from the outermost part, with each face's stress
// over its limit. Same sums in the same order as the GDScript.

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/basis.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_int64_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/rid.hpp>
#include <godot_cpp/variant/transform3d.hpp>
#include <godot_cpp/variant/vector3.hpp>

#include <unordered_map>
#include <vector>

namespace iw {

class StressKernel : public godot::RefCounted {
	GDCLASS(StressKernel, godot::RefCounted)

public:
	std::vector<godot::Vector3> applied;
	std::unordered_map<int64_t, int32_t> applied_of;   // piece -> index in applied

	// frame: to_local's three columns, then spin, accel, turn rate, gravity
	// and the centre of mass, all in the body's space (8 vectors); from_world
	// is the node's global transform inverted, for the contacts.
	// tree: order (piece ids), masses, middles, ups, faces, up_faces, areas,
	// moduli, limits, slot (piece -> index), mass.
	// Writes each face's ratio into p_ratio and the checks-in-a-row into
	// p_over, as the GDScript does. Returns [worst piece, stress, limit],
	// worst -1 for none.
	godot::Array check_body(const godot::RID &p_body, const godot::PackedVector3Array &p_frame, const godot::Transform3D &p_from_world,
			const godot::PackedInt64Array &p_order, const godot::PackedFloat64Array &p_masses,
			const godot::PackedVector3Array &p_middles, const godot::PackedInt32Array &p_ups,
			const godot::PackedVector3Array &p_faces, const godot::PackedVector3Array &p_up_faces,
			const godot::PackedFloat64Array &p_areas, const godot::PackedFloat64Array &p_moduli,
			const godot::PackedFloat64Array &p_limits, const godot::Dictionary &p_slot, double p_mass,
			double p_per_second, int64_t p_break_checks, godot::Dictionary p_ratio, godot::Dictionary p_over);

	// This check's applied forces (spawner.applied), in the dictionary's order.
	void set_applied(const godot::PackedInt64Array &p_keys, const godot::PackedVector3Array &p_values);

	// stress.gd run's loop over the bodies (the part between set_applied and
	// the breaking): each awake body that isn't ordnance has its motion
	// noted in p_motion and, with a load tree (p_stress._tree_for when it
	// has none or its parts changed), is checked as _check_body does.
	// Returns the pieces doomed, in order; p_why gets [stress, limit] for each.
	godot::Array run_bodies(const godot::Array &p_bodies, const godot::Dictionary &p_body_pieces,
			const godot::Dictionary &p_payload_safe, godot::Dictionary p_motion, const godot::Dictionary &p_trees,
			godot::Object *p_stress, int64_t p_mass_changes, double p_interval, double p_per_second,
			int64_t p_break_checks, godot::Dictionary p_ratio, godot::Dictionary p_over, godot::Dictionary p_why);

	// spawner.gd _run_crash_damage's loop over the bodies: each body's speed
	// history, the knocks to read (_note_hit), the touches with _g_proof,
	// and each body past the safe g handed to _crash_body. With p_call off
	// nothing is called or erased: each of those steps is noted instead
	// ([0, body] a hit read, [1, body, g, change] past the safe g, [2, body]
	// its peak forgotten) and returned, for the cross-check.
	godot::Array run_crash(const godot::Array &p_bodies, godot::Dictionary p_history, godot::Dictionary p_since_touch,
			godot::Dictionary p_knock_peak, bool p_g_proof, double p_alive_time, double p_delta, int64_t p_window,
			double p_look_g, double p_grace, double p_safe_g, godot::Object *p_spawner, godot::Dictionary p_damage, bool p_call);

protected:
	static void _bind_methods();
};

} // namespace iw
