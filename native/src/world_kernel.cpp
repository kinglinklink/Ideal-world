#include "world_kernel.h"
#include "terrain_kernel.h"

#include <godot_cpp/classes/node.hpp>
#include <godot_cpp/classes/node3d.hpp>
#include <godot_cpp/core/object.hpp>
#include <iterator>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/math.hpp>
#include <godot_cpp/variant/basis.hpp>
#include <godot_cpp/variant/rect2.hpp>
#include <godot_cpp/variant/vector2.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/transform3d.hpp>
#include <godot_cpp/variant/utility_functions.hpp>

#include <cmath>
#include <vector>

using namespace godot;

namespace iw {

namespace {

struct Names {
	// Dictionary keys (Strings, as the GDScript writes them).
	Variant lights = String("lights"), braking = String("braking"), signal = String("signal"), body = String("body");
	Variant lamp_node = String("lamp_node"), speed = String("speed"), target = String("target"), path = String("path");
	Variant lamp_side = String("lamp_side"), lane = String("lane"), lateral = String("lateral");
	Variant k_braking = String("braking"), k_signal = String("signal"), k_on = String("on"), k_head = String("head");
	// Properties and methods.
	StringName p_braking = "braking", median = "median", lane_width = "lane";
	StringName signal_side = "signal_side", headlights = "headlights", blink = "_blink", shown = "_shown";
	StringName update = "update", highway_lights = "_highway_lights";
};

const Names &names() {
	static Names n;
	return n;
}

// car_lights.gd BLINK (Hz).
constexpr double BLINK = 1.5;

bool valid_object(const Variant &p_value) {
	if (p_value.get_type() != Variant::OBJECT) {
		return false;
	}
	return p_value.get_validated_object() != nullptr;
}

// town_traffic.gd _highway_signal: the side a highway car signals.
int64_t highway_signal(Dictionary p_car, const Variant &p_highways, bool p_have_lanes, double p_median, double p_lane, bool p_write) {
	const Names &n = names();
	if (p_car.has(n.path)) {
		if (!p_car.has(n.lamp_side)) {
			PackedVector3Array path = p_car.get(n.path, PackedVector3Array());
			int64_t side = 0;
			if (path.size() >= 3) {
				Vector3 a = path[1] - path[0];
				Vector3 b = path[path.size() - 1] - path[path.size() - 2];
				double cross = double(a.x) * double(b.z) - double(a.z) * double(b.x);
				if (std::fabs(cross) > 0.05 * double(a.length()) * double(b.length())) {
					side = cross > 0.0 ? 1 : -1;
				}
			}
			if (p_write) {
				p_car[n.lamp_side] = side;
			}
			return side;
		}
		return int64_t(p_car.get(n.lamp_side, 0));
	}
	if (p_write) {
		p_car.erase(n.lamp_side);
	}
	if (!p_have_lanes || !p_car.has(n.lane)) {
		return 0;
	}
	// highways.gd lane_offset.
	double lane_at = p_median + (double(int64_t(p_car.get(n.lane, 0))) + 0.5) * p_lane;
	double lateral = p_car.get(n.lateral, lane_at);
	if (std::fabs(lateral - lane_at) > 0.4) {
		return lane_at > lateral ? 1 : -1;
	}
	return 0;
}

} // namespace

Array WorldKernel::run_lamps(const Array &p_cars, const Array &p_fast, const Variant &p_highways,
		const Vector3 &p_here, bool p_night, double p_delta, bool p_sorting, bool p_apply, Object *p_owner) {
	const Names &n = names();
	Array out;
	if (p_apply) {
		lamp_pass++;
	}
	auto lamp = [&](Node3D *p_node, bool p_braking, int64_t p_signal) {
		Variant node = p_node;
		if (!p_apply) {
			double blink = double(p_node->get(n.blink)) + p_delta;
			bool on = p_signal != 0 && std::fmod(blink * BLINK, 1.0) < 0.5;
			Dictionary shown = p_node->get(n.shown);
			bool needed = bool(shown.get(n.k_braking, false)) != p_braking || int64_t(shown.get(n.k_signal, 0)) != p_signal
					|| bool(shown.get(n.k_on, false)) != on || bool(shown.get(n.k_head, false)) != p_night;
			Array entry;
			entry.append(node);
			entry.append(p_braking);
			entry.append(p_signal);
			entry.append(needed);
			out.append(entry);
			return;
		}
		// Build 84: the lamp's flags, blink and what it shows are kept here,
		// so a lamp that shows nothing new is no longer read or written
		// every tick (0.1 to 0.2 ms a tick for the town and highway cars).
		const uint64_t id = p_node->get_instance_id();
		auto found = lamps.find(id);
		const bool known = found != lamps.end();
		Lamp &kept = known ? found->second : lamps[id];
		if (!known) {
			kept.blink = p_node->get(n.blink);
			Dictionary shown = p_node->get(n.shown);
			kept.shown_braking = shown.get(n.k_braking, false);
			kept.shown_signal = shown.get(n.k_signal, 0);
			kept.shown_on = shown.get(n.k_on, false);
			kept.shown_head = shown.get(n.k_head, false);
		}
		kept.seen = lamp_pass;
		double blink = kept.blink + p_delta;
		bool on = p_signal != 0 && std::fmod(blink * BLINK, 1.0) < 0.5;
		bool needed = kept.shown_braking != p_braking || kept.shown_signal != p_signal || kept.shown_on != on
				|| kept.shown_head != p_night;
		if (!known || kept.braking != p_braking) {
			p_node->set(n.p_braking, p_braking);
		}
		if (!known || kept.signal != p_signal) {
			p_node->set(n.signal_side, p_signal);
		}
		if (!known || kept.headlights != p_night) {
			p_node->set(n.headlights, p_night);
		}
		kept.braking = p_braking;
		kept.signal = p_signal;
		kept.headlights = p_night;
		if (needed) {
			// The lamp's update adds the delta to its own _blink and brings
			// what it shows up to the flags.
			p_node->set(n.blink, kept.blink);
			p_node->call(n.update, p_delta);
			kept.shown_braking = p_braking;
			kept.shown_signal = p_signal;
			kept.shown_on = on;
			kept.shown_head = p_night;
		}
		kept.blink = blink;
		if (p_sorting) {
			Array entry;
			entry.append(double(p_node->get_global_position().distance_squared_to(p_here)));
			entry.append(node);
			out.append(entry);
		}
	};
	for (int64_t i = 0; i < p_cars.size(); i++) {
		Dictionary car = p_cars[i];
		Variant lights = car.get(n.lights, Variant());
		if (lights.get_type() == Variant::NIL || !valid_object(lights)) {
			continue;
		}
		Node3D *node = Object::cast_to<Node3D>(lights.get_validated_object());
		lamp(node, bool(car.get(n.braking, false)), int64_t(car.get(n.signal, 0)));
	}
	if (p_owner == nullptr) {
		if (p_apply && p_sorting) {
			for (auto it = lamps.begin(); it != lamps.end();) {
				it = it->second.seen == lamp_pass ? std::next(it) : forget_lamp(it);
			}
		}
		return out;
	}
	bool have_lanes = p_highways.get_type() != Variant::NIL;
	double median = 0.0;
	double lane = 0.0;
	if (have_lanes && p_highways.get_validated_object() != nullptr) {
		Object *highways = p_highways.get_validated_object();
		median = highways->get(n.median);
		lane = highways->get(n.lane_width);
	}
	for (int64_t i = 0; i < p_fast.size(); i++) {
		Dictionary car = p_fast[i];
		// _highway_lights: the lamps the car keeps, while they're still on its body.
		Variant found;
		Variant body = car.get(n.body, Variant());
		if (body.get_type() == Variant::NIL || !valid_object(body)) {
			continue;
		}
		Variant kept = car.get(n.lamp_node, Variant());
		if (kept.get_type() != Variant::NIL && valid_object(kept)) {
			Node *kept_node = Object::cast_to<Node>(kept.get_validated_object());
			if (kept_node != nullptr && Variant(kept_node->get_parent()) == body) {
				found = kept;
			}
		}
		if (found.get_type() == Variant::NIL) {
			found = p_owner->call(n.highway_lights, car);
		}
		Node3D *node = Object::cast_to<Node3D>(found.get_validated_object());
		if (node == nullptr) {
			continue;
		}
		double speed = car.get(n.speed, 0.0);
		double target = car.get(n.target, speed);
		bool braking = target < speed - 0.6 || (speed < 0.5 && target < 0.2);
		int64_t signal = highway_signal(car, p_highways, have_lanes, median, lane, true);
		lamp(node, braking, signal);
	}
	if (p_apply && p_sorting) {
		// Lamps gone (their cars dropped) are forgotten once a second.
		for (auto it = lamps.begin(); it != lamps.end();) {
			it = it->second.seen == lamp_pass ? std::next(it) : forget_lamp(it);
		}
	}
	return out;
}

// A lamp not met this pass: its blink goes back on it, if it is still there.
std::unordered_map<uint64_t, WorldKernel::Lamp>::iterator WorldKernel::forget_lamp(
		std::unordered_map<uint64_t, Lamp>::iterator p_at) {
	static const StringName blink = "_blink";
	Object *node = ObjectDB::get_instance(ObjectID(p_at->first));
	if (node != nullptr) {
		node->set(blink, p_at->second.blink);
	}
	return lamps.erase(p_at);
}

void WorldKernel::flush_lamps() {
	const StringName blink = "_blink";
	for (const auto &item : lamps) {
		Object *node = ObjectDB::get_instance(ObjectID(item.first));
		if (node != nullptr) {
			node->set(blink, item.second.blink);
		}
	}
	lamps.clear();
}


namespace {

struct HighwayNames {
	Variant driver = String("driver"), drive_owed = String("drive_owed"), owed = String("owed"), body = String("body");
	Variant speed = String("speed"), target = String("target"), path = String("path"), path_speed = String("path_speed");
	Variant path_s = String("path_s"), path_length = String("path_length"), road = String("road"), way = String("way");
	Variant at = String("at"), lane = String("lane"), lateral = String("lateral"), drift = String("drift");
	Variant points = String("points"), rights = String("rights"), step = String("step"), closed = String("closed");
	Variant junctions = String("junctions"), jat = String("at");
	StringName roads = "roads", median = "median", lane_width = "lane", sync = "sync_to_physics";
	StringName drive_real = "_drive_real", drop_fast = "_drop_fast", end_path = "_end_path";
	StringName maybe_turn_off = "_maybe_turn_off", turn_round = "_turn_round", join_loop = "_join_loop";
};

const HighwayNames &hnames() {
	static HighwayNames n;
	return n;
}

// traffic.gd's constants.
constexpr double FAR = 600.0;
constexpr int64_t FAR_EVERY = 4;
constexpr double HIGHWAY_DROP = 2800.0;
constexpr int64_t DRIVE_EVERY = 4;
constexpr double UTURN_WAIT = 21.0;

double maxd(double a, double b) {
	return a > b ? a : b;   // Godot's maxf
}

double mind(double a, double b) {
	return a < b ? a : b;   // Godot's minf
}

double clampd(double v, double lo, double hi) {
	return v < lo ? lo : (v > hi ? hi : v);   // Godot's clampf
}

double lerpd(double a, double b, double t) {
	return a + (b - a) * t;   // Godot's lerpf
}

// One road of highways.gd's, read once.
struct Road {
	bool read = false;
	Dictionary dict;
	PackedVector3Array points;
	PackedVector3Array rights;
	double step = 0.0;
	bool closed = false;
	int64_t n = 0;

