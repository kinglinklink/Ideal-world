extends RefCounted
## Drives one highway car that has been spawned as a real build (see
## traffic_cars.gd), the way the rail cars' driver in traffic.gd decides:
## that sets its lane and the speed it wants (car["lane"], car["target"]),
## and this steers and works the pedals to get there.
##
## Steering: it aims at the middle of its lane a second or so ahead and
## turns the wheels by the angle that would arc it there, never more than
## an ordinary driver would turn at that speed. Pedals: gas toward the speed
## it wants, held to the car's power, eased off a spinning axle; brakes when
## too fast, eased off an axle about to lock. Through a turn (a U-turn, onto
## or off the bridge road) it follows car["path"] instead of a lane.
##
## Each tick it writes what it measured back into the car (where along the
## road it is, how far across, how fast) for the other drivers to see. When
## the car is wrecked (on its side or roof, a wheel gone, spun round, off
## the road) it lets go: brakes on, and it is a wreck in the road.

const Origin = preload("res://scripts/origin.gd")
const Highways = preload("res://scripts/highways.gd")

const GRIP := 6.0          # m/s²: the hardest turn it asks for (an ordinary driver)
const LOOK := 1.1          # seconds ahead it aims
const SPIN := 0.1          # a driven wheel turning this share faster than the car (and 1.5 m/s) is spinning
const LOCK := 0.15         # a braked wheel this share slower than the car (and 1 m/s) is locking

var spawner: Node3D = null
var model: Dictionary = {}    # traffic_cars.gd's entry for the car's kind
var car: Dictionary = {}      # traffic.gd's car
var chassis: RigidBody3D = null
var wrecked := false
var why := ""                 # what wrecked it
var _upset := 0.0             # seconds tipped over
var _off := 0.0               # seconds off the road
var _turned := 0.0            # seconds facing well away from its way
var _path_index := 0
var trail: Array = []         # the last few seconds, for tests (if keep_trail)
var keep_trail := false
var _trail_wait := 0.0


## Takes over a freshly spawned car going `speed` m/s along its nose.
func start(the_spawner: Node3D, the_model: Dictionary, the_car: Dictionary, speed: float) -> void:
	spawner = the_spawner
	model = the_model
	car = the_car
	chassis = spawner.heaviest_body()
	if chassis == null:
		wrecked = true
		return
	var ahead := _nose()
	var radius := float(model["tyre_d"]) * 0.5
	var spin := -chassis.global_transform.basis.z.normalized() * (speed / radius)
	var wheels := {}
	for key in ["wheel_FL", "wheel_FR", "wheel_RL", "wheel_RR"]:
		var place: Array = spawner.part_place(_uid(key))
		if place.size() > 1 and place[1] != null and place[1] != chassis:
			wheels[place[1]] = true   # a wheel block's is the chassis: it spins below
	for item in spawner.all_bodies():
		var body: RigidBody3D = item
		body.linear_velocity = ahead * speed
		body.angular_velocity = spin if wheels.has(body) else Vector3.ZERO
		body.set_meta("traffic", true)
	spawner.match_wheel_spin()   # wheel blocks (Build 82) roll at the car's speed
	car["body"] = chassis


