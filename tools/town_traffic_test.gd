extends SceneTree
## Tests the town traffic (Build 58).
##     godot --headless --path . -s tools/town_traffic_test.gd -- <mode> [town]
## streets: you stand in the middle of a town (Polson; or Bigfork, Rollins)
##   for 120 s. Its streets are read with traffic lights and stop signs; cars
##   come, some real near you; they turn at junctions; none runs a red light
##   (past the all-red gap) or a stop sign without stopping; none crashes on
##   its own; brake lights and turn signals light when they should; the cost
##   of a physics tick.
## siren: a police car's siren (a pretend one, driven by the test) comes up
##   behind the town cars near you: they pull over to the kerb and stop,
##   then drive on once it has gone.
## night: at night every traffic car's headlights are on and only the
##   nearest few light the road.
## off: town traffic switched off: no cars and traffic.gd has its town roads back.
## Prints TOWN: ok / FAIL lines.

const Origin = preload("res://scripts/origin.gd")
const Traffic = preload("res://scripts/traffic.gd")
const FailureLog = preload("res://scripts/failure_log.gd")
const Profiler = preload("res://scripts/profiler.gd")

const TOWNS := {"polson": Vector2(4350.0, 17660.0), "bigfork": Vector2(11104.0, -23493.0),
		"rollins": Vector2(2044.0, -6691.0)}

var main: Node = null
var town: Node3D = null
var traffic: Node = null
var terrain: Node = null
var frame := 0
var failures := 0
var mode := ""
var where := "polson"
var clock := 0.0
var started := -1.0
var logged := 0
var last: Dictionary = {}       # car id -> its last snapshot
var seen_turns := {}            # -1, 0, 1, 2 -> count
var crossings := 0
var red_runs := 0
var stop_runs := 0
var stop_checked := 0
var reals_seen := {}
var most_cars := 0
var brake_lit := 0
var brake_checked := 0
var signal_lit := 0
var signal_checked := 0
var tick_ms: Array = []
var siren_at := Vector3.ZERO
var siren_way := Vector3.ZERO
var pulled := {}
var resumed := {}
var notes: Dictionary = {}


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	var args := OS.get_cmdline_user_args()
	mode = args[0] if not args.is_empty() else "streets"
	if args.size() > 1:
		where = args[1]


func _check(ok: bool, text: String) -> void:
	print("TOWN: ", "ok    " if ok else "FAIL  ", text)
	if not ok:
		failures += 1


func _process(delta: float) -> bool:
	frame += 1
	if frame == 5:
		main.get_node("Menus").start_game()
		main.get_node("Player").damage_enabled = false
	if frame == 8:
		town = main.get_node("TownTraffic")
		traffic = main.get_node("Traffic")
		terrain = main.get_node("Terrain")
		_begin()
	if frame <= 8:
		return false
	if FailureLog.instance != null:
		var entries: Array = FailureLog.instance._entries
		while logged < entries.size():
			print("TOWN: failure log t %.1f: %s" % [clock, entries[logged]["text"]])
			logged += 1
			if not notes.has("told_%d" % int(clock)) and town != null:
				notes["told_%d" % int(clock)] = true
				var here: Vector3 = Origin.to_map(main.get_node("Player").global_position)
				for item in town.cars:
					if (item as Dictionary).has("driver"):
						var chassis: Node3D = (item as Dictionary)["driver"].chassis
						if is_instance_valid(chassis):
							print("TOWN:   town car %d real at %s, %.1f m/s" % [int(item["id"]),
									str(Origin.to_map(chassis.global_position).snapped(Vector3.ONE)), float(item["speed"])])
				for item in traffic._fast:
					if (item as Dictionary).has("driver"):
						var chassis: Node3D = (item as Dictionary)["driver"].chassis
						if is_instance_valid(chassis):
							print("TOWN:   highway car %d real at %s" % [int(item["id"]),
									str(Origin.to_map(chassis.global_position).snapped(Vector3.ONE))])
				print("TOWN:   you at %s" % str(here.snapped(Vector3.ONE)))
	clock += delta
	if bool(notes.get("placing", false)):
		_place_you()
	if _run(delta):
		print("TOWN: %d failures" % failures)
		return true
	return false


func _begin() -> void:
	Traffic.enabled = true
	Profiler.on = true
	town.log_events = true
	var centre: Vector2 = TOWNS.get(where, TOWNS["polson"])
	var spot := Vector3(centre.x, 0.0, centre.y)
	spot.y = terrain.height_at(spot.x, spot.z) + 1.0
	notes["spot"] = spot
	notes["placing"] = true
	main._controller.respawn(Origin.to_world(spot), 0.0)
	print("TOWN: %s: ground %.1f m, lake %s" % [where, spot.y - 1.0, str(terrain.is_lake(spot.x, spot.z))])
	if mode == "night":
		main._daylight.set_time(0.75)   # midnight
	if mode == "off":
		town.set_enabled(false)


