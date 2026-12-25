#include "drive_kernel.h"

#include <godot_cpp/classes/generic6_dof_joint3d.hpp>
#include <godot_cpp/classes/hinge_joint3d.hpp>
#include <godot_cpp/classes/node3d.hpp>
#include <godot_cpp/classes/rigid_body3d.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/math.hpp>
#include <godot_cpp/core/object.hpp>
#include <godot_cpp/variant/basis.hpp>
#include <godot_cpp/variant/transform3d.hpp>

#include <godot_cpp/variant/utility_functions.hpp>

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

static const char *OUT_NAMES[DriveKernel::OUTS] = { "shaft_speed", "angle", "speed", "position", "near_top", "length", "pressure", "state" };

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
	auto found = outs_of.find(l.source);
	if (found != outs_of.end()) {
		const Outs &o = outs[found->second];
		for (int k = 0; k < OUTS; k++) {
			if ((o.keys & (1 << k)) && l.port == String(OUT_NAMES[k])) {
				return o.out[k];
			}
		}
		return 0.0;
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

void DriveKernel::act(int p_kind, uint64_t p_object, int64_t p_what, double p_value) {
	Act a;
	a.kind = p_kind;
	a.object = p_object;
	a.what = p_what;
	a.value = p_value;
	acts.push_back(a);
}

DriveKernel::Outs &DriveKernel::begin_outs(int64_t p_uid) {
	auto found = outs_of.find(p_uid);
	if (found != outs_of.end()) {
		Outs &o = outs[found->second];
		o.keys = 0;
		return o;
	}
	Outs o;
	o.uid = p_uid;
	o.keys = 0;
	outs_of[p_uid] = (int32_t)outs.size();
	outs.push_back(o);
	return outs.back();
}

void DriveKernel::begin_pass() {
	acts.clear();
	pass_dicts.clear();
	outs.clear();
	outs_of.clear();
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
		act(A_PARAM, t.joint, (int64_t)HingeJoint3D::PARAM_MOTOR_MAX_IMPULSE, p_max_torque / (double)p_ticks);
		t.grip = p_max_torque;
	}
	if (p_on != motor_on) {
		act(A_FLAG, t.joint, (int64_t)HingeJoint3D::FLAG_ENABLE_MOTOR, p_on ? 1.0 : 0.0);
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
		act(A_PARAM, t.joint, (int64_t)HingeJoint3D::PARAM_MOTOR_TARGET_VELOCITY, turn_sign * p_wanted);
	}
	t.asked = p_wanted;
	if (std::fabs(p_wanted - spin) > 0.005) {
		act(A_WAKE, t.a);
		act(A_WAKE, t.b);
	}
}

static inline void put(DriveKernel::Outs &o, int p_key, double p_value) {
	o.keys |= 1 << p_key;
	o.out[p_key] = p_value;
}

int64_t DriveKernel::run_turners(double p_delta, int64_t p_ticks, int64_t p_occupied_seat, bool p_apply, bool p_log) {
	begin_pass();
	int64_t dropped = 0;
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
		double wrapped = UtilityFunctions::atan2((double)axis.dot(from.cross(to)), (double)from.dot(to));
		t.angle = t.angle + Math::wrapf(wrapped - t.last, -D_PI, D_PI);
		t.last = wrapped;
		t.spin = (double)(b_body->get_angular_velocity() - a_body->get_angular_velocity()).dot(axis);

		const double angle = t.angle;
		const double spin = t.spin;
		const double rpm = spin * 60.0 / D_TAU;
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
				put(begin_outs(t.uid), O_SHAFT_SPEED, rpm);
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
				put(begin_outs(t.uid), O_ANGLE, Math::rad_to_deg(angle));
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
			} break;
			case BRAKE: {
				bool braking = IN(P_BRAKE) != 0.0;
				double squeeze = 1.0;
				if (!braking && HAS(P_AMOUNT)) {
					squeeze = g_clamp(IN(P_AMOUNT), 0.0, 1.0);
					braking = squeeze > 0.0;
				}
				set_motor(t, braking, 0.0, t.p[0] * squeeze, p_ticks);
				put(begin_outs(t.uid), O_SPEED, rpm);
			} break;
			case CRANK: {
				double thr = t.p[0];
				double rod = t.p[1];
				double turned = Math::fposmod(angle, D_TAU);
				double reach = thr * UtilityFunctions::cos(turned) + std::sqrt(g_max(rod * rod - UtilityFunctions::pow(thr * UtilityFunctions::sin(turned), 2.0), 0.0));
				Outs &o = begin_outs(t.uid);
				put(o, O_ANGLE, Math::rad_to_deg(angle));
				put(o, O_SPEED, rpm);
				put(o, O_POSITION, reach);
				put(o, O_NEAR_TOP, (turned < Math::deg_to_rad(15.0) || turned > D_TAU - Math::deg_to_rad(15.0)) ? 1.0 : 0.0);
			} break;
			case HINGE:
				put(begin_outs(t.uid), O_ANGLE, Math::rad_to_deg(angle));
				break;
			default:
				put(begin_outs(t.uid), O_SPEED, rpm);
				break;
		}
