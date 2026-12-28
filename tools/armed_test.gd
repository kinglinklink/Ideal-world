extends SceneTree
## Tests the armed vehicles: the Viper Interceptor and the Heavy Tank.
##     godot --headless --path . -s tools/armed_test.gd -- <mode>
## tank_pad: the tank on the pad: level on its springs, nothing resting on
##   its wheels, holds together.
## tank_drive: forward flat out, stop, turn on the spot, back up.
## tank_turret: seated, aiming right round and up: the turret and gun
##   follow; the hull turning under it, the turret holds its aim.
## tank_fire: the main gun, machine guns and a missile at a car 60 m off:
##   the car breaks, the tank rocks back and takes no harm.
## viper_weapons: the Interceptor's pod up and down, its two missiles away
##   and made again, and its guns into a car 40 m ahead.
## Prints ARMED: ok / FAIL lines.

const SaveManager = preload("res://scripts/save_manager.gd")
const Origin = preload("res://scripts/origin.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const Traffic = preload("res://scripts/traffic.gd")
const TrafficDriver = preload("res://scripts/traffic_driver.gd")
const FailureLog = preload("res://scripts/failure_log.gd")
const Units = preload("res://scripts/units.gd")
const Combat = preload("res://scripts/combat.gd")

var main: Node
var spawner: Node
var grid: Node
var player: Node
var frame := 0
var mode := ""
var file := ""
var names: Dictionary = {}
var uids: Dictionary = {}
var chassis: RigidBody3D
var clock := 0.0
var stage := 0
var marks: Dictionary = {}
var failures := 0
var logged := 0
var look_at := Vector3.INF          # a map point the camera is kept looking at
var target: Node = null             # a car to shoot at (its spawner)
var target_parts := 0
var own_parts := 0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	mode = args[0] if not args.is_empty() else "tank_pad"
	var tank := mode.begins_with("tank")
	file = "res://saves/Heavy Tank.json" if tank else "res://saves/Viper Interceptor.json"
	var names_file := ProjectSettings.globalize_path("res://tools/%s.names.json" % ("tank" if tank else "viper_interceptor"))
	names = JSON.parse_string(FileAccess.get_file_as_string(names_file))
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _check(ok: bool, text: String) -> void:
	print("ARMED: ", "ok    " if ok else "FAIL  ", text)
	if not ok:
		failures += 1


func _process(delta: float) -> bool:
	frame += 1
	if frame == 1:
		spawner = main.get_node("Spawner")
		grid = main.get_node("BuildGrid")
		player = main.get_node("Player")
	if frame == 5:
		main.get_node("Menus").start_game()
		Traffic.enabled = false
	if frame == 8:
		var save_name := "_armed_test"
		DirAccess.copy_absolute(ProjectSettings.globalize_path(file), SaveManager.path_for(save_name))
		var result: Dictionary = SaveManager.load_build(grid, save_name)
		DirAccess.remove_absolute(SaveManager.path_for(save_name))
		print("ARMED: loaded ", result)
		_map_uids()
		main.get_node("BuildController").toggle_spawn()
		chassis = spawner.heaviest_body()
		print("ARMED: %d bodies, %d parts, %.1f t" % [spawner.all_bodies().size(), spawner.live_parts().size(), _mass() / 1000.0])
		if OS.get_environment("ARMED_BODIES") != "":
			for item in spawner.all_bodies():
				var body := item as RigidBody3D
				var kinds := {}
				for piece in spawner._body_pieces.get(body, []):
					var rec: Dictionary = spawner.record_of(spawner._uid_of(piece))
					kinds[rec.get("type", "?")] = int(kinds.get(rec.get("type", "?"), 0)) + 1
				print("ARMED:   body %.0f kg at %s %s" % [body.mass, str(Origin.to_map(body.global_position).snapped(Vector3.ONE * 0.01)), str(kinds)])
		print("ARMED: seated ", main.get_node("BuildController").sit_in(spawner))
		player.damage_enabled = false
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		Combat.aim_at_middle = true
		main.get_node("Birds").process_mode = Node.PROCESS_MODE_DISABLED   # no close-ups of birds under the mouse
		var weather: Node = main.get_node("Weather")
		weather.wind_override = 0.0
		weather.gust = 0.0
		own_parts = spawner.live_parts().size()
	if frame <= 12:
		return false
	if FailureLog.instance != null:
		var entries: Array = FailureLog.instance._entries
		while logged < entries.size():
			print("ARMED: failure log t %.1f: %s" % [clock, entries[logged]["text"]])
			logged += 1
	if not is_instance_valid(chassis):
		_check(false, "the vehicle is still there")
		return true
	clock += delta
	_aim()
	if _run(delta):
		Gamepad.fake = {}
		print("ARMED: %d failures" % failures)
		return true
	return false


func _map_uids() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(file))
	var parts: Array = data["parts"]
	var by_place := {}
	for uid in grid.all_uids():
		var record: Dictionary = grid.get_part(uid)
		by_place["%s %s" % [record["type"], str(record["pos"])]] = uid
	for name in names:
		var entry: Dictionary = parts[int(names[name])]
		var p: Array = entry["pos"]
		var pos := Vector3i(roundi(float(p[0]) * 200.0), roundi(float(p[1]) * 200.0), roundi(float(p[2]) * 200.0))
		uids[name] = int(by_place.get("%s %s" % [entry["type"], str(pos)], 0))


