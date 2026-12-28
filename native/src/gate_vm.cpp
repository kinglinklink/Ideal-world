#include "gate_vm.h"

#include <godot_cpp/classes/worker_thread_pool.hpp>
#include <godot_cpp/classes/time.hpp>
#include <godot_cpp/core/class_db.hpp>

#include <cmath>

using namespace godot;

namespace iw {

// Godot's own helpers, so the sums match GDScript's to the last bit.
static inline double g_min(double a, double b) { return a < b ? a : b; }
static inline double g_max(double a, double b) { return a > b ? a : b; }
static inline double g_clamp(double v, double lo, double hi) { return v < lo ? lo : (v > hi ? hi : v); }
static inline double g_fposmod(double x, double y) {
	double value = std::fmod(x, y);
	if ((value < 0 && y > 0) || (value > 0 && y < 0)) {
		value += y;
	}
	value += 0.0;
	return value;
}

enum { KIND_DEAD = -1, KIND_OTHER = 0, KIND_BOOL = 1, KIND_NUMBER = 2, KIND_PID = 3, KIND_PWM = 4 };

template <typename T, typename P>
static void copy_in(std::vector<T> &to, const P &from) {
	to.resize(from.size());
	for (int64_t i = 0; i < from.size(); i++) {
		to[i] = (T)from[i];
	}
}

void GateVM::load(const PackedInt32Array &p_vk, const PackedInt32Array &p_vo, const PackedInt32Array &p_va,
		const PackedInt32Array &p_vb, const PackedInt32Array &p_vc, const PackedInt32Array &p_vr,
		const PackedInt32Array &p_vt, const PackedByteArray &p_vloop, const PackedFloat64Array &p_vv,
		const PackedFloat64Array &p_pid, const PackedInt32Array &p_run_all, const PackedInt32Array &p_run_loop,
		int p_passes) {
	copy_in(vk, p_vk);
	copy_in(vo, p_vo);
	copy_in(va, p_va);
	copy_in(vb, p_vb);
	copy_in(vc, p_vc);
	copy_in(vr, p_vr);
	copy_in(vt, p_vt);
	copy_in(vloop, p_vloop);
	copy_in(vv, p_vv);
	copy_in(pid, p_pid);
	copy_in(run_all, p_run_all);
	copy_in(run_loop, p_run_loop);
	passes = p_passes;
	size_t n = vk.size();
	latched.assign(n, 0);
	was_on.assign(n, 0);
	primed.assign(n, 0);
	timer.assign(n, 0.0);
	last.assign(n, 0.0);
	integral.assign(n, 0.0);
}

void GateVM::set_memory(const PackedFloat64Array &p_memory) {
	size_t n = vk.size();
	for (size_t i = 0; i < n && (int64_t)(i * 6 + 5) < p_memory.size(); i++) {
		latched[i] = p_memory[i * 6 + 0] != 0.0;
		was_on[i] = p_memory[i * 6 + 1] != 0.0;
		primed[i] = p_memory[i * 6 + 2] != 0.0;
		timer[i] = p_memory[i * 6 + 3];
		last[i] = p_memory[i * 6 + 4];
		integral[i] = p_memory[i * 6 + 5];
	}
}

PackedFloat64Array GateVM::get_memory() const {
	PackedFloat64Array out;
	size_t n = vk.size();
	out.resize(n * 6);
	for (size_t i = 0; i < n; i++) {
		out.set(i * 6 + 0, latched[i]);
		out.set(i * 6 + 1, was_on[i]);
		out.set(i * 6 + 2, primed[i]);
		out.set(i * 6 + 3, timer[i]);
		out.set(i * 6 + 4, last[i]);
		out.set(i * 6 + 5, integral[i]);
	}
	return out;
}

void GateVM::set_registers(const PackedFloat64Array &p_reg) {
	copy_in(reg, p_reg);
}

PackedFloat64Array GateVM::get_registers() const {
	PackedFloat64Array out;
	out.resize(reg.size());
	double *w = out.ptrw();
	for (size_t i = 0; i < reg.size(); i++) {
		w[i] = reg[i];
	}
	return out;
}

bool GateVM::pass(const std::vector<int32_t> &entries, int pass_index, bool last_pass, double delta, bool check) {
	bool changed = false;
	const bool first = pass_index == 0;
	for (int32_t i : entries) {
		const int kind = vk[i];
		double &result_reg = at(vr[i]);
		const double before = result_reg;
		bool lp = last_pass;
		if (first) {
			lp = vloop[i] == 0;
		}
		if (kind == KIND_NUMBER) {
			const int op = vo[i];
			const double a = at(va[i]);
			const double b = at(vb[i]);
			double result = 0.0;
			bool is_true = false;
			if (op == 3) {
				result = a * b;
			} else if (op == 1) {
				result = a + b;
			} else if (op == 2) {
				result = a - b;
			} else if (op == 6) {
				result = g_min(a, b);
			} else if (op == 7) {
				result = g_max(a, b);
			} else if (op == 9) {
				is_true = a > b;
				result = is_true ? 1.0 : 0.0;
			} else if (op == 0) {
				result = vv[i];
			} else if (op == 4) {
				result = std::fabs(b) > 1e-9 ? a / b : 0.0;
			} else if (op == 5) {
				result = std::fabs(a);
			} else if (op == 10) {
				result = a != 0.0 ? b : at(vc[i]);
			} else if (op == 8 || op == 11 || op == 13) {
				const double c = at(vc[i]);
				if (op == 8) {
					result = g_clamp(a, g_min(b, c), g_max(b, c));
				} else if (op == 11) {
					result = std::fabs(c - b) > 1e-9 ? (a - b) / (c - b) : 0.0;
				} else {
					is_true = a >= g_min(b, c) && a <= g_max(b, c);
					result = is_true ? 1.0 : 0.0;
				}
			} else if (op == 12) {
				result = std::fabs(b) > 1e-9 ? g_fposmod(a, b) : 0.0;
			}
			if (!std::isfinite(result)) {
				result = 0.0;
			}
			if (op != 9 && op != 13) {
				is_true = result != 0.0;
			}
			result_reg = result;
			at(vt[i]) = is_true ? 1.0 : 0.0;
		} else if (kind == KIND_BOOL) {
			const int op = vo[i];
			const bool on_a = at(va[i]) != 0.0;
			const bool on_b = at(vb[i]) != 0.0;
			bool on = false;
			if (op == 0) {
				on = on_a && on_b;
			} else if (op == 1) {
				on = on_a || on_b;
			} else if (op == 2) {
				on = !on_a;
			} else if (op == 3) {
				on = on_a != on_b;
			} else if (op == 4) {
				on = !(on_a && on_b);
			} else if (op == 5) {
				on = !(on_a || on_b);
			} else if (op == 6) {
				if (lp) {
					if (on_b) {
						latched[i] = 0;
					} else if (on_a) {
						latched[i] = 1;
					}
				}
				on = latched[i] != 0;
			} else if (op == 7) {
				if (lp) {
					if (on_a && !was_on[i]) {
						timer[i] = vv[i];
					} else if (timer[i] > 0.0) {
						timer[i] = g_max(timer[i] - delta, 0.0);
					}
					was_on[i] = on_a;
				}
				on = timer[i] > 0.0 || (on_a && !was_on[i]);
			}
			result_reg = on ? 1.0 : 0.0;
		} else if (kind == KIND_PWM) {
			const bool enabled = at(va[i]) != 0.0;
			const double frequency = g_clamp(at(vb[i]), 0.0, 120.0);
			const double duty = g_clamp(at(vc[i]), 0.0, 1.0);
			if (!primed[i]) {
				primed[i] = 1;
				last[i] = 0.0;
			}
			if (pass_index == 0) {
				last[i] = enabled ? g_fposmod(last[i] + frequency * delta, 1.0) : 0.0;
			}
			const double phase = last[i];
			const bool pwm_on = enabled && duty > 0.0 && (duty >= 1.0 || phase < duty);
			result_reg = pwm_on ? 1.0 : 0.0;
			at(vt[i]) = phase;
		} else if (kind == KIND_PID) {
			if (!lp) {
				continue;
			}
			const double *extra = &pid[i * 5];
			const double setpoint = at(va[i]);
			const double measured = at(vb[i]);
			const double low = extra[0], high = extra[1], kp = extra[2], ki = extra[3], kd = extra[4];
			const double error = setpoint - measured;
			double rate = 0.0;
			if (primed[i]) {
				rate = -(measured - last[i]) / g_max(delta, 1e-6);
			}
			last[i] = measured;
			primed[i] = 1;
			double integ = integral[i] + error * delta;
			double output = kp * error + ki * integ + kd * rate;
			if ((output > high && error > 0.0) || (output < low && error < 0.0)) {
				integ = integral[i];
				output = kp * error + ki * integ + kd * rate;
			}
			integral[i] = integ;
			result_reg = std::isfinite(output) ? g_clamp(output, low, high) : 0.0;
		}
		if (check && result_reg != before) {
			changed = true;
		}
	}
	return changed;
}

void GateVM::tick(double delta) {
	pass(run_all, 0, false, delta, false);
	if (!run_loop.empty()) {
		for (int pass_index = 1; pass_index < passes; pass_index++) {
			const bool last_pass = pass_index == passes - 1;
			const bool changed = pass(run_loop, pass_index, last_pass, delta, !last_pass);
			if (!last_pass && !changed) {
				pass(run_loop, passes - 1, true, delta, false);
				break;
			}
		}
	}
}

PackedFloat64Array GateVM::run(const PackedFloat64Array &p_registers, double delta) {
	copy_in(reg, p_registers);
	tick(delta);
	return get_registers();
}


static inline double v_to_double(const Variant &v) {
	switch (v.get_type()) {
		case Variant::FLOAT:
			return (double)v;
		case Variant::INT:
			return (double)(int64_t)v;
		case Variant::BOOL:
			return (bool)v ? 1.0 : 0.0;
		case Variant::NIL:
			return 0.0;
		default:
			return (double)v;
	}
}

void GateVM::set_io(const Array &p_snap_dicts, const Array &p_snap_keys, const PackedInt32Array &p_snap_slots,
		const PackedInt64Array &p_ext_uids, const Array &p_ext_keys, const PackedFloat64Array &p_ext_unlinked,
		const PackedInt32Array &p_ext_slots, const PackedInt32Array &p_ext_kinds, const PackedFloat64Array &p_ext_consts,
		const PackedInt32Array &p_write_back, const Array &p_vout) {
	snap_dicts.clear();
	for (int64_t i = 0; i < p_snap_dicts.size(); i++) {
		snap_dicts.push_back(p_snap_dicts[i]);
	}
	snap_keys.clear();
	snap_slots.clear();
	for (int64_t i = 0; i < p_snap_slots.size(); i++) {
		snap_keys.push_back(p_snap_keys[i]);
		snap_slots.push_back(p_snap_slots[i]);
	}
	ext_uid.clear();
	ext_key.clear();
	ext_key_text.clear();
	ext_unlinked.clear();
	ext_slot.clear();
	ext_kind.clear();
	ext_const.clear();
	for (int64_t i = 0; i < p_ext_slots.size(); i++) {
		ext_uid.push_back(p_ext_uids[i]);
		ext_key.push_back(p_ext_keys[i]);
		ext_key_text.push_back((String)p_ext_keys[i]);
		ext_unlinked.push_back(p_ext_unlinked[i]);
		ext_slot.push_back(p_ext_slots[i]);
		ext_kind.push_back(p_ext_kinds[i]);
		ext_const.push_back(p_ext_consts[i]);
	}
	write_back.assign(p_write_back.ptr(), p_write_back.ptr() + p_write_back.size());
	write_now.clear();
	write_some = false;
	vout = p_vout;
}

void GateVM::set_reg_last(const PackedFloat64Array &p_last) {
	reg_last.assign(p_last.ptr(), p_last.ptr() + p_last.size());
}

PackedFloat64Array GateVM::get_reg_last() const {
	PackedFloat64Array out;
	out.resize(reg_last.size());
	for (size_t i = 0; i < reg_last.size(); i++) {
		out.set(i, reg_last[i]);
	}
	return out;
}

PackedFloat64Array GateVM::step(const PackedFloat64Array &p_registers, double delta, int64_t p_occupied_seat,
		const Dictionary &p_records, const Dictionary &p_dead, const Dictionary &p_inputs, const Dictionary &p_mice,
		const Dictionary &p_pads, const Dictionary &p_outputs) {
	copy_in(reg, p_registers);
	// logic.gd _fill_gate_inputs
	for (size_t n = 0; n < snap_slots.size(); n++) {
		const Dictionary &d = snap_dicts[n];
		at(snap_slots[n]) = v_to_double(d.get(snap_keys[n], 0.0));
	}
	static const String occupied_name("occupied");
	for (size_t n = 0; n < ext_slot.size(); n++) {
		// spawner.gd read_output
		const int64_t source = ext_uid[n];
		double value = 0.0;
		if (!p_records.has(source)) {
			value = ext_unlinked[n];
		} else if (p_dead.has(source)) {
			value = 0.0;
		} else {
			const int kind = ext_kind[n] & 15;
			bool done = false;
			if (kind >= 1 && kind <= 3) {
				const Dictionary &table = kind == 1 ? p_inputs : (kind == 2 ? p_mice : p_pads);
				Variant state = table.get(source, Variant());
				Dictionary d = state.get_type() == Variant::DICTIONARY ? (Dictionary)state : Dictionary();
				value = v_to_double(d.get(ext_key[n], 0.0));
				done = true;
			} else if (kind == 4) {
				bool occupied = ext_key_text[n] == occupied_name;
				if (occupied || p_occupied_seat != source) {
					value = (p_occupied_seat == source && occupied) ? 1.0 : 0.0;
					done = true;
				}
			}
			if (!done) {
				Variant reported = p_outputs.get(source, Variant());
				if (reported.get_type() == Variant::DICTIONARY) {
					Dictionary d = reported;
					value = v_to_double(d.get(ext_key[n], 0.0));
				} else if (ext_kind[n] & 16) {
					value = ext_const[n];
				} else {
					value = 0.0;
				}
			}
		}
		at(ext_slot[n]) = value;
	}
	tick(delta);
	// logic.gd _write_gate_outputs (only those read outside now, Build 77)
	write_entries(write_some ? write_now : write_back);
	return get_registers();
}

// logic.gd _write_gate_outputs, for these entries.
void GateVM::write_entries(const std::vector<int32_t> &p_entries) {
	static const Variant k_result = String("result"), k_is_true = String("is_true"), k_output = String("output"),
			k_phase = String("phase");
	for (size_t n = 0; n < p_entries.size(); n++) {
		const int32_t i = p_entries[n];
		const int32_t r = vr[i];
		const int32_t t = vt[i];
		if (reg[r] != reg_last[r] || (t >= 0 && reg[t] != reg_last[t])) {
			Dictionary out = vout[i];
			const int32_t kind = vk[i];
			if (kind == 1 || kind == 2) {
				out[k_result] = reg[r];
				if (t >= 0) {
					out[k_is_true] = reg[t];
				}
			} else if (kind == 4) {
				out[k_output] = reg[r];
				out[k_phase] = reg[t];
			} else {
				out[k_output] = reg[r];
			}
			reg_last[r] = reg[r];
			if (t >= 0) {
				reg_last[t] = reg[t];
			}
		}
	}
}

void GateVM::set_write_now(const PackedInt32Array &p_entries) {
	write_now.assign(p_entries.ptr(), p_entries.ptr() + p_entries.size());
	write_some = true;
}

void GateVM::flush_outputs() {
	write_entries(write_back);
}

void GateVM::run_ticks(int ticks, double delta) {
	for (int t = 0; t < ticks; t++) {
		tick(delta);
	}
}

struct ManyJob {
	std::vector<GateVM *> vms;
	int ticks;
	double delta;
};

static void run_one(void *p_userdata, uint32_t p_index) {
	ManyJob *job = (ManyJob *)p_userdata;
	job->vms[p_index]->run_ticks(job->ticks, job->delta);
}

double GateVM::run_many(const TypedArray<GateVM> &p_vms, int ticks, double delta, bool threaded) {
	ManyJob job;
	job.ticks = ticks;
	job.delta = delta;
	for (int64_t i = 0; i < p_vms.size(); i++) {
		job.vms.push_back(Object::cast_to<GateVM>(p_vms[i]));
	}
	const uint64_t started = Time::get_singleton()->get_ticks_usec();
	if (threaded) {
		WorkerThreadPool *pool = WorkerThreadPool::get_singleton();
		const int64_t group = pool->add_native_group_task(run_one, &job, (int)job.vms.size(), -1, true, "gate vms");
		pool->wait_for_group_task_completion(group);
	} else {
		for (uint32_t i = 0; i < job.vms.size(); i++) {
			run_one(&job, i);
		}
	}
	return double(Time::get_singleton()->get_ticks_usec() - started) / 1000.0;
}

void GateVM::_bind_methods() {
	ClassDB::bind_method(D_METHOD("load", "vk", "vo", "va", "vb", "vc", "vr", "vt", "vloop", "vv", "pid", "run_all", "run_loop", "passes"), &GateVM::load);
	ClassDB::bind_method(D_METHOD("set_memory", "memory"), &GateVM::set_memory);
	ClassDB::bind_method(D_METHOD("get_memory"), &GateVM::get_memory);
	ClassDB::bind_method(D_METHOD("set_registers", "registers"), &GateVM::set_registers);
	ClassDB::bind_method(D_METHOD("get_registers"), &GateVM::get_registers);
	ClassDB::bind_method(D_METHOD("set_register", "index", "value"), &GateVM::set_register);
	ClassDB::bind_method(D_METHOD("tick", "delta"), &GateVM::tick);
	ClassDB::bind_method(D_METHOD("run", "registers", "delta"), &GateVM::run);
	ClassDB::bind_method(D_METHOD("set_io", "snap_dicts", "snap_keys", "snap_slots", "ext_uids", "ext_keys", "ext_unlinked", "ext_slots", "ext_kinds", "ext_consts", "write_back", "vout"), &GateVM::set_io);
	ClassDB::bind_method(D_METHOD("set_reg_last", "last"), &GateVM::set_reg_last);
	ClassDB::bind_method(D_METHOD("set_write_now", "entries"), &GateVM::set_write_now);
	ClassDB::bind_method(D_METHOD("flush_outputs"), &GateVM::flush_outputs);
	ClassDB::bind_method(D_METHOD("get_reg_last"), &GateVM::get_reg_last);
	ClassDB::bind_method(D_METHOD("step", "registers", "delta", "occupied_seat", "records", "dead", "inputs", "mice", "pads", "outputs"), &GateVM::step);
	ClassDB::bind_method(D_METHOD("run_ticks", "ticks", "delta"), &GateVM::run_ticks);
	ClassDB::bind_static_method("GateVM", D_METHOD("run_many", "vms", "ticks", "delta", "threaded"), &GateVM::run_many);
}

} // namespace iw
