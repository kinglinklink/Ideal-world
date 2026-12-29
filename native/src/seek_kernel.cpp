#include "seek_kernel.h"

#include <godot_cpp/classes/node3d.hpp>

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/math.hpp>
#include <godot_cpp/variant/utility_functions.hpp>
#include <godot_cpp/classes/rigid_body3d.hpp>
#include <godot_cpp/variant/vector2.hpp>

#include <algorithm>
#include <utility>

#include <cmath>
#include <cstring>

#include "links.h"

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
		const PackedFloat64Array &p_radii, const PackedFloat64Array &p_half_lengths, const PackedInt64Array &p_ids,
		const PackedVector3Array &p_velocities, const PackedFloat64Array &p_healths) {
	int which = p_ground ? 1 : 0;
	std::vector<Target> &list = lists[which];
	list.clear();
	by_id[which].clear();
	for (int64_t i = 0; i < p_ids.size(); i++) {
		Target t;
		t.position = p_positions[i];
		t.axis = p_axes[i];
		t.radius = p_radii[i];
		t.half_length = p_half_lengths[i];
		t.id = p_ids[i];
		t.velocity = i < p_velocities.size() ? p_velocities[i] : Vector3();
		t.health = i < p_healths.size() ? p_healths[i] : 0.0;
		list.push_back(t);
		by_id[which][t.id] = i;
	}
}

// logic.gd _seek_kernel's copy of the targets (Build 77): emptied, then
// each source's added in the order logic.gd _targets lists them.
void SeekKernel::clear_targets() {
	for (int which = 0; which < 2; which++) {
		lists[which].clear();
		by_id[which].clear();
	}
}

void SeekKernel::add(bool p_ground, const Target &p_target) {
	int which = p_ground ? 1 : 0;
	by_id[which][p_target.id] = (int64_t)lists[which].size();
	lists[which].push_back(p_target);
}

// A list of target dictionaries (enemy_jets.gd air_targets ...), as the
// GDScript packed them.
void SeekKernel::add_targets(bool p_ground, const Array &p_targets) {
	static const Variant k_position = String("position"), k_axis = String("axis"), k_radius = String("radius"),
			k_half_length = String("half_length"), k_id = String("id"), k_velocity = String("velocity"),
			k_health = String("health");
	for (int64_t i = 0; i < p_targets.size(); i++) {
		Dictionary target = p_targets[i];
		Target t;
		t.position = target[k_position];
		t.axis = target[k_axis];
		t.radius = to_double(target[k_radius]);
		t.half_length = to_double(target[k_half_length]);
		t.id = target[k_id];
		t.velocity = target[k_velocity];
		t.health = to_double(target[k_health]);
		add(p_ground, t);
	}
}

void SeekKernel::load_targets(bool p_ground, const Array &p_targets) {
	int which = p_ground ? 1 : 0;
	lists[which].clear();
	by_id[which].clear();
	add_targets(p_ground, p_targets);
}

// ground_targets.gd ground_targets (world_kernel.cpp ground_list) without
// the dictionaries.
void SeekKernel::add_ground_vehicles(const Array &p_vehicles, const Dictionary &p_kinds) {
	static const Variant k_kind = String("kind"), k_dead = String("dead"), k_body = String("body"), k_id = String("id"),
			k_velocity = String("velocity"), k_health = String("health");
	static const String soldier = "soldier";
	for (int64_t i = 0; i < p_vehicles.size(); i++) {
		Dictionary vehicle = p_vehicles[i];
		String kind = vehicle[k_kind];
		if (bool(vehicle[k_dead]) || kind == soldier) {
			continue;
		}
		Array spec = p_kinds[kind];
		Node3D *body = Object::cast_to<Node3D>(vehicle[k_body].get_validated_object());
		Basis basis = body->get_global_transform().basis;
		Target t;
		t.id = vehicle[k_id];
		t.position = body->get_global_position() + basis.get_column(1) * real_t(double(spec[3])) * real_t(0.5);
		t.velocity = vehicle[k_velocity];
		t.health = to_double(vehicle[k_health]);
		t.radius = double(spec[2]) * 0.5;
		t.half_length = double(spec[1]) * 0.5;
		t.axis = -basis.get_column(2);
		add(true, t);
	}
}