## Holds you over the town until its ground can be stood on (the ground's
## collision there is made a moment after you arrive), then sets you down.
func _place_you() -> void:
	var spot: Vector3 = notes["spot"]
	var player: Node3D = main.get_node("Player")
	var from := Origin.to_world(spot + Vector3(0.0, 40.0, 0.0))
	var query := PhysicsRayQueryParameters3D.create(from, from + Vector3(0.0, -120.0, 0.0), 1)
	var hit := player.get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		main._controller.respawn(Origin.to_world(spot), 0.0)
		return
	main._controller.respawn((hit["position"] as Vector3) + Vector3(0.0, 1.0, 0.0), 0.0)
	notes["placing"] = false
	print("TOWN: standing in %s at t %.1f" % [where, clock])


func _run(delta: float) -> bool:
	match mode:
		"streets":
			return _streets(delta)
		"siren":
			return _siren(delta)
		"night":
			return _night()
		"off":
			return _off()
	_check(false, "no such mode " + mode)
	return true


func _ready_to_go() -> bool:
	if started >= 0.0:
		return true
	if town.segs.is_empty() or town.cars.size() < 4:
		var routes := 0
		for seg in town.segs:
			if bool(seg["core"]):
				routes += 1
		if clock > 20.0 and not town.segs.is_empty() and routes == 0:
			# A village whose every street is a spur off the highway: the
			# highway's own traffic serves it, and no town car may start.
			print("TOWN: %d streets, none on a through route: every one is a spur off the highway" % town.segs.size())
			_check(town.cars.is_empty(), "no town cars on spurs off the highway (%d)" % town.cars.size())
			started = INF
			return false
		if clock > 60.0:
			_check(false, "no streets or cars after 60 s (%d streets, %d cars)" % [town.segs.size(), town.cars.size()])
			started = INF
		return false
	started = clock
	var junctions := 0
	for junc in town.juncs:
		if (junc["ends"] as Array).size() >= 3:
			junctions += 1
	var core := 0
	for seg in town.segs:
		if bool(seg["core"]):
			core += 1
	print("TOWN: %s: %d streets (%d on routes, %d left out at bridges and banks), %d junctions, %d with lights, %d with stop signs; read in %.0f ms on a worker" % [
			where, town.segs.size(), core, int(town.stats.get("edges_left_out", 0)), junctions, int(town.stats["lights"]), int(town.stats["stops"]),
			float(town.stats["graph_ms"])])
	_check(junctions > 20, "%d junctions read" % junctions)
	_check(int(town.stats["stops"]) > 0, "stop signs: %d junctions" % int(town.stats["stops"]))
	if where != "rollins":
		_check(int(town.stats["lights"]) > 0, "traffic lights: %d junctions" % int(town.stats["lights"]))
	return true


