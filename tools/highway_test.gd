extends SceneTree
## Headless test of the highways and their traffic.
##     godot --headless --path . -s tools/highway_test.gd
## The baked road (lengths, grades, curves, crests, ground never through the
## road, bridge clearances, the junction), the solid surface, a fast drive
## along it (does anything launch you or snag?), and the traffic (lanes,
## gaps, passing, the Wild Horse junction).

const Origin = preload("res://scripts/origin.gd")
const MapInfo = preload("res://scripts/map_info.gd")
const Units = preload("res://scripts/units.gd")
const Highways = preload("res://scripts/highways.gd")
const Traffic = preload("res://scripts/traffic.gd")

var main: Node = null
var highways: Node = null
var traffic: Node = null
var terrain: Node = null
var frame := 0
var failures := 0
var stage := ""
var ticks := 0
# The drive.
var probe: RigidBody3D = null
var drive_road: Dictionary = {}
var drive_at := 0.0
var drive_end := 0.0
var drive_speed := 0.0
var drive_way := 1
var drive_lateral := 0.0
var worst_above := 0.0
var worst_below := 0.0
var air_ticks := 0
var longest_air := 0
var bumps := 0
var last_vy := 0.0
# The traffic.
var most_cars := 0
var lane_changes := 0
var overlaps := 0
var turned := 0
var joined := 0
var lanes_seen: Dictionary = {}
var last_lane: Dictionary = {}
var last_road: Dictionary = {}
var slowest := INF
var stopped_ticks := 0


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	physics_frame.connect(_tick)


func _check(ok: bool, text: String) -> void:
	print("HIGHWAY: ", "ok    " if ok else "FAIL  ", text)
	if not ok:
		failures += 1


func _process(_delta: float) -> bool:
	frame += 1
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame == 8:
		terrain = main.get_node("Terrain")
		highways = terrain.highways
		traffic = main.get_node("Traffic")
		var only := OS.get_cmdline_user_args()
		if only.has("traffic"):
			_start_traffic(0)
		elif only.has("drive"):
			_start_drive(0)
		else:
			_data_checks()
			_surface_checks()
			_start_drive(0)
	return stage == "done"


# --- The baked road -------------------------------------------------------------------

