extends SceneTree
## The nose gear on any plane: on the pad, a taxi turn on the runway with
## nose-wheel steering, the gear up and down in the air, and a landing with
## the roll-out. Reads the plane's names file (written beside its build file
## by its generator) for nose_hinge, nose_door_0 and nose_door_1.
##     godot --headless --path . -s tools/gear_test.gd -- <plane.json> [speed m/s]
## The speed (default 90) is the one it is flown and landed at.
## GT_PITCH=4 places it nose up for the landing (the B-2 stands nose up).
## GT_TOGGLE=0 for a plane with no D-pad up gear button (the B-2): its gear
## is cycled by height alone.

const SaveManager = preload("res://scripts/save_manager.gd")
const Origin = preload("res://scripts/origin.gd")
const FailureLog = preload("res://scripts/failure_log.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const BuildGrid = preload("res://scripts/build_grid.gd")

const RT := "RT / R2 trigger"
const PY := "Left stick Y (up +)"
const PX := "Left stick X (right +)"
const RUDDER_R := "D-pad right"
const GEAR := "D-pad up"
const REVERSE := "D-pad down"

var main: Node
var spawner: Node
var grid: Node
var frame := 0
var file := ""
var speed := 90.0
## Landing speed, m/s (GT_LAND).
var land_speed := 85.0
var names: Dictionary = {}
var uids: Dictionary = {}
var main_body: RigidBody3D
var lost := 0
var seen_breaks := 0
var phase := ""
var clock := 0.0
var pad_offset := 0.0        # the main body's height over the ground, standing on the pad
var toggle := true
var report: Array = []
var leg_max := 0.0
var leg_min := 0.0
var hdg0 := 0.0
var sink_at_touch := NAN
var touched := false
var touch_pos := Vector3.ZERO


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	file = args[0]
	if args.size() > 1:
		speed = float(args[1])
	toggle = OS.get_environment("GT_TOGGLE") != "0"
	if FileAccess.file_exists(file + ".names.json"):
		names = JSON.parse_string(FileAccess.get_file_as_string(file + ".names.json"))
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _out(name: String, key: String) -> float:
	if not uids.has(name):
		return NAN
	return float(spawner.outputs_of(int(uids[name])).get(key, 0.0))


func _leg() -> float:
	return _out("nose_hinge", "angle")


var _leg_body: RigidBody3D = null
var _leg_rest := Basis()
## The leg body's turn against the main body since the start, about the
## main body's X (fold), Y (yaw) and Z (lean), degrees.
func _leg_turn() -> Vector3:
	if _leg_body == null:
		for item in spawner.all_bodies():
			for piece in spawner._body_pieces.get(item, []):
				if spawner._uid_of(piece) == int(uids.get("nose_brake", -1)) and item != main_body:
					_leg_body = item
		if _leg_body == null:
			return Vector3.ZERO
		_leg_rest = main_body.global_transform.basis.inverse() * _leg_body.global_transform.basis
	if not is_instance_valid(_leg_body):
		return Vector3.ZERO
	var now := main_body.global_transform.basis.inverse() * _leg_body.global_transform.basis
	return (now * _leg_rest.inverse()).get_euler() * (180.0 / PI)


var _pin_body = null
var _pin_rest := Vector3.ZERO
func _pin_shift() -> Vector3:
	if _pin_body == null:
		for item in spawner.all_bodies():
			for piece in spawner._body_pieces.get(item, []):
				if spawner._uid_of(piece) == int(uids.get("nose_pin", -1)) and item != main_body:
					_pin_body = item
		if _pin_body == null:
			return Vector3.ZERO
		_pin_rest = main_body.global_transform.affine_inverse() * _pin_body.global_position
	if not is_instance_valid(_pin_body):
		return Vector3.ZERO
	return main_body.global_transform.affine_inverse() * _pin_body.global_position - _pin_rest


## Side slip of every wheel, nose first: degrees between where a wheel rolls
## and where it moves, with its height above the main body's origin.
func _slips() -> String:
	var out := []
	var inv := main_body.global_transform.affine_inverse()
	for item in spawner.all_bodies():
		if item == main_body or not is_instance_valid(item):
			continue
		var wheel := false
		for piece in spawner._body_pieces.get(item, []):
			var rec: Dictionary = spawner._records.get(spawner._uid_of(piece), {})
			if rec.get("type", "") == "wheel":
				wheel = true
		if not wheel:
			continue
		var v: Vector3 = item.linear_velocity
		v.y = 0.0
		if v.length() < 1.0:
			continue
		var axle: Vector3 = item.global_transform.basis.x
		axle.y = 0.0
		var roll := axle.cross(Vector3.UP).normalized()
		var ang := rad_to_deg(roll.signed_angle_to(v.normalized(), Vector3.UP))
		ang = wrapf(ang, -90.0, 90.0)
		out.append([(inv * item.global_position).z, ang])
	out.sort_custom(func(a, b): return a[0] > b[0])
	var txt := ""
	for e in out:
		txt += "z%.0f:%.0f " % [e[0], e[1]]
	return txt


## The whole plane's mass and the share of it the nose wheels carry, from
## where its centre of mass sits between the nose and main wheels.
func _balance() -> String:
	var inv := main_body.global_transform.affine_inverse()
	var mass := 0.0
	var moment := Vector3.ZERO
	var nose_z := -INF
	var main_z := INF
	for item in spawner.all_bodies():
		if not is_instance_valid(item) or not (item is RigidBody3D):
			continue
		var com: Vector3 = inv * (item.global_transform * item.center_of_mass)
		mass += item.mass
		moment += com * item.mass
		for piece in spawner._body_pieces.get(item, []):
			var rec: Dictionary = spawner._records.get(spawner._uid_of(piece), {})
			if rec.get("type", "") == "wheel":
				var z: float = (inv * item.global_position).z
				nose_z = maxf(nose_z, z)
				main_z = minf(main_z, z)
	var c := moment / mass
	return "%.0f kg, CoM z %.2f, nose wheels z %.2f, mains z %.2f, nose share %.0f%%" % [
			mass, c.z, nose_z, main_z, 100.0 * (c.z - main_z) / (nose_z - main_z)]


## Which of the plane's bodies touch something outside the plane: the part
## types in each and how far forward it sits.
func _touching() -> String:
	var inv := main_body.global_transform.affine_inverse()
	var mine := {}
	for item in spawner.all_bodies():
		mine[item] = true
	var txt := ""
	for item in spawner.all_bodies():
		if not is_instance_valid(item) or not (item is RigidBody3D):
			continue
		if not item.contact_monitor:
			item.contact_monitor = true
			item.max_contacts_reported = 8
			continue
		var hit := false
		var what := ""
		for other in item.get_colliding_bodies():
			if not mine.has(other):
				hit = true
				if OS.get_environment("GT_WHAT") != "":
					var at: Vector3 = inv * item.global_position
					what += " %s(%s) at x%.0f" % [other.name, other.get_parent().name if other.get_parent() else "", at.x]
		if hit:
			var kinds := {}
			for piece in spawner._body_pieces.get(item, []):
				kinds[spawner._records.get(spawner._uid_of(piece), {}).get("type", "?")] = true
			txt += "[%s z%.0f%s] " % [",".join(kinds.keys()) if what == "" else "", (inv * item.global_position).z, what]
	return txt


func _doors() -> String:
	return "%.0f/%.0f" % [_out("nose_door_0", "angle"), _out("nose_door_1", "angle")]


func _map_uids() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(file))
	var parts: Array = data["parts"]
	var width := int(data.get("pad_width_blocks", BuildGrid.OLD_WIDTH))
	var shift := (BuildGrid.SIZE.x - width) / 2 * 200 if width < BuildGrid.SIZE.x else 0
	var by_place := {}
	for uid in grid.all_uids():
		var record: Dictionary = grid.get_part(uid)
		by_place["%s %s" % [record["type"], str(record["pos"])]] = uid
	for name in names:
		var entry: Dictionary = parts[int(names[name])]
		var p: Array = entry["pos"]
		var pos := Vector3i(roundi(float(p[0]) * 200.0) + shift, roundi(float(p[1]) * 200.0), roundi(float(p[2]) * 200.0))
		var uid := int(by_place.get("%s %s" % [entry["type"], str(pos)], 0))
		if uid != 0:
			uids[name] = uid


