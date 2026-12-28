extends Node3D
## Town traffic (Build 58): cars on the town streets that drive by the
## rules, built of the game's parts like the highway cars.
##
## The streets. Round you, every paved street within GRAPH_RADIUS (towns.gd's
## street_runs_near) is read into a network: junctions where three or more
## streets meet, and the stretches of street between them. It is read on a
## worker thread, again whenever you have moved REBUILD m from where it was
## read, and not at all while you are high in the air. Streets that only
## lead to a dead end are left out of the cars' routes.
##
## Junctions. Where two bigger streets cross (two or more of them unclassified
## or bigger), traffic lights: the two directions take turns, GREEN s of
## green, YELLOW of yellow and ALL_RED with every light red. Where only small
## streets meet, stop signs: an all-way stop at a crossroads, or a stop for
## the side street at a T; where a small street meets a bigger one, the small
## one stops. Each stop and each light has a white stop line on the road.
##
## The cars. Up to MAX_CARS at a time, the same five kinds as the highway's
## (traffic_cars.gd), in the right-hand lane at the street's speed (25 mph on
## a residential street, up to 50 on the biggest), slowing for corners. At
## each junction a car picks its way on (straight on most often), signals
## its turn, and follows a curve round the corner into the next street's
## lane. It stops at red and, if it can, at yellow; at a stop sign it stops
## at the line, waits its turn (the first to stop goes first) and goes when
## the junction is clear and nothing on the main road is close; turning left
## it waits for oncoming traffic; it won't enter a junction it can't get out
## of. It keeps its distance behind the car ahead and stops for anything in
## its lane: you, your builds.
##
## Near you (within REAL_NEAR, up to as many as the highway may have real:
## traffic.gd's max_real, set by the quality preset) cars are real builds,
## driven by town_driver.gd: they crash and break like your builds, and a
## wreck stays until you are WRECK_FAR away. Further off they are stand-ins
## drawn from the same parts, moved along their lane.
##
## Sirens. A police car chasing someone has its siren on (a wail and flashing
## red and blue lights). A town car it comes within PULL_OVER m of signals,
## pulls over to the kerb and stops until it has gone by.
##
## Car lights. Every traffic car, the highway's too, has headlights, tail
## lights that brighten when it brakes, and turn signals (car_lights.gd); at
## night the nearest BEAMS cars' headlights also light the road.
##
## The old stand-in cars on the main town roads (traffic.gd's town cars)
## are not used any more: traffic.gd is handed an empty road list for them
## (its highways, planes and the roads races and cargo runs use are as they
## were). traffic.gd, traffic_cars.gd and traffic_driver.gd are unchanged.

const Origin = preload("res://scripts/origin.gd")
const Units = preload("res://scripts/units.gd")
const Roads = preload("res://scripts/roads.gd")
const Traffic = preload("res://scripts/traffic.gd")
const TrafficCars = preload("res://scripts/traffic_cars.gd")
const TownDriver = preload("res://scripts/town_driver.gd")
const CarLights = preload("res://scripts/car_lights.gd")
const Native = preload("res://scripts/native.gd")
const Sound = preload("res://scripts/sound.gd")
const Profiler = preload("res://scripts/profiler.gd")
const Quality = preload("res://scripts/quality.gd")
const Highways = preload("res://scripts/highways.gd")

const GRAPH_RADIUS := 1100.0
const REBUILD := 450.0          # m from the network's middle before it is read again
const HIGH_UP := 400.0          # m over the ground: no new network up here
const SNAP := 2.0               # m: street points this close are one point
const MAX_CARS := 16
const SPAWN_NEAR := 130.0
const SPAWN_FAR := 600.0
const DROP := 950.0
const REAL_NEAR := 160.0
const REAL_FAR := 230.0
const WRECK_FAR := 500.0
const MAX_WRECKS := 6
const THINK := 0.1
const GREEN := 14.0
const YELLOW := 3.5
const ALL_RED := 1.5
const PULL_OVER := 110.0        # m: a siren this near and the cars pull over
const BEAMS := 6                # cars whose headlights light the road at night
const WIDTHS := [11.0, 9.0, 8.0, 7.0, 6.0, 6.0]
const SPEEDS := [22.0, 22.0, 18.0, 15.5, 13.5, 11.2]   # m/s by street kind
const A_LAT := 2.6              # m/s²: how hard a driver takes a corner
const BRAKE := 2.8              # m/s²: ordinary braking for a corner or a stop
const LORRY_SHARE := 0.0
const EDGE_DROP := 1.8          # m: ground this far below a street beside it is a bank's edge

static var enabled := true      # Settings could switch it; tests do

var terrain: Node = null        # terrain.gd (towns.gd for the streets)
var player: Node3D = null
var traffic: Node = null        # traffic.gd: its car kit, its real-car limit, its highway cars' lights
var sites: Node = null          # ground_targets.gd: the police cars
var wanted: Node = null         # wanted.gd: ramming cars is a crime
var daylight: Node = null       # daylight.gd: night for the headlights

var segs: Array = []            # {"pts", "along", "kind", "a", "b", "length", "core"}
var juncs: Array = []           # {"at", "ends" [[seg, at_start]], "control", "stops", "phase", "offset", "setback", ...}
var cars: Array = []
var stats := {"graphs": 0, "graph_ms": 0.0, "lights": 0, "stops": 0, "spawned": 0, "real": 0, "wrecks": 0,
		"red_runs": 0, "pulled_over": 0}
var log_events := false
var clock := 0.0
var max_real_override := -1     # tests: a limit of real cars of its own

var _centre := Vector2(INF, INF)
var _task := -1
var _built: Dictionary = {}
var _random := RandomNumberGenerator.new()
var _kit: RefCounted = null
var _old_roads: RefCounted = null
var _check := 0.0
var _think_timer := 0.0
var _spawn_timer := 0.0
var _swap_timer := 0.0
var _light_timer := 0.0
var _lamp_kernel: Object = null   # native.gd's WorldKernel, for the lamps and the cars (Build 75)
var _tc_call := ""              # the cross-check: the first call _move made into this script
var _tc_placed: Variant = null    # the cross-check: what _place_rail set, before any such call
var _police_timer := 0.0
var _sirens: Array = []         # [map Vector3, velocity] of police cars with their sirens on
var _wrecks: Array = []
var _last_offset := Vector3.ZERO
var _next_id := 0
var _signals: Node3D = null
var _lamps: MultiMesh = null
var _lamp_slots: Array = []     # per junction: [first lamp, [approach keys in head order]]
var _shown_states: Dictionary = {}
var _hit_timer := 0.0
var _highway_cells: Dictionary = {}   # Vector2i 16 m cell -> true where a highway is


func setup() -> void:
	Native.seed_rng(_random, "town_traffic.gd")
	position = Origin.to_world(Vector3.ZERO)
	_last_offset = Origin.offset
	_mark_highways()
	if traffic != null:
		_kit = traffic.get("_kit")
		# The old town stand-ins: traffic.gd drives them on its road list's
		# town roads. An empty list, and it has none to drive.
		_old_roads = traffic.get("roads")
		if enabled:
			traffic.set("roads", Roads.new())


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


func _physics_process(delta: float) -> void:
	var started := Profiler.start()
	_tick(delta)
	Profiler.add("town traffic", started)


func _tick(delta: float) -> void:
	if terrain == null or player == null:
		return
	var shifted := Origin.offset != _last_offset
	_last_offset = Origin.offset
	if not enabled or not Traffic.enabled:
		if not cars.is_empty() or not segs.is_empty():
			clear()
		return
	clock += delta
	_check -= delta
	if _check <= 0.0:
		_check = 1.0
		_maybe_rebuild()
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		_take_graph(_built)
	_police_timer -= delta
	if _police_timer <= 0.0:
		_police_timer = 0.5
		_find_sirens()
	if segs.is_empty():
		_lights_tick(delta)
		return
	_spawn_timer -= delta
	if _spawn_timer <= 0.0:
		_spawn_timer = 0.7
		_top_up()
	_think_timer -= delta
	if _think_timer <= 0.0:
		_think_timer = THINK
		for car in cars:
			_think(car)
	_update_signals()
	var here := player.global_position
	var tick := Engine.get_physics_frames()
	if Native.active() and not Native.cross_check:
		# The same loop in C++ (native.gd): it calls back here as the GDScript does.
		if _lamp_kernel == null:
			_lamp_kernel = Native.make("WorldKernel")
		_lamp_kernel.run_town(cars, segs, delta, shifted, here, tick, self)
	else:
		var checking := Native.cross_check and Native.loaded()
		if checking and _lamp_kernel == null:
			_lamp_kernel = Native.make("WorldKernel")
		for index in range(cars.size() - 1, -1, -1):
			var car: Dictionary = cars[index]
			var copy: Dictionary = {}
			var native_says: Array = []
			if checking and not car.has("driver"):
				copy = car.duplicate()
				native_says = _lamp_kernel.check_town_car(copy, segs, delta, shifted, here, tick + index)
				_tc_call = ""
				_tc_placed = null
			var kept := _move(car, delta, shifted, here, tick + index)
			if not native_says.is_empty():
				_cross_check_town(native_says, copy, car, kept)
			if not kept:
				_car_gone(index)
	_swap_timer -= delta
	if _swap_timer <= 0.0:
		_swap_timer = 0.25
		_swap()
	_hit_timer -= delta
	if _hit_timer <= 0.0 and wanted != null:
		_hit_timer = 0.1
		_check_hits()
	_lights_tick(delta)


## A car that has gone: dropped (and noted, for a real one, with log_events).
func _car_gone(index: int) -> void:
	var car: Dictionary = cars[index]
	if log_events and car.has("driver"):
		print("town: t %.1f real car %d gone (s %.1f of %.1f)" % [clock, int(car["id"]), float(car["s"]),
				float((car["along"] as PackedFloat32Array)[(car["along"] as PackedFloat32Array).size() - 1])])
	_drop(index)


## The cross-check of one town rail car (Build 75): the native kernel's
## _move on a copy of it against the GDScript's on the car itself.
func _cross_check_town(native_says: Array, copy: Dictionary, car: Dictionary, kept: bool) -> void:
	Native.cross_town += 1
	var mine := [kept, _tc_call, _tc_placed]
	var same: bool = native_says[0] == mine[0] and native_says[1] == mine[1]
	if same and _tc_call == "":
		same = native_says[2] == mine[2]
		for key in ["speed", "s", "lateral", "owed"]:
			if car.get(key) != copy.get(key):
				same = false
	if not same:
		Native.note_difference("town car %s: native %s, GDScript %s" % [str(car.get("id")), str(native_says), str(mine)])


