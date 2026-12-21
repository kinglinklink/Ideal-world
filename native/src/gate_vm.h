#pragma once
// Native copy of logic.gd's register machine (_gate_passes / _vm_pass), for
// timing against the GDScript one. Same sums, same order, same passes.

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/typed_array.hpp>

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

protected:
	static void _bind_methods();

private:
	bool pass(const std::vector<int32_t> &entries, int pass_index, bool last_pass, double delta, bool check);
	double &at(int32_t index) { return index >= 0 ? reg[index] : reg[reg.size() + index]; }
};

} // namespace iw