	int64_t index(int64_t i) const {   // Highways._index
		if (closed) {
			return Math::posmod(i, n);
		}
		return i < 0 ? 0 : (i > n - 1 ? n - 1 : i);
	}
	double length() const {   // Highways.length_of
		return double(closed ? n : n - 1) * step;
	}
	// Highways.sample: [point, along, right].
	void sample(double p_distance, Vector3 &r_point, Vector3 &r_along, Vector3 &r_right) const {
		double total = length();
		double distance = closed ? Math::fposmod(p_distance, total) : clampd(p_distance, 0.0, total - 0.001);
		double at = distance / step;
		int64_t i = int64_t(at);
		double t = at - double(i);
		Vector3 a = points[index(i)];
		Vector3 b = points[index(i + 1)];
		Vector3 right = rights[index(i)].lerp(rights[index(i + 1)], real_t(t)).normalized();
		r_point = a.lerp(b, real_t(t));
		r_along = Vector3(right.z, 0.0, -right.x);
		r_right = right;
	}
};

struct Highway {
	Object *highways = nullptr;
	Array roads;
	std::vector<Road> cache;
	double median = 0.0;
	double lane = 0.0;
	bool have_player = false;
	Vector3 player;
	Vector3 offset;
	bool shifted = false;
	bool apply = true;
	String call;              // check mode: the first call into traffic.gd it would make
	Variant placed;           // check mode: the transform _place_fast would set

	void begin(Object *p_highways) {
		const HighwayNames &n = hnames();
		highways = p_highways;
		roads = highways->get(n.roads);
		cache.assign(roads.size(), Road());
		median = highways->get(n.median);
		lane = highways->get(n.lane_width);
	}
	const Road &road(int64_t p_index) {
		Road &r = cache[p_index];
		if (!r.read) {
			const HighwayNames &n = hnames();
			r.read = true;
			r.dict = roads[p_index];
			r.points = r.dict[n.points];
			r.rights = r.dict[n.rights];
			r.step = r.dict[n.step];
			r.closed = r.dict[n.closed];
			r.n = r.points.size();
		}
		return r;
	}
	double lane_offset(int64_t p_lane) const {   // highways.gd lane_offset
		return median + (double(p_lane) + 0.5) * lane;
	}
};

// traffic.gd _path_point.
Vector3 path_point(const PackedVector3Array &p_path, double p_s) {
	double left = p_s;
	int64_t count = p_path.size();
	for (int64_t i = 0; i < count - 1; i++) {
		double step = p_path[i].distance_to(p_path[i + 1]);
		if (step >= left) {
			return p_path[i].lerp(p_path[i + 1], real_t(left / maxd(step, 0.001)));
		}
		left -= step;
	}
	if (count < 2) {
		return count == 1 ? p_path[0] : Vector3();
	}
	Vector3 last = p_path[count - 1];
	return last + (last - p_path[count - 2]).normalized() * real_t(left);
}

// traffic.gd _place_fast.
void place_fast(Highway &p_h, Dictionary p_car) {
	const HighwayNames &n = hnames();
	if (p_car.has(n.driver)) {
		return;
	}
	Node3D *body = Object::cast_to<Node3D>(p_car[n.body].get_validated_object());
	if (body == nullptr) {
		return;
	}
	Transform3D made;
	if (p_car.has(n.path)) {
		PackedVector3Array path = p_car[n.path];
		double s = p_car[n.path_s];
		Vector3 spot = path_point(path, s);
		Vector3 ahead = path_point(path, s + 3.0);
		Vector3 heading(real_t(double(ahead.x) - double(spot.x)), 0.0, real_t(double(ahead.z) - double(spot.z)));
		if (heading.length() < 0.01) {
			heading = -body->get_global_transform().basis.get_column(2);
		}
		made = Transform3D(Basis::looking_at(heading.normalized(), Vector3(0, 1, 0)), spot + Vector3(0.0, 0.03, 0.0));
	} else {
		const Road &road = p_h.road(int64_t(p_car[n.road]));
		int64_t way = p_car[n.way];
		double at = p_car[n.at];
		Vector3 point, along, right_unit;
		road.sample(at, point, along, right_unit);
		Vector3 ahead_point, ahead_along, ahead_right;
		road.sample(at + double(way) * 4.0, ahead_point, ahead_along, ahead_right);
		Vector3 forward = ahead_point - point;
		if (forward.length() < 0.01) {
			forward = along * real_t(way);
		}
		forward = forward.normalized();
		Vector3 right = right_unit * real_t(way);
		Vector3 place = point + right * real_t(double(p_car[n.lateral])) + Vector3(0.0, 0.03, 0.0);
		Vector3 heading = (forward + right * real_t(double(p_car[n.drift]) / maxd(double(p_car[n.speed]), 4.0))).normalized();
		made = Transform3D(Basis::looking_at(heading, Vector3(0, 1, 0)), place);
	}
	Transform3D world(made.basis, made.origin - p_h.offset);
	if (p_h.apply) {
		body->set_global_transform(world);
	} else {
		p_h.placed = world;
	}
}

// A call into traffic.gd: made, or (checking) noted and the work stops.
bool hand_over(Highway &p_h, Object *p_owner, const StringName &p_method, const Variant &a, const Variant &b = Variant(),
		const Variant &c = Variant(), const Variant &d = Variant(), int p_args = 1) {
	if (!p_h.apply) {
		p_h.call = String(p_method);
		return false;
	}
	switch (p_args) {
		case 1:
			p_owner->call(p_method, a);
			break;
		case 2:
			p_owner->call(p_method, a, b);
			break;
		default:
			p_owner->call(p_method, a, b, c, d);
	}
	return true;
}

// traffic.gd _step. -1 when the mover waits this tick.
double step_of(Highway &p_h, Dictionary p_mover, double p_delta, int64_t p_turn, int64_t p_near_every) {
	const HighwayNames &n = hnames();
	double owed = p_mover.get(n.owed, 0.0);
	if (!p_h.shifted && p_h.have_player && owed < 0.1) {
		Node3D *body = Object::cast_to<Node3D>(p_mover[n.body].get_validated_object());
		if (body != nullptr) {
			bool far = double(body->get_global_position().distance_squared_to(p_h.player)) > FAR * FAR;
			if (p_turn % (far ? FAR_EVERY : p_near_every) != 0) {
				p_mover[n.owed] = owed + p_delta;
				return -1.0;
			}
		}
	}
	p_mover[n.owed] = 0.0;
	return p_delta + owed;
}

// traffic.gd _drive (and _road_ends). False when the car should go. In
// check mode it stops at the first call into traffic.gd (true then).
bool drive(Highway &p_h, Dictionary p_car, double p_delta, Object *p_owner) {
	const HighwayNames &n = hnames();
	Node3D *body = Object::cast_to<Node3D>(p_car[n.body].get_validated_object());
	if (body == nullptr) {
		return false;
	}
	if (p_h.have_player && double(body->get_global_position().distance_to(p_h.player)) > HIGHWAY_DROP) {
		return false;
	}
	double speed = p_car[n.speed];
	double target = p_car[n.target];
	if (p_car.has(n.path)) {
		target = mind(target, double(p_car[n.path_speed]));
	}
	double rate = target > speed ? 2.8 : (target < speed - 6.0 ? 9.0 : 5.0);
	speed = Math::move_toward(speed, target, rate * p_delta);
	p_car[n.speed] = speed;
	if (p_h.apply) {
		body->set(n.sync, !p_h.shifted);
	}
	if (p_car.has(n.path)) {
		p_car[n.path_s] = double(p_car[n.path_s]) + speed * p_delta;
		if (double(p_car[n.path_s]) >= double(p_car[n.path_length])) {
			if (!hand_over(p_h, p_owner, n.end_path, p_car)) {
				return true;
			}
		}
		place_fast(p_h, p_car);
		return true;
	}
	int64_t road_index = p_car[n.road];
	const Road &road = p_h.road(road_index);
	int64_t way = p_car[n.way];
	double total = road.length();
	double before = p_car[n.at];
	double at = before + double(way) * speed * p_delta;
	if (road.closed) {
		at = Math::fposmod(at, total);
	}
	p_car[n.at] = at;
	double want = p_h.lane_offset(int64_t(p_car[n.lane]));
	double lateral = p_car[n.lateral];
	double shift = clampd(want - lateral, -2.0 * p_delta, 2.0 * p_delta);
	p_car[n.lateral] = lateral + shift;
	p_car[n.drift] = shift / maxd(p_delta, 0.0001);
	// _road_ends (no path here).
	if (road.closed) {
		// _maybe_turn_off does anything only where the car crosses a junction.
		bool crossing = false;
		if (!(std::fabs(at - before) > 50.0)) {
			Array junctions = road.dict[n.junctions];
			int64_t count = p_h.roads.size();
			for (int64_t j = 0; j < junctions.size(); j++) {
				Dictionary junction = junctions[j];
				int64_t link_index = junction.get(n.road, -1);
				if (link_index < 0 || link_index >= count) {
					continue;
				}
				double there = double(junction[n.jat]) * road.step;
				if ((before - there) * (at - there) > 0.0) {
					continue;
				}
				crossing = true;
				break;
			}
		}
		if (crossing && !hand_over(p_h, p_owner, n.maybe_turn_off, p_car, road.dict, before, at, 4)) {
			return true;
		}
	} else if (way < 0 && at <= UTURN_WAIT) {
		if (!hand_over(p_h, p_owner, n.turn_round, p_car, road.dict, Variant(), Variant(), 2)) {
			return true;
		}
	} else if (way > 0 && at >= road.length() - 22.0) {
		if (!hand_over(p_h, p_owner, n.join_loop, p_car, road.dict, Variant(), Variant(), 2)) {
			return true;
		}
	}
	place_fast(p_h, p_car);
	return true;
}

} // namespace

void WorldKernel::run_highway(const Array &p_fast, double p_delta, int64_t p_tick, bool p_shifted, bool p_have_player,
		const Vector3 &p_player, const Vector3 &p_offset, Object *p_highways, Object *p_owner) {
	const HighwayNames &n = hnames();
	Highway h;
	h.begin(p_highways);
	h.have_player = p_have_player;
	h.player = p_player;
	h.offset = p_offset;
	h.shifted = p_shifted;
	for (int64_t index = p_fast.size() - 1; index >= 0; index--) {
		Dictionary car = p_fast[index];
		if (car.has(n.driver)) {
			double owed = double(car.get(n.drive_owed, 0.0)) + p_delta;
			if ((p_tick + index) % DRIVE_EVERY != 0) {
				car[n.drive_owed] = owed;
				continue;
			}
			car[n.drive_owed] = 0.0;
			if (!bool(p_owner->call(n.drive_real, car, owed))) {
				p_owner->call(n.drop_fast, index);
			}
			continue;
		}
		double step = step_of(h, car, p_delta, p_tick + index, 2);
		if (step < 0.0) {
			continue;
		}
		if (!drive(h, car, step, p_owner)) {
			p_owner->call(n.drop_fast, index);
		}
	}
}

Array WorldKernel::check_highway_car(Dictionary p_car, double p_delta, int64_t p_turn, bool p_shifted, bool p_have_player,
		const Vector3 &p_player, const Vector3 &p_offset, Object *p_highways) {
	Highway h;
	h.begin(p_highways);
	h.have_player = p_have_player;
	h.player = p_player;
	h.offset = p_offset;
	h.shifted = p_shifted;
	h.apply = false;
	Array out;
	double step = step_of(h, p_car, p_delta, p_turn, 2);
	out.append(step);
	bool kept = step < 0.0 ? true : drive(h, p_car, step, nullptr);
	out.append(kept);
	out.append(h.call);
	out.append(h.placed);
	return out;
}

namespace {

struct TownNames {
	Variant driver = String("driver"), body = String("body"), owed = String("owed"), speed = String("speed");
	Variant target = String("target"), s = String("s"), pull = String("pull"), seg = String("seg"), kind = String("kind");
	Variant lateral = String("lateral"), next_s = String("next_s"), along = String("along"), path = String("path");
	StringName sync = "sync_to_physics", advance = "_advance", move = "_move", gone = "_car_gone";
};

const TownNames &tnames() {
	static TownNames n;
	return n;
}

// town_traffic.gd's constants.
constexpr double TOWN_DROP = 950.0;
const double WIDTHS[6] = { 11.0, 9.0, 8.0, 7.0, 6.0, 6.0 };

int64_t clampi6(int64_t p_kind) {
	return p_kind < 0 ? 0 : (p_kind > 5 ? 5 : p_kind);
}

// town_traffic.gd _sample: [point, level direction].
void town_sample(const PackedVector3Array &p_pts, const PackedFloat32Array &p_along, double p_d, Vector3 &r_point, Vector3 &r_direction) {
	int64_t last = p_pts.size() - 1;
	double d = clampd(p_d, 0.0, double(p_along[last]));
	int64_t low = 0;
	int64_t high = last;
	while (high - low > 1) {
		int64_t middle = (low + high) >> 1;
		if (double(p_along[middle]) <= d) {
			low = middle;
		} else {
			high = middle;
		}
	}
	double span = maxd(double(p_along[high]) - double(p_along[low]), 0.001);
	double t = (d - double(p_along[low])) / span;
	Vector3 direction = p_pts[high] - p_pts[low];
	direction.y = 0.0;
	r_point = p_pts[low].lerp(p_pts[high], real_t(t));
	r_direction = direction.normalized();
}

struct Town {
	bool apply = true;
	String call;
	Variant placed;
};

// town_traffic.gd _place_rail (with _path_place).
void place_rail(Town &p_t, Dictionary p_car, bool p_shifted) {
	const TownNames &n = tnames();
	Node3D *body = Object::cast_to<Node3D>(p_car[n.body].get_validated_object());
	PackedVector3Array path = p_car[n.path];
	PackedFloat32Array along = p_car[n.along];
	double s = p_car[n.s];
	Vector3 picked, picked_direction, ahead, ahead_direction;
	town_sample(path, along, s, picked, picked_direction);
	town_sample(path, along, s + 3.0, ahead, ahead_direction);
	Vector3 direction = ahead - picked;
	direction.y = 0.0;
	if (direction.length() < 0.05) {
		direction = picked_direction;
	}
	direction = direction.normalized();
	Vector3 right(-direction.z, 0.0, direction.x);
	Vector3 point = picked + right * real_t(double(p_car[n.lateral]));
	Transform3D made(Basis::looking_at(direction, Vector3(0, 1, 0)), point + Vector3(0.0, 0.04, 0.0));
	if (!p_t.apply) {
		p_t.placed = made;
		return;
	}
	if (body == nullptr) {
		return;
	}
	body->set(n.sync, !p_shifted);
	body->set_transform(made);
}

// town_traffic.gd _move for a rail car. False when it should go; in check
// mode it stops at a call into town_traffic.gd.
bool move_rail(Town &p_t, Dictionary p_car, const Array &p_segs, double p_delta, bool p_shifted, const Vector3 &p_here,
		int64_t p_turn, Object *p_owner) {
	const TownNames &n = tnames();
	Node3D *body = Object::cast_to<Node3D>(p_car[n.body].get_validated_object());
	if (body == nullptr) {
		return false;
	}
	bool far = double(body->get_global_position().distance_squared_to(p_here)) > 600.0 * 600.0;
	if (far && !p_shifted && p_turn % 4 != 0) {
		p_car[n.owed] = double(p_car[n.owed]) + p_delta;
		return true;
	}
	double step = p_delta + double(p_car[n.owed]);
	p_car[n.owed] = 0.0;
	double speed = p_car[n.speed];
	double target = p_car[n.target];
	double rate = target > speed ? 2.6 : (target < speed - 4.0 ? 6.5 : 3.5);
	speed = Math::move_toward(speed, target, rate * step);
	p_car[n.speed] = speed;
	p_car[n.s] = double(p_car[n.s]) + speed * step;
	double want = 0.0;
	if (double(p_car[n.pull]) > 0.0) {
		// _pull_offset, with lane_of.
		int64_t seg = p_car[n.seg];
		int64_t kind = 5;
		if (seg < p_segs.size()) {
			Dictionary street = p_segs[seg];
			kind = street[n.kind];
		}
		double width = WIDTHS[clampi6(kind)];
		double lane = clampd(width * 0.25, 1.4, 2.6);
		want = maxd(width * 0.5 - lane - 0.5, 0.8);
	}
	p_car[n.lateral] = Math::move_toward(double(p_car[n.lateral]), want, 1.2 * step);
	if (double(body->get_global_position().distance_to(p_here)) > TOWN_DROP) {
		return false;
	}
	if (double(p_car[n.s]) >= double(p_car[n.next_s]) + 0.5) {
		if (!p_t.apply) {
			p_t.call = "_advance";
			return true;
		}
		p_owner->call(n.advance, p_car);
	}
	place_rail(p_t, p_car, p_shifted);
	PackedFloat32Array along = p_car[n.along];
	return double(p_car[n.s]) < double(along[along.size() - 1]) + 5.0;
}

} // namespace

void WorldKernel::run_town(const Array &p_cars, const Array &p_segs, double p_delta, bool p_shifted, const Vector3 &p_here,
		int64_t p_tick, Object *p_owner) {
	const TownNames &n = tnames();
	Town t;
	for (int64_t index = p_cars.size() - 1; index >= 0; index--) {
		Dictionary car = p_cars[index];
		bool kept;
		if (car.has(n.driver)) {
			kept = p_owner->call(n.move, car, p_delta, p_shifted, p_here, p_tick + index);
		} else {
			kept = move_rail(t, car, p_segs, p_delta, p_shifted, p_here, p_tick + index, p_owner);
		}
		if (!kept) {
			p_owner->call(n.gone, index);
		}
	}
}

Array WorldKernel::check_town_car(Dictionary p_car, const Array &p_segs, double p_delta, bool p_shifted, const Vector3 &p_here,
		int64_t p_turn) {
	Town t;
	t.apply = false;
	Array out;
	out.append(move_rail(t, p_car, p_segs, p_delta, p_shifted, p_here, p_turn, nullptr));
	out.append(t.call);
	out.append(t.placed);
	return out;
}

namespace {

struct GroundNames {
	Variant at = String("at"), id = String("id"), dead = String("dead"), key = String("key"), kind = String("kind");
	Variant stance = String("stance"), body = String("body"), heading = String("heading"), pause = String("pause");
	Variant goal = String("goal"), detour = String("detour"), detour_side = String("detour_side"), speed = String("speed");
	Variant velocity = String("velocity"), lean_timer = String("lean_timer"), basis = String("basis");
	Variant health = String("health");
	Variant k_id = String("id"), k_name = String("name"), k_position = String("position"), k_velocity = String("velocity");
	Variant k_health = String("health"), k_max_health = String("max_health"), k_radius = String("radius");
	Variant k_half_length = String("half_length"), k_axis = String("axis");
	String soldier = "soldier", patrol_boat = "patrol_boat", frigate = "frigate", hold = "hold", wander = "wander", chase = "chase";
	StringName stance_m = "stance", run = "_run", orders = "_orders", pick_goal = "_pick_goal", fight = "_fight";
	StringName randf = "randf", randf_range = "randf_range";
};

const GroundNames &gnames() {
	static GroundNames n;
	return n;
}

// ground_targets.gd's constants.
constexpr int64_t FAR_STEP = 4;
constexpr double GT_FAR = 2500.0;
constexpr double STEEP = 0.3;
constexpr double TURN_RATE = 25.0;
constexpr double PURSUE_SPEED = 1.4;
constexpr double BOAT_DRAFT = 0.6;
constexpr double LAKE_Y = -20.40;   // map_info.gd
constexpr double GD_PI = 3.1415926535897932384626433833;

// One call of _run's own, made or (checking) noted.
struct Ground {
	bool apply = true;
	String call;
	Variant placed;
	const TerrainKernel *terrain = nullptr;
	Object *rng = nullptr;
	Object *owner = nullptr;
	Dictionary kinds;
	Rect2 bounds;
	Vector3 offset;