#undef IN
#undef HAS
	}
	finish_pass(p_apply);
	if (!p_log && !p_apply) {
		acts.clear();
	}
	return dropped;
}

// Puts this pass's settings, wakes, forces and outputs on, in order.
void DriveKernel::finish_pass(bool p_apply) {
	if (!p_apply) {
		return;
	}
	for (const Act &a : acts) {
		Object *o = object_of(a.object);
		if (o == nullptr) {
			continue;
		}
		switch (a.kind) {
			case A_WAKE: {
				RigidBody3D *body = Object::cast_to<RigidBody3D>(o);
				if (body != nullptr && !body->is_freeze_enabled()) {
					body->set_sleeping(false);
				}
			} break;
			case A_UNSLEEP: {
				RigidBody3D *body = Object::cast_to<RigidBody3D>(o);
				if (body != nullptr) {
					body->set_sleeping(false);
				}
			} break;
			case A_FORCE: {
				RigidBody3D *body = Object::cast_to<RigidBody3D>(o);
				if (body != nullptr) {
					body->apply_force(a.v1, a.v2);
				}
			} break;
			case A_PARAM:
			case A_FLAG: {
				HingeJoint3D *joint = Object::cast_to<HingeJoint3D>(o);
				if (joint == nullptr) {
					break;
				}
				if (a.kind == A_PARAM) {
					joint->set_param((HingeJoint3D::Param)a.what, a.value);
				} else {
					joint->set_flag((HingeJoint3D::Flag)a.what, a.value != 0.0);
				}
			} break;
			case A_PARAM_X: {
				Generic6DOFJoint3D *joint = Object::cast_to<Generic6DOFJoint3D>(o);
				if (joint != nullptr) {
					joint->set_param_x((Generic6DOFJoint3D::Param)a.what, a.value);
				}
			} break;
			case A_TRANSFORM: {
				Node3D *node = Object::cast_to<Node3D>(o);
				if (node != nullptr) {
					node->set_transform(a.t);
				}
			} break;
		}
	}
	for (const Outs &o : outs) {
		Dictionary d;
		for (int k = 0; k < OUTS; k++) {
			if (o.keys & (1 << k)) {
				d[String(OUT_NAMES[k])] = o.out[k];
			}
		}
		outputs[o.uid] = d;
	}
}

Array DriveKernel::actions() const {
	Array out;
	for (const Act &a : acts) {
		Array item;
		item.push_back(a.kind);
		item.push_back((int64_t)a.object);
		if (a.kind == A_FORCE) {
			item.push_back(a.v1);
			item.push_back(a.v2);
		} else if (a.kind == A_TRANSFORM) {
			item.push_back(a.t);
		} else {
			item.push_back(a.what);
			item.push_back(a.value);
		}
		out.push_back(item);
	}
	return out;
}

Dictionary DriveKernel::pass_outputs() const {
	Dictionary out = pass_dicts.duplicate();
	for (const Outs &o : outs) {
		Dictionary d;
		for (int k = 0; k < OUTS; k++) {
			if (o.keys & (1 << k)) {
				d[String(OUT_NAMES[k])] = o.out[k];
			}
		}
		out[o.uid] = d;
	}
	return out;
}


void DriveKernel::set_engines(Object *p_engines, double p_cell) {
	engines = p_engines;
	engines_id = p_engines ? (uint64_t)p_engines->get_instance_id() : 0;
	cell = p_cell;
}

static const int SLIDER_PARAMS = 13;

