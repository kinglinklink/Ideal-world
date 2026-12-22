#include "seek_kernel.h"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/math.hpp>
#include <godot_cpp/variant/utility_functions.hpp>

#include <cmath>

using namespace godot;

namespace iw {

static inline double g_clamp(double v, double lo, double hi) { return v < lo ? lo : (v > hi ? hi : v); }
static inline double g_max(double a, double b) { return a > b ? a : b; }

static inline double to_double(const Variant &v) {
	switch (v.get_type()) {
		case Variant::FLOAT:
			return (double)v;
		case Variant::INT:
			return (double)(int64_t)v;
		case Variant::BOOL:
			return (bool)v ? 1.0 : 0.0;
		case Variant::NIL:
			return 0.0;
		default:
			return (double)v;
	}
}

// logic.gd _surface_distance
static inline double surface_distance(const SeekKernel::Target &t, const Vector3 &p_point) {
	double reach = g_max(t.half_length - t.radius, 0.0);
	double along = g_clamp((double)(p_point - t.position).dot(t.axis), -reach, reach);
	return g_max((double)p_point.distance_to(t.position + t.axis * (real_t)along) - t.radius, 0.0);
}

// logic.gd _off_nose
static inline double off_nose(const Vector3 &p_nose, const Vector3 &p_from, const SeekKernel::Target &t) {
	Vector3 to = t.position - p_from;
	double distance = (double)to.length();
	if (distance < 0.001) {
		return 0.0;
	}
	double angle = UtilityFunctions::acos(g_clamp((double)p_nose.dot(to / (real_t)distance), -1.0, 1.0));
	return g_max(angle - UtilityFunctions::atan2(t.radius, distance), 0.0);
}

void SeekKernel::set_targets(bool p_ground, const PackedVector3Array &p_positions, const PackedVector3Array &p_axes,
		const PackedFloat64Array &p_radii, const PackedFloat64Array &p_half_lengths, const PackedInt64Array &p_ids) {
	std::vector<Target> &list = lists[p_ground ? 1 : 0];
	list.clear();
	for (int64_t i = 0; i < p_ids.size(); i++) {
		Target t;
		t.position = p_positions[i];
		t.axis = p_axes[i];
		t.radius = p_radii[i];
		t.half_length = p_half_lengths[i];
		t.id = p_ids[i];
		list.push_back(t);
	}
}

int64_t SeekKernel::target_count(bool p_ground) const {
	return (int64_t)lists[p_ground ? 1 : 0].size();
}

int64_t SeekKernel::choose(bool p_ground, const Vector3 &p_nose, const Vector3 &p_from, double p_all_round,
		double p_cone, double p_range, bool p_dropped, bool p_spread, const Dictionary &p_claims) const {
	int64_t best = -1;
	double best_score = INFINITY;
	for (const Target &t : lists[p_ground ? 1 : 0]) {
		double how_far = surface_distance(t, p_from);
		double score = 0.0;
		if (how_far <= p_all_round) {
			score = -100000.0 + how_far / 10.0;
		} else {
			double angle = off_nose(p_nose, p_from, t);
			if (angle > p_cone || how_far > p_range) {
				continue;
			}
			score = Math::rad_to_deg(angle);
		}
		if (p_dropped && p_spread) {
			int64_t key = p_ground ? t.id + ((int64_t)1 << 40) : t.id;
			score += 1000000.0 * to_double(p_claims.get(key, 0));
		}
		if (score < best_score) {
			best_score = score;
			best = t.id;
		}
	}
	return best;
}

bool SeekKernel::any_in_sight(bool p_ground, const Vector3 &p_nose, const Vector3 &p_from, double p_all_round,
		double p_range, double p_cone) const {
	for (const Target &t : lists[p_ground ? 1 : 0]) {
		double how_far = surface_distance(t, p_from);
		if (how_far <= p_all_round) {
			return true;
		}
		if (how_far <= p_range && off_nose(p_nose, p_from, t) <= p_cone) {
			return true;
		}
	}
	return false;
}

void SeekKernel::_bind_methods() {
	ClassDB::bind_method(D_METHOD("set_targets", "ground", "positions", "axes", "radii", "half_lengths", "ids"), &SeekKernel::set_targets);
	ClassDB::bind_method(D_METHOD("target_count", "ground"), &SeekKernel::target_count);
	ClassDB::bind_method(D_METHOD("choose", "ground", "nose", "from", "all_round", "cone", "range", "dropped", "spread", "claims"), &SeekKernel::choose);
	ClassDB::bind_method(D_METHOD("any_in_sight", "ground", "nose", "from", "all_round", "range", "cone"), &SeekKernel::any_in_sight);
}

} // namespace iw