## One tick. False once the car is gone altogether (all its bodies).
func drive(delta: float, highways: Node) -> bool:
	if spawner == null or not is_instance_valid(chassis) or not chassis.is_inside_tree():
		return false
	if wrecked:
		return true
	var here := Origin.to_map(chassis.global_position)
	var nose := _nose()
	var speed := chassis.linear_velocity.dot(nose)
	car["speed"] = speed
	var road: Dictionary = highways.roads[int(car["road"])]
	var way: int = car["way"]
	var aim := Vector3.ZERO
	var want: float = car["target"]
	var path: PackedVector3Array = car.get("path", PackedVector3Array())
	if not path.is_empty():
		var reach := maxf(6.0, absf(speed) * 0.9)
		aim = _along_path(path, Vector2(here.x, here.z), reach)
		want = minf(want, float(car.get("path_speed", 8.0)))
		car["path_at"] = float(_path_index)
	else:
		var placed := _project(road, float(car["at"]), Vector2(here.x, here.z))
		car["at"] = placed[0]
		car["lateral"] = float(placed[1]) * float(way)
		var reach := maxf(14.0, absf(speed) * LOOK)
		var ahead_on: Array = Highways.sample(road, float(car["at"]) + float(way) * reach)
		aim = (ahead_on[0] as Vector3) + (ahead_on[2] as Vector3) * (float(way) * highways.lane_offset(int(car["lane"])))
		var road_dir := (ahead_on[1] as Vector3) * float(way)
		if Vector2(nose.x, nose.z).normalized().dot(Vector2(road_dir.x, road_dir.z).normalized()) < 0.35:
			_turned += delta
		else:
			_turned = 0.0
		var half: float = road.get("half", 18.0)
		_off = _off + delta if absf(float(placed[1])) > half + 3.0 else 0.0
	if keep_trail:
		_trail_wait -= delta
		if _trail_wait <= 0.0:
			_trail_wait = 0.5
			trail.append("road %d way %d lane %d at %.1f lat %.1f v %.1f want %.1f%s here %s aim %s" % [int(car["road"]), way,
					int(car["lane"]), float(car["at"]), float(car["lateral"]), speed, want,
					" path %d/%d" % [_path_index, path.size()] if not path.is_empty() else "",
					str(Vector2(here.x, here.z).snapped(Vector2.ONE * 0.1)), str(Vector2(aim.x, aim.z).snapped(Vector2.ONE * 0.1))])
			if trail.size() > 12:
				trail.pop_front()
	if _check_wrecked(delta):
		return true
	_steer(here, nose, aim, speed)
	_pedals(speed, want)
	return true


## Lets go of a car (it is a wreck now, or is going back on its rails).
func let_go() -> void:
	if spawner == null:
		return
	for key in ["drive_FL", "drive_FR", "drive_RL", "drive_RR"]:
		_write(key, 0.0)
	_write("brake_F", 0.6)
	_write("brake_R", 0.6)
	_write("steer", 0.0)
	for item in spawner.all_bodies():
		var body: RigidBody3D = item
		if body.has_meta("traffic"):
			body.remove_meta("traffic")


## The car's place along its road and across it, measured now: [metres
## along, metres right of the middle (the road's right)].
func where_on(road: Dictionary) -> Array:
	var here := Origin.to_map(chassis.global_position)
	return _project(road, float(car["at"]), Vector2(here.x, here.z))


func _check_wrecked(delta: float) -> bool:
	var up := chassis.global_transform.basis.y.normalized()
	_upset = _upset + delta if up.dot(Vector3.UP) < 0.6 else 0.0
	var reason := ""
	if _upset > 1.2:
		reason = "rolled over"
	elif _turned > 2.0:
		reason = "spun round"
	elif _off > 3.0:
		reason = "off the road"
	else:
		for key in ["wheel_FL", "wheel_FR", "wheel_RL", "wheel_RR", "servo_L", "servo_R"]:
			if spawner.is_dead(_uid(key)):
				reason = "lost a wheel"
				break
	if reason == "":
		return false
	wrecked = true
	why = reason
	let_go()
	return true


func _steer(here: Vector3, nose: Vector3, aim: Vector3, speed: float) -> void:
	var to_aim := Vector2(aim.x - here.x, aim.z - here.z)
	var error := Vector2(nose.x, nose.z).angle_to(to_aim)
	var wheelbase: float = model["wheelbase"]
	var wanted := rad_to_deg(atan(2.0 * wheelbase * sin(error) / maxf(to_aim.length(), 1.0)))
	var v := maxf(absf(speed), 1.0)
	var lock := minf(float(model["lock"]), rad_to_deg(wheelbase * GRIP / (v * v)))
	_write("steer", clampf(wanted, -lock, lock))