func _streets(_delta: float) -> bool:
	if not _ready_to_go():
		return started == INF
	var watch := clock - started
	_watch_cars()
	if int(watch * 10.0) % 100 == 0 and int(watch * 10.0) != int(notes.get("said", -1)):
		notes["said"] = int(watch * 10.0)
		var here: Vector3 = main.get_node("Player").global_position
		var nearest := INF
		var moving := 0
		for item in town.cars:
			var body: Variant = (item as Dictionary).get("body")
			if body != null and is_instance_valid(body):
				nearest = minf(nearest, (body as Node3D).global_position.distance_to(here))
			if float((item as Dictionary)["speed"]) > 1.0:
				moving += 1
		print("TOWN: t %.0f: segs %d enabled %s you %s; %d cars (%d moving), nearest %.0f m, %d real (limit %d, highway max %d)" % [watch, town.segs.size(), str(Traffic.enabled), str(Origin.to_map(here).snapped(Vector3.ONE)),
				town.cars.size(), moving, nearest, int(town.stats["real"]), town._max_real(), int(traffic.max_real)])
	var taken := Profiler.take()
	var ticks := Engine.get_physics_frames() - int(notes.get("ticks", Engine.get_physics_frames()))
	notes["ticks"] = Engine.get_physics_frames()
	if taken.has("town traffic") and ticks > 0:
		tick_ms.append(float(taken["town traffic"]) / 1000.0 / ticks)
	if watch < 120.0:
		return false
	_check(most_cars >= 8, "up to %d town cars at once" % most_cars)
	_check(reals_seen.size() >= 3, "%d cars were real builds near you" % reals_seen.size())
	_check(int(seen_turns.get(1, 0)) > 0 and int(seen_turns.get(-1, 0)) > 0 and int(seen_turns.get(0, 0)) > 0,
			"turns at junctions: %d straight, %d right, %d left, %d round" % [int(seen_turns.get(0, 0)),
			int(seen_turns.get(1, 0)), int(seen_turns.get(-1, 0)), int(seen_turns.get(2, 0))])
	_check(crossings >= 20, "%d stop lines crossed" % crossings)
	_check(red_runs == 0, "red lights run: %d" % red_runs)
	_check(stop_runs == 0, "stop signs run without stopping: %d of %d" % [stop_runs, stop_checked])
	_check(int(town.stats["wrecks"]) == 0, "cars that crashed on their own: %d" % int(town.stats["wrecks"]))
	_check(int(notes.get("on_highway", 0)) == 0, "town cars kept off the highways: %d looks found one on" % int(notes.get("on_highway", 0)))
	_check(brake_checked > 0 and brake_lit == brake_checked, "brake lights on when braking: %d of %d" % [brake_lit, brake_checked])
	_check(signal_checked > 0 and signal_lit >= signal_checked * 0.95,
			"turn signals blinking before turns: %d of %d" % [signal_lit, signal_checked])
	tick_ms.sort()
	if not tick_ms.is_empty():
		var mean := 0.0
		for value in tick_ms:
			mean += float(value)
		mean /= tick_ms.size()
		print("TOWN: physics tick cost (cloud computer, no GPU): mean %.3f ms, 95th %.3f ms, most %.3f ms" % [
				mean, float(tick_ms[int(tick_ms.size() * 0.95)]), float(tick_ms[tick_ms.size() - 1])])
	return true


## Every car each frame: its turns, its stop-line crossings, its lamps.
func _watch_cars() -> void:
	var now: Array = town.snapshot()
	most_cars = maxi(most_cars, now.size())
	for item in now:
		var car: Dictionary = item
		var id: int = car["id"]
		if bool(car["real"]):
			reals_seen[id] = true
		var map: Vector3 = car["map"]
		if town._highway_cells.has(Vector2i(floori(map.x / 16.0), floori(map.z / 16.0))):
			notes["on_highway"] = int(notes.get("on_highway", 0)) + 1
			if int(notes["on_highway"]) < 5:
				print("TOWN: car %d on a highway at %s" % [id, str(map.snapped(Vector3.ONE))])
		if not notes.has("born_%d" % id):
			notes["born_%d" % id] = "%.1f s (s %.1f)" % [clock, float(car["s"])]
		var before: Dictionary = last.get(id, {})
		last[id] = car
		if before.is_empty() or int(before["seg"]) != int(car["seg"]) or int(before["junc"]) != int(car["junc"]):
			continue
		var j: int = car["junc"]
		var lights: Node3D = car["lights"]
		# Crossing its stop line.
		if float(before["s"]) < float(car["stop_s"]) and float(car["s"]) >= float(car["stop_s"]):
			crossings += 1
			seen_turns[int(car["turn"])] = int(seen_turns.get(int(car["turn"]), 0)) + 1
			var junc: Dictionary = town.juncs[j]
			var key: int = car["key"]
			if str(junc["control"]) == "light":
				# Red now and red a moment ago, past the all-red gap: run.
				if town.light_for(j, key) == "red" and town.light_for(j, key, town.clock - town.ALL_RED - 0.3) == "red":
					red_runs += 1
					print("TOWN: car %d ran a red light at junction %d (speed %.1f)" % [id, j, float(car["speed"])])
			elif str(junc["control"]) == "stop" and (junc["stops"] as Dictionary).has(key):
				stop_checked += 1
				if not (junc["waiting"] as Dictionary).has(id):
					stop_runs += 1
					var inner: Dictionary = _car(id)
					print("TOWN: car %d ran a stop sign at junction %d (speed %.1f, real %s, before s %.1f v %.1f, stop_s %.1f, committed %s, turn %d, age %s)" % [
							id, j, float(car["speed"]), str(car["real"]), float(before["s"]), float(before["speed"]),
							float(car["stop_s"]), str(inner.get("committed")), int(car["turn"]), str(notes.get("born_%d" % id, "?"))])
			# Signalling a turn as it crosses.
			if int(car["turn"]) == 1 or int(car["turn"]) == -1:
				signal_checked += 1
				if lights != null and is_instance_valid(lights) and int(lights.get("signal_side")) == int(car["turn"]):
					signal_lit += 1
		if lights != null and is_instance_valid(lights) and bool(car["braking"]) and float(car["speed"]) > 2.0:
			lights.call("update", 0.0)
			brake_checked += 1
			if lights.call("lit", "brake"):
				brake_lit += 1


