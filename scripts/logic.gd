extends Node3D
## Runs the logic blocks, sensors, lights, vanish blocks, propellers and
## lift-gas tanks of a spawned build.
##
## Every physics tick each sensor measures, then the gates and PID
## controllers work out their outputs, a few passes over so a chain of gates
## settles in the same tick. Outputs go to the spawner (set_outputs), where
## motors, pistons, thrusters, guns and other gates read them through their
## links. The spawner runs first, so a part reads what the logic put out one
## tick before: 1/120 s.

const Units = preload("res://scripts/units.gd")
const PartPorts = preload("res://scripts/part_ports.gd")
const PartLibrary = preload("res://scripts/part_library.gd")
const MapInfo = preload("res://scripts/map_info.gd")
const Origin = preload("res://scripts/origin.gd")
const Aero = preload("res://scripts/aero.gd")
const Weather = preload("res://scripts/weather.gd")
const Profiler = preload("res://scripts/profiler.gd")
const Defence = preload("res://scripts/defence.gd")
const Native = preload("res://scripts/native.gd")

const GATE_PASSES := 4       # chains of up to this many gates settle in one tick
const GRAVITY := 9.81
const STEER_TIME := 0.6           # s a homing seeker takes to swing its velocity onto the aim line
const MAX_LIGHTS := 24       # light panels past this many glow but do not light their surroundings
const PROP_BLADE_FACTOR := 0.04   # thrust coefficient per blade
const PROP_EFFICIENCY := 0.8
const SEA_LEVEL_AIR := 1.225
const GATES := ["boolean_gate", "number_gate", "pid_controller", "pwm_generator"]
const SENSORS := ["speed_sensor", "altitude_sensor", "attitude_sensor", "distance_sensor", "impact_detector"]
const GRAPH_RATE := 30.0          # samples per second on a graph screen
const GRAPH_DRAW_EVERY := 0.1     # seconds between redraws of the picture on a screen
const GRAPH_SIZE := Vector2i(256, 160)
const GRAPH_LINES := ["a", "b", "c", "d"]
const GRAPH_COLORS := [Color(1.0, 0.85, 0.2), Color(0.3, 0.9, 1.0), Color(1.0, 0.4, 0.8), Color(0.45, 1.0, 0.45)]
const MAX_GRAPHS := 12            # screens past this many still record but are not drawn in the world

var spawner: Node3D = null    # spawner.gd
var terrain: Node3D = null    # terrain.gd, for the distance sensor to see the ground

var _generation := -1
var _gates: Array = []        # uids, in the order they run
var _compiled: Array = []     # one entry per gate in _gates: see _compile
var _detectors: Array = []    # impact detectors: [uid, state, outputs, threshold, pulse]
var _detectors_version := 0   # raised whenever _detectors or their state change outside the kernel (Build 88)
var _order_dirty := false     # gates were added: put them in order again before the next tick
var _looping := false         # some gates are in a loop and need the extra passes
var _owned: Dictionary = {}   # uid -> the outputs dictionary logic fills in place (gates, sensors, seekers)
var _entry_of: Dictionary = {} # gate uid -> its entry in _compiled
var _outputs_table: Dictionary = {}   # the spawner's outputs and destroyed parts, read directly
var _dead_table: Dictionary = {}
var _state: Dictionary = {}   # uid -> what a gate, PID or detector remembers between ticks
var _sensors: Array = []
var _machine_kernel: Object = null   # native.gd's MachineKernel (Build 77)
var _lights: Array = []       # {"uid", "glow" material, "lamp" OmniLight3D or null, "plain": original overrides}
var _vanish: Array = []       # {"uid", "gone"}
var _props: Array = []        # {"uid", "radius", "advance", "factor"}
var _tanks: Array = []        # {"uid", "lift"}
var _seekers: Array = []      # see _new_seeker
var _seekers_version := 0     # raised whenever _seekers changes: SeekKernel holds their state between (Build 88)
var defence: RefCounted = null   # defence.gd: radars, countermeasures, ECM, stealth, HUD indicators
var _air_frame := -1          # the physics frame _air and _ground were gathered on
var _air: Array = []          # every air target (blimps.gd air_targets) this tick
var _ground: Array = []       # and every ground target (ground_targets.gd)
## The native seeker search (Build 73, SeekKernel): it holds this tick's
## targets as packed arrays from _seek_frame on, or is null.
var _seek: Object = null
var _seek_frame := -1
var _graphs: Array = []       # see _new_graph
var _instruments: Array = []  # see _new_instrument
var _graph_clock := 0.0
var _graph_timer := 0.0
var _graph_draw := 0.0

## true: the gates run the old way (_run_gates_reference), for checking the
## fast path against. Off in the game.
static var reference_gates := false
## true: every tick the gates run both ways from the same start and what each
## way left (outputs and memory) is compared, then the fast way's is kept.
## For tools/logic_match_test.gd; the totals below say how it went.
static var cross_check := false
static var cross_ticks := 0
static var cross_differences := 0
static var cross_first := ""
## Logic on its own thread (Settings > Game): the gates' sums run on another
## core while the rest of the tick goes on, and what they give is put out at
## the start of the next tick, so everything the gates drive reacts one tick
## (1/120 s) later than with it off. That changes timing, so it is off
## unless switched on, to try. Never on with reference_gates or cross_check.
static var own_thread := false
var _gate_task := -1               # the WorkerThreadPool task running the gates, or -1
var _program_mode := -1        # which path ran last tick: 0 reference, 1 fast
var _program_dirty := true     # the fast path's program needs building again
var _bindings: Array = []      # per entry in _compiled: what each input reads, fixed at sort time (see _bind)
## The native gates (Build 70): a GateVM loaded with the same program, or
## null. While it runs, the gates' memories (latches, timers, PWM and PID)
## live in it; _memory_to_dicts puts them back in the _state dictionaries
## before anything reads or changes those.
var _vm: Object = null
## With the seekers' cross-check on: the pushes _steer would put on, noted, not put on.
var _steer_log = null
## The native impact detectors (Build 74).
var _detect: Object = null
var _vm_owns := false          # the VM holds the newest memories, not _state
var _vm_last := false          # the VM holds the newest _reg_last (its step puts the outputs out)


func setup(the_spawner: Node3D) -> void:
	spawner = the_spawner
	defence = Defence.new(self, spawner)
	add_to_group("logic")


func _physics_process(delta: float) -> void:
	var started := Profiler.start()
	_physics_tick(delta)
	Profiler.add("logic", started)


func _physics_tick(delta: float) -> void:
	if spawner == null:
		return
	if not bool(spawner.spawned):
		if _generation != -1:
			_clear()
		return
	if int(spawner.generation) != _generation:
		_clear()
		_start()
	if not _sensors.is_empty():
		_run_sensors(delta)
	_run_detectors(delta)
	if not _seekers.is_empty():
		_run_seekers(delta)
	if _order_dirty:
		_sort_gates()
	if reference_gates or cross_check:
		_join_gates()
		_memory_to_dicts()
	if reference_gates:
		if _program_mode != 0:
			_program_mode = 0
		_run_gates_reference(delta)
	elif cross_check:
		_cross_check(delta)
	else:
		if _program_mode != 1:
			_program_mode = 1
			_program_dirty = true
		_run_gates_fast(delta)
	if defence != null and not defence.is_empty():
		defence.run(delta)
	_run_vanish()
	_run_propellers()
	_run_tanks()
	_run_graphs(delta)


## The gates the way they ran up to Build 58, one dictionary lookup at a
## time: kept as the yardstick the fast path (_run_gates_fast) is checked
## against (tools/logic_match_test.gd), and switched on with
## Logic.reference_gates.
func _run_gates_reference(delta: float) -> void:
	# A gate that isn't in a loop is settled the first time it runs (see
	# _sort_gates), so it runs once, as the last pass; gates in loops, and
	# those they feed, run every pass so their signals can go round.
	for entry in _compiled:
		var looping: bool = entry[entry.size() - 1]
		if entry[1] == KIND_OTHER:
			_run_gate(entry[0], delta, 0, not looping)
		else:
			_run_compiled(entry, delta, not looping)
	if _looping:
		# The middle passes stop early once a pass changes nothing: another
		# would work out the same again.
		for pass_index in range(1, GATE_PASSES):
			var last_pass := pass_index == GATE_PASSES - 1
			var changed := false
			for entry in _compiled:
				if not entry[entry.size() - 1]:
					continue
				if entry[1] == KIND_OTHER:
					var other_out: Dictionary = _owned.get(entry[0], {})
					var other_before: float = other_out.get("output", 0.0)
					_run_gate(entry[0], delta, pass_index, last_pass)
					if other_out.get("output", 0.0) != other_before:
						changed = true
				elif last_pass:
					_run_compiled(entry, delta, true)
				else:
					var out: Dictionary = entry[7]
					var before: float = out["result"]
					_run_compiled(entry, delta, false)
					if out["result"] != before:
						changed = true
			if not last_pass and not changed:
				# Settled: straight on to the last pass.
				for entry in _compiled:
					if not entry[entry.size() - 1]:
						continue
					if entry[1] == KIND_OTHER:
						_run_gate(entry[0], delta, GATE_PASSES - 1, true)
					else:
						_run_compiled(entry, delta, true)
				break


## Runs the gates the old way, notes what that left, puts everything back
## as it was, runs them the fast way and compares (see cross_check).
func _cross_check(delta: float) -> void:
	if _program_mode != 1:
		_program_mode = 1
		_program_dirty = true
	var saved_out := {}
	var saved_state := {}
	for uid in _gates:
		saved_out[uid] = (_owned.get(uid, {}) as Dictionary).duplicate()
		saved_state[uid] = (_state.get(uid, {}) as Dictionary).duplicate()
	_run_gates_reference(delta)
	var reference_out := {}
	var reference_state := {}
	for uid in _gates:
		reference_out[uid] = (_owned.get(uid, {}) as Dictionary).duplicate()
		reference_state[uid] = (_state.get(uid, {}) as Dictionary).duplicate()
		var out: Dictionary = _owned.get(uid, {})
		var before: Dictionary = saved_out[uid]
		for key in before:
			out[key] = before[key]
		var state: Dictionary = _state.get(uid, {})
		var state_before: Dictionary = saved_state[uid]
		for key in state_before:
			state[key] = state_before[key]
	_run_gates_fast(delta)
	_memory_to_dicts()
	cross_ticks += 1
	for uid in _gates:
		var fast_out: Dictionary = _owned.get(uid, {})
		var fast_state: Dictionary = _state.get(uid, {})
		var want_out: Dictionary = reference_out[uid]
		var want_state: Dictionary = reference_state[uid]
		var same := fast_out.size() == want_out.size() and fast_state.size() == want_state.size()
		if same:
			for key in want_out:
				if not fast_out.has(key) or typeof(fast_out[key]) != typeof(want_out[key]) or fast_out[key] != want_out[key]:
					same = false
			for key in want_state:
				if not fast_state.has(key) or fast_state[key] != want_state[key]:
					same = false
		if not same:
			cross_differences += 1
			if cross_first == "":
				cross_first = "tick %d, gate %d (%s): old way %s %s, fast way %s %s" % [cross_ticks, int(uid),
						str(spawner.record_of(int(uid)).get("type", "?")), str(want_out), str(want_state), str(fast_out),
						str(fast_state)]


## Light panels and instruments only change what is drawn, so they follow
## along once a drawn frame rather than every physics tick.
func _process(_delta: float) -> void:
	if spawner == null or not bool(spawner.spawned) or int(spawner.generation) != _generation:
		return
	var started := Profiler.start()
	_run_lights()
	_run_instruments()
	Profiler.add("logic", started)


func _start() -> void:
	_generation = int(spawner.generation)
	if not spawner.parts_added.is_connected(_on_parts_added):
		spawner.parts_added.connect(_on_parts_added)
	if not spawner.teleported.is_connected(_on_teleported):
		spawner.teleported.connect(_on_teleported)
	if not spawner.part_destroyed.is_connected(_on_part_destroyed):
		spawner.part_destroyed.connect(_on_part_destroyed)
	_outputs_table = spawner._outputs
	_dead_table = spawner._dead
	var records: Dictionary = spawner.all_records()
	for key in records:
		_add_part(int(key), records[key])


## Parts made while spawned (a reload gate's payload) join in.
## The build was teleported and stopped: impact detectors would read the
## stop as a crash, so they start again from the next tick.
func _on_teleported() -> void:
	_join_gates()
	_memory_to_dicts()
	for key in _state:
		var state: Variant = _state[key]
		if state is Dictionary and (state as Dictionary).has("primed"):
			state["primed"] = false
	_detectors_version += 1


## A destroyed gate or sensor reads zero from then on: links read its
## outputs dictionary straight, so it is emptied.
func _on_part_destroyed(uid: int, _type: String, _at: Vector3, _props: Dictionary) -> void:
	_join_gates()
	_memory_to_dicts()
	var entry: Variant = _entry_of.get(uid)
	if entry != null and int(entry[1]) != KIND_OTHER:
		entry[1] = KIND_DEAD
	if entry != null:
		_program_dirty = true
	var out: Variant = _owned.get(uid)
	if out != null:
		for key in out:
			out[key] = 0.0


func _on_parts_added(uids: Array) -> void:
	_join_gates()
	_memory_to_dicts()
	if _generation != int(spawner.generation):
		return   # not started on this spawn yet; _start will find them
	for item in uids:
		var record: Dictionary = spawner.record_of(int(item))
		if not record.is_empty():
			_add_part(int(item), record)


