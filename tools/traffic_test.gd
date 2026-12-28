extends SceneTree
## Tests the highway traffic's real cars.
##     godot --headless --path . -s tools/traffic_test.gd -- <mode>
## models: every kind spawned on the pad, side by side: it stands level on
##   its springs, holds together, and drives off down the pad and stops.
## near: you stand beside the lake loop with busy traffic for 80 s: cars
##   near you are real and keep their lanes and speeds, none crash on their
##   own; the physics tick's cost.
## uturn: you stand at the island end of the bridge road: cars turn round
##   there, real ones included, and none crash.
## crash: the Dodge Viper at 40 m/s into the back of a real car: it breaks
##   and is left a wreck.
## Prints TRAFFIC: ok / FAIL lines.

const Origin = preload("res://scripts/origin.gd")
const Highways = preload("res://scripts/highways.gd")
const Traffic = preload("res://scripts/traffic.gd")
const TrafficDriver = preload("res://scripts/traffic_driver.gd")
const SaveManager = preload("res://scripts/save_manager.gd")
const FailureLog = preload("res://scripts/failure_log.gd")
const Units = preload("res://scripts/units.gd")
const Profiler = preload("res://scripts/profiler.gd")

var main: Node = null
var traffic: Node = null
var fleet: Node = null
var highways: Node = null
var terrain: Node = null
var frame := 0
var failures := 0
var mode := ""
var clock := 0.0
var stage := 0
var marks: Dictionary = {}
var cars: Array = []        # models mode: [name, driver]
var logged := 0


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	var args := OS.get_cmdline_user_args()
	mode = args[0] if not args.is_empty() else "models"


func _check(ok: bool, text: String) -> void:
	print("TRAFFIC: ", "ok    " if ok else "FAIL  ", text)
	if not ok:
		failures += 1


func _process(delta: float) -> bool:
	frame += 1
	if frame == 5:
		main.get_node("Menus").start_game()
		main.get_node("Player").damage_enabled = false
	if frame == 8:
		traffic = main.get_node("Traffic")
		fleet = main.get_node("Fleet")
		terrain = main.get_node("Terrain")
		highways = terrain.highways
		_begin()
	if frame <= 8:
		return false
	if FailureLog.instance != null:
		var entries: Array = FailureLog.instance._entries
		while logged < entries.size():
			print("TRAFFIC: failure log t %.1f: %s" % [clock, entries[logged]["text"]])
			logged += 1
	clock += delta
	if _run(delta):
		print("TRAFFIC: %d failures" % failures)
		return true
	return false


func _begin() -> void:
	match mode:
		"models":
			Traffic.enabled = false
			traffic._clear()
			var kit: RefCounted = traffic._kit
			var z := 20.0
			for name in kit.models:
				var place := Transform3D(Basis(Vector3.UP, -PI * 0.5), Origin.to_world(Vector3(20.0, 0.02, z)))  # facing +X (east)
				var frame_node: Node3D = kit.frame_for(name, Color(0.2, 0.3, 0.7), place)
				traffic.add_child(frame_node)
				var spawner: Node3D = fleet.spawn_traffic(frame_node)
				traffic.remove_child(frame_node)
				frame_node.free()
				var driver: RefCounted = TrafficDriver.new()
				var fake := {"road": 0, "way": 1, "lane": 0, "at": 0.0, "target": 0.0, "speed": 0.0}
				driver.start(spawner, kit.models[name], fake, 0.0)
				cars.append([name, driver, spawner])
				driver.chassis.max_contacts_reported = 16
				driver.chassis.contact_monitor = true
				var report := "%s: %d bodies, %.0f kg" % [name, spawner.all_bodies().size(), _mass(spawner)]
				print("TRAFFIC: ", report)
				if OS.get_environment("TRAFFIC_DEBUG") != "":
					for item in spawner.all_bodies():
						var body := item as RigidBody3D
						var kinds := {}
						for piece in spawner._body_pieces.get(body, []):
							var rec: Dictionary = spawner.record_of(spawner._uid_of(piece))
							var k := "%s/%s" % [rec.get("type", "?"), rec.get("material", "?")]
							kinds[k] = int(kinds.get(k, 0)) + 1
						print("TRAFFIC:   body %.0f kg at %s %s" % [body.mass, str(Origin.to_map(body.global_position).snapped(Vector3.ONE * 0.01)), str(kinds)])
				z += 8.0
		"near", "uturn", "crash":
			Traffic.enabled = true
			Traffic.busy = true
			traffic._clear()
			var spot := Vector3.ZERO
			if mode == "uturn":
				var link: Dictionary = highways.roads[1]
				var picked: Array = Highways.sample(link, 20.0)
				spot = (picked[0] as Vector3) + (picked[2] as Vector3) * (float(link["half"]) + 12.0)
			else:
				var loop: Dictionary = highways.roads[0]
				var near: Array = Highways.nearest(loop, Vector2(2044.0, -6691.0), 4)
				var picked: Array = Highways.sample(loop, float(near[0]))
				spot = (picked[0] as Vector3) + (picked[2] as Vector3) * (float(loop["half"]) + 6.0)
				marks["loop_at"] = float(near[0])
			spot.y = terrain.height_at(spot.x, spot.z) + 1.0
			main._controller.respawn(Origin.to_world(spot), 0.0)
			highways.build_near(spot, 2500.0)
			traffic.adaptive = false
			traffic.log_swaps = true
			if OS.get_environment("TRAFFIC_MAX_REAL") != "":
				traffic.max_real = int(OS.get_environment("TRAFFIC_MAX_REAL"))