func clear() -> void:
	for index in range(cars.size() - 1, -1, -1):
		_drop(index)
	for item in _wrecks:
		_despawn((item as Dictionary)["spawner"])
	_wrecks.clear()
	segs.clear()
	juncs.clear()
	_centre = Vector2(INF, INF)
	if _signals != null:
		_signals.queue_free()
		_signals = null
	_lamps = null
	_lamp_slots.clear()
	_shown_states.clear()


## Switches town traffic on or off; off gives traffic.gd its old town cars back.
func set_enabled(on: bool) -> void:
	enabled = on
	if traffic != null and _old_roads != null:
		traffic.set("roads", Roads.new() if on else _old_roads)
	if not on:
		clear()


# --- The street network ------------------------------------------------------------

func _maybe_rebuild() -> void:
	if _task >= 0:
		return
	var here := Origin.to_map(player.global_position)
	var spot := Vector2(here.x, here.z)
	if spot.distance_to(_centre) < REBUILD:
		return
	if here.y - terrain.height_at(here.x, here.z) > HIGH_UP:
		return
	var runs: Array = terrain.towns.street_runs_near(spot, GRAPH_RADIUS)
	_built = {}
	_task = WorkerThreadPool.add_task(_build.bind(runs, spot))
	if Native.repeatable:
		# Tests that compare two runs (IW_SEED): the streets are ready on
		# the same tick every run, not whenever the other core finishes.
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		_take_graph(_built)
	_centre = spot


## The highways' own carriageways are highway traffic's (traffic.gd): town
## streets that run along them are left out, cut where they meet.
func _mark_highways() -> void:
	var highways: Variant = terrain.get("highways") if terrain != null else null
	if highways == null:
		return
	for item in highways.roads:
		var road: Dictionary = item
		var half := float(road.get("half", 12.0)) + 3.0
		var length := Highways.length_of(road)
		var d := 0.0
		while d <= length:
			var picked: Array = Highways.sample(road, d)
			var at: Vector3 = picked[0]
			var right: Vector3 = picked[2]
			var across := -half
			while across <= half:
				var spot := at + right * across
				_highway_cells[Vector2i(floori(spot.x / 16.0), floori(spot.z / 16.0))] = true
				across += 8.0
			d += 8.0


## Reads the streets into junctions and the stretches between them (on a
## worker thread: it touches nothing but its arguments and `_built`).
func _build(runs: Array, centre: Vector2) -> void:
	var started := Time.get_ticks_usec()
	var index_of: Dictionary = {}
	var points := PackedVector3Array()
	var links: Array = []          # per point: Dictionary neighbour -> kind
	for item in runs:
		var line: PackedVector3Array = item[0]
		var kind: int = item[1]
		var last := -1
		for point in line:
			if Vector2(point.x, point.z).distance_to(centre) > GRAPH_RADIUS + 100.0 \
					or _highway_cells.has(Vector2i(floori(point.x / 16.0), floori(point.z / 16.0))):
				last = -1
				continue
			var key := Vector2i(roundi(point.x / SNAP), roundi(point.z / SNAP))
			var node: int = index_of.get(key, -1)
			if node < 0:
				node = points.size()
				index_of[key] = node
				points.append(point)
				links.append({})
			if last >= 0 and last != node:
				var there: Dictionary = links[last]
				there[node] = mini(int(there.get(node, kind)), kind)
				var back: Dictionary = links[node]
				back[last] = mini(int(back.get(last, kind)), kind)
			last = node
	var junction_of: Dictionary = {}   # point -> junction index
	var out_juncs: Array = []
	for node in points.size():
		if (links[node] as Dictionary).size() != 2:
			junction_of[node] = out_juncs.size()
			out_juncs.append({"at": points[node], "ends": [], "point": node})
	var out_segs: Array = []
	var used: Dictionary = {}
	for start_node in junction_of:
		for first in (links[start_node] as Dictionary):
			var edge := Vector2i(mini(start_node, first), maxi(start_node, first))
			if used.has(edge):
				continue
			var chain := PackedVector3Array([points[start_node]])
			var kind: int = (links[start_node] as Dictionary)[first]
			var previous: int = start_node
			var current: int = first
			used[edge] = true
			var guard := 0
			while not junction_of.has(current) and guard < 20000:
				guard += 1
				chain.append(points[current])
				var next := -1
				for other in (links[current] as Dictionary):
					if other != previous:
						next = other
				if next < 0:
					break
				used[Vector2i(mini(current, next), maxi(current, next))] = true
				kind = mini(kind, int((links[current] as Dictionary)[next]))
				previous = current
				current = next
			if not junction_of.has(current):
				continue
			chain.append(points[current])
			var a: int = junction_of[start_node]
			var b: int = junction_of[current]
			if a == b:
				continue   # a loop back to the same junction: left out
			var along := PackedFloat32Array()
			along.resize(chain.size())
			var total := 0.0
			for k in chain.size():
				if k > 0:
					total += chain[k].distance_to(chain[k - 1])
				along[k] = total
			if total < 1.0:
				continue
			var seg_index := out_segs.size()
			out_segs.append({"pts": chain, "along": along, "kind": kind, "a": a, "b": b, "length": total, "core": true})
			(out_juncs[a]["ends"] as Array).append([seg_index, true])
			(out_juncs[b]["ends"] as Array).append([seg_index, false])
	_prune(out_segs, out_juncs)
	_built = {"segs": out_segs, "juncs": out_juncs, "centre": centre, "ms": (Time.get_ticks_usec() - started) / 1000.0}


## Dead ends: their streets, and any street left leading only to one, are
## not on the routes.
static func _prune(out_segs: Array, out_juncs: Array) -> void:
	var count := PackedInt32Array()
	count.resize(out_juncs.size())
	for item in out_segs:
		var seg: Dictionary = item
		if bool(seg["core"]):
			count[int(seg["a"])] += 1
			count[int(seg["b"])] += 1
	var changed := true
	while changed:
		changed = false
		for item in out_segs:
			var seg: Dictionary = item
			if not bool(seg["core"]):
				continue
			if count[int(seg["a"])] <= 1 or count[int(seg["b"])] <= 1:
				seg["core"] = false
				count[int(seg["a"])] -= 1
				count[int(seg["b"])] -= 1
				changed = true


## Streets the cars keep off: bridges, and streets (or junctions) along the
## top of a bank, where the ground beside the street falls away more than
## EDGE_DROP m (a car cutting a corner there would go over the edge).
func _leave_out_edges() -> void:
	var left_out := 0
	for item in segs:
		var seg: Dictionary = item
		if not bool(seg["core"]):
			continue
		var pts: PackedVector3Array = seg["pts"]
		var along: PackedFloat32Array = seg["along"]
		var length: float = seg["length"]
		var reach := float(WIDTHS[clampi(int(seg["kind"]), 0, 5)]) * 0.5 + 2.5
		var d := 0.0
		while d <= length:
			var picked: Array = _sample(pts, along, d)
			var at: Vector3 = picked[0]
			var right := Vector3(-(picked[1] as Vector3).z, 0.0, (picked[1] as Vector3).x)
			for side in [-1.0, 1.0]:
				var spot := at + right * (reach * float(side))
				if at.y - float(terrain.height_at(spot.x, spot.z)) > EDGE_DROP:
					seg["core"] = false
					break
			if not bool(seg["core"]):
				break
			d += 4.0
		if not bool(seg["core"]):
			left_out += 1
	for item in juncs:
		var junc: Dictionary = item
		if (junc["ends"] as Array).size() < 3:
			continue
		var at: Vector3 = junc["at"]
		var reach := 9.0
		var edge := false
		for k in 8:
			var angle := TAU * float(k) / 8.0
			if at.y - float(terrain.height_at(at.x + cos(angle) * reach, at.z + sin(angle) * reach)) > EDGE_DROP:
				edge = true
				break
		if edge:
			for end in junc["ends"]:
				var seg: Dictionary = segs[int(end[0])]
				if bool(seg["core"]):
					seg["core"] = false
					left_out += 1
	_prune(segs, juncs)
	stats["edges_left_out"] = left_out


## The worker's network becomes the one the cars use; each junction gets its
## lights or signs; the cars already about are found on it again.
func _take_graph(built: Dictionary) -> void:
	if built.is_empty():
		return
	segs = built["segs"]
	juncs = built["juncs"]
	stats["graphs"] = int(stats["graphs"]) + 1
	stats["graph_ms"] = maxf(float(stats["graph_ms"]), float(built["ms"]))
	_leave_out_edges()
	for j in juncs.size():
		_plan_junction(j)
	_make_signals()
	for index in range(cars.size() - 1, -1, -1):
		var car: Dictionary = cars[index]
		if not _relocate(car):
			if car.has("driver"):
				car["lost"] = true   # a real car finishes the path it has, then goes once you're away
			else:
				_drop(index)


static func lane_of(kind: int) -> float:
	return clampf(float(WIDTHS[clampi(kind, 0, 5)]) * 0.25, 1.4, 2.6)


## Which way traffic arrives at junction `j` along its end `end` [seg, at_start]:
## the heading (map, flat), and the stop line's place on the street's middle.
func _arrival(j: int, end: Array) -> Array:
	var seg: Dictionary = segs[int(end[0])]
	var pts: PackedVector3Array = seg["pts"]
	var at_start: bool = end[1]
	var setback: float = juncs[j].get("setback", 6.0)
	var length: float = seg["length"]
	var s := setback if at_start else length - setback
	s = clampf(s, length * 0.3, length * 0.7) if length < setback * 2.5 else s
	var here: Vector3 = _sample(pts, seg["along"], s)[0]
	var further: Vector3 = _sample(pts, seg["along"], s + (6.0 if at_start else -6.0))[0]
	var heading := Vector3(here.x - further.x, 0.0, here.z - further.z).normalized()
	return [heading, here]


