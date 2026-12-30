#include "wheel_kernel.h"
#include "links.h"

#include <godot_cpp/classes/physics_direct_body_state3d.hpp>
#include <godot_cpp/classes/physics_direct_space_state3d.hpp>
#include <godot_cpp/classes/physics_server3d.hpp>
#include <godot_cpp/classes/node3d.hpp>
#include <godot_cpp/classes/rigid_body3d.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/math.hpp>
#include <godot_cpp/variant/rid.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/string_name.hpp>
#include <godot_cpp/variant/transform3d.hpp>
#include <godot_cpp/variant/typed_array.hpp>

#include <cmath>

using namespace godot;

namespace iw {

namespace {

constexpr double WHEEL_SLIDE = 1.0;   // spawner.gd
constexpr int WHEEL_ROUNDS = 8;      // spawner.gd
constexpr double WHEEL_STOP = 10.0;
constexpr double STOP_RECOVER = 20.0;   // per second: how fast the bump stop takes back what the wheel went past it
constexpr double STOP_SPEED = 0.5;      // m/s, at most
// The wheel block's inputs, in the order of Wheel::linked's bits.
const char *const PORTS[] = {"go_positive", "go_negative", "angle", "speed", "counterclockwise", "clockwise", "brake", "retract", "raise", "lower", "push"};
constexpr int PORT_COUNT = 11;

constexpr double D_TAU = 6.2831853071795864769252867666;

inline double g_sign(double v) { return v == 0 ? 0.0 : (v < 0 ? -1.0 : 1.0); }
inline double g_min(double a, double b) { return a < b ? a : b; }
inline double g_max(double a, double b) { return a > b ? a : b; }
inline double g_clamp(double v, double lo, double hi) { return v < lo ? lo : (v > hi ? hi : v); }

inline double prop(const Dictionary &p, const char *key, double fallback) {
	return link_to_double(p.get(String(key), fallback));
}

struct Contact {
	int wheel;
	bool on;
	Vector3 point, normal, ground_velocity;
	RigidBody3D *ground;
	double friction, push;
	bool drive_on;
	double drive_spin, drive_torque;
	Vector3 axle, up, centre;
	// solver rows
	Vector3 ahead, side, arm, axle_arm;
	double forward_mass, side_mass, limit, forward, sideways, motor;
};

} // namespace

void WheelKernel::setup(const Array &p_wheels) {
	static const Variant k_uid = String("uid"), k_piece = String("piece"), k_props = String("props"), k_links = String("links"),
			k_mount = String("mount"), k_axle = String("axle"), k_up = String("up"), k_rest = String("rest"),
			k_radius = String("radius"), k_inertia = String("spin_inertia"), k_tyre = String("tyre_friction"),
			k_built = String("built"), k_rest_length = String("rest_length"), k_up_travel = String("up_travel"),
			k_down_travel = String("down_travel"), k_retract_up = String("retract_up"), k_retract_rate = String("retract_rate"),
			k_spin = String("spin"), k_rate = String("rate"), k_setpoint = String("setpoint"), k_steer_rate = String("steer_rate"),
			k_hold = String("hold"), k_travel = String("travel"), k_load = String("load"), k_slip = String("slip"),
			k_retracted = String("retracted"), k_grounded = String("grounded"), k_centre = String("centre"),
			k_velocity = String("velocity"), k_basis = String("basis");
	wheels.clear();
	for (int64_t i = 0; i < p_wheels.size(); i++) {
		Dictionary d = p_wheels[i];
		Dictionary props = d[k_props];
		Wheel w;
		w.uid = d[k_uid];
		w.piece = d[k_piece];
		w.links = d[k_links];
		w.linked = 0;
		w.resolved = false;
		for (int k = 0; k < PORT_COUNT; k++) {
			if (w.links.has(String(PORTS[k]))) {
				w.linked |= 1u << k;
			}
		}
		w.steers = bool(props.get(String("steers"), false));
		w.reverse = bool(props.get(String("steer_reverse"), false));
		w.inverted = bool(props.get(String("retract_inverted"), false));
		w.level_retract = w.links.has(String("retract")) || !(w.links.has(String("raise")) || w.links.has(String("lower")));
		w.retract_from = prop(props, "retract_from", 0.0);
		w.retract_to = prop(props, "retract_to", 0.0);
		w.steer_hold_idle = String(props.get(String("steer_idle"), "Return to default angle")) == String("Hold position");
		w.has_angle = w.links.has(String("angle"));
		w.s_default = prop(props, "default_angle", 0.0);
		w.s_positive = prop(props, "positive_angle", 30.0);
		w.s_negative = prop(props, "negative_angle", -30.0);
		w.s_speed = prop(props, "speed", 240.0);
		w.s_easing = prop(props, "easing", 3000.0);
		w.max_torque = prop(props, "max_torque", 0.0);
		w.max_speed = prop(props, "max_speed", 600.0);
		w.acceleration = prop(props, "acceleration", 600.0);
		w.hub_friction = prop(props, "hub_friction", 0.0);
		w.idle_free = String(props.get(String("when_idle"), "Spin freely")) == String("Spin freely");
		w.throttle = String(props.get(String("speed_input"), "Target speed")) == String("Torque (a throttle)");
		w.stiffness = prop(props, "stiffness", 50000.0);
		w.damping = prop(props, "damping", 2500.0);
		w.mount = d[k_mount];
		w.axle = d[k_axle];
		w.up = d[k_up];
		w.rest = d[k_rest];
		w.radius = d[k_radius];
		w.spin_inertia = d[k_inertia];
		w.tyre_friction = d[k_tyre];
		w.built = d[k_built];
		w.rest_length = d[k_rest_length];
		w.up_travel = d[k_up_travel];
		w.down_travel = d[k_down_travel];
		w.retract_up = d[k_retract_up];
		w.retract_rate = d[k_retract_rate];
		w.spin = d[k_spin];
		w.rate = d[k_rate];
		w.setpoint = d[k_setpoint];
		w.steer_rate = d[k_steer_rate];
		w.hold = d[k_hold];
		w.travel = d[k_travel];
		w.load = d[k_load];
		w.slip = d[k_slip];
		w.retracted = d[k_retracted];
		w.grounded = d[k_grounded];
		w.latched = d[String("latched")];
		w.centre = d[k_centre];
		w.velocity = d[k_velocity];
		w.basis = d[k_basis];
		w.gone = false;
		wheels.push_back(w);
	}
}

void WheelKernel::set_exclude(const Array &p_rids) {
	exclude = p_rids.duplicate();
	if (ray.is_valid()) {
		ray->set_exclude(TypedArray<RID>(exclude));
	}
}

PackedInt32Array WheelKernel::run(Object *p_spawner, double p_delta, bool p_stressed, Dictionary p_applied, bool p_apply) {
	static const StringName pieces_name = "_pieces", get_world_3d = "get_world_3d", direct_space_state = "direct_space_state",
			constant_linear_velocity = "constant_linear_velocity", constant_angular_velocity = "constant_angular_velocity";
	// The static bodies the wheels' rays hit this pass, and how fast each moves.
	struct StaticFloor {
		uint64_t id = 0;
		bool is_static = false;
		Vector3 linear, angular, origin;
	};
	std::vector<StaticFloor> floors;
	static const Variant k_body = String("body"), k_position = String("position"), k_normal = String("normal"),
			k_collider = String("collider"), k_rid = String("rid");
	static const Variant o_speed = String("speed"), o_shaft = String("shaft_speed"), o_angle = String("angle"),
			o_length = String("length"), o_travel = String("travel"), o_load = String("load"), o_slip = String("slip"),
			o_grounded = String("grounded"), o_retracted = String("retracted"),
			o_retract_angle = String("retract_angle");
	forces.clear();
	PackedInt32Array broken;
	Links links;
	links.load(p_spawner);
	Dictionary pieces = p_spawner->get(pieces_name);
	PhysicsServer3D *server = PhysicsServer3D::get_singleton();
	Variant world_v = p_spawner->call(get_world_3d);
	Object *space = Variant(world_v.get_validated_object()->get(direct_space_state)).get_validated_object();
	PhysicsDirectSpaceState3D *ray_space = Object::cast_to<PhysicsDirectSpaceState3D>(space);
	if (ray.is_null()) {
		ray.instantiate();
		ray->set_exclude(TypedArray<RID>(exclude));
	}

	// shares
	std::vector<RigidBody3D *> share_body;
	std::vector<int> share_count;
	std::vector<RigidBody3D *> body_of(wheels.size(), nullptr);
	for (size_t i = 0; i < wheels.size(); i++) {
		if (wheels[i].gone || !pieces.has(wheels[i].piece)) {
			continue;
		}
		Dictionary entry = pieces[wheels[i].piece];
		RigidBody3D *owner = Object::cast_to<RigidBody3D>(entry[k_body].get_validated_object());
		body_of[i] = owner;
		size_t s = 0;
		for (; s < share_body.size(); s++) {
			if (share_body[s] == owner) {
				break;
			}
		}
		if (s == share_body.size()) {
			share_body.push_back(owner);
			share_count.push_back(0);
		}
		share_count[s]++;
	}
	std::vector<RigidBody3D *> group_body;
	std::vector<std::vector<Contact>> groups;
	for (size_t i = 0; i < wheels.size(); i++) {
		Wheel &w = wheels[i];
		if (w.gone) {
			continue;
		}
		if (!pieces.has(w.piece)) {
			w.gone = true;
			broken.append((int32_t)i);
			continue;
		}
		RigidBody3D *body = body_of[i];
		if (!w.resolved) {
			for (int k = 0; k < PORT_COUNT; k++) {
				if (w.linked & (1u << k)) {
					w.sources[k] = links.resolve(w.links[String(PORTS[k])]);
				}
			}
			w.resolved = true;
		}
		// _steer_wheel
		double turned = 0.0;
		if (w.steers) {
			bool pos = ((w.linked & (1u << 0)) ? links.read_source(w.sources[0], 0.0) : 0.0) != 0.0;
			bool neg = ((w.linked & (1u << 1)) ? links.read_source(w.sources[1], 0.0) : 0.0) != 0.0;
			double target = Math::deg_to_rad(w.s_default);
			bool commanded = true;
			if (pos && !neg) {
				target = Math::deg_to_rad(w.s_positive);
			} else if (neg && !pos) {
				target = Math::deg_to_rad(w.s_negative);
			} else if (w.has_angle) {
				target = Math::deg_to_rad(((w.linked & (1u << 2)) ? links.read_source(w.sources[2], 0.0) : 0.0));
			} else {
				commanded = false;
				if (w.steer_hold_idle) {
					target = w.hold;
				}
			}
			double setpoint = w.setpoint;
			double rate = w.steer_rate;
			double top_speed = Math::deg_to_rad(w.s_speed);
			double easing = Math::deg_to_rad(w.s_easing);
			double error = target - setpoint;
			double approach = top_speed;
			if (easing > 0.0) {
				approach = g_min(top_speed, std::sqrt(2.0 * easing * std::fabs(error)));
				rate = Math::move_toward(rate, g_sign(error) * approach, easing * p_delta);
			} else {
				rate = g_sign(error) * approach;
			}
			real_t ex, ey;
			if (std::fabs(error) <= std::fabs(rate) * p_delta) {
				ex = (real_t)target;
				ey = (real_t)0.0;
			} else {
				ex = (real_t)(setpoint + rate * p_delta);
				ey = (real_t)rate;
			}
			w.setpoint = (double)ex;
			w.steer_rate = (double)ey;
			if (commanded) {
				w.hold = w.setpoint;
			}
			turned = w.setpoint;
		}
		if (w.reverse) {
			turned = -turned;
		}
		// _wheel_drive
		bool drive_on;
		double drive_spin, drive_torque;
		if (w.max_torque <= 0.0) {
			drive_on = w.hub_friction > 0.0;
			drive_spin = 0.0;
			drive_torque = w.hub_friction;
		} else {
			double top_spin = w.max_speed * D_TAU / 60.0;
			double ramp = w.acceleration * D_TAU / 60.0;
			double command = g_clamp(((w.linked & (1u << 3)) ? links.read_source(w.sources[3], 0.0) : 0.0), -1.0, 1.0);
			if (((w.linked & (1u << 4)) ? links.read_source(w.sources[4], 0.0) : 0.0) != 0.0) {
				command += 1.0;
			}
			if (((w.linked & (1u << 5)) ? links.read_source(w.sources[5], 0.0) : 0.0) != 0.0) {
				command -= 1.0;
			}
			command = g_clamp(command, -1.0, 1.0);
			double braking = g_clamp(((w.linked & (1u << 6)) ? links.read_source(w.sources[6], 0.0) : 0.0), 0.0, 1.0);
			if (braking > 0.0) {
				w.rate = 0.0;
				drive_on = true;
				drive_spin = 0.0;
				drive_torque = w.max_torque * braking;
			} else if (command == 0.0 && w.idle_free) {
				w.rate = w.spin;
				drive_on = w.hub_friction > 0.0;
				drive_spin = 0.0;
				drive_torque = w.hub_friction;
			} else if (w.throttle) {
				w.rate = w.spin;
				drive_on = true;
				drive_spin = g_sign(command) * top_spin;
				drive_torque = w.max_torque * std::fabs(command);
			} else {
				double rate = Math::move_toward(w.rate, command * top_spin, ramp * p_delta);
				w.rate = rate;
				drive_on = true;
				drive_spin = rate;
				drive_torque = w.max_torque;
			}
		}
		// retraction
		bool retracting;
		if (w.level_retract) {
			retracting = (((w.linked & (1u << 7)) ? links.read_source(w.sources[7], 0.0) : 0.0) != 0.0) != w.inverted;
		} else {
			if (((w.linked & (1u << 8)) ? links.read_source(w.sources[8], 0.0) : 0.0) != 0.0) {
				w.latched = true;
			} else if (((w.linked & (1u << 9)) ? links.read_source(w.sources[9], 0.0) : 0.0) != 0.0) {
				w.latched = false;
			}
			retracting = w.latched;
		}
		double lifted = Math::move_toward(w.retracted, retracting ? w.retract_up : 0.0, w.retract_rate * p_delta);
		w.retracted = lifted;
		Transform3D frame = body->get_global_transform();
		Basis steer(w.up, (real_t)turned);
		Vector3 rest = w.mount + steer.xform(w.rest - w.mount);
		Vector3 axle = frame.basis.xform(steer.xform(w.axle));
		Vector3 up = frame.basis.xform(w.up);
		double travel = -w.down_travel;
		bool hit_any = false;
		Dictionary hit;
		if (lifted <= 0.0 && !body->is_freeze_enabled()) {
			Vector3 top = frame.xform(rest + w.up * (real_t)w.up_travel);
			ray->set_from(top);
			ray->set_to(top - up * (real_t)(w.up_travel + w.down_travel + w.radius));
			ray->set_collision_mask(body->get_collision_mask());
			hit = ray_space->intersect_ray(ray);
			if (!hit.is_empty()) {
				double reach = (double)Vector3(hit[k_position]).distance_to(top) - w.radius;
				travel = w.up_travel - reach;
				hit_any = true;
			}
		}
		w.travel = travel;
		Vector3 centre = frame.xform(rest + w.up * (real_t)(travel + lifted));
		Vector3 com = frame.xform(body->get_center_of_mass());
		Vector3 velocity = body->get_linear_velocity() + body->get_angular_velocity().cross(centre - com);
		w.centre = centre;
		w.velocity = velocity;
		w.basis = frame.basis * steer;
		size_t g = 0;
		for (; g < group_body.size(); g++) {
			if (group_body[g] == body) {
				break;
			}
		}
		if (g == group_body.size()) {
			group_body.push_back(body);
			groups.emplace_back();
		}
		Contact c{};
		c.wheel = (int)i;
		c.drive_on = drive_on;
		c.drive_spin = drive_spin;
		c.drive_torque = drive_torque;
		c.axle = axle;
		c.up = up;
		c.centre = centre;
		if (!hit_any) {
			w.load = 0.0;
			w.grounded = false;
			w.slip = 0.0;
			c.on = false;
			groups[g].push_back(c);
			continue;
		}
		Vector3 point = hit[k_position];
		Vector3 normal = hit[k_normal];
		Vector3 ground_velocity;
		Object *ground_object = Variant(hit[k_collider]).get_validated_object();
		RigidBody3D *ground_body = Object::cast_to<RigidBody3D>(ground_object);
		if (ground_body != nullptr && !ground_body->is_freeze_enabled()) {
			ground_velocity = ground_body->get_linear_velocity() + ground_body->get_angular_velocity().cross(
					point - ground_body->get_global_transform().xform(ground_body->get_center_of_mass()));
		} else if (ground_body == nullptr && ground_object != nullptr) {
			// A static body that moves (the carrier) gives its speed as
			// constant velocities (bug 2, Build 93; spawner.gd as here).
			// Looked up once per collider a pass: most wheels stand on a few
			// terrain pieces that never move.
			const StaticFloor *floor = nullptr;
			uint64_t id = ground_object->get_instance_id();
			for (const StaticFloor &f : floors) {
				if (f.id == id) {
					floor = &f;
					break;
				}
			}
			if (floor == nullptr) {
				StaticFloor f;
				f.id = id;
				f.is_static = ground_object->is_class("StaticBody3D");
				if (f.is_static) {
					f.linear = ground_object->get(constant_linear_velocity);
					f.angular = ground_object->get(constant_angular_velocity);
					Node3D *node = Object::cast_to<Node3D>(ground_object);
					if (node != nullptr) {
						f.origin = node->get_global_position();
					}
				}
				floors.push_back(f);
				floor = &floors.back();
			}
			if (floor->is_static) {
				ground_velocity = floor->linear;
				if (floor->angular != Vector3()) {
					ground_velocity += floor->angular.cross(point - floor->origin);
				}
			}
		}
		// How fast the wheel closes on the road, along the road's normal and
		// put along the spring (spawner.gd: a car tilted at speed isn't
		// a bump).
		double facing = g_max((double)up.dot(normal), 0.1);
		double moving = (double)(velocity - ground_velocity).dot(normal) / facing;
		double length = w.built - travel;
		double stiffness = w.stiffness;
		double damping = w.damping;
		size_t s = 0;
		for (; s < share_body.size(); s++) {
			if (share_body[s] == body) {
				break;
			}
		}
		double shared_mass = (double)body->get_mass() / (double)share_count[s];
		stiffness = g_min(stiffness, 0.25 * shared_mass / (p_delta * p_delta));
		damping = g_min(damping, 0.5 * shared_mass / p_delta);
		double push = stiffness * (w.rest_length - length) - damping * moving + ((w.linked & (1u << 10)) ? links.read_source(w.sources[10], 0.0) : 0.0);
		if (travel > w.up_travel) {
			double over = travel - w.up_travel;
			double closing = -moving + g_min(over * STOP_RECOVER, STOP_SPEED);
			push += g_min(stiffness * WHEEL_STOP * over, g_max(shared_mass * closing / p_delta, 0.0));
		}
		push = g_max(push, 0.0);
		w.load = push;
		w.grounded = true;
		double ground_friction = server->body_get_param(RID(hit[k_rid]), PhysicsServer3D::BODY_PARAM_FRICTION);
		double friction = g_min(w.tyre_friction, ground_friction);
		c.on = true;
		c.point = point;
		c.normal = normal;
		c.ground_velocity = ground_velocity;
		c.ground = ground_body;
		c.friction = friction;
		c.push = push;
		groups[g].push_back(c);
	}

	// _solve_wheels, body by body
	for (size_t g = 0; g < group_body.size(); g++) {
		RigidBody3D *body = group_body[g];
		std::vector<Contact> &contacts = groups[g];
		if (body->is_freeze_enabled()) {
			continue;
		}
		PhysicsDirectBodyState3D *state = server->body_get_direct_state(body->get_rid());
		Basis inverse_inertia = state->get_inverse_inertia_tensor();
		double inverse_mass = 1.0 / (double)body->get_mass();
		Vector3 com = body->get_global_transform().xform(body->get_center_of_mass());
		Vector3 velocity = body->get_linear_velocity();
		Vector3 spin = body->get_angular_velocity();
		for (Contact &c : contacts) {
			Wheel &w = wheels[c.wheel];
			c.forward = 0.0;
			c.sideways = 0.0;
			c.motor = 0.0;
			if (!c.on) {
				continue;
			}
			Vector3 arm = c.point - com;
			// The pull along the road reaches the chassis at the axle (its turn
			// went into the wheel's spin); only the sideways grip acts at the
			// tyre's patch (spawner.gd's _solve_wheels).
			Vector3 axle_arm = c.centre - com;
			Vector3 side = c.axle - c.normal * c.axle.dot(c.normal);
			if (side.length_squared() < 0.000001) {
				side = c.normal.cross(std::fabs((double)c.normal.y) < 0.9 ? Vector3(0, 1, 0) : Vector3(1, 0, 0));
			}
			side = side.normalized();
			Vector3 ahead = side.cross(c.normal);
			double radius = w.radius;
			double forward_k = inverse_mass + (double)ahead.dot(inverse_inertia.xform(axle_arm.cross(ahead)).cross(axle_arm))
					+ radius * radius / w.spin_inertia;
			double side_k = inverse_mass + (double)side.dot(inverse_inertia.xform(arm.cross(side)).cross(arm));
			c.limit = c.friction * c.push * p_delta;
			c.ahead = ahead;
			c.side = side;
			c.arm = arm;
			c.axle_arm = axle_arm;
			c.forward_mass = 1.0 / forward_k;
			c.side_mass = 1.0 / side_k;
		}
		for (int round = 0; round < WHEEL_ROUNDS; round++) {
			for (Contact &c : contacts) {
				Wheel &w = wheels[c.wheel];
				double inertia = w.spin_inertia;
				if (c.drive_on) {
					double most = c.drive_torque * p_delta;
					double total = g_clamp(c.motor + (c.drive_spin - w.spin) * inertia, -most, most);
					double step = total - c.motor;
					c.motor = total;
					w.spin = w.spin + step / inertia;
					spin -= inverse_inertia.xform(c.axle * (real_t)step);
				}
				if (!c.on) {
					continue;
				}
				double radius = w.radius;
				Vector3 here = velocity + spin.cross(c.arm) - c.ground_velocity;
				Vector3 at_axle = velocity + spin.cross(c.axle_arm) - c.ground_velocity;
				double forward = c.forward - ((double)at_axle.dot(c.ahead) - radius * w.spin) * c.forward_mass;
				double sideways = c.sideways - (double)here.dot(c.side) * c.side_mass;
				double size = std::sqrt(forward * forward + sideways * sideways);
				double limit = c.limit;
				if (size > limit) {
					// Sliding: back against the slide, as far as the grip goes (spawner.gd).
					double slide_f = (double)at_axle.dot(c.ahead) - radius * w.spin;
					double slide_s = (double)here.dot(c.side);
					double slide = std::sqrt(slide_f * slide_f + slide_s * slide_s);
					if (slide > WHEEL_SLIDE) {
						forward = -limit * slide_f / slide;
						sideways = -limit * slide_s / slide;
					} else {
						double share = limit / size;
						forward *= share;
						sideways *= share;
					}
				}
				double forward_step = forward - c.forward;
				Vector3 pull = c.ahead * (real_t)forward_step;
				Vector3 grip = c.side * (real_t)(sideways - c.sideways);
				c.forward = forward;
				c.sideways = sideways;
				velocity += (pull + grip) * (real_t)inverse_mass;
				spin += inverse_inertia.xform(c.axle_arm.cross(pull) + c.arm.cross(grip));
				w.spin = w.spin - radius * forward_step / inertia;
			}
		}
		Vector3 origin = body->get_global_position();
		for (Contact &c : contacts) {
			Wheel &w = wheels[c.wheel];
			if (c.motor != 0.0) {
				Vector3 torque = -c.axle * (real_t)(c.motor / p_delta);
				if (p_apply) {
					body->apply_torque(torque);
				}
				forces.append((int64_t)body->get_instance_id());
				forces.append(1);
				forces.append(torque);
				forces.append(Vector3());
			}
			if (!c.on) {
				continue;
			}
			Vector3 force = c.up * (real_t)c.push + c.side * (real_t)(c.sideways / p_delta);
			Vector3 pull = c.ahead * (real_t)(c.forward / p_delta);
			Vector3 offset = c.point - origin;
			Vector3 axle_at = c.centre - origin;
			if (p_apply) {
				body->apply_force(force, offset);
				body->apply_force(pull, axle_at);
			}
			forces.append((int64_t)body->get_instance_id());
			forces.append(0);
			forces.append(force);
			forces.append(offset);
			forces.append((int64_t)body->get_instance_id());
			forces.append(0);
			forces.append(pull);
			forces.append(axle_at);
			Vector3 here = velocity + spin.cross(c.arm) - c.ground_velocity;
			Vector3 at_axle = velocity + spin.cross(c.axle_arm) - c.ground_velocity;
			double forward_slip = (double)at_axle.dot(c.ahead) - w.radius * w.spin;
			double side_slip = (double)here.dot(c.side);
			w.slip = std::sqrt(forward_slip * forward_slip + side_slip * side_slip);
			if (c.ground != nullptr && !c.ground->is_freeze_enabled()) {
				Vector3 back = c.point - c.ground->get_global_position();
				if (p_apply) {
					c.ground->apply_force(-(force + pull), back);
					c.ground->set_sleeping(false);
				}
				forces.append((int64_t)c.ground->get_instance_id());
				forces.append(0);
				forces.append(-(force + pull));
				forces.append(back);
			}
			// As a jointed wheel's: its loads go into the chassis, not into the
			// stress the chassis's own parts are checked for (a hard knock, as
			// any part's, is what breaks it off).
		}
		if (p_apply) {
			body->set_sleeping(false);
		}
	}
	if (p_apply) {
		for (Wheel &w : wheels) {
			if (w.gone) {
				continue;
			}
			Dictionary out;
			out[o_speed] = w.spin * 60.0 / D_TAU;
			out[o_shaft] = w.spin * 60.0 / D_TAU;
			out[o_angle] = Math::rad_to_deg(w.setpoint);
			out[o_length] = (w.built - w.travel) / 0.25;   // blocks (Units.CELL)
			out[o_travel] = w.travel;
			out[o_load] = w.load;
			out[o_slip] = w.slip;
			out[o_grounded] = w.grounded ? 1.0 : 0.0;
			out[o_retracted] = w.retracted > 0.0 ? 1.0 : 0.0;
			out[o_retract_angle] = w.retract_from + (w.retract_to - w.retract_from) * (w.retract_up > 0.0 ? w.retracted / w.retract_up : 0.0);
			links.outputs[w.uid] = out;
		}
	}
	return broken;
}

PackedFloat64Array WheelKernel::state() const {
	PackedFloat64Array out;
	for (const Wheel &w : wheels) {
		out.append(w.spin);
		out.append(w.rate);
		out.append(w.setpoint);
		out.append(w.steer_rate);
		out.append(w.hold);
		out.append(w.travel);
		out.append(w.load);
		out.append(w.slip);
		out.append(w.retracted);
		out.append(w.grounded ? 1.0 : 0.0);
		out.append(w.latched ? 1.0 : 0.0);
	}
	return out;
}

void WheelKernel::set_state(const PackedFloat64Array &p_state) {
	for (size_t i = 0; i < wheels.size() && (int64_t)(i * 11 + 10) < p_state.size(); i++) {
		Wheel &w = wheels[i];
		const double *s = p_state.ptr() + i * 11;
		w.spin = s[0];
		w.rate = s[1];
		w.setpoint = s[2];
		w.steer_rate = s[3];
		w.hold = s[4];
		w.travel = s[5];
		w.load = s[6];
		w.slip = s[7];
		w.retracted = s[8];
		w.grounded = s[9] != 0.0;
		w.latched = s[10] != 0.0;
	}
}

PackedVector3Array WheelKernel::poses() const {
	PackedVector3Array out;
	for (const Wheel &w : wheels) {
		out.append(w.centre);
		out.append(w.velocity);
		out.append(w.basis.get_column(0));
		out.append(w.basis.get_column(1));
		out.append(w.basis.get_column(2));
	}
	return out;
}

void WheelKernel::_bind_methods() {
	ClassDB::bind_method(D_METHOD("setup", "wheels"), &WheelKernel::setup);
	ClassDB::bind_method(D_METHOD("set_exclude", "rids"), &WheelKernel::set_exclude);
	ClassDB::bind_method(D_METHOD("run", "spawner", "delta", "stressed", "applied", "apply"), &WheelKernel::run);
	ClassDB::bind_method(D_METHOD("state"), &WheelKernel::state);
	ClassDB::bind_method(D_METHOD("set_state", "state"), &WheelKernel::set_state);
	ClassDB::bind_method(D_METHOD("poses"), &WheelKernel::poses);
	ClassDB::bind_method(D_METHOD("last_forces"), &WheelKernel::last_forces);
}

} // namespace iw
