#include "combat_kernel.h"
#include "links.h"

#include <godot_cpp/classes/engine.hpp>
#include <godot_cpp/classes/node3d.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/math.hpp>
#include <godot_cpp/variant/transform3d.hpp>
#include <godot_cpp/variant/vector3.hpp>
#include <godot_cpp/variant/vector3i.hpp>

using namespace godot;

namespace iw {

namespace {
inline double maxd(double a, double b) { return a > b ? a : b; }   // GDScript maxf
inline double clampd(double v, double lo, double hi) { return v < lo ? lo : (v > hi ? hi : v); }   // clampf
}

Array CombatKernel::run_guns(const Dictionary &p_guns, Object *p_spawner, Object *p_combat, double p_delta, Array p_aim_state,
		bool p_apply) {
	static const Variant k_cooldown = String("cooldown"), k_links = String("links"), k_props = String("props"),
			k_type = String("type"), k_aims = String("aims"), k_trigger = String("trigger"), k_uid = String("uid"),
			k_fire = String("fire"), k_firing = String("firing"), k_hit_distance = String("hit_distance"),
			k_point = String("point"), k_hit = String("hit"), k_aim = String("aim"), k_size = String("size"),
			k_range = String("range"), k_cone = String("cone"), k_fire_rate = String("fire_rate");
	static const String hitscan_gun = "hitscan_gun", machine_gun = "machine_gun", a_target = "A target",
			left = "Left mouse button", right = "Right mouse button", fire_only = "Fire input only", fire_input = "fire";
	static const StringName n_records = "_records", n_seat = "occupied_seat", n_resets = "resets_world",
			n_has_seat = "_has_seat", n_aim_point = "_aim_point", n_run_gun = "_run_gun", n_shots = "_gun_shots",
			n_viewport = "get_viewport",
			n_hovered = "gui_get_hovered_control", n_pressed = "is_mouse_button_pressed";
	constexpr double UNIT = 0.25 / 200.0;   // units.gd
	if (input == nullptr) {
		input = Engine::get_singleton()->get_singleton("Input");
	}
	static const Variant k_body = String("body"), k_place = String("place");
	static const StringName n_pieces = "_pieces";
	Links links;
	links.load(p_spawner);
	const Dictionary records = links.records;
	const Dictionary pieces = p_spawner->get(n_pieces);
	Array result;
	bool crosshair = false;
	int has_seat = -1;   // combat.gd _has_seat, worked out when first asked
	int left_pressed = -1, right_pressed = -1, over_control = -1;
	const Array keys = p_guns.keys();
	for (int64_t n = 0; n < keys.size(); n++) {
		const Variant uid = keys[n];
		if (!records.has(uid) || links.dead.has(uid)) {
			continue;   // destroyed (record_of gives {})
		}
		Dictionary record = records[uid];
		Dictionary gun = p_guns[uid];
		Dictionary props = record.get(k_props, Dictionary());
		const String type = record[k_type];
		const bool hitscan = type == hitscan_gun;
		if ((!hitscan && type != machine_gun) || (hitscan && String(props.get(k_aims, "")).begins_with(a_target))) {
			// A cannon, or a gun that locks on: the GDScript, as it was.
			if (p_apply) {
				p_combat->call(n_run_gun, uid, gun, record, p_delta, p_aim_state);
				has_seat = -1;
			} else {
				Array item;
				item.append(uid);
				item.append(Variant());
				item.append(Variant());
				item.append(Variant());
				item.append(true);
				item.append(false);
				result.append(item);
			}
			continue;
		}
		double cooldown = maxd(double(gun[k_cooldown]) - p_delta, -p_delta);
		Dictionary gun_links = record.get(k_links, Dictionary());
		bool firing = links.input(gun_links, fire_input, 0.0) != 0.0;
		Variant outputs;
		Variant aim_point;
		if (hitscan) {
			if (!bool(p_aim_state[0])) {
				p_aim_state[0] = true;
				p_aim_state[1] = p_combat->call(n_aim_point);
			}
			Dictionary aim = p_aim_state[1];
			// _hitscan_wants
			const String trigger = props.get(k_trigger, left);
			int64_t source = 0;
			if (gun_links.has(k_fire)) {
				Dictionary link = gun_links[k_fire];
				source = int64_t(link.get(k_uid, 0));
			}
			bool wants = firing;
			if (source == 0 && trigger != fire_only) {
				bool mine = int64_t(p_spawner->get(n_seat)) != 0;
				if (!mine && bool(p_combat->get(n_resets))) {
					// _has_seat looks through every part: once until a gun
					// fires (a shot could break a seat).
					if (has_seat < 0) {
						has_seat = bool(p_combat->call(n_has_seat)) ? 1 : 0;
					}
					mine = has_seat == 0;
				}
				const int64_t button = trigger == right ? 2 : 1;   // MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_LEFT
				wants = false;
				// The buttons and the hovered control don't change within the
				// tick: asked once each.
				if (mine) {
					int &pressed = button == 2 ? right_pressed : left_pressed;
					if (pressed < 0) {
						pressed = bool(input->call(n_pressed, button)) ? 1 : 0;
					}
					if (pressed == 1) {
						if (over_control < 0) {
							Object *viewport = Variant(p_combat->call(n_viewport)).get_validated_object();
							over_control = (viewport != nullptr && Variant(viewport->call(n_hovered)).get_validated_object() != nullptr) ? 1 : 0;
						}
						wants = over_control == 0;
					}
				}
				if (mine) {
					crosshair = true;
				}
			}
			Dictionary out;
			out[k_firing] = 0.0;
			out[k_hit_distance] = 0.0;
			// spawner.gd part_frame, read straight from its pieces.
			bool framed = false;
			Transform3D place;
			const Variant piece = int64_t(uid) * 8;   // spawner.gd PIECES
			if (pieces.has(piece)) {
				Dictionary entry = pieces[piece];
				Node3D *body = Object::cast_to<Node3D>(Variant(entry[k_body]).get_validated_object());
				Transform3D in_body = entry[k_place];
				if (body != nullptr) {
					place = body->get_global_transform() * in_body;
					framed = true;
				}
			}
			bool can_hit = false;
			if (!aim.is_empty() && framed && bool(aim.get(k_hit, false))) {
				// _muzzle
				Vector3i size_units = record[k_size];
				const double length = (Vector3(size_units) * (real_t)UNIT).z;
				Vector3 direction = (-place.basis.get_column(2)).normalized();
				Vector3 muzzle = place.origin + direction * (real_t)(length * 0.5 + 0.01);
				Vector3 to_aim = Vector3(aim[k_point]) - muzzle;
				out[k_hit_distance] = (double)to_aim.length();
				const double reach = maxd(double(props.get(k_range, 500.0)), 1.0);
				const double cone = Math::deg_to_rad(clampd(double(props.get(k_cone, 60.0)), 1.0, 360.0)) * 0.5;
				can_hit = (double)to_aim.length() <= reach && (double)direction.angle_to(to_aim) <= cone;
				out[k_firing] = (wants && can_hit) ? 1.0 : 0.0;
			}
			if (p_apply) {
				links.outputs[uid] = out;   // spawner.gd set_outputs
			}
			outputs = out;
			firing = wants && can_hit;
			aim_point = aim.get(k_point, Vector3());
			if (p_apply) {
				gun[k_aim] = aim_point;
			}
		}
		double after = cooldown;
		bool fires = false;
		double interval = 0.0;
		if (!firing) {
			after = maxd(cooldown, 0.0);
		} else {
			const double rate = double(props.get(k_fire_rate, 10.0));
			if (rate <= 0.0) {
				after = 0.0;
			} else {
				interval = 1.0 / rate;
				fires = cooldown <= 0.0;
			}
		}
		if (p_apply) {
			if (fires) {
				p_combat->call(n_shots, uid, gun, record, cooldown, interval);
				has_seat = -1;
			} else {
				gun[k_cooldown] = after;
			}
		} else {
			Array item;
			item.append(uid);
			item.append(fires ? Variant() : Variant(after));
			item.append(outputs);
			item.append(aim_point);
			item.append(false);
			item.append(fires);
			result.append(item);
		}
	}
	if (p_apply) {
		result.append(crosshair);
	}
	return result;
}

Array CombatKernel::run_explosives(const Array &p_explosives, Dictionary p_sources, Object *p_spawner) {
	static const Variant k_links = String("links"), k_detonate = String("detonate"), k_uid = String("uid"),
			k_output = String("output");
	static const StringName n_alive = "_alive_time", n_safe = "_payload_safe";
	Links links;
	links.load(p_spawner);
	const double alive = p_spawner->get(n_alive);
	const Dictionary safe = p_spawner->get(n_safe);
	Array detonate;
	bool gone = false;
	for (int64_t n = 0; n < p_explosives.size(); n++) {
		const Variant uid = p_explosives[n];
		Array source = p_sources.get(uid, Array());
		if (source.is_empty()) {
			if (!links.records.has(uid) || links.dead.has(uid)) {
				gone = true;   // record_of gives {}
				continue;
			}
			Dictionary record = links.records[uid];
			Dictionary record_links = record.get(k_links, Dictionary());
			if (!record_links.has(k_detonate)) {
				continue;   // goes off only when destroyed
			}
			Dictionary link = record_links[k_detonate];
			source = Array();
			source.append(int64_t(link.get(k_uid, 0)));
			source.append(String(link.get(k_output, "")));
			p_sources[uid] = source;
		}
		if (links.dead.has(uid)) {
			gone = true;
			continue;
		}
		if (links.read(int64_t(source[0]), String(source[1]), 0.0) != 0.0 && !(alive < double(safe.get(uid, -1.0)))) {
			detonate.append(uid);
		}
	}
	Array result;
	result.append(detonate);
	result.append(gone);
	return result;
}

void CombatKernel::_bind_methods() {
	ClassDB::bind_method(D_METHOD("run_guns", "guns", "spawner", "combat", "delta", "aim_state", "apply"), &CombatKernel::run_guns);
	ClassDB::bind_method(D_METHOD("run_explosives", "explosives", "sources", "spawner"), &CombatKernel::run_explosives);
}

} // namespace iw