func _out(name: String, output: String) -> float:
	return float(spawner.read_output(int(uids.get(name, 0)), output, 0.0))


func _mass() -> float:
	var total := 0.0
	for body in spawner.all_bodies():
		total += (body as RigidBody3D).mass
	return total


func _here() -> Vector3:
	return Origin.to_map(chassis.global_position)


func _nose() -> Vector3:
	var x: Vector3 = chassis.global_transform.basis.x
	return Vector3(x.x, 0.0, x.z).normalized()


func _speed() -> float:
	return chassis.linear_velocity.dot(_nose())


func _heading() -> float:
	var nose := _nose()
	return rad_to_deg(atan2(-nose.z, nose.x))   # degrees left of east


## Puts the vehicle at `map_spot` on the ground, its nose along `along`.
func _teleport(map_spot: Vector3, along: Vector3) -> void:
	var low := INF
	for body in spawner.all_bodies():
		for piece in spawner._body_pieces.get(body, []):
			var rec: Dictionary = spawner.record_of(spawner._uid_of(piece))
			if rec.get("type", "") == "wheel":
				low = minf(low, (body as RigidBody3D).global_position.y)
			elif rec.get("type", "") == "wheel_block":
				low = minf(low, (spawner.part_place(spawner._uid_of(piece))[0] as Vector3).y)   # its wheel's centre
	var drop := chassis.global_position.y - low
	var basis := Basis(along, Vector3.UP, along.cross(Vector3.UP).normalized())
	var now := Transform3D(chassis.global_transform.basis, chassis.global_position)
	var want := Transform3D(basis, Origin.to_world(map_spot + Vector3(0.0, drop + 0.34, 0.0)))
	spawner.teleport(want * now.affine_inverse())
	for body in spawner.all_bodies():
		(body as RigidBody3D).linear_velocity = Vector3.ZERO
		(body as RigidBody3D).angular_velocity = Vector3.ZERO


## Keeps the camera looking at `look_at` (map), as you would with the stick.
func _aim() -> void:
	if look_at == Vector3.INF:
		return
	var camera: Camera3D = root.get_viewport().get_camera_3d()
	if camera == null:
		return
	var d: Vector3 = Origin.to_world(look_at) - camera.global_position
	player.yaw = atan2(-d.x, -d.z)
	player.pitch = atan2(d.y, Vector2(d.x, d.z).length())


func _tilt() -> float:
	return rad_to_deg(acos(clampf(chassis.global_transform.basis.y.normalized().dot(Vector3.UP), -1.0, 1.0)))


func _spring_sag() -> Array:
	var sags := []
	for name in names:
		if not str(name).begins_with("spring"):
			continue
		var uid: int = uids[name]
		var record: Dictionary = spawner.record_of(uid)
		if record.is_empty():
			continue
		var now: float = float(spawner.read_output(uid, "length", 0.0)) * Units.CELL
		var built: float = float((record["size"] as Vector3i).y) * Units.UNIT
		sags.append(snappedf((built - now) * 100.0, 0.1))
	return sags