func _plan_junction(j: int) -> void:
	var junc: Dictionary = juncs[j]
	var ends: Array = junc["ends"]
	junc["control"] = "none"
	junc["stops"] = {}
	junc["phase"] = {}
	junc["offset"] = _random.randf() * 2.0 * (GREEN + YELLOW + ALL_RED)
	junc["waiting"] = {}      # car id -> when it stopped at the line
	var widest := 0.0
	var smallest := 9
	for end in ends:
		var kind: int = segs[int(end[0])]["kind"]
		widest = maxf(widest, float(WIDTHS[kind]) * 0.5)
		smallest = mini(smallest, kind)
	junc["setback"] = clampf(widest + 1.6, 4.0, 9.0) if ends.size() >= 3 else (0.0 if ends.size() <= 1 else 0.5)
	junc["arrivals"] = {}
	for end in ends:
		var key := _key_of(int(end[0]), -1 if bool(end[1]) else 1)
		junc["arrivals"][key] = _arrival(j, end)
	if ends.size() < 3:
		return
	var big := 0
	for end in ends:
		if int(segs[int(end[0])]["kind"]) <= 4:
			big += 1
	if big >= 2 and (ends.size() >= 4 or smallest <= 3):
		junc["control"] = "light"
		stats["lights"] = int(stats["lights"]) + 1
		# The two directions: along the biggest street, and across it.
		var axis := Vector3.ZERO
		for end in ends:
			if int(segs[int(end[0])]["kind"]) == smallest:
				axis = (junc["arrivals"][_key_of(int(end[0]), -1 if bool(end[1]) else 1)][0] as Vector3)
				break
		for key in junc["arrivals"]:
			var heading: Vector3 = junc["arrivals"][key][0]
			junc["phase"][key] = 0 if absf(heading.dot(axis)) > 0.6 else 1
		return
	junc["control"] = "stop"
	stats["stops"] = int(stats["stops"]) + 1
	var all_same := true
	for end in ends:
		if int(segs[int(end[0])]["kind"]) != smallest:
			all_same = false
	if not all_same:
		for end in ends:
			if int(segs[int(end[0])]["kind"]) > smallest:
				junc["stops"][_key_of(int(end[0]), -1 if bool(end[1]) else 1)] = true
	elif ends.size() >= 4:
		for key in junc["arrivals"]:
			junc["stops"][key] = true
	else:
		# A T: the street that meets the other two at an angle stops.
		var stem := -1
		var best := 2.0
		for key in junc["arrivals"]:
			var heading: Vector3 = junc["arrivals"][key][0]
			var straightest := -1.0
			for other in junc["arrivals"]:
				if other != key:
					straightest = maxf(straightest, absf(heading.dot(junc["arrivals"][other][0] as Vector3)))
			if straightest < best:
				best = straightest
				stem = key
		junc["stops"][stem] = true
	junc["all_way"] = all_same and ends.size() >= 4


static func _key_of(seg: int, way: int) -> int:
	return seg * 2 + (1 if way > 0 else 0)


## The light a direction of junction `j` shows now: "green", "yellow" or "red".
## `at`: another time on the clock (tests).
func light_for(j: int, key: int, at := -1.0) -> String:
	var junc: Dictionary = juncs[j]
	var phase: int = junc["phase"].get(key, 0)
	var cycle := 2.0 * (GREEN + YELLOW + ALL_RED)
	var t := fposmod((clock if at < 0.0 else at) + float(junc["offset"]), cycle) - float(phase) * (GREEN + YELLOW + ALL_RED)
	if t >= 0.0 and t < GREEN:
		return "green"
	if t >= GREEN and t < GREEN + YELLOW:
		return "yellow"
	return "red"


# --- Paths along the streets --------------------------------------------------------

## A street's lane, the way `way` (+1 from its a end to its b, -1 back),
## from `from` to `to` metres along it that way.
func _lane(s: int, way: int, from: float, to: float) -> PackedVector3Array:
	var seg: Dictionary = segs[s]
	var pts: PackedVector3Array = seg["pts"]
	var along: PackedFloat32Array = seg["along"]
	var length: float = seg["length"]
	var lane := lane_of(int(seg["kind"]))
	var out := PackedVector3Array()
	var marks: Array = [from]
	for k in pts.size():
		var u: float = along[k] if way > 0 else length - along[k]
		if u > from + 0.5 and u < to - 0.5:
			marks.append(u)
	marks.append(to)
	if way < 0:
		var middle: Array = marks.slice(1, marks.size() - 1)
		middle.reverse()
		marks = [from] + middle + [to]
	for u in marks:
		var d := float(u) if way > 0 else length - float(u)
		var picked: Array = _sample(pts, along, d)
		var direction: Vector3 = picked[1] * float(way)
		var right := Vector3(-direction.z, 0.0, direction.x).normalized()
		out.append((picked[0] as Vector3) + right * lane)
	return out


## The point at `d` metres along points `pts` (`along` their distances), and
## the direction there.
static func _sample(pts: PackedVector3Array, along: PackedFloat32Array, d: float) -> Array:
	var last := pts.size() - 1
	d = clampf(d, 0.0, along[last])
	var low := 0
	var high := last
	while high - low > 1:
		var middle := (low + high) >> 1
		if along[middle] <= d:
			low = middle
		else:
			high = middle
	var span := maxf(along[high] - along[low], 0.001)
	var t := (d - along[low]) / span
	var direction := pts[high] - pts[low]
	direction.y = 0.0
	return [pts[low].lerp(pts[high], t), direction.normalized()]


func _setback(j: int, s: int) -> float:
	var length: float = segs[s]["length"]
	return minf(float(juncs[j]["setback"]), length * 0.4)


## Where a car's street, going `way`, starts and ends (junctions) and the
## distances along it (that way) of its two stop lines.
func _ends_of(s: int, way: int) -> Array:
	var seg: Dictionary = segs[s]
	var from_j: int = seg["a"] if way > 0 else seg["b"]
	var to_j: int = seg["b"] if way > 0 else seg["a"]
	return [from_j, to_j, _setback(from_j, s), float(seg["length"]) - _setback(to_j, s)]


## The turn from the end of one street (way) into another: -1 left, 0 straight,
## 1 right, 2 back the way it came.
func _turn_of(s: int, way: int, next_s: int, next_way: int) -> int:
	var j: int = _ends_of(s, way)[1]
	var in_key := _key_of(s, way)
	var heading_in: Vector3 = juncs[j]["arrivals"][in_key][0]
	# Leaving along next_s: the opposite of arriving along it.
	var out_key := _key_of(next_s, -next_way)
	var heading_out: Vector3 = -(juncs[j]["arrivals"][out_key][0] as Vector3)
	var dot := heading_in.dot(heading_out)
	if next_s == s or dot < -0.85:
		return 2
	var cross := heading_in.x * heading_out.z - heading_in.z * heading_out.x
	if dot > 0.8 or absf(cross) < 0.35:
		return 0
	return 1 if cross > 0.0 else -1


## Picks the street a car takes on from junction `j`, arriving on `s`.
func _choose(s: int, way: int) -> Array:
	var j: int = _ends_of(s, way)[1]
	var options: Array = []
	var weights: Array = []
	var total := 0.0
	var core: bool = segs[s]["core"]
	for end in juncs[j]["ends"]:
		var other: int = end[0]
		if other == s:
			continue
		if core and not bool(segs[other]["core"]):
			continue
		var other_way := 1 if bool(end[1]) else -1
		var turn := _turn_of(s, way, other, other_way)
		var weight := 2.5 if turn == 0 else (1.2 if turn == 1 else 1.0)
		if turn == 2:
			weight = 0.05
		options.append([other, other_way])
		weights.append(weight)
		total += weight
	if options.is_empty():
		return [s, -way]   # a dead end: turn round
	var roll := _random.randf() * total
	for k in options.size():
		roll -= float(weights[k])
		if roll <= 0.0:
			return options[k]
	return options[options.size() - 1]


## The curve round a corner, from the end of one lane to the start of the
## next (a quadratic curve through where the two lanes would cross; a wide
## loop to turn round).
static func _corner(from: Vector3, heading_in: Vector3, to: Vector3, heading_out: Vector3) -> PackedVector3Array:
	var out := PackedVector3Array()
	var dot := heading_in.dot(heading_out)
	if dot < -0.85:
		var right := Vector3(-heading_in.z, 0.0, heading_in.x)
		# Short of the junction: a dead end may stop at a highway's edge.
		var c1 := from + heading_in * 4.0 + right * 2.0
		var c2 := to - heading_out * 4.0 - right * 2.0
		for k in range(1, 13):
			var t := float(k) / 13.0
			var u := 1.0 - t
			out.append(from * u * u * u + c1 * 3.0 * u * u * t + c2 * 3.0 * u * t * t + to * t * t * t)
		return out
	var control := (from + to) * 0.5
	if dot < 0.97:
		var a := Vector2(from.x, from.z)
		var da := Vector2(heading_in.x, heading_in.z)
		var b := Vector2(to.x, to.z)
		var db := Vector2(heading_out.x, heading_out.z)
		var denom := da.cross(db)
		if absf(denom) > 0.05:
			var t := (b - a).cross(db) / denom
			var meet := a + da * t
			if t > 0.0 and meet.distance_to(a) < 40.0:
				control = Vector3(meet.x, lerpf(from.y, to.y, 0.5), meet.y)
	var steps := 8
	for k in range(1, steps):
		var t := float(k) / float(steps)
		out.append(from.lerp(control, t).lerp(control.lerp(to, t), t))
	return out


