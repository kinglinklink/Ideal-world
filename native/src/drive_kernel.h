#pragma once
// Native copy of spawner.gd's drivetrain (phase C of native/BRIEF.md): the
// turning joints (_run_turners, _measure_turner, _set_turner_motor). Each
// machine's joints are compiled into flat arrays at spawn; every tick the
// kernel reads the bodies from their nodes exactly as the GDScript does,
// works every joint out in the same order with the same sums, and then puts
// every joint setting, wake and output back in that same order.

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_int64_array.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/vector3.hpp>
#include <godot_cpp/variant/transform3d.hpp>
#include <godot_cpp/core/object.hpp>

#include <cstdint>
#include <unordered_map>
#include <vector>

namespace iw {

class DriveKernel : public godot::RefCounted {
	GDCLASS(DriveKernel, godot::RefCounted)

public:
	enum Role { OTHER = 0, MOTOR, SERVO, CLUTCH, BRAKE, CRANK, HINGE };
	enum LinkKind { L_OTHER = 0, L_INPUT, L_MOUSE, L_PAD, L_SEAT };
	enum Port { P_SPEED = 0, P_CCW, P_CW, P_BRAKE, P_POSITIVE, P_NEGATIVE, P_ANGLE, P_ENGAGE, P_AMOUNT, PORTS };
	enum Out { O_SHAFT_SPEED = 0, O_ANGLE, O_SPEED, O_POSITION, O_NEAR_TOP, O_LENGTH, O_PRESSURE, O_STATE, OUTS };
	// joint setting, joint flag, wake (spawner.gd _wake), sleeping = false,
	// 6DOF joint X setting, apply_force, a node's transform
	enum Action { A_PARAM = 0, A_FLAG, A_WAKE, A_UNSLEEP, A_PARAM_X, A_FORCE, A_TRANSFORM };
	enum SliderRole { S_PISTON = 1, S_SOLENOID, S_SPRING, S_CYLINDER };
	enum SliderPort { SP_EXTEND = 0, SP_LENGTH, SP_ON, SLIDER_PORTS };

	struct Link {
		int64_t source;
		godot::String port;
		int kind;
		bool has_const;
		double constant;
	};
	struct Turner {
		int64_t uid;
		int role;
		uint64_t joint, a, b;   // object ids
		godot::Vector3 axis, from, to;
		double p[8];
		int32_t link[PORTS];
		// angle, last, spin, rate, setpoint, hold, asked, motor_on, grip
		double angle, last, spin, rate, setpoint, hold, asked, grip;
		bool motor_on;
	};
	struct Slider {
		int64_t uid;
		int role;
		bool sensing, hydraulic;
		uint64_t joint, a, b, coils;
		godot::Vector3 axis, anchor_a, anchor_b, coils_size;
		godot::Transform3D coils_place;
		// start, longest, built, area, speed, easing, target length (m), hold when idle,
		// stiffness, damping, rest length (m)
		double start, longest, built, area, speed, easing, target_length, stiffness, damping, rest;
		bool idle_hold;
		int32_t link[SLIDER_PORTS];
		// asked, rate, setpoint, hold, limit
		double asked, rate, setpoint, hold, limit;
	};
	// One part's outputs this tick: which keys (bits of Out), and their values.
	struct Outs {
		int64_t uid;
		int keys;
		double out[OUTS];
	};
	// A reload gate or a solid rocket: its dictionary (the GDScript's own),
	// the gate's body, and its Release or Ignite link.
	struct Item {
		int64_t uid;
		godot::Dictionary dict;
		uint64_t body;
		int32_t link;
	};
	struct Act {
		int kind;
		uint64_t object;
		int64_t what;
		double value;
		godot::Vector3 v1, v2;
		godot::Transform3D t;
	};

	std::vector<Link> links;
	std::vector<Turner> turners;
	std::vector<Slider> sliders;
	std::vector<Item> gates;
	std::vector<Item> rockets;
	std::vector<Act> acts;
	godot::Dictionary records, dead, inputs, mice, pads, outputs;
	godot::Object *engines = nullptr;
	uint64_t engines_id = 0;
	double cell = 0.25;
	double turn_sign = -1.0;
	bool turn_sign_known = true;
	int64_t turn_votes = 0;
	double slide_sign = 1.0;
	bool slide_sign_known = true;
	int64_t slide_votes = 0;
	// The outputs put out this pass, in order, and uid -> index into them:
	// a link to a part that has put out its outputs this pass reads them.
	std::vector<Outs> outs;
	std::unordered_map<int64_t, int32_t> outs_of;
	// The gates' and rockets' outputs worked out with apply off.
	godot::Dictionary pass_dicts;