func _surface_below(point: Vector3) -> float:
	var skip: Array[RID] = []
	for body in spawner.all_bodies():
		skip.append((body as RigidBody3D).get_rid())
	var ray := PhysicsRayQueryParameters3D.create(point + Vector3.UP * 50.0, point + Vector3.DOWN * 3000.0)
	ray.exclude = skip
	var hit := main_body.get_world_3d().direct_space_state.intersect_ray(ray)
	return float((hit["position"] as Vector3).y) if not hit.is_empty() else NAN


## Height of the wheels over the ground under the jet: 0 standing.
func _agl() -> float:
	var p := main_body.global_position
	return p.y - _surface_below(p) - pad_offset


func _pitch() -> float:
	return rad_to_deg(asin(clampf(main_body.global_transform.basis.z.y, -1, 1)))


func _roll() -> float:
	var b := main_body.global_transform.basis
	return rad_to_deg(atan2(b.x.y, b.y.y))


func _heading() -> float:
	var nose := main_body.global_transform.basis.z
	return rad_to_deg(atan2(nose.x, nose.z))


func _fwd() -> float:
	return main_body.linear_velocity.dot(main_body.global_transform.basis.z)


func _runway() -> Array:
	var terrain: Node = main.get_node("Terrain")
	var runway: Dictionary = terrain.world["runways"][0]
	var centre: Array = runway["centre"]
	var heading := deg_to_rad(float(runway["heading"]))
	var along := Vector2(sin(heading), -cos(heading))
	var start := Vector2(float(centre[0]), float(centre[1])) - along * (float(runway["length"]) * 0.5 - 80.0)
	return [start, along, float(runway["length"])]