## Lays a car's path: the rest of its street's lane (from `start_u` metres
## along it), round the corner and along the next street to its far stop
## line. Sets the car's marks along the path.
func _lay_path(car: Dictionary, start_u: float) -> void:
	var s: int = car["seg"]
	var way: int = car["way"]
	var ends := _ends_of(s, way)
	var first := maxf(float(ends[2]), 0.0)
	var stop_u: float = maxf(float(ends[3]), first + 1.0)
	var lane := _lane(s, way, minf(start_u, stop_u - 1.0), stop_u)
	var next: Array = _choose(s, way)
	var next_ends := _ends_of(int(next[0]), int(next[1]))
	var next_lane := _lane(int(next[0]), int(next[1]), float(next_ends[2]), maxf(float(next_ends[3]), float(next_ends[2]) + 1.0))
	var j: int = ends[1]
	var heading_in: Vector3 = juncs[j]["arrivals"][_key_of(s, way)][0]
	var heading_out: Vector3 = -(juncs[j]["arrivals"][_key_of(int(next[0]), -int(next[1]))][0] as Vector3)
	var corner := _corner(lane[lane.size() - 1], heading_in, next_lane[0], heading_out)
	var path := PackedVector3Array()
	path.append_array(lane)
	var stop_index := path.size() - 1
	path.append_array(corner)
	var next_index := path.size()
	path.append_array(next_lane)
	var along := PackedFloat32Array()
	along.resize(path.size())
	var total := 0.0
	for k in path.size():
		if k > 0:
			total += path[k].distance_to(path[k - 1])
		along[k] = total
	car["path"] = path
	car["along"] = along
	car["caps"] = _caps(path, float(car["cruise"]))
	car["stop_s"] = along[stop_index]
	car["next_s"] = along[next_index]
	car["start_u"] = minf(start_u, stop_u - 1.0)
	car["next"] = next
	car["junc"] = j
	car["key"] = _key_of(s, way)
	car["turn"] = _turn_of(s, way, int(next[0]), int(next[1]))
	car["committed"] = false
	if car.has("driver"):
		var driver: RefCounted = car["driver"]
		driver.set_path(_index_at(along, float(car["s"])))


## The speed each point of a path may be driven through: a corner's radius
## and A_LAT.
static func _caps(path: PackedVector3Array, cruise: float) -> PackedFloat32Array:
	var caps := PackedFloat32Array()
	caps.resize(path.size())
	caps.fill(cruise)
	for k in range(1, path.size() - 1):
		var a := Vector2(path[k - 1].x, path[k - 1].z)
		var b := Vector2(path[k].x, path[k].z)
		var c := Vector2(path[k + 1].x, path[k + 1].z)
		var ab := a.distance_to(b)
		var bc := b.distance_to(c)
		var ca := c.distance_to(a)
		var area2 := absf((b - a).cross(c - a))
		if area2 < 0.0001:
			continue
		var radius := ab * bc * ca / (2.0 * area2)
		caps[k] = minf(cruise, maxf(sqrt(A_LAT * radius), 3.5))
	return caps


static func _index_at(along: PackedFloat32Array, s: float) -> int:
	var low := 0
	var high := along.size() - 1
	if high <= 0:
		return 0
	while high - low > 1:
		var middle := (low + high) >> 1
		if along[middle] <= s:
			low = middle
		else:
			high = middle
	return low


## Into the next street: the path is laid again from there.
func _advance(car: Dictionary) -> void:
	var next: Array = car["next"]
	var past := float(car["s"]) - float(car["next_s"])
	var old_j: int = car["junc"]
	(juncs[old_j]["waiting"] as Dictionary).erase(int(car["id"]))
	car["seg"] = next[0]
	car["way"] = next[1]
	car["cruise"] = float(SPEEDS[clampi(int(segs[int(next[0])]["kind"]), 0, 5)]) * float(car["eager"])
	var ends := _ends_of(int(next[0]), int(next[1]))
	car["s"] = past
	_lay_path(car, float(ends[2]))


## Finds a car on a new network: the street and way nearest it, heading as it does.
func _relocate(car: Dictionary) -> bool:
	var where := _map_place(car)
	if where.is_empty():
		return false
	var spot: Vector3 = where[0]
	var heading: Vector3 = where[1]
	var best := 12.0
	var found: Array = []
	for s in segs.size():
		var seg: Dictionary = segs[s]
		var pts: PackedVector3Array = seg["pts"]
		var middle := pts[pts.size() >> 1]
		if Vector2(middle.x - spot.x, middle.z - spot.z).length() > float(seg["length"]) * 0.5 + 30.0:
			continue
		var along: PackedFloat32Array = seg["along"]
		for k in range(pts.size() - 1):
			var a := Vector2(pts[k].x, pts[k].z)
			var b := Vector2(pts[k + 1].x, pts[k + 1].z)
			var ab := b - a
			var t := clampf((Vector2(spot.x, spot.z) - a).dot(ab) / maxf(ab.length_squared(), 0.0001), 0.0, 1.0)
			var d := (a + ab * t).distance_to(Vector2(spot.x, spot.z))
			if d < best:
				var dir := ab.normalized()
				var way := 1 if dir.dot(Vector2(heading.x, heading.z)) >= 0.0 else -1
				var u := along[k] + ab.length() * t
				if way < 0:
					u = float(seg["length"]) - u
				best = d
				found = [s, way, u]
	if found.is_empty():
		return false
	var ends := _ends_of(int(found[0]), int(found[1]))
	if float(found[2]) > float(ends[3]) - 2.0:
		return false   # in or past a junction: leave it be
	car["seg"] = found[0]
	car["way"] = found[1]
	var from: float = minf(float(ends[2]), float(found[2]))
	car["s"] = float(found[2]) - from
	_lay_path(car, from)
	car.erase("lost")
	return true


## A car's place on the map and its heading, from its body.
func _map_place(car: Dictionary) -> Array:
	var body: Variant = car.get("body")
	if body == null or not is_instance_valid(body):
		return []
	var node: Node3D = body
	var heading := -node.global_transform.basis.z
	if car.has("driver"):
		heading = node.global_transform.basis.x
	return [Origin.to_map(node.global_position), Vector3(heading.x, 0.0, heading.z).normalized()]


# --- Cars ---------------------------------------------------------------------------

func _top_up() -> void:
	if _kit == null or (_kit.get("models") as Dictionary).is_empty():
		return
	var here := Origin.to_map(player.global_position)
	var spot := Vector2(here.x, here.z)
	for attempt in 8:
		if cars.size() >= MAX_CARS:
			return
		var s := _random.randi() % segs.size()
		var seg: Dictionary = segs[s]
		if not bool(seg["core"]):
			continue
		# Mostly on streets not far from you, where they'll be seen.
		var middle: Vector3 = (seg["pts"] as PackedVector3Array)[(seg["pts"] as PackedVector3Array).size() >> 1]
		if attempt < 6 and Vector2(middle.x, middle.z).distance_to(spot) > 420.0:
			continue
		var way := 1 if _random.randf() < 0.5 else -1
		var ends := _ends_of(s, way)
		var room := float(ends[3]) - float(ends[2])
		if room < 12.0:
			continue
		# Not just short of a stop line, where it couldn't stop in time.
		var u := float(ends[2]) + _random.randf_range(2.0, maxf(room - 30.0, 3.0))
		var picked: Array = _sample(seg["pts"], seg["along"], u if way > 0 else float(seg["length"]) - u)
		var at: Vector3 = picked[0]
		var distance := Vector2(at.x, at.z).distance_to(spot)
		if distance < SPAWN_NEAR or distance > SPAWN_FAR:
			continue
		if _taken(s, way, u, 14.0):
			continue
		_add_car(s, way, u)


func _taken(s: int, way: int, u: float, room: float) -> bool:
	for item in cars:
		var car: Dictionary = item
		if int(car["seg"]) == s and int(car["way"]) == way \
				and absf(float(car["start_u"]) + float(car["s"]) - u) < room:
			return true
	return false


func _add_car(s: int, way: int, u: float) -> void:
	var model: String = _kit.pick(_random.randf() < LORRY_SHARE, _random)
	var info: Dictionary = _kit.models.get(model, {})
	var eager := _random.randf_range(0.9, 1.06)
	var car := {"id": _next_id, "model": model, "paint": TrafficCars.PAINTS[_random.randi() % TrafficCars.PAINTS.size()],
			"length": float(info.get("length", 4.6)), "seg": s, "way": way, "s": 0.0, "speed": 0.0,
			"target": 0.0, "eager": eager, "cruise": float(SPEEDS[clampi(int(segs[s]["kind"]), 0, 5)]) * eager,
			"loud": _random.randf() < 0.35, "pull": 0.0, "pulled": 0.0, "lateral": 0.0, "owed": 0.0}
	_next_id += 1
	var ends := _ends_of(s, way)
	_lay_path(car, float(ends[2]))
	car["s"] = u - float(ends[2])
	car["speed"] = minf(float(car["cruise"]), 8.0)
	car["target"] = car["speed"]
	car["body"] = _rail_body(car)
	car["lights"] = _attach_lights(car["body"], info, Transform3D.IDENTITY)
	_place_rail(car, false)
	cars.append(car)
	stats["spawned"] = int(stats["spawned"]) + 1


func _drop(index: int) -> void:
	var car: Dictionary = cars[index]
	if juncs.size() > int(car.get("junc", -1)) and int(car.get("junc", -1)) >= 0:
		(juncs[int(car["junc"])]["waiting"] as Dictionary).erase(int(car["id"]))
	if car.has("driver"):
		_despawn((car["driver"] as RefCounted).spawner)
	elif is_instance_valid(car.get("body")):
		(car["body"] as Node).queue_free()
	cars.remove_at(index)


func _rail_body(car: Dictionary) -> AnimatableBody3D:
	var info: Dictionary = _kit.models.get(str(car["model"]), {})
	var body := AnimatableBody3D.new()
	body.sync_to_physics = true
	body.collision_layer = Units.LAYER_BODIES
	body.collision_mask = 0
	body.set_meta("traffic", true)
	body.set_meta("town_car", int(car["id"]))
	var shape := BoxShape3D.new()
	var collider := CollisionShape3D.new()
	collider.shape = shape
	var length: float = info.get("length", 4.6)
	var height: float = info.get("height", 1.5)
	shape.size = Vector3(float(info.get("width", 1.85)), height - 0.25, length)
	collider.position = Vector3(0.0, 0.25 + shape.size.y * 0.5, -(float(info.get("nose", length * 0.6)) - length * 0.5))
	body.add_child(collider)
	var shown := MeshInstance3D.new()
	shown.mesh = info.get("mesh")
	if int(info.get("paint_surface", -1)) >= 0:
		shown.set_surface_override_material(int(info["paint_surface"]), _kit.paint_material(car["paint"]))
	body.add_child(shown)
	if bool(car["loud"]):
		var sound := Sound.make_loop("car_loop", "Machines")
		if sound != null:
			sound.unit_size = 6.0
			sound.max_distance = 160.0
			sound.volume_db = -8.0
			sound.pitch_scale = _random.randf_range(0.85, 1.15)
			body.add_child(sound)
			body.ready.connect(sound.play)
	add_child(body)
	return body