func _add_part(uid: int, record: Dictionary) -> void:
	var type: String = record["type"]
	var props: Dictionary = record.get("props", {})
	var size_m: Vector3 = Units.to_metres(record["size"])
	if GATES.has(type):
		_gates.append(uid)
		_state[uid] = {"latched": false, "was_on": false, "timer": 0.0, "integral": 0.0,
				"last": 0.0, "primed": false}
		var compiled := _compile(uid, record)
		_compiled.append(compiled)
		_entry_of[uid] = compiled
		_owned[uid] = spawner.outputs_of(uid)
		_order_dirty = true
	elif type == "impact_detector":
		# Many of these (one in every bomb), so they keep what they need:
		# their settings and the dictionary their outputs live in.
		var out := {"triggered": 0.0, "acceleration": 0.0}
		spawner.set_outputs(uid, out)
		_owned[uid] = out
		_state[uid] = {"velocity": Vector3.ZERO, "primed": false, "pulse": 0.0}
		_detectors_version += 1
		_detectors.append([uid, _state[uid], out, float(props.get("threshold", 10.0)),
				float(props.get("pulse", 0.1))])
	elif SENSORS.has(type):
		_sensors.append(uid)
		_state[uid] = {"velocity": Vector3.ZERO, "primed": false, "pulse": 0.0}
		var sensor_out := {}
		for port in PartPorts.outputs_of(type):
			sensor_out[str(port[0])] = 0.0
		spawner.set_outputs(uid, sensor_out)
		_owned[uid] = sensor_out
	elif type == "seeker":
		_seekers.append(_new_seeker(uid, props))
		_seekers_version += 1
		_owned[uid] = spawner.outputs_of(uid)
	elif Defence.handles(type):
		_owned[uid] = defence.add(uid, type, props)
	elif type == "light_panel":
		_lights.append(_new_light(uid, props, size_m))
	elif type == "vanish_block":
		_vanish.append({"uid": uid, "gone": false, "returns": bool(props.get("returns", false)), "input": "vanish"})
	elif type == "ladder":
		_vanish.append({"uid": uid, "gone": false, "returns": true, "input": "stowed"})
	elif type == "propeller":
		var radius := 0.5 * maxf(size_m.x, size_m.z)
		var pitch := deg_to_rad(clampf(float(props.get("pitch", 20.0)), 0.0, 89.0))
		var blades := clampf(float(props.get("blades", 4.0)), 2.0, 12.0)
		# Metres the propeller would screw forward per radian it turns, at
		# three-quarters of its radius.
		var advance := 0.75 * radius * tan(pitch)
		# With its Blade pitch input linked, the pitch follows that instead
		# (a helicopter's collective, a variable-pitch propeller), read each
		# tick: -89 to 89 degrees, negative pushing the other way.
		var links: Dictionary = record.get("links", {})
		_props.append({"uid": uid, "radius": radius, "advance": advance,
				"factor": PROP_BLADE_FACTOR * blades,
				"pitch_link": links["pitch"] if links.has("pitch") else {}})
	elif type == "graph_display":
		_graphs.append(_new_graph(uid, props, size_m))
	elif type == "instrument":
		_instruments.append(_new_instrument(uid, props))
	elif type == "lift_gas_tank":
		var cells := size_m.x * size_m.y * size_m.z / pow(Units.CELL, 3)
		_tanks.append({"uid": uid, "lift": maxf(float(props.get("lift_per_block", 1.0)), 0.0) * cells})


func _clear() -> void:
	_join_gates()
	if spawner != null and spawner.gate_outputs_stale:
		flush_gate_outputs()
	_vm = null
	_vm_owns = false
	_vm_last = false
	_generation = -1
	for item in _lights:
		var light: Dictionary = item
		var lamp: Node = light["lamp"]
		if is_instance_valid(lamp):
			lamp.queue_free()
	_gates.clear()
	_compiled.clear()
	_detectors.clear()
	_detectors_version += 1
	_state.clear()
	_sensors.clear()
	_lights.clear()
	_vanish.clear()
	_props.clear()
	_tanks.clear()
	_seekers.clear()
	_seekers_version += 1
	if defence != null:
		defence.clear()
	_owned.clear()
	_entry_of.clear()
	_looping = false
	_bindings.clear()
	_program_dirty = true
	_vm_clear()
	_graphs.clear()
	for item in _instruments:
		var dial: Node = (item as Dictionary)["viewport"]
		if is_instance_valid(dial):
			dial.queue_free()
	_instruments.clear()
	_graph_clock = 0.0


# --- Gates -------------------------------------------------------------------

# --- Gates, worked out once ---------------------------------------------------
# A boolean or number gate runs four times a tick, so what it reads, what it
# does and where it puts its result are looked up once, at spawn: its
# operation as a number, each input as [source uid, output] (empty if not
# linked), and the dictionary its outputs live in, filled in place.

const KIND_DEAD := -1   # destroyed: skipped
const KIND_OTHER := 0
const KIND_BOOL := 1
const KIND_NUMBER := 2
const BOOL_OPS := {"AND": 0, "OR": 1, "NOT": 2, "XOR": 3, "NAND": 4, "NOR": 5, "Latch": 6, "Timer": 7}
const NUMBER_OPS := {"Constant": 0, "Add": 1, "Subtract": 2, "Multiply": 3, "Divide": 4, "Absolute value": 5,
		"Min": 6, "Max": 7, "Clamp": 8, "Compare": 9, "Select": 10, "Map range": 11, "Modulo": 12, "Between": 13}


## [uid, kind, operation, a, b, c, value, outputs, state, looping]; a, b
## and c are readers (see _reader), made when the gates are sorted.
func _compile(uid: int, record: Dictionary) -> Array:
	var type: String = record["type"]
	var props: Dictionary = record.get("props", {})
	var links: Dictionary = record.get("links", {})
	var sources: Array = []
	for port in ["a", "b", "c"]:
		if links.has(port):
			var link: Dictionary = links[port]
			sources.append([int(link.get("uid", 0)), str(link.get("output", ""))])
		else:
			sources.append([])
	if type == "boolean_gate":
		var out := {"result": 0.0}
		spawner.set_outputs(uid, out)
		return [uid, KIND_BOOL, int(BOOL_OPS.get(str(props.get("operation", "AND")), -1)),
				sources[0], sources[1], sources[2], maxf(float(props.get("seconds", 1.0)), 0.0), out, _state[uid], true]
	if type == "number_gate":
		var operation := int(NUMBER_OPS.get(str(props.get("operation", "Constant")), -1))
		var value := float(props.get("value", 0.0))
		var out := {"result": value if operation == 0 else 0.0, "is_true": 1.0 if operation == 0 and value != 0.0 else 0.0}
		spawner.set_outputs(uid, out)
		return [uid, KIND_NUMBER, operation, sources[0], sources[1], sources[2], value, out, _state[uid], true]
	# PIDs and PWM generators fill one dictionary in place too, so links
	# from them can be read straight.
	if type == "pid_controller":
		spawner.set_outputs(uid, {"output": 0.0})
	elif type == "pwm_generator":
		spawner.set_outputs(uid, {"output": 0.0, "phase": 0.0})
	return [uid, KIND_OTHER, true]


## Puts the gates in the order signals flow through them, so on the first
## pass of a tick each gate reads what the gates before it worked out this
## tick. A gate that isn't in a loop, and isn't fed by one, is then settled
## after the first pass: it is skipped on the middle passes, and runs again
## on the last (when latches and timers move). Gates in loops, and those fed
## by them, run on every pass, in the order they were built.
func _sort_gates() -> void:
	_join_gates()
	_order_dirty = false
	var index_of := {}
	for i in _compiled.size():
		index_of[int(_compiled[i][0])] = i
	var feeds: Array = []      # index -> indices of the gates it feeds
	var waiting: Array = []    # index -> how many gates feed it
	feeds.resize(_compiled.size())
	waiting.resize(_compiled.size())
	for i in _compiled.size():
		feeds[i] = []
		waiting[i] = 0
	var looped := {}
	for i in _compiled.size():
		var record: Dictionary = spawner.record_of(int(_compiled[i][0]))
		var links: Dictionary = record.get("links", {})
		for port in links:
			var source := int((links[port] as Dictionary).get("uid", 0))
			if not index_of.has(source):
				continue
			var j: int = index_of[source]
			if j == i:
				# Reads its own output. A PID moves once a tick, on the last
				# pass, so reading its own last output is settled; any other
				# gate that does goes round with the passes.
				if str(record.get("type", "")) != "pid_controller":
					looped[i] = true
				continue
			(feeds[j] as Array).append(i)
			waiting[i] = int(waiting[i]) + 1
	var order: Array = []
	var ready: Array = []
	for i in _compiled.size():
		if int(waiting[i]) == 0:
			ready.append(i)
	var head := 0
	while head < ready.size():
		var i: int = ready[head]
		head += 1
		order.append(i)
		for k in feeds[i]:
			waiting[k] = int(waiting[k]) - 1
			if int(waiting[k]) == 0:
				ready.append(k)
	var placed := {}
	for i in order:
		placed[i] = true
	# What is left is in a loop or fed by one: every pass, in build order.
	var stirred := looped.duplicate()
	for i in _compiled.size():
		if not placed.has(i):
			stirred[i] = true
	var spread: Array = stirred.keys()
	while not spread.is_empty():
		var i: int = spread.pop_back()
		for k in feeds[i]:
			if not stirred.has(k):
				stirred[k] = true
				spread.append(k)
	var sorted: Array = []
	for i in order:
		sorted.append(i)
	for i in _compiled.size():
		if not placed.has(i):
			sorted.append(i)
	var result: Array = []
	_looping = false
	for i in sorted:
		var entry: Array = _compiled[i]
		entry[entry.size() - 1] = stirred.has(i)
		_looping = _looping or stirred.has(i)
		if entry[1] != KIND_OTHER:
			var record: Dictionary = spawner.record_of(int(entry[0]))
			var links: Dictionary = record.get("links", {})
			var port_index := 3
			for port in ["a", "b", "c"]:
				entry[port_index] = _reader(links, port)
				port_index += 1
		result.append(entry)
	_compiled = result
	_bind_all()
	_program_dirty = true


## How a gate reads one input, worked out once: [] if it isn't linked;
## [outputs, output id] for a gate, PID, PWM, sensor or seeker, whose
## outputs live in one dictionary filled in place (emptied when the part is
## destroyed, so it reads zero); otherwise [null, uid, output id] for the
## spawner to work out (keys, the controller, seats, other parts).
func _reader(links: Dictionary, port: String) -> Array:
	if not links.has(port):
		return []
	var link: Dictionary = links[port]
	var source := int(link.get("uid", 0))
	var output := str(link.get("output", ""))
	if _owned.has(source) and not _dead_table.has(source):
		return [_owned[source], output]
	return [null, source, output]


## One input of a gate through its reader (see _reader). Gates inline this
## for speed; it is here for everything else.
func _read(source: Array, unlinked: float) -> float:
	if source.is_empty():
		return unlinked
	if source.size() == 2:
		return (source[0] as Dictionary).get(source[1], 0.0)
	return spawner.read_output(source[1], source[2], unlinked)


## A boolean or number gate, once. It runs hundreds of times a tick in a big
## build, so its inputs are read inline and its operation picked with plain
## comparisons, commonest first.
func _run_compiled(entry: Array, delta: float, last_pass: bool) -> void:
	var kind: int = entry[1]
	if kind == KIND_DEAD:
		return
	var out: Dictionary = entry[7]
	var operation: int = entry[2]
	var src: Array = entry[3]
	var a := 0.0
	if not src.is_empty():
		a = (src[0] as Dictionary).get(src[1], 0.0) if src.size() == 2 else spawner.read_output(src[1], src[2], 0.0)
	if kind == KIND_BOOL:
		src = entry[4]
		var b_value := 0.0
		if not src.is_empty():
			b_value = (src[0] as Dictionary).get(src[1], 0.0) if src.size() == 2 else spawner.read_output(src[1], src[2], 0.0)
		var on_a := a != 0.0
		var on_b := b_value != 0.0
		var on := false
		if operation == 0:
			on = on_a and on_b
		elif operation == 1:
			on = on_a or on_b
		elif operation == 2:
			on = not on_a
		elif operation == 3:
			on = on_a != on_b
		elif operation == 4:
			on = not (on_a and on_b)
		elif operation == 5:
			on = not (on_a or on_b)
		elif operation == 6:
			# Latch: A switches it on, B switches it off.
			var state: Dictionary = entry[8]
			if last_pass:
				if on_b:
					state["latched"] = false
				elif on_a:
					state["latched"] = true
			on = state["latched"]
		elif operation == 7:
			# Timer: when A switches on, the result stays on for the timer length.
			var state: Dictionary = entry[8]
			if last_pass:
				if on_a and not state["was_on"]:
					state["timer"] = entry[6]
				elif state["timer"] > 0.0:
					state["timer"] = maxf(float(state["timer"]) - delta, 0.0)
				state["was_on"] = on_a
			on = float(state["timer"]) > 0.0 or (on_a and not state["was_on"])
		out["result"] = 1.0 if on else 0.0
		return
	var value: float = entry[6]
	src = entry[4]
	var b := value   # an unlinked B is the constant
	if not src.is_empty():
		b = (src[0] as Dictionary).get(src[1], 0.0) if src.size() == 2 else spawner.read_output(src[1], src[2], value)
	var result := 0.0
	var is_true := false
	if operation == 3:
		result = a * b
	elif operation == 1:
		result = a + b
	elif operation == 2:
		result = a - b
	elif operation == 6:
		result = minf(a, b)
	elif operation == 7:
		result = maxf(a, b)
	elif operation == 9:
		is_true = a > b
		result = 1.0 if is_true else 0.0
	elif operation == 0:
		result = value
	elif operation == 4:
		result = a / b if absf(b) > 1e-9 else 0.0
	elif operation == 5:
		result = absf(a)
	elif operation == 10:
		var c := _read(entry[5], 0.0)
		result = b if a != 0.0 else c
	elif operation == 8 or operation == 11 or operation == 13:
		var c := _read(entry[5], 0.0)
		if operation == 8:
			result = clampf(a, minf(b, c), maxf(b, c))
		elif operation == 11:
			result = (a - b) / (c - b) if absf(c - b) > 1e-9 else 0.0
		else:
			is_true = a >= minf(b, c) and a <= maxf(b, c)
			result = 1.0 if is_true else 0.0
	elif operation == 12:
		result = fposmod(a, b) if absf(b) > 1e-9 else 0.0
	if not is_finite(result):
		result = 0.0
	if operation != 9 and operation != 13:
		is_true = result != 0.0
	out["result"] = result
	out["is_true"] = 1.0 if is_true else 0.0