func _mass(spawner: Node) -> float:
	var total := 0.0
	for body in spawner.all_bodies():
		total += (body as RigidBody3D).mass
	return total


func _spring_cm(driver: RefCounted, key: String) -> float:
	# How far the spring is squeezed from how it was built, in cm.
	var uid: int = int((driver.model["uids"] as Dictionary).get(key, 0))
	var spawner: Node = driver.spawner
	var record: Dictionary = spawner.record_of(uid)
	if record.is_empty():
		return INF
	var now: float = float(spawner.read_output(uid, "length", 0.0)) * Units.CELL
	var built: float = float((record["size"] as Vector3i).y) * Units.UNIT
	if str(record["type"]) == "wheel_block":
		built = float((record.get("props", {}) as Dictionary).get("spring_length", 1.0)) * Units.CELL
	return (built - now) * 100.0


## Prints each spring's load as it stands now (what make_traffic.py's
## spring loads should be for the car to sit as built).
func _suggest_loads(name: String, driver: RefCounted) -> void:
	var loads := []
	for key in ["spring_FL", "spring_FR", "spring_RL", "spring_RR"]:
		var uid: int = int((driver.model["uids"] as Dictionary).get(key, 0))
		var record: Dictionary = driver.spawner.record_of(uid)
		var props: Dictionary = record.get("props", {})
		var rest := float(props.get("rest_length", 0.0)) * Units.CELL
		var now: float = float(driver.spawner.read_output(uid, "length", 0.0)) * Units.CELL
		loads.append(roundi(float(props.get("stiffness", 0.0)) * (rest - now)))
	print("TRAFFIC: %s spring loads now (N): %s" % [name, str(loads)])


func _run(delta: float) -> bool:
	match mode:
		"models":
			return _run_models()
		"near":
			return _run_near(delta)
		"uturn":
			return _run_uturn()
		"crash":
			delta_now = delta
			return _run_crash()
	return true


## Its own bodies the chassis is touching (a fender on a tyre, say): [text].
func _own_contacts(driver: RefCounted) -> Array:
	var found: Array = []
	var sp: Node = driver.spawner
	var own := {}
	for body in sp.all_bodies():
		own[body] = true
	var state := PhysicsServer3D.body_get_direct_state(driver.chassis.get_rid())
	if state == null:
		return found
	for i in state.get_contact_count():
		var obj := state.get_contact_collider_object(i)
		if not own.has(obj):
			continue
		var kinds := {}
		for piece in sp._body_pieces.get(obj, []):
			kinds[str(sp.record_of(sp._uid_of(piece)).get("type", "?"))] = true
		var local: Vector3 = driver.chassis.global_transform.affine_inverse() * state.get_contact_local_position(i)
		found.append("%s at %s" % [str(kinds.keys()), str(local.snapped(Vector3.ONE * 0.01))])
	return found


func _debug_car(name: String, driver: RefCounted, here: Vector3, nose: Vector3) -> void:
	var sp: Node = driver.spawner
	var rpms := []
	for k in ["motor_FL", "motor_FR", "motor_RL", "motor_RR"]:
		rpms.append(snappedf(float(sp.read_output(driver._uid(k), "shaft_speed", 0.0)), 0.1))
	print("TRAFFIC: dbg %s t %.1f v %.2f rpm %s drive %s brake %s y %.2f touching %s" % [name, clock,
			driver.chassis.linear_velocity.dot(nose), str(rpms),
			str(sp.read_output(driver._uid("drive_RL"), "result", 0.0)), str(sp.read_output(driver._uid("brake_F"), "result", 0.0)),
			here.y, str(_own_contacts(driver))])


