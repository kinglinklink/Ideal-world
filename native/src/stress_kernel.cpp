#include "stress_kernel.h"

#include <godot_cpp/classes/rigid_body3d.hpp>
#include <cmath>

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


Array StressKernel::run_bodies(const Array &p_bodies, const Dictionary &p_body_pieces, const Dictionary &p_payload_safe,
		Dictionary p_motion, const Dictionary &p_trees, Object *p_stress, int64_t p_mass_changes, double p_interval,
		double p_per_second, int64_t p_break_checks, Dictionary p_ratio, Dictionary p_over, Dictionary p_why) {
	static const Variant k_count = String("count"), k_order_ids = String("order_ids"), k_masses = String("masses"),
			k_middles = String("middles"), k_ups = String("ups"), k_faces = String("faces"), k_up_faces = String("up_faces"),
			k_areas = String("areas"), k_moduli = String("moduli"), k_limits = String("limits"), k_slot = String("slot"),
			k_mass = String("mass"), k_mass_changes = String("mass_changes"), k_order = String("order");
	const Vector3 gravity_world(0.0, (real_t)-9.81, 0.0);
	Array doomed;
	int64_t count = p_bodies.size();
	for (int64_t i = 0; i < count; i++) {
		Variant item = p_bodies[i];
		Object *object = item.get_validated_object();
		RigidBody3D *body = object ? Object::cast_to<RigidBody3D>(object) : nullptr;
		if (body == nullptr || body->is_freeze_enabled()) {
			continue;
		}
		Array pieces = p_body_pieces.get(item, Array());
		if (body->is_sleeping()) {
			continue;
		}
		// spawner.is_ordnance
		if (!pieces.is_empty()) {
			int64_t uid = (int64_t)std::floor((double)(int64_t)pieces[0] / 8.0);
			if (p_payload_safe.has(uid) && (double)p_payload_safe[uid] != INFINITY) {
				continue;
			}
		}
		Array previous = p_motion.get(item, Array());
		Vector3 velocity = body->get_linear_velocity();
		Vector3 spin_world = body->get_angular_velocity();
		Array now;
		now.push_back(velocity);
		now.push_back(spin_world);
		p_motion[item] = now;
		if (pieces.size() < 2 || previous.is_empty()) {
			continue;
		}
		// _tree_for
		Dictionary tree = p_trees.get(item, Dictionary());
		if (tree.is_empty() || (int64_t)tree[k_count] != pieces.size()) {
			tree = p_stress->call("_tree_for", item, pieces);
		}
		Vector3 acceleration = (velocity - (Vector3)previous[0]) / (real_t)p_interval;
		Vector3 spin_rate = (spin_world - (Vector3)previous[1]) / (real_t)p_interval;
		// _check_body
		Transform3D global = body->get_global_transform();
		Basis to_local = global.basis.orthonormalized().inverse();
		Vector3 spin = to_local.xform(body->get_angular_velocity());
		Vector3 accel = to_local.xform(acceleration);
		Vector3 turn_rate = to_local.xform(spin_rate);
		Vector3 gravity = to_local.xform(gravity_world);
		Vector3 centre = body->get_center_of_mass();
		Array order = tree[k_order];
		if ((int64_t)tree[k_mass_changes] != p_mass_changes) {
			p_stress->call("_reweigh", tree);
		}
		double mass = tree[k_mass];
		if (mass <= 0.0 || order.size() == 0) {
			continue;
		}
		PackedVector3Array frame;
		frame.push_back(to_local.get_column(0));
		frame.push_back(to_local.get_column(1));
		frame.push_back(to_local.get_column(2));
		frame.push_back(spin);
		frame.push_back(accel);
		frame.push_back(turn_rate);
		frame.push_back(gravity);
		frame.push_back(centre);
		Array found = check_body(body->get_rid(), frame, global.affine_inverse(), tree[k_order_ids], tree[k_masses],
				tree[k_middles], tree[k_ups], tree[k_faces], tree[k_up_faces], tree[k_areas], tree[k_moduli],
				tree[k_limits], tree[k_slot], mass, p_per_second, p_break_checks, p_ratio, p_over);
		int64_t piece = found[0];
		if (piece >= 0) {
			doomed.push_back(piece);
			Array why;
			why.push_back(found[1]);
			why.push_back(found[2]);
			p_why[piece] = why;
		}
	}
	return doomed;
}