func _data_checks() -> void:
	# The lake loop, the Wild Horse link and (Build 46) US 93 north to Whitefish.
	_check(highways.roads.size() == 3 and str((highways.roads[2] as Dictionary)["name"]) == "US 93 north",
			"three highways: %d" % highways.roads.size())
	var loop: Dictionary = highways.roads[0]
	var link: Dictionary = highways.roads[1]
	_check(bool(loop["closed"]) and Highways.length_of(loop) > 125000.0 and Highways.length_of(loop) < 150000.0,
			"the loop goes all the way round: %.1f km" % (Highways.length_of(loop) / 1000.0))
	_check(int(loop["lanes"]) == 4, "four lanes each way on the loop")
	_check(Highways.length_of(link) > 2000.0 and Highways.length_of(link) < 3500.0,
			"the Wild Horse link: %.2f km" % (Highways.length_of(link) / 1000.0))
	for road in highways.roads:
		var r: Dictionary = road
		var points: PackedVector3Array = r["points"]
		var step: float = r["step"]
		var count := Highways.segment_count(r)
		var steepest := 0.0
		var crest := INF
		var dip := INF
		var tightest := INF
		for i in count:
			var a := points[Highways._index(r, i - 1)]
			var b := points[Highways._index(r, i)]
			var c := points[Highways._index(r, i + 1)]
			steepest = maxf(steepest, absf(c.y - b.y) / step)
			if r["closed"] or (i > 0 and i < count - 1):
				var bend := (c.y - 2.0 * b.y + a.y) / (step * step)
				if bend < 0.0:
					crest = minf(crest, -1.0 / bend)
				elif bend > 0.0:
					dip = minf(dip, 1.0 / bend)
				var u := Vector2(b.x - a.x, b.z - a.z)
				var v := Vector2(c.x - b.x, c.z - b.z)
				var turn := absf(u.angle_to(v))
				if turn > 0.00001:
					tightest = minf(tightest, step / turn)
		_check(steepest <= 0.062, "%s: steepest grade %.1f %%" % [r["name"], steepest * 100.0])
		_check(crest >= 1500.0, "%s: tightest crest %.0f m (a car at 90 m/s stays down over anything above 830 m)" % [r["name"], crest])
		_check(dip >= 1200.0, "%s: tightest dip %.0f m" % [r["name"], dip])
		_check(tightest >= 230.0, "%s: tightest curve %.0f m radius" % [r["name"], tightest])
	# The bridges: room underneath.
	for road in highways.roads:
		var r: Dictionary = road
		var points: PackedVector3Array = r["points"]
		for item in r["bridges"]:
			var span: Dictionary = item
			if str(span["style"]) != "cable":
				continue
			var towers: Array = span["towers"]
			var lowest := INF
			for i in range(int(towers[0]), int(towers[1]) + 1):
				lowest = minf(lowest, points[Highways._index(r, i)].y)
			var wanted := 50.0 if str(span["name"]).begins_with("Wild") else 14.0
			_check(lowest - MapInfo.LAKE_Y >= wanted, "%s: %.0f m clear above the lake between the towers" % [
					span["name"], lowest - MapInfo.LAKE_Y])
	# The junction: the link ends on the loop's edge.
	var junction: Dictionary = (loop["junctions"] as Array)[0]
	var at: Array = Highways.sample(loop, float(junction["at"]) * float(loop["step"]))
	var edge: Vector3 = (at[0] as Vector3) + (at[2] as Vector3) * float(junction["side"]) * float(loop["half"])
	var link_points: PackedVector3Array = link["points"]
	var end := link_points[link_points.size() - 1]
	_check(Vector2(end.x, end.z).distance_to(Vector2(edge.x, edge.z)) < 2.0 and absf(end.y - edge.y) < 0.3,
			"the link meets the loop's edge (%.1f m off, %.2f m up)" % [Vector2(end.x, end.z).distance_to(Vector2(edge.x, edge.z)), end.y - edge.y])
	var start := link_points[0]
	_check(absf(start.y) < 0.05 and start.x > 128.0, "the link starts beside the pad, level with it")
	# Fuel stations and race organisers stand off the road, not on it.
	var spots: Array = []
	for item in main.get_node("Fuel").stations:
		spots.append([str((item as Dictionary)["name"]), (item as Dictionary)["at"]])
	for item in main.get_node("Races")._hosts:
		if not ((item as Dictionary)["car"] as Array).is_empty():
			spots.append([str((item as Dictionary)["name"]), (item as Dictionary)["at"]])
	var on_road: Array = []
	for item in spots:
		var spot: Vector3 = item[1]
		for road in highways.roads:
			var found: Array = Highways.nearest(road, Vector2(spot.x, spot.z))
			if float(found[1]) < float((road as Dictionary)["half"]) + 1.0:
				on_road.append(item[0])
	_check(on_road.is_empty(), "fuel stations and race organisers off the road (%d checked; on it: %s)" % [spots.size(), str(on_road)])


## Nowhere does the ground come up through the road.
func _surface_checks() -> void:
	for road in highways.roads:
		var r: Dictionary = road
		var points: PackedVector3Array = r["points"]
		var rights: PackedVector3Array = r["rights"]
		var bridge: PackedByteArray = r["bridge"]
		var half: float = r["half"]
		var worst := -INF
		var where := Vector3.ZERO
		var through := 0
		for i in points.size():
			if bridge[i]:
				continue
			for share in [-0.97, -0.5, 0.0, 0.5, 0.97]:
				var p := points[i] + rights[i] * half * float(share)
				var ground: float = terrain.height_at(p.x, p.z)
				var above := ground - points[i].y
				if above > worst:
					worst = above
					where = p
				if above > -0.02:
					through += 1
		_check(through == 0, "%s: ground under the road everywhere (closest %.2f m under, at %s; %d places through)" % [
				r["name"], -worst, where.snapped(Vector3.ONE), through])