void DriveKernel::set_sliders(const PackedInt64Array &p_uids, const PackedInt32Array &p_roles, const Array &p_joints,
		const Array &p_a, const Array &p_b, const Array &p_coils, const PackedVector3Array &p_vectors,
		const Array &p_places, const PackedFloat64Array &p_params, const PackedInt32Array &p_links,
		const PackedFloat64Array &p_state) {
	sliders.clear();
	for (int64_t i = 0; i < p_uids.size(); i++) {
		Slider s;
		s.uid = p_uids[i];
		s.role = p_roles[i];
		s.joint = id_of(p_joints[i]);
		s.a = id_of(p_a[i]);
		s.b = id_of(p_b[i]);
		s.coils = id_of(p_coils[i]);
		s.axis = p_vectors[i * 4];
		s.anchor_a = p_vectors[i * 4 + 1];
		s.anchor_b = p_vectors[i * 4 + 2];
		s.coils_size = p_vectors[i * 4 + 3];
		s.coils_place = p_places[i];
		const double *q = p_params.ptr() + i * SLIDER_PARAMS;
		s.start = q[0];
		s.longest = q[1];
		s.built = q[2];
		s.area = q[3];
		s.speed = q[4];
		s.easing = q[5];
		s.target_length = q[6];
		s.idle_hold = q[7] != 0.0;
		s.stiffness = q[8];
		s.damping = q[9];
		s.rest = q[10];
		s.sensing = q[11] != 0.0;
		s.hydraulic = q[12] != 0.0;
		for (int k = 0; k < SLIDER_PORTS; k++) {
			s.link[k] = p_links[i * SLIDER_PORTS + k];
		}
		const double *st = p_state.ptr() + i * 5;
		s.asked = st[0];
		s.rate = st[1];
		s.setpoint = st[2];
		s.hold = st[3];
		s.limit = st[4];
		sliders.push_back(s);
	}
}

PackedFloat64Array DriveKernel::slider_state() const {
	PackedFloat64Array out;
	out.resize(sliders.size() * 5);
	double *w = out.ptrw();
	for (size_t i = 0; i < sliders.size(); i++) {
		const Slider &s = sliders[i];
		w[i * 5 + 0] = s.asked;
		w[i * 5 + 1] = s.rate;
		w[i * 5 + 2] = s.setpoint;
		w[i * 5 + 3] = s.hold;
		w[i * 5 + 4] = s.limit;
	}
	return out;
}

void DriveKernel::set_slide_sign(double p_sign, bool p_known, int64_t p_votes) {
	slide_sign = p_sign;
	slide_sign_known = p_known;
	slide_votes = p_votes;
}

PackedFloat64Array DriveKernel::slide_sign_state() const {
	PackedFloat64Array out;
	out.push_back(slide_sign);
	out.push_back(slide_sign_known ? 1.0 : 0.0);
	out.push_back((double)slide_votes);
	return out;
}

// spawner.gd _set_slider_motor.
void DriveKernel::set_slider_motor(Slider &s, double p_wanted, double p_moving) {
	double asked = s.asked;
	if (!slide_sign_known && std::fabs(asked) > 0.02) {
		if (std::fabs(p_moving - asked) < 0.25 * std::fabs(asked)) {
			slide_votes += 1;
		} else if (std::fabs(p_moving + asked) < 0.25 * std::fabs(asked)) {
			slide_votes -= 1;
		}
		if (slide_votes >= 3) {
			slide_sign_known = true;
		} else if (slide_votes <= -3) {
			slide_sign = -slide_sign;
			slide_sign_known = true;
			asked = INFINITY;
		}
	}
	if (p_wanted != asked) {
		act(A_PARAM_X, s.joint, (int64_t)Generic6DOFJoint3D::PARAM_LINEAR_MOTOR_TARGET_VELOCITY, slide_sign * p_wanted);
	}
	s.asked = p_wanted;
	if (std::fabs(p_wanted - p_moving) > 0.001) {
		act(A_WAKE, s.a);
		act(A_WAKE, s.b);
	}
}

// spawner.gd velocity_at.
static inline Vector3 velocity_at(RigidBody3D *p_body, const Vector3 &p_arm) {
	Vector3 from_mass_centre = p_arm - p_body->get_global_transform().basis.xform(p_body->get_center_of_mass());
	return p_body->get_linear_velocity() + p_body->get_angular_velocity().cross(from_mass_centre);
}

static inline double ease_toward(double setpoint, double rate, double target, double top_speed, double easing,
		double delta, real_t &r_x, real_t &r_y) {
	double error = target - setpoint;
	double approach = top_speed;
	if (easing > 0.0) {
		approach = g_min(top_speed, std::sqrt(2.0 * easing * std::fabs(error)));
		rate = Math::move_toward(rate, g_sign(error) * approach, easing * delta);
	} else {
		rate = g_sign(error) * approach;
	}
	if (std::fabs(error) <= std::fabs(rate) * delta) {
		r_x = (real_t)target;
		r_y = (real_t)0.0;
	} else {
		r_x = (real_t)(setpoint + rate * delta);
		r_y = (real_t)rate;
	}
	return 0.0;
}