Array StressKernel::run_crash(const Array &p_bodies, Dictionary p_history, Dictionary p_since_touch,
		Dictionary p_knock_peak, bool p_g_proof, double p_alive_time, double p_delta, int64_t p_window,
		double p_look_g, double p_grace, double p_safe_g, Object *p_spawner, Dictionary p_damage, bool p_call) {
	Array events;
	int64_t count = p_bodies.size();
	// own: instance ids of this machine's bodies
	Dictionary own;
	for (int64_t i = 0; i < count; i++) {
		Object *object = p_bodies[i].get_validated_object();
		if (object != nullptr) {
			own[(int64_t)object->get_instance_id()] = true;
		}
	}
	for (int64_t i = 0; i < count; i++) {
		Variant item = p_bodies[i];
		Object *object = item.get_validated_object();
		RigidBody3D *body = object ? Object::cast_to<RigidBody3D>(object) : nullptr;
		if (body == nullptr || body->is_freeze_enabled()) {
			continue;
		}
		Array history = p_history.get(item, Array());
		history.push_back(body->get_linear_velocity());
		if (history.size() > p_window + 1) {
			history.pop_front();
		}
		p_history[item] = history;
		int64_t size = history.size();
		if (size >= 2) {
			double jolt = (double)((Vector3)history[size - 1] - (Vector3)history[size - 2]).length() / p_delta / 9.81;
			if (jolt > p_look_g) {
				if (p_call) {
					p_spawner->call("_note_hit", body, own);
				} else {
					Array e;
					e.push_back(0);
					e.push_back(item);
					events.push_back(e);
				}
			}
		}
		if (p_alive_time < p_grace || size <= p_window) {
			continue;
		}
		if (p_g_proof) {
			bool touches = false;
			PhysicsDirectBodyState3D *state = PhysicsServer3D::get_singleton()->body_get_direct_state(body->get_rid());
			if (state != nullptr) {
				int32_t contacts = state->get_contact_count();
				for (int32_t c = 0; c < contacts; c++) {
					if (!own.has((int64_t)state->get_contact_collider_id(c))) {
						touches = true;
						break;
					}
				}
			}
			int64_t since = touches ? 0 : (int64_t)p_since_touch.get(item, p_window + 1) + 1;
			p_since_touch[item] = since;
			if (since > p_window) {
				continue;
			}
		}
		Vector3 change = (Vector3)history[size - 1] - (Vector3)history[0];
		double g = (double)change.length() / ((double)p_window * p_delta) / 9.81;
		if (g <= p_safe_g) {
			if (p_call) {
				p_knock_peak.erase(item);
			} else {
				Array e;
				e.push_back(2);
				e.push_back(item);
				events.push_back(e);
			}
			continue;
		}
		if (p_call) {
			p_spawner->call("_crash_body", body, g, change, p_damage);
		} else {
			Array e;
			e.push_back(1);
			e.push_back(item);
			e.push_back(g);
			e.push_back(change);
			events.push_back(e);
		}
	}
	return events;
}

void StressKernel::_bind_methods() {
	ClassDB::bind_method(D_METHOD("run_crash", "bodies", "history", "since_touch", "knock_peak", "g_proof", "alive_time", "delta", "window", "look_g", "grace", "safe_g", "spawner", "damage", "call"), &StressKernel::run_crash);
	ClassDB::bind_method(D_METHOD("run_bodies", "bodies", "body_pieces", "payload_safe", "motion", "trees", "stress", "mass_changes", "interval", "per_second", "break_checks", "ratio", "over", "why"), &StressKernel::run_bodies);
	ClassDB::bind_method(D_METHOD("set_applied", "keys", "values"), &StressKernel::set_applied);
	ClassDB::bind_method(D_METHOD("check_body", "body", "frame", "from_world", "order", "masses", "middles", "ups", "faces", "up_faces",
								 "areas", "moduli", "limits", "slot", "mass", "per_second",
								 "break_checks", "ratio", "over"),
			&StressKernel::check_body);
}

} // namespace iw
