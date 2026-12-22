#include "world_kernel.h"

#include <godot_cpp/classes/node.hpp>
#include <godot_cpp/classes/node3d.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/utility_functions.hpp>

#include <cmath>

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
	auto lamp = [&](Node3D *p_node, bool p_braking, int64_t p_signal) {
		Variant node = p_node;
		double blink = double(p_node->get(n.blink)) + p_delta;
		bool on = p_signal != 0 && std::fmod(blink * BLINK, 1.0) < 0.5;
		Dictionary shown = p_node->get(n.shown);
		bool needed = bool(shown.get(n.k_braking, false)) != p_braking || int64_t(shown.get(n.k_signal, 0)) != p_signal
				|| bool(shown.get(n.k_on, false)) != on || bool(shown.get(n.k_head, false)) != p_night;
		if (!p_apply) {
			Array entry;
			entry.append(node);
			entry.append(p_braking);
			entry.append(p_signal);
			entry.append(needed);
			out.append(entry);
			return;
		}
		p_node->set(n.p_braking, p_braking);
		p_node->set(n.signal_side, p_signal);
		p_node->set(n.headlights, p_night);
		if (needed) {
			p_node->call(n.update, p_delta);
		} else {
			p_node->set(n.blink, blink);
		}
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
	return out;
}

void WorldKernel::_bind_methods() {
	ClassDB::bind_method(D_METHOD("run_lamps", "cars", "fast", "highways", "here", "night", "delta", "sorting", "apply", "owner"),
			&WorldKernel::run_lamps);
}

} // namespace iw