## A traffic car at `spot` (map), its nose along `facing`, as a target.
func _target_car(spot: Vector3, facing: Vector3) -> void:
	var traffic: Node = main.get_node("Traffic")
	var fleet: Node = main.get_node("Fleet")
	var kit: RefCounted = traffic._kit
	var nose := facing.normalized()
	# A stand-in's frame: rail -Z forward.
	var place := Transform3D(Basis.looking_at(nose, Vector3.UP), Origin.to_world(spot))
	var frame_node: Node3D = kit.frame_for("sedan", Color(0.7, 0.7, 0.72), place)
	traffic.add_child(frame_node)
	target = fleet.spawn_traffic(frame_node)
	traffic.remove_child(frame_node)
	frame_node.free()
	var driver: RefCounted = TrafficDriver.new()
	driver.start(target, kit.models["sedan"], {"road": 0, "way": 1, "lane": 0, "at": 0.0, "target": 0.0, "speed": 0.0}, 0.0)
	target_parts = target.live_parts().size()


func _target_lost() -> int:
	if target == null or not is_instance_valid(target):
		return target_parts
	return target_parts - target.live_parts().size()


## Parts of the vehicle itself destroyed (not counting missiles it fired).
func _own_lost() -> int:
	var lost := 0
	for uid in spawner.all_records():
		if spawner.is_dead(int(uid)) and not spawner.is_payload(int(uid)):
			lost += 1
	return lost


func _run(delta: float) -> bool:
	match mode:
		"tank_pad":
			return _tank_pad()
		"tank_drive":
			return _tank_drive(delta)
		"tank_turret":
			return _tank_turret(delta)
		"tank_fire":
			return _tank_fire()
		"viper_weapons":
			return _viper_weapons()
	return true


func _tank_pad() -> bool:
	if clock < 4.0:
		return false
	_check(_tilt() < 1.5, "stands level: %.2f deg" % _tilt())
	var sags := _spring_sag()
	var worst := 0.0
	for s in sags:
		worst = maxf(worst, absf(float(s)))
	_check(worst < 3.0, "springs within 3 cm of as built: %s" % str(sags))
	_check(_own_lost() == 0, "holds together (%d parts gone)" % _own_lost())
	print("ARMED: hull at %.2f m (built %.2f)" % [_here().y, 0.0])
	return true


func _tank_drive(delta: float) -> bool:
	const LY := "Left stick Y (up +)"
	const LX := "Left stick X (right +)"
	if stage == 0:
		# On the pad's west side, facing east: 100 m to run.
		_teleport(Vector3(8.0, 0.0, 64.0), Vector3(1.0, 0.0, 0.0))
		marks["start"] = _here()
		marks["heading"] = _heading()
		marks["t_go"] = clock
		stage = 1
		return false
	if stage == 1:
		Gamepad.fake = {LY: 1.0}
		marks["top"] = maxf(float(marks.get("top", 0.0)), _speed())
		if not marks.has("t5") and _speed() > 5.0:
			marks["t5"] = clock - float(marks["t_go"])
		if clock >= 8.0:
			var moved: Vector3 = _here() - (marks["start"] as Vector3)
			_check(float(marks["top"]) > 10.0, "flat out for 8 s: %.1f m/s (%.0f km/h), %.0f m, 5 m/s in %.1f s" % [
					float(marks["top"]), float(marks["top"]) * 3.6, Vector2(moved.x, moved.z).length(), float(marks.get("t5", 99.0))])
			_check(absf(angle_difference(deg_to_rad(_heading()), deg_to_rad(float(marks["heading"])))) < deg_to_rad(5.0),
					"straight: %.1f deg off" % (_heading() - float(marks["heading"])))
			marks["stop_from"] = _here()
			stage = 2
		return false
	if stage == 2:
		Gamepad.fake = {}
		if absf(_speed()) < 0.3 and clock > 8.5:
			var d: Vector3 = _here() - (marks["stop_from"] as Vector3)
			_check(true, "stops in %.1f m" % Vector2(d.x, d.z).length())
			marks["pivot_at"] = _here()
			marks["heading"] = _heading()
			marks["t0"] = clock
			stage = 3
		elif clock > 16.0:
			_check(false, "stops (still %.1f m/s)" % _speed())
			return true
		return false
	if stage == 3:
		Gamepad.fake = {LX: 1.0}
		marks["yawed"] = float(marks.get("yawed", 0.0)) + rad_to_deg(chassis.angular_velocity.y) * delta
		if int(clock * 2.0) != int((clock - delta) * 2.0):
			print("ARMED: t %.1f left %.2f right %.2f | rpm L0 %.0f L3 %.0f R0 %.0f R3 %.0f | yaw rate %.1f deg/s | v %.2f" % [clock,
					_out("g_left", "result"), _out("g_right", "result"), _out("motor_L0", "shaft_speed"), _out("motor_L3", "shaft_speed"),
					_out("motor_R0", "shaft_speed"), _out("motor_R3", "shaft_speed"), rad_to_deg(chassis.angular_velocity.y), _speed()])
		if clock - float(marks["t0"]) >= 4.0:
			var turned: float = marks["yawed"]
			var d: Vector3 = _here() - (marks["pivot_at"] as Vector3)
			_check(turned < -60.0 and turned > -300.0, "turns right on the spot: %.0f deg in 4 s, moved %.1f m" % [turned, Vector2(d.x, d.z).length()])
			marks["t0"] = clock
			stage = 4
		return false
	if stage == 4:
		Gamepad.fake = {LY: -1.0}
		if clock - float(marks["t0"]) >= 3.0:
			_check(_speed() < -2.0, "backs up: %.1f m/s" % _speed())
			_check(_own_lost() == 0 and _tilt() < 10.0, "nothing broken (%d parts), tilt %.1f" % [_own_lost(), _tilt()])
			return true
	return false