func _run_gate(uid: int, delta: float, pass_index: int, last_pass: bool) -> void:
	var record: Dictionary = spawner.record_of(uid)
	if record.is_empty():
		return
	var links: Dictionary = record.get("links", {})
	var props: Dictionary = record.get("props", {})
	var state: Dictionary = _state[uid]
	var type: String = record["type"]
	if type == "boolean_gate":
		var a: bool = spawner.input_value(links, "a", 0.0) != 0.0
		var b: bool = spawner.input_value(links, "b", 0.0) != 0.0
		var on := false
		match str(props.get("operation", "AND")):
			"AND": on = a and b
			"OR": on = a or b
			"NOT": on = not a
			"XOR": on = a != b
			"NAND": on = not (a and b)
			"NOR": on = not (a or b)
			"Latch":
				# A switches it on, B switches it off.
				if last_pass:
					if b:
						state["latched"] = false
					elif a:
						state["latched"] = true
				on = state["latched"]
			"Timer":
				# When A switches on, the result stays on for the timer length.
				if last_pass:
					if a and not state["was_on"]:
						state["timer"] = maxf(float(props.get("seconds", 1.0)), 0.0)
					elif state["timer"] > 0.0:
						state["timer"] = maxf(float(state["timer"]) - delta, 0.0)
					state["was_on"] = a
				on = float(state["timer"]) > 0.0 or (a and not state["was_on"])
		spawner.set_outputs(uid, {"result": 1.0 if on else 0.0})
	elif type == "number_gate":
		var value := float(props.get("value", 0.0))
		var a: float = spawner.input_value(links, "a", 0.0)
		var b: float = spawner.input_value(links, "b", value)   # an unlinked B is the constant
		var c: float = spawner.input_value(links, "c", 0.0)
		var result := 0.0
		var is_true := false
		match str(props.get("operation", "Constant")):
			"Constant": result = value
			"Add": result = a + b
			"Subtract": result = a - b
			"Multiply": result = a * b
			"Divide": result = a / b if absf(b) > 1e-9 else 0.0
			"Absolute value": result = absf(a)
			"Min": result = minf(a, b)
			"Max": result = maxf(a, b)
			"Clamp": result = clampf(a, minf(b, c), maxf(b, c))
			"Compare":
				is_true = a > b
				result = 1.0 if is_true else 0.0
			"Select": result = b if a != 0.0 else c
			"Map range":
				# A from the range B to C onto 0 to 1.
				result = (a - b) / (c - b) if absf(c - b) > 1e-9 else 0.0
			"Modulo":
				# A wrapped into 0 up to B: a crank's angle into one turn, say.
				result = fposmod(a, b) if absf(b) > 1e-9 else 0.0
			"Between":
				# On while A is between B and C: a spark window, say.
				is_true = a >= minf(b, c) and a <= maxf(b, c)
				result = 1.0 if is_true else 0.0
		if not is_finite(result):
			result = 0.0
		if not ["Compare", "Between"].has(str(props.get("operation", ""))):
			is_true = result != 0.0
		spawner.set_outputs(uid, {"result": result, "is_true": 1.0 if is_true else 0.0})
	elif type == "pwm_generator":
		# On for `duty` of each cycle, at `frequency` cycles a second. The clock
		# moves once a tick, on the first pass, so the output is there for the
		# rest of the chain in the same tick.
		var enabled: bool = spawner.input_value(links, "enable", 1.0) != 0.0
		var frequency: float = clampf(spawner.input_value(links, "frequency", float(props.get("frequency", 2.0))),
				0.0, 120.0)
		var duty: float = clampf(spawner.input_value(links, "duty", float(props.get("duty", 50.0)) / 100.0), 0.0, 1.0)
		if not bool(state["primed"]):
			state["primed"] = true
			state["last"] = 0.0
		if pass_index == 0:
			state["last"] = fposmod(float(state["last"]) + frequency * delta, 1.0) if enabled else 0.0
		var phase: float = state["last"]
		var on := enabled and duty > 0.0 and (duty >= 1.0 or phase < duty)
		var pwm_out: Dictionary = spawner.outputs_of(uid)
		pwm_out["output"] = 1.0 if on else 0.0
		pwm_out["phase"] = phase
	elif type == "pid_controller":
		if not last_pass:
			return   # it integrates over time, so it runs once a tick
		var setpoint: float = spawner.input_value(links, "setpoint", 0.0)
		var measured: float = spawner.input_value(links, "measurement", 0.0)
		var low := float(props.get("output_min", -1.0))
		var high := float(props.get("output_max", 1.0))
		if high < low:
			var swap := low
			low = high
			high = swap
		var kp := float(props.get("kp", 1.0))
		var ki := float(props.get("ki", 0.0))
		var kd := float(props.get("kd", 0.0))
		var error := setpoint - measured
		# Rate taken from the measurement, so a jump in the setpoint does not kick.
		var rate := 0.0
		if state["primed"]:
			rate = -(measured - float(state["last"])) / maxf(delta, 1e-6)
		state["last"] = measured
		state["primed"] = true
		var integral := float(state["integral"]) + error * delta
		var output := kp * error + ki * integral + kd * rate
		# Stop winding up the integral while the output is pinned at a limit.
		if (output > high and error > 0.0) or (output < low and error < 0.0):
			integral = float(state["integral"])
			output = kp * error + ki * integral + kd * rate
		state["integral"] = integral
		spawner.outputs_of(uid)["output"] = clampf(output, low, high) if is_finite(output) else 0.0


# --- Sensors -----------------------------------------------------------------

## The sensors: speed, altitude, attitude and distance in C++ when the
## library is there (Build 77), the GDScript way (_run_sensor) otherwise.
func _run_sensors(delta: float) -> void:
	if not Native.active():
		for uid in _sensors:
			_run_sensor(uid, delta)
		return
	if _machine_kernel == null:
		_machine_kernel = Native.make("MachineKernel")
	if not Native.cross_check:
		_machine_kernel.run_sensors(_sensors, spawner, self, delta, Weather.native_state(), Origin.offset, true, terrain)
		return
	# Both ways: the kernel's values without writing them, then the GDScript.
	var would: Array = _machine_kernel.run_sensors(_sensors, spawner, self, delta, Weather.native_state(),
			Origin.offset, false, terrain)
	for uid in _sensors:
		_run_sensor(uid, delta)
	Native.cross_sensors += 1
	for n in range(0, would.size(), 3):
		var out: Dictionary = spawner.outputs_of(int(would[n]))
		var mine: float = would[n + 2]
		var theirs: float = out.get(would[n + 1], NAN)
		if mine != theirs:
			Native.note_difference("sensor %d %s: native %s, GDScript %s" % [would[n], would[n + 1], mine, theirs])
			break


func _run_sensor(uid: int, delta: float) -> void:
	var record: Dictionary = spawner.record_of(uid)
	if record.is_empty():
		return
	var frame_and_body: Array = spawner.part_frame(uid)
	if frame_and_body.is_empty():
		return
	var frame: Transform3D = frame_and_body[0]
	var body: RigidBody3D = frame_and_body[1]
	var props: Dictionary = record.get("props", {})
	var velocity := _velocity_at(body, frame.origin)
	var out: Dictionary = spawner.outputs_of(uid)
	match str(record["type"]):
		"speed_sensor":
			# Also through the air (the wind taken off), along its own axes
			# (its front is -Z, as the attitude sensor's): sideways over
			# forward is the sideslip, upward over forward the angle of
			# attack (negative).
			var axes := frame.basis.orthonormalized()
			var air := velocity - Weather.wind_at(frame.origin)
			out["speed"] = velocity.length()
			out["forward"] = air.dot(-axes.z)
			out["sideways"] = air.dot(axes.x)
			out["upward"] = air.dot(axes.y)
		"altitude_sensor":
			out["altitude"] = Origin.to_map(frame.origin).y + MapInfo.BASE_ELEVATION
		"attitude_sensor":
			var forward := -frame.basis.z.normalized()
			var right := frame.basis.x.normalized()
			var up := frame.basis.y.normalized()
			var pitch := rad_to_deg(asin(clampf(forward.y, -1.0, 1.0)))
			var roll := rad_to_deg(atan2(-right.y, up.y))
			var yaw := fposmod(rad_to_deg(atan2(forward.x, -forward.z)), 360.0)   # 0 north, 90 east
			var spin: Vector3 = frame.basis.orthonormalized().inverse() * body.angular_velocity
			out["pitch"] = pitch
			out["roll"] = roll
			out["yaw"] = yaw
			out["pitch_rate"] = rad_to_deg(spin.x)
			out["roll_rate"] = rad_to_deg(-spin.z)
			out["yaw_rate"] = rad_to_deg(-spin.y)
		"distance_sensor":
			var reach := maxf(float(props.get("range", 100.0)), 0.0)
			out["distance"] = _distance(body, frame, reach)
		"impact_detector":
			var state: Dictionary = _state[uid]
			var g := 0.0
			if state["primed"]:
				g = (velocity - (state["velocity"] as Vector3)).length() / maxf(delta, 1e-6) / GRAVITY
			state["velocity"] = velocity
			state["primed"] = true
			if g >= float(props.get("threshold", 10.0)):
				state["pulse"] = maxf(float(props.get("pulse", 0.1)), delta)
			else:
				state["pulse"] = maxf(float(state["pulse"]) - delta, 0.0)
			out["triggered"] = 1.0 if float(state["pulse"]) > 0.0 else 0.0
			out["acceleration"] = g


## Impact detectors: the acceleration in g, from the change of speed of the
## point they sit at since the last tick; on for their signal length once it
## passes their trigger level.
## The impact detectors: the native kernel does them (Build 74) when the
## library is there, the GDScript way (_run_detectors_gd) otherwise.
func _run_detectors(delta: float) -> void:
	if not Native.active() or _detectors.is_empty():
		_run_detectors_gd(delta)
		return
	if _detect == null:
		_detect = Native.make("SeekKernel")
	if Native.cross_check:
		var copies: Array = []
		for entry in _detectors:
			copies.append([entry[0], (entry[1] as Dictionary).duplicate(), (entry[2] as Dictionary).duplicate(), entry[3], entry[4]])
		var native_keep: bool = _detect.run_detectors(copies, _dead_table, spawner._pieces, spawner.PIECES, delta)
		var before := _detectors.size()
		_run_detectors_gd(delta)
		Native.cross_detectors += copies.size()
		if before != _detectors.size():
			return   # destroyed ones dropped: nothing else changed
		for n in copies.size():
			var want: Array = _detectors[n]
			var got: Array = copies[n]
			if want[1] != got[1] or want[2] != got[2]:
				Native.note_difference("tick %d, impact detector %d: GDScript %s %s, native %s %s" % [
						Engine.get_physics_frames(), int(want[0]), want[1], want[2], got[1], got[2]])
		return
	var keep: bool = _detect.run_detectors(_detectors, _dead_table, spawner._pieces, spawner.PIECES, delta, _detectors_version)
	if keep and Engine.get_physics_frames() % 60 == 0:
		_detectors = _detectors.filter(func(entry: Array) -> bool: return not _dead_table.has(int(entry[0])))
		_detectors_version += 1


func _run_detectors_gd(delta: float) -> void:
	_detectors_version += 1   # what the kernel holds is out of date after this
	var keep := false
	for entry in _detectors:
		var uid: int = entry[0]
		if _dead_table.has(uid):
			keep = true
			continue
		var frame_and_body: Array = spawner.part_frame(uid)
		if frame_and_body.is_empty():
			continue
		var body: RigidBody3D = frame_and_body[1]
		var velocity := _velocity_at(body, (frame_and_body[0] as Transform3D).origin)
		var state: Dictionary = entry[1]
		var g := 0.0
		if state["primed"]:
			g = (velocity - (state["velocity"] as Vector3)).length() / maxf(delta, 1e-6) / GRAVITY
		state["velocity"] = velocity
		state["primed"] = true
		if g >= float(entry[3]):
			state["pulse"] = maxf(float(entry[4]), delta)
		else:
			state["pulse"] = maxf(float(state["pulse"]) - delta, 0.0)
		var out: Dictionary = entry[2]
		out["triggered"] = 1.0 if float(state["pulse"]) > 0.0 else 0.0
		out["acceleration"] = g
	# Destroyed ones are dropped from the list now and then.
	if keep and Engine.get_physics_frames() % 60 == 0:
		_detectors = _detectors.filter(func(entry: Array) -> bool: return not _dead_table.has(int(entry[0])))


## How fast a point fixed to a body is moving.
func _velocity_at(body: RigidBody3D, point: Vector3) -> Vector3:
	var centre: Vector3 = body.global_transform * body.center_of_mass
	return body.linear_velocity + body.angular_velocity.cross(point - centre)


