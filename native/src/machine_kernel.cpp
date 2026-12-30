#include "machine_kernel.h"
#include "terrain_kernel.h"
#include "links.h"

#include <godot_cpp/classes/engine.hpp>
#include <godot_cpp/classes/rigid_body3d.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/rid.hpp>
#include <godot_cpp/core/math.hpp>
#include <godot_cpp/variant/basis.hpp>
#include <godot_cpp/variant/transform3d.hpp>

#include <godot_cpp/classes/physics_server3d.hpp>
#include <godot_cpp/variant/aabb.hpp>
#include <godot_cpp/variant/vector3i.hpp>
#include <unordered_map>
#include <vector>
#include <algorithm>
#include <cmath>

using namespace godot;

namespace iw {

namespace {

struct InputNames {
	Variant key = String("key"), second_key = String("second_key"), toggle = String("toggle"), pulse = String("pulse");
	Variant was_down = String("was_down"), latched = String("latched"), pressed = String("pressed"), two_keys = String("two_keys");
	Variant value = String("value"), button = String("button"), mode = String("mode"), x = String("x"), y = String("y");
	String toggle_mode = "Toggle", pulse_mode = "Pulse";
	StringName is_key_pressed = "is_key_pressed", is_mouse_button_pressed = "is_mouse_button_pressed";
};

const InputNames &inames() {
	static InputNames n;
	return n;
}

constexpr int64_t KEY_NONE = 0;

double clampd(double v, double lo, double hi) {
	return v < lo ? lo : (v > hi ? hi : v);   // Godot's clampf
}

double maxd(double a, double b) {
	return a > b ? a : b;   // Godot's maxf
}

struct SensorNames {
	Variant type = String("type"), props = String("props"), body = String("body"), place = String("place");
	Variant speed = String("speed"), forward = String("forward"), sideways = String("sideways"), upward = String("upward");
	Variant altitude = String("altitude"), pitch = String("pitch"), roll = String("roll"), yaw = String("yaw");
	Variant pitch_rate = String("pitch_rate"), roll_rate = String("roll_rate"), yaw_rate = String("yaw_rate");
	String speed_sensor = "speed_sensor", altitude_sensor = "altitude_sensor", attitude_sensor = "attitude_sensor";
	String distance_sensor = "distance_sensor", impact_detector = "impact_detector";
	Variant distance = String("distance"), range = String("range"), position = String("position");
	StringName records = "_records", dead = "_dead", pieces = "_pieces", outputs = "_outputs", run_sensor = "_run_sensor";
};

const SensorNames &snames() {
	static SensorNames n;
	return n;
}

constexpr int64_t PIECES = 8;           // spawner.gd
constexpr double BASE_ELEVATION = 901.00; // map_info.gd
constexpr double RAD_TO_DEG = 180.0 / 3.1415926535897932384626433833;

} // namespace

// aero_kernel.cpp: weather.gd wind_at from Weather.native_state().
Vector3 wind_at(const Vector3 &p_world, const Array &p_weather);

// logic.gd _distance: metres from the sensor's face to the first thing in
// front of it, out to p_reach: a ray at the world and the bodies, then the
// ground and the lake along the line (_under_ground), as the GDScript.
double MachineKernel::distance(RigidBody3D *p_body, const Transform3D &p_frame, double p_reach, Object *p_owner, Object *p_terrain,
		const Vector3 &p_offset) {
	static const StringName get_world_3d = "get_world_3d", direct_space_state = "direct_space_state", intersect_ray = "intersect_ray",
			ground_at = "ground_at", from = "from", to = "to", collision_mask = "collision_mask", exclude = "exclude",
			native = "_native";
	const SensorNames &n = snames();
	Vector3 forward = -p_frame.basis.get_column(2).normalized();
	Vector3 start = p_frame.origin;
	Vector3 end = start + forward * (real_t)p_reach;
	double nearest = p_reach;
	Variant keep = ClassDB::instantiate("PhysicsRayQueryParameters3D");
	Object *query = keep;
	query->set(from, start);
	query->set(to, end);
	query->set(collision_mask, 1 | 4);   // Units.LAYER_WORLD | Units.LAYER_BODIES
	Array excluded;
	excluded.append(p_body->get_rid());
	query->set(exclude, excluded);
	Variant world_v = p_owner->call(get_world_3d);
	Object *space = Variant(world_v.get_validated_object()->get(direct_space_state)).get_validated_object();
	Dictionary hit = space->call(intersect_ray, keep);
	if (!hit.is_empty()) {
		nearest = start.distance_to(hit[n.position]);
	}
	if (p_terrain == nullptr) {
		return nearest;
	}
	TerrainKernel *heights = Object::cast_to<TerrainKernel>(Variant(p_terrain->get(native)).get_validated_object());
	auto under_ground = [&](const Vector3 &p_point) -> bool {
		// logic.gd _under_ground with terrain.gd ground_at
		if ((double)p_point.y < -20.40) {   // MapInfo.LAKE_Y
			return true;
		}
		double ground;
		if (heights != nullptr) {
			Vector3 map = p_point + p_offset;
			ground = heights->height_at(map.x, map.z);
		} else {
			ground = p_terrain->call(ground_at, p_point);
		}
		return (double)p_point.y < ground;
	};
	double travel = nearest < p_reach ? nearest : p_reach;   // minf
	int64_t steps = (int64_t)std::ceil(travel / 2.0);
	steps = steps < 1 ? 1 : (steps > 40 ? 40 : steps);
	double above = 0.0;
	for (int64_t step = 1; step <= steps; step++) {
		double along = travel * double(step) / double(steps);
		if (under_ground(start + forward * (real_t)along)) {
			double below = along;
			while (below - above > 0.05) {
				double middle = (above + below) * 0.5;
				if (under_ground(start + forward * (real_t)middle)) {
					below = middle;
				} else {
					above = middle;
				}
			}
			nearest = below;
			break;
		}
		above = along;
	}
	return nearest;
}

Array MachineKernel::run_sensors(const Array &p_sensors, Object *p_spawner, Object *p_owner, double p_delta, const Array &p_weather,
		const Vector3 &p_offset, bool p_apply, Object *p_terrain) {
	const SensorNames &n = snames();
	Array out;
	Dictionary records = p_spawner->get(n.records);
	Dictionary dead = p_spawner->get(n.dead);
	Dictionary pieces = p_spawner->get(n.pieces);
	Dictionary outputs = p_spawner->get(n.outputs);
	auto put = [&](Dictionary p_out, int64_t p_uid, const Variant &p_key, double p_value) {
		if (p_apply) {
			p_out[p_key] = p_value;
		} else {
			out.append(p_uid);
			out.append(p_key);
			out.append(p_value);
		}
	};
	for (int64_t i = 0; i < p_sensors.size(); i++) {
		int64_t uid = p_sensors[i];
		// spawner.record_of
		if (!records.has(uid) || dead.has(uid)) {
			continue;
		}
		Dictionary record = records[uid];
		String type = record[n.type];
		if (type == n.impact_detector) {
			if (p_apply) {
				p_owner->call(n.run_sensor, uid, p_delta);
			}
			continue;
		}
		if (type != n.speed_sensor && type != n.altitude_sensor && type != n.attitude_sensor && type != n.distance_sensor) {
			continue;
		}
		// spawner.part_frame
		int64_t piece = uid * PIECES;
		if (!pieces.has(piece)) {
			continue;
		}
		Dictionary entry = pieces[piece];
		RigidBody3D *body = Object::cast_to<RigidBody3D>(entry[n.body].get_validated_object());
		Transform3D place = entry[n.place];
		Transform3D body_xform = body->get_global_transform();
		Transform3D frame = body_xform * place;
		// _velocity_at
		Vector3 centre = body_xform.xform(body->get_center_of_mass());
		Vector3 velocity = body->get_linear_velocity() + body->get_angular_velocity().cross(frame.origin - centre);
		Dictionary result = outputs.get(uid, Dictionary());
		if (type == n.distance_sensor) {
			Dictionary props = record.get(n.props, Dictionary());
			put(result, uid, n.distance, distance(body, frame, maxd(double(props.get(n.range, 100.0)), 0.0), p_owner, p_terrain, p_offset));
			continue;
		}
		if (type == n.speed_sensor) {
			Basis axes = frame.basis.orthonormalized();
			Vector3 air = velocity - wind_at(frame.origin, p_weather);
			put(result, uid, n.speed, velocity.length());
			put(result, uid, n.forward, air.dot(-axes.get_column(2)));
			put(result, uid, n.sideways, air.dot(axes.get_column(0)));
			put(result, uid, n.upward, air.dot(axes.get_column(1)));
		} else if (type == n.altitude_sensor) {
			put(result, uid, n.altitude, double((frame.origin + p_offset).y) + BASE_ELEVATION);
		} else {
			Vector3 forward = -frame.basis.get_column(2).normalized();
			Vector3 right = frame.basis.get_column(0).normalized();
			Vector3 up = frame.basis.get_column(1).normalized();
			double f_y = forward.y;
			double pitch = std::asin(f_y < -1.0 ? -1.0 : (f_y > 1.0 ? 1.0 : f_y)) * RAD_TO_DEG;
			double roll = std::atan2(double(-right.y), double(up.y)) * RAD_TO_DEG;
			double yaw = Math::fposmod(std::atan2(double(forward.x), double(-forward.z)) * RAD_TO_DEG, 360.0);
			Vector3 spin = frame.basis.orthonormalized().inverse().xform(body->get_angular_velocity());
			put(result, uid, n.pitch, pitch);
			put(result, uid, n.roll, roll);
			put(result, uid, n.yaw, yaw);
			put(result, uid, n.pitch_rate, double(spin.x) * RAD_TO_DEG);
			put(result, uid, n.roll_rate, double(-spin.z) * RAD_TO_DEG);
			put(result, uid, n.yaw_rate, double(-spin.y) * RAD_TO_DEG);
		}
	}
	return out;
}

// gamepad.gd raw(), with the pad's device number found once.
static double pad_raw(Object *p_input, const String &p_control, const Dictionary &p_controls, const Dictionary &p_fake,
		int64_t &r_device) {
	if (p_fake.has(p_control)) {
		return p_fake[p_control];
	}
	if (!p_controls.has(p_control)) {
		return 0.0;
	}
	if (r_device == -2) {
		Array pads = p_input->call("get_connected_joypads");
		r_device = !pads.is_empty() ? int64_t(pads[0]) : -1;
	}
	if (r_device < 0) {
		return 0.0;
	}
	Array spec = p_controls[p_control];
	String kind = spec[0];
	if (kind == "button") {
		return bool(p_input->call("is_joy_button_pressed", r_device, spec[1])) ? 1.0 : 0.0;
	}
	if (kind == "trigger") {
		return clampd(double(p_input->call("get_joy_axis", r_device, spec[1])), 0.0, 1.0);
	}
	if (kind == "axis") {
		return clampd(double(p_input->call("get_joy_axis", r_device, spec[1])) * double(spec[2]), -1.0, 1.0);
	}
	return 0.0;
}

static bool pad_analog(const String &p_control, const Dictionary &p_controls) {
	return p_controls.has(p_control) && String(Array(p_controls[p_control])[0]) != "button";
}

// gamepad.gd read()
static double pad_read(Object *p_input, const String &p_control, double p_deadzone, double p_curve, const Dictionary &p_controls,
		const Dictionary &p_fake, int64_t &r_device) {
	double value = pad_raw(p_input, p_control, p_controls, p_fake, r_device);
	if (!pad_analog(p_control, p_controls)) {
		return value;
	}
	double floor_value = maxd(p_deadzone, String(Array(p_controls[p_control])[0]) == "trigger" ? 0.04 : 0.0);
	// shaped()
	double size = std::fabs(value);
	if (size <= floor_value) {
		return 0.0;
	}
	double spread = (size - floor_value) / maxd(1.0 - floor_value, 0.0001);
	double sign = value > 0.0 ? 1.0 : (value < 0.0 ? -1.0 : 0.0);
	return sign * std::pow(clampd(spread, 0.0, 1.0), maxd(p_curve, 0.1));
}

void MachineKernel::run_inputs(const Dictionary &p_inputs, const Dictionary &p_mice, bool p_seated, const Vector2 &p_mouse,
		const Vector2 &p_screen, bool p_over_window, const Dictionary &p_pads, const Dictionary &p_controls,
		const Dictionary &p_fake) {
	const InputNames &n = inames();
	if (input == nullptr) {
		input = Engine::get_singleton()->get_singleton("Input");
	}
	if (!p_pads.is_empty()) {
		// spawner.gd _update_pads
		static const Variant k_control = String("control"), k_deadzone = String("deadzone"), k_curve = String("curve"),
				k_two = String("two"), k_second = String("second"), k_scale = String("scale");
		static const String hold = "Hold";
		int64_t device = -2;
		Array uids = p_pads.keys();
		for (int64_t i = 0; i < uids.size(); i++) {
			Dictionary state = p_pads[uids[i]];
			double amount = 0.0;
			String control = state[k_control];
			if (p_seated) {
				amount = pad_read(input, control, state[k_deadzone], state[k_curve], p_controls, p_fake, device);
				if (bool(state[k_two])) {
					amount -= pad_read(input, state[k_second], state[k_deadzone], state[k_curve], p_controls, p_fake, device);
				}
			}
			bool down = std::fabs(amount) >= 0.5;
			bool pressed = down;
			String mode = state[n.mode];
			if (mode == n.toggle_mode) {
				if (down && !bool(state[n.was_down])) {
					state[n.latched] = !bool(state[n.latched]);
				}
				pressed = state[n.latched];
			} else if (mode == n.pulse_mode) {
				pressed = down && !bool(state[n.was_down]);
			}
			state[n.was_down] = down;
			state[n.pressed] = pressed ? 1.0 : 0.0;
			double value = amount;
			if (mode != hold && !pad_analog(control, p_controls)) {
				value = state[n.pressed];
			}
			state[n.value] = value * double(state[k_scale]);
		}
	}
	if (!p_mice.is_empty()) {
		Array uids = p_mice.keys();
		for (int64_t i = 0; i < uids.size(); i++) {
			Dictionary state = p_mice[uids[i]];
			bool down = p_seated && !p_over_window && bool(input->call(n.is_mouse_button_pressed, state[n.button]));
			String mode = state[n.mode];
			bool pressed = down;
			if (mode == n.toggle_mode) {
				if (down && !bool(state[n.was_down])) {
					state[n.latched] = !bool(state[n.latched]);
				}
				pressed = state[n.latched];
			} else if (mode == n.pulse_mode) {
				pressed = down && !bool(state[n.was_down]);
			}
			state[n.was_down] = down;
			state[n.pressed] = pressed ? 1.0 : 0.0;
			state[n.x] = clampd(double(p_mouse.x) / maxd(p_screen.x, 1.0) * 2.0 - 1.0, -1.0, 1.0);
			state[n.y] = clampd(1.0 - double(p_mouse.y) / maxd(p_screen.y, 1.0) * 2.0, -1.0, 1.0);
		}
	}
	Array uids = p_inputs.keys();
	for (int64_t i = 0; i < uids.size(); i++) {
		Dictionary state = p_inputs[uids[i]];
		int64_t key = state[n.key];
		int64_t second_key = state[n.second_key];
		bool down = p_seated && key != KEY_NONE && bool(input->call(n.is_key_pressed, key));
		bool second_down = p_seated && second_key != KEY_NONE && bool(input->call(n.is_key_pressed, second_key));
		bool pressed = down;
		if (bool(state[n.toggle])) {
			if (down && !bool(state[n.was_down])) {
				state[n.latched] = !bool(state[n.latched]);
			}
			pressed = state[n.latched];
		} else if (bool(state[n.pulse])) {
			pressed = down && !bool(state[n.was_down]);
		}
		state[n.was_down] = down;
		state[n.pressed] = pressed ? 1.0 : 0.0;
		if (bool(state[n.two_keys])) {
			state[n.value] = (down ? 1.0 : 0.0) - (second_down ? 1.0 : 0.0);
		} else {
			state[n.value] = state[n.pressed];
		}
	}
}

// spawner.gd _run_thrusters. p_note: Stress.view or Stress.failure, to note
// each force in p_applied (note_force). p_apply off (the cross-check): no
// fuel asked, nothing written; returns [uid, push before fuel, force, point]
// for each thruster that would push. Otherwise returns the thrusters still there.
Array MachineKernel::run_thrusters(const Array &p_thrusters, Object *p_spawner, Object *p_engines, double p_delta, bool p_note,
		Dictionary p_applied, bool p_apply) {
	static const Variant k_body = String("body"), k_thrust = String("thrust");
	static const String on = "on", throttle = "throttle";
	static const StringName pieces_name = "_pieces", thruster_fuel = "thruster_fuel", visible = "visible";
	Links links;
	links.load(p_spawner);
	Dictionary pieces = p_spawner->get(pieces_name);
	Array out;
	for (int64_t i = 0; i < p_thrusters.size(); i++) {
		Array thruster = p_thrusters[i];
		int64_t piece = thruster[0];
		// _piece_body
		if (!pieces.has(piece)) {
			continue;   // destroyed
		}
		Dictionary entry = pieces[piece];
		RigidBody3D *body = Object::cast_to<RigidBody3D>(entry[k_body].get_validated_object());
		if (body == nullptr) {
			continue;
		}
		if (p_apply) {
			out.append(thruster);
		}
		Transform3D place = thruster[1];
		double thrust = thruster[2];
		Dictionary thruster_links = thruster[3];
		bool is_on = links.input(thruster_links, on, 1.0) != 0.0;
		double amount = clampd(links.input(thruster_links, throttle, 1.0), -1.0, 1.0);
		double push = is_on ? thrust * amount : 0.0;
		int64_t uid = piece / PIECES;   // _uid_of
		double push_before = push;
		if (push != 0.0 && p_engines != nullptr && p_apply) {
			push *= double(p_engines->call(thruster_fuel, uid, std::fabs(push), p_delta));
		}
		if (p_apply) {
			Dictionary thrust_out;
			thrust_out[k_thrust] = push;
			links.outputs[uid] = thrust_out;
			Object *flame = thruster[4].get_validated_object();
			flame->set(visible, push != 0.0);
		}
		if (push == 0.0 || body->is_freeze_enabled()) {
			continue;
		}
		Basis frame = body->get_global_transform().basis;
		Vector3 force = frame.xform(place.basis.xform(Vector3(0.0, 0.0, (real_t)-push)));
		Vector3 point = frame.xform(place.origin);
		if (!p_apply) {
			out.append(uid);
			out.append(push_before);
			out.append(force);
			out.append(point);
			continue;
		}
		body->set_sleeping(false);
		body->apply_force(force, point);
		if (p_note) {
			p_applied[piece] = Vector3(p_applied.get(piece, Vector3())) + force;
		}
	}
	return out;
}

// The force and the point a thruster puts on its body for a push, as above.
Array MachineKernel::thruster_force(Object *p_body, const Transform3D &p_place, double p_push) {
	RigidBody3D *body = Object::cast_to<RigidBody3D>(p_body);
	Basis frame = body->get_global_transform().basis;
	Array out;
	out.append(frame.xform(p_place.basis.xform(Vector3(0.0, 0.0, (real_t)-p_push))));
	out.append(frame.xform(p_place.origin));
	return out;
}

// spawner.gd _run_buoyancy, the first part: [the freed bodies, those near
// enough the water to work out], passing over the frozen and those well
// above it as the GDScript does.
Array MachineKernel::floats_near(const Dictionary &p_floats, double p_surface, bool p_calm, double p_clear_above) {
	Array gone, near;
	Array keys = p_floats.keys();
	for (int64_t i = 0; i < keys.size(); i++) {
		Variant key = keys[i];
		Object *object = key.get_validated_object();
		if (object == nullptr) {
			gone.append(key);
			continue;
		}
		RigidBody3D *body = Object::cast_to<RigidBody3D>(object);
		if (body->is_freeze_enabled()) {
			continue;
		}
		double reach = Array(p_floats[key])[2];
		double low = double(body->get_global_transform().origin.y) - reach;
		if (low > p_surface + 30.0 && p_calm) {
			continue;
		}
		if (p_calm && low > p_clear_above) {
			continue;
		}
		near.append(key);
	}
	Array out;
	out.append(gone);
	out.append(near);
	return out;
}

// spawner.gd _refresh_body, up to its drag (Build 78): the body's mass,
// centre of mass, friction and inertia from its pieces (_inertia_of), and
// its floats (_rebuild_floats). p_materials: material_library.gd MATERIALS,
// p_default its DEFAULT_ID. False if the pieces weigh nothing (nothing done).
Variant MachineKernel::refresh_body(Object *p_body, const Array &p_pieces, const Dictionary &p_entries, const Dictionary &p_records,
		const Dictionary &p_boxes, const Dictionary &p_air, const Dictionary &p_materials, const String &p_default,
		Dictionary p_floats, bool p_apply) {
	Array would;   // with p_apply off: [mass, centre, friction, inertia, new speed or null, floats]
	static const Variant k_mass = String("mass"), k_centre = String("centre"), k_friction = String("friction"),
			k_material = String("material"), k_density = String("density");
	static const StringName physics_material_override = "physics_material_override", friction = "friction";
	constexpr double CELL = 0.25;          // units.gd
	constexpr double WORLD_FRICTION = 1.0; // units.gd
	constexpr double FLOAT_CELL = 1.0;     // spawner.gd
	RigidBody3D *body = Object::cast_to<RigidBody3D>(p_body);
	double mass = 0.0;
	Vector3 moment;
	double grip = 0.0;
	const int64_t count = p_pieces.size();
	for (int64_t i = 0; i < count; i++) {
		Dictionary entry = p_entries[p_pieces[i]];
		double piece_mass = entry[k_mass];
		Vector3 piece_centre = entry[k_centre];
		mass += piece_mass;
		moment += piece_centre * (real_t)piece_mass;
		grip += link_to_double(entry[k_friction]) * piece_mass;
	}
	if (mass <= 0.0) {
		return false;
	}
	Variant new_speed;
	Vector3 centre = moment / (real_t)mass;
	if (body->is_inside_tree() && !body->is_freeze_enabled()) {
		Vector3 shift = body->get_global_transform().basis.xform(centre - body->get_center_of_mass());
		if ((double)shift.length_squared() > 0.000000000001) {
			PhysicsServer3D *server = PhysicsServer3D::get_singleton();
			Vector3 speed = server->body_get_state(body->get_rid(), PhysicsServer3D::BODY_STATE_LINEAR_VELOCITY);
			Vector3 spin = server->body_get_state(body->get_rid(), PhysicsServer3D::BODY_STATE_ANGULAR_VELOCITY);
			new_speed = speed + spin.cross(shift);
			if (p_apply) {
				body->set_linear_velocity(speed + spin.cross(shift));
			}
		}
	}
	const double grip_now = std::sqrt(maxd(grip / mass, 0.0) * WORLD_FRICTION);
	if (p_apply) {
		body->set_mass(maxd(mass, 0.001));
		body->set_center_of_mass(centre);
		Object *material = Variant(body->get(physics_material_override)).get_validated_object();
		if (material != nullptr) {
			material->set(friction, grip_now);
		}
	}
	// _inertia_of
	Vector3 total;
	for (int64_t i = 0; i < count; i++) {
		Variant piece = p_pieces[i];
		Dictionary entry = p_entries[piece];
		double piece_mass = entry[k_mass];
		Vector3 size = p_boxes.has(piece) ? AABB(p_boxes[piece]).size : Vector3(1, 1, 1) * (real_t)CELL;
		Vector3 away = Vector3(entry[k_centre]) - centre;
		// GDScript reads each component as a 64-bit float, so the squares and
		// sums are 64-bit; the Vector3 rounds them.
		const double sx = size.x, sy = size.y, sz = size.z, ax = away.x, ay = away.y, az = away.z;
		total += Vector3((real_t)(sy * sy + sz * sz), (real_t)(sx * sx + sz * sz), (real_t)(sx * sx + sy * sy))
				* (real_t)(piece_mass / 12.0);
		total += Vector3((real_t)(ay * ay + az * az), (real_t)(ax * ax + az * az), (real_t)(ax * ax + ay * ay)) * (real_t)piece_mass;
	}
	double least = maxd(mass, 0.001) * 0.0001;
	const Vector3 inertia((real_t)maxd(total.x, least), (real_t)maxd(total.y, least), (real_t)maxd(total.z, least));
	if (p_apply) {
		body->set_inertia(inertia);
	}
	// _rebuild_floats, the cubes in the order they are first met.
	std::vector<Vector3i> keys;
	std::vector<double> volumes;
	std::vector<Vector3> sums;
	std::unordered_map<int64_t, size_t> index_of;
	auto add = [&](const Vector3 &p_point, double p_volume) {
		Vector3 cell = (p_point / (real_t)FLOAT_CELL).floor();
		Vector3i key((int32_t)cell.x, (int32_t)cell.y, (int32_t)cell.z);
		int64_t hash = ((int64_t)(key.x & 0x1fffff) << 42) | ((int64_t)(key.y & 0x1fffff) << 21) | (int64_t)(key.z & 0x1fffff);
		auto found = index_of.find(hash);
		size_t at;
		if (found == index_of.end()) {
			at = keys.size();
			index_of[hash] = at;
			keys.push_back(key);
			volumes.push_back(0.0);
			sums.push_back(Vector3());
		} else {
			at = found->second;
		}
		volumes[at] = volumes[at] + p_volume;
		sums[at] = sums[at] + p_point * (real_t)p_volume;
	};
	for (int64_t i = 0; i < count; i++) {
		Variant piece = p_pieces[i];
		Dictionary entry = p_entries[piece];
		Dictionary record = p_records[Variant(int64_t(std::floor(double(int64_t(piece)) / 8.0)))];
		String material_id = record[k_material];
		Dictionary info = p_materials.has(material_id) ? Dictionary(p_materials[material_id]) : Dictionary(p_materials[p_default]);
		double density = link_to_double(info[k_density]);
		if (density <= 0.0) {
			continue;
		}
		add(Vector3(entry[k_centre]), double(entry[k_mass]) / density);
	}
	Variant body_key = p_body;
	if (p_air.has(body_key)) {
		Array air = p_air[body_key];
		PackedVector3Array points = air[0];
		PackedFloat32Array air_volumes = air[1];
		for (int64_t i = 0; i < points.size(); i++) {
			add(points[i], (double)air_volumes[i]);
		}
	}
	PackedVector3Array out_points;
	PackedFloat32Array out_volumes;
	double reach = 0.0;
	for (size_t i = 0; i < keys.size(); i++) {
		double volume = volumes[i];
		if (volume <= 0.0) {
			continue;
		}
		Vector3 point = sums[i] / (real_t)volume;
		out_points.push_back(point);
		out_volumes.push_back((float)volume);
		reach = maxd(reach, (double)point.length());
	}
	Array floats;
	floats.push_back(out_points);
	floats.push_back(out_volumes);
	floats.push_back(reach + FLOAT_CELL);
	if (!p_apply) {
		would.push_back((double)(real_t)maxd(mass, 0.001));   // as the body keeps it
		would.push_back(centre);
		would.push_back((double)(real_t)grip_now);
		would.push_back(inertia);
		would.push_back(new_speed);
		would.push_back(floats);
		return would;
	}
	p_floats[body_key] = floats;
	return true;
}

// spawner.gd _drag_areas (Build 79): a body's outline along each of its own
// axes, from its pieces' boxes (wing panels and propellers left out, as
// their lift and thrust are worked out apart): the area of the 25 cm cells
// it covers and their middle. The cells are added up in the order the
// GDScript's dictionary has them (first met first), in float, as it does.
Array MachineKernel::drag_areas(const Array &p_pieces, const Dictionary &p_entries, const Dictionary &p_records,
		const Dictionary &p_boxes) {
	static const Variant k_type = String("type"), k_place = String("place"), k_pos = String("pos");
	static const Variant k_props = String("props"), k_rot = String("rot");
	static const Variant k_drag_x = String("drag_x"), k_drag_y = String("drag_y"), k_drag_z = String("drag_z");
	static const Variant k_at_x = String("drag_at_x"), k_at_y = String("drag_at_y"), k_at_z = String("drag_at_z");
	static const String propeller = "propeller", aero_panel = "aero_panel";
	constexpr double CELL = 0.25;          // units.gd
	constexpr double UNIT = CELL / 200.0;  // units.gd
	constexpr double PIECES = 8.0;         // spawner.gd
	std::vector<AABB> boxes;
	// Outline a part stands for besides its own box (Build 83: a wheel block
	// or a control-surface hinge carries what the bodies it took the place of
	// caught the air with): [along the body's axes, where].
	std::vector<std::pair<Vector3, Vector3>> extras;
	const int64_t count = p_pieces.size();
	boxes.reserve(count);
	for (int64_t i = 0; i < count; i++) {
		const Variant piece = p_pieces[i];
		const int64_t uid = (int64_t)std::floor((double)(int64_t)piece / PIECES);
		Dictionary record = p_records[uid];
		String type = record[k_type];
		if ((int64_t)piece % 8 == 0) {
			Dictionary props = record.get(k_props, Dictionary());
			if (props.has(k_drag_x) && p_entries.has(piece)) {
				Vector3 own((real_t)(double)props.get(k_drag_x, 0.0), (real_t)(double)props.get(k_drag_y, 0.0),
						(real_t)(double)props.get(k_drag_z, 0.0));
				Basis turned = record[k_rot];
				Vector3 at = Transform3D(Dictionary(p_entries[piece])[k_place]).origin;
				if (props.has(k_at_x)) {
					at += turned.xform(Vector3((real_t)(double)props.get(k_at_x, 0.0), (real_t)(double)props.get(k_at_y, 0.0),
												(real_t)(double)props.get(k_at_z, 0.0)) * (real_t)CELL);
				}
				if (own != Vector3()) {
					extras.push_back({ turned.xform(own).abs(), at });
				}
			}
		}
		if (type.begins_with(aero_panel) || type == propeller || !p_boxes.has(piece)) {
			continue;
		}
		Dictionary entry = p_entries[piece];
		Transform3D place = entry[k_place];
		AABB grid_box = p_boxes[piece];
		Vector3 pos = Vector3(Vector3i(record[k_pos]));
		Vector3 middle = place.origin + (grid_box.get_center() - pos * (real_t)UNIT);
		boxes.push_back(AABB(middle - grid_box.size * (real_t)0.5, grid_box.size));
	}
	// A body under THIN_BODY across along an axis's outline (a missile, a
	// wheel, a door) is counted in cells THIN_CELLS times finer (Build 95,
	// bug 6; spawner.gd as here): a piece narrower than a cell could fall
	// between the cells' middles and count for nothing.
	constexpr double THIN_BODY = 0.5;
	constexpr double THIN_CELLS = 5.0;
	Vector3 low(INFINITY, INFINITY, INFINITY), high(-INFINITY, -INFINITY, -INFINITY);
	for (const AABB &box : boxes) {
		low = low.min(box.position);
		high = high.max(box.get_end());
	}
	Array axes;
	std::unordered_map<int64_t, char> seen;
	std::vector<Vector2i> order;
	for (int axis = 0; axis < 3; axis++) {
		const int u_axis = (axis + 1) % 3;
		const int v_axis = (axis + 2) % 3;
		double cell_size = CELL;
		if (!boxes.empty() && std::min((double)high[u_axis] - (double)low[u_axis], (double)high[v_axis] - (double)low[v_axis]) < THIN_BODY) {
			cell_size = CELL / THIN_CELLS;
		}
		seen.clear();
		order.clear();
		for (const AABB &box : boxes) {
			const Vector3 end = box.get_end();
			const int64_t u0 = (int64_t)std::ceil((double)box.position[u_axis] / cell_size - 0.5);
			const int64_t u1 = (int64_t)std::floor((double)end[u_axis] / cell_size - 0.5);
			const int64_t v0 = (int64_t)std::ceil((double)box.position[v_axis] / cell_size - 0.5);
			const int64_t v1 = (int64_t)std::floor((double)end[v_axis] / cell_size - 0.5);
			for (int64_t u = u0; u <= u1; u++) {
				for (int64_t v = v0; v <= v1; v++) {
					const int64_t key = (int64_t)(((uint64_t)u << 32) ^ (uint64_t)(uint32_t)v);
					if (seen.emplace(key, 1).second) {
						order.push_back(Vector2i((int32_t)u, (int32_t)v));
					}
				}
			}
		}
		const double area = (double)(int64_t)order.size() * cell_size * cell_size;
		Vector2 sum;
		for (const Vector2i &cell : order) {
			sum += (Vector2(cell) + Vector2(0.5, 0.5)) * (real_t)cell_size;
		}
		Vector3 point;
		if (!order.empty()) {
			sum /= (real_t)(int64_t)order.size();
			point[u_axis] = sum.x;
			point[v_axis] = sum.y;
		}
		double total = area;
		if (!extras.empty()) {
			Vector2 weighted = Vector2(point[u_axis], point[v_axis]) * (real_t)total;
			for (const std::pair<Vector3, Vector3> &extra : extras) {
				const double more = (double)extra.first[axis];
				const Vector3 &where = extra.second;
				weighted += Vector2(where[u_axis], where[v_axis]) * (real_t)more;
				total += more;
			}
			if (total > 0.0) {
				point[u_axis] = (real_t)((double)weighted.x / total);
				point[v_axis] = (real_t)((double)weighted.y / total);
			}
		}
		Array item;
		item.append(total);
		item.append(point);
		axes.append(item);
	}
	return axes;
}

void MachineKernel::_bind_methods() {
	ClassDB::bind_method(D_METHOD("drag_areas", "pieces", "entries", "records", "boxes"), &MachineKernel::drag_areas);
	ClassDB::bind_method(D_METHOD("refresh_body", "body", "pieces", "entries", "records", "boxes", "air", "materials", "default",
								 "floats", "apply"),
			&MachineKernel::refresh_body);
	ClassDB::bind_method(D_METHOD("floats_near", "floats", "surface", "calm", "clear_above"), &MachineKernel::floats_near);
	ClassDB::bind_method(D_METHOD("thruster_force", "body", "place", "push"), &MachineKernel::thruster_force);
	ClassDB::bind_method(D_METHOD("run_thrusters", "thrusters", "spawner", "engines", "delta", "note", "applied", "apply"),
			&MachineKernel::run_thrusters);
	ClassDB::bind_method(D_METHOD("run_sensors", "sensors", "spawner", "owner", "delta", "weather", "offset", "apply", "terrain"),
			&MachineKernel::run_sensors);
	ClassDB::bind_method(D_METHOD("run_inputs", "inputs", "mice", "seated", "mouse", "screen", "over_window", "pads",
					   "controls", "fake"),
			&MachineKernel::run_inputs);
}

} // namespace iw