func _tank_turret(_delta: float) -> bool:
	var seat_at := Origin.to_map(spawner.part_place(int(uids["seat"]))[0] as Vector3)
	var nose := _nose()
	var right := nose.cross(Vector3.UP).normalized()
	if stage == 0:
		# Look 90 degrees right, level, 200 m off.
		look_at = seat_at + right * 200.0
		marks["t0"] = clock
		stage = 1
		return false
	if stage == 1:
		if int(clock * 4.0) != int((clock - 0.016) * 4.0):
			print("ARMED: t %.2f aim right %.1f up %.1f dist %.0f | turn %.2f ring %.2f rpm | elev %.1f servo %.1f" % [clock,
					_out("seat", "aim_right"), _out("seat", "aim_up"), _out("seat", "aim_distance"), _out("g_turn", "result"),
					_out("ring", "shaft_speed"), _out("g_elev", "result"), _out("elevation", "angle")])
		if absf(_out("seat", "aim_right")) < 2.0 and clock - float(marks["t0"]) > 0.5:
			_check(true, "the turret comes 90 degrees round in %.1f s" % (clock - float(marks["t0"])))
			marks["t0"] = clock
			look_at = seat_at + right * 200.0 + Vector3.UP * 30.0
			stage = 2
		elif clock - float(marks["t0"]) > 12.0:
			_check(false, "the turret comes round (aim still %.1f deg off)" % _out("seat", "aim_right"))
			return true
		return false
	if stage == 2:
		if clock - float(marks["t0"]) > 3.0:
			var want := _out("seat", "aim_up")
			_check(absf(_out("elevation", "angle") - _out("g_elev", "result")) < 1.0 and _out("elevation", "angle") > 6.0,
					"the gun lifts to the aim: %.1f deg (asked %.1f, aim up %.1f)" % [_out("elevation", "angle"), _out("g_elev", "result"), want])
			# Hold that aim while the hull turns left on the spot.
			look_at = seat_at + right * 200.0
			marks["world_aim"] = right
			marks["t0"] = clock
			stage = 3
		return false
	if stage == 3:
		Gamepad.fake = {"Left stick X (right +)": -1.0}
		marks["worst"] = maxf(float(marks.get("worst", 0.0)), absf(_out("seat", "aim_right")) if clock - float(marks["t0"]) > 1.0 else 0.0)
		if clock - float(marks["t0"]) > 5.0:
			var turned := rad_to_deg((marks["world_aim"] as Vector3).signed_angle_to(right, Vector3.UP))
			_check(float(marks["worst"]) < 6.0, "the hull turned %.0f deg under it; the turret held its aim within %.1f deg" % [
					turned, float(marks["worst"])])
			return true
	return false