## Metres from the sensor's face to whatever is in front of it, out to
## `reach`: anything solid, the ground, or the lake. `reach` if nothing.
func _distance(body: RigidBody3D, frame: Transform3D, reach: float) -> float:
	var forward := -frame.basis.z.normalized()
	var start := frame.origin
	var end := start + forward * reach
	var nearest := reach
	var query := PhysicsRayQueryParameters3D.create(start, end, Units.LAYER_WORLD | Units.LAYER_BODIES)
	query.exclude = [body.get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		nearest = start.distance_to(hit["position"])
	# The ground and the lake, which are only solid near the character:
	# along the line in up to 40 steps (2 m apart at most), then halving the
	# step where it first goes under, to a few centimetres. A long reach
	# (a bomber's height finder) costs no more than a short one.
	if terrain != null:
		var travel := minf(nearest, reach)
		var steps := clampi(int(ceil(travel / 2.0)), 1, 40)
		var above := 0.0
		for step in range(1, steps + 1):
			var along := travel * float(step) / steps
			if _under_ground(start + forward * along):
				var below := along
				while below - above > 0.05:
					var middle := (above + below) * 0.5
					if _under_ground(start + forward * middle):
						below = middle
					else:
						above = middle
				nearest = below
				break
			above = along
	return nearest


func _under_ground(point: Vector3) -> bool:
	return point.y < MapInfo.LAKE_Y or point.y < terrain.ground_at(point)


# --- Lights and vanishing ----------------------------------------------------

## Build 62: with glow on (Settings > Display > Lighting), light panels and
## lamps glow into the bloom, by their brightness (hud.gd sets it). Off, they
## are flat colour as before.
static var bloom := false
const BLOOM_GAIN := 3.0


func _new_light(uid: int, props: Dictionary, size_m: Vector3) -> Dictionary:
	var glow := StandardMaterial3D.new()
	glow.emission_enabled = true
	glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var plain: Array = []
	for item in spawner.part_nodes(uid):
		var pair: Array = item
		var mesh: MeshInstance3D = pair[0]
		plain.append(mesh.material_override if mesh != null else null)
	var lamp: OmniLight3D = null
	if _lights.size() < MAX_LIGHTS:
		lamp = OmniLight3D.new()
		lamp.shadow_enabled = false
		lamp.omni_range = clampf(4.0 + 6.0 * maxf(size_m.x, size_m.z), 4.0, 40.0)
		lamp.visible = false
		lamp.add_to_group("lamp_shadow")   # the nearest few cast shadows on High and Ultra (daylight.gd)
		add_child(lamp)
	var color := Color.WHITE
	var stored: Variant = props.get("color", Color.WHITE)
	if stored is Color:
		color = stored
	elif Color.html_is_valid(str(stored)):
		color = Color.html(str(stored))
	return {"uid": uid, "glow": glow, "lamp": lamp, "plain": plain, "color": color,
			"brightness": maxf(float(props.get("brightness", 1.0)), 0.0), "lit": -1}


func _run_lights() -> void:
	for item in _lights:
		var light: Dictionary = item
		var uid: int = light["uid"]
		var record: Dictionary = spawner.record_of(uid)
		var lamp: OmniLight3D = light["lamp"]
		if record.is_empty():
			if lamp != null:
				lamp.visible = false
			continue
		var links: Dictionary = record.get("links", {})
		var base: Color = light["color"]
		var on: bool = spawner.input_value(links, "on", 1.0) != 0.0
		var color := base
		if links.has("red") or links.has("green") or links.has("blue"):
			color = Color(
					clampf(spawner.input_value(links, "red", base.r * 255.0) / 255.0, 0.0, 1.0),
					clampf(spawner.input_value(links, "green", base.g * 255.0) / 255.0, 0.0, 1.0),
					clampf(spawner.input_value(links, "blue", base.b * 255.0) / 255.0, 0.0, 1.0))
		var nodes: Array = spawner.part_nodes(uid)
		var first: Object = (nodes[0] as Array)[0] if not nodes.is_empty() else null
		# Only when something changed: switching materials and lights costs
		# the renderer, and a big build has dozens of panels.
		var changed: bool = on != bool(light.get("was_on", not on)) or color != light.get("was_color", Color(-1, -1, -1)) \
				or first != light.get("was_mesh") or bloom != bool(light.get("was_bloom", not bloom))
		if changed:
			light["was_on"] = on
			light["was_color"] = color
			light["was_mesh"] = first
			light["was_bloom"] = bloom
			var glow: StandardMaterial3D = light["glow"]
			var plain: Array = light["plain"]
			for index in nodes.size():
				var pair: Array = nodes[index]
				var mesh: MeshInstance3D = pair[0]
				if mesh == null:
					continue
				if on:
					mesh.material_override = glow
				elif index < plain.size():
					mesh.material_override = plain[index]
			if on:
				glow.albedo_color = color
				glow.emission = color
				glow.emission_energy_multiplier = float(light["brightness"])
				if bloom:
					# Build 62: lit by its own light, bright enough to glow
					# into the bloom, more as its brightness goes up.
					glow.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
					glow.albedo_color = color * 0.15
					glow.emission_energy_multiplier = float(light["brightness"]) * BLOOM_GAIN
				else:
					glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			if lamp != null:
				lamp.visible = on and float(light["brightness"]) > 0.0
				lamp.light_color = color
				lamp.light_energy = float(light["brightness"])
		if lamp != null and lamp.visible:
			var frame: Array = spawner.part_frame(uid)
			if not frame.is_empty():
				lamp.global_position = (frame[0] as Transform3D).origin


func _run_vanish() -> void:
	for item in _vanish:
		var block: Dictionary = item
		var uid: int = block["uid"]
		var record: Dictionary = spawner.record_of(uid)
		if record.is_empty():
			continue
		var wanted: bool = spawner.input_value(record.get("links", {}), str(block.get("input", "vanish")), 0.0) != 0.0
		if not wanted and not bool(block["returns"]) and bool(block["gone"]):
			wanted = true   # set to stay gone
		if wanted == bool(block["gone"]):
			continue
		block["gone"] = wanted
		for pair_item in spawner.part_nodes(uid):
			var pair: Array = pair_item
			var mesh: MeshInstance3D = pair[0]
			var collider: CollisionShape3D = pair[1]
			if mesh != null:
				mesh.visible = not wanted
			if collider != null:
				collider.disabled = wanted


# --- Propellers and lift gas -------------------------------------------------

## A propeller pushes along its spin axis (its own Y) according to how fast
## it turns: the pitch sets how far each turn screws it through the air, and
## the thrust falls off as the air coming at it catches up with that. Spun
## the other way it pushes the other way. It takes torque to turn in
## proportion, so the motor driving it feels the load. Speed out is in rpm.
func _run_propellers() -> void:
	for item in _props:
		var prop: Dictionary = item
		var uid: int = prop["uid"]
		var frame_and_body: Array = spawner.part_frame(uid)
		if frame_and_body.is_empty():
			continue
		var frame: Transform3D = frame_and_body[0]
		var body: RigidBody3D = frame_and_body[1]
		var axis := frame.basis.y.normalized()
		var spin := body.angular_velocity.dot(axis)
		spawner.set_outputs(uid, {"speed": absf(spin) * 60.0 / TAU})
		if body.freeze:
			continue
		var advance: float = prop["advance"]
		var radius: float = prop["radius"]
		var pitch_link: Dictionary = prop["pitch_link"]
		if not pitch_link.is_empty():
			var degrees: float = spawner.read_output(int(pitch_link.get("uid", 0)), str(pitch_link.get("output", "")), 0.0)
			advance = 0.75 * radius * tan(deg_to_rad(clampf(degrees, -89.0, 89.0)))
		var pitch_speed := spin * advance
		var inflow := (_velocity_at(body, frame.origin) - Weather.wind_at(frame.origin)).dot(axis)
		var density := Aero.air_density(Origin.to_map(frame.origin).y)
		var disc := PI * radius * radius
		var thrust: float = density * disc * float(prop["factor"]) * (pitch_speed - inflow) * absf(pitch_speed)
		if absf(thrust) < 1e-4:
			continue
		body.sleeping = false
		body.apply_force(axis * thrust, frame.origin - body.global_position)
		spawner.note_force(uid * 8, axis * thrust)
		# The torque it takes to turn: against the spin, or with it when the
		# air drives it round (windmilling).
		body.apply_torque(-axis * thrust * advance / PROP_EFFICIENCY)


## A lift-gas tank lifts straight up by its setting per block of its size,
## scaled by the amount input (full when unlinked) and thinning with the air.
func _run_tanks() -> void:
	for item in _tanks:
		var tank: Dictionary = item
		var uid: int = tank["uid"]
		var record: Dictionary = spawner.record_of(uid)
		if record.is_empty():
			continue
		var frame_and_body: Array = spawner.part_frame(uid)
		if frame_and_body.is_empty():
			continue
		var frame: Transform3D = frame_and_body[0]
		var body: RigidBody3D = frame_and_body[1]
		if body.freeze:
			continue
		var amount := clampf(spawner.input_value(record.get("links", {}), "amount", 1.0), 0.0, 1.0)
		var thin := Aero.air_density(Origin.to_map(frame.origin).y) / SEA_LEVEL_AIR
		var lift: float = float(tank["lift"]) * amount * thin
		if lift <= 0.0:
			continue
		body.sleeping = false
		body.apply_force(Vector3.UP * lift, frame.origin - body.global_position)
		spawner.note_force(uid * 8, Vector3.UP * lift)


# --- Seekers ---------------------------------------------------------------------

## A seeker looks for air targets (the blimps), or ground targets (the
## armoured vehicles) if set to, ahead of it along its own -Z,
## locks the one nearest to where it points within its cone and range, and
## keeps it while it stays in sight. Its outputs say where the target is.
## A seeker set to steer turns the body it is on toward the target (with a
## little lead) up to its g limit, as a homing missile: by default only once
## its payload has been let go off a reload gate. Seekers let go together
## with "Split the targets" on pick different targets where there are enough.
func _new_seeker(uid: int, props: Dictionary) -> Dictionary:
	var steer_modes := ["When let go", "Always", "Never"]
	var out := {"locked": 0.0, "bearing": 0.0, "elevation": 0.0, "distance": 0.0, "closing": 0.0,
			"health": 0.0, "near": 0.0}
	spawner.set_outputs(uid, out)
	return {"uid": uid, "out": out, "target": -1, "dropped": false, "since": 0.0,
			"ground": str(props.get("looks_for", "Air targets")) == "Ground targets",
			# "Air, then ground": looks for air targets, and for ground
			# targets only while there is no air target for it.
			"fallback": str(props.get("looks_for", "Air targets")) == "Air, then ground",
			"all_round": maxf(float(props.get("all_round", 0.0)), 0.0),
			"range": maxf(float(props.get("range", 4000.0)), 0.0),
			"cone": deg_to_rad(clampf(float(props.get("cone", 30.0)), 0.5, 89.0)),
			"steer": maxi(steer_modes.find(str(props.get("steer", "When let go"))), 0),
			"turn_g": maxf(float(props.get("turn_g", 20.0)), 0.0),
			"delay": maxf(float(props.get("delay", 0.5)), 0.0),
			"fuse": maxf(float(props.get("fuse", 0.0)), 0.0),
			"spread": bool(props.get("spread", true)),
			# "Your aim": it looks along the way from it to where you aim
			# (the crosshair) instead of along its nose, and let go with
			# nothing locked it flies to that point.
			"aim": str(props.get("guide", "Its own nose")) == "Your aim (the crosshair)"}


## Every air target (or every ground target) this tick, gathered once for
## all the seekers.
func _targets(ground: bool) -> Array:
	var frame := Engine.get_physics_frames()
	if frame != _air_frame:
		_air_frame = frame
		_air = []
		_ground = []
		for node in get_tree().get_nodes_in_group("air_targets"):
			_air.append_array(node.air_targets())
		for node in get_tree().get_nodes_in_group("ground_targets"):
			_ground.append_array(node.ground_targets())
	return _ground if ground else _air


## The native seeker search with this tick's targets in it, or null (the
## library isn't there or the switch is off).
func _seek_kernel() -> Object:
	if not Native.active():
		return null
	if _seek == null:
		_seek = Native.make("SeekKernel")
	var frame := Engine.get_physics_frames()
	if _seek_frame != frame:
		_seek_frame = frame
		# Each target's place, size, id, speed and health, read in C++ by
		# each source as _targets lists them, without the dictionaries
		# (Build 77).
		_seek.clear_targets()
		for node in get_tree().get_nodes_in_group("air_targets"):
			if node.has_method("seek_targets_into"):
				node.seek_targets_into(_seek)
			else:
				_seek.add_targets(false, node.air_targets())
		for node in get_tree().get_nodes_in_group("ground_targets"):
			if node.has_method("seek_targets_into"):
				node.seek_targets_into(_seek)
			else:
				_seek.add_targets(true, node.ground_targets())
		if Native.cross_check:
			Native.cross_targets += 1
			if not _seek.same_targets(false, _targets(false)) or not _seek.same_targets(true, _targets(true)):
				Native.note_difference("seekers' targets: native and GDScript lists differ (%d air, %d ground)" % [
						_targets(false).size(), _targets(true).size()])
	return _seek


## A key for a target in the seekers' shared tallies: air and ground
## targets are numbered apart.
static func _claim_key(ground: bool, id: int) -> int:
	return id + (1 << 40) if ground else id


## How far off a seeker's nose a target is, in radians: to the nearest edge
## of it, so a big one close up counts as dead ahead sooner.
static func _off_nose(nose: Vector3, from: Vector3, target: Dictionary) -> float:
	var to: Vector3 = (target["position"] as Vector3) - from
	var distance := to.length()
	if distance < 0.001:
		return 0.0
	var angle := acos(clampf(nose.dot(to / distance), -1.0, 1.0))
	return maxf(angle - atan2(float(target["radius"]), distance), 0.0)


static func _surface_distance(target: Dictionary, point: Vector3) -> float:
	var middle: Vector3 = target["position"]
	var axis: Vector3 = target["axis"]
	var reach: float = maxf(float(target["half_length"]) - float(target["radius"]), 0.0)
	var along := clampf((point - middle).dot(axis), -reach, reach)
	return maxf(point.distance_to(middle + axis * along) - float(target["radius"]), 0.0)


## The seekers' tick: the native kernel does all of it (Build 74) when the
## library is there, the GDScript way (_run_seekers_gd) otherwise.
func _run_seekers(delta: float) -> void:
	var kernel := _seek_kernel()
	if kernel == null:
		_run_seekers_gd(delta)
		return
	if Native.cross_check:
		_cross_check_seekers(delta, kernel)
		return
	var gone: bool = kernel.run_seekers(_seekers, spawner._records, spawner._dead, spawner._pieces,
			spawner._payload_safe, spawner.PIECES, spawner, self, defence, delta, true, _seekers_version)
	if gone and Engine.get_physics_frames() % 60 == 0:
		_seekers = _seekers.filter(func(entry: Dictionary) -> bool:
			return not spawner.record_of(int(entry["uid"])).is_empty())
		_seekers_version += 1


## Both ways on the same tick: the kernel works on copies of the seekers and
## notes its pushes instead of putting them on, the GDScript runs as always,
## and every seeker, every output and every push are compared.
func _cross_check_seekers(delta: float, kernel: Object) -> void:
	_seekers_version += 1   # the GDScript runs on the real ones below
	var copies: Array = []
	for item in _seekers:
		var copy: Dictionary = (item as Dictionary).duplicate()
		copy["out"] = ((item as Dictionary)["out"] as Dictionary).duplicate()
		copies.append(copy)
	kernel.run_seekers(copies, spawner._records, spawner._dead, spawner._pieces,
			spawner._payload_safe, spawner.PIECES, spawner, self, defence, delta, false)
	var actions: Array = kernel.steer_actions()
	_steer_log = []
	_run_seekers_gd(delta)
	var gd_log: Array = _steer_log
	_steer_log = null
	Native.cross_seek_ticks += 1
	var tick := Engine.get_physics_frames()
	# The GDScript may have dropped the seekers whose parts are gone (once a
	# second): those changed nothing, so compare the rest by part.
	var by_uid: Dictionary = {}
	for item in copies:
		by_uid[int((item as Dictionary)["uid"])] = item
	for n in _seekers.size():
		var want: Dictionary = _seekers[n]
		var got: Dictionary = by_uid.get(int(want["uid"]), {})
		if got.is_empty():
			Native.note_difference("tick %d, seeker %d: missing from the native run" % [tick, int(want["uid"])])
			continue
		for key in ["target", "dropped", "since", "ground"]:
			if typeof(want[key]) != typeof(got[key]) or want[key] != got[key]:
				Native.note_difference("tick %d, seeker %d %s: GDScript %s, native %s" % [tick, int(want["uid"]), key,
						var_to_str(want[key]), var_to_str(got[key])])
		var want_out: Dictionary = want["out"]
		var got_out: Dictionary = got["out"]
		if want_out.keys() != got_out.keys():
			Native.note_difference("tick %d, seeker %d output names differ" % [tick, int(want["uid"])])
			continue
		for key in want_out:
			if typeof(want_out[key]) != typeof(got_out[key]) or want_out[key] != got_out[key]:
				Native.note_difference("tick %d, seeker %d output %s: GDScript %s, native %s" % [tick, int(want["uid"]), key,
						var_to_str(want_out[key]), var_to_str(got_out[key])])
	var bodies: Array = actions[0]
	var flat: PackedVector3Array = actions[1]
	if bodies.size() != gd_log.size():
		Native.note_difference("tick %d: %d seeker pushes GDScript, %d native" % [tick, gd_log.size(), bodies.size()])
		return
	for n in bodies.size():
		var entry: Array = gd_log[n]
		Native.cross_seek_pushes += 1
		if entry[0] != bodies[n] or Vector3(1.0 if entry[1] else 0.0, 0.0, 0.0) != flat[n * 3] \
				or entry[2] != flat[n * 3 + 1] or entry[3] != flat[n * 3 + 2]:
			Native.note_difference("tick %d: seeker push %d differs: GDScript %s, native %s %s %s" % [tick, n,
					var_to_str(entry.slice(1)), flat[n * 3], flat[n * 3 + 1], flat[n * 3 + 2]])


func _run_seekers_gd(delta: float) -> void:
	_seekers_version += 1   # what the kernel holds is out of date after this
	var lists := {false: _targets(false), true: _targets(true)}
	var ids := {false: {}, true: {}}
	for ground in [false, true]:
		for item in lists[ground]:
			(ids[ground] as Dictionary)[int(item["id"])] = item
	# What the seekers already let go are after, for the others to split from.
	var claims: Dictionary = {}
	for item in _seekers:
		var seeker: Dictionary = item
		if bool(seeker["dropped"]) and int(seeker["target"]) >= 0:
			var claim := _claim_key(bool(seeker["ground"]), int(seeker["target"]))
			claims[claim] = int(claims.get(claim, 0)) + 1
	var gone := false
	var aim_point := Vector3.INF   # where you aim, for the seekers that follow it; read once a tick
	var aim_read := false
	for item in _seekers:
		var seeker: Dictionary = item
		var uid: int = seeker["uid"]
		var ground: bool = seeker["ground"]
		var record: Dictionary = spawner.record_of(uid)
		var frame_and_body: Array = spawner.part_frame(uid) if not record.is_empty() else []
		if frame_and_body.is_empty():
			gone = true
			continue
		var frame: Transform3D = frame_and_body[0]
		var body: RigidBody3D = frame_and_body[1]
		var out: Dictionary = seeker["out"]
		var was_dropped: bool = seeker["dropped"]
		var dropped: bool = spawner.is_dropped_payload(uid)
		seeker["dropped"] = dropped
		if dropped:
			seeker["since"] = float(seeker["since"]) + delta
		var old: int = seeker["target"]
		if spawner.input_value(record.get("links", {}), "on", 1.0) == 0.0:
			if was_dropped and old >= 0:
				claims[_claim_key(ground, old)] = int(claims.get(_claim_key(ground, old), 0)) - 1
			seeker["target"] = -1
			for key in out:
				out[key] = 0.0
			continue
		var from := frame.origin
		var nose := -frame.basis.z.normalized()
		var guided: bool = seeker["aim"]
		var look := nose   # the way it looks for a target
		if guided:
			if not aim_read:
				aim_read = true
				var aim := _build_aim()
				if not aim.is_empty():
					aim_point = aim["point"]
			if aim_point != Vector3.INF and from.distance_to(aim_point) > 1.0:
				look = (aim_point - from).normalized()
		var reach: float = seeker["range"]
		var cone: float = seeker["cone"]
		var all_round: float = seeker["all_round"]
		var steering: bool = seeker["steer"] == 1 or (seeker["steer"] == 0 and dropped)
		# Keep the lock while the target stays in sight (a little past the
		# cone and range, or the all-round reach, so it doesn't flicker at
		# the edge).
		var current: Dictionary = (ids[ground] as Dictionary).get(old, {})
		var keep := false
		if not current.is_empty():
			var how_far := _surface_distance(current, from)
			keep = how_far <= all_round * 1.1 or (how_far <= reach * 1.1 \
					and _off_nose(nose if steering else look, from, current) \
					<= (maxf(cone * 1.25, deg_to_rad(75.0)) if steering else cone * 1.25))
		if bool(seeker["fallback"]) and keep and ground and _any_in_sight(lists[false], look, from, seeker):
			keep = false   # chasing a ground target, and an air target has come into sight
		if dropped and not was_dropped:
			keep = false   # just let go: choose again, splitting from the others
		if not keep:
			if was_dropped and old >= 0 and (ids[ground] as Dictionary).has(old):
				claims[_claim_key(ground, old)] = int(claims.get(_claim_key(ground, old), 0)) - 1
			var best := -1
			var kinds: Array = [false, true] if bool(seeker["fallback"]) else [ground]
			for kind in kinds:
				best = _choose_target(lists[kind], look, from, seeker, claims, kind, dropped)
				ground = kind
				if best >= 0:
					break
			if best < 0 and defence != null and not guided:
				# Nothing in its own sight: the build's radar can cue it
				# onto a contact anywhere within its range.
				for kind in kinds:
					best = _radar_cued(kind, from, reach, claims, dropped, ids[kind])
					ground = kind
					if best >= 0:
						break
			seeker["ground"] = ground
			seeker["target"] = best
			if dropped and best >= 0:
				claims[_claim_key(ground, best)] = int(claims.get(_claim_key(ground, best), 0)) + 1
			current = (ids[ground] as Dictionary).get(best, {})
		if current.is_empty():
			for key in out:
				out[key] = 0.0
			# Nothing locked: one guided by your aim flies to where you aim.
			if guided and steering and dropped and aim_point != Vector3.INF \
					and float(seeker["since"]) >= float(seeker["delay"]):
				var velocity_now := _velocity_at(body, from)
				var line := (aim_point - from).normalized()
				_steer(body, from, nose, velocity_now, {"position": aim_point, "velocity": Vector3.ZERO},
						velocity_now.dot(line), float(seeker["turn_g"]), true)
			continue
		var target_at: Vector3 = current["position"]
		var target_velocity: Vector3 = current["velocity"]
		var own_velocity := _velocity_at(body, from)
		var to := target_at - from
		var distance := to.length()
		var local := frame.basis.orthonormalized().inverse() * to
		var surface := _surface_distance(current, from)
		var closing := -(to / maxf(distance, 0.001)).dot(target_velocity - own_velocity)
		out["locked"] = 1.0
		out["bearing"] = rad_to_deg(atan2(local.x, -local.z))
		out["elevation"] = rad_to_deg(atan2(local.y, Vector2(local.x, local.z).length()))
		out["distance"] = surface
		out["closing"] = closing
		out["health"] = float(current["health"])
		# A payload's seeker (steers when let go) fuses only once let go, so a
		# target passing close to the plane can't set off what is still on
		# the rack.
		var armed: bool = dropped or seeker["steer"] != 0
		out["near"] = 1.0 if armed and float(seeker["fuse"]) > 0.0 and surface <= float(seeker["fuse"]) else 0.0
		if steering and (not dropped or float(seeker["since"]) >= float(seeker["delay"])):
			_steer(body, from, nose, own_velocity, current, closing, float(seeker["turn_g"]), guided)
	if gone and Engine.get_physics_frames() % 60 == 0:
		_seekers = _seekers.filter(func(entry: Dictionary) -> bool:
			return not spawner.record_of(int(entry["uid"])).is_empty())


## Where you aim, in the build you sit in: {"point", "hit"} from combat.gd,
## or empty with nobody in its seat.
func _build_aim() -> Dictionary:
	if not spawner.has_meta("combat"):
		return {}
	var combat: Node = spawner.get_meta("combat")
	if combat == null or not is_instance_valid(combat):
		return {}
	return combat.seat_aim()


## A radar contact for a seeker with nothing in its own sight: the nearest
## within its range, passing over those other seekers let go are after
## where there are others. -1 for none.
func _radar_cued(ground: bool, from: Vector3, reach: float, claims: Dictionary, dropped: bool, by_id: Dictionary) -> int:
	var cued: Array = defence.radar_cue(ground, from, reach)
	var first := -1
	for item in cued:
		var id := int(item)
		if not by_id.has(id):
			continue
		if first < 0:
			first = id
		if not dropped or int(claims.get(_claim_key(ground, id), 0)) == 0:
			return id
	return first


## The target a seeker would pick from `targets`: anything within its
## all-round reach, in any direction, comes first, the nearest first; then
## what is within its cone and range, the nearest to where it points first.
## Let go with "Split the targets" on, it passes over targets that other
## seekers let go are already after, where there are others.
func _choose_target(targets: Array, nose: Vector3, from: Vector3, seeker: Dictionary, claims: Dictionary,
		ground: bool, dropped: bool) -> int:
	var kernel := _seek_kernel()
	if kernel != null and is_same(targets, _ground if ground else _air):
		var picked: int = kernel.choose(ground, nose, from, float(seeker["all_round"]), float(seeker["cone"]),
				float(seeker["range"]), dropped, bool(seeker["spread"]), claims)
		if Native.cross_check:
			var want := _choose_target_gd(targets, nose, from, seeker, claims, ground, dropped)
			Native.cross_seeks += 1
			if want >= 0:
				Native.cross_seek_hits += 1
			if want != picked:
				Native.note_difference("tick %d, seeker %d target: GDScript %d, native %d" % [Engine.get_physics_frames(),
						int(seeker["uid"]), want, picked])
			return want
		return picked
	return _choose_target_gd(targets, nose, from, seeker, claims, ground, dropped)


func _choose_target_gd(targets: Array, nose: Vector3, from: Vector3, seeker: Dictionary, claims: Dictionary,
		ground: bool, dropped: bool) -> int:
	var best := -1
	var best_score := INF
	var all_round: float = seeker["all_round"]
	for candidate in targets:
		var how_far := _surface_distance(candidate, from)
		var score := 0.0
		if how_far <= all_round:
			score = -100000.0 + how_far / 10.0   # all round: well ahead of anything in the cone, near first
		else:
			var angle := _off_nose(nose, from, candidate)
			if angle > float(seeker["cone"]) or how_far > float(seeker["range"]):
				continue
			score = rad_to_deg(angle)
		if dropped and bool(seeker["spread"]):
			score += 1000000.0 * float(claims.get(_claim_key(ground, int(candidate["id"])), 0))
		if score < best_score:
			best_score = score
			best = int(candidate["id"])
	return best


## Whether any of `targets` is in a seeker's sight: all round, or in its cone.
func _any_in_sight(targets: Array, nose: Vector3, from: Vector3, seeker: Dictionary) -> bool:
	var kernel := _seek_kernel()
	if kernel != null and (is_same(targets, _air) or is_same(targets, _ground)):
		var seen: bool = kernel.any_in_sight(is_same(targets, _ground), nose, from, float(seeker["all_round"]),
				float(seeker["range"]), float(seeker["cone"]))
		if Native.cross_check:
			var want := _any_in_sight_gd(targets, nose, from, seeker)
			Native.cross_seeks += 1
			if want:
				Native.cross_seek_hits += 1
			if want != seen:
				Native.note_difference("tick %d, seeker %d sight: GDScript %s, native %s" % [Engine.get_physics_frames(),
						int(seeker["uid"]), want, seen])
			return want
		return seen
	return _any_in_sight_gd(targets, nose, from, seeker)


func _any_in_sight_gd(targets: Array, nose: Vector3, from: Vector3, seeker: Dictionary) -> bool:
	for candidate in targets:
		var how_far := _surface_distance(candidate, from)
		if how_far <= float(seeker["all_round"]):
			return true
		if how_far <= float(seeker["range"]) and _off_nose(nose, from, candidate) <= float(seeker["cone"]):
			return true
	return false


## Turns a homing body toward where its target will be: a sideways push
## that swings its velocity onto the line to that point (gravity held off),
## up to `turn_g`, and the body turned so the seeker points along its
## velocity, lining its motor and fins up with the way it is going.
func _steer(body: RigidBody3D, from: Vector3, nose: Vector3, velocity: Vector3, target: Dictionary,
		closing: float, turn_g: float, lead_nose := false) -> void:
	var target_at: Vector3 = target["position"]
	var time_to_go := clampf((target_at - from).length() / maxf(closing, 50.0), 0.0, 10.0)
	var want := (target_at + (target["velocity"] as Vector3) * time_to_go - from).normalized()
	var speed := velocity.length()
	var force := Vector3.ZERO
	var pushed := false
	if speed > 1.0:
		var heading := velocity / speed
		var push := (want * speed - velocity) / STEER_TIME
		push -= heading * push.dot(heading)
		var down := Vector3(0.0, -GRAVITY, 0.0)
		push -= down - heading * down.dot(heading)
		force = push.limit_length(turn_g * GRAVITY) * body.mass
		pushed = true
		body.apply_central_force(force)
	# Point along the velocity, or at the aim point while still slow. With
	# lead_nose (a seeker guided by your aim), point past the aim line by as
	# much as the flight is off it, so a burning rocket pushes the flight
	# round onto it too: a missile fired steeply down at something close
	# turns in time instead of flying on past it.
	var facing := want if speed < 20.0 else velocity / speed
	if lead_nose and speed >= 20.0:
		var past := want * 2.0 - velocity / speed
		if past.length_squared() > 0.0001:
			facing = past.normalized()
	var axis := nose.cross(facing)
	var angle := atan2(axis.length(), nose.dot(facing))
	var spin := Vector3.ZERO
	if axis.length_squared() > 1e-10:
		spin = axis.normalized() * minf(angle * 12.0, 25.0)
	if _steer_log != null:
		# The cross-check (_cross_check_seekers) notes the push and the spin
		# to compare with the native run's, which put nothing on.
		_steer_log.append([body, pushed, force, spin])
	body.sleeping = false
	body.angular_velocity = spin


# --- Graph screens -------------------------------------------------------------

## A graph screen: up to four lines plotted against time, drawn on both of
## its big faces and, for the vehicle the character sits in, on screen too
## (game_hud.gd reads graphs_for_screen).
func _new_graph(uid: int, props: Dictionary, _size_m: Vector3) -> Dictionary:
	var graph := {
		"uid": uid,
		"window": clampf(float(props.get("window", 10.0)), 1.0, 600.0),
		"low": float(props.get("low", 0.0)),
		"high": float(props.get("high", 0.0)),
		"labels": [str(props.get("label_a", "A")), str(props.get("label_b", "B")),
				str(props.get("label_c", "C")), str(props.get("label_d", "D"))],
		"on_screen": bool(props.get("on_screen", true)),
		"times": PackedFloat32Array(),
		"values": [PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array()],
		"linked": [false, false, false, false],
		"image": null,
		"texture": null,
	}
	var record: Dictionary = spawner.record_of(uid)
	var links: Dictionary = record.get("links", {})
	for index in 4:
		(graph["linked"] as Array)[index] = links.has(GRAPH_LINES[index])
	if _graphs.size() < MAX_GRAPHS:
		var image := Image.create_empty(GRAPH_SIZE.x, GRAPH_SIZE.y, false, Image.FORMAT_RGBA8)
		image.fill(Color(0.02, 0.04, 0.03))
		var texture := ImageTexture.create_from_image(image)
		graph["image"] = image
		graph["texture"] = texture
		var look := StandardMaterial3D.new()
		look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		look.albedo_texture = texture
		look.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
		for side in [1.0, -1.0]:
			var facing: float = side
			spawner.attach_extra(uid, func(place: Transform3D, size: Vector3) -> Node3D:
				var quad := QuadMesh.new()
				quad.size = Vector2(size.x * 0.9, size.y * 0.86)
				var screen := MeshInstance3D.new()
				screen.mesh = quad
				screen.material_override = look
				screen.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				# The quad faces +Z; turned half round for the back face.
				var turn := Basis.IDENTITY if facing > 0.0 else Basis(Vector3.UP, PI)
				screen.transform = place * Transform3D(turn, Vector3(0.0, 0.0, facing * (size.z * 0.5 + 0.003)))
				return screen)
	return graph


# --- Instruments ------------------------------------------------------------

const MAX_INSTRUMENTS := 16
const INSTRUMENT_SIZE := 192

## A dial drawn in its own little viewport, shown on both faces of the part.
func _new_instrument(uid: int, props: Dictionary) -> Dictionary:
	var dial := {"uid": uid, "kind": str(props.get("kind", "Airspeed")), "top": float(props.get("top", 100.0)),
			"bottom": float(props.get("bottom", 0.0)), "label": str(props.get("label", "")), "viewport": null, "face": null}
	if _instruments.size() >= MAX_INSTRUMENTS:
		return dial
	var viewport := SubViewport.new()
	viewport.size = Vector2i(INSTRUMENT_SIZE, INSTRUMENT_SIZE)
	viewport.transparent_bg = false
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var face := DialFace.new()
	face.size = Vector2(INSTRUMENT_SIZE, INSTRUMENT_SIZE)
	face.kind = dial["kind"]
	face.label = dial["label"]
	viewport.add_child(face)
	add_child(viewport)
	dial["viewport"] = viewport
	dial["face"] = face
	var look := StandardMaterial3D.new()
	look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	look.albedo_texture = viewport.get_texture()
	for side in [1.0, -1.0]:
		var facing: float = side
		spawner.attach_extra(uid, func(place: Transform3D, size: Vector3) -> Node3D:
			var quad := QuadMesh.new()
			quad.size = Vector2(size.x * 0.9, size.y * 0.9)
			var screen := MeshInstance3D.new()
			screen.mesh = quad
			screen.material_override = look
			screen.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			var turn := Basis.IDENTITY if facing > 0.0 else Basis(Vector3.UP, PI)
			screen.transform = place * Transform3D(turn, Vector3(0.0, 0.0, facing * (size.z * 0.5 + 0.004)))
			return screen)
	return dial


func _fuel_share() -> float:
	for sibling in get_parent().get_children():
		if sibling != self and sibling.has_method("total_fuel") and sibling.get("spawner") == spawner:
			var capacity: float = sibling.total_capacity()
			return float(sibling.total_fuel()) / capacity if capacity > 0.0 else 0.0
	return 0.0


func _run_instruments() -> void:
	for item in _instruments:
		var dial: Dictionary = item
		var face: Control = dial["face"]
		if face == null or not is_instance_valid(face):
			continue
		var uid: int = dial["uid"]
		var frame: Array = spawner.part_frame(uid)
		if frame.is_empty():
			continue
		var place: Transform3D = frame[0]
		var body: RigidBody3D = frame[1]
		var reading := 0.0
		var shown := 0.0
		match str(dial["kind"]):
			"Airspeed":
				reading = (body.linear_velocity - Weather.wind_at(place.origin)).length()
				shown = reading / maxf(float(dial["top"]), 1e-6)
				face.set("text", "%.0f m/s" % reading)
			"Altitude":
				reading = Origin.to_map(place.origin).y + MapInfo.BASE_ELEVATION
				shown = fposmod(reading / maxf(float(dial["top"]), 1e-6), 1.0)
				face.set("text", "%.0f m" % reading)
			"Fuel":
				reading = _fuel_share()
				shown = reading
				face.set("text", "%.0f%%" % (reading * 100.0))
			"Value":
				var record: Dictionary = spawner.record_of(uid)
				reading = spawner.input_value(record.get("links", {}), "value", 0.0)
				var bottom: float = dial["bottom"]
				shown = (reading - bottom) / maxf(float(dial["top"]) - bottom, 1e-6)
				face.set("text", "%.2f" % reading if absf(reading) < 100.0 else "%.0f" % reading)
			"Artificial horizon":
				# The part's face looks back at the pilot: the vehicle's nose is its -Z.
				var nose := -place.basis.z.normalized()
				var right := place.basis.x.normalized()
				face.set("pitch", asin(clampf(nose.y, -1.0, 1.0)))
				face.set("roll", atan2(right.y, place.basis.y.normalized().y))
		face.set("needle", shown)
		face.queue_redraw()


## The face of a dial: a needle sweeping 270° over twelve ticks with the
## reading written below, or for an artificial horizon, sky over ground
## moving with pitch and roll behind a fixed aircraft symbol.
class DialFace:
	extends Control
	var kind := "Airspeed"
	var label := ""
	var text := ""
	var needle := 0.0
	var pitch := 0.0
	var roll := 0.0

	func _draw() -> void:
		var middle := size * 0.5
		var radius := size.x * 0.46
		var font := get_theme_default_font()
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.05, 0.05, 0.06))
		if kind == "Artificial horizon":
			var sky := Color(0.25, 0.55, 0.9)
			var ground := Color(0.55, 0.36, 0.18)
			draw_circle(middle, radius, sky)
			# The horizon line moves down as the nose goes up, and tilts against the roll.
			var drop := clampf(pitch / deg_to_rad(45.0), -1.2, 1.2) * radius
			var across := Vector2(cos(-roll), sin(-roll))
			var down := Vector2(-across.y, across.x)
			var centre := middle + down * drop
			var points := PackedVector2Array()
			for step in 33:
				var angle := TAU * step / 32.0
				var point := middle + Vector2(cos(angle), sin(angle)) * radius
				if (point - centre).dot(down) > 0.0:
					points.append(point)
			if points.size() > 2:
				# Close the ground along the horizon line.
				var ordered := Array(points)
				ordered.sort_custom(func(a, b): return (a - centre).angle() < (b - centre).angle())
				draw_colored_polygon(PackedVector2Array(ordered), ground)
			draw_line(centre - across * radius * 1.2, centre + across * radius * 1.2, Color.WHITE, 2.0)
			for mark in [-20, -10, 10, 20]:
				var at := centre - down * radius * float(mark) / 45.0
				draw_line(at - across * radius * 0.2, at + across * radius * 0.2, Color(1, 1, 1, 0.7), 1.0)
			draw_line(middle + Vector2(-radius * 0.5, 0), middle + Vector2(-radius * 0.15, 0), Color(1.0, 0.8, 0.1), 4.0)
			draw_line(middle + Vector2(radius * 0.15, 0), middle + Vector2(radius * 0.5, 0), Color(1.0, 0.8, 0.1), 4.0)
			draw_circle(middle, 4.0, Color(1.0, 0.8, 0.1))
		else:
			draw_circle(middle, radius, Color(0.1, 0.1, 0.11))
			draw_arc(middle, radius, 0.0, TAU, 48, Color(0.7, 0.7, 0.72), 2.0)
			var start := deg_to_rad(135.0)
			for tick in 13:
				var tick_angle := start + deg_to_rad(270.0) * tick / 12.0
				var outer := middle + Vector2(cos(tick_angle), sin(tick_angle)) * radius * 0.92
				var inner := middle + Vector2(cos(tick_angle), sin(tick_angle)) * radius * (0.78 if tick % 3 == 0 else 0.85)
				draw_line(inner, outer, Color.WHITE, 2.0 if tick % 3 == 0 else 1.0)
			if kind == "Fuel":
				draw_arc(middle, radius * 0.88, start, start + deg_to_rad(270.0) * 0.15, 12, Color(0.9, 0.2, 0.1), 4.0)
			var angle := start + deg_to_rad(270.0) * clampf(needle, 0.0, 1.0)
			draw_line(middle, middle + Vector2(cos(angle), sin(angle)) * radius * 0.8, Color(1.0, 0.55, 0.1), 4.0)
			draw_circle(middle, 6.0, Color(0.8, 0.8, 0.8))
			draw_string(font, middle + Vector2(-radius, radius * 0.55), text, HORIZONTAL_ALIGNMENT_CENTER, radius * 2.0, 22, Color.WHITE)
		var title := label if label != "" else kind
		draw_string(font, middle + Vector2(-radius, -radius * 0.35), title, HORIZONTAL_ALIGNMENT_CENTER, radius * 2.0, 16, Color(0.8, 0.85, 0.9))


