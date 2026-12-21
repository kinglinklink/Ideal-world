extends SceneTree
## Prototype check: the game's own gate program (logic.gd's registers) run
## by GDScript and by the native GateVM, same inputs, compared to the last
## bit, then timed.
##     godot --headless --path . -s tools/native_gate_bench.gd -- "saves/F-35 Lightning II.json"

const SaveManager = preload("res://scripts/save_manager.gd")
const Traffic = preload("res://scripts/traffic.gd")

var main: Node
var file := "res://saves/F-35 Lightning II.json"
var frame := 0
var spawner: Node
var grid: Node


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.ends_with(".json"):
			file = arg
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _process(_delta: float) -> bool:
	frame += 1
	if frame == 1:
		spawner = main.get_node("Spawner")
		grid = main.get_node("BuildGrid")
	if frame == 5:
		main.get_node("Menus").start_game()
		Traffic.enabled = false
	if frame == 8:
		var save_name := "_native_bench"
		DirAccess.copy_absolute(ProjectSettings.globalize_path(file), SaveManager.path_for(save_name))
		var result: Dictionary = SaveManager.load_build(grid, save_name)
		DirAccess.remove_absolute(SaveManager.path_for(save_name))
		print("NATIVE: loaded ", result)
		main.get_node("BuildController").toggle_spawn()
	if frame == 90:
		_bench()
		return true
	return false


func _memory(logic: Node) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	for i in logic._vk.size():
		var s: Dictionary = logic._vstate[i] if logic._vstate[i] is Dictionary else {}
		out.append(1.0 if bool(s.get("latched", false)) else 0.0)
		out.append(1.0 if bool(s.get("was_on", false)) else 0.0)
		out.append(1.0 if bool(s.get("primed", false)) else 0.0)
		out.append(float(s.get("timer", 0.0)))
		out.append(float(s.get("last", 0.0)))
		out.append(float(s.get("integral", 0.0)))
	return out


func _new_vm(logic: Node) -> Object:
	var pid := PackedFloat64Array()
	for i in logic._vk.size():
		var extra: Variant = logic._vextra[i]
		for k in 5:
			pid.append(float(extra[k]) if extra is Array and (extra as Array).size() == 5 else 0.0)
	var vm: Object = ClassDB.instantiate("GateVM")
	vm.load(logic._vk, logic._vo, logic._va, logic._vb, logic._vc, logic._vr, logic._vt, logic._vloop,
			logic._vv, pid, logic._run_all, logic._run_loop, logic.GATE_PASSES)
	vm.set_registers(logic._reg)
	vm.set_memory(_memory(logic))
	return vm


func _bench() -> void:
	if not ClassDB.class_exists("GateVM"):
		print("NATIVE: the extension isn't loaded")
		return
	var logic: Node = main.get_node("Logic")
	logic._join_gates()
	if logic._program_dirty:
		logic._build_program()
	var inputs: PackedInt32Array = PackedInt32Array(logic._snap_slot) + PackedInt32Array(logic._ext_slot)
	print("NATIVE: %d gates (%d in loops), %d registers, %d inputs" % [logic._vk.size(),
			logic._run_loop.size(), logic._reg.size(), inputs.size()])
	var delta := 1.0 / 240.0

	# 1. Same inputs, every register and every memory compared each tick.
	var vm: Object = _new_vm(logic)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var mismatches := 0
	var ticks := 3000
	for t in ticks:
		for slot in inputs:
			var v: float
			var kind := rng.randi_range(0, 3)
			if kind == 0:
				v = float(rng.randi_range(0, 1))
			elif kind == 1:
				v = rng.randf_range(-2.0, 2.0)
			elif kind == 2:
				v = rng.randf_range(-500.0, 500.0)
			else:
				v = 0.0
			logic._reg[slot] = v
			vm.set_register(slot, v)
		logic._gate_passes(delta)
		vm.tick(delta)
		var a: PackedFloat64Array = logic._reg
		var b: PackedFloat64Array = vm.get_registers()
		for i in a.size():
			if a[i] != b[i] and not (is_nan(a[i]) and is_nan(b[i])):
				mismatches += 1
				if mismatches <= 5:
					print("NATIVE: tick %d register %d: GDScript %s, native %s" % [t, i, str(a[i]), str(b[i])])
		if t % 500 == 499:
			var ma := _memory(logic)
			var mb: PackedFloat64Array = vm.get_memory()
			for i in ma.size():
				if ma[i] != mb[i]:
					mismatches += 1
					if mismatches <= 10:
						print("NATIVE: tick %d memory %d (gate %d): GDScript %s, native %s" % [t, i, i / 6, str(ma[i]), str(mb[i])])
	print("NATIVE: %d ticks with random inputs, %d differences" % [ticks, mismatches])

	# 2. Time: GDScript against native, the same program, single thread.
	var runs := 4000
	var started := Time.get_ticks_usec()
	for t in runs:
		logic._gate_passes(delta)
	var gd_ms := float(Time.get_ticks_usec() - started) / 1000.0 / runs
	vm = _new_vm(logic)
	started = Time.get_ticks_usec()
	vm.run_ticks(runs, delta)
	var native_ms := float(Time.get_ticks_usec() - started) / 1000.0 / runs
	print("NATIVE: one tick of gates: GDScript %.4f ms, native %.4f ms (%.0f times faster)" % [gd_ms, native_ms, gd_ms / maxf(native_ms, 1e-9)])

	# 3. Many machines at once (a scene's real traffic cars and builds), one
	# to a worker thread against all on this one.
	var vms: Array = []
	for n in 16:
		vms.append(_new_vm(logic))
	var serial: float = ClassDB.class_call_static("GateVM", "run_many", vms, 1000, delta, false)
	var threaded: float = ClassDB.class_call_static("GateVM", "run_many", vms, 1000, delta, true)
	print("NATIVE: 16 machines x 1000 ticks: one thread %.1f ms, worker threads %.1f ms (%.2fx, %d cores here)" % [serial, threaded,
			serial / maxf(threaded, 1e-6), OS.get_processor_count()])