	bool stop(const char *p_what) {
		if (apply) {
			return false;
		}
		if (call.is_empty()) {
			call = p_what;
		}
		return true;
	}
	double randf() {
		return rng->call(gnames().randf);
	}
	double randf_range(double a, double b) {
		return rng->call(gnames().randf_range, a, b);
	}
};

bool is_boat(const String &p_kind) {
	const GroundNames &n = gnames();
	return p_kind == n.patrol_boat || p_kind == n.frigate;
}

// _drivable and _sailable (as _passable picks).
bool passable(const Ground &p_g, const String &p_kind, const Vector2 &p_spot) {
	if (!p_g.bounds.has_point(p_spot)) {
		return false;
	}
	const TerrainKernel *t = p_g.terrain;
	if (is_boat(p_kind)) {
		return t->is_lake(p_spot.x, p_spot.y) && t->height_at(p_spot.x, p_spot.y) < LAKE_Y - 4.0;
	}
	double height = t->height_at(p_spot.x, p_spot.y);
	if (height < LAKE_Y + 1.0 || t->is_lake(p_spot.x, p_spot.y)) {
		return false;
	}
	double dx = t->height_at(double(p_spot.x) + 6.0, p_spot.y) - t->height_at(double(p_spot.x) - 6.0, p_spot.y);
	double dz = t->height_at(p_spot.x, double(p_spot.y) + 6.0) - t->height_at(p_spot.x, double(p_spot.y) - 6.0);
	return double(Vector2(dx, dz).length()) / 12.0 < STEEP;
}

// _lean.
void lean(Ground &p_g, Dictionary p_vehicle, const Array &p_spec, const String &p_kind) {
	const GroundNames &n = gnames();
	double heading = p_vehicle[n.heading];
	if (is_boat(p_kind)) {
		p_vehicle[n.basis] = Basis::from_euler(Vector3(0.0, real_t(-heading), 0.0));
		return;
	}
	Vector3 at = p_vehicle[n.at];
	double half_length = double(p_spec[1]) * 0.5;
	double half_width = double(p_spec[2]) * 0.5;
	Vector2 forward(std::sin(heading), -std::cos(heading));
	Vector2 right(std::cos(heading), std::sin(heading));
	const TerrainKernel *t = p_g.terrain;
	double front = t->height_at(double(at.x) + double(forward.x) * half_length, double(at.z) + double(forward.y) * half_length);
	double back = t->height_at(double(at.x) - double(forward.x) * half_length, double(at.z) - double(forward.y) * half_length);
	double left = t->height_at(double(at.x) - double(right.x) * half_width, double(at.z) - double(right.y) * half_width);
	double right_h = t->height_at(double(at.x) + double(right.x) * half_width, double(at.z) + double(right.y) * half_width);
	Vector3 along = Vector3(double(forward.x) * half_length * 2.0, front - back, double(forward.y) * half_length * 2.0).normalized();
	Vector3 across = Vector3(double(right.x) * half_width * 2.0, right_h - left, double(right.y) * half_width * 2.0).normalized();
	Vector3 up = across.cross(along).normalized();
	Vector3 back_axis = (-along - up * (-along).dot(up)).normalized();
	p_vehicle[n.basis] = Basis(up.cross(back_axis), up, back_axis);
}

// _place (with _transform_of).
void place(Ground &p_g, Dictionary p_vehicle) {
	const GroundNames &n = gnames();
	double heading = p_vehicle[n.heading];
	Basis lean_basis = p_vehicle[n.basis];
	Vector3 old_forward = -lean_basis.get_column(2);
	double old_heading = std::atan2(double(old_forward.x), -double(old_forward.z));
	Basis basis = Basis(Vector3(0, 1, 0), real_t(-(heading - old_heading))) * lean_basis;
	Vector3 at = p_vehicle[n.at];
	Transform3D made(basis.orthonormalized(), at - p_g.offset);
	if (!p_g.apply) {
		p_g.placed = made;
		return;
	}
	Node3D *body = Object::cast_to<Node3D>(p_vehicle[n.body].get_validated_object());
	body->set_global_transform(made);
}

// _run after _orders: the drive for a living vehicle. False when checking
// stopped at a call.
bool drive_vehicle(Ground &p_g, Dictionary p_vehicle, double p_delta, const String &p_order) {
	const GroundNames &n = gnames();
	String kind = p_vehicle[n.kind];
	Array spec = p_g.kinds[kind];
	Vector3 at = p_vehicle[n.at];
	double heading = p_vehicle[n.heading];
	double want = 0.0;
	if (p_order == n.hold) {
		p_vehicle[n.pause] = 0.0;
	} else if (p_order == n.wander && double(p_vehicle[n.pause]) > 0.0) {
		p_vehicle[n.pause] = double(p_vehicle[n.pause]) - p_delta;
	} else {
		Vector2 goal = p_vehicle[n.goal];
		Vector2 to_goal = goal - Vector2(at.x, at.z);
		if (p_order == n.wander && double(to_goal.length()) < 12.0) {
			if (p_g.stop("_pick_goal")) {
				return false;
			}
			p_g.owner->call(n.pick_goal, p_vehicle);
			if (p_g.randf() < 0.5) {
				p_vehicle[n.pause] = p_g.randf_range(4.0, 20.0);
			}
			to_goal = Vector2(p_vehicle[n.goal]) - Vector2(at.x, at.z);
		}
		double aim_heading = std::atan2(double(to_goal.x), -double(to_goal.y));
		if (double(p_vehicle[n.detour]) > 0.0) {
			p_vehicle[n.detour] = double(p_vehicle[n.detour]) - p_delta;
			aim_heading += GD_PI * 0.5 * double(p_vehicle[n.detour_side]);
		}
		double turn = Math::wrapf(aim_heading - heading, -GD_PI, GD_PI);
		double rate = Math::deg_to_rad(TURN_RATE * (kind == n.soldier ? 2.0 : 1.0)) * p_delta;
		heading += clampd(turn, -rate, rate);
		p_vehicle[n.heading] = heading;
		want = double(spec[5]) * clampd(1.0 - std::fabs(turn) / GD_PI * 1.5, 0.2, 1.0);
		if (p_order == n.chase) {
			want *= PURSUE_SPEED * clampd(double(to_goal.length()) / 30.0, 0.0, 1.0);
		}
		Vector2 forward(std::sin(heading), -std::cos(heading));
		if (!passable(p_g, kind, Vector2(at.x, at.z) + forward * real_t(double(spec[1]) + 6.0))) {
			want = 0.0;
			if (p_order == n.wander) {
				if (p_g.stop("_pick_goal")) {
					return false;
				}
				p_g.owner->call(n.pick_goal, p_vehicle);
				p_vehicle[n.heading] = heading + GD_PI * 0.5 * (p_g.randf() < 0.5 ? 1.0 : -1.0);
			} else if (double(p_vehicle[n.detour]) <= 0.0) {
				if (p_g.stop("randf")) {
					return false;
				}
				p_vehicle[n.detour] = p_g.randf_range(2.0, 4.0);
				p_vehicle[n.detour_side] = p_g.randf() < 0.5 ? 1.0 : -1.0;
			}
		}
	}
	p_vehicle[n.speed] = Math::move_toward(double(p_vehicle[n.speed]), want, 2.0 * p_delta);
	double speed = p_vehicle[n.speed];
	Vector3 step = Vector3(std::sin(heading), 0.0, -std::cos(heading)) * real_t(speed) * real_t(p_delta);
	at += step;
	double ground = is_boat(kind) ? LAKE_Y - BOAT_DRAFT : p_g.terrain->height_at(at.x, at.z);
	double climb = (ground - double(at.y)) / maxd(p_delta, 0.0001);
	at.y = ground;
	p_vehicle[n.at] = at;
	p_vehicle[n.velocity] = Vector3(double(step.x) / maxd(p_delta, 0.0001), clampd(climb, -20.0, 20.0),
			double(step.z) / maxd(p_delta, 0.0001));
	p_vehicle[n.lean_timer] = double(p_vehicle[n.lean_timer]) - p_delta;
	if (double(p_vehicle[n.lean_timer]) <= 0.0) {
		p_vehicle[n.lean_timer] = 0.2;
		lean(p_g, p_vehicle, spec, kind);
	}
	place(p_g, p_vehicle);
	return true;
}

void ground_setup(Ground &p_g, const Vector3 &p_offset, Object *p_terrain, const Array &p_consts) {
	p_g.offset = p_offset;
	p_g.terrain = Object::cast_to<TerrainKernel>(p_terrain);
	p_g.kinds = p_consts[0];
	p_g.bounds = p_consts[1];
}

} // namespace

void WorldKernel::run_ground(const Array &p_vehicles, double p_delta, int64_t p_step, const Vector3 &p_here,
		const Dictionary &p_aim, const Vector3 &p_offset, Object *p_terrain, Object *p_wanted, Object *p_rng,
		const Array &p_consts, Object *p_owner) {
	const GroundNames &n = gnames();
	Ground g;
	ground_setup(g, p_offset, p_terrain, p_consts);
	g.rng = p_rng;
	g.owner = p_owner;
	bool wanted_on = p_wanted != nullptr && bool(p_consts[2]);
	Dictionary classes = p_consts[3];
	Vector2 here_flat(p_here.x, p_here.z);
	for (int64_t i = 0; i < p_vehicles.size(); i++) {
		Dictionary vehicle = p_vehicles[i];
		Vector3 at = vehicle[n.at];
		bool far = double(Vector2(at.x, at.z).distance_to(here_flat)) > GT_FAR;
		int64_t slot = int64_t(vehicle[n.id]) % FAR_STEP;
		if (far && p_step % FAR_STEP != slot) {
			continue;
		}
		if (wanted_on && !bool(vehicle[n.dead])) {
			String kind = vehicle[n.kind];
			vehicle[n.stance] = p_wanted->call(n.stance_m, String(vehicle[n.key]), String(classes[kind]), at);
		} else {
			vehicle.erase(n.stance);
		}
		double delta = p_delta * double(far ? FAR_STEP : 1);
		// _run: a wreck's in the GDScript; a living one's orders, then the drive.
		Node3D *body = Object::cast_to<Node3D>(vehicle[n.body].get_validated_object());
		if (body != nullptr) {
			if (bool(vehicle[n.dead])) {
				p_owner->call(n.run, vehicle, delta);
			} else {
				String order = p_owner->call(n.orders, vehicle);
				drive_vehicle(g, vehicle, delta, order);
			}
		}
		if (!bool(vehicle[n.dead]) && !p_aim.is_empty()) {
			p_owner->call(n.fight, vehicle, p_aim, delta);
		}
	}
}

Array WorldKernel::check_ground_vehicle(Dictionary p_vehicle, double p_delta, const String &p_order, const Vector3 &p_offset,
		Object *p_terrain, const Array &p_consts) {
	Ground g;
	ground_setup(g, p_offset, p_terrain, p_consts);
	g.apply = false;
	drive_vehicle(g, p_vehicle, p_delta, p_order);
	Array out;
	out.append(g.call);
	out.append(g.placed);
	return out;
}

Array WorldKernel::ground_list(const Array &p_vehicles, const Dictionary &p_kinds) {
	const GroundNames &n = gnames();
	Array list;
	for (int64_t i = 0; i < p_vehicles.size(); i++) {
		Dictionary vehicle = p_vehicles[i];
		String kind = vehicle[n.kind];
		if (bool(vehicle[n.dead]) || kind == n.soldier) {
			continue;
		}
		// _target_of.
		Array spec = p_kinds[kind];
		Node3D *body = Object::cast_to<Node3D>(vehicle[n.body].get_validated_object());
		Basis basis = body->get_global_transform().basis;
		Dictionary target;
		target[n.k_id] = vehicle[n.id];
		target[n.k_name] = spec[0];
		target[n.k_position] = body->get_global_position() + basis.get_column(1) * real_t(double(spec[3])) * real_t(0.5);
		target[n.k_velocity] = vehicle[n.velocity];
		target[n.k_health] = vehicle[n.health];
		target[n.k_max_health] = spec[4];
		target[n.k_radius] = double(spec[2]) * 0.5;
		target[n.k_half_length] = double(spec[1]) * 0.5;
		target[n.k_axis] = -basis.get_column(2);
		list.append(target);
	}
	return list;
}

namespace {

// weather.gd WAVES: [length m, angle off the wind, share, phase].
const double WAVES[4][4] = { { 41.0, 0.0, 0.45, 0.0 }, { 27.0, 0.45, 0.25, 1.7 }, { 63.0, -0.35, 0.2, 4.1 }, { 19.0, 0.8, 0.1, 2.6 } };
constexpr double TSUNAMI_WIDTH = 600.0;
constexpr double GD_TAU = 6.2831853071795864769252867666;

struct Waves {
	bool there = false;
	double wind_angle = 0.0;
	double wave_height = 0.0;
	Vector4 phase;
	bool tsunami = false;
	Vector2 centre;
	double radius = 0.0;
	double amp = 0.0;