func _run_graphs(delta: float) -> void:
	if _graphs.is_empty():
		return
	_graph_clock += delta
	_graph_timer -= delta
	if _graph_timer <= 0.0:
		_graph_timer = 1.0 / GRAPH_RATE
		for item in _graphs:
			_sample_graph(item)
	_graph_draw -= delta
	if _graph_draw <= 0.0:
		_graph_draw = GRAPH_DRAW_EVERY
		for item in _graphs:
			var graph: Dictionary = item
			if graph["image"] != null and not spawner.record_of(int(graph["uid"])).is_empty():
				_draw_graph(graph)


func _sample_graph(graph: Dictionary) -> void:
	var record: Dictionary = spawner.record_of(int(graph["uid"]))
	if record.is_empty():
		return
	var links: Dictionary = record.get("links", {})
	var times: PackedFloat32Array = graph["times"]
	times.append(_graph_clock)
	var values: Array = graph["values"]
	for index in 4:
		var line: PackedFloat32Array = values[index]
		line.append(spawner.input_value(links, GRAPH_LINES[index], 0.0))
		values[index] = line
	# Forget what has scrolled off the left edge.
	var oldest := _graph_clock - float(graph["window"])
	var drop := 0
	while drop < times.size() - 2 and times[drop] < oldest:
		drop += 1
	if drop > 0:
		times = times.slice(drop)
		for index in 4:
			values[index] = (values[index] as PackedFloat32Array).slice(drop)
	graph["times"] = times