int64_t DriveKernel::run_sliders(double p_delta, int64_t p_ticks, int64_t p_occupied_seat, bool p_apply, bool p_log) {
	begin_pass();
	int64_t dropped = 0;
	Object *eng = engines_id != 0 ? object_of(engines_id) : nullptr;
	for (size_t i = 0; i < sliders.size(); i++) {
		Slider &s = sliders[i];
		RigidBody3D *a_body = Object::cast_to<RigidBody3D>(object_of(s.a));
		RigidBody3D *b_body = Object::cast_to<RigidBody3D>(object_of(s.b));
		if (a_body == nullptr || b_body == nullptr) {
			dropped++;
			continue;
		}
		Transform3D a_frame = a_body->get_global_transform();
		Vector3 axis = a_frame.basis.xform(s.axis).normalized();
		Vector3 point_a = a_body->get_global_transform().xform(s.anchor_a);
		Vector3 point_b = b_body->get_global_transform().xform(s.anchor_b);
		double out = (double)(point_b - point_a).dot(axis);
		Vector3 speed_b = velocity_at(b_body, point_b - b_body->get_global_position());
		Vector3 speed_a = velocity_at(a_body, point_a - a_body->get_global_position());
		double moving = (double)(speed_b - speed_a).dot(axis);

		if (s.role == S_SPRING) {
			// _run_spring
			double length = s.built + out;
			double stiffness = s.stiffness;
			double damping = s.damping;
			double looseness = 0.0;
			if (!a_body->is_freeze_enabled()) {
				looseness += 1.0 / (double)a_body->get_mass();
			}
			if (!b_body->is_freeze_enabled()) {
				looseness += 1.0 / (double)b_body->get_mass();
			}
			if (looseness > 0.0) {
				double shared_mass = 1.0 / looseness;
				stiffness = g_min(stiffness, 0.25 * shared_mass / (p_delta * p_delta));
				damping = g_min(damping, 0.5 * shared_mass / p_delta);
				double force = stiffness * (s.rest - length) - damping * moving;
				if (std::fabs(force) > 0.0001) {
					if (!a_body->is_freeze_enabled()) {
						act(A_UNSLEEP, s.a);
						Act f;
						f.kind = A_FORCE;
						f.object = s.a;
						f.what = 0;
						f.value = 0.0;
						f.v1 = -axis * (real_t)force;
						f.v2 = point_a - a_body->get_global_position();
						acts.push_back(f);
					}
					if (!b_body->is_freeze_enabled()) {
						act(A_UNSLEEP, s.b);
						Act f;
						f.kind = A_FORCE;
						f.object = s.b;
						f.what = 0;
						f.value = 0.0;
						f.v1 = axis * (real_t)force;
						f.v2 = point_b - b_body->get_global_position();
						acts.push_back(f);
					}
				}
				if (s.coils != 0 && object_of(s.coils) != nullptr && s.built > 0.0) {
					const Transform3D &place = s.coils_place;
					double stretch = g_max(length / s.built, 0.05);
					Act c;
					c.kind = A_TRANSFORM;
					c.object = s.coils;
					c.what = 0;
					c.value = 0.0;
					c.t = Transform3D(
							Basis(place.basis.get_column(0) * s.coils_size.x,
									place.basis.get_column(1) * (real_t)((double)s.coils_size.y * stretch),
									place.basis.get_column(2) * s.coils_size.z),
							place.origin + place.basis.get_column(1) * (real_t)(out * 0.5));
					acts.push_back(c);
				}
			}
			put(begin_outs(s.uid), O_LENGTH, (s.built + out) / cell);
			continue;
		}
		if (s.role == S_CYLINDER) {
			if (s.hydraulic) {
				double speed = 0.0;
				double limit_raw = 20000000.0 * 0.01;
				if (eng != nullptr) {
					Array drive = eng->call("hydraulic_drive", s.uid, out);
					speed = to_double(drive[0]);
					limit_raw = to_double(drive[1]);
				}
				double limit = g_max(limit_raw, 1.0);
				if (std::fabs(limit - s.limit) > limit * 0.01) {
					act(A_PARAM_X, s.joint, (int64_t)Generic6DOFJoint3D::PARAM_LINEAR_MOTOR_FORCE_LIMIT, limit);
					s.limit = limit;
				}
				double setpoint = g_clamp(s.setpoint + speed * p_delta, 0.0, s.longest);
				s.setpoint = setpoint;
				set_slider_motor(s, speed * ((setpoint > 0.0 && setpoint < s.longest) ? 1.0 : 0.0) + SERVO_GAIN * (setpoint - out) / p_delta, moving);
				continue;
			}
			double force = 0.0;
			if (eng != nullptr) {
				force = to_double(eng->call("cylinder_force", s.uid, out, moving, p_delta));
			}
			if (out < 0.0) {
				double looseness = 0.0;
				if (!a_body->is_freeze_enabled()) {
					looseness += 1.0 / (double)a_body->get_mass();
				}
				if (!b_body->is_freeze_enabled()) {
					looseness += 1.0 / (double)b_body->get_mass();
				}
				if (looseness > 0.0) {
					double shared_mass = 1.0 / looseness;
					force += 0.2 * shared_mass / (p_delta * p_delta) * -out - 0.5 * shared_mass / p_delta * g_min(moving, 0.0);
				}
			}
			force = g_clamp(force, -50000000.0, 50000000.0);
			if (std::fabs(force) > 0.0001) {
				if (!a_body->is_freeze_enabled()) {
					act(A_UNSLEEP, s.a);
					Act f;
					f.kind = A_FORCE;
					f.object = s.a;
					f.what = 0;
					f.value = 0.0;
					f.v1 = -axis * (real_t)force;
					f.v2 = point_a - a_body->get_global_position();
					acts.push_back(f);
				}
				if (!b_body->is_freeze_enabled()) {
					act(A_UNSLEEP, s.b);
					Act f;
					f.kind = A_FORCE;
					f.object = s.b;
					f.what = 0;
					f.value = 0.0;
					f.v1 = axis * (real_t)force;
					f.v2 = point_b - b_body->get_global_position();
					acts.push_back(f);
				}
			}
			continue;
		}
		if (s.sensing) {
			// _run_load_cell
			double looseness = 0.0;
			if (!a_body->is_freeze_enabled()) {
				looseness += 1.0 / (double)a_body->get_mass();
			}
			if (!b_body->is_freeze_enabled()) {
				looseness += 1.0 / (double)b_body->get_mass();
			}
			double force = 0.0;
			if (looseness > 0.0) {
				double shared_mass = 1.0 / looseness;
				force = -0.2 * shared_mass / (p_delta * p_delta) * out - 0.5 * shared_mass / p_delta * moving;
				if (!a_body->is_freeze_enabled()) {
					Act f;
					f.kind = A_FORCE;
					f.object = s.a;
					f.what = 0;
					f.value = 0.0;
					f.v1 = -axis * (real_t)force;
					f.v2 = point_a - a_body->get_global_position();
					acts.push_back(f);
				}
				if (!b_body->is_freeze_enabled()) {
					Act f;
					f.kind = A_FORCE;
					f.object = s.b;
					f.what = 0;
					f.value = 0.0;
					f.v1 = axis * (real_t)force;
					f.v2 = point_b - b_body->get_global_position();
					acts.push_back(f);
				}
			}
			Outs &o = begin_outs(s.uid);
			put(o, O_LENGTH, (s.start + out) / cell);
			put(o, O_PRESSURE, force / g_max(s.area, 0.0001) / 1000.0);
			continue;
		}
		double start = s.start;
		double longest = s.longest;
		double target = 0.0;
		double top_speed = 5.0;   // SOLENOID_SPEED
		double easing = 0.0;
#define IN(port) (s.link[port] >= 0 ? input(s.link[port], p_occupied_seat) : 0.0)
		if (s.role == S_PISTON) {
			top_speed = s.speed;
			easing = s.easing;
			bool commanded = true;
			if (IN(SP_EXTEND) != 0.0) {
				target = s.target_length - start;
			} else if (s.link[SP_LENGTH] >= 0) {
				target = input(s.link[SP_LENGTH], p_occupied_seat) * cell - start;
			} else {
				commanded = false;
				if (s.idle_hold) {
					target = s.hold;
				}
			}
			if (commanded) {
				s.hold = s.setpoint;
			}
		} else if (IN(SP_ON) != 0.0) {
			target = longest;
		}
#undef IN
		target = g_clamp(target, -start, longest - start);
		real_t ex, ey;
		ease_toward(s.setpoint, s.rate, target, top_speed, easing, p_delta, ex, ey);
		s.setpoint = (double)ex;
		s.rate = (double)ey;
		double wanted = (double)ey + SERVO_GAIN * ((double)ex - out) / p_delta;
		set_slider_motor(s, wanted, moving);
		Outs &o = begin_outs(s.uid);
		if (s.role == S_PISTON) {
			put(o, O_LENGTH, (start + out) / cell);
			put(o, O_PRESSURE, 0.0);
		} else {
			put(o, O_STATE, out > longest * 0.5 ? 1.0 : 0.0);
		}
	}
	finish_pass(p_apply);
	if (!p_log && !p_apply) {
		acts.clear();
	}
	return dropped;
}