// blimps.gd air_targets (world_kernel.cpp blimp_list) without the dictionaries.
void SeekKernel::add_blimps(const Array &p_blimps, const Dictionary &p_kinds) {
	static const Variant k_kind = String("kind"), k_falling = String("falling"), k_body = String("body"), k_id = String("id"),
			k_velocity = String("velocity"), k_health = String("health");
	for (int64_t i = 0; i < p_blimps.size(); i++) {
		Dictionary blimp = p_blimps[i];
		if (bool(blimp[k_falling])) {
			continue;
		}
		Array spec = p_kinds[blimp[k_kind]];
		Node3D *body = Object::cast_to<Node3D>(blimp[k_body].get_validated_object());
		Transform3D xform = body->get_global_transform();
		Target t;
		t.id = blimp[k_id];
		t.position = body->get_global_position();
		t.velocity = blimp[k_velocity];
		t.health = to_double(blimp[k_health]);
		t.radius = double(spec[2]) * 0.5;
		t.half_length = double(spec[1]) * 0.5;
		t.axis = -xform.basis.get_column(2);
		add(false, t);
	}
}

// The cross-check: true if the targets loaded match these dictionaries to
// the last bit, in order.
bool SeekKernel::same_targets(bool p_ground, const Array &p_targets) const {
	static const Variant k_position = String("position"), k_axis = String("axis"), k_radius = String("radius"),
			k_half_length = String("half_length"), k_id = String("id"), k_velocity = String("velocity"),
			k_health = String("health");
	const std::vector<Target> &list = lists[p_ground ? 1 : 0];
	if ((int64_t)list.size() != p_targets.size()) {
		return false;
	}
	for (int64_t i = 0; i < p_targets.size(); i++) {
		Dictionary target = p_targets[i];
		const Target &t = list[i];
		if (t.position != Vector3(target[k_position]) || t.axis != Vector3(target[k_axis]) || t.radius != to_double(target[k_radius])
				|| t.half_length != to_double(target[k_half_length]) || t.id != int64_t(target[k_id])
				|| t.velocity != Vector3(target[k_velocity]) || t.health != to_double(target[k_health])) {
			return false;
		}
	}
	return true;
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

int64_t SeekKernel::choose_in(int p_list, const Vector3 &p_nose, const Vector3 &p_from, double p_all_round,
		double p_cone, double p_range, bool p_dropped, bool p_spread,
		const std::unordered_map<int64_t, int64_t> &p_claims) const {
	int64_t best = -1;
	double best_score = INFINITY;
	for (const Target &t : lists[p_list]) {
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
			int64_t key = p_list == 1 ? t.id + ((int64_t)1 << 40) : t.id;
			auto found = p_claims.find(key);
			score += 1000000.0 * (double)(found == p_claims.end() ? 0 : found->second);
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


namespace {
const double GRAVITY = 9.81;
const double STEER_TIME = 0.6;

struct Keys {
	Variant uid = String("uid"), out = String("out"), target = String("target"), dropped = String("dropped"),
			since = String("since"), ground = String("ground"), fallback = String("fallback"),
			all_round = String("all_round"), range = String("range"), cone = String("cone"), steer = String("steer"),
			turn_g = String("turn_g"), delay = String("delay"), fuse = String("fuse"), spread = String("spread"),
			aim = String("aim"), body = String("body"), place = String("place"), links = String("links"),
			on = String("on"), locked = String("locked"), bearing = String("bearing"), elevation = String("elevation"),
			distance = String("distance"), closing = String("closing"), health = String("health"), near = String("near"),
			point = String("point"), position = String("position");
};
const Keys &keys() {
	static Keys k;
	return k;
}

inline int64_t claim_key(bool p_ground, int64_t p_id) { return p_ground ? p_id + ((int64_t)1 << 40) : p_id; }

// logic.gd _velocity_at
inline Vector3 velocity_at(RigidBody3D *p_body, const Vector3 &p_point) {
	Vector3 centre = p_body->get_global_transform().xform(p_body->get_center_of_mass());
	return p_body->get_linear_velocity() + p_body->get_angular_velocity().cross(p_point - centre);
}

inline void zero_out(Dictionary &p_out) {
	Array k = p_out.keys();
	for (int64_t i = 0; i < k.size(); i++) {
		p_out[k[i]] = 0.0;
	}
}
} // namespace

// logic.gd _steer: the push and the spin a homing seeker puts on its body.
static void steer(RigidBody3D *p_body, const Vector3 &p_from, const Vector3 &p_nose, const Vector3 &p_velocity,
		const Vector3 &p_target_at, const Vector3 &p_target_velocity, double p_closing, double p_turn_g, bool p_lead_nose,
		bool p_apply, PackedVector3Array &p_log, Array &p_bodies) {
	double time_to_go = g_clamp((double)(p_target_at - p_from).length() / g_max(p_closing, 50.0), 0.0, 10.0);
	Vector3 want = (p_target_at + p_target_velocity * (real_t)time_to_go - p_from).normalized();
	double speed = (double)p_velocity.length();
	bool pushed = false;
	Vector3 force;
	if (speed > 1.0) {
		Vector3 heading = p_velocity / (real_t)speed;
		Vector3 push = (want * (real_t)speed - p_velocity) / (real_t)STEER_TIME;
		push -= heading * (real_t)(double)push.dot(heading);
		Vector3 down = Vector3(0.0, (real_t)(-GRAVITY), 0.0);
		push -= down - heading * (real_t)(double)down.dot(heading);
		force = push.limit_length((real_t)(p_turn_g * GRAVITY)) * (real_t)p_body->get_mass();
		pushed = true;
		if (p_apply) {
			p_body->apply_central_force(force);
		}
	}
	Vector3 facing = speed < 20.0 ? want : p_velocity / (real_t)speed;
	if (p_lead_nose && speed >= 20.0) {
		Vector3 past = want * (real_t)2.0 - p_velocity / (real_t)speed;
		if ((double)past.length_squared() > 0.0001) {
			facing = past.normalized();
		}
	}
	Vector3 axis = p_nose.cross(facing);
	double angle = UtilityFunctions::atan2((double)axis.length(), (double)p_nose.dot(facing));
	Vector3 spin;
	if ((double)axis.length_squared() > 1e-10) {
		spin = axis.normalized() * (real_t)(angle * 12.0 < 25.0 ? angle * 12.0 : 25.0);
	}
	if (p_apply) {
		p_body->set_sleeping(false);
		p_body->set_angular_velocity(spin);
	} else {
		p_bodies.push_back(p_body);
		p_log.push_back(Vector3(pushed ? 1.0 : 0.0, 0.0, 0.0));
		p_log.push_back(force);
		p_log.push_back(spin);
	}
}

bool SeekKernel::run_seekers(const Array &p_seekers, const Dictionary &p_records, const Dictionary &p_dead,
		const Dictionary &p_pieces, const Dictionary &p_payload_safe, int64_t p_pieces_per_part,
		Object *p_spawner, Object *p_logic, Object *p_defence, double p_delta, bool p_apply, int64_t p_version) {
	const Keys &K = keys();
	int64_t count = p_seekers.size();
	// Build 88: the seekers' settings and state held here (Held), loaded
	// again whenever logic.gd's list changed; p_version < 0 (the
	// cross-check's copies) reads and writes the dictionaries as before.
	const bool holding = p_version >= 0;
	if (holding && (p_version != held_version || held.size() != (size_t)count)) {
		held_version = p_version;
		held.assign((size_t)count, Held());
		const Variant *slots[7] = { &K.locked, &K.bearing, &K.elevation, &K.distance, &K.closing, &K.health, &K.near };
		for (int64_t i = 0; i < count; i++) {
			Held &h = held[i];
			h.dict = p_seekers[i];
			h.uid = h.dict[K.uid];
			h.out = h.dict[K.out];
			h.target = h.dict[K.target];
			h.dropped = h.dict[K.dropped];
			h.since = to_double(h.dict[K.since]);
			h.ground = h.dict[K.ground];
			h.fallback = h.dict[K.fallback];
			h.spread = h.dict[K.spread];
			h.aim = h.dict[K.aim];
			h.steer = h.dict[K.steer];
			h.all_round = to_double(h.dict[K.all_round]);
			h.range = to_double(h.dict[K.range]);
			h.cone = to_double(h.dict[K.cone]);
			h.turn_g = to_double(h.dict[K.turn_g]);
			h.delay = to_double(h.dict[K.delay]);
			h.fuse = to_double(h.dict[K.fuse]);
			// The outputs are held only when they are exactly the seven
			// _new_seeker makes, in its order (zero_out goes by the keys).
			Array names = h.out.keys();
			h.outs_held = names.size() == 7;
			for (int k = 0; h.outs_held && k < 7; k++) {
				if (names[k] != *slots[k]) {
					h.outs_held = false;
				}
			}
			for (int k = 0; h.outs_held && k < 7; k++) {
				Variant v = h.out[*slots[k]];
				h.shown_known[k] = v.get_type() == Variant::FLOAT;
				h.shown[k] = h.shown_known[k] ? (double)v : 0.0;
			}
		}
	}
	// The "on" link read in C++ (links.h), unless it comes from a gate whose
	// outputs wait in the VM (then spawner.gd's input_value flushes them).
	static const StringName n_stale("gate_outputs_stale"), n_waiting("gate_waiting");
	static const String on_name("on");
	Links links_now;
	bool links_loaded = false;
	steer_log.clear();
	steer_bodies.clear();
	// What the seekers already let go are after, for the others to split from.
	std::unordered_map<int64_t, int64_t> claims;
	for (int64_t i = 0; i < count; i++) {
		if (holding) {
			const Held &h = held[i];
			if (h.dropped && h.target >= 0) {
				claims[claim_key(h.ground, h.target)] += 1;
			}
			continue;
		}
		Dictionary seeker = p_seekers[i];
		if ((bool)seeker[K.dropped] && (int64_t)seeker[K.target] >= 0) {
			claims[claim_key((bool)seeker[K.ground], (int64_t)seeker[K.target])] += 1;
		}
	}
	bool gone = false;
	const Vector3 inf = Vector3(INFINITY, INFINITY, INFINITY);
	Vector3 aim_point = inf;
	bool aim_read = false;
	bool contacts_read = false;
	Array contacts;
	for (int64_t i = 0; i < count; i++) {
		Held *h = holding ? &held[i] : nullptr;
		Dictionary seeker = holding ? h->dict : (Dictionary)p_seekers[i];
		int64_t uid = holding ? h->uid : (int64_t)seeker[K.uid];
		bool ground = holding ? h->ground : (bool)seeker[K.ground];
		// spawner.record_of and part_frame
		if (!p_records.has(uid) || p_dead.has(uid)) {
			gone = true;
			continue;
		}
		Dictionary record = p_records[uid];
		int64_t piece = uid * p_pieces_per_part;
		if (!p_pieces.has(piece)) {
			gone = true;
			continue;
		}
		Dictionary entry = p_pieces[piece];
		RigidBody3D *body = Object::cast_to<RigidBody3D>((Object *)entry[K.body]);
		Transform3D place = entry[K.place];
		Transform3D frame = body->get_global_transform() * place;
		Dictionary out = holding ? h->out : (Dictionary)seeker[K.out];
		bool was_dropped = holding ? h->dropped : (bool)seeker[K.dropped];
		bool dropped = p_payload_safe.has(uid) && to_double(p_payload_safe[uid]) != INFINITY;
		if (!holding) {
			seeker[K.dropped] = dropped;
		} else if (h->dropped != dropped) {
			h->dropped = dropped;
			seeker[K.dropped] = dropped;
		}
		if (dropped) {
			if (holding) {
				h->since = h->since + p_delta;
				seeker[K.since] = h->since;
			} else {
				seeker[K.since] = to_double(seeker[K.since]) + p_delta;
			}
		}
		const double since_now = holding ? h->since : 0.0;
		int64_t old = holding ? h->target : (int64_t)seeker[K.target];
		// What each output is set to: in its dictionary only where it changed
		// (to the bit) when held, every time otherwise.
		const Variant *out_keys[7] = { &K.locked, &K.bearing, &K.elevation, &K.distance, &K.closing, &K.health, &K.near };
		auto put = [&](int k, double v) {
			if (holding && h->outs_held) {
				if (h->shown_known[k] && std::memcmp(&h->shown[k], &v, sizeof(double)) == 0) {
					return;
				}
				h->shown[k] = v;
				h->shown_known[k] = true;
			}
			out[*out_keys[k]] = v;
		};
		auto clear_out = [&]() {
			if (holding && h->outs_held) {
				for (int k = 0; k < 7; k++) {
					put(k, 0.0);
				}
			} else {
				zero_out(out);
			}
		};
		auto set_target = [&](int64_t v) {
			if (!holding) {
				seeker[K.target] = v;
			} else if (h->target != v) {
				h->target = v;
				seeker[K.target] = v;
			}
		};
		// spawner.input_value(record.get("links", {}), "on", 1.0)
		double on = 1.0;
		if (record.has(K.links)) {
			Dictionary links = record[K.links];
			if (links.has(K.on)) {
				bool through_gdscript = !holding;
				if (holding) {
					Dictionary link = links[K.on];
					int64_t source = int64_t(link.get(K.uid, 0));
					if ((bool)p_spawner->get(n_stale) && ((Dictionary)p_spawner->get(n_waiting)).has(source)) {
						through_gdscript = true;
					}
				}
				if (through_gdscript) {
					on = to_double(p_spawner->call("input_value", links, "on", 1.0));
				} else {
					if (!links_loaded) {
						links_now.load(p_spawner);
						links_loaded = true;
					}
					on = links_now.input(links, on_name, 1.0);
				}
			}
		}
		if (on == 0.0) {
			if (was_dropped && old >= 0) {
				claims[claim_key(ground, old)] -= 1;
			}
			set_target(-1);
			clear_out();
			continue;
		}
		Vector3 from = frame.origin;
		Vector3 nose = -frame.basis.get_column(2).normalized();
		bool guided = holding ? h->aim : (bool)seeker[K.aim];
		Vector3 look = nose;
		if (guided) {
			if (!aim_read) {
				aim_read = true;
				Dictionary aim = p_logic->call("_build_aim");
				if (!aim.is_empty()) {
					aim_point = aim[K.point];
				}
			}
			if (aim_point != inf && (double)from.distance_to(aim_point) > 1.0) {
				look = (aim_point - from).normalized();
			}
		}
		double reach = holding ? h->range : to_double(seeker[K.range]);
		double cone = holding ? h->cone : to_double(seeker[K.cone]);
		double all_round = holding ? h->all_round : to_double(seeker[K.all_round]);
		int64_t steer_mode = holding ? h->steer : (int64_t)seeker[K.steer];
		const bool fallback_on = holding ? h->fallback : (bool)seeker[K.fallback];
		bool steering = steer_mode == 1 || (steer_mode == 0 && dropped);
		int list = ground ? 1 : 0;
		const Target *current = nullptr;
		{
			auto found = by_id[list].find(old);
			if (found != by_id[list].end()) {
				current = &lists[list][found->second];
			}
		}
		bool keep = false;
		if (current) {
			double how_far = surface_distance(*current, from);
			keep = how_far <= all_round * 1.1 || (how_far <= reach * 1.1
					&& off_nose(steering ? nose : look, from, *current)
					<= (steering ? g_max(cone * 1.25, Math::deg_to_rad(75.0)) : cone * 1.25));
		}
		if (fallback_on && keep && ground && any_in_sight(false, look, from, all_round, reach, cone)) {
			keep = false;
		}
		if (dropped && !was_dropped) {
			keep = false;
		}
		if (!keep) {
			if (was_dropped && old >= 0 && by_id[list].count(old)) {
				claims[claim_key(ground, old)] -= 1;
			}
			int64_t best = -1;
			bool fallback = fallback_on;
			bool kinds[2] = { false, true };
			int first_kind = fallback ? 0 : (ground ? 1 : 0);
			int kind_count = fallback ? 2 : 1;
			bool spread = holding ? h->spread : (bool)seeker[K.spread];
			for (int k = 0; k < kind_count; k++) {
				bool kind = fallback ? kinds[k] : (first_kind == 1);
				best = choose_in(kind ? 1 : 0, look, from, all_round, cone, reach, dropped, spread, claims);
				ground = kind;
				if (best >= 0) {
					break;
				}
			}
			if (best < 0 && p_defence != nullptr && !guided) {
				// logic.gd _radar_cued, with defence.gd radar_cue.
				if (!contacts_read) {
					contacts_read = true;
					contacts = p_defence->call("contacts");
				}
				for (int k = 0; k < kind_count; k++) {
					bool kind = fallback ? kinds[k] : (first_kind == 1);
					std::vector<std::pair<double, int64_t>> cued;
					for (int64_t c = 0; c < contacts.size(); c++) {
						Dictionary contact = contacts[c];
						if ((bool)contact[K.ground] != kind) {
							continue;
						}
						double distance = (double)from.distance_to((Vector3)contact[K.position]);
						if (distance <= reach) {
							cued.push_back({ distance, (int64_t)contact[String("id")] });
						}
					}
					std::sort(cued.begin(), cued.end());
					int64_t first = -1;
					best = -1;
					bool found_free = false;
					for (auto &item : cued) {
						int64_t id = item.second;
						if (!by_id[kind ? 1 : 0].count(id)) {
							continue;
						}
						if (first < 0) {
							first = id;
						}
						auto cl = claims.find(claim_key(kind, id));
						if (!dropped || cl == claims.end() || cl->second == 0) {
							best = id;
							found_free = true;
							break;
						}
					}
					if (!found_free) {
						best = first;
					}
					ground = kind;
					if (best >= 0) {
						break;
					}
				}
			}
			if (!holding) {
				seeker[K.ground] = ground;
			} else if (h->ground != ground) {
				h->ground = ground;
				seeker[K.ground] = ground;
			}
			set_target(best);
			if (dropped && best >= 0) {
				claims[claim_key(ground, best)] += 1;
			}
			list = ground ? 1 : 0;
			current = nullptr;
			auto found = by_id[list].find(best);
			if (found != by_id[list].end()) {
				current = &lists[list][found->second];
			}
		}
		double turn_g = holding ? h->turn_g : to_double(seeker[K.turn_g]);
		const double since = holding ? since_now : to_double(seeker[K.since]);
		const double delay = holding ? h->delay : to_double(seeker[K.delay]);
		if (!current) {
			clear_out();
			if (guided && steering && dropped && aim_point != inf && since >= delay) {
				Vector3 velocity_now = velocity_at(body, from);
				Vector3 line = (aim_point - from).normalized();
				steer(body, from, nose, velocity_now, aim_point, Vector3(), (double)velocity_now.dot(line), turn_g, true,
						p_apply, steer_log, steer_bodies);
			}
			continue;
		}
		Vector3 target_at = current->position;
		Vector3 target_velocity = current->velocity;
		Vector3 own_velocity = velocity_at(body, from);
		Vector3 to = target_at - from;
		double distance = (double)to.length();
		Vector3 local = frame.basis.orthonormalized().inverse().xform(to);
		double surface = surface_distance(*current, from);
		double closing = -(double)(to / (real_t)g_max(distance, 0.001)).dot(target_velocity - own_velocity);
		put(0, 1.0);
		put(1, Math::rad_to_deg(UtilityFunctions::atan2((double)local.x, (double)-local.z)));
		put(2, Math::rad_to_deg(UtilityFunctions::atan2((double)local.y, (double)Vector2(local.x, local.z).length())));
		put(3, surface);
		put(4, closing);
		put(5, current->health);
		bool armed = dropped || steer_mode != 0;
		double fuse = holding ? h->fuse : to_double(seeker[K.fuse]);
		put(6, (armed && fuse > 0.0 && surface <= fuse) ? 1.0 : 0.0);
		if (steering && (!dropped || since >= delay)) {
			steer(body, from, nose, own_velocity, target_at, target_velocity, closing, turn_g, guided,
					p_apply, steer_log, steer_bodies);
		}
	}
	return gone;
}


bool SeekKernel::run_detectors(const Array &p_detectors, const Dictionary &p_dead, const Dictionary &p_pieces,
		int64_t p_pieces_per_part, double p_delta, int64_t p_version) {
	static const Variant k_primed = String("primed"), k_velocity = String("velocity"), k_pulse = String("pulse"),
			k_triggered = String("triggered"), k_acceleration = String("acceleration"), k_body = String("body"),
			k_place = String("place");
	bool keep = false;
	int64_t count = p_detectors.size();
	const bool holding = p_version >= 0;
	if (holding && (p_version != held_detectors_version || held_detectors.size() != (size_t)count)) {
		held_detectors_version = p_version;
		held_detectors.assign((size_t)count, HeldDetector());
		for (int64_t i = 0; i < count; i++) {
			Array entry = p_detectors[i];
			HeldDetector &h = held_detectors[i];
			h.uid = entry[0];
			h.state = entry[1];
			h.out = entry[2];
			h.threshold = to_double(entry[3]);
			h.pulse_for = to_double(entry[4]);
			h.primed = h.state[k_primed];
			h.velocity = h.state[k_velocity];
			h.pulse = to_double(h.state[k_pulse]);
			Variant t = h.out.get(k_triggered, Variant());
			h.triggered_known = t.get_type() == Variant::FLOAT;
			h.triggered = h.triggered_known ? (double)t : 0.0;
		}
	}
	for (int64_t i = 0; i < count; i++) {
		if (holding) {
			HeldDetector &h = held_detectors[i];
			if (p_dead.has(h.uid)) {
				keep = true;
				continue;
			}
			int64_t piece = h.uid * p_pieces_per_part;
			if (!p_pieces.has(piece)) {
				continue;
			}
			Dictionary part = p_pieces[piece];
			RigidBody3D *body = Object::cast_to<RigidBody3D>((Object *)part[k_body]);
			Transform3D place = part[k_place];
			Transform3D frame = body->get_global_transform() * place;
			Vector3 velocity = velocity_at(body, frame.origin);
			double g = 0.0;
			if (h.primed) {
				g = (double)(velocity - h.velocity).length() / g_max(p_delta, 1e-6) / GRAVITY;
			}
			h.velocity = velocity;
			h.state[k_velocity] = velocity;
			if (!h.primed) {
				h.primed = true;
				h.state[k_primed] = true;
			}
			double pulse = g >= h.threshold ? g_max(h.pulse_for, p_delta) : g_max(h.pulse - p_delta, 0.0);
			if (std::memcmp(&pulse, &h.pulse, sizeof(double)) != 0) {
				h.pulse = pulse;
				h.state[k_pulse] = pulse;
			}
			double triggered = h.pulse > 0.0 ? 1.0 : 0.0;
			if (!h.triggered_known || std::memcmp(&triggered, &h.triggered, sizeof(double)) != 0) {
				h.triggered = triggered;
				h.triggered_known = true;
				h.out[k_triggered] = triggered;
			}
			h.out[k_acceleration] = g;
			continue;
		}
		Array entry = p_detectors[i];
		int64_t uid = entry[0];
		if (p_dead.has(uid)) {
			keep = true;
			continue;
		}
		int64_t piece = uid * p_pieces_per_part;
		if (!p_pieces.has(piece)) {
			continue;
		}
		Dictionary part = p_pieces[piece];
		RigidBody3D *body = Object::cast_to<RigidBody3D>((Object *)part[k_body]);
		Transform3D place = part[k_place];
		Transform3D frame = body->get_global_transform() * place;
		Vector3 velocity = velocity_at(body, frame.origin);
		Dictionary state = entry[1];
		double g = 0.0;
		if ((bool)state[k_primed]) {
			g = (double)(velocity - (Vector3)state[k_velocity]).length() / g_max(p_delta, 1e-6) / GRAVITY;
		}
		state[k_velocity] = velocity;
		state[k_primed] = true;
		if (g >= to_double(entry[3])) {
			state[k_pulse] = g_max(to_double(entry[4]), p_delta);
		} else {
			state[k_pulse] = g_max(to_double(state[k_pulse]) - p_delta, 0.0);
		}
		Dictionary out = entry[2];
		out[k_triggered] = to_double(state[k_pulse]) > 0.0 ? 1.0 : 0.0;
		out[k_acceleration] = g;
	}
	return keep;
}

Array SeekKernel::steer_actions() const {
	Array result;
	result.push_back(steer_bodies);
	result.push_back(steer_log);
	return result;
}

void SeekKernel::_bind_methods() {
	ClassDB::bind_method(D_METHOD("set_targets", "ground", "positions", "axes", "radii", "half_lengths", "ids", "velocities", "healths"), &SeekKernel::set_targets);
	ClassDB::bind_method(D_METHOD("run_seekers", "seekers", "records", "dead", "pieces", "payload_safe", "pieces_per_part", "spawner", "logic", "defence", "delta", "apply", "version"), &SeekKernel::run_seekers, DEFVAL(-1));
	ClassDB::bind_method(D_METHOD("steer_actions"), &SeekKernel::steer_actions);
	ClassDB::bind_method(D_METHOD("run_detectors", "detectors", "dead", "pieces", "pieces_per_part", "delta", "version"), &SeekKernel::run_detectors, DEFVAL(-1));
	ClassDB::bind_method(D_METHOD("target_count", "ground"), &SeekKernel::target_count);
	ClassDB::bind_method(D_METHOD("load_targets", "ground", "targets"), &SeekKernel::load_targets);
	ClassDB::bind_method(D_METHOD("clear_targets"), &SeekKernel::clear_targets);
	ClassDB::bind_method(D_METHOD("add_targets", "ground", "targets"), &SeekKernel::add_targets);
	ClassDB::bind_method(D_METHOD("add_ground_vehicles", "vehicles", "kinds"), &SeekKernel::add_ground_vehicles);
	ClassDB::bind_method(D_METHOD("add_blimps", "blimps", "kinds"), &SeekKernel::add_blimps);
	ClassDB::bind_method(D_METHOD("same_targets", "ground", "targets"), &SeekKernel::same_targets);
	ClassDB::bind_method(D_METHOD("choose", "ground", "nose", "from", "all_round", "cone", "range", "dropped", "spread", "claims"), &SeekKernel::choose);
	ClassDB::bind_method(D_METHOD("any_in_sight", "ground", "nose", "from", "all_round", "range", "cone"), &SeekKernel::any_in_sight);
}

} // namespace iw
