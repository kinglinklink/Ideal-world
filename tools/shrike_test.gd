extends "res://tools/f35_test.gd"
## Flight tests for the Shrike (tools/make_shrike.py): the F-35's test
## (tools/f35_test.gd), whose modes it all takes, with a test pilot for a jet
## with g limits, and a few modes of its own:
##     godot --headless --path . -s tools/shrike_test.gd -- "$PWD/saves/Shrike.json" <mode> [nofail]
## (for saves/Shrike.json the part names come from tools/shrike.names.json)
## weigh: its weight and centre of mass, spawned on the pad.
## slow: level at 100 m/s for 20 s. swing: decoupled at 150 m/s, the nose
## pitched, then yawed, past 90 degrees off the path, and back
## (SHRIKE_SPEED=300 for another speed). doors: a missile's press, then a
## bomb's, and how far each bay door stands open. SHRIKE_HZ=120 runs any of
## them at Settings > World's 120 physics steps a second.
## f35_test's own modes: ground, takeoff, air, hyper, vtol, bench, stop, flip,
## sweep, ladder, and the weapons' and defences' (missile, zones, spread,
## radarcue, fallback, bomb, bombfloor, radar, flare, chaff, ecm, stealth).

const OWN := ["weigh", "slow", "swing", "doors"]
const STICK_CURVE := 1.6
const STICK_DEAD := 0.1
const SWING := [
	[2.0, {}, "level at 150 m/s", true],
	[0.15, {L3: 1.0}, "L3 tap: decoupled on", true],
	[0.4, {}, "hands off", false],
	[1.0, {PY: 1.0}, "full stick back", false],
	[0.8, {}, "hands off: the nose stays where it points", false],
	[0.15, {L3: 1.0}, "decoupled off", false],
	[8.0, {}, "the test pilot levels it", true],
	[0.15, {L3: 1.0}, "decoupled on", true],
	[0.4, {}, "hands off", false],
	[1.0, {"D-pad right": 1.0}, "full rudder", false],
	[0.8, {}, "hands off", false],
	[0.15, {L3: 1.0}, "decoupled off", false],
	[8.0, {}, "the test pilot levels it", true],
	[0.5, {}, "done", true],
]
var own_mode := ""
var nose_z := 45.0                       # m: where the nose's tip is on the pad
var names_file := "res://tools/shrike.names.json"   # for the build in saves/
var own_frame := 0
var worst_off := 0.0
var lowest := INF
var highest := -INF


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg in OWN:
			own_mode = arg
	mode = "air"
	super()
	if (names as Dictionary).is_empty():   # saves/Shrike.json: its names are kept here
		names = JSON.parse_string(FileAccess.get_file_as_string(names_file))


## The stick for a pitch rate in degrees a second: the way back through the
## controller's dead zone and curve and the jet's own rate and g limits.
func _stick_for(rate: float, full: float) -> float:
	var share := clampf(absf(rate) / maxf(full, 0.5), 0.0, 1.0)
	if share < 0.002:
		return 0.0
	return signf(rate) * (STICK_DEAD + (1.0 - STICK_DEAD) * pow(share, 1.0 / STICK_CURVE))


func _pilot(held: Dictionary, hold: bool, height: float) -> void:
	var b := main_body.global_transform.basis
	var v := maxf(main_body.linear_velocity.length(), 30.0)
	if not held.has(RT):
		held[RT] = clampf((cruise - main_body.linear_velocity.dot(b.z)) * 0.08 + 0.3, 0.0, 1.0)
	if not hold:
		return
	var roll := rad_to_deg(atan2(b.x.y, b.y.y))
	var pitch := rad_to_deg(asin(clampf(b.z.y, -1, 1)))
	var alt: float = Origin.to_map(main_body.global_position).y
	var climb := clampf((height - alt) * 0.15, -0.25 * v, 0.25 * v)
	var gamma := rad_to_deg(asin(clampf(climb / v, -0.5, 0.5)))
	var path := rad_to_deg(asin(clampf(main_body.linear_velocity.y / v, -1.0, 1.0)))
	if not held.has(PY):
		var full := minf(60.0, 12.0 * 9.81 * 57.3 / v)
		var ask := clampf(gamma + clampf(pitch - path, -10.0, 15.0) - pitch, -20.0, 20.0) * 1.5
		held[PY] = _stick_for(ask if absf(roll) < 70.0 else 0.0, full)
	if not held.has(PX):
		held[PX] = _stick_for(clampf(-roll * 2.0, -90.0, 90.0), 200.0)