func _run_models() -> bool:
	if clock < 3.0:
		return false
	if stage == 0:
		stage = 1
		for item in cars:
			var driver: RefCounted = item[1]
			var chassis: RigidBody3D = driver.chassis
			var up := chassis.global_transform.basis.y.normalized()
			var tilt := rad_to_deg(acos(clampf(up.dot(Vector3.UP), -1.0, 1.0)))
			var springs := "%.1f %.1f %.1f %.1f" % [_spring_cm(driver, "spring_FL"), _spring_cm(driver, "spring_FR"),
					_spring_cm(driver, "spring_RL"), _spring_cm(driver, "spring_RR")]
			_check(tilt < 2.0, "%s stands level (%.1f deg), springs cm from built: %s" % [item[0], tilt, springs])
			_suggest_loads(item[0], driver)
			var touching := _own_contacts(driver)
			_check(touching.is_empty(), "%s: the body touches none of its own wheels or uprights %s" % [item[0], str(touching)])
			var wheels_on := 0
			for key in ["wheel_FL", "wheel_FR", "wheel_RL", "wheel_RR"]:
				var wheel_uid := int((driver.model["uids"] as Dictionary).get(key, 0))
				if wheel_uid != 0 and not driver.spawner.is_dead(wheel_uid):
					wheels_on += 1
			_check(wheels_on == 4, "%s holds together (all four wheels on, %d bodies)" % [item[0], driver.spawner.all_bodies().size()])
			marks[item[0]] = Origin.to_map(chassis.global_position)
	if clock < 9.0:
		# Down the pad at up to 14 m/s, straight.
		for item in cars:
			var driver: RefCounted = item[1]
			var here := Origin.to_map(driver.chassis.global_position)
			var start: Vector3 = marks[item[0]]
			var aim := Vector3(here.x + 20.0, here.y, start.z)
			var nose: Vector3 = driver.chassis.global_transform.basis.x
			driver._steer(here, nose, aim, driver.chassis.linear_velocity.dot(nose))
			driver._pedals(driver.chassis.linear_velocity.dot(nose), 14.0 if clock < 7.0 else 0.0)
			if OS.get_environment("TRAFFIC_DEBUG") != "" and int(clock * 60.0) % 30 == 0:
				_debug_car(item[0], driver, here, nose)
		return false
	if stage == 1:
		stage = 2
		for item in cars:
			var driver: RefCounted = item[1]
			var here := Origin.to_map(driver.chassis.global_position)
			var start: Vector3 = marks[item[0]]
			var nose: Vector3 = driver.chassis.global_transform.basis.x
			var v: float = driver.chassis.linear_velocity.length()
			_check(here.x - start.x > 15.0 and absf(here.z - start.z) < 1.5,
					"%s drove %.0f m down the pad, %.1f m off its line, %.1f m/s now" % [item[0], here.x - start.x, here.z - start.z, v])
			_check(absf(nose.z) < 0.1, "%s points straight (%.1f deg)" % [item[0], rad_to_deg(asin(clampf(nose.z, -1, 1)))])
	return true