func _tank_fire() -> bool:
	var seat_at := Origin.to_map(spawner.part_place(int(uids["seat"]))[0] as Vector3)
	if stage == 0:
		# A car 60 m behind the tank on the pad; turn the turret to it.
		var spot := _here() - _nose() * 60.0
		spot.y = 0.05
		_target_car(spot, _nose().cross(Vector3.UP))
		marks["car"] = spot
		look_at = spot + Vector3.UP * 0.7
		marks["t0"] = clock
		stage = 1
		return false
	if stage == 1:
		if OS.get_environment("ARMED_TRACE") != "" and int(clock * 2.0) != int((clock - 0.02) * 2.0):
			var cam: Camera3D = root.get_viewport().get_camera_3d()
			print("ARMED: t %.1f yaw %.2f pitch %.2f cam %s dir %s current %s aim right %.1f up %.1f d %.0f" % [clock, player.yaw, player.pitch,
					str(Origin.to_map(cam.global_position).snapped(Vector3.ONE * 0.1)), str((-cam.global_transform.basis.z).snapped(Vector3.ONE * 0.01)),
					cam.get_path(), _out("seat", "aim_right"), _out("seat", "aim_up"), _out("seat", "aim_distance")])
		if clock - float(marks["t0"]) > 8.0:
			_check(absf(_out("seat", "aim_right")) < 2.0, "the turret is round to the car (%.1f deg off)" % _out("seat", "aim_right"))
			print("ARMED: elevation %.1f (asked %.1f), range %.0f m" % [_out("elevation", "angle"), _out("g_elev", "result"), _out("seat", "aim_distance")])
			var camera: Camera3D = root.get_viewport().get_camera_3d()
			print("ARMED: car at %s, camera at %s looking %s, seat at %s, aim at %s" % [
					str(Origin.to_map((target.heaviest_body() as Node3D).global_position).snapped(Vector3.ONE * 0.1)),
					str(Origin.to_map(camera.global_position).snapped(Vector3.ONE * 0.1)),
					str((-camera.global_transform.basis.z).snapped(Vector3.ONE * 0.01)), str(seat_at.snapped(Vector3.ONE * 0.1)),
					str(look_at.snapped(Vector3.ONE * 0.1))])
			marks["v0"] = chassis.linear_velocity
			marks["t0"] = clock
			Gamepad.fake = {"RT / R2 trigger": 1.0}
			stage = 2
		return false
	if stage == 2:
		# A press: down for a tenth of a second.
		Gamepad.fake = {"RT / R2 trigger": 1.0} if clock - float(marks["t0"]) < 0.1 else {}
		if OS.get_environment("ARMED_TRACE") != "" and clock - float(marks["t0"]) < 0.15:
			var gun_record: Dictionary = spawner.record_of(int(uids["gun"]))
			print("ARMED: t %.3f fired %.0f ready %.0f links %s" % [clock, _out("g_fired", "result"), _out("gun", "ready"),
					str(gun_record.get("links", {}))])
		marks["kick"] = maxf(float(marks.get("kick", 0.0)), (chassis.linear_velocity - (marks["v0"] as Vector3)).length())
		if clock - float(marks["t0"]) > 3.5:
			_check(_target_lost() > 3, "one shell: the car lost %d parts" % _target_lost())
			_check(float(marks["kick"]) > 0.05, "the tank rocked back: %.2f m/s" % float(marks["kick"]))
			_check(_own_lost() == 0, "and took no harm (%d parts)" % _own_lost())
			_check(_out("gun", "ready") > 0.5, "reloaded after 3.25 s")
			marks["after_gun"] = _target_lost()
			# The machine guns at it (it is now further, likely).
			marks["t0"] = clock
			stage = 3
		return false
	if stage == 3:
		Gamepad.fake = {"LT / L2 trigger": 1.0}
		if clock - float(marks["t0"]) > 3.0:
			Gamepad.fake = {}
			print("ARMED: machine guns 3 s: the car %d parts gone in all" % _target_lost())
			marks["t0"] = clock
			# A missile, straight out along the turret.
			look_at = seat_at - _nose() * 400.0 + Vector3.UP * 1.0
			stage = 4
		return false
	if stage == 4:
		if clock - float(marks["t0"]) > 4.0 and not marks.has("fired"):
			marks["fired"] = clock
			marks["missiles"] = _loaded_missiles()
		if marks.has("fired"):
			Gamepad.fake = {"RB / R1": 1.0} if clock - float(marks["fired"]) < 0.1 else {}
			_track_missiles(_here())
			if clock - float(marks["fired"]) > 4.0:
				_check(_loaded_missiles() == int(marks["missiles"]) - 1, "a missile away (%d of %d left)" % [_loaded_missiles(), int(marks["missiles"])])
				_check(float(marks.get("missile_reach", 0.0)) > 300.0, "with nothing to lock, it flew %.0f m" % float(marks.get("missile_reach", 0.0)))
				_check(_own_lost() == 0, "the tank took no harm from it (%d parts)" % _own_lost())
				return true
	return false