func _attach_lights(body: Node3D, info: Dictionary, place: Transform3D) -> Node3D:
	var lights: Node3D = CarLights.new()
	lights.name = "CarLights"
	lights.setup(info, place)
	body.add_child(lights)
	return lights


## The car's place on its path now: [map point, direction], with any pull
## to the kerb.
func _path_place(car: Dictionary, s: float) -> Array:
	var path: PackedVector3Array = car["path"]
	var along: PackedFloat32Array = car["along"]
	var picked: Array = _sample(path, along, s)
	var ahead: Array = _sample(path, along, s + 3.0)
	var direction := (ahead[0] as Vector3) - (picked[0] as Vector3)
	direction.y = 0.0
	if direction.length() < 0.05:
		direction = picked[1]
	direction = direction.normalized()
	var right := Vector3(-direction.z, 0.0, direction.x)
	return [(picked[0] as Vector3) + right * float(car["lateral"]), direction]


func _place_rail(car: Dictionary, shifted: bool) -> void:
	var body: AnimatableBody3D = car["body"]
	var placed := _path_place(car, float(car["s"]))
	var direction: Vector3 = placed[1]
	var point: Vector3 = placed[0]
	body.sync_to_physics = not shifted
	# Local to this node, which sits at the map's origin.
	var made := Transform3D(Basis.looking_at(direction, Vector3.UP), point + Vector3(0.0, 0.04, 0.0))
	body.transform = made
	if _tc_call == "" and _tc_placed == null:
		_tc_placed = made


## Moves a car one tick. False when it should go.
func _move(car: Dictionary, delta: float, shifted: bool, here: Vector3, turn: int) -> bool:
	if car.has("driver"):
		# The driver steers and works the pedals 60 times a second (Build 69,
		# staggered by car); the car's own physics runs every tick.
		var owed := float(car.get("drive_owed", 0.0)) + delta
		if turn % Traffic.DRIVE_EVERY != 0:
			car["drive_owed"] = owed
			return true
		car["drive_owed"] = 0.0
		var driver: RefCounted = car["driver"]
		if not driver.drive_town(owed, car["path"], car["along"], float(car["target"])):
			return false
		if driver.wrecked:
			return true
		car["s"] = driver.path_s
		car["speed"] = (driver.car as Dictionary)["speed"]
		car["body"] = driver.chassis
	else:
		var body: Variant = car["body"]
		if not is_instance_valid(body):
			return false
		var far := (body as Node3D).global_position.distance_squared_to(here) > 600.0 * 600.0
		if far and not shifted and turn % 4 != 0:
			car["owed"] = float(car["owed"]) + delta
			return true
		var step := delta + float(car["owed"])
		car["owed"] = 0.0
		var speed: float = car["speed"]
		var target: float = car["target"]
		var rate := 2.6 if target > speed else (6.5 if target < speed - 4.0 else 3.5)
		speed = move_toward(speed, target, rate * step)
		car["speed"] = speed
		car["s"] = float(car["s"]) + speed * step
		var want := _pull_offset(car) if float(car["pull"]) > 0.0 else 0.0
		car["lateral"] = move_toward(float(car["lateral"]), want, 1.2 * step)
		if (body as Node3D).global_position.distance_to(here) > DROP:
			return false
	if float(car["s"]) >= float(car["next_s"]) + 0.5:
		if _tc_call == "":
			_tc_call = "_advance"
		_advance(car)
	if not car.has("driver"):
		_place_rail(car, shifted)
	elif (car["driver"] as RefCounted).chassis.global_position.distance_to(here) > DROP:
		return false
	return float(car["s"]) < float((car["along"] as PackedFloat32Array)[(car["along"] as PackedFloat32Array).size() - 1]) + 5.0


func _pull_offset(car: Dictionary) -> float:
	var kind: int = segs[int(car["seg"])]["kind"] if int(car["seg"]) < segs.size() else 5
	return maxf(float(WIDTHS[clampi(kind, 0, 5)]) * 0.5 - lane_of(kind) - 0.5, 0.8)


# --- Deciding: how fast ----------------------------------------------------------------

func _think(car: Dictionary) -> void:
	if car.has("driver") and bool((car["driver"] as RefCounted).wrecked):
		return
	var s: float = car["s"]
	var speed: float = maxf(float(car["speed"]), 0.0)
	var along: PackedFloat32Array = car["along"]
	var caps: PackedFloat32Array = car["caps"]
	var target: float = car["cruise"]
	var real := car.has("driver")
	# How hard it plans to brake: a real car less hard (its brakes are its
	# own), and less again down a hill.
	var brake := BRAKE
	var lat := 1.0
	if real:
		var path: PackedVector3Array = car["path"]
		var here_y: float = (_sample(path, along, s)[0] as Vector3).y
		var on_y: float = (_sample(path, along, s + 20.0)[0] as Vector3).y
		var grade := (on_y - here_y) / 20.0
		brake = clampf(1.9 + grade * 9.8, 0.9, 1.9)
		lat = 0.8
	# Corners ahead.
	var k := _index_at(along, s)
	while k < along.size() and along[k] - s < 90.0:
		var gap := maxf(along[k] - s - 2.0, 0.0)
		var cap := float(caps[k]) * lat
		target = minf(target, sqrt(cap * cap + 2.0 * brake * gap))
		k += 1
	var short := 2.2 if real else 0.8
	# The path ends at the next street's stop line: if it will have to stop
	# there (a stop sign, a light that isn't green), it slows for it already,
	# for a street too short to stop on once it's there.
	var end_gap: float = along[along.size() - 1] - s
	if _stops_next(car) or bool(car.get("lost", false)):
		target = minf(target, sqrt(2.0 * brake * maxf(end_gap - short, 0.0)))
	# The junction ahead.
	var d_stop: float = float(car["stop_s"]) - s
	var signal_side := 0
	if not bool(car["committed"]) and d_stop > -1.0:
		var wait := _must_wait(car, d_stop, speed)
		if wait:
			# It aims to stop a little short (a real car more so: its brakes
			# and the tenth of a second between looks carry it on a little).
			target = minf(target, sqrt(2.0 * brake * maxf(d_stop - short, 0.0)) if d_stop > short else 0.0)
		elif d_stop < 4.0:
			car["committed"] = true
	if d_stop < 45.0 and s < float(car["next_s"]):
		var turn: int = car["turn"]
		signal_side = 1 if turn == 1 else (-1 if turn == -1 or turn == 2 else 0)
	# The car ahead, and anything else in its lane.
	var ahead := _leader(car)
	var gap: float = ahead[0]
	var lead: float = ahead[1]
	if speed > 0.5 or float(car["target"]) > 0.5 or gap < 20.0:
		var seen := _look_ahead(car)
		if not seen.is_empty() and float(seen[0]) < gap:
			gap = seen[0]
			lead = seen[1]
	var safe := 4.0 + speed * 1.2
	if gap < safe:
		target = minf(target, maxf(lead, 0.0) + (gap - safe * 0.5) * 0.6)
	if gap < 2.2:
		target = 0.0
	# A siren: over to the kerb and stop until it has gone by.
	var pull := _siren_near(car)
	if pull:
		if float(car["pull"]) <= 0.0:
			stats["pulled_over"] = int(stats["pulled_over"]) + 1
			if log_events:
				print("town: t %.1f car %d pulls over" % [clock, int(car["id"])])
		car["pull"] = 1.0
		car["pulled"] = float(car["pulled"]) + THINK
		signal_side = 1
		target = minf(target, 0.0 if float(car["pulled"]) > 2.5 else 4.0)
	elif float(car["pull"]) > 0.0:
		car["pull"] = float(car["pull"]) - THINK * 0.5
		car["pulled"] = 0.0
		if float(car["pull"]) > 0.0:
			target = minf(target, 2.0)
	if car.has("driver"):
		(car["driver"] as RefCounted).extra_right = _pull_offset(car) if float(car["pull"]) > 0.0 else 0.0
	car["target"] = maxf(target, 0.0)
	car["signal"] = signal_side
	car["braking"] = float(car["target"]) < speed - 0.4 or (speed < 0.3 and float(car["target"]) < 0.1)


## Whether the junction after this one will stop the car: a stop sign on
## the street it turns into, or a light there that isn't green now.
func _stops_next(car: Dictionary) -> bool:
	var next: Array = car["next"]
	var seg: Dictionary = segs[int(next[0])]
	var j: int = seg["b"] if int(next[1]) > 0 else seg["a"]
	if j < 0 or j >= juncs.size():
		return false
	var junc: Dictionary = juncs[j]
	var key := _key_of(int(next[0]), int(next[1]))
	match str(junc.get("control", "none")):
		"stop":
			return (junc["stops"] as Dictionary).has(key)
		"light":
			return light_for(j, key) != "green"
	return false


## Whether a car must stop at its stop line now.
func _must_wait(car: Dictionary, d_stop: float, speed: float) -> bool:
	var j: int = car["junc"]
	if j < 0 or j >= juncs.size():
		return false
	var junc: Dictionary = juncs[j]
	var key: int = car["key"]
	var control: String = junc["control"]
	var id: int = car["id"]
	var waiting: Dictionary = junc["waiting"]
	var turn: int = car["turn"]
	if _exit_blocked(car):
		return true
	if control == "light":
		var light := light_for(j, key)
		if light == "red":
			return true
		if light == "yellow" and d_stop > speed * speed / (2.0 * 3.5) + 1.0:
			return true
		if turn == -1 or turn == 2:
			return _oncoming(car, j, key)
		return false
	if control == "stop" and (junc["stops"] as Dictionary).has(key):
		if not waiting.has(id):
			if d_stop < 5.0 and speed < 0.8:
				waiting[id] = clock
			return true
		if clock - float(waiting[id]) < 1.0:
			return true
		# Its turn: the first to stop goes first, once the junction is clear.
		for other_id in waiting:
			if int(other_id) != id and float(waiting[other_id]) < float(waiting[id]):
				return true
		if _box_busy(car, j):
			return true
		if not bool(junc.get("all_way", false)) and _main_road_coming(car, j):
			return true
		return false
	if turn == -1 or turn == 2:
		return _oncoming(car, j, key)
	return false


