#pragma once
// Native copy of logic.gd's seeker target search (phase D of native/BRIEF.md):
// _choose_target and _any_in_sight, with _surface_distance and _off_nose,
// over the air and ground targets gathered once a tick (_targets). Same
// sums in the same order as the GDScript, so the same target to the bit.

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/packed_int64_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/vector3.hpp>
#include <godot_cpp/variant/array.hpp>

#include <unordered_map>

#include <cstdint>
#include <vector>

namespace iw {

class SeekKernel : public godot::RefCounted {
	GDCLASS(SeekKernel, godot::RefCounted)

public:
	struct Target {
		godot::Vector3 position, axis;
		godot::Vector3 velocity;
		double radius, half_length, health;
		int64_t id;
	};
	std::vector<Target> lists[2];   // air, ground
	void add(bool p_ground, const Target &p_target);
	std::unordered_map<int64_t, int64_t> by_id[2];   // id -> index of the last target with it (logic.gd's ids)
	godot::PackedVector3Array steer_log;   // with apply off: body instance id (x), force, spin, as a flat list
	godot::Array steer_bodies;

	void load_targets(bool p_ground, const godot::Array &p_targets);
	void clear_targets();
	void add_targets(bool p_ground, const godot::Array &p_targets);
	void add_ground_vehicles(const godot::Array &p_vehicles, const godot::Dictionary &p_kinds);
	void add_blimps(const godot::Array &p_blimps, const godot::Dictionary &p_kinds);
	bool same_targets(bool p_ground, const godot::Array &p_targets) const;
	void set_targets(bool p_ground, const godot::PackedVector3Array &p_positions, const godot::PackedVector3Array &p_axes,
			const godot::PackedFloat64Array &p_radii, const godot::PackedFloat64Array &p_half_lengths,
			const godot::PackedInt64Array &p_ids, const godot::PackedVector3Array &p_velocities,
			const godot::PackedFloat64Array &p_healths);
	int64_t target_count(bool p_ground) const;
	// _choose_target: the id of the target picked, or -1.
	int64_t choose(bool p_ground, const godot::Vector3 &p_nose, const godot::Vector3 &p_from, double p_all_round,
			double p_cone, double p_range, bool p_dropped, bool p_spread, const godot::Dictionary &p_claims) const;
	// _any_in_sight
	bool any_in_sight(bool p_ground, const godot::Vector3 &p_nose, const godot::Vector3 &p_from, double p_all_round,
			double p_range, double p_cone) const;

	// logic.gd _run_seekers, the whole tick: true if a seeker's part is gone.
	bool run_seekers(const godot::Array &p_seekers, const godot::Dictionary &p_records, const godot::Dictionary &p_dead,
			const godot::Dictionary &p_pieces, const godot::Dictionary &p_payload_safe, int64_t p_pieces_per_part,
			godot::Object *p_spawner, godot::Object *p_logic, godot::Object *p_defence, double p_delta, bool p_apply,
			int64_t p_version = -1);

	// Each seeker's settings and state held here between ticks (Build 88),
	// so a tick reads none of them out of its dictionary and writes only what
	// changed. Loaded again whenever logic.gd's list changes (p_version).
	struct Held {
		godot::Dictionary dict, out;
		int64_t uid = 0, steer = 0, target = -1;
		bool fallback = false, spread = false, aim = false, dropped = false, ground = false, outs_held = false;
		double all_round = 0.0, range = 0.0, cone = 0.0, turn_g = 0.0, delay = 0.0, fuse = 0.0, since = 0.0;
		double shown[7] = { 0, 0, 0, 0, 0, 0, 0 };
		bool shown_known[7] = { false, false, false, false, false, false, false };
	};
	std::vector<Held> held;
	int64_t held_version = -2;
	godot::Array steer_actions() const;
	// logic.gd _run_detectors: each impact detector's g and pulse; true if a
	// destroyed one is still on the list.
	bool run_detectors(const godot::Array &p_detectors, const godot::Dictionary &p_dead, const godot::Dictionary &p_pieces,
			int64_t p_pieces_per_part, double p_delta, int64_t p_version = -1);

	// Each impact detector's settings and state held here (Build 88), as
	// the seekers' are; its dictionaries written only where they change.
	struct HeldDetector {
		godot::Dictionary state, out;
		int64_t uid = 0;
		double threshold = 0.0, pulse_for = 0.0, pulse = 0.0, triggered = 0.0;
		godot::Vector3 velocity;
		bool primed = false, triggered_known = false;
	};
	std::vector<HeldDetector> held_detectors;
	int64_t held_detectors_version = -2;

	int64_t choose_in(int p_list, const godot::Vector3 &p_nose, const godot::Vector3 &p_from, double p_all_round,
			double p_cone, double p_range, bool p_dropped, bool p_spread,
			const std::unordered_map<int64_t, int64_t> &p_claims) const;

protected:
	static void _bind_methods();
};

} // namespace iw