## The range a graph's lines are drawn over: its settings, or the lines'
## own lowest and highest if the settings' two ends are the same.
static func graph_range(graph: Dictionary) -> Vector2:
	var low: float = graph["low"]
	var high: float = graph["high"]
	if high > low:
		return Vector2(low, high)
	low = INF
	high = -INF
	var values: Array = graph["values"]
	var linked: Array = graph["linked"]
	for index in 4:
		if not linked[index]:
			continue
		for value in (values[index] as PackedFloat32Array):
			low = minf(low, value)
			high = maxf(high, value)
	if low > high:
		return Vector2(-1.0, 1.0)
	if high - low < 0.000001:
		return Vector2(low - 1.0, high + 1.0)
	var margin := (high - low) * 0.08
	return Vector2(low - margin, high + margin)


func _draw_graph(graph: Dictionary) -> void:
	var image: Image = graph["image"]
	var width := GRAPH_SIZE.x
	var height := GRAPH_SIZE.y
	image.fill(Color(0.02, 0.04, 0.03))
	# A faint grid: quarters up the screen, and the zero line brighter.
	var span := graph_range(graph)
	for quarter in range(1, 4):
		var row := int(height * quarter / 4.0)
		for x in range(0, width, 2):
			image.set_pixel(x, row, Color(0.1, 0.22, 0.14))
	if span.x < 0.0 and span.y > 0.0:
		var zero_row := int((1.0 - (0.0 - span.x) / (span.y - span.x)) * (height - 1))
		for x in width:
			image.set_pixel(x, clampi(zero_row, 0, height - 1), Color(0.25, 0.45, 0.3))
	var times: PackedFloat32Array = graph["times"]
	var values: Array = graph["values"]
	var linked: Array = graph["linked"]
	var window: float = graph["window"]
	if times.size() >= 2:
		var newest: float = times[times.size() - 1]
		for index in 4:
			if not linked[index]:
				continue
			var line: PackedFloat32Array = values[index]
			var color: Color = GRAPH_COLORS[index]
			var last := Vector2i(-1, -1)
			for sample in times.size():
				var x := int((1.0 - (newest - times[sample]) / window) * (width - 1))
				var fraction := (line[sample] - span.x) / (span.y - span.x)
				var y := int((1.0 - clampf(fraction, 0.0, 1.0)) * (height - 1))
				var point := Vector2i(clampi(x, 0, width - 1), y)
				if last.x >= 0:
					_line(image, last, point, color)
				last = point
	(graph["texture"] as ImageTexture).update(image)


## A straight line of pixels from `a` to `b`.
static func _line(image: Image, a: Vector2i, b: Vector2i, color: Color) -> void:
	var steps := maxi(absi(b.x - a.x), absi(b.y - a.y))
	if steps == 0:
		image.set_pixelv(a, color)
		return
	for step in steps + 1:
		var t := float(step) / steps
		image.set_pixel(int(round(lerpf(a.x, b.x, t))), int(round(lerpf(a.y, b.y, t))), color)


## What the targeting box draws, one view for each kind of target the seated
## build's seekers look for (air first, then ground): from a seeker still on
## board (a radar before one on a payload), what it has locked, everything
## else in its sight, and what the seekers already let go are chasing.
## Where this build's homing missiles after air target `id` are (world
## points): the enemy jets break away from them.
func chasing(id: int) -> Array:
	var points: Array = []
	if spawner == null or not bool(spawner.spawned):
		return points
	for item in _seekers:
		var seeker: Dictionary = item
		if not bool(seeker["dropped"]) or bool(seeker["ground"]) or int(seeker["target"]) != id:
			continue
		var frame: Array = spawner.part_frame(int(seeker["uid"]))
		if not frame.is_empty():
			points.append((frame[0] as Transform3D).origin)
	return points