void DriveKernel::set_gates(const PackedInt64Array &p_uids, const Array &p_dicts, const Array &p_bodies, const PackedInt32Array &p_links) {
	gates.clear();
	for (int64_t i = 0; i < p_uids.size(); i++) {
		Item g;
		g.uid = p_uids[i];
		g.dict = p_dicts[i];
		g.body = id_of(p_bodies[i]);
		g.link = p_links[i];
		gates.push_back(g);
	}
}

PackedInt32Array DriveKernel::run_gates(double p_delta, int64_t p_occupied_seat, Object *p_spawner, int64_t p_change_count, bool p_apply) {
	PackedInt32Array sorted;
	sorted.resize(gates.size());
	int32_t *w = sorted.ptrw();
	static const StringName run_gate("_run_gate");
	begin_pass();
	static const String s_payload("payload"), s_held("held"), s_held_at("held_at"), s_waiting("waiting"),
			s_used("used"), s_loaded("loaded"), s_reloads("reloads");
	bool handed = false;
	for (size_t i = 0; i < gates.size(); i++) {
		Item &g = gates[i];
		if (handed) {
			w[i] = 0;
			if (p_apply) {
				p_spawner->call(run_gate, g.uid, p_delta);
			}
			continue;
		}
		if (dead.has(g.uid)) {
			w[i] = -1;
			continue;
		}
		Array payload = g.dict[s_payload];
		if (payload.is_empty()) {
			w[i] = -1;
			continue;
		}
		if (object_of(g.body) == nullptr) {
			w[i] = -1;
			continue;
		}
		bool holding = (int64_t)g.dict.get(s_held_at, -1) == p_change_count;
		if (holding) {
			Variant held = g.dict.get(s_held, Array());
			holding = held.get_type() == Variant::ARRAY && !((Array)held).is_empty();
		}
		if (holding && g.link >= 0) {
			holding = input(g.link, p_occupied_seat) == 0.0;
		}
		if (!holding) {
			handed = true;
			w[i] = 0;
			if (p_apply) {
				p_spawner->call(run_gate, g.uid, p_delta);
			}
			continue;
		}
		w[i] = 1;
		Dictionary d;
		d[s_loaded] = 1.0;
		d[s_reloads] = to_double(g.dict[s_used]);
		if (p_apply) {
			g.dict[s_waiting] = false;
			outputs[g.uid] = d;
		} else {
			pass_dicts[g.uid] = d;   // kept for the cross-check (pass_outputs)
		}
	}
	return sorted;
}

