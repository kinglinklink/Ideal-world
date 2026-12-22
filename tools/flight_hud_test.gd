extends SceneTree
## Checks the flight HUD, ILS and airport lights of Build 47:
##     godot --headless --path . -s tools/flight_hud_test.gd [-- <build.json>]
## (the F-35 if no build is given)
##   - on foot the HUD is off; sat in the build on a runway it is on, reading
##     the runway's heading, level pitch and bank, gear down and the throttle;
##   - at full throttle the throttle reads full and the speed climbs;
##   - the readings are refreshed at most 30 times a second (Build 69);
##   - H hides and shows it; Shift+H switches simple and full;
##   - the ILS: on a 3° approach to Glacier Park International the bars are
##     centred, off to the side or high they show which way to fly, beyond
##     15 km or facing away there is none, and every runway has one;
##   - every paved runway has a PAPI and approach lights.
## Prints HUD: lines, and HUD: FAIL for anything wrong.

const Origin = preload("res://scripts/origin.gd")
const SaveManager = preload("res://scripts/save_manager.gd")
const FlightHud = preload("res://scripts/flight_hud.gd")
const Gamepad = preload("res://scripts/gamepad.gd")

var main: Node
var spawner: Node
var grid: Node
var controller: Node
var hud: Node
var frame := 0
var step := 0
var wait := 0.0
var failures := 0
var file := "res://saves/F-35 Lightning II.json"
var start_speed := 0.0
var runway_heading := 0.0
var counting := false      # counting the HUD's refreshes (Build 69)
var count_time := 0.0
var count_frames := 0
var refreshes := 0
var last_read: Dictionary = {}


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if not args.is_empty():
		file = args[0]
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _check(ok: bool, text: String) -> void:
	print("HUD: %s %s" % ["ok   " if ok else "FAIL ", text])
	if not ok:
		failures += 1


func _process(delta: float) -> bool:
	frame += 1
	if frame == 1:
		spawner = main.get_node("Spawner")
		grid = main.get_node("BuildGrid")
		controller = main.get_node("BuildController")
		hud = main.get_node("FlightHud")
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame == 8:
		DirAccess.copy_absolute(ProjectSettings.globalize_path(file), SaveManager.path_for("_hud_test"))
		print("HUD: loaded ", SaveManager.load_build(grid, "_hud_test"))
		DirAccess.remove_absolute(SaveManager.path_for("_hud_test"))
		main.get_node("Player").damage_enabled = false
		_check_ils()
		_check_lights()
	if frame < 12:
		return false
	if counting:
		count_time += delta
		count_frames += 1
		if not is_same(hud.reading(), last_read):
			refreshes += 1
			last_read = hud.reading()
	if wait > 0.0:
		wait -= delta
		return false
	match step:
		0:
			_check(not hud.is_showing(), "off on foot")
			main.send_build_to_runway()
			wait = 1.0
		1:
			controller.sit_in(spawner)
			wait = 2.0
		2:
			var r: Dictionary = hud.reading()
			_check(hud.is_showing(), "on when seated in a build that flies")
			if r.is_empty():
				_check(false, "no readings")
				return _end()
			print("HUD: on the runway: heading %.1f pitch %.1f roll %.1f speed %.1f alt %.0f m gear %s throttle %.2f g %.2f" % [
				r["heading"], r["pitch"], r["roll"], r["speed"], r["altitude"], r["gear"], r["throttle"], r["g"]])
			var nearest := _nearest_runway_heading(Origin.to_map(spawner.heaviest_body().global_position))
			_check(absf(angle_difference(deg_to_rad(float(r["heading"])), deg_to_rad(nearest))) < deg_to_rad(4.0)
					or absf(angle_difference(deg_to_rad(float(r["heading"])), deg_to_rad(nearest + 180.0))) < deg_to_rad(4.0),
					"heading %.0f° matches the runway's %.0f°" % [r["heading"], nearest])
			_check(absf(float(r["pitch"])) < 5.0 and absf(float(r["roll"])) < 4.0, "level on the ground")
			_check(str(r["gear"]) == "DOWN", "gear down")
			_check(float(r["throttle"]) >= 0.0, "throttle shown")
			start_speed = float(r["speed"])
			Gamepad.fake = {"RT / R2 trigger": 1.0}
			last_read = hud.reading()
			counting = true
			wait = 4.0
		3:
			counting = false
			var per_second := refreshes / maxf(count_time, 0.001)
			print("HUD: %d refreshes in %d frames over %.2f s (%.1f a second)" % [refreshes, count_frames, count_time, per_second])
			_check(per_second <= FlightHud.RATE + 1.0, "refreshed at most %d times a second" % int(FlightHud.RATE))
			_check(refreshes >= mini(count_frames - 1, int(count_time * FlightHud.RATE * 0.75)), "refreshed every frame, or close to %d times a second" % int(FlightHud.RATE))
			var r: Dictionary = hud.reading()
			print("HUD: after 4 s of full throttle: speed %.1f m/s, throttle %.2f, aoa %.1f, mach %.3f" % [r["speed"], r["throttle"], r["aoa"], r["mach"]])
			_check(float(r["throttle"]) > 0.9, "throttle reads full")
			_check(float(r["speed"]) > start_speed + 10.0, "the speed tape climbs")
			_check(absf(float(r["mach"]) - float(r["speed"]) / 340.0) < 0.05, "Mach about speed / 340")
			Gamepad.fake = {}
			var press := InputEventKey.new()
			press.physical_keycode = KEY_H
			press.keycode = KEY_H
			press.pressed = true
			hud._unhandled_input(press)
			_check(not hud.is_showing(), "H hides it")
			hud._unhandled_input(press)
			_check(hud.is_showing(), "H shows it again")
			var was: bool = FlightHud.simple
			press.shift_pressed = true
			hud._unhandled_input(press)
			_check(FlightHud.simple != was and hud.is_showing(), "Shift+H switches simple and full, still showing")
			hud._unhandled_input(press)
			_check(FlightHud.simple == was, "Shift+H switches back")
			return _end()
	step += 1
	return false