## Puts the jet over the runway's start at `height` m (0: standing on it),
## nose along it, moving at `v`.
func _place(height: float, v: float, back := 0.0) -> void:
	var rw := _runway()
	var along: Vector2 = rw[1]
	var start: Vector2 = (rw[0] as Vector2) - along * back
	var pivot: Vector3 = main_body.global_position
	var nose: Vector3 = main_body.global_transform.basis.z
	var dir := Vector3(along.x, 0.0, along.y).normalized()
	# Level first, about the main body.
	var level := Basis(Vector3.UP.cross(dir).normalized(), Vector3.UP, dir)
	# GT_PITCH: degrees nose up for the landing placement, for a plane that
	# stands nose up on its gear (the B-2), so it lands main wheels first.
	if height < 1.0 and OS.get_environment("GT_PITCH") != "":
		level = Basis(level.x, -deg_to_rad(float(OS.get_environment("GT_PITCH")))) * level
	var turn := level * main_body.global_transform.basis.inverse()
	if height == 0.0:
		turn = Basis(Vector3.UP, atan2(along.x, along.y) - atan2(nose.x, nose.z))
	var target := Origin.to_world(Vector3(start.x, 0.0, start.y))
	var there := _surface_below(Vector3(target.x, pivot.y + 2000.0, target.z))
	if is_nan(there) and back > 0.0:
		print("GEAR: no ground %.0f m back, placing at the runway start" % back)
		_place(height, v, 0.0)
		return
	target.y = there + pad_offset + height + 0.15
	# The spawner's own teleport moves the joints too and forgets the bodies'
	# past speeds, so the jump is not taken for a crash.
	spawner.teleport(Transform3D(turn, target - turn * pivot))
	for body in spawner.all_bodies():
		var rb := body as RigidBody3D
		rb.linear_velocity = dir * v
		rb.angular_velocity = Vector3.ZERO
	main.get_node("Player").global_position += target - pivot


## Flies a climb rate with the stick and wings level, and holds `v` with the
## throttle (when asked).
func _fly(held: Dictionary, climb: float, hold_speed: bool) -> void:
	var b := main_body.global_transform.basis
	if hold_speed and not held.has(RT):
		held[RT] = clampf((speed - _fwd()) * 0.08 + 0.45, 0.0, 1.0)
	var v := maxf(main_body.linear_velocity.length(), 40.0)
	var gamma := rad_to_deg(asin(clampf(climb / v, -0.5, 0.5)))
	var path := rad_to_deg(asin(clampf(main_body.linear_velocity.y / v, -1.0, 1.0)))
	var pitch := _pitch()
	var want := clampf(gamma + (pitch - path), -15.0, 20.0)
	var rate := rad_to_deg((b.inverse() * main_body.angular_velocity).x)
	held[PY] = clampf((want - pitch) * 0.03 - rate * 0.004, -0.5, 0.5)
	held[PX] = clampf(-_roll() * 0.015, -0.6, 0.6)