func _pedals(speed: float, want: float) -> void:
	var radius := float(model["tyre_d"]) * 0.5
	var front: float = model["torque_front"]
	var rear: float = model["torque_rear"]
	var gap := want - speed
	var gas := 0.0
	var brake := 0.0
	if want <= 0.05 and speed < 0.8:
		brake = 0.7                                         # stopped: hold it
	elif gap > -0.8:
		gas = clampf(0.12 + gap * 0.35, 0.0, 1.0)
	else:
		brake = clampf(-gap * 0.22, 0.0, 1.0)
	# The car's power: the force the motors may push with at this speed.
	var force := float(model["power"]) / maxf(absf(speed), 3.0)
	var share := minf(1.0, force * radius / (2.0 * (front + rear)))
	gas *= share
	var v := absf(speed)
	# The motors' max torque is the brakes'; the engine drives with less.
	var drive_f := gas * front / float(model["brake_front"])
	var drive_r := gas * rear / float(model["brake_rear"])
	var brake_f := brake
	var brake_r := brake
	for axle in ["F", "R"]:
		var fastest := 0.0
		var slowest := INF
		for key in ["L", "R"]:
			var rpm: float = spawner.read_output(_uid("motor_" + axle + key), "shaft_speed", 0.0)
			var rim := absf(rpm) * TAU / 60.0 * radius
			fastest = maxf(fastest, rim)
			slowest = minf(slowest, rim)
		var spin := clampf(1.0 - (fastest - (v * (1.0 + SPIN) + 1.5)) / 2.0, 0.0, 1.0)
		var lock := clampf(1.0 - ((v * (1.0 - LOCK) - 1.0) - slowest) / 2.0, 0.0, 1.0) if v > 3.0 else 1.0
		if axle == "F":
			drive_f *= spin
			brake_f *= lock
		else:
			drive_r *= spin
			brake_r *= lock
	_write("drive_FL", drive_f)
	_write("drive_FR", -drive_f)
	_write("drive_RL", drive_r)
	_write("drive_RR", -drive_r)
	_write("brake_F", brake_f)
	_write("brake_R", brake_r)


## Where along `path` the car is (from where it was), and the point `reach`
## metres on from there.
func _along_path(path: PackedVector3Array, spot: Vector2, reach: float) -> Vector3:
	var best := INF
	var from := _path_index
	for i in range(maxi(from - 2, 0), mini(from + 8, path.size())):
		var d := Vector2(path[i].x, path[i].z).distance_squared_to(spot)
		if d < best:
			best = d
			_path_index = i
	var left := reach
	var i := _path_index
	while i < path.size() - 1:
		var step := path[i].distance_to(path[i + 1])
		if step >= left:
			return path[i].lerp(path[i + 1], left / maxf(step, 0.001))
		left -= step
		i += 1
	var last := path[path.size() - 1]
	if path.size() >= 2:
		last += (path[path.size() - 1] - path[path.size() - 2]).normalized() * left
	return last


## True once the car is near the end of its path.
func path_done() -> bool:
	var path: PackedVector3Array = car.get("path", PackedVector3Array())
	return path.is_empty() or _path_index >= path.size() - 3


## A spot's place on a road, searching a little either side of `guess`
## metres along: [metres along, metres right of the middle].
static func _project(road: Dictionary, guess: float, spot: Vector2) -> Array:
	var points: PackedVector3Array = road["points"]
	var step: float = road["step"]
	var count := points.size()
	var closed: bool = road["closed"]
	var middle := int(round(guess / step))
	var best := INF
	var best_i := middle
	for k in range(-4, 5):
		var i := middle + k
		if closed:
			i = posmod(i, count)
		elif i < 0 or i >= count:
			continue
		var d := Vector2(points[i].x, points[i].z).distance_squared_to(spot)
		if d < best:
			best = d
			best_i = i
	# The segment on either side the spot lies along.
	var a := best_i
	var b := best_i + 1
	if closed:
		b = posmod(b, count)
	elif b >= count:
		a = best_i - 1
		b = best_i
	var pa := Vector2(points[a].x, points[a].z)
	var pb := Vector2(points[b].x, points[b].z)
	var along := pb - pa
	var t := (spot - pa).dot(along) / maxf(along.length_squared(), 0.0001)
	if t < 0.0 and (closed or a > 0):
		b = a
		a = posmod(a - 1, count) if closed else a - 1
		pa = Vector2(points[a].x, points[a].z)
		pb = Vector2(points[b].x, points[b].z)
		along = pb - pa
		t = (spot - pa).dot(along) / maxf(along.length_squared(), 0.0001)
	var at := (float(a) + clampf(t, -0.5, 1.5)) * step
	if closed:
		at = fposmod(at, float(count) * step)
	var rights: PackedVector3Array = road["rights"]
	var right := Vector2(rights[a].x, rights[a].z)
	var across := (spot - pa.lerp(pb, clampf(t, 0.0, 1.0))).dot(right.normalized())
	return [at, across]


func _nose() -> Vector3:
	return chassis.global_transform.basis.x.normalized()


func _uid(name: String) -> int:
	return int((model["uids"] as Dictionary).get(name, 0))


func _write(name: String, value: float) -> void:
	var uid := _uid(name)
	if uid != 0:
		spawner.set_outputs(uid, {"result": value})