	void set_tables(const godot::Dictionary &p_records, const godot::Dictionary &p_dead, const godot::Dictionary &p_inputs,
			const godot::Dictionary &p_mice, const godot::Dictionary &p_pads, const godot::Dictionary &p_outputs);
	void set_links(const godot::PackedInt64Array &p_sources, const godot::PackedStringArray &p_ports,
			const godot::PackedInt32Array &p_kinds, const godot::PackedFloat64Array &p_constants);
	void set_turners(const godot::PackedInt64Array &p_uids, const godot::PackedInt32Array &p_roles, const godot::Array &p_joints,
			const godot::Array &p_a, const godot::Array &p_b, const godot::PackedVector3Array &p_vectors,
			const godot::PackedFloat64Array &p_params, const godot::PackedInt32Array &p_links, const godot::PackedFloat64Array &p_state);
	godot::PackedFloat64Array turner_state() const;
	void set_turn_sign(double p_sign, bool p_known, int64_t p_votes);
	godot::PackedFloat64Array turn_sign_state() const;
	void set_engines(godot::Object *p_engines, double p_cell);
	void set_sliders(const godot::PackedInt64Array &p_uids, const godot::PackedInt32Array &p_roles, const godot::Array &p_joints,
			const godot::Array &p_a, const godot::Array &p_b, const godot::Array &p_coils, const godot::PackedVector3Array &p_vectors,
			const godot::Array &p_places, const godot::PackedFloat64Array &p_params, const godot::PackedInt32Array &p_links,
			const godot::PackedFloat64Array &p_state);
	godot::PackedFloat64Array slider_state() const;
	void set_slide_sign(double p_sign, bool p_known, int64_t p_votes);
	godot::PackedFloat64Array slide_sign_state() const;
	// Every piston, solenoid, spring, load cell and cylinder, as
	// run_turners. Cylinders ask engines.gd as the GDScript does, in order.
	int64_t run_sliders(double p_delta, int64_t p_ticks, int64_t p_occupied_seat, bool p_apply, bool p_log);
	// Works every turning joint out. With apply, puts the joint settings,
	// wakes and outputs on; with log, keeps them for actions() and
	// turner_outputs(). Returns how many joints had a side gone (then the
	// list must be built again).
	int64_t run_turners(double p_delta, int64_t p_ticks, int64_t p_occupied_seat, bool p_apply, bool p_log);
	// Reload gates (spawner.gd _run_gate) and solid rockets (engines.gd
	// _run_rocket). The kernel does the tick of each one that is only
	// holding (a loaded gate with Release off, an unlit rocket with Ignite
	// off): what the GDScript would do for it, nothing more. Any other one,
	// and every one after it that tick, it hands to the GDScript function,
	// in order. With apply off it only sorts them: 1 holding, -1 skipped,
	// 0 for the GDScript (and every one after the first 0).
	void set_gates(const godot::PackedInt64Array &p_uids, const godot::Array &p_dicts, const godot::Array &p_bodies,
			const godot::PackedInt32Array &p_links);
	godot::PackedInt32Array run_gates(double p_delta, int64_t p_occupied_seat, godot::Object *p_spawner, int64_t p_change_count, bool p_apply);
	void set_rockets(const godot::PackedInt64Array &p_uids, const godot::Array &p_dicts, const godot::PackedInt32Array &p_links);
	godot::Array run_all_rockets(double p_delta, int64_t p_occupied_seat, godot::Object *p_engines, godot::Object *p_spawner, bool p_note,
			godot::Dictionary p_applied, bool p_apply);
	godot::PackedInt32Array run_rockets(double p_delta, int64_t p_occupied_seat, godot::Object *p_engines, bool p_apply);
	godot::Array actions() const;
	godot::Dictionary pass_outputs() const;

protected:
	static void _bind_methods();

private:
	double input(int32_t p_link, int64_t p_occupied_seat) const;
	void set_motor(Turner &t, bool p_on, double p_wanted, double p_max_torque, int64_t p_ticks);
	void set_slider_motor(Slider &s, double p_wanted, double p_moving);
	void act(int p_kind, uint64_t p_object, int64_t p_what = 0, double p_value = 0.0);
	Outs &begin_outs(int64_t p_uid);
	void begin_pass();
	void finish_pass(bool p_apply);
};

} // namespace iw