func _process(delta: float) -> bool:
	# SHRIKE_HZ=120: the physics at Settings > World's 120 steps a second.
	if frame == 6 and OS.get_environment("SHRIKE_HZ") != "":
		Engine.physics_ticks_per_second = int(OS.get_environment("SHRIKE_HZ"))
	if own_mode == "":
		return super(delta)
	if frame < 12:
		if own_mode != "weigh":
			cruise = 100.0 if own_mode == "slow" else float(OS.get_environment("SHRIKE_SPEED")) if OS.get_environment("SHRIKE_SPEED") != "" else 150.0
		return super(delta)
	if frame == 12:
		frame += 1
		_pad_y = Origin.to_map(main_body.global_position).y
		if own_mode != "weigh":
			_reset_to(Origin.to_map(main_body.global_position) + Vector3(0, 1500.0, 0),
					_flat(main_body.global_transform.basis.z), cruise)
		return false
	if not is_instance_valid(main_body):
		print("SHRIKE: the main body is gone")
		return true
	own_frame += 1
	_log_breaks()
	match own_mode:
		"weigh":
			if own_frame == 30:
				_weigh("on the pad")
				return true
		"slow":
			return _slow(delta)
		"swing":
			return _swing(delta)
		"doors":
			return _doors(delta)
	return false


## Level at 150 m/s: a missile's press, then a bomb's, and how far each bay
## door stands open while it lasts.
func _doors(delta: float) -> bool:
	var held := {}
	if clock > 2.0 and clock < 2.1:
		held[CIRCLE] = 1.0
	if clock > 5.0 and clock < 5.1:
		held[SQUARE] = 1.0
	_pilot(held, true, 1500.0 + _pad_y)
	Gamepad.fake = held
	clock += delta
	if clock > 1.9 and fmod(clock, 0.1) < delta:
		var line := ""
		for i in 4:
			line += " %.0f" % _out("door_%d" % i, "angle")
		print("SHRIKE: %4.2fs doors at%s degrees, open signal %.0f" % [clock, line, _out("g_doors", "result")])
	return clock > 8.0


func _weigh(when: String) -> void:
	var mass := 0.0
	var sum := Vector3.ZERO
	for item in spawner.all_bodies():
		var body := item as RigidBody3D
		mass += body.mass
		sum += body.mass * (body.global_transform * body.center_of_mass)
	# Measured from the attitude sensor, whose place in the build is known.
	var uid := int(uids["att"])
	var known := Vector3(grid.get_part(uid)["pos"] as Vector3i) / 800.0
	var there: Vector3 = main_body.global_transform * (spawner._pieces[uid * 8]["centre"] as Vector3)
	var at := known + main_body.global_transform.basis.inverse() * (sum / mass - there)
	print("SHRIKE: %s: %.0f kg in %d bodies, centre of mass %.3f m back, %.3f m up, %.3f m left" % [when, mass,
			spawner.all_bodies().size(), nose_z - at.z, at.y, at.x - 64.0])


func _slow(delta: float) -> bool:
	var held := {}
	_pilot(held, true, 1500.0 + _pad_y)
	Gamepad.fake = held
	clock += delta
	if clock > 10.0:
		var alt := Origin.to_map(main_body.global_position).y
		lowest = minf(lowest, alt)
		highest = maxf(highest, alt)
	if fmod(clock, 2.0) < delta:
		print("SHRIKE: %4.1fs %s aoa %.1f throttle %.2f" % [clock, _attitude(), _out("g_aoa", "result"), float(held[RT])])
	if clock >= 30.0:
		print("SHRIKE: slow flight: the last 20 s within %.1f m of height at %.0f m/s; %d parts lost" % [highest - lowest,
				main_body.linear_velocity.length(), lost])
		return true
	return false


func _swing(delta: float) -> bool:
	if step == -1 or clock >= float(SWING[step][0]):
		if step >= 0 and str(SWING[step][2]).begins_with("hands off"):
			print("SHRIKE: nose up to %.0f degrees off the path" % worst_off)
		step += 1
		clock = 0.0
		if step >= SWING.size():
			print("SHRIKE: swing done, %s; %d parts lost" % [_attitude(), lost])
			return true
		print("SHRIKE: --- ", SWING[step][2])
	if bool(SWING[step][3]):
		worst_off = 0.0
	var held: Dictionary = (SWING[step][1] as Dictionary).duplicate()
	_pilot(held, bool(SWING[step][3]), 1500.0 + _pad_y)
	Gamepad.fake = held
	clock += delta
	var off := rad_to_deg(main_body.global_transform.basis.z.angle_to(main_body.linear_velocity))
	worst_off = maxf(worst_off, off)
	if fmod(clock, 0.25) < delta:
		print("SHRIKE: %4.2fs %s | nose %.0f off the path, g %.1f" % [clock, _attitude(), off, _out("accel", "acceleration")])
	return false