func _loaded_missiles() -> int:
	var n := 0
	for name in names:
		if str(name).begins_with("mrack_") and _out(name, "loaded") > 0.5:
			n += 1
	return n


func _viper_weapons() -> bool:
	if stage == 0:
		look_at = _here() + _nose() * 100.0 + Vector3.UP * 1.0
		marks["t0"] = clock
		marks["lid_y"] = _pod_y()
		stage = 1
		return false
	if stage == 1:
		Gamepad.fake = {"LB / L1": 1.0} if clock - float(marks["t0"]) < 0.1 else {}
		if OS.get_environment("ARMED_TRACE") != "" and int(clock * 4.0) != int((clock - 0.02) * 4.0):
			print("ARMED: t %.2f armed %.0f piston %.2f pod %.2f" % [clock, _out("g_armed", "result"), _out("piston", "length"), _pod_y()])
		if _out("piston", "length") > 1.1:
			_check(true, "the pod is up in %.2f s, %.2f m higher" % [clock - float(marks["t0"]), _pod_y() - float(marks["lid_y"])])
			marks["t0"] = clock
			marks["missiles"] = _loaded_missiles()
			stage = 2
		elif clock - float(marks["t0"]) > 3.0:
			_check(false, "the pod comes up (piston %.2f)" % _out("piston", "length"))
			return true
		return false
	if stage == 2:
		var since := clock - float(marks["t0"])
		Gamepad.fake = {"B / Circle": 1.0} if since < 0.1 or (since > 0.4 and since < 0.5) else {}
		if not marks.has("launch_at"):
			marks["launch_at"] = _here()
		_track_missiles(marks["launch_at"])
		if clock - float(marks["t0"]) > 2.0 and not marks.has("away"):
			marks["away"] = true
			_check(_loaded_missiles() == 0, "both missiles away (%d left)" % _loaded_missiles())
		if clock - float(marks["t0"]) > 6.0:
			_check(float(marks.get("missile_reach", 0.0)) > 250.0, "with nothing to lock, they flew %.0f m" % float(marks.get("missile_reach", 0.0)))
			_check(_loaded_missiles() == 2, "both made again after 5 s (%d)" % _loaded_missiles())
			_check(_own_lost() == 0, "the car took no harm (%d parts)" % _own_lost())
			marks["t0"] = clock
			stage = 3
		return false
	if stage == 3:
		Gamepad.fake = {"LB / L1": 1.0} if clock - float(marks["t0"]) < 0.1 else {}
		if clock - float(marks["t0"]) > 2.0:
			_check(_out("piston", "length") < 0.1 and absf(_pod_y() - float(marks["lid_y"])) < 0.03,
					"the pod is back down flush (piston %.2f, %.3f m)" % [_out("piston", "length"), _pod_y() - float(marks["lid_y"])])
			var spot := _here() + _nose() * 40.0
			spot.y = 0.05
			_target_car(spot, _nose().cross(Vector3.UP))
			look_at = spot + Vector3.UP * 0.8
			marks["t0"] = clock
			stage = 4
		return false
	if stage == 4:
		Gamepad.fake = {"X / Square": 1.0} if clock - float(marks["t0"]) > 1.0 else {}
		if clock - float(marks["t0"]) > 5.0:
			Gamepad.fake = {}
			_check(_target_lost() > 0, "4 s of the guns: the car lost %d parts" % _target_lost())
			_check(_own_lost() == 0, "and the Interceptor none (%d)" % _own_lost())
			return true
	return false


## How far out the missiles this vehicle let go have got (the furthest).
func _track_missiles(from: Vector3) -> void:
	for body in spawner.all_bodies():
		if is_instance_valid(body) and spawner.is_ordnance(body):
			var at := Origin.to_map((body as Node3D).global_position)
			marks["missile_reach"] = maxf(float(marks.get("missile_reach", 0.0)), Vector2(at.x - from.x, at.z - from.z).length())


## How high the pod is: its first missile rack's height.
func _pod_y() -> float:
	var rack: Array = spawner.part_place(int(uids["mrack_0"]))
	return 0.0 if rack.is_empty() else Origin.to_map(rack[0] as Vector3).y
