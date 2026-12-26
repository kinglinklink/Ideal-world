extends SceneTree
## Wheel block test (Build 81): a box car on four wheel blocks drives,
## brakes, steers, loses a wheel and pulls the rest up as landing gear.
## Modes: "cross" (C++ and GDScript run side by side and must agree every
## tick) and "gdscript" (no library).
##   godot --headless --fixed-fps 60 --path . -s tools/wheel_block_test.gd -- cross
const BuildGrid = preload("res://scripts/build_grid.gd")
const Native = preload("res://scripts/native.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const CELL := 0.25

var main: Node
var spawner: Node
var grid: Node
var chassis: RigidBody3D
var mode := "cross"
var frame := 0
var t := 0.0
var wheel_uids: Array = []
var failures: Array = []
var at_drive := 0.0
var top_speed := 0.0
var brake_start := 0.0
var max_yaw := 0.0
var settle_load := 0.0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		mode = str(args[0])
	Native.cross_check = mode == "cross"
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _u(v: Vector3) -> Vector3i:
	return Vector3i((v * 200.0).round())   # grid units: 1/200 of a cell


func _part(type: String, pos: Vector3, size: Vector3, material: String, props: Dictionary = {}) -> int:
	var r := BuildGrid.make_record(type, _u(pos), Basis.IDENTITY, _u(size), material, Color(0.5, 0.5, 0.5))
	for k in props:
		r["props"][k] = props[k]
	return grid.add_part(r)


func _check(ok: bool, what: String) -> void:
	print("WB ", "ok   " if ok else "FAIL ", what)
	if not ok:
		failures.append(what)


func _wheels() -> Array:
	return spawner.get("_wheels")


func _process(delta: float) -> bool:
	frame += 1
	if frame == 5:
		main.get_node("Menus").start_game()
		spawner = main.get_node("Spawner")
		grid = main.get_node("BuildGrid")
	if frame == 8:
		if mode == "gdscript":
			Native.enabled = false
		main.get_node("Player").damage_enabled = false
		_part("block", Vector3(64, 4.9, 128), Vector3(8, 2, 16), "wood")
		var throttle := _part("gamepad_input", Vector3(60, 6.25, 120), Vector3(1, 0.5, 1), "plastic", {"control": "RT / R2 trigger", "deadzone": 0.0})
		var brake := _part("gamepad_input", Vector3(62, 6.25, 120), Vector3(1, 0.5, 1), "plastic", {"control": "LT / L2 trigger", "deadzone": 0.0})
		var steer := _part("gamepad_input", Vector3(66, 6.25, 120), Vector3(1, 0.5, 1), "plastic", {"control": "Left stick X (right +)", "deadzone": 0.0, "scale": 30.0})
		var gear := _part("gamepad_input", Vector3(68, 6.25, 120), Vector3(1, 0.5, 1), "plastic", {"control": "A / Cross", "deadzone": 0.0})
		var raise := _part("gamepad_input", Vector3(60, 6.25, 136), Vector3(1, 0.5, 1), "plastic", {"control": "X / Square", "deadzone": 0.0})
		var lower := _part("gamepad_input", Vector3(62, 6.25, 136), Vector3(1, 0.5, 1), "plastic", {"control": "B / Circle", "deadzone": 0.0})
		_part("seat", Vector3(64, 7.4, 128), Vector3(3, 3, 3), "plastic")
		for sx in [-1, 1]:
			for sz in [-1, 1]:
				var uid := _part("wheel_block", Vector3(64 + sx * 3.5, 3.4, 128 + sz * 6.5), Vector3(1, 1, 1), "steel", {
					"wheel_x": sx * 1.0, "wheel_y": -2.0, "diameter": 2.6, "width": 1.0, "mass": 40.0,
					"max_torque": 600.0, "max_speed": 3000.0, "speed_input": "Torque (a throttle)",
					"spring_length": 1.0, "rest_length": 1.6, "stiffness": 50000.0, "damping": 3000.0,
					"travel_up": 0.8, "travel_down": 1.0, "steers": sz > 0, "positive_angle": 30.0, "negative_angle": -30.0,
					"retract_up": 6.0, "retract_speed": 8.0, "retract_from": 0.0, "retract_to": 90.0, "wheel_mass": 25.0})
				var links := {"speed": {"uid": throttle, "output": "value"}, "brake": {"uid": brake, "output": "value"}}
				if sz > 0:
					links["retract"] = {"uid": gear, "output": "value"}   # held: up while on
				else:
					links["raise"] = {"uid": raise, "output": "value"}    # latched, as a servo's targets
					links["lower"] = {"uid": lower, "output": "value"}
				if sz > 0:
					links["angle"] = {"uid": steer, "output": "value"}
				grid.set_links(uid, links)
				wheel_uids.append(uid)
		main.get_node("BuildController").toggle_spawn()
		main.get_node("BuildController").sit_in(spawner)
		chassis = spawner.heaviest_body()
		_check(_wheels().size() == 4, "four wheel blocks found")
		_check(spawner.all_bodies().size() == 1, "one body (the wheels add none): %d" % spawner.all_bodies().size())
	if frame <= 8:
		return false
	t += delta
	if not is_instance_valid(chassis):
		print("WB FAIL the car's body is gone")
		return true
	var fwd := chassis.global_transform.basis.z
	var speed := chassis.linear_velocity.dot(fwd)
	var fake := {}
	if t > 2.0 and t < 7.0:
		fake["RT / R2 trigger"] = 1.0
	elif t >= 7.0 and t < 10.0:
		fake["LT / L2 trigger"] = 1.0
	elif t >= 10.0 and t < 14.0:
		fake["RT / R2 trigger"] = 0.5
		fake["Left stick X (right +)"] = 0.66
	elif t >= 16.0:
		fake["A / Cross"] = 1.0
		if t < 16.2:
			fake["X / Square"] = 1.0
		elif t >= 19.2 and t < 19.4:
			fake["B / Circle"] = 1.0
	Gamepad.fake = fake
	if absf(t - 1.9) < delta * 0.5:
		var weight := chassis.mass * 9.8
		for w in _wheels():
			settle_load += float(w["load"])
		_check(absf(settle_load - weight) < 0.03 * weight, "loads hold the car up: %.0f N for %.0f N" % [settle_load, weight])
		at_drive = speed
	if absf(t - 6.9) < delta * 0.5:
		top_speed = speed
		var accel := (speed - at_drive) / 5.0
		_check(accel > 1.5, "drives forward: %.2f m/s2" % accel)
		var spin_ok := true
		for w in _wheels():
			var rolling := float(w["spin"]) * float(w["radius"])
			if absf(rolling - speed) > 0.1 * maxf(speed, 1.0):
				spin_ok = false
		_check(spin_ok, "wheels roll at the car's speed")
	if absf(t - 9.9) < delta * 0.5:
		# The brake holds as hard as the hub motor pulls (as a motor's brake does).
		var decel := (top_speed - speed) / 3.0
		_check(decel > 1.5, "brakes: %.2f m/s2" % decel)
	if t > 11.0 and t < 14.0:
		max_yaw = maxf(max_yaw, absf(chassis.angular_velocity.y))
	if absf(t - 14.0) < delta * 0.5:
		_check(rad_to_deg(max_yaw) > 15.0, "steers: %.0f deg/s" % rad_to_deg(max_yaw))
		spawner.destroy_part(int(wheel_uids[0]))
	if absf(t - 15.9) < delta * 0.5:
		var loose: Array = spawner.get("_loose_wheels")
		_check(loose.size() == 1 and is_instance_valid(loose[0]) and absf((loose[0] as RigidBody3D).mass - 25.0) < 0.01,
				"broken wheel came off as a loose wheel of the wheel's own mass")
		_check(_wheels().size() == 3, "three wheel blocks left: %d" % _wheels().size())
	if absf(t - 19.0) < delta * 0.5:
		var up := true
		for w in _wheels():
			if float(w["retracted"]) < 6.0 * CELL - 0.01 or bool(w["grounded"]) and float(w["load"]) > 1.0 and float(w["travel"]) < 0.0:
				up = false
		_check(up, "retract pulls the wheels up")
		var outputs := true
		for w in _wheels():
			if float((spawner.get("_outputs")[w["uid"]] as Dictionary).get("retracted", 0.0)) != 1.0:
				outputs = false
		_check(outputs, "retracted output reads 1 (held, and latched by a short Raise)")
		var angles := true
		for w in _wheels():
			if absf(float((spawner.get("_outputs")[w["uid"]] as Dictionary).get("retract_angle", 0.0)) - 90.0) > 0.001:
				angles = false
		_check(angles, "retract angle output reads the gear leg's up angle")
	if absf(t - 21.5) < delta * 0.5:
		var rear_down := true
		var front_up := true
		for w in _wheels():
			var rear: bool = w["links"].has("lower")
			if rear and float(w["retracted"]) > 0.0:
				rear_down = false
			if not rear and float(w["retracted"]) < 6.0 * CELL - 0.01:
				front_up = false
		_check(rear_down and front_up, "a short Lower brings the latched wheels down; the held ones stay up")
	if t > 22.0:
		if mode == "cross":
			_check(Native.cross_wheels > 600 and Native.cross_differences == 0,
					"C++ and GDScript agree: %d wheel ticks, %d differences %s" % [Native.cross_wheels, Native.cross_differences, Native.cross_first])
		elif mode == "gdscript":
			_check(spawner.get("_wheel_kernel") == null, "ran without the library")
		print("WB ", "PASS" if failures.is_empty() else "FAIL %s" % str(failures))
		return true
	return false