## True if the street it turns into has a car stopped just past the junction.
func _exit_blocked(car: Dictionary) -> bool:
	var next: Array = car["next"]
	for item in cars:
		var other: Dictionary = item
		if other == car:
			continue
		if int(other["seg"]) == int(next[0]) and int(other["way"]) == int(next[1]) \
				and float(other["s"]) < float(car["length"]) + 3.0 and float(other["speed"]) < 1.5:
			return true
	return false


## Another car inside junction `j` (past its stop line, not yet out).
func _box_busy(car: Dictionary, j: int) -> bool:
	for item in cars:
		var other: Dictionary = item
		if other == car or int(other["junc"]) != j:
			continue
		if float(other["s"]) > float(other["stop_s"]) + 0.3 and float(other["s"]) < float(other["next_s"]):
			return true
	return false


## A car on a street that doesn't stop, close to junction `j` (4.5 s or less).
func _main_road_coming(car: Dictionary, j: int) -> bool:
	var stops: Dictionary = juncs[j]["stops"]
	for item in cars:
		var other: Dictionary = item
		if other == car or int(other["junc"]) != j or stops.has(int(other["key"])):
			continue
		var d := float(other["stop_s"]) - float(other["s"])
		if d > -0.5 and (d < 8.0 or d < float(other["speed"]) * 4.5):
			return true
		if float(other["s"]) > float(other["stop_s"]) and float(other["s"]) < float(other["next_s"]):
			return true
	return false


## Turning left: something coming the other way through junction `j`.
func _oncoming(car: Dictionary, j: int, key: int) -> bool:
	var heading: Vector3 = juncs[j]["arrivals"][key][0]
	for item in cars:
		var other: Dictionary = item
		if other == car or int(other["junc"]) != j:
			continue
		var other_heading: Vector3 = juncs[j]["arrivals"].get(int(other["key"]), [Vector3.ZERO])[0]
		if heading.dot(other_heading) > -0.7 or int(other["turn"]) == -1:
			continue
		var d := float(other["stop_s"]) - float(other["s"])
		if juncs[j]["control"] == "light" and light_for(j, int(other["key"])) != "green" and d > 2.0:
			continue
		if d > -0.5 and d < maxf(float(other["speed"]) * 5.0, 10.0):
			return true
		if float(other["s"]) > float(other["stop_s"]) and float(other["s"]) < float(other["next_s"]):
			return true
	return false


## The nearest town car ahead along its way: [gap in metres, its speed].
func _leader(car: Dictionary) -> Array:
	var best := INF
	var lead := 0.0
	var s: float = car["s"]
	var u := float(car["start_u"]) + s
	var next: Array = car["next"]
	var half := float(car["length"]) * 0.5
	var into_next := float(car["next_s"]) - s
	var in_box := s > float(car["stop_s"])
	for item in cars:
		var other: Dictionary = item
		if other == car:
			continue
		var reach := half + float(other["length"]) * 0.5
		var gap := INF
		var other_u := float(other["start_u"]) + float(other["s"])
		if int(other["seg"]) == int(car["seg"]) and int(other["way"]) == int(car["way"]):
			if other_u > u and not in_box:
				gap = other_u - u - reach
		elif int(other["seg"]) == int(next[0]) and int(other["way"]) == int(next[1]):
			gap = into_next + float(other["s"]) - reach
		if gap == INF and int(other["junc"]) == int(car["junc"]) and int(other["next"][0]) == int(next[0]) \
				and int(other["next"][1]) == int(next[1]):
			var other_left := float(other["next_s"]) - float(other["s"])
			if other_left < into_next:
				gap = into_next - other_left - reach
		if gap < best and gap > -reach:
			best = gap
			lead = other["speed"]
	return [best, lead]


## A ray straight ahead for anything that isn't town or highway traffic: you,
## your machines. [metres, its speed this way], or empty.
func _look_ahead(car: Dictionary) -> Array:
	var body: Variant = car.get("body")
	if body == null or not is_instance_valid(body) or not (body as Node3D).is_inside_tree():
		return []
	var node: Node3D = body
	var forward := -node.global_transform.basis.z
	if car.has("driver"):
		forward = node.global_transform.basis.x
	forward = Vector3(forward.x, 0.0, forward.z).normalized()
	var reach := clampf(float(car["speed"]) * 2.0 + 8.0, 14.0, 45.0)
	var from := node.global_position + Vector3(0.0, 0.9, 0.0) + forward * (float(car["length"]) * 0.5 + 0.3)
	if not car.has("driver"):
		from = node.global_position + Vector3(0.0, 0.9, 0.0) + forward * 2.8
	var query := PhysicsRayQueryParameters3D.create(from, from + forward * reach, Units.LAYER_BODIES | Units.LAYER_PLAYER)
	query.exclude = [(node as CollisionObject3D).get_rid()]
	var hit := node.get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return []
	var thing: Object = hit["collider"]
	# Stand-ins (town and highway) are seen by _leader(); a real car, a
	# build, you: anything else in the lane is stopped for.
	if thing is AnimatableBody3D and thing.has_meta("traffic"):
		return []
	var moving := 0.0
	if thing is RigidBody3D:
		moving = (thing as RigidBody3D).linear_velocity.dot(forward)
	return [from.distance_to(hit["position"]), moving]


# --- Real and stand-in -------------------------------------------------------------

func _fleet() -> Node:
	if get_parent() == null:
		return null
	var fleet := get_parent().get_node_or_null("Fleet")
	return fleet if fleet != null and fleet.has_method("spawn_traffic") else null


## Real town cars allowed now: the highway's limit (the quality preset's
## real cars), less the highway cars that are real at the moment.
func _max_real() -> int:
	if max_real_override >= 0:
		return max_real_override
	if traffic == null:
		return 4
	var limit := int(traffic.get("max_real"))
	var fast: Variant = traffic.get("_fast")
	if fast is Array:
		for item in fast:
			if (item as Dictionary).has("driver"):
				limit -= 1
	return maxi(limit, 0)


func _swap() -> void:
	var fleet := _fleet()
	if fleet == null or _kit == null:
		return
	var here := player.global_position
	for index in range(cars.size() - 1, -1, -1):
		var car: Dictionary = cars[index]
		if car.has("driver") and bool((car["driver"] as RefCounted).wrecked):
			var driver: RefCounted = car["driver"]
			_wrecks.append({"spawner": driver.spawner, "driver": driver})
			stats["wrecks"] = int(stats["wrecks"]) + 1
			if log_events:
				print("town: t %.1f car %d wrecked (%s) on street %d (kind %d), junction %d, turn %d, s %.1f of stop %.1f" % [clock,
						int(car["id"]), driver.why, int(car["seg"]), int(segs[int(car["seg"])]["kind"]), int(car["junc"]),
						int(car["turn"]), float(car["s"]), float(car["stop_s"])])
				for line in driver.trail:
					print("town:     ", line)
			if wanted != null and float(car.get("hit_at", -1.0e9)) > clock - 8.0 and is_instance_valid(driver.chassis):
				wanted.report("wreck_car", "towncar%d" % int(car["id"]), driver.chassis.global_position)
			var lights: Variant = car.get("lights")
			if lights != null and is_instance_valid(lights):
				(lights as Node3D).set("signal_side", 2)
				(lights as Node3D).call("update", 0.0)
			if juncs.size() > int(car["junc"]):
				(juncs[int(car["junc"])]["waiting"] as Dictionary).erase(int(car["id"]))
			cars.remove_at(index)
	for index in range(_wrecks.size() - 1, -1, -1):
		var wreck: Dictionary = _wrecks[index]
		var chassis: Variant = (wreck["driver"] as RefCounted).chassis
		var far := not is_instance_valid(chassis) or (chassis as Node3D).global_position.distance_to(here) > WRECK_FAR
		if far or (_wrecks.size() > MAX_WRECKS and index == 0):
			_despawn(wreck["spawner"])
			_wrecks.remove_at(index)
	var real := 0
	for item in cars:
		var car: Dictionary = item
		if not car.has("driver"):
			continue
		var chassis: Node3D = (car["driver"] as RefCounted).chassis
		if not is_instance_valid(chassis):
			continue
		var d := chassis.global_position.distance_to(here)
		if d > REAL_FAR or (bool(car.get("lost", false)) and d > 120.0):
			_make_rail(car, fleet)
		else:
			real += 1
	var limit := _max_real()
	if real > limit:
		var farthest: Dictionary = {}
		var far_d := -1.0
		for item in cars:
			var car: Dictionary = item
			if car.has("driver") and is_instance_valid((car["driver"] as RefCounted).chassis):
				var d := ((car["driver"] as RefCounted).chassis as Node3D).global_position.distance_to(here)
				if d > far_d:
					far_d = d
					farthest = car
		if not farthest.is_empty():
			_make_rail(farthest, fleet)
			real -= 1
	stats["real"] = real
	if real >= limit:
		return
	var nearest: Dictionary = {}
	var near_d := REAL_NEAR
	for item in cars:
		var car: Dictionary = item
		if car.has("driver") or not is_instance_valid(car.get("body")):
			continue
		var d := (car["body"] as Node3D).global_position.distance_to(here)
		if d < near_d:
			near_d = d
			nearest = car
	if not nearest.is_empty():
		_make_real(nearest, fleet)


func _make_real(car: Dictionary, fleet: Node) -> bool:
	var body: AnimatableBody3D = car["body"]
	_place_rail(car, false)
	if _crowded(body):
		return false
	var place := body.global_transform
	var model: Dictionary = _kit.models[str(car["model"])]
	var frame: Node3D = _kit.frame_for(str(car["model"]), car["paint"], place)
	var frame_place := frame.transform   # in the world: this node sits at the map's origin
	remove_child(body)
	body.free()
	add_child(frame)
	frame.global_transform = frame_place
	var spawner: Node3D = fleet.spawn_traffic(frame)
	remove_child(frame)
	frame.free()
	if spawner == null:
		car["body"] = _rail_body(car)
		car["lights"] = _attach_lights(car["body"], model, Transform3D.IDENTITY)
		_place_rail(car, false)
		return false
	var driver: RefCounted = TownDriver.new()
	driver.keep_trail = log_events
	var fake := {"road": 0, "way": 1, "lane": 0, "at": 0.0, "target": car["target"], "speed": car["speed"]}
	driver.start(spawner, model, fake, float(car["speed"]))
	if driver.wrecked:
		fleet.despawn_traffic(spawner)
		car["body"] = _rail_body(car)
		car["lights"] = _attach_lights(car["body"], model, Transform3D.IDENTITY)
		_place_rail(car, false)
		return false
	car["driver"] = driver
	car["body"] = driver.chassis
	driver.set_path(_index_at(car["along"], float(car["s"])))
	driver.path_s = car["s"]
	if float(car["lateral"]) != 0.0:
		driver.extra_right = car["lateral"]
	# Its lamps go on the chassis, where the stand-in's were.
	var chassis: Node3D = driver.chassis
	car["lights"] = _attach_lights(chassis, model, chassis.global_transform.affine_inverse() * place)
	if bool(car["loud"]):
		var sound := Sound.make_loop("car_loop", "Machines")
		if sound != null:
			sound.unit_size = 6.0
			sound.max_distance = 160.0
			sound.volume_db = -8.0
			chassis.add_child(sound)
			sound.play()
	if log_events:
		print("town: t %.1f car %d real (%s) on street %d" % [clock, int(car["id"]), car["model"], int(car["seg"])])
	return true


