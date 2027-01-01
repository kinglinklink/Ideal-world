#include "terrain_kernel.h"

#include <godot_cpp/core/class_db.hpp>

#include <cmath>

using namespace godot;

namespace iw {

namespace {

// map_info.gd.
const double COARSE_ORIGIN_X = -25664.0, COARSE_ORIGIN_Y = -34912.0, COARSE_SPACING = 16.0;
const int64_t COARSE_SIZE_X = 3893, COARSE_SIZE_Y = 4096;
const double COARSE_SCALE = 20.0, COARSE_OFFSET = 300.0;
const double DETAIL_ORIGIN_X = -7636.0, DETAIL_ORIGIN_Y = -3872.0, DETAIL_SPACING = 4.0;
const int64_t DETAIL_SIZE_X = 3074, DETAIL_SIZE_Y = 2458;
const double DETAIL_SCALE = 100.0, DETAIL_OFFSET = 200.0;
const double FAR_ORIGIN_X = -62592.0, FAR_ORIGIN_Y = -68096.0, FAR_SPACING = 32.0;
const int64_t FAR_SIZE_X = 4096, FAR_SIZE_Y = 4096;
const double FAR_SCALE = 20.0, FAR_OFFSET = 300.0;
// terrain.gd.
const int64_t WATER_KIND = 5;

double clampd(double v, double lo, double hi) {
	return v < lo ? lo : (v > hi ? hi : v);   // Godot's clampf
}

double lerpd(double a, double b, double t) {
	return a + (b - a) * t;   // Godot's lerpf
}

// terrain.gd _bilinear.
double bilinear(const uint8_t *p_data, int64_t p_width, double p_gx, double p_gz, double p_scale, double p_offset) {
	int64_t col = int64_t(p_gx);
	int64_t row = int64_t(p_gz);
	double fx = p_gx - double(col);
	double fz = p_gz - double(row);
	int64_t i = (row * p_width + col) * 3;
	int64_t j = i + p_width * 3;
	double h00 = double(int64_t(p_data[i]) * 256 + int64_t(p_data[i + 1]));
	double h10 = double(int64_t(p_data[i + 3]) * 256 + int64_t(p_data[i + 4]));
	double h01 = double(int64_t(p_data[j]) * 256 + int64_t(p_data[j + 1]));
	double h11 = double(int64_t(p_data[j + 3]) * 256 + int64_t(p_data[j + 4]));
	double value = lerpd(lerpd(h00, h10, fx), lerpd(h01, h11, fx), fz);
	return value / p_scale - p_offset;
}

} // namespace

void TerrainKernel::set_data(const PackedByteArray &p_detail, const PackedByteArray &p_coarse, const PackedByteArray &p_far) {
	detail = p_detail;
	coarse = p_coarse;
	far = p_far;
	detail_ptr = detail.ptr();
	coarse_ptr = coarse.ptr();
	far_ptr = far.ptr();
}

void TerrainKernel::set_extra(const Array &p_layers) {
	extra_count = 0;
	for (int64_t i = 0; i < p_layers.size() && i < 3; i++) {
		Array item = p_layers[i];
		Layer &layer = extra[extra_count];
		layer.data = item[0];
		layer.ptr = layer.data.ptr();
		layer.origin_x = item[1];
		layer.origin_y = item[2];
		layer.spacing = item[3];
		layer.size_x = item[4];
		layer.size_y = item[5];
		layer.scale = item[6];
		layer.offset = item[7];
		if (layer.data.size() < layer.size_x * layer.size_y * 3) {
			continue;
		}
		extra_count++;
	}
}

double TerrainKernel::height_at(double p_x, double p_z) const {
	double gx = (p_x - DETAIL_ORIGIN_X) / DETAIL_SPACING;
	double gz = (p_z - DETAIL_ORIGIN_Y) / DETAIL_SPACING;
	if (gx >= 0.0 && gz >= 0.0 && gx <= double(DETAIL_SIZE_X) - 1.001 && gz <= double(DETAIL_SIZE_Y) - 1.001) {
		return bilinear(detail_ptr, DETAIL_SIZE_X, gx, gz, DETAIL_SCALE, DETAIL_OFFSET);
	}
	gx = (p_x - COARSE_ORIGIN_X) / COARSE_SPACING;
	gz = (p_z - COARSE_ORIGIN_Y) / COARSE_SPACING;
	if ((gx >= 0.0 && gz >= 0.0 && gx <= double(COARSE_SIZE_X) - 1.001 && gz <= double(COARSE_SIZE_Y) - 1.001) || far.is_empty()) {
		gx = clampd(gx, 0.0, double(COARSE_SIZE_X) - 1.001);
		gz = clampd(gz, 0.0, double(COARSE_SIZE_Y) - 1.001);
		return bilinear(coarse_ptr, COARSE_SIZE_X, gx, gz, COARSE_SCALE, COARSE_OFFSET);
	}
	gx = (p_x - FAR_ORIGIN_X) / FAR_SPACING;
	gz = (p_z - FAR_ORIGIN_Y) / FAR_SPACING;
	if (extra_count > 0 && !(gx >= 0.0 && gz >= 0.0 && gx <= double(FAR_SIZE_X) - 1.001 && gz <= double(FAR_SIZE_Y) - 1.001)) {
		// Beyond the far terrain: the Montana layers, the last one clamped.
		for (int i = 0; i < extra_count; i++) {
			const Layer &layer = extra[i];
			double lx = (p_x - layer.origin_x) / layer.spacing;
			double lz = (p_z - layer.origin_y) / layer.spacing;
			bool last = i == extra_count - 1;
			if (last || (lx >= 0.0 && lz >= 0.0 && lx <= double(layer.size_x) - 1.001 && lz <= double(layer.size_y) - 1.001)) {
				lx = clampd(lx, 0.0, double(layer.size_x) - 1.001);
				lz = clampd(lz, 0.0, double(layer.size_y) - 1.001);
				return bilinear(layer.ptr, layer.size_x, lx, lz, layer.scale, layer.offset);
			}
		}
	}
	gx = clampd(gx, 0.0, double(FAR_SIZE_X) - 1.001);
	gz = clampd(gz, 0.0, double(FAR_SIZE_Y) - 1.001);
	return bilinear(far_ptr, FAR_SIZE_X, gx, gz, FAR_SCALE, FAR_OFFSET);
}

bool TerrainKernel::is_lake(double p_x, double p_z) const {
	double gx = (p_x - DETAIL_ORIGIN_X) / DETAIL_SPACING;
	double gz = (p_z - DETAIL_ORIGIN_Y) / DETAIL_SPACING;
	const uint8_t *data = detail_ptr;
	int64_t size = detail.size();
	int64_t width = DETAIL_SIZE_X;
	if (gx < 0.0 || gz < 0.0 || gx > double(DETAIL_SIZE_X) - 1.001 || gz > double(DETAIL_SIZE_Y) - 1.001) {
		gx = (p_x - COARSE_ORIGIN_X) / COARSE_SPACING;
		gz = (p_z - COARSE_ORIGIN_Y) / COARSE_SPACING;
		if (gx < 0.0 || gz < 0.0 || gx > double(COARSE_SIZE_X) - 1.001 || gz > double(COARSE_SIZE_Y) - 1.001) {
			return false;
		}
		data = coarse_ptr;
		size = coarse.size();
		width = COARSE_SIZE_X;
	}
	int64_t index = (int64_t(gz + 0.5) * width + int64_t(gx + 0.5)) * 3 + 2;
	if (index >= size) {
		return false;
	}
	return int64_t(data[index]) % 8 == WATER_KIND;
}

Array TerrainKernel::ground_hit(const Vector3 &p_from, const Vector3 &p_to, const Vector3 &p_offset) const {
	Array out;
	auto ground_at = [&](const Vector3 &p_world) {   // terrain.gd ground_at
		Vector3 map = p_world + p_offset;
		return height_at(map.x, map.z);
	};
	double length = p_from.distance_to(p_to);
	if (length < 0.001) {
		return out;
	}
	int64_t steps = int64_t(std::ceil(length / 4.0));
	if (steps < 1) {
		steps = 1;
	}
	Vector3 previous = p_from;
	if (double(previous.y) < ground_at(previous)) {
		return out;
	}
	for (int64_t step = 1; step <= steps; step++) {
		Vector3 point = p_from.lerp(p_to, real_t(double(step) / double(steps)));
		if (double(point.y) < ground_at(point)) {
			Vector3 above = previous;
			Vector3 below = point;
			for (int narrow = 0; narrow < 8; narrow++) {
				Vector3 middle = (above + below) * real_t(0.5);
				if (double(middle.y) < ground_at(middle)) {
					below = middle;
				} else {
					above = middle;
				}
			}
			out.append(above);
			return out;
		}
		previous = point;
	}
	return out;
}

void TerrainKernel::_bind_methods() {
	ClassDB::bind_method(D_METHOD("ground_hit", "from", "to", "offset"), &TerrainKernel::ground_hit);
	ClassDB::bind_method(D_METHOD("set_data", "detail", "coarse", "far"), &TerrainKernel::set_data);
	ClassDB::bind_method(D_METHOD("set_extra", "layers"), &TerrainKernel::set_extra);
	ClassDB::bind_method(D_METHOD("height_at", "x", "z"), &TerrainKernel::height_at);
	ClassDB::bind_method(D_METHOD("is_lake", "x", "z"), &TerrainKernel::is_lake);
}

} // namespace iw
