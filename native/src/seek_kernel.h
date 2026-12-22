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

#include <cstdint>
#include <vector>

namespace iw {

class SeekKernel : public godot::RefCounted {
	GDCLASS(SeekKernel, godot::RefCounted)

public:
	struct Target {
		godot::Vector3 position, axis;
		double radius, half_length;
		int64_t id;
	};
	std::vector<Target> lists[2];   // air, ground

	void set_targets(bool p_ground, const godot::PackedVector3Array &p_positions, const godot::PackedVector3Array &p_axes,
			const godot::PackedFloat64Array &p_radii, const godot::PackedFloat64Array &p_half_lengths,
			const godot::PackedInt64Array &p_ids);
	int64_t target_count(bool p_ground) const;
	// _choose_target: the id of the target picked, or -1.
	int64_t choose(bool p_ground, const godot::Vector3 &p_nose, const godot::Vector3 &p_from, double p_all_round,
			double p_cone, double p_range, bool p_dropped, bool p_spread, const godot::Dictionary &p_claims) const;
	// _any_in_sight
	bool any_in_sight(bool p_ground, const godot::Vector3 &p_nose, const godot::Vector3 &p_from, double p_all_round,
			double p_range, double p_cone) const;

protected:
	static void _bind_methods();
};

} // namespace iw