# --- The drive --------------------------------------------------------------------------

## A ball sent along a lane at speed: it should stay on the road.
func _start_drive(which: int) -> void:
	if probe != null:
		probe.queue_free()
	var loop: Dictionary = highways.roads[0]
	var link: Dictionary = highways.roads[1]
	match which:
		0:
			# The loop's hilliest 5 km, at 90 m/s.
			var points: PackedVector3Array = loop["points"]
			var step: float = loop["step"]
			var best := 0.0
			var best_at := 0
			var window := int(5000.0 / step)
			for i in range(0, points.size() - window, 50):
				var climb := 0.0
				for k in range(i, i + window, 10):
					climb += absf(points[k + 10].y - points[k].y)
				if climb > best:
					best = climb
					best_at = i
			drive_road = loop
			drive_at = float(best_at) * step
			drive_end = drive_at + 5000.0
			drive_speed = 90.0
			drive_way = 1
			drive_lateral = highways.lane_offset(0)
			print("HIGHWAY: driving the hilliest 5 km (%.0f m of climbing and descending) at 90 m/s" % best)
		1:
			# Over the Wild Horse bridge from the pad, at 75 m/s.
			drive_road = link
			drive_at = 20.0
			drive_end = Highways.length_of(link) - 30.0
			drive_speed = 75.0
			drive_way = 1
			drive_lateral = highways.lane_offset(1)
			print("HIGHWAY: driving over the Wild Horse bridge at 75 m/s")
		2:
			# Back over the Polson bridge, the other way, in the outside lane.
			var span: Dictionary = {}
			for item in loop["bridges"]:
				if str((item as Dictionary)["name"]).begins_with("Polson"):
					span = item
			drive_road = loop
			drive_at = (float(span["last"]) + 80.0) * float(loop["step"])
			drive_end = drive_at - 1600.0
			drive_speed = 80.0
			drive_way = -1
			drive_lateral = highways.lane_offset(3)
			print("HIGHWAY: driving over the Polson bridge at 80 m/s")
	worst_above = 0.0
	worst_below = 0.0
	air_ticks = 0
	longest_air = 0
	bumps = 0
	ticks = 0
	var place := _lane_point(drive_at)
	highways.build_near(place, 1200.0)
	main._controller.respawn(Origin.to_world(place + Vector3(30.0, 3.0, 0.0)), 0.0)
	probe = RigidBody3D.new()
	probe.mass = 1500.0
	probe.collision_layer = Units.LAYER_BODIES
	probe.collision_mask = Units.LAYER_WORLD
	probe.continuous_cd = true
	var material := PhysicsMaterial.new()
	material.friction = 0.0
	material.bounce = 0.0
	probe.physics_material_override = material
	var shape := SphereShape3D.new()
	shape.radius = 0.6
	var collider := CollisionShape3D.new()
	collider.shape = shape
	probe.add_child(collider)
	main.add_child(probe)   # so it moves with the world when it re-centres
	probe.global_position = Origin.to_world(place + Vector3(0.0, 0.62, 0.0))
	stage = "drive%d" % which


func _lane_point(at: float) -> Vector3:
	var picked: Array = Highways.sample(drive_road, at)
	return (picked[0] as Vector3) + (picked[2] as Vector3) * float(drive_way) * drive_lateral


func _tick() -> void:
	if stage.begins_with("drive"):
		_drive_tick()
	elif stage.begins_with("traffic"):
		_traffic_tick()