	void read(bool p_there, double p_wind_angle, double p_wave_height, const Vector4 &p_phase, const Dictionary &p_tsunami) {
		there = p_there;
		wind_angle = p_wind_angle;
		wave_height = p_wave_height;
		phase = p_phase;
		tsunami = !p_tsunami.is_empty();
		if (tsunami) {
			centre = p_tsunami[String("centre")];
			radius = p_tsunami[String("radius")];
			amp = p_tsunami[String("amp")];
		}
	}
	// weather.gd _wave_at (with _tsunami_height).
	double wave_at(const Vector2 &p_xz) const {
		double height = 0.0;
		for (int index = 0; index < 4; index++) {
			double angle = wind_angle + WAVES[index][1];
			Vector2 along(std::cos(angle), std::sin(angle));
			double k = GD_TAU / WAVES[index][0];
			height += wave_height * 0.5 * WAVES[index][2]
					* std::sin(k * double(along.dot(p_xz)) - double(phase[index]) + WAVES[index][3]);
		}
		if (tsunami) {
			double r = p_xz.distance_to(centre);
			double u = (r - radius) / TSUNAMI_WIDTH;
			double behind = (r - radius + 2.2 * TSUNAMI_WIDTH) / TSUNAMI_WIDTH;
			height += amp * (std::exp(-u * u) - 0.35 * std::exp(-behind * behind));
		}
		return height;
	}
	// weather.gd water_height.
	double water_height(const Vector3 &p_world, const Vector3 &p_offset) const {
		if (!there) {
			return LAKE_Y;
		}
		Vector3 map = p_world + p_offset;
		return LAKE_Y + wave_at(Vector2(map.x, map.z));
	}
};

struct BoatNames {
	Variant body = String("body"), at = String("at"), sinking = String("sinking"), kind = String("kind");
	Variant target = String("target"), wait = String("wait"), heading = String("heading"), speed = String("speed");
	Variant tack_time = String("tack_time"), tack = String("tack"), sail = String("sail"), wake = String("wake");
	String fishing = "fishing", sail_kind = "sail", speed_kind = "speed";
	StringName run = "_run", blocked = "_blocked", pick_target = "_pick_target", drop = "_drop", emitting = "emitting";
};

const BoatNames &bnames() {
	static BoatNames n;
	return n;
}

// boats.gd _compass.
double compass(double p_angle) {
	return std::atan2(std::cos(p_angle), -std::sin(p_angle));
}

struct Boats {
	bool apply = true;
	String call;
	Variant placed;
	Variant sail_turn;
	Variant wake_on;
	Waves waves;
	bool weather = false;   // boats.gd's weather is there
	double wind_speed = 0.0;
	const TerrainKernel *terrain = nullptr;
	Vector3 offset;
	Dictionary kinds;
	Object *rng = nullptr;
	Object *owner = nullptr;