void DriveKernel::set_rockets(const PackedInt64Array &p_uids, const Array &p_dicts, const PackedInt32Array &p_links) {
	rockets.clear();
	for (int64_t i = 0; i < p_uids.size(); i++) {
		Item r;
		r.uid = p_uids[i];
		r.dict = p_dicts[i];
		r.body = 0;
		r.link = p_links[i];
		rockets.push_back(r);
	}
}

PackedInt32Array DriveKernel::run_rockets(double p_delta, int64_t p_occupied_seat, Object *p_engines, bool p_apply) {
	PackedInt32Array sorted;
	sorted.resize(rockets.size());
	int32_t *w = sorted.ptrw();
	static const StringName run_rocket("_run_rocket");
	begin_pass();
	static const String s_lit("lit"), s_flame("flame"), s_trail("trail"), s_shell("shell"), s_propellant("propellant"),
			s_left("left"), s_burn("burn"), s_shown("shown"), s_thrust("thrust");
	bool handed = false;
	for (size_t i = 0; i < rockets.size(); i++) {
		Item &r = rockets[i];
		if (handed) {
			w[i] = 0;
			if (p_apply) {
				p_engines->call(run_rocket, r.uid, p_delta);
			}
			continue;
		}
		if (!records.has(r.uid) || dead.has(r.uid)) {
			w[i] = -1;
			continue;
		}
		const Dictionary &d = r.dict;
		bool holding = !(bool)d[s_lit];
		if (holding && r.link >= 0) {
			holding = input(r.link, p_occupied_seat) == 0.0;
		}
		if (holding) {
			Variant flame = d[s_flame];
			// GDScript's is_instance_valid
			bool valid = flame.get_type() == Variant::OBJECT && flame.get_validated_object() != nullptr;
			holding = !valid && d.get(s_trail, Variant()).get_type() == Variant::NIL;
		}
		if (holding) {
			double mass = to_double(d[s_shell]) + to_double(d[s_propellant]) * g_clamp(to_double(d[s_left]) / to_double(d[s_burn]), 0.0, 1.0);
			holding = !(std::fabs(mass - to_double(d[s_shown])) > 0.5);
		}
		if (!holding) {
			handed = true;
			w[i] = 0;
			if (p_apply) {
				p_engines->call(run_rocket, r.uid, p_delta);
			}
			continue;
		}
		w[i] = 1;
		Dictionary o;
		o[s_thrust] = 0.0;
		if (p_apply) {
			outputs[r.uid] = o;
		} else {
			pass_dicts[r.uid] = o;
		}
	}
	return sorted;
}