## The defence panel and radar contacts for the HUD and the minimap, while
## you sit in this build: {} otherwise.
func defence_view() -> Dictionary:
	if defence == null or spawner == null or not bool(spawner.spawned) or int(spawner.occupied_seat) == 0:
		return {}
	return defence.view()


func radar_contacts() -> Array:
	if defence == null or spawner == null or not bool(spawner.spawned) or int(spawner.occupied_seat) == 0:
		return []
	return defence.contacts()


func seeker_views() -> Array:
	var views: Array = []
	if spawner == null or not bool(spawner.spawned) or int(spawner.occupied_seat) == 0 or _seekers.is_empty():
		return views
	for ground in [false, true]:
		var view := _seeker_view(ground)
		if not view.is_empty():
			views.append(view)
	return views


func _seeker_view(ground: bool) -> Dictionary:
	var aiming: Dictionary = {}
	var chased: Array = []
	for item in _seekers:
		var seeker: Dictionary = item
		if bool(seeker["ground"]) != ground:
			continue
		var uid: int = seeker["uid"]
		if spawner.record_of(uid).is_empty():
			continue
		if bool(seeker["dropped"]):
			if int(seeker["target"]) >= 0:
				chased.append(int(seeker["target"]))
			continue
		if aiming.is_empty() or (spawner.is_payload(int(aiming["uid"])) and not spawner.is_payload(uid)):
			aiming = seeker
	if aiming.is_empty() and chased.is_empty():
		return {}
	var view := {"locked": {}, "in_sight": [], "chased": [], "range": 0.0, "cone": 0.0, "all_round": 0.0, "on": false,
			"ground": ground}
	var targets := _targets(ground)
	var by_id: Dictionary = {}
	for item in targets:
		by_id[int(item["id"])] = item
	for id in chased:
		if by_id.has(id):
			view["chased"].append(by_id[id])
	if aiming.is_empty():
		return view
	var frame_and_body: Array = spawner.part_frame(int(aiming["uid"]))
	if frame_and_body.is_empty():
		return view
	var frame: Transform3D = frame_and_body[0]
	var from := frame.origin
	var nose := -frame.basis.z.normalized()
	view["range"] = aiming["range"]
	view["cone"] = aiming["cone"]
	view["all_round"] = aiming["all_round"]
	view["on"] = spawner.input_value(spawner.record_of(int(aiming["uid"])).get("links", {}), "on", 1.0) != 0.0
	view["locked"] = by_id.get(int(aiming["target"]), {})
	for item in targets:
		var how_far := _surface_distance(item, from)
		if how_far <= float(aiming["all_round"]) \
				or (how_far <= float(aiming["range"]) and _off_nose(nose, from, item) <= float(aiming["cone"])):
			view["in_sight"].append(item)
	return view


## The graphs to draw on screen: those set to show there, on the vehicle
## the character is sitting in. Each is the dictionary from _new_graph.
func graphs_for_screen() -> Array:
	var shown: Array = []
	if spawner == null or not bool(spawner.spawned) or int(spawner.occupied_seat) == 0:
		return shown
	for item in _graphs:
		var graph: Dictionary = item
		if bool(graph["on_screen"]) and not spawner.record_of(int(graph["uid"])).is_empty():
			shown.append(graph)
	return shown


# --- Gates, fast path -----------------------------------------------------------
# The same gates, worked out the same way and in the same order as
# _run_gates_reference, but with every signal in one flat list of numbers
# (registers) instead of a dictionary per gate. Each gate's inputs and
# outputs are register numbers, fixed when the program is built, so a gate
# is a few array reads, its sum and one or two writes. What is read from
# outside the gates (sensors, seekers, keys, seats, other parts) does not
# change while the gates run, so it is copied into its registers once at the
# start of a tick; at the end, each gate's outputs go back into its outputs
# dictionary, where motors, thrusters, guns and the screens read them.
# A gate fed only by constants (unlinked inputs, Constant gates, other such
# gates) always works out the same, so it is worked out once, when the
# program is built, and not every tick.
# The program is built again when the gates are sorted again (parts added)
# or a gate is destroyed (so what read it reads zero from then on).

const KIND_PID := 3
const KIND_PWM := 4

var _reg := PackedFloat64Array()     # every signal the gates read or put out
var _reg_last := PackedFloat64Array() # what each output register held when last put in its dictionary
var _reg_const := PackedByteArray()   # 1: the register never changes
var _const_slots: Dictionary = {}     # constant value -> its register
var _vk := PackedInt32Array()   # per entry: kind (KIND_BOOL, KIND_NUMBER, KIND_PID, KIND_PWM, KIND_DEAD)
var _vo := PackedInt32Array()   # operation
var _va := PackedInt32Array()   # input registers (PID: setpoint, measurement; PWM: enable, frequency, duty)
var _vb := PackedInt32Array()
var _vc := PackedInt32Array()
var _vr := PackedInt32Array()   # result register (PID, PWM: output)
var _vt := PackedInt32Array()   # is_true register (PWM: phase; -1 if none)
var _vv := PackedFloat64Array() # number gate value, timer seconds
var _vloop := PackedByteArray() # 1: in a loop or fed by one (runs every pass)
var _vstate: Array = []         # the gate's _state dictionary (latch, timer, PID, PWM)
var _vextra: Array = []         # PID: [low, high, kp, ki, kd]
var _vout: Array = []           # the gate's outputs dictionary
var _run_all := PackedInt32Array()   # entries run on the first pass, in order (folded and dead ones left out)
var _run_loop := PackedInt32Array()  # entries run on the later passes
var _write_back := PackedInt32Array() # live entries whose outputs go back to their dictionaries
## Every gate's outputs into its dictionary every tick, as before Build 77
## (tests set IW_GATE_EAGER=1 to compare the two).
static var EAGER_GATES := OS.get_environment("IW_GATE_EAGER") == "1"
var _write_now := PackedInt32Array()  # of those, the ones a part's link reads (every tick in the VM, Build 77)
var _snap_slot := PackedInt32Array()  # registers copied from a sensor's, seeker's or radar's outputs each tick
var _snap_dict: Array = []
var _snap_key: Array = []
var _ext_slot := PackedInt32Array()   # registers read through spawner.read_output each tick
var _ext_uid := PackedInt32Array()
var _ext_key: Array = []
var _ext_unlinked := PackedFloat64Array()
var _gate_slots: Dictionary = {}      # gate uid -> {output id -> register}


func _vm_clear() -> void:
	# Gates' outputs still waiting in the registers go to their dictionaries
	# first: the program built next starts from them (Build 77).
	if spawner != null and spawner.gate_outputs_stale:
		flush_gate_outputs()
	_reg = PackedFloat64Array()
	_reg_last = PackedFloat64Array()
	_reg_const = PackedByteArray()
	_const_slots = {}
	_vk = PackedInt32Array()
	_run_all = PackedInt32Array()
	_run_loop = PackedInt32Array()
	_write_back = PackedInt32Array()
	_snap_slot = PackedInt32Array()
	_snap_dict = []
	_snap_key = []
	_ext_slot = PackedInt32Array()
	_ext_uid = PackedInt32Array()
	_ext_key = []
	_ext_unlinked = PackedFloat64Array()
	_gate_slots = {}


## What each input of each gate reads, decided when the gates are sorted,
## the way _reader decides it: [port, source uid, output id, unlinked value,
## mode], mode 0 unlinked, 1 a gate's outputs, 2 another part's outputs
## dictionary that logic fills (sensors, detectors, seekers, radars),
## 3 through spawner.read_output.
func _bind_all() -> void:
	_bindings.clear()
	for entry in _compiled:
		var uid: int = entry[0]
		var record: Dictionary = spawner.record_of(uid)
		var links: Dictionary = record.get("links", {})
		var props: Dictionary = record.get("props", {})
		var type := str(record.get("type", ""))
		var ports: Array = []
		if type == "pid_controller":
			ports = [["setpoint", 0.0], ["measurement", 0.0]]
		elif type == "pwm_generator":
			ports = [["enable", 1.0], ["frequency", float(props.get("frequency", 2.0))],
					["duty", float(props.get("duty", 50.0)) / 100.0]]
		elif type == "number_gate":
			ports = [["a", 0.0], ["b", float(props.get("value", 0.0))], ["c", 0.0]]
		else:
			ports = [["a", 0.0], ["b", 0.0], ["c", 0.0]]
		var through_spawner := type == "pid_controller" or type == "pwm_generator"
		var bound: Array = []
		for port in ports:
			var unlinked: float = port[1]
			if not links.has(port[0]):
				bound.append([0, 0, "", unlinked])
				continue
			var link: Dictionary = links[port[0]]
			var source := int(link.get("uid", 0))
			var output := str(link.get("output", ""))
			var mode := 3
			if _owned.has(source) and not _dead_table.has(source):
				if _entry_of.has(source):
					mode = 1
				elif not through_spawner:
					mode = 2
			bound.append([mode, source, output, unlinked])
		_bindings.append(bound)


func _const_slot(value: float) -> int:
	if _const_slots.has(value):
		return _const_slots[value]
	var slot := _new_slot(value)
	_reg_const[slot] = 1
	_const_slots[value] = slot
	return slot


func _new_slot(value: float) -> int:
	_reg.append(value)
	_reg_last.append(value)
	_reg_const.append(0)
	return _reg.size() - 1


## Builds the registers and the program from _compiled and _bindings.
func _build_program() -> void:
	if spawner.gate_outputs_stale:
		flush_gate_outputs()
	_memory_to_dicts()
	_program_dirty = false
	_vm_clear()
	var count := _compiled.size()
	_vk.resize(count)
	_vo.resize(count)
	_va.resize(count)
	_vb.resize(count)
	_vc.resize(count)
	_vr.resize(count)
	_vt.resize(count)
	_vv.resize(count)
	_vloop.resize(count)
	_vstate = []
	_vextra = []
	_vout = []
	_vstate.resize(count)
	_vextra.resize(count)
	_vout.resize(count)
	_const_slot(0.0)
	# Every gate's outputs get registers first, holding what they hold now.
	for i in count:
		var entry: Array = _compiled[i]
		var uid: int = entry[0]
		var record: Dictionary = spawner.record_of(uid)
		var type := str(record.get("type", ""))
		var dead := record.is_empty() or int(entry[1]) == KIND_DEAD
		var out: Dictionary = _owned.get(uid, {})
		_vout[i] = out
		_vstate[i] = _state.get(uid, {})
		_vloop[i] = 1 if bool(entry[entry.size() - 1]) else 0
		var slots := {}
		var names: Array = []
		if type == "boolean_gate":
			_vk[i] = KIND_BOOL
			names = ["result"]
		elif type == "number_gate":
			_vk[i] = KIND_NUMBER
			names = ["result", "is_true"]
		elif type == "pid_controller":
			_vk[i] = KIND_PID
			names = ["output"]
		elif type == "pwm_generator":
			_vk[i] = KIND_PWM
			names = ["output", "phase"]
		else:
			dead = true
		if dead:
			_vk[i] = KIND_DEAD
		for name in names:
			var slot := _new_slot(float(out.get(name, 0.0)))
			if dead:
				_reg_const[slot] = 1
			slots[name] = slot
		_gate_slots[uid] = slots
		_vr[i] = slots.get(names[0], 0) if not names.is_empty() else 0
		_vt[i] = slots.get(names[1], -1) if names.size() > 1 else -1
		_vo[i] = int(entry[2]) if _vk[i] == KIND_BOOL or _vk[i] == KIND_NUMBER else 0
		_vv[i] = float(entry[6]) if _vk[i] == KIND_BOOL or _vk[i] == KIND_NUMBER else 0.0
		if _vk[i] == KIND_PID:
			var props: Dictionary = record.get("props", {})
			var low := float(props.get("output_min", -1.0))
			var high := float(props.get("output_max", 1.0))
			if high < low:
				var swap := low
				low = high
				high = swap
			_vextra[i] = [low, high, float(props.get("kp", 1.0)), float(props.get("ki", 0.0)), float(props.get("kd", 0.0))]
	# Then the inputs, one register per thing read.
	var snap_of := {}
	var ext_of := {}
	for i in count:
		var bound: Array = _bindings[i] if i < _bindings.size() else []
		var slots: Array = [0, 0, 0]
		for p in bound.size():
			var item: Array = bound[p]
			var mode: int = item[0]
			var slot := 0
			if mode == 0:
				slot = _const_slot(item[3])
			elif mode == 1:
				var outs: Dictionary = _gate_slots.get(int(item[1]), {})
				# A gate output that doesn't exist reads zero, as dict.get(id, 0.0) did.
				slot = outs[item[2]] if outs.has(item[2]) else _const_slot(0.0)
			elif mode == 2:
				var key := "%d/%s" % [int(item[1]), str(item[2])]
				if not snap_of.has(key):
					var dict: Dictionary = _owned.get(int(item[1]), {})
					var new_slot := _new_slot(float(dict.get(item[2], 0.0)))
					_snap_slot.append(new_slot)
					_snap_dict.append(dict)
					_snap_key.append(item[2])
					snap_of[key] = new_slot
				slot = snap_of[key]
			else:
				var key := "%d/%s/%s" % [int(item[1]), str(item[2]), var_to_str(float(item[3]))]
				if not ext_of.has(key):
					var new_slot := _new_slot(0.0)
					_ext_slot.append(new_slot)
					_ext_uid.append(int(item[1]))
					_ext_key.append(item[2])
					_ext_unlinked.append(float(item[3]))
					ext_of[key] = new_slot
				slot = ext_of[key]
			slots[p] = slot
		_va[i] = slots[0]
		_vb[i] = slots[1]
		_vc[i] = slots[2]
	# Fold the gates fed only by constants, in order, so a chain of them folds.
	for i in count:
		var kind := _vk[i]
		if kind == KIND_DEAD:
			continue
		_write_back.append(i)
		if _vloop[i] == 1 or not _foldable(i):
			_run_all.append(i)
			if _vloop[i] == 1:
				_run_loop.append(i)
			continue
		_vm_pass(PackedInt32Array([i]), 0, true, 0.0, false)
		_reg_const[_vr[i]] = 1
		if _vt[i] >= 0:
			_reg_const[_vt[i]] = 1
	_load_vm()


