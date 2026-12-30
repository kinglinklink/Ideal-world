extends SceneTree
## Tests carrier operations (Build 50).
##     godot --headless --path . -s tools/carrier_test.gd -- <mode>
## circle: the carrier steams round its circle on open water at about 6 m/s;
##   an F-35 parked on the deck rides along with it, staying put on the deck.
## launch: the F-35 sits with its launch bar on the catapult; it is hooked
##   on, and the catapult throws it to 70 m/s or more (relative to the deck)
##   within about 2.6 s.
## trap1 .. trap4: the F-35 rolls in along the angled deck at 65 m/s with its
##   hook just short of that wire: that wire catches it and stops it within
##   about 110 m, with no parts lost.
## bolter: the F-35 crosses the wires with its hook above their reach: no
##   wire catches it.
## Prints CARRIER: ok / FAIL lines and CARRIER: N failures.

const SaveManager = preload("res://scripts/save_manager.gd")
const Origin = preload("res://scripts/origin.gd")
const Traffic = preload("res://scripts/traffic.gd")
const MapInfo = preload("res://scripts/map_info.gd")

var main: Node
var grid: Node
var spawner: Node
var controller: Node
var ops: Node
var frame := 0
var mode := ""
var failures := 0
var clock := 0.0
var stage := 0
var marks: Dictionary = {}
var lost := 0
var hook := 0
var bar := 0
var ground_gap: Dictionary = {}   # uid -> height above the wheels' bottoms at the spawn
var spawn_basis := Basis.IDENTITY


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	mode = args[0] if not args.is_empty() else "circle"
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _check(ok: bool, text: String) -> void:
	print("CARRIER: ", "ok    " if ok else "FAIL  ", text)
	if not ok:
		failures += 1


func _finish() -> bool:
	print("CARRIER: %d failures" % failures)
	return true


func _on_destroyed(_uid: int, type: String, _at: Vector3, _props: Dictionary) -> void:
	lost += 1
	print("CARRIER: lost a ", type)


func _process(delta: float) -> bool:
	frame += 1
	if frame == 1:
		spawner = main.get_node("Spawner")
		grid = main.get_node("BuildGrid")
		controller = main.get_node("BuildController")
		ops = main.get_node("CarrierOps")
	if frame == 5:
		main.get_node("Menus").start_game()
		Traffic.enabled = false
	if frame == 8:
		var save_name := "_carrier_test"
		DirAccess.copy_absolute("res://saves/F-35 Lightning II.json", SaveManager.path_for(save_name))
		var result: Dictionary = SaveManager.load_build(grid, save_name)
		DirAccess.remove_absolute(SaveManager.path_for(save_name))
		print("CARRIER: loaded ", result)
		controller.toggle_spawn()
		var weather: Node = main.get_node("Weather")
		weather.wind_override = 0.0
		weather.gust = 0.0
		_measure_gear()
		spawner.part_destroyed.connect(_on_destroyed)
		_check(ops.ship != null, "the carrier is there")
		_check(hook != 0 and bar != 0, "the F-35 has a tailhook and a launch bar")
	if frame < 9:
		return false
	clock += delta
	match mode:
		"circle":
			return _run_circle()
		"launch":
			return _run_launch()
		"trap1", "trap2", "trap3", "trap4":
			return _run_trap(int(mode.substr(4)))
		"bolter":
			return _run_bolter()
	_check(false, "unknown mode " + mode)
	return _finish()


## Where the hook and the bar sit above the bottoms of the wheels, on the pad.
func _measure_gear() -> void:
	var records: Dictionary = spawner.all_records()
	var bottom := INF
	for key in records:
		var record: Dictionary = records[key]
		match str(record.get("type", "")):
			"tailhook":
				hook = int(key)
			"launch_bar":
				bar = int(key)
			"wheel":
				var place: Array = spawner.part_place(int(key))
				var size: Vector3i = record.get("size", Vector3i.ZERO)   # in grid steps of 1.25 mm
				bottom = minf(bottom, (place[0] as Vector3).y - size.y * 0.000625)
	# Wheel blocks (Build 85 on): each wheel is a ray below its block, so its
	# bottom is where the spawner would stand it. Without this the converted
	# F-35 had no bottom at all (INF), was put at minus infinity and crashed
	# the game in terrain.gd.
	for point in spawner.wheel_bottoms():
		bottom = minf(bottom, (point as Vector3).y)
	if not is_finite(bottom):
		_check(false, "the F-35 has wheels to stand on")
		bottom = 0.0
	for uid in [hook, bar]:
		if uid != 0:
			ground_gap[uid] = (spawner.part_place(uid)[0] as Vector3).y - bottom
	spawn_basis = spawner.heaviest_body().global_transform.basis
	print("CARRIER: hook %.2f m and bar %.2f m above the wheels' bottoms" % [float(ground_gap.get(hook, 0.0)), float(ground_gap.get(bar, 0.0))])


