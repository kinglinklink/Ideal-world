#pragma once
// Round 2, step 2 (Build 77): the rest of a machine's tick in C++, piece by
// piece, toward one native tick per machine. Same sums, same order as the
// GDScript, which stays as the yardstick.

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/classes/rigid_body3d.hpp>
#include <godot_cpp/variant/transform3d.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/vector2.hpp>
#include <godot_cpp/variant/vector3.hpp>

namespace iw {

class MachineKernel : public godot::RefCounted {
	GDCLASS(MachineKernel, godot::RefCounted)

	godot::Object *input = nullptr;   // the Input singleton

public:
	// spawner.gd _update_inputs: the gamepads (p_pads, with gamepad.gd's
	// CONTROLS and fake), then the mouse buttons
	// (p_mice: uid -> state) and the keys (p_inputs: uid -> state), each
	// state updated as the GDScript does. p_mouse and p_screen as the
	// GDScript works them out, p_over_window when the mouse is over a window.
	void run_inputs(const godot::Dictionary &p_inputs, const godot::Dictionary &p_mice, bool p_seated,
			const godot::Vector2 &p_mouse, const godot::Vector2 &p_screen, bool p_over_window, const godot::Dictionary &p_pads,
			const godot::Dictionary &p_controls, const godot::Dictionary &p_fake);

	// logic.gd's loop over its sensors (_run_sensor): speed, altitude, attitude and
	// distance sensors here (p_terrain: logic.gd's terrain or null), from p_spawner's records, pieces and outputs;
	// impact detectors by p_owner._run_sensor. p_weather
	// is Weather.native_state(). p_apply off (the cross-check): nothing is
	// written or called; returns [uid, output, value, ...] for what would be.
	godot::Array run_sensors(const godot::Array &p_sensors, godot::Object *p_spawner, godot::Object *p_owner, double p_delta,
			const godot::Array &p_weather, const godot::Vector3 &p_offset, bool p_apply, godot::Object *p_terrain);
	double distance(godot::RigidBody3D *p_body, const godot::Transform3D &p_frame, double p_reach, godot::Object *p_owner,
			godot::Object *p_terrain, const godot::Vector3 &p_offset);

	godot::Array run_thrusters(const godot::Array &p_thrusters, godot::Object *p_spawner, godot::Object *p_engines, double p_delta,
			bool p_note, godot::Dictionary p_applied, bool p_apply);

	godot::Array thruster_force(godot::Object *p_body, const godot::Transform3D &p_place, double p_push);

	godot::Array floats_near(const godot::Dictionary &p_floats, double p_surface, bool p_calm, double p_clear_above);

	godot::Variant refresh_body(godot::Object *p_body, const godot::Array &p_pieces, const godot::Dictionary &p_entries,
			const godot::Dictionary &p_records, const godot::Dictionary &p_boxes, const godot::Dictionary &p_air,
			const godot::Dictionary &p_materials, const godot::String &p_default, godot::Dictionary p_floats, bool p_apply);

	godot::Array drag_areas(const godot::Array &p_pieces, const godot::Dictionary &p_entries, const godot::Dictionary &p_records,
			const godot::Dictionary &p_boxes);

protected:
	static void _bind_methods();
};

} // namespace iw