func _say(line: String) -> void:
	print("GEAR: " + line)
	report.append(line)


func _next(name: String) -> void:
	phase = name
	clock = 0.0
	print("GEAR: --- ", name)


func _process(delta: float) -> bool:
	frame += 1
	if frame == 1:
		spawner = main.get_node("Spawner")
		grid = main.get_node("BuildGrid")
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame == 8:
		var save_name := "_gear_test"
		DirAccess.copy_absolute(file, SaveManager.path_for(save_name))
		var result: Dictionary = SaveManager.load_build(grid, save_name)
		DirAccess.remove_absolute(SaveManager.path_for(save_name))
		print("GEAR: loaded ", result)
		_map_uids()
		main.get_node("BuildController").toggle_spawn()
		main_body = spawner.heaviest_body()
		spawner.part_destroyed.connect(_on_destroyed)
		main.get_node("BuildController").sit_in(spawner)
		main.get_node("Player").damage_enabled = false
		print("GEAR: names found ", uids.keys().filter(func(k): return str(k).begins_with("nose_")))
	if frame >= 8:
		var weather: Node = main.get_node("Weather")
		weather.wind_override = 0.0
		weather.gust = 0.0
	if frame <= 10:
		return false
	if frame == 11:
		_next("pad")
	if not is_instance_valid(main_body):
		print("GEAR: the main body is gone")
		return true
	_log_breaks()
	var held := {}
	clock += delta
	var leg := _leg()
	if OS.get_environment("GT_PUSH") != "" and phase == "pad" and clock > 1.5 and clock < 3.5:
		# A shove on the nose leg toward folding, to see the lock hold.
		for item in spawner.all_bodies():
			for piece in spawner._body_pieces.get(item, []):
				if spawner._uid_of(piece) == int(uids.get("nose_brake", -1)) and item != main_body:
					var axis: Vector3 = main_body.global_transform.basis.x
					(item as RigidBody3D).apply_torque(axis * float(OS.get_environment("GT_PUSH")))
	match phase:
		"pad":
			if clock > 4.0:
				pad_offset = main_body.global_position.y - _surface_below(main_body.global_position)
				_say("balance: " + _balance())
				_say("pad: pitch %.1f, nose leg %.1f deg, doors %s" % [_pitch(), leg, _doors()])
				_place(0.0, 0.0)
				_next("taxi")
		"taxi":
			if clock < 8.0:
				held[RT] = clampf((12.0 - _fwd()) * 0.1 + 0.3, 0.0, 0.6)
			elif clock < 16.0:
				if clock - delta < 8.0:
					hdg0 = _heading()
					leg_max = leg
					leg_min = leg
				held[RT] = clampf((8.0 - _fwd()) * 0.1 + 0.25, 0.0, 0.6)
				held[RUDDER_R] = 1.0
				held[PX] = float(OS.get_environment("GT_PX")) if OS.get_environment("GT_PX") != "" else 1.0
				leg_max = maxf(leg_max, leg)
				leg_min = minf(leg_min, leg)
			else:
				_say("taxi turn: %.0f deg of heading in 8 s at %.1f m/s, steering %.0f deg, nose leg %.1f to %.1f deg" % [
						wrapf(_heading() - hdg0, -180, 180), _fwd(), _out("steer", "angle"), leg_min, leg_max])
				if OS.get_environment("GT_STOP") == "taxi":
					quit(0)
					return true
				_place(400.0, speed)
				_next("up")
		"up":
			_fly(held, 0.0, true)
			if clock > 8.0:
				_say("in the air, gear up: nose leg %.1f deg, doors %s" % [leg, _doors()])
				if toggle:
					_next("down")
				else:
					# Gear by height only: down by itself below its height.
					if OS.get_environment("GT_LAND") != "":
						land_speed = float(OS.get_environment("GT_LAND"))
					_place(25.0, speed)
					_next("lower")
		"down":
			_fly(held, 0.0, true)
			if clock < 0.3:
				held[GEAR] = 1.0
			if clock > 8.0:
				_say("in the air, D-pad up: nose leg %.1f deg, doors %s" % [leg, _doors()])
				_next("reup")
		"reup":
			_fly(held, 0.0, true)
			if clock < 0.3:
				held[GEAR] = 1.0
			if clock > 8.0:
				_say("D-pad up again: nose leg %.1f deg, doors %s" % [leg, _doors()])
				_next("lower")
		"lower":
			_fly(held, 0.0, true)
			if clock < 0.3 and toggle:
				held[GEAR] = 1.0
			if clock > 8.0:
				if not toggle:
					_say("below its height, gear down: nose leg %.1f deg, doors %s" % [leg, _doors()])
				# Just over the runway's start with the gear down, so the
				# jet touches down with the whole runway ahead of it.
				if OS.get_environment("GT_LAND") != "":
					land_speed = float(OS.get_environment("GT_LAND"))
				speed = land_speed
				_place(0.15, land_speed)
				_next("land")
		"land":
			var agl := _agl()
			if not touched:
				# Settle level first, then come down gently; the gear comes
				# down by itself below its height.
				var sink := -1.0
				_fly(held, sink, true)
				if clock > 0.1 and agl < 0.3:
					touched = true
					sink_at_touch = main_body.linear_velocity.y
					touch_pos = main_body.global_position
					leg_max = leg
					leg_min = leg
					_say("touchdown at %.1f m/s, sinking %.1f m/s, pitch %.1f, nose leg %.1f deg, doors %s (%.0f s after 0.15 m)" % [
							_fwd(), -sink_at_touch, _pitch(), leg, _doors(), clock])
					clock = 0.0
				elif clock > 90.0:
					_say("no touchdown in 90 s, agl %.1f" % agl)
					return _end()
			else:
				held[RT] = 0.0
				# GT_ROLL=0: no reverse thrust and no stick on the roll-out,
				# for a plane with neither for the runway (the B-2).
				if OS.get_environment("GT_ROLL") != "0":
					held[REVERSE] = 1.0
					held[PY] = -0.3
				leg_max = maxf(leg_max, leg)
				leg_min = minf(leg_min, leg)
				if clock > 25.0 or (clock > 3.0 and absf(_fwd()) < 1.0):
					_say("roll-out: %.0f m, %.1f m/s left after %.0f s, pitch %.1f, nose leg %.1f to %.1f deg, heading drift %.1f" % [
							(main_body.global_position - touch_pos).length(), _fwd(), clock, _pitch(), leg_min, leg_max,
							wrapf(_heading() - rad_to_deg(atan2(_runway()[1].x, _runway()[1].y)), -180, 180)])
					return _end()
	Gamepad.fake = held
	if fmod(clock, 1.0) < delta:
		print("GEAR: %s %4.0fs pitch %5.1f roll %5.1f fwd %6.1f vy %5.1f agl %6.1f | leg %5.1f doors %s steer %.0f pin %.2f turn %s" % [
				phase, clock, _pitch(), _roll(), _fwd(), main_body.linear_velocity.y, _agl() if pad_offset != 0.0 else NAN,
				leg, _doors(), _out("steer", "angle"), _out("nose_pin", "length"), str(_leg_turn().snapped(Vector3.ONE * 0.1)) + " pinmove " + str(_pin_shift().snapped(Vector3.ONE * 0.01)) + " slip " + _slips() + " touch " + _touching()])
	return false


func _end() -> bool:
	_say("%d parts lost" % lost)
	print("GEAR: SUMMARY\n  " + "\n  ".join(report))
	return true


func _on_destroyed(uid: int, type: String, _at: Vector3, _props: Dictionary) -> void:
	if spawner.is_payload(uid):
		return
	lost += 1
	print("GEAR:   LOST part %d (%s)" % [uid, type])


func _log_breaks() -> void:
	var log_node = FailureLog.instance
	if log_node == null:
		return
	var entries: Array = log_node._entries
	while seen_breaks < entries.size():
		print("GEAR:   BREAK ", entries[seen_breaks]["text"])
		seen_breaks += 1
