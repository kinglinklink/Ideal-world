#pragma once
// Native copies of the world's AI ticks (Build 75): the traffic cars' lamps
// (town_traffic.gd _lights_tick), and more to come. Same sums in the same
// order as the GDScript, which stays as the yardstick.

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/string_name.hpp>
#include <godot_cpp/variant/vector3.hpp>
#include <godot_cpp/variant/vector4.hpp>

#include <cstdint>
#include <unordered_map>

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

	// traffic.gd _physics_tick's loop over the highway cars (_fast), from
	// the last: the real ones get p_owner._drive_real every DRIVE_EVERY
	// ticks; the rail ones _step and _drive, with _place_fast, here, and
	// p_owner's _end_path, _maybe_turn_off (only when the car crosses a
	// junction this tick), _turn_round and _join_loop where they'd run.
	// Cars that should go are p_owner._drop_fast'ed, as there.
	void run_highway(const godot::Array &p_fast, double p_delta, int64_t p_tick, bool p_shifted, bool p_have_player,
			const godot::Vector3 &p_player, const godot::Vector3 &p_offset, godot::Object *p_highways, godot::Object *p_owner);

	// The cross-check of one rail car: _step and _drive worked out on p_car
	// (a copy), up to the first call they'd make into traffic.gd, touching
	// nothing else. Returns [step (-1 skipped), kept, the call ("" none),
	// the transform _place_fast would set or null].
	godot::Array check_highway_car(godot::Dictionary p_car, double p_delta, int64_t p_turn, bool p_shifted, bool p_have_player,
			const godot::Vector3 &p_player, const godot::Vector3 &p_offset, godot::Object *p_highways);

	// town_traffic.gd _tick's loop over its cars, from the last: the rail
	// cars' _move (and _place_rail) here, with p_owner._advance where it
	// runs; the real ones (a driver) by p_owner._move. A car that should go
	// is p_owner._car_gone'd, as there.
	void run_town(const godot::Array &p_cars, const godot::Array &p_segs, double p_delta, bool p_shifted,
			const godot::Vector3 &p_here, int64_t p_tick, godot::Object *p_owner);

	// The cross-check of one town rail car: _move on p_car (a copy) up to
	// any call into town_traffic.gd, touching nothing else. Returns [kept,
	// the call ("" none), the transform _place_rail would set or null].
	godot::Array check_town_car(godot::Dictionary p_car, const godot::Array &p_segs, double p_delta, bool p_shifted,
			const godot::Vector3 &p_here, int64_t p_turn);

	// ground_targets.gd _physics_tick's loop over the vehicles: the far ones
	// every FAR_STEP ticks, each one's stance from p_wanted (or none), _run
	// here (with p_owner's _orders, _pick_goal and its random numbers, and a
	// wreck's own _run) and p_owner._fight. p_terrain is terrain.gd's
	// TerrainKernel. p_consts: [kinds, bounds (Rect2), wanted on].
	void run_ground(const godot::Array &p_vehicles, double p_delta, int64_t p_step, const godot::Vector3 &p_here,
			const godot::Dictionary &p_aim, const godot::Vector3 &p_offset, godot::Object *p_terrain, godot::Object *p_wanted,
			godot::Object *p_rng, const godot::Array &p_consts, godot::Object *p_owner);

	// The cross-check of one living vehicle: _drive (the part of _run after
	// _orders gave p_order) on p_vehicle (a copy), up to any call into
	// ground_targets.gd or its random numbers. Returns [the call ("" none),
	// the transform _place would set or null].
	godot::Array check_ground_vehicle(godot::Dictionary p_vehicle, double p_delta, const godot::String &p_order,
			const godot::Vector3 &p_offset, godot::Object *p_terrain, const godot::Array &p_consts);

	// ground_targets.gd ground_targets(): each living vehicle but soldiers as
	// _target_of gives it.
	godot::Array ground_list(const godot::Array &p_vehicles, const godot::Dictionary &p_kinds);

	// weather.gd water_height: the lake's height at a world point, from the
	// weather's wind_angle, wave_height, wave_phase and tsunami.
	double water_height(const godot::Vector3 &p_world, const godot::Vector3 &p_offset, double p_wind_angle, double p_wave_height,
			const godot::Vector4 &p_wave_phase, const godot::Dictionary &p_tsunami);

	// boats.gd _physics_tick's loop over the boats, from the last: _run here
	// (a sinking boat's by p_owner._run), with p_owner's _blocked and
	// _pick_target and its random numbers where they'd run; a boat that is
	// gone is p_owner._drop'ped. p_waves: [weather there, wind_angle,
	// wave_height, wave_phase, tsunami, wind_speed, boats' weather there].
	void run_boats(const godot::Array &p_boats, double p_delta, const godot::Vector3 &p_offset, godot::Object *p_terrain,
			const godot::Array &p_waves, const godot::Dictionary &p_kinds, godot::Object *p_rng, godot::Object *p_owner);

	// The cross-check of one boat afloat: _run on p_boat (a copy), with
	// _blocked's answer given, up to any call into boats.gd or its random
	// numbers. Returns [the call ("" none), the transform it would set or
	// null, the sail's turn or null, the wake on or null].
	godot::Array check_boat(godot::Dictionary p_boat, double p_delta, bool p_blocked, const godot::Vector3 &p_offset,
			godot::Object *p_terrain, const godot::Array &p_waves, const godot::Dictionary &p_kinds);

	// blimps.gd _physics_tick's loop over the blimps, from the last: _run
	// here (a falling one's by p_owner._fall), with p_owner._pick_target
	// where it runs; a blimp that is gone is p_owner._drop'ped.
	void run_blimps(const godot::Array &p_blimps, double p_delta, const godot::Vector3 &p_offset, godot::Object *p_terrain,
			const godot::Dictionary &p_kinds, godot::Object *p_owner);

	// The cross-check of one blimp aloft: _run on p_blimp (a copy) up to any
	// call into blimps.gd. Returns [the call ("" none), the transform or null].
	godot::Array check_blimp(godot::Dictionary p_blimp, double p_delta, const godot::Vector3 &p_offset, godot::Object *p_terrain,
			const godot::Dictionary &p_kinds);

	// blimps.gd air_targets(): each blimp still flying as _target_of gives it.
	godot::Array blimp_list(const godot::Array &p_blimps, const godot::Dictionary &p_kinds);

	// traffic.gd _physics_tick's loop over the planes: _step, then
	// _run_plane here (with p_owner._next_destination where it runs).
	void run_planes(const godot::Array &p_planes, double p_delta, int64_t p_tick, bool p_shifted, bool p_have_player,
			const godot::Vector3 &p_player, const godot::Vector3 &p_offset, godot::Object *p_terrain, godot::Object *p_owner);

	// The cross-check of one plane: _step and _run_plane on p_plane (a
	// copy). Returns [step, the call ("" none), the transform or null].
	godot::Array check_plane(godot::Dictionary p_plane, double p_delta, int64_t p_turn, bool p_shifted, bool p_have_player,
			const godot::Vector3 &p_player, const godot::Vector3 &p_offset, godot::Object *p_terrain);

	// birds.gd _tick's loop over the groups (each moved every frame near
	// you, every 3 or 6 further off, with the time saved up) and
	// _run_group: every bird's flight and _place, here, with p_owner's
	// habitat_at and _suits and its random numbers where they'd run.
	// p_state: [frame, eye (map), clock, offset, species (BirdData.SPECIES),
	// waves as for run_boats (or empty: no weather)].
	void run_birds(const godot::Array &p_groups, double p_delta, const godot::Array &p_state, godot::Object *p_terrain,
			godot::Object *p_rng, godot::Object *p_owner);

	// The cross-check of one group: _run_group on p_group (a deep copy) up
	// to any call into birds.gd or its random numbers. Returns [the call (""
	// none), what _place would set: [visible, transform or null, wing poses]
	// for each bird].
	godot::Array check_bird_group(godot::Dictionary p_group, double p_delta, const godot::Array &p_state, godot::Object *p_terrain);

	// Build 84: puts every lamp's blink, kept here between its updates, back
	// on the lamp, and forgets what was kept (before the GDScript's loop runs,
	// or the lamps are looked at).
	void flush_lamps();

protected:
	static void _bind_methods();

private:
	// What run_lamps last gave each lamp (by its object id): the flags it
	// set, its blink, and what the lamp shows (the lamp's _shown, which only
	// its update changes and which then matches the flags). A lamp's own
	// _blink is written only before its update, which alone reads it.
	struct Lamp {
		bool braking = false, headlights = false, shown_braking = false, shown_on = false, shown_head = false;
		int64_t signal = 0, shown_signal = 0;
		double blink = 0.0;
		uint64_t seen = 0;
	};
	std::unordered_map<uint64_t, Lamp> lamps;
	uint64_t lamp_pass = 0;
	std::unordered_map<uint64_t, Lamp>::iterator forget_lamp(std::unordered_map<uint64_t, Lamp>::iterator p_at);
};

} // namespace iw