// engines.gd _run_rockets, every rocket (Build 78): an unlit one waiting,
// a lit one burning or burnt out, as _run_rocket does them, in order; one
// that lights this tick or lets go of its smoke (or whose smoke is gone
// some other way) is still handed to _run_rocket. p_note: Stress.view or
// Stress.failure, for spawner.note_force (p_applied). With p_apply off (the
// cross-check) nothing is done or called, and for each rocket comes back
// [uid, handed (bool), thrust, the mass it would set (or -1), force, point]
// (force and point null if it pushes nothing).
Array DriveKernel::run_all_rockets(double p_delta, int64_t p_occupied_seat, Object *p_engines, Object *p_spawner, bool p_note,
		Dictionary p_applied, bool p_apply) {
	static const StringName run_rocket("_run_rocket"), set_part_mass("set_part_mass"), visible("visible"), pieces_name("_pieces");
	static const Variant s_lit = String("lit"), s_flame = String("flame"), s_trail = String("trail"), s_shell = String("shell"),
			s_propellant = String("propellant"), s_left = String("left"), s_burn = String("burn"), s_shown = String("shown"),
			s_thrust = String("thrust"), s_ideal = String("ideal"), s_body = String("body"), s_place = String("place");
	Array log;
	Dictionary pieces;
	bool have_pieces = false;
	for (size_t i = 0; i < rockets.size(); i++) {
		Item &r = rockets[i];
		// spawner.record_of
		if (!records.has(r.uid) || dead.has(r.uid)) {
			continue;
		}
		Dictionary d = r.dict;
		bool lit = d[s_lit];
		bool lights = !lit && r.link >= 0 && input(r.link, p_occupied_seat) != 0.0;
		Variant flame_v = d[s_flame];
		Object *flame = flame_v.get_type() == Variant::OBJECT ? flame_v.get_validated_object() : nullptr;
		bool burning = lit && ((bool)d[s_ideal] || to_double(d[s_left]) > 0.0);
		Variant trail = d.get(s_trail, Variant());
		bool trail_set = trail.get_type() != Variant::NIL;
		if (lights || (!burning && trail_set) || (trail.get_type() == Variant::OBJECT && trail.get_validated_object() == nullptr)) {
			if (p_apply) {
				p_engines->call(run_rocket, r.uid, p_delta);
			} else {
				Array entry;
				entry.push_back(r.uid);
				entry.push_back(true);
				log.push_back(entry);
			}
			continue;
		}
		if (flame != nullptr && p_apply) {
			flame->set(visible, burning);
		}
		double thrust = burning ? to_double(d[s_thrust]) : 0.0;
		if (p_apply) {
			Dictionary o;
			o[s_thrust] = thrust;
			outputs[r.uid] = o;
		}
		double mass = to_double(d[s_shell]) + to_double(d[s_propellant]) * g_clamp(to_double(d[s_left]) / to_double(d[s_burn]), 0.0, 1.0);
		double set_mass = -1.0;
		if (std::fabs(mass - to_double(d[s_shown])) > 0.5) {
			set_mass = mass;
			if (p_apply) {
				d[s_shown] = mass;
				p_spawner->call(set_part_mass, r.uid, mass);
			}
		}
		Variant force_v, point_v;
		if (burning) {
			if (!(bool)d[s_ideal] && p_apply) {
				d[s_left] = to_double(d[s_left]) - p_delta;
			}
			// spawner.part_frame
			if (!have_pieces) {
				pieces = p_spawner->get(pieces_name);
				have_pieces = true;
			}
			int64_t piece = r.uid * 8;
			RigidBody3D *body = nullptr;
			Transform3D place;
			if (pieces.has(piece)) {
				Dictionary entry = pieces[piece];
				body = Object::cast_to<RigidBody3D>(entry[s_body].get_validated_object());
				place = entry[s_place];
			}
			if (body != nullptr && !body->is_freeze_enabled()) {
				Transform3D frame = body->get_global_transform() * place;
				Vector3 force = -frame.basis.get_column(2).normalized() * (real_t)thrust;
				Vector3 point = frame.origin - body->get_global_position();
				if (p_apply) {
					body->set_sleeping(false);
					body->apply_force(force, point);
					if (p_note) {
						p_applied[piece] = Vector3(p_applied.get(piece, Vector3())) + force;
					}
				}
				force_v = force;
				point_v = point;
			}
		}
		if (!p_apply) {
			Array entry;
			entry.push_back(r.uid);
			entry.push_back(false);
			entry.push_back(thrust);
			entry.push_back(set_mass);
			entry.push_back(force_v);
			entry.push_back(point_v);
			log.push_back(entry);
		}
	}
	return log;
}

