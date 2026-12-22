#pragma once
// Native copy of terrain.gd's height and lake lookups (Build 75): the baked
// height maps read the same way, bilinear between samples, the same sums in
// the same order. The world's AI asks these thousands of times a tick.

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/vector3.hpp>

namespace iw {

class TerrainKernel : public godot::RefCounted {
	GDCLASS(TerrainKernel, godot::RefCounted)

	godot::PackedByteArray detail;
	godot::PackedByteArray coarse;
	godot::PackedByteArray far;
	const uint8_t *detail_ptr = nullptr;
	const uint8_t *coarse_ptr = nullptr;
	const uint8_t *far_ptr = nullptr;

public:
	// terrain.gd's _detail, _coarse and _far, once they're loaded.
	void set_data(const godot::PackedByteArray &p_detail, const godot::PackedByteArray &p_coarse, const godot::PackedByteArray &p_far);
	// terrain.gd height_at.
	double height_at(double p_x, double p_z) const;
	// terrain.gd is_lake.
	bool is_lake(double p_x, double p_z) const;
	// combat.gd _ground_hit: where the line from p_from to p_to (world)
	// first goes under the ground, as [point], or empty. p_offset is
	// origin.gd's offset (world to map).
	godot::Array ground_hit(const godot::Vector3 &p_from, const godot::Vector3 &p_to, const godot::Vector3 &p_offset) const;

protected:
	static void _bind_methods();
};

} // namespace iw