func _drive_tick() -> void:
	ticks += 1
	var delta := 1.0 / float(Engine.physics_ticks_per_second)
	var here := Origin.to_map(probe.global_position)
	# Where along the road it really is: from where it should be, along the road.
	var picked: Array = Highways.sample(drive_road, drive_at)
	var along := Vector3(here.x - (picked[0] as Vector3).x, 0.0, here.z - (picked[0] as Vector3).z).dot(picked[1] as Vector3)
	var road_point := _lane_point(drive_at + along)
	drive_at += float(drive_way) * drive_speed * delta
	var aim := _lane_point(drive_at + float(drive_way) * 20.0)
	var flat := Vector3(aim.x - here.x, 0.0, aim.z - here.z).normalized()
	var vy := probe.linear_velocity.y
	probe.linear_velocity = flat * drive_speed + Vector3(0.0, vy, 0.0)
	var above := here.y - 0.6 - road_point.y
	if ticks > 30:
		worst_above = maxf(worst_above, above)
		worst_below = minf(worst_below, above)
		if above > 0.25:
			air_ticks += 1
			longest_air = maxi(longest_air, air_ticks)
		else:
			air_ticks = 0
		if absf(vy - last_vy) > 2.0:
			bumps += 1
			if bumps <= 8:
				var i := int(drive_at / float(drive_road["step"]))
				print("HIGHWAY:   jolt at point %d (%d into its stretch%s): up %.1f -> %.1f m/s, %.2f m off the road" % [
						i, posmod(i, Highways.CHUNK), ", on a bridge" if (drive_road["bridge"] as PackedByteArray)[Highways._index(drive_road, i)] else "",
						last_vy, vy, above])
	last_vy = vy
	if ticks % 60 == 0:
		highways.build_near(here, 900.0)
	if ticks % 240 == 0:
		# Keep the camera (you) near, as when you drive it.
		main._controller.respawn(Origin.to_world(here + Vector3(0.0, 60.0, 0.0)), 0.0)
	if (drive_at - drive_end) * float(drive_way) >= 0.0 or above < -3.0 or above > 30.0:
		var name := stage
		_check(above >= -3.0, "%s: stayed on the road (fell %.1f m below it)" % [name, -minf(above, 0.0)])
		_check(longest_air < 24, "%s: never in the air more than 0.1 s (longest %.2f s, highest %.2f m)" % [
				name, float(longest_air) / 240.0, worst_above])
		_check(bumps == 0, "%s: no jolts (%d sudden changes in vertical speed)" % [name, bumps])
		_check(worst_below > -0.15, "%s: never sank into the surface (%.2f m)" % [name, worst_below])
		match stage:
			"drive0":
				_start_drive(1)
			"drive1":
				_start_drive(2)
			_:
				probe.queue_free()
				probe = null
				_start_traffic(0)


# --- The traffic ------------------------------------------------------------------------

func _start_traffic(which: int) -> void:
	var loop: Dictionary = highways.roads[0]
	Traffic.enabled = true
	Traffic.busy = true
	traffic._clear()
	var spot: Vector3
	if which == 0:
		var near: Array = Highways.nearest(loop, Vector2(2044.0, -6691.0), 4)
		var picked: Array = Highways.sample(loop, float(near[0]))
		spot = (picked[0] as Vector3) + (picked[2] as Vector3) * (float(loop["half"]) + 6.0)
	else:
		var junction: Dictionary = (loop["junctions"] as Array)[0]
		var picked: Array = Highways.sample(loop, float(junction["at"]) * float(loop["step"]))
		spot = (picked[0] as Vector3) - (picked[2] as Vector3) * float(junction["side"]) * (float(loop["half"]) + 8.0)
	spot.y = terrain.height_at(spot.x, spot.z) + 1.0
	main._controller.respawn(Origin.to_world(spot), 0.0)
	highways.build_near(spot, 2500.0)
	ticks = 0
	most_cars = 0
	lane_changes = 0
	overlaps = 0
	turned = 0
	joined = 0
	last_lane.clear()
	last_road.clear()
	stopped_ticks = 0
	stage = "traffic%d" % which