func _run_near(delta: float) -> bool:
	var real := 0
	for item in traffic._fast:
		var car: Dictionary = item
		if not car.has("driver"):
			continue
		real += 1
		var key := "lane%d" % int(car["id"])
		var lane := "%d/%d/%d" % [int(car["road"]), int(car["way"]), int(car["lane"])]
		if str(marks.get(key, "")) != lane or car.has("path"):
			marks[key] = lane
			marks[key + "t"] = 0.0
		marks[key + "t"] = float(marks[key + "t"]) + delta
		if float(marks[key + "t"]) > 5.0:
			var off := absf(float(car["lateral"]) - highways.lane_offset(int(car["lane"])))
			marks["worst_lane"] = maxf(float(marks.get("worst_lane", 0.0)), off)
			marks["lane_sum"] = float(marks.get("lane_sum", 0.0)) + off
			marks["lane_n"] = int(marks.get("lane_n", 0)) + 1
			var driver: RefCounted = car["driver"]
			var speed: float = driver.chassis.linear_velocity.length()
			marks["speed_sum"] = float(marks.get("speed_sum", 0.0)) + absf(speed - float(car["target"]))
	marks["most_real"] = maxi(int(marks.get("most_real", 0)), real)
	marks["ticks"] = int(marks.get("ticks", 0)) + 1
	# The physics tick's cost, with no real cars and with six or more.
	var cost := Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
	var bucket := "many" if real >= 6 else ("none" if traffic.max_real == 0 else "")
	if clock > 15.0 and not marks.has("profiling"):
		marks["profiling"] = true
		Profiler.on = true
		Profiler.take()
		marks["prof_from"] = Engine.get_physics_frames()
	if bucket != "" and clock > 15.0:
		marks[bucket + "_ms"] = float(marks.get(bucket + "_ms", 0.0)) + cost
		marks[bucket + "_n"] = int(marks.get(bucket + "_n", 0)) + 1
	if int(marks["ticks"]) % 600 == 0:
		print("TRAFFIC: t %.0f: %d highway cars, %d real, %d wrecks, %d fleet traffic" % [clock, traffic._fast.size(), real,
				traffic._wrecks.size(), fleet.traffic.size()])
	if clock < 80.0:
		return false
	_check(int(marks["most_real"]) >= 4, "cars near you are real (up to %d at once)" % int(marks["most_real"]))
	_check(traffic._wrecks.is_empty(), "none crashed on their own (%d wrecks)" % traffic._wrecks.size())
	for item in traffic._wrecks:
		print("TRAFFIC:   wrecked: ", (item["driver"] as RefCounted).why)
	var n := maxi(int(marks.get("lane_n", 0)), 1)
	_check(float(marks.get("worst_lane", 0.0)) < 1.2 and int(marks.get("lane_n", 0)) > 600,
			"real cars keep to their lanes: %.2f m out on average, worst %.2f m (%d samples)" % [float(marks.get("lane_sum", 0.0)) / n,
			float(marks.get("worst_lane", 0.0)), int(marks.get("lane_n", 0))])
	_check(float(marks.get("speed_sum", 0.0)) / n < 2.0, "and their speeds: %.1f m/s off on average" % (float(marks.get("speed_sum", 0.0)) / n))
	_check(fleet.traffic.size() == _real_now() + traffic._wrecks.size(), "every real car is the fleet's (%d)" % fleet.traffic.size())
	var totals: Dictionary = Profiler.take()
	marks["prof_ticks"] = Engine.get_physics_frames() - int(marks["prof_from"])
	print("TRAFFIC: %d physics ticks in %.0f s of frames" % [int(marks["prof_ticks"]), clock - 15.0])
	var names := totals.keys()
	names.sort_custom(func(a, b): return int(totals[a]) > int(totals[b]))
	for name in names.slice(0, 16):
		print("TRAFFIC:   %s: %.3f ms a tick" % [name, float(totals[name]) / 1000.0 / maxi(int(marks["prof_ticks"]), 1)])
	print("TRAFFIC: physics tick %.2f ms with no real cars, %.2f ms with 6-8; slowest swap %.1f ms" % [
			float(marks.get("none_ms", 0.0)) / maxi(int(marks.get("none_n", 0)), 1),
			float(marks.get("many_ms", 0.0)) / maxi(int(marks.get("many_n", 0)), 1), traffic.slowest_swap / 1000.0])
	return true


func _real_now() -> int:
	var n := 0
	for item in traffic._fast:
		if (item as Dictionary).has("driver"):
			n += 1
	return n


func _run_uturn() -> bool:
	for item in traffic._fast:
		var car: Dictionary = item
		if car.has("path") and int(car["road"]) == 1 and int(car["way"]) == -1:
			var id := "car%d" % int(car["id"])
			if not marks.has(id):
				marks[id] = true
				marks["turns"] = int(marks.get("turns", 0)) + 1
				if car.has("driver"):
					marks["real_turns"] = int(marks.get("real_turns", 0)) + 1
	if clock < 150.0:
		return false
	for item in traffic._fast:
		var car: Dictionary = item
		if int(car["road"]) == 1 and (float(car["at"]) < 120.0 or car.has("path")):
			var extra := ""
			if car.has("driver"):
				var driver: RefCounted = car["driver"]
				extra = " real at %s v %.1f idx %d" % [str(Origin.to_map(driver.chassis.global_position).snapped(Vector3.ONE * 0.1)),
						driver.chassis.linear_velocity.length(), driver._path_index]
			print("TRAFFIC:   #%d way %d lane %d at %.1f speed %.1f target %.1f%s%s%s" % [int(car["id"]), int(car["way"]),
					int(car["lane"]), float(car["at"]), float(car["speed"]), float(car["target"]),
					" HOLD" if car.has("hold") else "", " PATH %.0f/%.0f" % [float(car.get("path_s", 0.0)), float(car.get("path_length", 0.0))] if car.has("path") else "", extra])
	_check(int(marks.get("turns", 0)) >= 3, "cars turn round at the island end (%d)" % int(marks.get("turns", 0)))
	_check(int(marks.get("real_turns", 0)) >= 1, "real ones too (%d)" % int(marks.get("real_turns", 0)))
	_check(traffic._wrecks.is_empty(), "none crashed (%d wrecks)" % traffic._wrecks.size())
	for item in traffic._wrecks:
		print("TRAFFIC:   wrecked: ", (item["driver"] as RefCounted).why)
	return true