func _end() -> bool:
	print("HUD: %d failures" % failures)
	return true


func _nearest_runway_heading(at: Vector3) -> float:
	var terrain: Node = main.get_node("Terrain")
	var best := INF
	var heading := 0.0
	for item in terrain.world["runways"]:
		var runway: Dictionary = item
		var centre: Array = runway["centre"]
		var gap := Vector2(at.x, at.z).distance_to(Vector2(float(centre[0]), float(centre[1])))
		if gap < best:
			best = gap
			heading = float(runway["heading"])
	return heading


func _check_ils() -> void:
	var terrain: Node = main.get_node("Terrain")
	var runways: Array = terrain.world["runways"]
	var gpi: Dictionary = {}
	for item in runways:
		if str((item as Dictionary)["name"]) == "Glacier Park International":
			gpi = item
	if gpi.is_empty():
		_check(false, "no Glacier Park International")
		return
	var heading := float(gpi["heading"])
	var along := Vector2(sin(deg_to_rad(heading)), -cos(deg_to_rad(heading)))
	var right := Vector2(-along.y, along.x)
	var centre: Array = gpi["centre"]
	var threshold := Vector2(float(centre[0]), float(centre[1])) - along * float(gpi["length"]) * 0.5
	var ground := float(gpi["height_mid"]) - float(gpi["slope"]) * float(gpi["length"]) * 0.5
	var only := [gpi]
	# 5 km out on the centreline, on the 3° slope to the touchdown point.
	var at := threshold - along * 5000.0
	var on := FlightHud.ils(Vector3(at.x, ground + tan(deg_to_rad(3.0)) * 5300.0, at.y), only, terrain, heading)
	print("HUD: ILS 5 km out on the slope: ", on)
	_check(not on.is_empty() and absf(float(on["localizer"])) < 0.05 and absf(float(on["glideslope"])) < 0.05,
			"on the centreline and slope, both bars centred")
	_check(not on.is_empty() and absf(float(on["distance"]) - 5000.0) < 5.0, "5.0 km to the threshold")
	var off := at + right * 300.0
	var side := FlightHud.ils(Vector3(off.x, ground + tan(deg_to_rad(3.0)) * 5300.0, off.y), only, terrain, heading)
	_check(not side.is_empty() and float(side["localizer"]) < -0.3, "300 m right of the centreline: the localizer bar sits left (%.2f)" % float(side.get("localizer", 0.0)))
	var high := FlightHud.ils(Vector3(at.x, ground + 600.0, at.y), only, terrain, heading)
	_check(not high.is_empty() and float(high["glideslope"]) < -0.5, "high: the glideslope bar sits low (%.2f)" % float(high.get("glideslope", 0.0)))
	var low := FlightHud.ils(Vector3(at.x, ground + 150.0, at.y), only, terrain, heading)
	_check(not low.is_empty() and float(low["glideslope"]) > 0.5, "low: the glideslope bar sits high (%.2f)" % float(low.get("glideslope", 0.0)))
	var far := threshold - along * 16000.0
	_check(FlightHud.ils(Vector3(far.x, ground + 840.0, far.y), only, terrain, heading).is_empty(), "16 km out: no ILS")
	_check(FlightHud.ils(Vector3(at.x, ground + 280.0, at.y), only, terrain, heading + 180.0).is_empty(), "flying away: no ILS")
	var with_ils := 0
	for item in runways:
		var runway: Dictionary = item
		var c: Array = runway["centre"]
		var h := float(runway["heading"])
		var a := Vector2(sin(deg_to_rad(h)), -cos(deg_to_rad(h)))
		var p := Vector2(float(c[0]), float(c[1])) - a * (float(runway["length"]) * 0.5 + 4000.0)
		var y: float = terrain.height_at(p.x, p.y) + 300.0
		if not FlightHud.ils(Vector3(p.x, y, p.y), [runway], terrain, h).is_empty():
			with_ils += 1
	_check(with_ils == runways.size(), "%d of %d runways have an ILS" % [with_ils, runways.size()])


func _check_lights() -> void:
	var terrain: Node = main.get_node("Terrain")
	var paved := 0
	for item in terrain.world["runways"]:
		if (item as Dictionary).has("height_mid"):
			paved += 1
	var papis := get_nodes_in_group("papi").size()
	_check(papis == paved, "a PAPI at each of the %d paved runways (%d)" % [paved, papis])
	var approach := 0
	for node in get_nodes_in_group("night_lights"):
		if node is MultiMeshInstance3D and (node as MultiMeshInstance3D).multimesh.instance_count > 200:
			approach += 1
	_check(approach >= paved, "approach lights with the runway lights at %d runways" % approach)