## Puts the jet's part `uid` at `local` (the ship's frame; its height is the
## deck plus the part's own height on its wheels plus `lift`), nose along
## `forward` (the ship's frame), moving with the deck plus `speed` m/s.
func _place(uid: int, local: Vector3, forward: Vector3, lift: float, speed: float) -> void:
	var ship_xf: Transform3D = ops.ship.global_transform
	var fwd := ship_xf.basis * forward
	fwd = Vector3(fwd.x, 0.0, fwd.z).normalized()
	var want := Basis(Vector3.UP.cross(fwd).normalized(), Vector3.UP, fwd)
	var turn := want * spawn_basis.inverse()
	var part_at: Vector3 = spawner.part_place(uid)[0]
	var target := ship_xf * Vector3(local.x, ops.DECK_Y, local.z) + Vector3.UP * (float(ground_gap[uid]) + lift + 0.08)
	spawner.teleport(Transform3D(turn, target - turn * part_at))
	for item in spawner.all_bodies():
		var body := item as RigidBody3D
		body.linear_velocity = ops.deck_velocity(body.global_position) + fwd * speed
		body.angular_velocity = ops.ship.constant_angular_velocity
	spawner._speed_history.clear()


func _local(uid: int) -> Vector3:
	return ops.ship.global_transform.affine_inverse() * (spawner.part_place(uid)[0] as Vector3)


func _relative_speed() -> Vector3:
	var body: RigidBody3D = spawner.heaviest_body()
	return ops.ship.global_transform.basis.inverse() * (body.linear_velocity - ops.deck_velocity(body.global_position))


func _water_under_ship() -> bool:
	var at: Vector3 = ops.ship.transform.origin
	var terrain: Node = main.get_node("Terrain")
	return float(terrain.height_at(at.x, at.z)) < MapInfo.LAKE_Y - 4.0


func _run_circle() -> bool:
	if stage == 0:
		_check(float(ops.radius) > 0.0, "the carrier steams round a %.0f m circle" % float(ops.radius))
		_check(_water_under_ship(), "it starts on open water")
		_place(bar, Vector3(90.0, 0.0, -300.0), Vector3(0, 0, -1), 0.0, 0.0)
		marks["t"] = clock
		marks["ship"] = ops.ship.transform.origin
		marks["heading"] = ops.ship.transform.basis.z
		stage = 1
		return false
	if clock - float(marks["t"]) < 1.0:
		return false
	if stage == 1:
		marks["spot"] = _local(bar)   # where it settled
		marks["t1"] = clock
		stage = 2
		return false
	if clock - float(marks["t1"]) < 15.0:
		return false
	var moved: Vector3 = ops.ship.transform.origin - (marks["ship"] as Vector3)
	var seconds := clock - float(marks["t"])
	var speed := Vector2(moved.x, moved.z).length() / seconds
	var turned: float = rad_to_deg((marks["heading"] as Vector3).angle_to(ops.ship.transform.basis.z))
	print("CARRIER: moved %.0f m in %.0f s (%.1f m/s), turned %.2f degrees" % [Vector2(moved.x, moved.z).length(), seconds, speed, turned])
	_check(speed > 5.0 and speed < 7.0, "it moves at about 6 m/s")
	_check(turned > 0.05, "it turns as it goes round")
	_check(_water_under_ship(), "it is still on open water")
	var drift: Vector3 = _local(bar) - (marks["spot"] as Vector3)
	var who := "seated" if stage == 3 else ("parked" if bool(spawner.parked) else "left")
	print("CARRIER: the %s jet drifted %.2f m along the deck, %.2f m up" % [who, Vector2(drift.x, drift.z).length(), drift.y])
	_check(Vector2(drift.x, drift.z).length() < 3.0 and absf(drift.y) < 1.0, "the %s jet rides along with the deck" % who)
	if stage == 2:
		# Again with the pilot in it, so it is not parked.
		_check(controller.sit_in(spawner), "the pilot sits in the jet")
		stage = 3
		marks["t"] = clock - 1.0
		marks["ship"] = ops.ship.transform.origin
		marks["heading"] = ops.ship.transform.basis.z
		marks["spot"] = _local(bar)
		marks["t1"] = clock
		return false
	_check(lost == 0, "no parts lost")
	return _finish()


