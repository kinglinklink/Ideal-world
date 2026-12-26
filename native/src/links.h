#pragma once
// spawner.gd read_output for C++ (Build 77): what a part's output reads now,
// as a link from it gives it. One Links is filled from the spawner once a
// tick and read from by every part that follows a link.

#include <godot_cpp/core/object.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/string_name.hpp>
#include <godot_cpp/variant/variant.hpp>

namespace iw {

inline double link_to_double(const godot::Variant &v) {
	switch (v.get_type()) {
		case godot::Variant::FLOAT:
			return (double)v;
		case godot::Variant::INT:
			return (double)(int64_t)v;
		case godot::Variant::BOOL:
			return (bool)v ? 1.0 : 0.0;
		case godot::Variant::NIL:
			return 0.0;
		default:
			return (double)v;
	}
}

struct Links {
	godot::Dictionary records, dead, inputs, mice, pads, outputs;
	int64_t occupied_seat = 0;

	void load(godot::Object *p_spawner) {
		static const godot::StringName n_records = "_records", n_dead = "_dead", n_inputs = "_inputs", n_mice = "_mice",
				n_pads = "_pads", n_outputs = "_outputs", n_seat = "occupied_seat";
		records = p_spawner->get(n_records);
		dead = p_spawner->get(n_dead);
		inputs = p_spawner->get(n_inputs);
		mice = p_spawner->get(n_mice);
		pads = p_spawner->get(n_pads);
		outputs = p_spawner->get(n_outputs);
		occupied_seat = p_spawner->get(n_seat);
	}

	// spawner.gd read_output
	double read(int64_t p_source, const godot::String &p_output, double p_unlinked) const {
		static const godot::Variant k_type = godot::String("type"), k_props = godot::String("props"),
				k_operation = godot::String("operation"), k_value = godot::String("value");
		static const godot::String input_block = "input_block", mouse_click = "mouse_click", gamepad_input = "gamepad_input",
				seat = "seat", ejection_seat = "ejection_seat", occupied = "occupied", number_gate = "number_gate",
				constant = "Constant";
		if (!records.has(p_source)) {
			return p_unlinked;
		}
		if (dead.has(p_source)) {
			return 0.0;
		}
		godot::Dictionary source = records[p_source];
		godot::String type = source[k_type];
		if (type == input_block || type == mouse_click || type == gamepad_input) {
			const godot::Dictionary &table = type == input_block ? inputs : (type == mouse_click ? mice : pads);
			godot::Dictionary state = table.get(p_source, godot::Dictionary());
			return link_to_double(state.get(p_output, 0.0));
		}
		if (type == seat || type == ejection_seat) {
			if (p_output == occupied || occupied_seat != p_source) {
				return (occupied_seat == p_source && p_output == occupied) ? 1.0 : 0.0;
			}
		}
		if (outputs.has(p_source)) {
			godot::Dictionary reported = outputs[p_source];
			return link_to_double(reported.get(p_output, 0.0));
		}
		if (type == number_gate) {
			godot::Dictionary props = source.get(k_props, godot::Dictionary());
			if (godot::String(props.get(k_operation, "")) == constant) {
				return link_to_double(props.get(k_value, 0.0));
			}
		}
		return 0.0;
	}

	// spawner.gd _input_value
	double input(const godot::Dictionary &p_links, const godot::String &p_input, double p_unlinked) const {
		static const godot::Variant k_uid = godot::String("uid"), k_output = godot::String("output");
		godot::Variant key = p_input;
		if (!p_links.has(key)) {
			return p_unlinked;
		}
		godot::Dictionary link = p_links[key];
		return read(int64_t(link.get(k_uid, 0)), godot::String(link.get(k_output, "")), p_unlinked);
	}
};

} // namespace iw