void DriveKernel::_bind_methods() {
	ClassDB::bind_method(D_METHOD("run_all_rockets", "delta", "occupied_seat", "engines", "spawner", "note", "applied", "log"),
			&DriveKernel::run_all_rockets);
	ClassDB::bind_method(D_METHOD("set_tables", "records", "dead", "inputs", "mice", "pads", "outputs"), &DriveKernel::set_tables);
	ClassDB::bind_method(D_METHOD("set_links", "sources", "ports", "kinds", "constants"), &DriveKernel::set_links);
	ClassDB::bind_method(D_METHOD("set_turners", "uids", "roles", "joints", "a", "b", "vectors", "params", "links", "state"), &DriveKernel::set_turners);
	ClassDB::bind_method(D_METHOD("turner_state"), &DriveKernel::turner_state);
	ClassDB::bind_method(D_METHOD("set_turn_sign", "sign", "known", "votes"), &DriveKernel::set_turn_sign);
	ClassDB::bind_method(D_METHOD("turn_sign_state"), &DriveKernel::turn_sign_state);
	ClassDB::bind_method(D_METHOD("run_turners", "delta", "ticks", "occupied_seat", "apply", "log"), &DriveKernel::run_turners);
	ClassDB::bind_method(D_METHOD("actions"), &DriveKernel::actions);
	ClassDB::bind_method(D_METHOD("pass_outputs"), &DriveKernel::pass_outputs);
	ClassDB::bind_method(D_METHOD("set_gates", "uids", "dicts", "bodies", "links"), &DriveKernel::set_gates);
	ClassDB::bind_method(D_METHOD("run_gates", "delta", "occupied_seat", "spawner", "change_count", "apply"), &DriveKernel::run_gates);
	ClassDB::bind_method(D_METHOD("set_rockets", "uids", "dicts", "links"), &DriveKernel::set_rockets);
	ClassDB::bind_method(D_METHOD("run_rockets", "delta", "occupied_seat", "engines", "apply"), &DriveKernel::run_rockets);
	ClassDB::bind_method(D_METHOD("set_engines", "engines", "cell"), &DriveKernel::set_engines);
	ClassDB::bind_method(D_METHOD("set_sliders", "uids", "roles", "joints", "a", "b", "coils", "vectors", "places", "params", "links", "state"), &DriveKernel::set_sliders);
	ClassDB::bind_method(D_METHOD("slider_state"), &DriveKernel::slider_state);
	ClassDB::bind_method(D_METHOD("set_slide_sign", "sign", "known", "votes"), &DriveKernel::set_slide_sign);
	ClassDB::bind_method(D_METHOD("slide_sign_state"), &DriveKernel::slide_sign_state);
	ClassDB::bind_method(D_METHOD("run_sliders", "delta", "ticks", "occupied_seat", "apply", "log"), &DriveKernel::run_sliders);
}

} // namespace iw