func _run_launch() -> bool:
	if stage == 0:
		controller.sit_in(spawner)
		_place(bar, ops.CAT_START, ops.CAT_DIR, 0.0, 0.0)
		marks["t"] = clock
		stage = 1
		return false
	if stage == 1:
		if clock - float(marks["t"]) < 1.5:
			return false
		_check(ops.on_catapult(spawner), "the launch bar is hooked on the catapult")
		_check(float((spawner._outputs.get(bar, {}) as Dictionary).get("hooked", 0.0)) == 1.0, "its Hooked output is on")
		_check(ops.launch(spawner), "the catapult fires")
		marks["t"] = clock
		marks["from"] = _local(bar)
		marks["top"] = 0.0
		stage = 2
		return false
	var speed := -_relative_speed().z
	marks["top"] = maxf(float(marks["top"]), speed)
	if ops.launching(spawner) and clock - float(marks["t"]) < 4.0:
		return false
	var took := clock - float(marks["t"])
	var run := (_local(bar) - (marks["from"] as Vector3)).length()
	print("CARRIER: %.1f m/s after %.2f s and %.0f m of stroke" % [float(marks["top"]), took, run])
	_check(float(marks["top"]) >= 70.0, "it leaves the catapult at 70 m/s or more")
	_check(took <= 2.8, "within about 2.6 s")
	_check(lost == 0, "no parts lost")
	return _finish()


func _run_trap(wire: int) -> bool:
	var angled := Basis(Vector3.UP, deg_to_rad(ops.ANGLE))
	var aft: Vector3 = angled * Vector3(0, 0, 1)
	if stage == 0:
		var along: float = float(ops.WIRES[wire - 1]) + 8.0
		controller.sit_in(spawner)
		_place(hook, ops.ANGLED_CENTRE + aft * along, -aft, 0.0, 65.0)
		marks["t"] = clock
		marks["caught"] = 0
		stage = 1
		return false
	var trap: Dictionary = ops.trapped(spawner)
	if not trap.is_empty():
		marks["caught"] = int(trap["wire"])
	if OS.has_environment("CARRIER_TRACE") and Engine.get_process_frames() % 20 == 0:
		var nose: Vector3 = spawner.heaviest_body().global_transform.basis.z
		print("CARRIER: t %.1f hook %.2f m up, pitch %.1f, speed %.1f" % [clock - float(marks["t"]), _local(hook).y - ops.DECK_Y, rad_to_deg(asin(clampf(nose.y, -1, 1))), Vector2(_relative_speed().x, _relative_speed().z).length()])
	if clock - float(marks["t"]) < 1.0 or (not trap.is_empty() and clock - float(marks["t"]) < 10.0):
		return false
	var lines: Array = ops.log_lines
	print("CARRIER: ", lines)
	var stopped := -1.0
	for line in lines:
		if str(line).begins_with("stopped in "):
			stopped = float(str(line).split(" ")[2])
	var rel := _relative_speed()
	_check(int(marks["caught"]) == wire, "the hook catches wire %d (caught %d)" % [wire, int(marks["caught"])])
	_check(stopped > 0.0 and stopped <= 110.0, "stopped in %.0f m (about 100 m)" % stopped)
	_check(Vector2(rel.x, rel.z).length() < 2.0, "at rest on the deck (%.1f m/s)" % Vector2(rel.x, rel.z).length())
	_check(lost == 0, "no parts lost")
	return _finish()


func _run_bolter() -> bool:
	var angled := Basis(Vector3.UP, deg_to_rad(ops.ANGLE))
	var aft: Vector3 = angled * Vector3(0, 0, 1)
	if stage == 0:
		controller.sit_in(spawner)
		_place(hook, ops.ANGLED_CENTRE + aft * (float(ops.WIRES[0]) + 30.0), -aft, 14.0, 80.0)
		marks["t"] = clock
		stage = 1
		return false
	if not ops.trapped(spawner).is_empty():
		_check(false, "no wire may catch a hook above their reach")
		return _finish()
	var along: float = (_local(hook) - ops.ANGLED_CENTRE).dot(aft)
	if along > float(ops.WIRES[3]) - 20.0 and clock - float(marks["t"]) < 4.0:
		return false
	print("CARRIER: ", ops.log_lines)
	var missed := 0
	for line in ops.log_lines:
		if str(line).begins_with("missed wire"):
			missed += 1
	_check(along < float(ops.WIRES[3]), "the jet passes all four wires")
	_check(missed == 4, "all four wires missed (a bolter)")
	return _finish()
