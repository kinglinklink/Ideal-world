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

	// One link worked out once (Build 91): the part it comes from, the output
	// as the key read, and what kind of part that is, so a tick's read skips
	// the link's own dictionary, the record and the type's names. The same
	// answers as input(): `kind` -1 (no such part when resolved) reads the
	// slow way.
	struct Source {
		int64_t uid = 0;
		godot::String output;
		godot::Variant key;   // output, as the key the tables are read with
		int kind = -1;        // 0 input block, 1 mouse click, 2 gamepad, 3 seat, 4 number gate, 5 any other
		bool occupied_output = false;
	};

	Source resolve(const godot::Dictionary &p_link) const {
		static const godot::Variant k_uid = godot::String("uid"), k_output = godot::String("output"), k_type = godot::String("type");
		static const godot::String input_block = "input_block", mouse_click = "mouse_click", gamepad_input = "gamepad_input",
				seat = "seat", ejection_seat = "ejection_seat", occupied = "occupied", number_gate = "number_gate";
		Source out;
		out.uid = int64_t(p_link.get(k_uid, 0));
		out.output = godot::String(p_link.get(k_output, ""));
		out.key = out.output;
		out.occupied_output = out.output == occupied;
		if (!records.has(out.uid)) {
			return out;
		}
		godot::Dictionary source = records[out.uid];
		godot::String type = source[k_type];
		if (type == input_block) {
			out.kind = 0;
		} else if (type == mouse_click) {
			out.kind = 1;
		} else if (type == gamepad_input) {
			out.kind = 2;
		} else if (type == seat || type == ejection_seat) {
			out.kind = 3;
		} else if (type == number_gate) {
			out.kind = 4;
		} else {
			out.kind = 5;
		}
		return out;
	}

	// read() for a resolved link: the same checks in the same order.
	double read_source(const Source &p_src, double p_unlinked) const {
		static const godot::Variant k_props = godot::String("props"), k_operation = godot::String("operation"),
				k_value = godot::String("value");
		static const godot::String constant = "Constant";
		if (p_src.kind < 0) {
			return read(p_src.uid, p_src.output, p_unlinked);
		}
		const int64_t source_uid = p_src.uid;
		if (!records.has(source_uid)) {
			return p_unlinked;
		}
		if (dead.has(source_uid)) {
			return 0.0;
		}
		if (p_src.kind <= 2) {
			const godot::Dictionary &table = p_src.kind == 0 ? inputs : (p_src.kind == 1 ? mice : pads);
			godot::Dictionary state = table.get(source_uid, godot::Dictionary());
			return link_to_double(state.get(p_src.key, 0.0));
		}
		if (p_src.kind == 3) {
			if (p_src.occupied_output || occupied_seat != source_uid) {
				return (occupied_seat == source_uid && p_src.occupied_output) ? 1.0 : 0.0;
			}
		}
		if (outputs.has(source_uid)) {
			godot::Dictionary reported = outputs[source_uid];
			return link_to_double(reported.get(p_src.key, 0.0));
		}
		if (p_src.kind == 4) {
			godot::Dictionary source = records[source_uid];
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
