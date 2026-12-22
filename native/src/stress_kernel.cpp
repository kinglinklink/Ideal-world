#include "stress_kernel.h"

#include <godot_cpp/classes/physics_direct_body_state3d.hpp>
#include <godot_cpp/classes/physics_server3d.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/transform3d.hpp>

#include <cmath>
#include <algorithm>
#include <vector>

using namespace godot;

namespace iw {

Array StressKernel::check_body(const RID &p_body, const PackedVector3Array &p_frame, const Transform3D &p_from_world,
		const PackedInt64Array &p_order, const PackedFloat64Array &p_masses,
		const PackedVector3Array &p_middles, const PackedInt32Array &p_ups,
		const PackedVector3Array &p_faces, const PackedVector3Array &p_up_faces,
		const PackedFloat64Array &p_areas, const PackedFloat64Array &p_moduli,
		const PackedFloat64Array &p_limits, const Dictionary &p_slot, double p_mass,
		double p_per_second, int64_t p_break_checks, Dictionary p_ratio, Dictionary p_over) {
	Array result;
	result.push_back(-1);
	result.push_back(0.0);
	result.push_back(0.0);
	const int64_t count = p_order.size();
	if (p_mass <= 0.0 || count == 0) {
		return result;
	}
	const Basis to_local(p_frame[0], p_frame[1], p_frame[2]);   // columns
	const Vector3 spin = p_frame[3];
	const Vector3 accel = p_frame[4];
	const Vector3 turn_rate = p_frame[5];
	const Vector3 gravity = p_frame[6];
	const Vector3 centre = p_frame[7];
	const double *masses = p_masses.ptr();
	const Vector3 *middles = p_middles.ptr();
	const int32_t *ups = p_ups.ptr();
	const Vector3 *faces = p_faces.ptr();
	const Vector3 *up_faces = p_up_faces.ptr();
	const double *areas = p_areas.ptr();
	const double *moduli = p_moduli.ptr();
	const double *limits = p_limits.ptr();
	const int64_t *order = p_order.ptr();

	// Each part's own load, in the body's space.
	std::vector<Vector3> own(count);
	Vector3 total;
	for (int64_t i = 0; i < count; i++) {
		Vector3 r = middles[i] - centre;
		Vector3 part_load = (gravity - accel - turn_rate.cross(r) - spin.cross(spin.cross(r))) * (real_t)masses[i];
		own[i] = part_load;
		total += part_load;
	}
	// The forces put on directly, in the order the GDScript meets them
	// (spawner.applied's order), on the parts of this body.
	std::vector<std::pair<int32_t, int32_t>> pushes;   // index in applied, part
	for (int64_t i = 0; i < count; i++) {
		auto found = applied_of.find(order[i]);
		if (found != applied_of.end()) {
			pushes.push_back({ found->second, (int32_t)i });
		}
	}
	std::sort(pushes.begin(), pushes.end());
	for (const auto &item : pushes) {
		Vector3 push = to_local.xform(applied[item.first]);
		own[item.second] += push;
		total += push;
	}
	// The contacts, on the part nearest each.
	PhysicsDirectBodyState3D *state = PhysicsServer3D::get_singleton()->body_get_direct_state(p_body);
	if (state != nullptr && state->get_contact_count() > 0) {
		const int32_t contacts = state->get_contact_count();
		for (int32_t c = 0; c < contacts; c++) {
			Vector3 push = to_local.xform(state->get_contact_impulse(c) * (real_t)p_per_second);
			if ((double)push.length_squared() < 0.000001) {
				continue;
			}
			Vector3 at = p_from_world.xform(state->get_contact_local_position(c));
			int64_t nearest = 0;
			double best = INFINITY;
			for (int64_t i = 0; i < count; i++) {
				double distance = (double)(middles[i] - at).length_squared();
				if (distance < best) {
					best = distance;
					nearest = i;
				}
			}
			own[nearest] += push;
			total += push;
		}
	}
	// What holds it all up, shared out by mass.
	Vector3 share = total / (real_t)p_mass;
	for (int64_t i = 0; i < count; i++) {
		own[i] -= share * (real_t)masses[i];
	}
	// Outermost first: each part passes its load and everything beyond it inward.
	int64_t worst = -1;
	double worst_ratio = 1.0;
	double worst_stress = 0.0, worst_limit = 0.0;
	std::vector<Vector3> force(count), moment(count);
	for (int64_t i = count - 1; i >= 0; i--) {
		Vector3 f = own[i] + force[i];
		int32_t up = ups[i];
		if (up < 0) {
			continue;
		}
		int64_t piece = order[i];
		Vector3 face = faces[i];
		Vector3 m = moment[i] + (middles[i] - face).cross(own[i]);
		double stress = (double)f.length() / areas[i] + (double)m.length() / moduli[i];
		double limit = limits[i];
		double ratio = limit < INFINITY ? stress / limit : 0.0;
		p_ratio[piece] = ratio;
		if (ratio > 1.0) {
			int64_t over = (int64_t)p_over.get(piece, 0) + 1;
			p_over[piece] = over;
			if (over >= p_break_checks && ratio > worst_ratio) {
				worst = piece;
				worst_ratio = ratio;
				worst_stress = stress;
				worst_limit = limit;
			}
		} else if (!p_over.is_empty()) {
			p_over.erase(piece);
		}
		force[up] += f;
		moment[up] += m + (face - up_faces[i]).cross(f);
	}
	if (count > 1) {
		p_ratio[order[0]] = 0.0;
	}
	result[0] = worst;
	result[1] = worst_stress;
	result[2] = worst_limit;
	return result;
}

void StressKernel::set_applied(const PackedInt64Array &p_keys, const PackedVector3Array &p_values) {
	applied.assign(p_values.ptr(), p_values.ptr() + p_values.size());
	applied_of.clear();
	for (int64_t k = 0; k < p_keys.size(); k++) {
		applied_of[p_keys[k]] = (int32_t)k;
	}
}

void StressKernel::_bind_methods() {
	ClassDB::bind_method(D_METHOD("set_applied", "keys", "values"), &StressKernel::set_applied);
	ClassDB::bind_method(D_METHOD("check_body", "body", "frame", "from_world", "order", "masses", "middles", "ups", "faces", "up_faces",
								 "areas", "moduli", "limits", "slot", "mass", "per_second",
								 "break_checks", "ratio", "over"),
			&StressKernel::check_body);
}

} // namespace iw
