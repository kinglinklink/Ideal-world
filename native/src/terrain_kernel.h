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
	// The Montana layers (Build 97), finest first: the city, the Helena
	// area, the state. Each: its picture and where it sits.
	struct Layer {
		godot::PackedByteArray data;
		const uint8_t *ptr = nullptr;
		double origin_x = 0.0, origin_y = 0.0, spacing = 1.0, scale = 1.0, offset = 0.0;
		int64_t size_x = 0, size_y = 0;
	};
	Layer extra[3];
	int extra_count = 0;

public:
	// terrain.gd's _detail, _coarse and _far, once they're loaded.
	void set_data(const godot::PackedByteArray &p_detail, const godot::PackedByteArray &p_coarse, const godot::PackedByteArray &p_far);
	// terrain.gd's _extra layers: each [data, origin x, origin z, spacing,
	// size x, size z, scale, offset], finest first.
	void set_extra(const godot::Array &p_layers);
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
