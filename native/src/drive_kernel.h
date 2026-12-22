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
	enum Out { O_SHAFT_SPEED = 0, O_ANGLE, O_SPEED, O_POSITION, O_NEAR_TOP, OUTS };
	enum Action { A_PARAM = 0, A_FLAG, A_WAKE };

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
		// this tick's outputs: which keys (bits of Out), and their values
		int out_keys;
		double out[OUTS];
		int written_tick;
	};
	struct Act {
		int kind;
		uint64_t object;
		int64_t what;
		double value;
	};

	std::vector<Link> links;
	std::vector<Turner> turners;
	std::vector<Act> acts;
	godot::Dictionary records, dead, inputs, mice, pads, outputs;
	double turn_sign = -1.0;
	bool turn_sign_known = true;
	int64_t turn_votes = 0;
	int tick_count = 0;
	// uid -> turner index, for links that read a turner's outputs
	std::unordered_map<int64_t, int32_t> turner_of;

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
	// Works every turning joint out. With apply, puts the joint settings,
	// wakes and outputs on; with log, keeps them for actions() and
	// turner_outputs(). Returns how many joints had a side gone (then the
	// list must be built again).
	int64_t run_turners(double p_delta, int64_t p_ticks, int64_t p_occupied_seat, bool p_apply, bool p_log);
	godot::Array actions() const;
	godot::Dictionary turner_outputs() const;

protected:
	static void _bind_methods();

private:
	double input(int32_t p_link, int64_t p_occupied_seat) const;
	void set_motor(Turner &t, bool p_on, double p_wanted, double p_max_torque, int64_t p_ticks);
	void wake(uint64_t p_body);
	void write_outputs(const Turner &t);
};

} // namespace iw