func _crowded(body: AnimatableBody3D) -> bool:
	var collider: CollisionShape3D = null
	for child in body.get_children():
		if child is CollisionShape3D:
			collider = child
	if collider == null:
		return false
	var query := PhysicsShapeQueryParameters3D.new()
	var box := BoxShape3D.new()
	box.size = (collider.shape as BoxShape3D).size + Vector3(0.6, 0.0, 1.0)
	query.shape = box
	query.transform = body.global_transform * collider.transform
	query.collision_mask = Units.LAYER_BODIES | Units.LAYER_PLAYER
	query.exclude = [body.get_rid()]
	return not body.get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty()


## A real car back on its rails, where it is along its path.
func _make_rail(car: Dictionary, fleet: Node) -> void:
	var driver: RefCounted = car["driver"]
	if log_events:
		print("town: t %.1f car %d back to a stand-in" % [clock, int(car["id"])])
	car["s"] = driver.path_s
	car["speed"] = maxf(float((driver.car as Dictionary)["speed"]), 0.0)
	car["lateral"] = driver.extra_right
	fleet.despawn_traffic(driver.spawner)
	car.erase("driver")
	var info: Dictionary = _kit.models.get(str(car["model"]), {})
	car["body"] = _rail_body(car)
	car["lights"] = _attach_lights(car["body"], info, Transform3D.IDENTITY)
	_place_rail(car, false)


func _despawn(spawner: Variant) -> void:
	var fleet := _fleet()
	if fleet != null and spawner != null and is_instance_valid(spawner):
		fleet.despawn_traffic(spawner)


## Ramming a town car at speed is a crime, as a highway car is.
func _check_hits() -> void:
	var aim: Dictionary = wanted.you()
	if str(aim.get("kind", "none")) not in ["ride", "test"]:
		return
	var you: Vector3 = aim["position"]
	var your_velocity: Vector3 = aim["velocity"]
	if your_velocity.length() < 7.0:
		return
	var reach: float = float(aim.get("radius", 4.0)) + 4.5
	for car in cars:
		var body: Variant = car.get("body")
		if body == null or not is_instance_valid(body):
			continue
		var at: Vector3 = (body as Node3D).global_position
		if at.distance_to(you) > reach or (at - you).dot(your_velocity) <= 0.0:
			continue
		car["hit_at"] = clock
		wanted.report("hit_car", "towncar%d" % int(car["id"]), at)


# --- Sirens -------------------------------------------------------------------------

## Police cars chasing someone have their sirens on.
func _find_sirens() -> void:
	_sirens.clear()
	if sites == null or not sites.has_method("police_cars"):
		return
	for item in sites.police_cars():
		var vehicle: Dictionary = item
		var on := str(vehicle.get("state", "patrol")) not in ["patrol", "guard", "observe", "return"] \
				and float(vehicle.get("speed", 0.0)) > 2.0
		var body: Variant = vehicle.get("body")
		if body != null and is_instance_valid(body):
			_siren_on(body as Node3D, on)
		if on:
			_sirens.append([vehicle["at"], vehicle.get("velocity", Vector3.ZERO)])


## Flashing red and blue and a wail on a police car's body.
func _siren_on(body: Node3D, on: bool) -> void:
	var siren := body.get_node_or_null("Siren")
	if not on:
		if siren != null:
			siren.queue_free()
		return
	if siren != null:
		return
	siren = Node3D.new()
	siren.name = "Siren"
	siren.set_script(load("res://scripts/siren.gd"))
	body.add_child(siren)


## A siren near a car and coming its way, or close behind it.
func _siren_near(car: Dictionary) -> bool:
	if _sirens.is_empty():
		return false
	var where := _map_place(car)
	if where.is_empty():
		return false
	var at: Vector3 = where[0]
	for item in _sirens:
		var siren: Array = item
		var police: Vector3 = siren[0]
		var gap := Vector2(police.x - at.x, police.z - at.z)
		if gap.length() > PULL_OVER:
			continue
		var velocity: Vector3 = siren[1]
		var closing := -Vector2(velocity.x, velocity.z).dot(gap.normalized())
		if closing > 1.0 or gap.length() < 25.0:
			return true
	return false


# --- Lights -------------------------------------------------------------------------

## Lamps on every traffic car: town cars from their own flags, the highway's
## from what traffic.gd's drivers are doing. At night the nearest BEAMS light
## the road.
func _lights_tick(delta: float) -> void:
	_light_timer -= delta
	var night := daylight != null and float(daylight.night_amount()) > 0.35
	# The nearest lamps light the road, picked once a second: only then are
	# the distances needed (Build 75: the same picks, without working out
	# every car's place every tick).
	var sorting := _light_timer <= 0.0
	var here := player.global_position
	var fast: Array = []
	var highways: Variant = null
	if traffic != null:
		var listed: Variant = traffic.get("_fast")
		if listed is Array:
			fast = listed
			highways = traffic.get("highways")
	var lamps: Array
	if Native.active() and not Native.cross_check:
		if _lamp_kernel == null:
			_lamp_kernel = Native.make("WorldKernel")
		lamps = _lamp_kernel.run_lamps(cars, fast, highways, here, night, delta, sorting, true,
				self if traffic != null and not fast.is_empty() else null)
	else:
		if _lamp_kernel != null:
			_lamp_kernel.flush_lamps()   # the lamps' own blinks up to date for the GDScript's loop (Build 84)
		var plan: Variant = null
		if Native.cross_check and Native.loaded():
			if _lamp_kernel == null:
				_lamp_kernel = Native.make("WorldKernel")
			plan = _lamp_kernel.run_lamps(cars, fast, highways, here, night, delta, sorting, false,
					self if traffic != null and not fast.is_empty() else null)
		lamps = _lamps_gd(fast, highways, here, night, delta, sorting, plan)
	if not sorting:
		return
	_light_timer = 1.0
	lamps.sort_custom(func(x: Array, y: Array) -> bool: return float(x[0]) < float(y[0]))
	# Low (2 real cars or fewer, the laptop preset): no lit road.
	var beams := BEAMS if night and Quality.real_cars > 2 else 0
	for k in lamps.size():
		(lamps[k][1] as CarLights).beams = k < beams


## The lamps' loops, the GDScript way: each town car's, then each highway
## car's. [distance², lamp] for each when sorting. With `plan` (the native
## kernel's, for the cross-check) each lamp is compared with it first.
func _lamps_gd(fast: Array, highways: Variant, here: Vector3, night: bool, delta: float, sorting: bool,
		plan: Variant) -> Array:
	var lamps: Array = []
	var seen := 0
	for item in cars:
		var car: Dictionary = item
		var lights: Variant = car.get("lights")
		if lights == null or not is_instance_valid(lights):
			continue
		var node: CarLights = lights
		var braking := bool(car.get("braking", false))
		var signal_side := int(car.get("signal", 0))
		if plan != null:
			_cross_check_lamp(plan, seen, node, braking, signal_side, night, delta)
		seen += 1
		node.braking = braking
		node.signal_side = signal_side
		node.headlights = night
		node.update(delta)
		if sorting:
			lamps.append([node.global_position.distance_squared_to(here), node])
	for item in fast:
		var car: Dictionary = item
		var lights := _highway_lights(car) as CarLights
		if lights == null:
			continue
		var speed: float = car.get("speed", 0.0)
		var target: float = car.get("target", speed)
		var braking := target < speed - 0.6 or (speed < 0.5 and target < 0.2)
		var signal_side := _highway_signal(car, highways)
		if plan != null:
			_cross_check_lamp(plan, seen, lights, braking, signal_side, night, delta)
		seen += 1
		lights.braking = braking
		lights.signal_side = signal_side
		lights.headlights = night
		lights.update(delta)
		if sorting:
			lamps.append([lights.global_position.distance_squared_to(here), lights])
	if plan != null and (plan as Array).size() != seen:
		Native.note_difference("lamps: %d native, %d GDScript" % [(plan as Array).size(), seen])
	return lamps


## The cross-check of one lamp against the native kernel's plan: the same
## lamp, flags, and whether car_lights.gd's update changes what it shows.
func _cross_check_lamp(plan: Array, index: int, node: CarLights, braking: bool, signal_side: int, night: bool,
		delta: float) -> void:
	Native.cross_lamps += 1
	var blink: float = node._blink + delta
	var on := signal_side != 0 and fmod(blink * CarLights.BLINK, 1.0) < 0.5
	var shown: Dictionary = node._shown
	var needed := bool(shown["braking"]) != braking or int(shown["signal"]) != signal_side \
			or bool(shown["on"]) != on or bool(shown["head"]) != night
	var mine := [node, braking, signal_side, needed]
	if index >= plan.size() or str(plan[index]) != str(mine) or plan[index][0] != node:
		Native.note_difference("lamp %d: native %s, GDScript %s" % [index,
				str(plan[index]) if index < plan.size() else "none", str(mine)])


