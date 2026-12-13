extends "res://scripts/traffic_driver.gd"
## Drives one town car that has been spawned as a real build (Build 58).
## The highway driver (traffic_driver.gd) steers along a highway lane; a
## town car always follows a path instead: its lane down the street, the
## curve round each corner and on into the next street, which
## town_traffic.gd lays ahead of it. Steering, pedals, traction control,
## anti-lock brakes and the wreck checks are the highway driver's own.
##
## `extra_right` moves its aim that many metres to the right of its path,
## to pull over to the kerb for a police car's siren.

var extra_right := 0.0
var path_s := 0.0          # metres along the path, measured each tick


## Takes a new path (town_traffic.gd lays the next streets on): `start` is
## the index nearest the car on it.
func set_path(start: int) -> void:
	_path_index = start


## One tick toward `want` m/s along `path` (map points; `along` the
## distances to each). False once the car is gone altogether.
func drive_town(delta: float, path: PackedVector3Array, along: PackedFloat32Array, want: float) -> bool:
	if spawner == null or not is_instance_valid(chassis) or not chassis.is_inside_tree():
		return false
	if wrecked:
		return true
	var here := Origin.to_map(chassis.global_position)
	var nose := _nose()
	var speed := chassis.linear_velocity.dot(nose)
	car["speed"] = speed
	if path.size() < 2:
		_pedals(speed, 0.0)
		return true
	var spot := Vector2(here.x, here.z)
	var reach := maxf(6.0, absf(speed) * 0.9)
	var aim := _along_path(path, spot, reach)
	# Where along the path it is: the nearest point, and how far past it.
	var i := clampi(_path_index, 0, path.size() - 2)
	var a := Vector2(path[i].x, path[i].z)
	var b := Vector2(path[i + 1].x, path[i + 1].z)
	var step := b - a
	var t := clampf((spot - a).dot(step) / maxf(step.length_squared(), 0.0001), -0.5, 1.0)
	path_s = along[i] + t * step.length()
	var way := step.normalized()
	var across := absf((spot - a).cross(way))
	if extra_right != 0.0:
		aim += Vector3(-way.y, 0.0, way.x) * extra_right
	# The wreck checks: far off its path, or facing well away from it.
	_off = _off + delta if across > 7.0 + absf(extra_right) else 0.0
	if Vector2(nose.x, nose.z).normalized().dot(way) < 0.2 and absf(speed) > 0.5 or speed < -3.0:
		_turned += delta
	else:
		_turned = 0.0
	if keep_trail:
		_trail_wait -= delta
		if _trail_wait <= 0.0:
			_trail_wait = 0.5
			trail.append("s %.1f v %.1f want %.1f across %.1f y %.1f" % [path_s, speed, want, across, here.y])
			if trail.size() > 12:
				trail.pop_front()
	if _check_wrecked(delta):
		return true
	_steer(here, nose, aim, speed)
	# Stopping (a stop line, a red light): firm brakes all the way to a
	# stand, where the highway driver eases off near walking pace, so a car
	# on a hill doesn't creep over the line.
	_pedals(speed, want - 3.0 if want < 0.5 else want)
	return true
