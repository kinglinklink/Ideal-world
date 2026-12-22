#include "drive_kernel.h"

#include <godot_cpp/classes/hinge_joint3d.hpp>
#include <godot_cpp/classes/rigid_body3d.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/math.hpp>
#include <godot_cpp/core/object.hpp>
#include <godot_cpp/variant/basis.hpp>
#include <godot_cpp/variant/transform3d.hpp>

#include <cmath>

using namespace godot;

namespace iw {

static const double D_PI = 3.1415926535897932384626433833;
static const double D_TAU = 6.2831853071795864769252867666;
static const double SERVO_GAIN = 0.2;   // spawner.gd

// GDScript's clampf, signf, maxf (Godot's CLAMP, SIGN, MAX macros).
static inline double g_clamp(double v, double lo, double hi) { return v < lo ? lo : (v > hi ? hi : v); }
static inline double g_sign(double v) { return v == 0 ? 0.0 : (v < 0 ? -1.0 : 1.0); }
static inline double g_max(double a, double b) { return a > b ? a : b; }
static inline double g_min(double a, double b) { return a < b ? a : b; }

// GDScript's float(): a Variant that is a number or a bool.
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

static const char *OUT_NAMES[DriveKernel::OUTS] = { "shaft_speed", "angle", "speed", "position", "near_top" };

static inline Object *object_of(uint64_t p_id) {
	if (p_id == 0) {
		return nullptr;
	}
	return ObjectDB::get_instance(ObjectID(p_id));
}

static inline uint64_t id_of(const Variant &v) {
	Object *o = v;
	return o ? (uint64_t)o->get_instance_id() : 0;
}

void DriveKernel::set_tables(const Dictionary &p_records, const Dictionary &p_dead, const Dictionary &p_inputs,
		const Dictionary &p_mice, const Dictionary &p_pads, const Dictionary &p_outputs) {
	records = p_records;
	dead = p_dead;
	inputs = p_inputs;
	mice = p_mice;
	pads = p_pads;
	outputs = p_outputs;
}

void DriveKernel::set_links(const PackedInt64Array &p_sources, const PackedStringArray &p_ports,
		const PackedInt32Array &p_kinds, const PackedFloat64Array &p_constants) {
	links.clear();
	for (int64_t i = 0; i < p_sources.size(); i++) {
		Link l;
		l.source = p_sources[i];
		l.port = p_ports[i];
		l.kind = p_kinds[i] & 15;
		l.has_const = (p_kinds[i] & 16) != 0;
		l.constant = p_constants[i];
		links.push_back(l);
	}
}

void DriveKernel::set_turners(const PackedInt64Array &p_uids, const PackedInt32Array &p_roles, const Array &p_joints,
		const Array &p_a, const Array &p_b, const PackedVector3Array &p_vectors,
		const PackedFloat64Array &p_params, const PackedInt32Array &p_links, const PackedFloat64Array &p_state) {
	turners.clear();
	turner_of.clear();
	for (int64_t i = 0; i < p_uids.size(); i++) {
		Turner t;
		t.uid = p_uids[i];
		t.role = p_roles[i];
		t.joint = id_of(p_joints[i]);
		t.a = id_of(p_a[i]);
		t.b = id_of(p_b[i]);
		t.axis = p_vectors[i * 3];
		t.from = p_vectors[i * 3 + 1];
		t.to = p_vectors[i * 3 + 2];
		for (int k = 0; k < 8; k++) {
			t.p[k] = p_params[i * 8 + k];
		}
		for (int k = 0; k < PORTS; k++) {
			t.link[k] = p_links[i * PORTS + k];
		}
		const double *s = p_state.ptr() + i * 9;
		t.angle = s[0];
		t.last = s[1];
		t.spin = s[2];
		t.rate = s[3];
		t.setpoint = s[4];
		t.hold = s[5];
		t.asked = s[6];
		t.motor_on = s[7] != 0.0;
		t.grip = s[8];
		t.out_keys = 0;
		t.written_tick = -1;
		turner_of[t.uid] = (int32_t)turners.size();
		turners.push_back(t);
	}
}

PackedFloat64Array DriveKernel::turner_state() const {
	PackedFloat64Array out;
	out.resize(turners.size() * 9);
	double *w = out.ptrw();
	for (size_t i = 0; i < turners.size(); i++) {
		const Turner &t = turners[i];
		w[i * 9 + 0] = t.angle;
		w[i * 9 + 1] = t.last;
		w[i * 9 + 2] = t.spin;
		w[i * 9 + 3] = t.rate;
		w[i * 9 + 4] = t.setpoint;
		w[i * 9 + 5] = t.hold;
		w[i * 9 + 6] = t.asked;
		w[i * 9 + 7] = t.motor_on ? 1.0 : 0.0;
		w[i * 9 + 8] = t.grip;
	}
	return out;
}

void DriveKernel::set_turn_sign(double p_sign, bool p_known, int64_t p_votes) {
	turn_sign = p_sign;
	turn_sign_known = p_known;
	turn_votes = p_votes;
}

PackedFloat64Array DriveKernel::turn_sign_state() const {
	PackedFloat64Array out;
	out.push_back(turn_sign);
	out.push_back(turn_sign_known ? 1.0 : 0.0);
	out.push_back((double)turn_votes);
	return out;
}

// spawner.gd read_output, with this tick's turner outputs read first (in the
// GDScript they are in _outputs by then).
double DriveKernel::input(int32_t p_link, int64_t p_occupied_seat) const {
	const Link &l = links[p_link];
	const double unlinked = 0.0;
	if (!records.has(l.source)) {
		return unlinked;
	}
	if (dead.has(l.source)) {
		return 0.0;
	}
	switch (l.kind) {
		case L_INPUT:
		case L_MOUSE:
		case L_PAD: {
			const Dictionary &table = l.kind == L_INPUT ? inputs : (l.kind == L_MOUSE ? mice : pads);
			Variant state = table.get(l.source, Variant());
			if (state.get_type() != Variant::DICTIONARY) {
				return 0.0;
			}
			Dictionary d = state;
			return to_double(d.get(l.port, 0.0));
		}
		case L_SEAT: {
			bool occupied = l.port == String("occupied");
			if (occupied || p_occupied_seat != l.source) {
				return (p_occupied_seat == l.source && occupied) ? 1.0 : 0.0;
			}
		} break;
		default:
			break;
	}
	auto found = turner_of.find(l.source);
	if (found != turner_of.end()) {
		const Turner &t = turners[found->second];
		if (t.written_tick == tick_count) {
			for (int k = 0; k < OUTS; k++) {
				if ((t.out_keys & (1 << k)) && l.port == String(OUT_NAMES[k])) {
					return t.out[k];
				}
			}
			return 0.0;
		}
	}
	Variant reported = outputs.get(l.source, Variant());
	if (reported.get_type() == Variant::DICTIONARY) {
		Dictionary d = reported;
		return to_double(d.get(l.port, 0.0));
	}
	if (l.has_const) {
		return l.constant;
	}
	return 0.0;
}

void DriveKernel::wake(uint64_t p_body) {
	Act a;
	a.kind = A_WAKE;
	a.object = p_body;
	a.what = 0;
	a.value = 0.0;
	acts.push_back(a);
}

// spawner.gd _set_turner_motor.
void DriveKernel::set_motor(Turner &t, bool p_on, double p_wanted, double p_max_torque, int64_t p_ticks) {
	double asked = t.asked;
	bool motor_on = t.motor_on;
	double spin = t.spin;
	if (!turn_sign_known && motor_on && std::fabs(asked) > 0.05) {
		if (std::fabs(spin - asked) < 0.25 * std::fabs(asked)) {
			turn_votes += 1;
		} else if (std::fabs(spin + asked) < 0.25 * std::fabs(asked)) {
			turn_votes -= 1;
		}
		if (turn_votes >= 3) {
			turn_sign_known = true;
		} else if (turn_votes <= -3) {
			turn_sign = -turn_sign;
			turn_sign_known = true;
			asked = INFINITY;
		}
	}
	if (p_max_torque != t.grip) {
		acts.push_back({ A_PARAM, t.joint, (int64_t)HingeJoint3D::PARAM_MOTOR_MAX_IMPULSE, p_max_torque / (double)p_ticks });
		t.grip = p_max_torque;
	}
	if (p_on != motor_on) {
		acts.push_back({ A_FLAG, t.joint, (int64_t)HingeJoint3D::FLAG_ENABLE_MOTOR, p_on ? 1.0 : 0.0 });
		t.motor_on = p_on;
		if (p_on) {
			asked = INFINITY;
		}
	}
	if (!p_on) {
		t.asked = 0.0;
		return;
	}
	if (p_wanted != asked) {
		acts.push_back({ A_PARAM, t.joint, (int64_t)HingeJoint3D::PARAM_MOTOR_TARGET_VELOCITY, turn_sign * p_wanted });
	}
	t.asked = p_wanted;
	if (std::fabs(p_wanted - spin) > 0.005) {
		wake(t.a);
		wake(t.b);
	}
}

static inline void put(DriveKernel::Turner &t, int p_key, double p_value) {
	t.out_keys |= 1 << p_key;
	t.out[p_key] = p_value;
}

int64_t DriveKernel::run_turners(double p_delta, int64_t p_ticks, int64_t p_occupied_seat, bool p_apply, bool p_log) {
	tick_count++;
	acts.clear();
	int64_t dropped = 0;
	std::vector<int32_t> wrote;
	wrote.reserve(turners.size());
	for (size_t i = 0; i < turners.size(); i++) {
		Turner &t = turners[i];
		RigidBody3D *a_body = Object::cast_to<RigidBody3D>(object_of(t.a));
		RigidBody3D *b_body = Object::cast_to<RigidBody3D>(object_of(t.b));
		if (a_body == nullptr || b_body == nullptr) {
			dropped++;
			continue;
		}
		// _measure_turner
		Basis a_frame = a_body->get_global_transform().basis;
		Vector3 axis = a_frame.xform(t.axis).normalized();
		Vector3 from = a_frame.xform(t.from);
		Vector3 to = b_body->get_global_transform().basis.xform(t.to);
		double wrapped = std::atan2((double)axis.dot(from.cross(to)), (double)from.dot(to));
		t.angle = t.angle + Math::wrapf(wrapped - t.last, -D_PI, D_PI);
		t.last = wrapped;
		t.spin = (double)(b_body->get_angular_velocity() - a_body->get_angular_velocity()).dot(axis);

		const double angle = t.angle;
		const double spin = t.spin;
		const double rpm = spin * 60.0 / D_TAU;
		t.out_keys = 0;
		bool writes = true;
#define IN(port) (t.link[port] >= 0 ? input(t.link[port], p_occupied_seat) : 0.0)
#define HAS(port) (t.link[port] >= 0)
		switch (t.role) {
			case MOTOR: {
				double top_spin = t.p[0] * D_TAU / 60.0;
				double ramp = t.p[1] * D_TAU / 60.0;
				double rate = t.rate;
				double command = g_clamp(IN(P_SPEED), -1.0, 1.0);
				if (IN(P_CCW) != 0.0) {
					command += 1.0;
				}
				if (IN(P_CW) != 0.0) {
					command -= 1.0;
				}
				command = g_clamp(command, -1.0, 1.0);
				double max_torque = t.p[2];
				double braking = g_clamp(IN(P_BRAKE), 0.0, 1.0);
				if (braking > 0.0) {
					t.rate = 0.0;
					set_motor(t, true, 0.0, max_torque * braking, p_ticks);
				} else if (command == 0.0 && t.p[3] != 0.0) {
					t.rate = spin;
					set_motor(t, false, 0.0, max_torque, p_ticks);
				} else if (t.p[4] != 0.0) {
					t.rate = spin;
					set_motor(t, true, g_sign(command) * top_spin, max_torque * std::fabs(command), p_ticks);
				} else {
					rate = Math::move_toward(rate, command * top_spin, ramp * p_delta);
					t.rate = rate;
					set_motor(t, true, rate, max_torque, p_ticks);
				}
				put(t, O_SHAFT_SPEED, rpm);
			} break;
			case SERVO: {
				bool go_positive = IN(P_POSITIVE) != 0.0;
				bool go_negative = IN(P_NEGATIVE) != 0.0;
				double target = t.p[0];
				bool commanded = true;
				if (go_positive && !go_negative) {
					target = t.p[1];
				} else if (go_negative && !go_positive) {
					target = t.p[2];
				} else if (HAS(P_ANGLE)) {
					target = Math::deg_to_rad(input(t.link[P_ANGLE], p_occupied_seat));
				} else {
					commanded = false;
					if (t.p[3] != 0.0) {
						target = t.hold;
					}
				}
				// _ease_toward, returned as a Vector2 (float)
				double setpoint = t.setpoint;
				double rate = t.rate;
				double top_speed = t.p[4];
				double easing = t.p[5];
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
				t.setpoint = (double)ex;
				t.rate = (double)ey;
				if (commanded) {
					t.hold = (double)ex;
				}
				double wanted = (double)ey + SERVO_GAIN * ((double)ex - angle) / p_delta;
				set_motor(t, true, wanted, t.p[6], p_ticks);
				put(t, O_ANGLE, Math::rad_to_deg(angle));
			} break;
			case CLUTCH: {
				bool engaged = t.p[0] != 0.0;
				double share = 1.0;
				if (HAS(P_ENGAGE)) {
					engaged = IN(P_ENGAGE) != 0.0;
				}
				if (HAS(P_AMOUNT)) {
					share = g_clamp(IN(P_AMOUNT), 0.0, 1.0);
					if (!HAS(P_ENGAGE)) {
						engaged = share > 0.0;
					}
				}
				set_motor(t, engaged, 0.0, t.p[1] * share, p_ticks);
				writes = false;
			} break;
			case BRAKE: {
				bool braking = IN(P_BRAKE) != 0.0;
				double squeeze = 1.0;
				if (!braking && HAS(P_AMOUNT)) {
					squeeze = g_clamp(IN(P_AMOUNT), 0.0, 1.0);
					braking = squeeze > 0.0;
				}
				set_motor(t, braking, 0.0, t.p[0] * squeeze, p_ticks);
				put(t, O_SPEED, rpm);
			} break;
			case CRANK: {
				double thr = t.p[0];
				double rod = t.p[1];
				double turned = Math::fposmod(angle, D_TAU);
				double reach = thr * std::cos(turned) + std::sqrt(g_max(rod * rod - std::pow(thr * std::sin(turned), 2.0), 0.0));
				put(t, O_ANGLE, Math::rad_to_deg(angle));
				put(t, O_SPEED, rpm);
				put(t, O_POSITION, reach);
				put(t, O_NEAR_TOP, (turned < Math::deg_to_rad(15.0) || turned > D_TAU - Math::deg_to_rad(15.0)) ? 1.0 : 0.0);
			} break;
			case HINGE:
				put(t, O_ANGLE, Math::rad_to_deg(angle));
				break;
			default:
				put(t, O_SPEED, rpm);
				break;
		}
#undef IN
#undef HAS
		if (writes) {
			t.written_tick = tick_count;
			wrote.push_back((int32_t)i);
		}
	}
	if (p_apply) {
		for (const Act &a : acts) {
			Object *o = object_of(a.object);
			if (o == nullptr) {
				continue;
			}
			if (a.kind == A_WAKE) {
				RigidBody3D *body = Object::cast_to<RigidBody3D>(o);
				if (body != nullptr && !body->is_freeze_enabled()) {
					body->set_sleeping(false);
				}
			} else {
				HingeJoint3D *joint = Object::cast_to<HingeJoint3D>(o);
				if (joint == nullptr) {
					continue;
				}
				if (a.kind == A_PARAM) {
					joint->set_param((HingeJoint3D::Param)a.what, a.value);
				} else {
					joint->set_flag((HingeJoint3D::Flag)a.what, a.value != 0.0);
				}
			}
		}
		for (int32_t i : wrote) {
			write_outputs(turners[i]);
		}
	}
	if (!p_log && !p_apply) {
		acts.clear();
	}
	return dropped;
}

void DriveKernel::write_outputs(const Turner &t) {
	Dictionary d;
	for (int k = 0; k < OUTS; k++) {
		if (t.out_keys & (1 << k)) {
			d[String(OUT_NAMES[k])] = t.out[k];
		}
	}
	outputs[t.uid] = d;
}

Array DriveKernel::actions() const {
	Array out;
	for (const Act &a : acts) {
		Array item;
		item.push_back(a.kind);
		item.push_back((int64_t)a.object);
		item.push_back(a.what);
		item.push_back(a.value);
		out.push_back(item);
	}
	return out;
}

Dictionary DriveKernel::turner_outputs() const {
	Dictionary out;
	for (const Turner &t : turners) {
		if (t.written_tick != tick_count) {
			continue;
		}
		Dictionary d;
		for (int k = 0; k < OUTS; k++) {
			if (t.out_keys & (1 << k)) {
				d[String(OUT_NAMES[k])] = t.out[k];
			}
		}
		out[t.uid] = d;
	}
	return out;
}

void DriveKernel::_bind_methods() {
	ClassDB::bind_method(D_METHOD("set_tables", "records", "dead", "inputs", "mice", "pads", "outputs"), &DriveKernel::set_tables);
	ClassDB::bind_method(D_METHOD("set_links", "sources", "ports", "kinds", "constants"), &DriveKernel::set_links);
	ClassDB::bind_method(D_METHOD("set_turners", "uids", "roles", "joints", "a", "b", "vectors", "params", "links", "state"), &DriveKernel::set_turners);
	ClassDB::bind_method(D_METHOD("turner_state"), &DriveKernel::turner_state);
	ClassDB::bind_method(D_METHOD("set_turn_sign", "sign", "known", "votes"), &DriveKernel::set_turn_sign);
	ClassDB::bind_method(D_METHOD("turn_sign_state"), &DriveKernel::turn_sign_state);
	ClassDB::bind_method(D_METHOD("run_turners", "delta", "ticks", "occupied_seat", "apply", "log"), &DriveKernel::run_turners);
	ClassDB::bind_method(D_METHOD("actions"), &DriveKernel::actions);
	ClassDB::bind_method(D_METHOD("turner_outputs"), &DriveKernel::turner_outputs);
}

} // namespace iw