var delta_now := 0.0


func _run_crash() -> bool:
	if stage == 0:
		# Wait for a real car near you, then load the Viper behind it.
		if clock < 12.0:
			return false
		var target: Dictionary = {}
		for item in traffic._fast:
			var car: Dictionary = item
			if car.has("driver") and not car.has("path") and not bool(car["lorry"]) \
					and traffic._room_at(int(car["road"]), int(car["way"]), int(car["lane"]),
						float(car["at"]) - float(car["way"]) * 35.0, 30.0, 40.0, car):
				target = car
				break
		if target.is_empty():
			if clock > 60.0:
				_check(false, "a real car came by to crash into")
				return true
			return false
		marks["target"] = target
		var driver: RefCounted = target["driver"]
		marks["parts_before"] = driver.spawner.live_parts().size()
		var grid: Node3D = main.get_node("BuildGrid")
		DirAccess.copy_absolute(ProjectSettings.globalize_path("res://saves/Dodge Viper.json"), SaveManager.path_for("_crash_viper"))
		SaveManager.load_build(grid, "_crash_viper")
		DirAccess.remove_absolute(SaveManager.path_for("_crash_viper"))
		main.get_node("BuildController").toggle_spawn()
		var spawner: Node = main.get_node("Spawner")
		var chassis: RigidBody3D = spawner.heaviest_body()
		# Straight behind it, along its nose, on the road.
		var hit_chassis: RigidBody3D = (target["driver"] as RefCounted).chassis
		var along: Vector3 = hit_chassis.global_transform.basis.x
		along.y = 0.0
		along = along.normalized()
		var spot := Origin.to_map(hit_chassis.global_position) - along * 35.0
		spot.y = float(Highways.sample(highways.roads[int(target["road"])], float(target["at"]) - float(target["way"]) * 35.0)[0].y)
		var basis := Basis(along, Vector3.UP, along.cross(Vector3.UP).normalized())
		var now := Transform3D(chassis.global_transform.basis, chassis.global_position)
		var want := Transform3D(basis, Origin.to_world(spot + Vector3(0.0, 0.62, 0.0)))
		spawner.teleport(want * now.affine_inverse())
		var speed := float(target["speed"]) + 35.0
		for body in spawner.all_bodies():
			(body as RigidBody3D).linear_velocity = along * speed
			(body as RigidBody3D).angular_velocity = Vector3.ZERO
		marks["hit_at"] = clock
		stage = 1
		print("TRAFFIC: the Viper at %.0f m/s, %.0f m behind a %s going %.0f m/s" % [speed, 35.0, target["model"], float(target["speed"])])
		marks["viper"] = chassis
		return false
	if clock < float(marks["hit_at"]) + 8.0:
		var viper: RigidBody3D = marks["viper"]
		var hit: RefCounted = (marks["target"] as Dictionary)["driver"]
		# Kept pointed at it until just before the hit (the road curves).
		if is_instance_valid(viper) and is_instance_valid(hit.chassis) and viper.global_position.distance_to(hit.chassis.global_position) > 7.0 \
				and not marks.has("let_go"):
			var to: Vector3 = hit.chassis.global_position - viper.global_position
			to.y = 0.0
			var speed: float = hit.chassis.linear_velocity.length() + 35.0
			for body in main.get_node("Spawner").all_bodies():
				var rb := body as RigidBody3D
				rb.linear_velocity = Vector3(to.normalized().x * speed, rb.linear_velocity.y, to.normalized().z * speed)
		elif is_instance_valid(viper):
			marks["let_go"] = true
		if is_instance_valid(viper) and is_instance_valid(hit.chassis) and int(clock * 8.0) != int((clock - delta_now) * 8.0):
			print("TRAFFIC: t %.2f viper %.1f m/s, %.1f m from it (%.1f m/s)" % [clock, viper.linear_velocity.length(),
					viper.global_position.distance_to(hit.chassis.global_position), hit.chassis.linear_velocity.length()])
		return false
	var target: Dictionary = marks["target"]
	var driver: RefCounted = target["driver"]
	var lost: int = int(marks["parts_before"]) - (driver.spawner.live_parts().size() if is_instance_valid(driver.spawner) else 0)
	_check(lost > 0 or bool(driver.wrecked), "the car it hit broke: %d parts gone, %s" % [lost, driver.why if driver.wrecked else "not wrecked"])
	return true
