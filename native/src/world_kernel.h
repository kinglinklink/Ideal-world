#pragma once
// Native copies of the world's AI ticks (Build 75): the traffic cars' lamps
// (town_traffic.gd _lights_tick), and more to come. Same sums in the same
// order as the GDScript, which stays as the yardstick.

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/string_name.hpp>
#include <godot_cpp/variant/vector3.hpp>

namespace iw {

class WorldKernel : public godot::RefCounted {
	GDCLASS(WorldKernel, godot::RefCounted)

public:
	// town_traffic.gd _lights_tick's two loops: the town cars' lamps, then
	// the highway cars' (p_owner._highway_lights finds or puts on a car's
	// lamps when it hasn't kept them). Each lamp gets its braking, signal
	// and headlight flags and car_lights.gd's update: done here when nothing
	// it shows changes, by the lamp's own update when something does.
	// p_apply on: returns [distance², lamp] for each lamp when p_sorting,
	// else empty. p_apply off (the cross-check): nothing on the lamps is
	// touched; returns [lamp, braking, signal, update needed] for each.
	godot::Array run_lamps(const godot::Array &p_cars, const godot::Array &p_fast, const godot::Variant &p_highways,
			const godot::Vector3 &p_here, bool p_night, double p_delta, bool p_sorting, bool p_apply, godot::Object *p_owner);

protected:
	static void _bind_methods();
};

} // namespace iw