func _traffic_tick() -> void:
	ticks += 1
	var cars: Array = traffic._fast
	most_cars = maxi(most_cars, cars.size())
	if ticks % 24 == 0:
		# Bumper to bumper in the same lane? Lane changes, turns.
		for a in cars.size():
			var car: Dictionary = cars[a]
			var id: int = (car["body"] as Node).get_instance_id()
			if last_lane.has(id) and int(last_road[id]) == int(car["road"]) and int(last_lane[id]) != int(car["lane"]):
				lane_changes += 1
			if last_road.has(id) and int(last_road[id]) != int(car["road"]):
				if int(car["road"]) == 1:
					turned += 1
				else:
					joined += 1
			last_lane[id] = car["lane"]
			last_road[id] = car["road"]
			if float(car["speed"]) < 1.0:
				stopped_ticks += 1
			for b in range(a + 1, cars.size()):
				var other: Dictionary = cars[b]
				if int(other["road"]) != int(car["road"]) or int(other["way"]) != int(car["way"]):
					continue
				if car.has("path") or other.has("path"):
					continue   # turning: off its lane, along a curve
				var road: Dictionary = highways.roads[int(car["road"])]
				var gap := float(other["at"]) - float(car["at"])
				if road["closed"]:
					gap = wrapf(gap, -Highways.length_of(road) * 0.5, Highways.length_of(road) * 0.5)
				if absf(float(car["lateral"]) - float(other["lateral"])) < 1.8 \
						and absf(gap) < (float(car["length"]) + float(other["length"])) * 0.5 - 0.5:
					overlaps += 1
					if overlaps <= 4:
						print("HIGHWAY:   two in one place: road %d way %d, lanes %d/%d, laterals %.1f/%.1f, gap %.1f m, at %.0f, speeds %.0f/%.0f, lorries %s/%s, real %s/%s" % [
								int(car["road"]), int(car["way"]), int(car["lane"]), int(other["lane"]), float(car["lateral"]),
								float(other["lateral"]), gap, float(car["at"]), float(car["speed"]), float(other["speed"]), car["lorry"], other["lorry"],
								car.has("driver"), other.has("driver")])
	var seconds := 35.0 if stage == "traffic0" else 60.0
	if ticks >= int(seconds * 240.0):
		if stage == "traffic0":
			_check(most_cars >= 60, "high traffic: up to %d cars and lorries" % most_cars)
			_check(lane_changes >= 10, "they change lanes (%d times in %.0f s)" % [lane_changes, seconds])
			_check(overlaps == 0, "never two in the same place (%d)" % overlaps)
			var on_road := 0
			for item in cars:
				var car: Dictionary = item
				var road: Dictionary = highways.roads[int(car["road"])]
				var picked: Array = Highways.sample(road, float(car["at"]))
				var body_at := Origin.to_map((car["body"] as Node3D).global_position)
				var above := body_at.y - (picked[0] as Vector3).y
				# A stand-in sits on the road; a real car's middle rides on its springs.
				if (absf(above) < 0.3) if not car.has("driver") else (above > 0.2 and above < 1.8):
					on_road += 1
				else:
					print("HIGHWAY:   off the surface: %.2f m%s" % [above, " (real)" if car.has("driver") else ""])
			_check(on_road == cars.size(), "all %d on the road surface (%d)" % [cars.size(), on_road])
			var started := Time.get_ticks_usec()
			for round in 10:
				traffic._think()
			var think_ms := float(Time.get_ticks_usec() - started) / 10000.0
			started = Time.get_ticks_usec()
			for item in cars:
				traffic._place_fast(item)
			var place_ms := float(Time.get_ticks_usec() - started) / 1000.0
			print("HIGHWAY: with %d cars: each round of decisions takes %.2f ms (10 a second), moving them all %.2f ms (near ones every other step)" % [
					cars.size(), think_ms, place_ms])
			_start_traffic(1)
		else:
			_check(turned + joined >= 2, "at the Wild Horse junction: %d turned off for the island, %d came onto the loop" % [turned, joined])
			_check(overlaps == 0, "never two in the same place (%d)" % overlaps)
			print("HIGHWAY: %d failures" % failures)
			stage = "done"