	bool stop(const char *p_what) {
		if (apply) {
			return false;
		}
		if (call.is_empty()) {
			call = p_what;
		}
		return true;
	}
	double randf_range(double a, double b) {
		return rng->call(gnames().randf_range, a, b);
	}
};

void boats_setup(Boats &p_b, const Vector3 &p_offset, Object *p_terrain, const Array &p_waves, const Dictionary &p_kinds) {
	p_b.offset = p_offset;
	p_b.terrain = Object::cast_to<TerrainKernel>(p_terrain);
	p_b.waves.read(p_waves[0], p_waves[1], p_waves[2], p_waves[3], p_waves[4]);
	p_b.wind_speed = p_waves[5];
	p_b.weather = p_waves[6];
	p_b.kinds = p_kinds;
}

// boats.gd _run for a boat afloat (not sinking). p_blocked: _blocked's
// answer when checking. False only when checking stopped at a call.
bool run_boat(Boats &p_b, Dictionary p_boat, double p_delta, bool p_blocked) {
	const BoatNames &n = bnames();
	Node3D *body = Object::cast_to<Node3D>(p_boat[n.body].get_validated_object());
	Vector3 at = p_boat[n.at];
	String kind = p_boat[n.kind];
	Array spec = p_b.kinds[kind];
	double top = spec[3];
	Vector3 target = p_boat[n.target];
	Vector2 to_target(double(target.x) - double(at.x), double(target.z) - double(at.z));
	double wanted_speed = top;
	if (double(p_boat[n.wait]) > 0.0) {
		p_boat[n.wait] = double(p_boat[n.wait]) - p_delta;
		wanted_speed = 0.0;
	} else if (double(to_target.length()) < 25.0) {
		if (p_b.stop("_pick_target")) {
			return false;
		}
		if (kind == n.fishing) {
			p_boat[n.wait] = p_b.randf_range(30.0, 90.0);
		}
		p_b.owner->call(n.pick_target, p_boat);
	}
	double want_heading = std::atan2(double(to_target.x), -double(to_target.y));
	if (kind == n.sail_kind && p_b.weather) {
		double from_wind = p_b.waves.wind_angle + GD_PI;
		double wind_heading = compass(from_wind);
		double off = Math::wrapf(want_heading - wind_heading, -GD_PI, GD_PI);
		p_boat[n.tack_time] = double(p_boat[n.tack_time]) - p_delta;
		if (std::fabs(off) < Math::deg_to_rad(45.0)) {
			if (double(p_boat[n.tack_time]) <= 0.0) {
				if (p_b.stop("randf")) {
					return false;
				}
				p_boat[n.tack] = -double(p_boat[n.tack]);
				p_boat[n.tack_time] = p_b.randf_range(40.0, 80.0);
			}
			want_heading = wind_heading + Math::deg_to_rad(50.0) * double(p_boat[n.tack]);
			off = Math::deg_to_rad(50.0);
		}
		double wind = p_b.wind_speed;
		wanted_speed = double(p_boat[n.wait]) <= 0.0
				? clampd(wind * 0.55, 1.0, top) * clampd(std::sin(std::fabs(off)) * 1.1, 0.25, 1.0)
				: 0.0;
	}
	bool blocked = p_b.apply ? bool(p_b.owner->call(n.blocked, p_boat)) : p_blocked;
	if (blocked) {
		wanted_speed = 0.0;
	}
	double turn = Math::wrapf(want_heading - double(p_boat[n.heading]), -GD_PI, GD_PI);
	double turn_rate = kind == n.speed_kind ? 0.35 : 0.15;
	p_boat[n.heading] = double(p_boat[n.heading]) + clampd(turn, -turn_rate * p_delta, turn_rate * p_delta);
	p_boat[n.speed] = Math::move_toward(double(p_boat[n.speed]), wanted_speed, (kind == n.speed_kind ? 3.0 : 0.8) * p_delta);
	double heading = p_boat[n.heading];
	Vector3 forward(std::sin(heading), 0.0, -std::cos(heading));
	Vector3 next = at + forward * real_t(double(p_boat[n.speed])) * real_t(p_delta);
	if (!p_b.terrain->is_lake(next.x, next.z)) {
		if (p_b.stop("_pick_target")) {
			return false;
		}
		p_boat[n.speed] = 0.0;
		p_b.owner->call(n.pick_target, p_boat);
		next = at;
	}
	double length = spec[0];
	double width = spec[1];
	Vector3 world = next - p_b.offset;
	double bow = p_b.waves.water_height(world + forward * real_t(length) * real_t(0.4), p_b.offset);
	double stern = p_b.waves.water_height(world - forward * real_t(length) * real_t(0.4), p_b.offset);
	Vector3 side_vector = forward.cross(Vector3(0, 1, 0));
	double port = p_b.waves.water_height(world - side_vector * real_t(width) * real_t(0.5), p_b.offset);
	double starboard = p_b.waves.water_height(world + side_vector * real_t(width) * real_t(0.5), p_b.offset);
	next.y = (bow + stern + port + starboard) * 0.25 - 0.15;
	double pitch = std::atan2(bow - stern, length * 0.8);
	if (kind == n.speed_kind) {
		pitch += clampd(double(p_boat[n.speed]) / 18.0, 0.0, 1.0) * 0.12;
	}
	double roll = std::atan2(starboard - port, width);
	p_boat[n.at] = next;
	Transform3D made(Basis::from_euler(Vector3(pitch, -heading, roll)), next - p_b.offset);
	if (p_b.apply) {
		body->set_global_transform(made);
	} else {
		p_b.placed = made;
	}
	Variant sail_value = p_boat[n.sail];
	if (sail_value.get_type() != Variant::NIL && p_b.weather) {
		double across = Math::wrapf(compass(p_b.waves.wind_angle) - heading, -GD_PI, GD_PI);
		double turn_to = clampd(-across * 0.5, -1.2, 1.2);
		if (p_b.apply) {
			Node3D *sail = Object::cast_to<Node3D>(sail_value.get_validated_object());
			Vector3 rotation = sail->get_rotation();
			rotation.y = turn_to;
			sail->set_rotation(rotation);
		} else {
			p_b.sail_turn = turn_to;
		}
	}
	Variant wake_value = p_boat[n.wake];
	if (wake_value.get_type() != Variant::NIL) {
		bool on = double(p_boat[n.speed]) > 4.0;
		if (p_b.apply) {
			wake_value.get_validated_object()->set(n.emitting, on);
		} else {
			p_b.wake_on = on;
		}
	}
	return true;
}

} // namespace

double WorldKernel::water_height(const Vector3 &p_world, const Vector3 &p_offset, double p_wind_angle, double p_wave_height,
		const Vector4 &p_wave_phase, const Dictionary &p_tsunami) {
	Waves waves;
	waves.read(true, p_wind_angle, p_wave_height, p_wave_phase, p_tsunami);
	return waves.water_height(p_world, p_offset);
}

void WorldKernel::run_boats(const Array &p_boats, double p_delta, const Vector3 &p_offset, Object *p_terrain, const Array &p_waves,
		const Dictionary &p_kinds, Object *p_rng, Object *p_owner) {
	const BoatNames &n = bnames();
	Boats b;
	boats_setup(b, p_offset, p_terrain, p_waves, p_kinds);
	b.rng = p_rng;
	b.owner = p_owner;
	for (int64_t index = p_boats.size() - 1; index >= 0; index--) {
		Dictionary boat = p_boats[index];
		bool kept;
		if (Object::cast_to<Node3D>(boat[n.body].get_validated_object()) == nullptr) {
			kept = false;
		} else if (bool(boat[n.sinking])) {
			kept = p_owner->call(n.run, boat, p_delta);
		} else {
			kept = run_boat(b, boat, p_delta, false);
		}
		if (!kept) {
			p_owner->call(n.drop, index);
		}
	}
}

Array WorldKernel::check_boat(Dictionary p_boat, double p_delta, bool p_blocked, const Vector3 &p_offset, Object *p_terrain,
		const Array &p_waves, const Dictionary &p_kinds) {
	Boats b;
	boats_setup(b, p_offset, p_terrain, p_waves, p_kinds);
	b.apply = false;
	run_boat(b, p_boat, p_delta, p_blocked);
	Array out;
	out.append(b.call);
	out.append(b.placed);
	out.append(b.sail_turn);
	out.append(b.wake_on);
	return out;
}

namespace {

struct BlimpNames {
	Variant body = String("body"), kind = String("kind"), at = String("at"), heading = String("heading");
	Variant falling = String("falling"), target = String("target"), height = String("height"), climb = String("climb");
	Variant velocity = String("velocity"), pitch = String("pitch"), roll = String("roll"), id = String("id");
	Variant health = String("health");
	StringName fall = "_fall", pick_target = "_pick_target", drop = "_drop";
};

const BlimpNames &blnames() {
	static BlimpNames n;
	return n;
}

// blimps.gd's constants.
constexpr double CLEARANCE = 200.0;
constexpr double BLIMP_TURN_RATE = 3.0;
constexpr double CLIMB_RATE = 4.0;

struct Blimps {
	bool apply = true;
	String call;
	Variant placed;
	const TerrainKernel *terrain = nullptr;
	Vector3 offset;
	Dictionary kinds;
	Object *owner = nullptr;

