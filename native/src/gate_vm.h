#pragma once
// Native copy of logic.gd's register machine (_gate_passes / _vm_pass), for
// timing against the GDScript one. Same sums, same order, same passes.

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/typed_array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>

#include <vector>
#include <cstdint>

namespace iw {

class GateVM : public godot::RefCounted {
	GDCLASS(GateVM, godot::RefCounted)

public:
	// The program, as logic.gd's _build_program leaves it.
	std::vector<int32_t> vk, vo, va, vb, vc, vr, vt;
	std::vector<uint8_t> vloop;
	std::vector<double> vv;
	std::vector<double> pid;   // 5 per gate: low, high, kp, ki, kd
	std::vector<int32_t> run_all, run_loop;
	// The gates' memories (logic.gd keeps them in each gate's _state dictionary).
	std::vector<uint8_t> latched, was_on, primed;
	std::vector<double> timer, last, integral;
	std::vector<double> reg;
	int passes = 4;

	void load(const godot::PackedInt32Array &p_vk, const godot::PackedInt32Array &p_vo,
			const godot::PackedInt32Array &p_va, const godot::PackedInt32Array &p_vb,
			const godot::PackedInt32Array &p_vc, const godot::PackedInt32Array &p_vr,
			const godot::PackedInt32Array &p_vt, const godot::PackedByteArray &p_vloop,
			const godot::PackedFloat64Array &p_vv, const godot::PackedFloat64Array &p_pid,
			const godot::PackedInt32Array &p_run_all, const godot::PackedInt32Array &p_run_loop, int p_passes);
	// Memories in the order latched, was_on, primed, timer, last, integral; 6 per gate.
	void set_memory(const godot::PackedFloat64Array &p_memory);
	godot::PackedFloat64Array get_memory() const;
	void set_registers(const godot::PackedFloat64Array &p_reg);
	void set_register(int p_index, double p_value) { at(p_index) = p_value; }
	godot::PackedFloat64Array get_registers() const;

	// One tick's passes, as _gate_passes.
	void tick(double delta);
	// The game's tick (Build 70): takes logic.gd's registers (inputs filled
	// in), runs one tick's passes and gives them back.
	godot::PackedFloat64Array run(const godot::PackedFloat64Array &p_registers, double delta);
	// `ticks` ticks in a row (for timing without the call overhead).
	void run_ticks(int ticks, double delta);
	// Each VM in `vms` runs `ticks` ticks; with `threads` > 1 they are shared
	// out over the engine's worker threads, one VM to a task.
	static double run_many(const godot::TypedArray<GateVM> &vms, int ticks, double delta, bool threaded);

	// What the gates read from outside and where their outputs go (Build 74):
	// logic.gd _fill_gate_inputs and _write_gate_outputs, so a whole tick is
	// one call (step).
	std::vector<godot::Dictionary> snap_dicts;   // held as Dictionaries, not read out of an Array each tick (Build 86)
	std::vector<godot::Variant> snap_keys;
	std::vector<int32_t> snap_slots;
	std::vector<int64_t> ext_uid;
	std::vector<godot::Variant> ext_key;
	std::vector<godot::String> ext_key_text;
	std::vector<double> ext_unlinked, ext_const;
	std::vector<int32_t> ext_slot, ext_kind;   // kind: 0 other, 1 input block, 2 mouse, 3 gamepad, 4 seat; | 16 a Constant number gate
	std::vector<int32_t> write_back;
	// Build 77: the entries whose outputs something outside the gates reads
	// each tick (a part's link); the rest wait in the registers until
	// flush_outputs (see logic.gd _load_vm). Empty with write_some off: all.
	std::vector<int32_t> write_now;
	bool write_some = false;
	void write_entries(const std::vector<int32_t> &p_entries);
	godot::Array vout;
	std::vector<double> reg_last;

	void set_io(const godot::Array &p_snap_dicts, const godot::Array &p_snap_keys, const godot::PackedInt32Array &p_snap_slots,
			const godot::PackedInt64Array &p_ext_uids, const godot::Array &p_ext_keys, const godot::PackedFloat64Array &p_ext_unlinked,
			const godot::PackedInt32Array &p_ext_slots, const godot::PackedInt32Array &p_ext_kinds,
			const godot::PackedFloat64Array &p_ext_consts, const godot::PackedInt32Array &p_write_back, const godot::Array &p_vout);
	void set_write_now(const godot::PackedInt32Array &p_entries);
	// Every gate's outputs that changed since they were last put in their
	// dictionaries, put there now.
	void flush_outputs();
	void set_reg_last(const godot::PackedFloat64Array &p_last);
	godot::PackedFloat64Array get_reg_last() const;
	// One whole tick: the inputs read in, the passes, the outputs put out
	// where they changed. The spawner's tables are read as read_output does.
	godot::PackedFloat64Array step(const godot::PackedFloat64Array &p_registers, double delta, int64_t p_occupied_seat,
			const godot::Dictionary &p_records, const godot::Dictionary &p_dead, const godot::Dictionary &p_inputs,
			const godot::Dictionary &p_mice, const godot::Dictionary &p_pads, const godot::Dictionary &p_outputs);

protected:
	static void _bind_methods();

private:
	bool pass(const std::vector<int32_t> &entries, int pass_index, bool last_pass, double delta, bool check);
	double &at(int32_t index) { return index >= 0 ? reg[index] : reg[reg.size() + index]; }
};

} // namespace iw
