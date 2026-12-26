#pragma once
// Native copy of spawner.gd's control-surface hinges (Build 79,
// _run_controls, _pose_control_panels): each hinge's setpoint worked out as
// a servo's, its angle output, and the carried wings turned about the pin.
// The turned wings go straight into the AeroKernel (pose_into). Same sums in
// the same order as the GDScript, so the same answers to the last bit.

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/object.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/vector3.hpp>

#include <cstdint>
#include <vector>

namespace iw {

class ControlKernel : public godot::RefCounted {
	GDCLASS(ControlKernel, godot::RefCounted)

public:
	struct Control {
		int64_t uid;
		int64_t piece;
		double p_default, p_positive, p_negative, p_speed, p_easing;
		bool hold_idle;
		bool has_angle;
		godot::Dictionary links;
		godot::Vector3 axis, pivot;
		double setpoint, rate, hold, posed;
		int32_t first_panel, panel_count;
	};
	struct Panel {
		int64_t piece;
		godot::Vector3 base_arm, base_normal, arm, normal;
		bool same;      // still in the hinge's body
		int32_t air;    // its index in the AeroKernel, or -1
		bool moved;
	};
	std::vector<Control> controls;
	std::vector<Panel> panels;

	// From spawner.gd's _controls (each control's dictionary) and, per
	// carried panel, whether it is still in its hinge's body.
	void setup(const godot::Array &p_controls, const godot::PackedInt32Array &p_same);
	// One tick: inputs read through the spawner's links, angles out into its
	// _outputs, the panels turned. Returns how many panels moved.
	int64_t run(godot::Object *p_spawner, double p_delta);
	// Per carried panel, in order: its index in the AeroKernel (-1: none).
	void map_air(const godot::PackedInt32Array &p_air);
	// Puts every panel that moved since the last call into the AeroKernel.
	void pose_into(godot::Object *p_air);
	// Each hinge: setpoint, rate, hold, posed (4 a hinge).
	godot::PackedFloat64Array state() const;
	void set_state(const godot::PackedFloat64Array &p_state);
	godot::PackedFloat64Array angles() const;
	// Every carried panel's centre and face (2 a panel), and its piece.
	godot::PackedVector3Array poses() const;
	godot::PackedInt32Array panel_pieces() const;

protected:
	static void _bind_methods();
};

} // namespace iw