	double ground(const Vector2 &p_spot) const {   // blimps.gd _ground
		return maxd(terrain->height_at(p_spot.x, p_spot.y), LAKE_Y);
	}
};

// blimps.gd _run for a blimp aloft. False only when checking stopped at a call.
bool run_blimp(Blimps &p_b, Dictionary p_blimp, double p_delta) {
	const BlimpNames &n = blnames();
	Array spec = p_b.kinds[p_blimp[n.kind]];
	Vector3 at = p_blimp[n.at];
	double heading = p_blimp[n.heading];
	Vector2 target = p_blimp[n.target];
	Vector2 to_target = target - Vector2(at.x, at.z);
	if (double(to_target.length()) < 200.0) {
		if (!p_b.apply) {
			p_b.call = "_pick_target";
			return false;
		}
		p_b.owner->call(n.pick_target, p_blimp);
		to_target = Vector2(p_blimp[n.target]) - Vector2(at.x, at.z);
	}
	double want_heading = std::atan2(double(to_target.x), -double(to_target.y));
	double turn = Math::wrapf(want_heading - heading, -GD_PI, GD_PI);
	double rate = Math::deg_to_rad(BLIMP_TURN_RATE) * p_delta;
	heading += clampd(turn, -rate, rate);
	p_blimp[n.heading] = heading;
	Vector3 forward(std::sin(heading), 0.0, -std::cos(heading));
	double speed = spec[4];
	double ground = p_b.ground(Vector2(at.x, at.z));
	const double aheads[3] = { 150.0, 400.0, 800.0 };
	for (double ahead : aheads) {
		Vector3 spot = Vector3(at.x, 0.0, at.z) + forward * real_t(ahead);
		ground = maxd(ground, p_b.ground(Vector2(spot.x, spot.z)));
	}
	double want_y = maxd(ground + CLEARANCE, p_b.ground(Vector2(at.x, at.z)) + double(p_blimp[n.height]));
	double climb = clampd((want_y - double(at.y)) * 0.1, -CLIMB_RATE, CLIMB_RATE);
	p_blimp[n.climb] = Math::move_toward(double(p_blimp[n.climb]), climb, 1.0 * p_delta);
	Vector3 velocity = forward * real_t(speed) + Vector3(0.0, real_t(double(p_blimp[n.climb])), 0.0);
	at += velocity * real_t(p_delta);
	p_blimp[n.at] = at;
	p_blimp[n.velocity] = velocity;
	p_blimp[n.pitch] = lerpd(double(p_blimp[n.pitch]), std::atan2(double(p_blimp[n.climb]), speed), 0.02);
	p_blimp[n.roll] = lerpd(double(p_blimp[n.roll]), clampd(turn, -0.3, 0.3) * 0.3, 0.02);
	Transform3D made(Basis::from_euler(Vector3(double(p_blimp[n.pitch]), -heading, double(p_blimp[n.roll]))), at - p_b.offset);
	if (p_b.apply) {
		Object::cast_to<Node3D>(p_blimp[n.body].get_validated_object())->set_global_transform(made);
	} else {
		p_b.placed = made;
	}
	return true;
}

} // namespace

void WorldKernel::run_blimps(const Array &p_blimps, double p_delta, const Vector3 &p_offset, Object *p_terrain,
		const Dictionary &p_kinds, Object *p_owner) {
	const BlimpNames &n = blnames();
	Blimps b;
	b.terrain = Object::cast_to<TerrainKernel>(p_terrain);
	b.offset = p_offset;
	b.kinds = p_kinds;
	b.owner = p_owner;
	for (int64_t index = p_blimps.size() - 1; index >= 0; index--) {
		Dictionary blimp = p_blimps[index];
		bool kept;
		if (Object::cast_to<Node3D>(blimp[n.body].get_validated_object()) == nullptr) {
			kept = false;
		} else if (bool(blimp[n.falling])) {
			kept = p_owner->call(n.fall, blimp, p_delta);
		} else {
			kept = run_blimp(b, blimp, p_delta);
		}
		if (!kept) {
			p_owner->call(n.drop, index);
		}
	}
}

Array WorldKernel::check_blimp(Dictionary p_blimp, double p_delta, const Vector3 &p_offset, Object *p_terrain,
		const Dictionary &p_kinds) {
	Blimps b;
	b.terrain = Object::cast_to<TerrainKernel>(p_terrain);
	b.offset = p_offset;
	b.kinds = p_kinds;
	b.apply = false;
	run_blimp(b, p_blimp, p_delta);
	Array out;
	out.append(b.call);
	out.append(b.placed);
	return out;
}

Array WorldKernel::blimp_list(const Array &p_blimps, const Dictionary &p_kinds) {
	const BlimpNames &n = blnames();
	const GroundNames &g = gnames();
	Array list;
	for (int64_t i = 0; i < p_blimps.size(); i++) {
		Dictionary blimp = p_blimps[i];
		if (bool(blimp[n.falling])) {
			continue;
		}
		// _target_of.
		Array spec = p_kinds[blimp[n.kind]];
		Node3D *body = Object::cast_to<Node3D>(blimp[n.body].get_validated_object());
		Transform3D xform = body->get_global_transform();
		Dictionary target;
		target[g.k_id] = blimp[n.id];
		target[g.k_name] = spec[0];
		target[g.k_position] = body->get_global_position();
		target[g.k_velocity] = blimp[n.velocity];
		target[g.k_health] = blimp[n.health];
		target[g.k_max_health] = spec[3];
		target[g.k_radius] = double(spec[2]) * 0.5;
		target[g.k_half_length] = double(spec[1]) * 0.5;
		target[g.k_axis] = -xform.basis.get_column(2);
		list.append(target);
	}
	return list;
}

namespace {

struct PlaneNames {
	Variant at = String("at"), target = String("target"), heading = String("heading"), bank = String("bank");
	Variant speed = String("speed"), body = String("body");
	StringName next_destination = "_next_destination", sync = "sync_to_physics";
};

const PlaneNames &pnames() {
	static PlaneNames n;
	return n;
}

// traffic.gd _run_plane. False only when checking stopped at a call.
bool run_plane(Highway &p_h, const TerrainKernel *p_terrain, Dictionary p_plane, double p_delta, Object *p_owner) {
	const PlaneNames &n = pnames();
	Vector3 at = p_plane[n.at];
	Vector3 target = p_plane[n.target];
	Vector2 flat(double(target.x) - double(at.x), double(target.z) - double(at.z));
	if (double(flat.length()) < 900.0) {
		if (!p_h.apply) {
			p_h.call = "_next_destination";
			return false;
		}
		p_owner->call(n.next_destination, p_plane);
		return true;
	}
	double wanted = flat.angle();
	double heading = p_plane[n.heading];
	double turn = clampd(Math::wrapf(wanted - heading, -GD_PI, GD_PI), -Math::deg_to_rad(4.0) * p_delta, Math::deg_to_rad(4.0) * p_delta);
	heading += turn;
	p_plane[n.heading] = heading;
	p_plane[n.bank] = lerpd(double(p_plane[n.bank]), clampd(turn / maxd(p_delta, 0.0001) * 6.0, -0.6, 0.6), 1.0 - std::exp(-p_delta * 2.0));
	double speed = p_plane[n.speed];
	Vector3 forward(std::cos(heading), 0.0, std::sin(heading));
	double climb = clampd(double(target.y) - double(at.y), -6.0, 6.0);
	at += forward * real_t(speed) * real_t(p_delta) + Vector3(0.0, climb * p_delta, 0.0);
	double ground = p_terrain->height_at(at.x, at.z);
	at.y = maxd(at.y, maxd(ground, LAKE_Y) + 120.0);
	p_plane[n.at] = at;
	Vector3 pitch_dir = (forward * real_t(speed) + Vector3(0.0, climb, 0.0)).normalized();
	Basis basis = Basis::looking_at(pitch_dir, Vector3(0, 1, 0)) * Basis(Vector3(0, 0, -1), real_t(double(p_plane[n.bank])));
	Transform3D made(basis, at - p_h.offset);
	if (!p_h.apply) {
		p_h.placed = made;
		return true;
	}
	Node3D *body = Object::cast_to<Node3D>(p_plane[n.body].get_validated_object());
	body->set(n.sync, !p_h.shifted);
	body->set_global_transform(made);
	return true;
}

} // namespace

void WorldKernel::run_planes(const Array &p_planes, double p_delta, int64_t p_tick, bool p_shifted, bool p_have_player,
		const Vector3 &p_player, const Vector3 &p_offset, Object *p_terrain, Object *p_owner) {
	Highway h;
	h.have_player = p_have_player;
	h.player = p_player;
	h.offset = p_offset;
	h.shifted = p_shifted;
	const TerrainKernel *terrain = Object::cast_to<TerrainKernel>(p_terrain);
	for (int64_t index = 0; index < p_planes.size(); index++) {
		Dictionary plane = p_planes[index];
		double step = step_of(h, plane, p_delta, p_tick + index, 1);
		if (step >= 0.0) {
			run_plane(h, terrain, plane, step, p_owner);
		}
	}
}

Array WorldKernel::check_plane(Dictionary p_plane, double p_delta, int64_t p_turn, bool p_shifted, bool p_have_player,
		const Vector3 &p_player, const Vector3 &p_offset, Object *p_terrain) {
	Highway h;
	h.have_player = p_have_player;
	h.player = p_player;
	h.offset = p_offset;
	h.shifted = p_shifted;
	h.apply = false;
	double step = step_of(h, p_plane, p_delta, p_turn, 1);
	if (step >= 0.0) {
		run_plane(h, Object::cast_to<TerrainKernel>(p_terrain), p_plane, step, nullptr);
	}
	Array out;
	out.append(step);
	out.append(h.call);
	out.append(h.placed);
	return out;
}

namespace {

struct BirdNames {
	Variant home = String("home"), owed = String("owed"), distance = String("distance"), species = String("species");
	Variant state = String("state"), timer = String("timer"), birds = String("birds"), phase = String("phase");
	Variant flee = String("flee"), motion = String("motion"), at = String("at"), velocity = String("velocity");
	Variant flee_dir = String("flee_dir"), mode = String("mode"), hidden = String("hidden"), length = String("length");
	Variant target = String("target"), flying = String("flying"), angle = String("angle"), index = String("index");
	Variant height = String("height"), node = String("node"), yaw = String("yaw"), wings = String("wings");
	Variant shape = String("shape");
	String flit = "flit", flock = "flock", goose = "goose", float_ = "float", soar = "soar", dive = "dive", wade = "wade";
	String swoop = "swoop", hover = "hover", fly = "fly", perch = "perch", circle = "circle", swim = "swim", climb = "climb";
	String stand = "stand", water = "water", western_grebe = "western_grebe", rough_legged_hawk = "rough_legged_hawk";
	String raptor = "raptor", crow = "crow", hummer = "hummer";
	StringName habitat_at = "habitat_at", suits = "_suits", visible = "visible";
};

const BirdNames &birdn() {
	static BirdNames n;
	return n;
}

// birds.gd's constants.
constexpr double NEAR_EVERY_FRAME = 300.0;
constexpr double WINGS_SEEN = 450.0;
constexpr double FAR_DRAWN = 1500.0;

struct Birds {
	bool apply = true;
	String call;
	Array placed;            // check mode: what _place would set, bird by bird
	const TerrainKernel *terrain = nullptr;
	Object *rng = nullptr;
	Object *owner = nullptr;
	double clock = 0.0;
	Vector3 offset;
	Dictionary species_data;
	bool weather = false;
	Waves waves;