## The lamps on a highway car's body (its rail body or its real chassis):
## put on the first time they're needed.
func _highway_lights(car: Dictionary) -> Node3D:
	var body: Variant = car.get("body")
	if body == null or not is_instance_valid(body):
		return null
	var node: Node3D = body
	# Found once and kept with the car (it moves to a new body when the car
	# is swapped for a real one or back: then it is looked up again).
	var kept: Variant = car.get("lamp_node")
	if kept != null and is_instance_valid(kept) and (kept as Node).get_parent() == node:
		return kept
	var lights := node.get_node_or_null("CarLights") as Node3D
	if lights != null:
		car["lamp_node"] = lights
		return lights
	if _kit == null:
		return null
	var info: Dictionary = _kit.models.get(str(car.get("model", "")), {})
	if info.is_empty():
		return null
	var place := Transform3D.IDENTITY
	if car.has("driver"):
		var rail := _rail_place_of(car["driver"], info)
		if rail.is_empty():
			return null
		place = node.global_transform.affine_inverse() * (rail[0] as Transform3D)
	lights = _attach_lights(node, info, place)
	if lights != null:
		car["lamp_node"] = lights
	return lights


## A real car's rail-car frame now ([Transform3D] in the world, or empty):
## between its four wheels on the ground, nose along -Z, from where its
## wheels are.
func _rail_place_of(driver: RefCounted, info: Dictionary) -> Array:
	var chassis: Node3D = driver.chassis
	if not is_instance_valid(chassis):
		return []
	var uids: Dictionary = info.get("uids", {})
	var sum := Vector3.ZERO
	var count := 0
	for key in ["wheel_FL", "wheel_FR", "wheel_RL", "wheel_RR"]:
		var placed: Array = driver.spawner.part_place(int(uids.get(key, 0)))
		if placed.size() > 1:
			sum += placed[0]
			count += 1
	var basis := chassis.global_transform.basis.orthonormalized()
	var nose := basis.x
	var up := basis.y
	var rail := Basis(nose.cross(up).normalized(), up, -nose)
	if count < 2:
		return []
	var ground := sum / float(count) - up * float(info.get("tyre_d", 0.7)) * 0.5
	return [Transform3D(rail, ground)]


## Which way a highway car is signalling: towards the lane it is moving
## into, or round the curve it is on.
func _highway_signal(car: Dictionary, highways: Variant) -> int:
	if car.has("path"):
		if not car.has("lamp_side"):
			var path: PackedVector3Array = car["path"]
			var side := 0
			if path.size() >= 3:
				var a := path[1] - path[0]
				var b := path[path.size() - 1] - path[path.size() - 2]
				var cross := a.x * b.z - a.z * b.x
				if absf(cross) > 0.05 * a.length() * b.length():
					side = 1 if cross > 0.0 else -1
			car["lamp_side"] = side
		return car["lamp_side"]
	car.erase("lamp_side")
	if highways == null or not car.has("lane"):
		return 0
	var lane_at: float = highways.lane_offset(int(car["lane"]))
	var lateral: float = car.get("lateral", lane_at)
	if absf(lateral - lane_at) > 0.4:
		return 1 if lane_at > lateral else -1
	return 0


# --- Signals: lights, signs and stop lines -------------------------------------------

func _make_signals() -> void:
	if _signals != null:
		_signals.queue_free()
	_signals = Node3D.new()
	_signals.name = "Signals"
	add_child(_signals)
	_lamp_slots.clear()
	_shown_states.clear()
	var posts: Array = []     # Transform3D (map, local)
	var heads: Array = []
	var octagons: Array = []
	var rims: Array = []
	var lines: Array = []
	var lamps: Array = []     # [Transform3D, colour index 0 red 1 amber 2 green]
	for j in juncs.size():
		var junc: Dictionary = juncs[j]
		var control: String = junc.get("control", "none")
		if control == "none":
			_lamp_slots.append([])
			continue
		var slot: Array = [lamps.size(), []]
		for key in junc["arrivals"]:
			var arrival: Array = junc["arrivals"][key]
			var heading: Vector3 = arrival[0]
			var stop_at: Vector3 = arrival[1]
			var seg: Dictionary = segs[int(key) >> 1]
			var half := float(WIDTHS[clampi(int(seg["kind"]), 0, 5)]) * 0.5
			var right := Vector3(-heading.z, 0.0, heading.x)
			var facing := Basis.looking_at(-heading, Vector3.UP)
			var lane_half := half * 0.5
			if control == "stop" and not (junc["stops"] as Dictionary).has(key):
				continue
			lines.append(Transform3D(facing.scaled(Vector3(half - 0.3, 0.02, 0.45)),
					stop_at + right * lane_half + Vector3(0.0, 0.07, 0.0)))
			var post_at := stop_at + right * (half + 0.9)
			if control == "stop":
				posts.append(Transform3D(Basis().scaled(Vector3(1.0, 2.3, 1.0)), post_at + Vector3(0.0, 1.15, 0.0)))
				var face := facing * Basis(Vector3.RIGHT, PI * 0.5) * Basis(Vector3.UP, PI / 8.0)
				octagons.append(Transform3D(face, post_at + Vector3(0.0, 2.3, 0.0) - heading * 0.03))
				rims.append(Transform3D(face, post_at + Vector3(0.0, 2.3, 0.0) + heading * 0.0))
			else:
				posts.append(Transform3D(Basis().scaled(Vector3(1.3, 4.8, 1.3)), post_at + Vector3(0.0, 2.4, 0.0)))
				var head_at := post_at + Vector3(0.0, 4.9, 0.0)
				heads.append(Transform3D(facing, head_at))
				for k in 3:
					lamps.append([Transform3D(facing * Basis(Vector3.RIGHT, PI * 0.5),
							head_at + Vector3(0.0, 0.32 - 0.32 * k, 0.0) - heading * 0.15), k])
				(slot[1] as Array).append(key)
		_lamp_slots.append(slot)
	var post_mesh := CylinderMesh.new()
	post_mesh.top_radius = 0.06
	post_mesh.bottom_radius = 0.07
	post_mesh.height = 1.0
	post_mesh.radial_segments = 6
	post_mesh.rings = 1
	_add_multi(posts, post_mesh, _flat_look(Color(0.55, 0.57, 0.6)))
	var head_mesh := BoxMesh.new()
	head_mesh.size = Vector3(0.36, 1.05, 0.26)
	_add_multi(heads, head_mesh, _flat_look(Color(0.12, 0.12, 0.1)))
	var octagon := CylinderMesh.new()
	octagon.top_radius = 0.38
	octagon.bottom_radius = 0.38
	octagon.height = 0.03
	octagon.radial_segments = 8
	octagon.rings = 1
	_add_multi(octagons, octagon, _flat_look(Color(0.72, 0.06, 0.06)))
	var rim := CylinderMesh.new()
	rim.top_radius = 0.41
	rim.bottom_radius = 0.41
	rim.height = 0.02
	rim.radial_segments = 8
	rim.rings = 1
	_add_multi(rims, rim, _flat_look(Color(0.95, 0.95, 0.95)))
	var line := BoxMesh.new()
	line.size = Vector3.ONE
	_add_multi(lines, line, _flat_look(Color(0.92, 0.92, 0.9)))
	var lamp := CylinderMesh.new()
	lamp.top_radius = 0.11
	lamp.bottom_radius = 0.11
	lamp.height = 0.05
	lamp.radial_segments = 10
	lamp.rings = 1
	var lit := StandardMaterial3D.new()
	lit.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	lit.vertex_color_use_as_albedo = true
	var transforms: Array = []
	for entry in lamps:
		transforms.append(entry[0])
	var node := _add_multi(transforms, lamp, lit, true)
	_lamps = node.multimesh if node != null else null
	if _lamps != null:
		for k in lamps.size():
			_lamps.set_instance_color(k, _lamp_colour(int(lamps[k][1]), false))
	_update_signals(true)


func _flat_look(colour: Color) -> StandardMaterial3D:
	var look := StandardMaterial3D.new()
	look.albedo_color = colour
	look.roughness = 0.7
	return look


func _add_multi(transforms: Array, mesh: Mesh, look: Material, colours := false) -> MultiMeshInstance3D:
	if transforms.is_empty():
		return null
	var multi := MultiMesh.new()
	multi.transform_format = MultiMesh.TRANSFORM_3D
	multi.use_colors = colours
	multi.mesh = mesh
	multi.instance_count = transforms.size()
	for k in transforms.size():
		multi.set_instance_transform(k, transforms[k])
	var node := MultiMeshInstance3D.new()
	node.multimesh = multi
	node.material_override = look
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.visibility_range_end = 900.0
	_signals.add_child(node)
	return node


static func _lamp_colour(which: int, on: bool) -> Color:
	match which:
		0:
			return Color(1.0, 0.12, 0.08) if on else Color(0.22, 0.04, 0.04)
		1:
			return Color(1.0, 0.68, 0.1) if on else Color(0.22, 0.15, 0.04)
	return Color(0.2, 1.0, 0.45) if on else Color(0.04, 0.18, 0.08)


func _update_signals(force := false) -> void:
	if _lamps == null:
		return
	for j in _lamp_slots.size():
		var slot: Array = _lamp_slots[j]
		if slot.is_empty() or (slot[1] as Array).is_empty():
			continue
		var first: int = slot[0]
		var keys: Array = slot[1]
		for h in keys.size():
			var state := light_for(j, int(keys[h]))
			var shown_key := Vector2i(j, h)
			if not force and _shown_states.get(shown_key, "") == state:
				continue
			_shown_states[shown_key] = state
			var at := first + h * 3
			_lamps.set_instance_color(at, _lamp_colour(0, state == "red"))
			_lamps.set_instance_color(at + 1, _lamp_colour(1, state == "yellow"))
			_lamps.set_instance_color(at + 2, _lamp_colour(2, state == "green"))


# --- For tests -----------------------------------------------------------------------

## Every car's state: {"id", "real", "map", "speed", "seg", "junc", "turn", "s", "stop_s", "next_s", ...}.
func snapshot() -> Array:
	var out: Array = []
	for item in cars:
		var car: Dictionary = item
		var where := _map_place(car)
		out.append({"id": car["id"], "real": car.has("driver"), "map": where[0] if not where.is_empty() else Vector3.ZERO,
				"speed": car["speed"], "target": car["target"], "seg": car["seg"], "way": car["way"],
				"junc": car["junc"], "key": car["key"], "turn": car["turn"], "s": car["s"], "stop_s": car["stop_s"],
				"next_s": car["next_s"], "pull": car["pull"], "signal": car.get("signal", 0),
				"braking": car.get("braking", false), "lights": car.get("lights")})
	return out