## The native gates: the same program in a GateVM (Build 70), or none when
## the native kernel is off or not there.
func _load_vm() -> void:
	if spawner.gate_outputs_stale:
		flush_gate_outputs()
	_vm = null
	_vm_owns = false
	_vm_last = false
	if not Native.active():
		return
	var pid := PackedFloat64Array()
	for i in _vk.size():
		var extra: Variant = _vextra[i]
		for k in 5:
			pid.append(float(extra[k]) if extra is Array and (extra as Array).size() == 5 else 0.0)
	_vm = Native.make("GateVM")
	if _vm == null:
		return
	_vm.load(_vk, _vo, _va, _vb, _vc, _vr, _vt, _vloop, _vv, pid, _run_all, _run_loop, GATE_PASSES)
	# What spawner.read_output would look at for each outside input, by the
	# kind of part it reads (Build 74: the VM reads them itself, in step).
	var kinds := PackedInt32Array()
	var consts := PackedFloat64Array()
	for n in _ext_uid.size():
		var record: Dictionary = spawner._records.get(_ext_uid[n], {})
		var type := str(record.get("type", ""))
		var kind := 0
		if type == "input_block":
			kind = 1
		elif type == "mouse_click":
			kind = 2
		elif type == "gamepad_input":
			kind = 3
		elif PartLibrary.is_seat(type):
			kind = 4
		var value := 0.0
		if type == "number_gate":
			var props: Dictionary = record.get("props", {})
			if str(props.get("operation", "")) == "Constant":
				kind |= 16
				value = float(props.get("value", 0.0))
		kinds.append(kind)
		consts.append(value)
	_vm.set_io(_snap_dict, _snap_key, _snap_slot, PackedInt64Array(Array(_ext_uid)), _ext_key, _ext_unlinked, _ext_slot,
			kinds, consts, _write_back, _vout)
	_vm_last = false
	# Build 77: only the gates a part's link reads from put their outputs in
	# their dictionaries every tick; the rest are put there when something
	# asks (spawner.outputs_of, read_output: flush_gate_outputs), as they
	# would read then.
	var in_vm := {}
	for i in _vk.size():
		in_vm[int(_compiled[i][0])] = true
	var linked := {}
	for key in spawner._records:
		if in_vm.has(int(key)):
			continue   # a gate's own inputs are read from the registers
		var links: Dictionary = (spawner._records[key] as Dictionary).get("links", {})
		for link in links.values():
			if link is Dictionary:
				linked[int((link as Dictionary).get("uid", 0))] = true
	_write_now = PackedInt32Array()
	spawner.gate_waiting = {}
	for n in _write_back.size():
		var i := _write_back[n]
		if linked.has(int(_compiled[i][0])):
			_write_now.append(i)
		else:
			spawner.gate_waiting[int(_compiled[i][0])] = true
	_vm.set_write_now(_write_now)
	spawner.gate_flush = flush_gate_outputs


## Puts every gate's outputs that changed since last time in its dictionary
## (the native gates put only the linked ones there each tick, Build 77).
func flush_gate_outputs() -> void:
	spawner.gate_outputs_stale = false
	if _vm != null and _vm_last:
		_vm.flush_outputs()


## The gates' memories from the VM back into their _state dictionaries
## (the VM keeps them while it runs), so they can be read or changed there.
func _memory_to_dicts() -> void:
	if _vm == null or not _vm_owns:
		return
	_join_gates()
	_vm_owns = false
	var memory: PackedFloat64Array = _vm.get_memory()
	for i in _vk.size():
		var state: Variant = _vstate[i]
		if not (state is Dictionary) or (state as Dictionary).is_empty():
			continue
		var base := i * 6
		state["latched"] = memory[base] != 0.0
		state["was_on"] = memory[base + 1] != 0.0
		state["primed"] = memory[base + 2] != 0.0
		state["timer"] = memory[base + 3]
		state["last"] = memory[base + 4]
		state["integral"] = memory[base + 5]


## The gates' memories from their _state dictionaries into the VM.
func _memory_to_vm() -> void:
	var memory := PackedFloat64Array()
	memory.resize(_vk.size() * 6)
	for i in _vk.size():
		var state: Variant = _vstate[i]
		if not (state is Dictionary) or (state as Dictionary).is_empty():
			continue
		var base := i * 6
		memory[base] = 1.0 if bool(state.get("latched", false)) else 0.0
		memory[base + 1] = 1.0 if bool(state.get("was_on", false)) else 0.0
		memory[base + 2] = 1.0 if bool(state.get("primed", false)) else 0.0
		memory[base + 3] = float(state.get("timer", 0.0))
		memory[base + 4] = float(state.get("last", 0.0))
		memory[base + 5] = float(state.get("integral", 0.0))
	_vm.set_memory(memory)
	_vm_owns = true


## One tick of the native gates on the registers.
func _native_passes(delta: float) -> void:
	_reg = _vm.run(_reg, delta)


## A gate with no memory (not a latch, timer, PID or PWM) whose inputs never change.
func _foldable(i: int) -> bool:
	var kind := _vk[i]
	var op := _vo[i]
	if kind == KIND_BOOL:
		if op == 6 or op == 7:
			return false
		return _reg_const[_va[i]] == 1 and (_reg_const[_vb[i]] == 1 or op == 2)
	if kind == KIND_NUMBER:
		if op == 0:
			return true
		if _reg_const[_va[i]] == 0:
			return false
		if op != 5 and _reg_const[_vb[i]] == 0:
			return false
		if (op == 8 or op == 10 or op == 11 or op == 13) and _reg_const[_vc[i]] == 0:
			return false
		return true
	return false


func _run_gates_fast(delta: float) -> void:
	_join_gates()
	if _program_dirty or (_vm != null) != Native.active():
		_build_program()
	if _vm != null and not own_thread:
		# The whole tick in the VM (Build 74): inputs, passes and outputs.
		if not _vm_owns:
			_memory_to_vm()
		if not _vm_last:
			_vm.set_reg_last(_reg_last)
			_vm_last = true
		_reg = _vm.step(_reg, delta, int(spawner.occupied_seat), spawner._records, spawner._dead, spawner._inputs,
				spawner._mice, spawner._pads, spawner._outputs)
		if _write_now.size() != _write_back.size():
			spawner.gate_outputs_stale = true
			if Native.cross_check or cross_check or reference_gates or EAGER_GATES:
				flush_gate_outputs()
		return
	_fill_gate_inputs()
	if _vm != null and not _vm_owns:
		_memory_to_vm()
	if own_thread:
		# The sums go to another core while the rest of the tick goes on;
		# _join_gates puts their answers out at the start of the next tick.
		var passes: Callable = _native_passes if _vm != null else _gate_passes
		_gate_task = WorkerThreadPool.add_task(passes.bind(delta), true, "logic gates")
		return
	if _vm != null:
		_native_passes(delta)
	else:
		_gate_passes(delta)
	_write_gate_outputs()


## What the gates read from outside, as it stands this tick, into registers.
func _fill_gate_inputs() -> void:
	for n in _snap_slot.size():
		_reg[_snap_slot[n]] = (_snap_dict[n] as Dictionary).get(_snap_key[n], 0.0)
	for n in _ext_slot.size():
		_reg[_ext_slot[n]] = spawner.read_output(_ext_uid[n], _ext_key[n], _ext_unlinked[n])


## The same passes as _run_gates_reference, on the registers alone: no
## nodes, no outputs dictionaries, so it can run on another core.
func _gate_passes(delta: float) -> void:
	_vm_pass(_run_all, 0, false, delta, false)
	if not _run_loop.is_empty():
		for pass_index in range(1, GATE_PASSES):
			var last_pass := pass_index == GATE_PASSES - 1
			var changed := _vm_pass(_run_loop, pass_index, last_pass, delta, not last_pass)
			if not last_pass and not changed:
				_vm_pass(_run_loop, GATE_PASSES - 1, true, delta, false)
				break


## With the gates on their own thread: waits for the last tick's sums if
## they are still running and puts their answers out. Everything that
## changes the gates (a part destroyed or added, a teleport, a new build)
## calls this first, so the other core is never working on what changes.
func _join_gates() -> void:
	if _gate_task < 0:
		return
	WorkerThreadPool.wait_for_task_completion(_gate_task)
	_gate_task = -1
	_write_gate_outputs()


func _exit_tree() -> void:
	_join_gates()


## Outputs back to their dictionaries, where they changed.
func _write_gate_outputs() -> void:
	spawner.gate_outputs_stale = false
	if _vm_last:
		_reg_last = _vm.get_reg_last()
		_vm_last = false
	for n in _write_back.size():
		var i := _write_back[n]
		var r := _vr[i]
		var t := _vt[i]
		if _reg[r] != _reg_last[r] or (t >= 0 and _reg[t] != _reg_last[t]):
			var out: Dictionary = _vout[i]
			var kind := _vk[i]
			if kind == KIND_BOOL or kind == KIND_NUMBER:
				out["result"] = _reg[r]
				if t >= 0:
					out["is_true"] = _reg[t]
			elif kind == KIND_PWM:
				out["output"] = _reg[r]
				out["phase"] = _reg[t]
			else:
				out["output"] = _reg[r]
			_reg_last[r] = _reg[r]
			if t >= 0:
				_reg_last[t] = _reg[t]


## One pass over `entries`. On the first pass (pass_index 0) a gate that
## isn't in a loop runs as its last pass; on later passes `last_pass` says.
## With `check`, returns whether any result changed.
func _vm_pass(entries: PackedInt32Array, pass_index: int, last_pass: bool, delta: float, check: bool) -> bool:
	# Taken out of the member while it is written, so the writes don't copy it.
	var reg := _reg
	_reg = PackedFloat64Array()
	var changed := false
	var first := pass_index == 0
	for n in entries.size():
		var i := entries[n]
		var kind := _vk[i]
		var r := _vr[i]
		var before := reg[r]
		var lp := last_pass
		if first:
			lp = _vloop[i] == 0
		if kind == KIND_NUMBER:
			var operation := _vo[i]
			var a := reg[_va[i]]
			var b := reg[_vb[i]]
			var result := 0.0
			var is_true := false
			if operation == 3:
				result = a * b
			elif operation == 1:
				result = a + b
			elif operation == 2:
				result = a - b
			elif operation == 6:
				result = minf(a, b)
			elif operation == 7:
				result = maxf(a, b)
			elif operation == 9:
				is_true = a > b
				result = 1.0 if is_true else 0.0
			elif operation == 0:
				result = _vv[i]
			elif operation == 4:
				result = a / b if absf(b) > 1e-9 else 0.0
			elif operation == 5:
				result = absf(a)
			elif operation == 10:
				result = b if a != 0.0 else reg[_vc[i]]
			elif operation == 8 or operation == 11 or operation == 13:
				var c := reg[_vc[i]]
				if operation == 8:
					result = clampf(a, minf(b, c), maxf(b, c))
				elif operation == 11:
					result = (a - b) / (c - b) if absf(c - b) > 1e-9 else 0.0
				else:
					is_true = a >= minf(b, c) and a <= maxf(b, c)
					result = 1.0 if is_true else 0.0
			elif operation == 12:
				result = fposmod(a, b) if absf(b) > 1e-9 else 0.0
			if not is_finite(result):
				result = 0.0
			if operation != 9 and operation != 13:
				is_true = result != 0.0
			reg[r] = result
			reg[_vt[i]] = 1.0 if is_true else 0.0
		elif kind == KIND_BOOL:
			var operation := _vo[i]
			var on_a := reg[_va[i]] != 0.0
			var on_b := reg[_vb[i]] != 0.0
			var on := false
			if operation == 0:
				on = on_a and on_b
			elif operation == 1:
				on = on_a or on_b
			elif operation == 2:
				on = not on_a
			elif operation == 3:
				on = on_a != on_b
			elif operation == 4:
				on = not (on_a and on_b)
			elif operation == 5:
				on = not (on_a or on_b)
			elif operation == 6:
				# Latch: A switches it on, B switches it off.
				var state: Dictionary = _vstate[i]
				if lp:
					if on_b:
						state["latched"] = false
					elif on_a:
						state["latched"] = true
				on = state["latched"]
			elif operation == 7:
				# Timer: when A switches on, the result stays on for the timer length.
				var state: Dictionary = _vstate[i]
				if lp:
					if on_a and not state["was_on"]:
						state["timer"] = _vv[i]
					elif state["timer"] > 0.0:
						state["timer"] = maxf(float(state["timer"]) - delta, 0.0)
					state["was_on"] = on_a
				on = float(state["timer"]) > 0.0 or (on_a and not state["was_on"])
			reg[r] = 1.0 if on else 0.0
		elif kind == KIND_PWM:
			var state: Dictionary = _vstate[i]
			var enabled := reg[_va[i]] != 0.0
			var frequency := clampf(reg[_vb[i]], 0.0, 120.0)
			var duty := clampf(reg[_vc[i]], 0.0, 1.0)
			if not bool(state["primed"]):
				state["primed"] = true
				state["last"] = 0.0
			if pass_index == 0:
				state["last"] = fposmod(float(state["last"]) + frequency * delta, 1.0) if enabled else 0.0
			var phase: float = state["last"]
			var pwm_on := enabled and duty > 0.0 and (duty >= 1.0 or phase < duty)
			reg[r] = 1.0 if pwm_on else 0.0
			reg[_vt[i]] = phase
		elif kind == KIND_PID:
			if not lp:
				continue   # it integrates over time, so it runs once a tick
			var state: Dictionary = _vstate[i]
			var extra: Array = _vextra[i]
			var setpoint := reg[_va[i]]
			var measured := reg[_vb[i]]
			var low: float = extra[0]
			var high: float = extra[1]
			var kp: float = extra[2]
			var ki: float = extra[3]
			var kd: float = extra[4]
			var error := setpoint - measured
			var rate := 0.0
			if state["primed"]:
				rate = -(measured - float(state["last"])) / maxf(delta, 1e-6)
			state["last"] = measured
			state["primed"] = true
			var integral := float(state["integral"]) + error * delta
			var output := kp * error + ki * integral + kd * rate
			if (output > high and error > 0.0) or (output < low and error < 0.0):
				integral = float(state["integral"])
				output = kp * error + ki * integral + kd * rate
			state["integral"] = integral
			reg[r] = clampf(output, low, high) if is_finite(output) else 0.0
		if check and reg[r] != before:
			changed = true
	_reg = reg
	return changed