	// A random number or a call into birds.gd: false when checking (noted).
	bool may(const char *p_what) {
		if (apply) {
			return true;
		}
		if (call.is_empty()) {
			call = p_what;
		}
		return false;
	}
	double randf() {
		return rng->call(gnames().randf);
	}
	double randf_range(double a, double b) {
		return rng->call(gnames().randf_range, a, b);
	}
	double ground_y(double p_x, double p_z) const {   // _ground_y
		double ground = terrain->height_at(p_x, p_z);
		return terrain->is_lake(p_x, p_z) ? maxd(ground, LAKE_Y) : ground;
	}
	double water_y(const Vector3 &p_map) const {   // _water_y
		if (!weather) {
			return LAKE_Y;
		}
		return waves.water_height(p_map - offset, offset) + double(offset.y);
	}
};

// _fly_to.
bool fly_to(Dictionary p_bird, const Vector3 &p_target, double p_speed, double p_delta) {
	const BirdNames &n = birdn();
	Vector3 at = p_bird[n.at];
	Vector3 off = p_target - at;
	double step = p_speed * p_delta;
	if (double(off.length()) <= step) {
		p_bird[n.velocity] = off / real_t(maxd(p_delta, 0.0001));
		p_bird[n.at] = p_target;
		return true;
	}
	Vector3 wanted = off.normalized() * real_t(p_speed);
	p_bird[n.velocity] = Vector3(p_bird[n.velocity]).lerp(wanted, real_t(clampd(p_delta * 3.0, 0.0, 1.0)));
	p_bird[n.at] = at + Vector3(p_bird[n.velocity]) * real_t(p_delta);
	return false;
}

// Each move stops (false) when checking reaches a random number or a call.
bool move_flee(Birds &p_b, Dictionary p_bird, double p_delta) {
	const BirdNames &n = birdn();
	p_bird[n.flee] = double(p_bird[n.flee]) - p_delta;
	Vector3 away = p_bird[n.flee_dir];
	p_bird[n.mode] = n.fly;
	p_bird[n.velocity] = Vector3(p_bird[n.velocity]).lerp(away * real_t(16.0), real_t(clampd(p_delta * 4.0, 0.0, 1.0)));
	p_bird[n.at] = Vector3(p_bird[n.at]) + Vector3(p_bird[n.velocity]) * real_t(p_delta);
	p_bird[n.hidden] = 0.0;
	if (double(p_bird[n.flee]) <= 0.0) {
		String motion = p_bird[n.motion];
		p_bird[n.mode] = (motion == n.flit || motion == n.flock) ? n.perch : n.circle;
		if (!p_b.may("randf")) {
			return false;
		}
		p_bird[n.timer] = p_b.randf_range(1.0, 4.0);
	}
	return true;
}

bool move_float(Birds &p_b, Dictionary p_bird, Dictionary p_group, double p_delta);

bool move_flit(Birds &p_b, Dictionary p_bird, Dictionary p_group, double p_delta) {
	const BirdNames &n = birdn();
	Vector3 home = p_group[n.home];
	String motion = p_bird[n.motion];
	double reach = motion == n.flit ? 50.0 : 120.0;
	double speed = clampd(double(p_bird[n.length]) * 40.0, 6.0, 12.0);
	if (String(p_bird[n.mode]) == n.perch) {
		p_bird[n.velocity] = Vector3();
		p_bird[n.timer] = double(p_bird[n.timer]) - p_delta;
		if (double(p_bird[n.timer]) <= 0.0) {
			if (!p_b.may("randf")) {
				return false;
			}
			// One at a time, in the GDScript's order (C++ leaves the order of arguments open).
			double rx = p_b.randf_range(-reach, reach);
			double rz = p_b.randf_range(-reach, reach);
			Vector3 target = home + Vector3(rx, 0.0, rz);
			if (motion == n.flock) {
				Dictionary shared = p_group[n.state];
				if (double(shared[n.timer]) <= 0.0 || !shared.has(n.target)) {
					shared[n.target] = target;
					shared[n.timer] = p_b.randf_range(6.0, 14.0);
				}
				double fx = p_b.randf_range(-6.0, 6.0);
				double fz = p_b.randf_range(-6.0, 6.0);
				target = Vector3(shared[n.target]) + Vector3(fx, 0.0, fz);
			}
			double ground = p_b.ground_y(target.x, target.z);
			bool perch_high = p_b.randf() < 0.55 && String(p_b.owner->call(n.habitat_at, target.x, target.z)) != n.water;
			target.y = ground + (perch_high ? p_b.randf_range(4.0, 16.0) : 0.05);
			if (p_b.terrain->is_lake(target.x, target.z)) {
				target.y = maxd(target.y, LAKE_Y + 2.0);
			}
			p_bird[n.target] = target;
			p_bird[n.mode] = n.fly;
		}
	} else {
		Vector3 target = p_bird[n.target];
		Vector3 at = p_bird[n.at];
		double lift = mind(double(at.distance_to(target)) * 0.25, 10.0);
		if (fly_to(p_bird, target + Vector3(0.0, lift * 0.3, 0.0), speed, p_delta)) {
			p_bird[n.mode] = n.perch;
			if (!p_b.may("randf")) {
				return false;
			}
			p_bird[n.timer] = p_b.randf_range(2.0, 9.0);
		}
	}
	return true;
}

bool move_goose(Birds &p_b, Dictionary p_bird, Dictionary p_group, double p_delta) {
	const BirdNames &n = birdn();
	Dictionary state = p_group[n.state];
	Vector3 home = p_group[n.home];
	if (!bool(state[n.flying]) && double(state[n.timer]) <= 0.0) {
		if (!p_b.may("randf")) {
			return false;
		}
		state[n.flying] = true;
		state[n.timer] = p_b.randf_range(20.0, 35.0);
		state[n.angle] = p_b.randf() * GD_TAU;
	} else if (bool(state[n.flying]) && double(state[n.timer]) <= 0.0) {
		if (!p_b.may("randf")) {
			return false;
		}
		state[n.flying] = false;
		state[n.timer] = p_b.randf_range(30.0, 70.0);
	}
	if (bool(state[n.flying])) {
		state[n.angle] = double(state[n.angle]) + p_delta * 0.05 / maxd(double(Array(p_group[n.birds]).size()), 1.0);
		double angle = state[n.angle];
		double radius = 400.0;
		Vector3 lead = home + Vector3(std::cos(angle) * radius, 0.0, std::sin(angle) * radius);
		lead.y = maxd(p_b.ground_y(lead.x, lead.z), LAKE_Y) + 60.0;
		Vector3 heading(-std::sin(angle), 0.0, std::cos(angle));
		Vector3 side = heading.cross(Vector3(0, 1, 0));
		int64_t index = p_bird[n.index];
		double rank = double((index + 1) >> 1);
		double flank = index % 2 == 0 ? -1.0 : 1.0;
		Vector3 place = lead - heading * real_t(rank) * real_t(3.0) + side * real_t(flank) * real_t(rank) * real_t(2.6);
		fly_to(p_bird, place, 18.0, p_delta);
		p_bird[n.mode] = n.fly;
		return true;
	}
	return move_float(p_b, p_bird, p_group, p_delta);
}

bool move_float(Birds &p_b, Dictionary p_bird, Dictionary p_group, double p_delta) {
	const BirdNames &n = birdn();
	Vector3 home = p_group[n.home];
	Vector3 at = p_bird[n.at];
	if (String(p_bird[n.mode]) == n.fly && !p_b.terrain->is_lake(at.x, at.z)) {
		fly_to(p_bird, Vector3(home.x, p_b.water_y(home) + 1.0, home.z), 14.0, p_delta);
		if (double(Vector2(at.x, at.z).distance_to(Vector2(home.x, home.z))) < 6.0) {
			p_bird[n.mode] = n.swim;
		}
		return true;
	}
	p_bird[n.mode] = n.swim;
	p_bird[n.timer] = double(p_bird[n.timer]) - p_delta;
	if (double(p_bird[n.timer]) <= 0.0) {
		if (!p_b.may("randf")) {
			return false;
		}
		p_bird[n.timer] = p_b.randf_range(4.0, 12.0);
		double wx = p_b.randf_range(-30.0, 30.0);
		double wz = p_b.randf_range(-30.0, 30.0);
		Vector3 wander = home + Vector3(wx, 0.0, wz);
		if (p_b.terrain->is_lake(wander.x, wander.z)) {
			p_bird[n.target] = wander;
		}
		if (String(p_bird[n.species]) == n.western_grebe && p_b.randf() < 0.3) {
			p_bird[n.hidden] = p_b.randf_range(4.0, 9.0);
		}
	}
	Vector3 target = p_bird[n.target];
	Vector3 flat(double(target.x) - double(at.x), 0.0, double(target.z) - double(at.z));
	Vector3 velocity = double(flat.length()) > 0.3 ? flat.normalized() * real_t(mind(flat.length(), 0.7)) : Vector3();
	p_bird[n.velocity] = velocity;
	at += velocity * real_t(p_delta);
	at.y = p_b.water_y(at) - double(p_bird[n.length]) * 0.05;
	p_bird[n.at] = at;
	p_bird[n.hidden] = maxd(double(p_bird[n.hidden]) - p_delta, 0.0);
	return true;
}

bool move_soar(Birds &p_b, Dictionary p_bird, Dictionary p_group, double p_delta, bool p_dives) {
	const BirdNames &n = birdn();
	Vector3 home = p_group[n.home];
	Vector3 at = p_bird[n.at];
	String mode = p_bird[n.mode];
	if (mode == n.dive) {
		double surface = maxd(p_b.water_y(at), p_b.ground_y(at.x, at.z));
		if (fly_to(p_bird, Vector3(at.x, surface + 0.3, at.z), 26.0, p_delta)) {
			p_bird[n.mode] = n.climb;
		}
		return true;
	}
	if (mode == n.hover) {
		p_bird[n.velocity] = Vector3();
		p_bird[n.timer] = double(p_bird[n.timer]) - p_delta;
		if (double(p_bird[n.timer]) <= 0.0) {
			p_bird[n.mode] = n.dive;
		}
		return true;
	}
	if (mode == n.climb) {
		Vector3 up = at + Vector3(0.0, 2.0, 0.0);
		fly_to(p_bird, up, 8.0, p_delta);
		if (double(at.y) > p_b.ground_y(at.x, at.z) + double(p_bird[n.height]) * 0.6) {
			p_bird[n.mode] = n.circle;
		}
		return true;
	}
	p_bird[n.mode] = n.circle;
	double radius = !p_dives ? 140.0 : 70.0;
	double height = !p_dives ? double(p_bird[n.height]) : 35.0 + double(int64_t(p_bird[n.index])) * 8.0;
	p_bird[n.angle] = double(p_bird[n.angle]) + p_delta * 11.0 / radius;
	double angle = p_bird[n.angle];
	double index = double(int64_t(p_bird[n.index]));
	Vector3 centre = home + Vector3(std::sin(p_b.clock * 0.01 + index) * 80.0, 0.0, std::cos(p_b.clock * 0.013) * 80.0);
	Vector3 target = centre + Vector3(std::cos(angle) * radius, 0.0, std::sin(angle) * radius);
	target.y = maxd(p_b.ground_y(target.x, target.z), LAKE_Y) + height;
	fly_to(p_bird, target, 13.0, p_delta);
	if (p_dives) {
		p_bird[n.timer] = double(p_bird[n.timer]) - p_delta;
		if (double(p_bird[n.timer]) <= 0.0) {
			if (!p_b.may("randf")) {
				return false;
			}
			p_bird[n.timer] = p_b.randf_range(18.0, 40.0);
			bool below_water = p_b.terrain->is_lake(at.x, at.z) || String(p_bird[n.species]) == n.rough_legged_hawk;
			if (below_water) {
				p_bird[n.mode] = n.hover;
				p_bird[n.timer] = 2.5;
			}
		}
	}
	return true;
}

bool move_wade(Birds &p_b, Dictionary p_bird, Dictionary p_group, double p_delta) {
	const BirdNames &n = birdn();
	Vector3 home = p_group[n.home];
	Vector3 at = p_bird[n.at];
	p_bird[n.timer] = double(p_bird[n.timer]) - p_delta;
	if (String(p_bird[n.mode]) == n.fly) {
		if (fly_to(p_bird, p_bird[n.target], 9.0, p_delta)) {
			p_bird[n.mode] = n.stand;
			p_group[n.home] = p_bird[n.target];
		}
		return true;
	}
	p_bird[n.mode] = n.stand;
	if (double(p_bird[n.timer]) <= 0.0) {
		if (!p_b.may("randf")) {
			return false;
		}
		p_bird[n.timer] = p_b.randf_range(40.0, 90.0);
		Variant species = p_b.species_data[p_bird[n.species]];
		for (int attempt = 0; attempt < 8; attempt++) {
			double sx = p_b.randf_range(-150.0, 150.0);
			double sz = p_b.randf_range(-150.0, 150.0);
			Vector3 spot = home + Vector3(sx, 0.0, sz);
			if (bool(p_b.owner->call(n.suits, species, spot.x, spot.z))) {
				spot.y = p_b.ground_y(spot.x, spot.z) + 0.02;
				p_bird[n.target] = spot;
				p_bird[n.mode] = n.fly;
				return true;
			}
		}
	}
	Vector3 step = Vector3(std::sin(double(p_bird[n.phase]) * 0.2), 0.0, std::cos(double(p_bird[n.phase]) * 0.17)) * real_t(0.15);
	at += step * real_t(p_delta);
	at.y = p_b.ground_y(at.x, at.z) + 0.02;
	p_bird[n.velocity] = step;
	p_bird[n.at] = at;
	return true;
}

bool move_swoop(Birds &p_b, Dictionary p_bird, Dictionary p_group, double p_delta) {
	const BirdNames &n = birdn();
	Vector3 home = p_group[n.home];
	double phase = p_bird[n.phase];
	double index = double(int64_t(p_bird[n.index]));
	Vector3 target = home + Vector3(std::sin(phase * 0.6 + index) * 60.0 + std::sin(phase * 1.7 + index * 2.0) * 15.0, 0.0,
			std::cos(phase * 0.5 + index * 1.3) * 60.0);
	target.y = maxd(p_b.water_y(target), p_b.ground_y(target.x, target.z)) + 2.0 + std::sin(phase * 2.3 + index) * 1.5;
	p_bird[n.mode] = n.fly;
	fly_to(p_bird, target, 11.0, p_delta);
	return true;
}

bool move_hover(Birds &p_b, Dictionary p_bird, Dictionary p_group, double p_delta) {
	const BirdNames &n = birdn();
	Vector3 home = p_group[n.home];
	p_bird[n.timer] = double(p_bird[n.timer]) - p_delta;
	if (double(p_bird[n.timer]) <= 0.0) {
		if (!p_b.may("randf")) {
			return false;
		}
		p_bird[n.timer] = p_b.randf_range(0.6, 2.5);
		double sx = p_b.randf_range(-4.0, 4.0);
		double sz = p_b.randf_range(-4.0, 4.0);
		Vector3 spot = home + Vector3(sx, 0.0, sz);
		double ground = p_b.ground_y(spot.x, spot.z);
		spot.y = ground + p_b.randf_range(1.0, 3.0);
		p_bird[n.target] = spot;
	}
	p_bird[n.mode] = n.fly;
	fly_to(p_bird, p_bird[n.target], 9.0, p_delta);
	return true;
}

// _place.
void place_bird(Birds &p_b, Dictionary p_bird, const Dictionary &p_species, double p_distance) {
	const BirdNames &n = birdn();
	Node3D *node = Object::cast_to<Node3D>(p_bird[n.node].get_validated_object());
	if (node == nullptr) {
		return;
	}
	Vector3 at = p_bird[n.at];
	Vector3 velocity = p_bird[n.velocity];
	String mode = p_bird[n.mode];
	Vector3 flat(velocity.x, 0.0, velocity.z);
	if (double(flat.length()) > 0.05) {
		p_bird[n.yaw] = std::atan2(-double(flat.x), -double(flat.z));
	}
	double yaw = p_bird.get(n.yaw, 0.0);
	double pitch = 0.0;
	if (double(velocity.length()) > 0.5 && mode != n.swim) {
		pitch = clampd(std::atan2(double(velocity.y), maxd(flat.length(), 0.1)), -0.9, 0.9) * 0.6;
	}
	bool visible = double(p_bird[n.hidden]) <= 0.0 && p_distance < FAR_DRAWN;
	Array record;
	if (p_b.apply) {
		node->set_visible(visible);
	} else {
		record.append(visible);
	}
	if (!visible) {
		if (!p_b.apply) {
			record.append(Variant());
			record.append(Array());
			p_b.placed.append(record);
		}
		return;
	}
	Transform3D made(Basis::from_euler(Vector3(pitch, yaw, 0.0)), at - p_b.offset);
	if (p_b.apply) {
		node->set_global_transform(made);
	} else {
		record.append(made);
	}
	Array poses;
	if (p_distance <= WINGS_SEEN) {
		Array wings = p_bird[n.wings];
		double phase = p_bird[n.phase];
		String shape = p_species[n.shape];
		double beat = 0.0;
		bool fold = false;
		if (mode == n.perch || mode == n.swim || mode == n.stand) {
			fold = true;
		} else if (mode == n.circle) {
			beat = (shape == n.raptor || shape == n.crow) ? 0.15 + 0.1 * std::sin(phase * 1.1) : std::sin(phase * 8.0) * 0.6;
		} else if (mode == n.hover) {
			beat = std::sin(phase * (shape == n.hummer ? 60.0 : 14.0)) * 0.7;
		} else {
			double rate = clampd(2.5 / std::sqrt(double(p_bird[n.length])), 3.0, 60.0);
			if (shape == n.hummer) {
				rate = 60.0;
			}
			beat = std::sin(phase * rate) * 0.75;
		}
		for (int64_t index = 0; index < wings.size(); index++) {
			double side = index == 0 ? -1.0 : 1.0;
			Vector3 rotation = fold ? Vector3(0.0, -side * 1.35, side * 0.35) : Vector3(0.0, 0.0, side * beat);
			Vector3 scale = fold ? Vector3(0.55, 1.0, 1.0) : Vector3(1, 1, 1);
			if (p_b.apply) {
				Node3D *pivot = Object::cast_to<Node3D>(wings[index].get_validated_object());
				pivot->set_rotation(rotation);
				pivot->set_scale(scale);
			} else {
				poses.append(rotation);
				poses.append(scale);
			}
		}
	}
	if (!p_b.apply) {
		record.append(poses);
		p_b.placed.append(record);
	}
}

// _run_group. False when checking stopped.
bool run_group(Birds &p_b, Dictionary p_group, double p_delta) {
	const BirdNames &n = birdn();
	Dictionary species = p_b.species_data[p_group[n.species]];
	Dictionary state = p_group[n.state];
	state[n.timer] = double(state[n.timer]) - p_delta;
	Array birds = p_group[n.birds];
	double distance = p_group.get(n.distance, 0.0);
	for (int64_t i = 0; i < birds.size(); i++) {
		Dictionary bird = birds[i];
		bird[n.phase] = double(bird[n.phase]) + p_delta;
		bool going = true;
		if (double(bird[n.flee]) > 0.0) {
			going = move_flee(p_b, bird, p_delta);
		} else {
			String motion = bird[n.motion];
			if (motion == n.flit || motion == n.flock) {
				going = move_flit(p_b, bird, p_group, p_delta);
			} else if (motion == n.goose) {
				going = move_goose(p_b, bird, p_group, p_delta);
			} else if (motion == n.float_) {
				going = move_float(p_b, bird, p_group, p_delta);
			} else if (motion == n.soar) {
				going = move_soar(p_b, bird, p_group, p_delta, false);
			} else if (motion == n.dive) {
				going = move_soar(p_b, bird, p_group, p_delta, true);
			} else if (motion == n.wade) {
				going = move_wade(p_b, bird, p_group, p_delta);
			} else if (motion == n.swoop) {
				going = move_swoop(p_b, bird, p_group, p_delta);
			} else if (motion == n.hover) {
				going = move_hover(p_b, bird, p_group, p_delta);
			}
		}
		if (!going) {
			return false;
		}
		place_bird(p_b, bird, species, distance);
	}
	return true;
}

void birds_setup(Birds &p_b, const Array &p_state, Object *p_terrain) {
	p_b.terrain = Object::cast_to<TerrainKernel>(p_terrain);
	p_b.clock = p_state[2];
	p_b.offset = p_state[3];
	p_b.species_data = p_state[4];
	Array waves = p_state[5];
	p_b.weather = !waves.is_empty();
	if (p_b.weather) {
		p_b.waves.read(waves[0], waves[1], waves[2], waves[3], waves[4]);
	}
}

} // namespace

void WorldKernel::run_birds(const Array &p_groups, double p_delta, const Array &p_state, Object *p_terrain, Object *p_rng,
		Object *p_owner) {
	const BirdNames &n = birdn();
	Birds b;
	birds_setup(b, p_state, p_terrain);
	b.rng = p_rng;
	b.owner = p_owner;
	int64_t frame = p_state[0];
	Vector3 eye = p_state[1];
	for (int64_t index = 0; index < p_groups.size(); index++) {
		Dictionary group = p_groups[index];
		Vector3 home = group[n.home];
		double distance = Vector2(double(home.x) - double(eye.x), double(home.z) - double(eye.z)).length();
		int64_t every = distance < NEAR_EVERY_FRAME ? 1 : (distance < 900.0 ? 3 : 6);
		group[n.owed] = double(group.get(n.owed, 0.0)) + p_delta;
		if ((frame + index) % every != 0) {
			continue;
		}
		group[n.distance] = distance;
		run_group(b, group, double(group[n.owed]));
		group[n.owed] = 0.0;
	}
}

Array WorldKernel::check_bird_group(Dictionary p_group, double p_delta, const Array &p_state, Object *p_terrain) {
	Birds b;
	birds_setup(b, p_state, p_terrain);
	b.apply = false;
	run_group(b, p_group, p_delta);
	Array out;
	out.append(b.call);
	out.append(b.placed);
	return out;
}

void WorldKernel::_bind_methods() {
	ClassDB::bind_method(D_METHOD("flush_lamps"), &WorldKernel::flush_lamps);
	ClassDB::bind_method(D_METHOD("run_lamps", "cars", "fast", "highways", "here", "night", "delta", "sorting", "apply", "owner"),
			&WorldKernel::run_lamps);
	ClassDB::bind_method(D_METHOD("run_highway", "fast", "delta", "tick", "shifted", "have_player", "player", "offset", "highways", "owner"),
			&WorldKernel::run_highway);
	ClassDB::bind_method(D_METHOD("check_highway_car", "car", "delta", "turn", "shifted", "have_player", "player", "offset", "highways"),
			&WorldKernel::check_highway_car);
	ClassDB::bind_method(D_METHOD("run_ground", "vehicles", "delta", "step", "here", "aim", "offset", "terrain", "wanted", "rng",
								 "consts", "owner"),
			&WorldKernel::run_ground);
	ClassDB::bind_method(D_METHOD("check_ground_vehicle", "vehicle", "delta", "order", "offset", "terrain", "consts"),
			&WorldKernel::check_ground_vehicle);
	ClassDB::bind_method(D_METHOD("ground_list", "vehicles", "kinds"), &WorldKernel::ground_list);
	ClassDB::bind_method(D_METHOD("water_height", "world", "offset", "wind_angle", "wave_height", "wave_phase", "tsunami"),
			&WorldKernel::water_height);
	ClassDB::bind_method(D_METHOD("run_boats", "boats", "delta", "offset", "terrain", "waves", "kinds", "rng", "owner"),
			&WorldKernel::run_boats);
	ClassDB::bind_method(D_METHOD("check_boat", "boat", "delta", "blocked", "offset", "terrain", "waves", "kinds"),
			&WorldKernel::check_boat);
	ClassDB::bind_method(D_METHOD("run_blimps", "blimps", "delta", "offset", "terrain", "kinds", "owner"), &WorldKernel::run_blimps);
	ClassDB::bind_method(D_METHOD("check_blimp", "blimp", "delta", "offset", "terrain", "kinds"), &WorldKernel::check_blimp);
	ClassDB::bind_method(D_METHOD("blimp_list", "blimps", "kinds"), &WorldKernel::blimp_list);
	ClassDB::bind_method(D_METHOD("run_planes", "planes", "delta", "tick", "shifted", "have_player", "player", "offset", "terrain",
								 "owner"),
			&WorldKernel::run_planes);
	ClassDB::bind_method(D_METHOD("check_plane", "plane", "delta", "turn", "shifted", "have_player", "player", "offset", "terrain"),
			&WorldKernel::check_plane);
	ClassDB::bind_method(D_METHOD("run_birds", "groups", "delta", "state", "terrain", "rng", "owner"), &WorldKernel::run_birds);
	ClassDB::bind_method(D_METHOD("check_bird_group", "group", "delta", "state", "terrain"), &WorldKernel::check_bird_group);
	ClassDB::bind_method(D_METHOD("run_town", "cars", "segs", "delta", "shifted", "here", "tick", "owner"), &WorldKernel::run_town);
	ClassDB::bind_method(D_METHOD("check_town_car", "car", "segs", "delta", "shifted", "here", "turn"), &WorldKernel::check_town_car);
}

} // namespace iw
