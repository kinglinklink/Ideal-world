#pragma once
// Round 2, step 4 (Build 80): combat.gd's tick in C++ for the guns that only
// look (waiting, cooling, aiming) and the explosives' detonate links. A gun
// that fires, or locks on, or is a cannon, is handed to the GDScript at its
// place in the loop, so everything happens in the same order as before.

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>

namespace iw {

class CombatKernel : public godot::RefCounted {
	GDCLASS(CombatKernel, godot::RefCounted)

	godot::Object *input = nullptr;   // the Input singleton

public:
	// combat.gd _run_guns. p_aim_state is [aimed, aim] shared with the
	// GDScript's _run_gun. With p_apply off nothing is changed or handed on,
	// and the result is what each gun would end with:
	// [uid, cooldown, outputs or null, aim or null, handed to the GDScript, fires].
	// With it on, the result is [whether a gun asked for the crosshair].
	godot::Array run_guns(const godot::Dictionary &p_guns, godot::Object *p_spawner, godot::Object *p_combat, double p_delta,
			godot::Array p_aim_state, bool p_apply);

	// combat.gd _run_explosives, up to setting them off: [the uids to set
	// off, whether any is gone]. p_sources is the cache of detonate links.
	godot::Array run_explosives(const godot::Array &p_explosives, godot::Dictionary p_sources, godot::Object *p_spawner);

protected:
	static void _bind_methods();
};

} // namespace iw