## A pretend police car with its siren on drives up the street behind a
## real car, past it and away.
func _siren(delta: float) -> bool:
	if not _ready_to_go():
		return started == INF
	var watch := clock - started
	town._police_timer = 1000.0
	if watch < 15.0:
		return false
	if not notes.has("target"):
		# The nearest car that's moving; the siren comes from behind it.
		var best := INF
		var here: Vector3 = Origin.to_map(main.get_node("Player").global_position)
		for item in town.snapshot():
			var car: Dictionary = item
			if float(car["speed"]) < 3.0:
				continue
			var d := (car["map"] as Vector3).distance_to(here)
			if d < best:
				best = d
				notes["target"] = car["id"]
		if not notes.has("target"):
			if watch > 60.0:
				_check(false, "no moving car to try the siren on")
				return true
			return false
		var car := _car(int(notes["target"]))
		var path: PackedVector3Array = car["path"]
		var along: PackedFloat32Array = car["along"]
		var behind: Array = town._sample(path, along, maxf(float(car["s"]) - 90.0, 0.0))
		siren_at = behind[0]
		siren_way = ((town._sample(path, along, float(car["s"]))[0] as Vector3) - siren_at).normalized()
		notes["start"] = watch
		print("TOWN: siren comes up behind car %d" % int(notes["target"]))
	var car := _car(int(notes["target"]))
	var going := watch - float(notes["start"])
	if going < 25.0:
		siren_at += siren_way * 9.0 * delta
	else:
		siren_at += siren_way * 60.0 * delta   # gone by and away
	town._sirens = [[siren_at, siren_way * 9.0]]
	if not car.is_empty():
		if float(car["pull"]) > 0.0 and float(car["speed"]) < 0.5:
			pulled[int(car["id"])] = true
		if pulled.has(int(car["id"])) and going > 30.0 and float(car["speed"]) > 3.0:
			resumed[int(car["id"])] = true
	for item in town.snapshot():
		var other: Dictionary = item
		if float(other["pull"]) > 0.0 and float(other["speed"]) < 0.5:
			pulled[int(other["id"])] = true
	if going < 55.0:
		return false
	_check(int(town.stats["pulled_over"]) > 0, "%d cars pulled over for the siren" % int(town.stats["pulled_over"]))
	_check(pulled.has(int(notes["target"])), "the car it came up behind stopped at the kerb")
	_check(resumed.has(int(notes["target"])) or car.is_empty(), "and drove on once it had gone")
	_check(int(town.stats["wrecks"]) == 0, "cars that crashed: %d" % int(town.stats["wrecks"]))
	return true


func _car(id: int) -> Dictionary:
	for item in town.cars:
		if int((item as Dictionary)["id"]) == id:
			return item
	return {}


func _night() -> bool:
	if not _ready_to_go():
		return started == INF
	if clock - started < 10.0:
		return false
	var all := 0
	var heads := 0
	var beams := 0
	for item in town.cars:
		var lights: Variant = (item as Dictionary).get("lights")
		if lights == null or not is_instance_valid(lights):
			continue
		all += 1
		if (lights as Node3D).call("lit", "head"):
			heads += 1
		if bool((lights as Node3D).get("beams")):
			beams += 1
	var highway := 0
	var highway_lit := 0
	for item in traffic._fast:
		var body: Variant = (item as Dictionary).get("body")
		if body == null or not is_instance_valid(body):
			continue
		highway += 1
		var lamps := (body as Node).get_node_or_null("CarLights")
		if lamps != null and lamps.call("lit", "head"):
			highway_lit += 1
	print("TOWN: night %.2f" % float(main._daylight.night_amount()))
	_check(highway == 0 or highway_lit == highway, "highway cars' headlights on: %d of %d" % [highway_lit, highway])
	_check(all > 0 and heads == all, "headlights on at night: %d of %d cars" % [heads, all])
	_check(beams <= town.BEAMS, "%d cars light the road (at most %d)" % [beams, town.BEAMS])
	return true


func _off() -> bool:
	if clock < 20.0:
		return false
	_check(town.cars.is_empty(), "no town cars with it off: %d" % town.cars.size())
	_check(not (traffic.roads.lines as Array).is_empty(), "the old town cars have their roads back")
	town.set_enabled(true)
	_check(traffic.roads.lines.is_empty(), "switched on again: the old town cars have none")
	return true
