extends "res://tools/shrike_test.gd"
## Flight and drone tests for the F-35 Mini (tools/make_f35_mini.py): every
## mode of tools/shrike_test.gd and tools/f35_test.gd, and for its drones:
##     godot --headless --path . -s tools/f35_mini_test.gd -- "$PWD/saves/F-35 Mini.json" <mode>
## form: a tap of D-pad up lets all six out; how well they hold formation
## straight, in a hard turn and under full afterburner; then the D-pad held,
## which must fly the jet and not order them about; then a tap brings them
## home. hunt: three enemy jets and a ground site, a tap of D-pad right.
## strike: a ground site ahead, a tap of D-pad down. guard: three radar
## missiles fired at the jet with the drones out. parked: out and home
## again on the runway. rebuild: one shot down, and back in the bay.
## gone: the jet itself lost with the drones out, then back to Build.
## SHRIKE_HZ=240 runs any of them at 240 physics steps a second.

const DRONE_MODES := ["form", "hunt", "strike", "guard", "parked", "rebuild", "gone"]
const UP := "D-pad up"
const RIGHT := "D-pad right"
const LEFT := "D-pad left"
const DOWN := "D-pad down"
# [seconds, buttons, what, pilot holds it level, set up]
const SCRIPTS := {
	"form": [
		[1.0, {}, "level at 250 m/s", true],
		[0.12, {UP: 1.0}, "tap D-pad up: launch", true],
		[7.0, {}, "six out, forming up", true],
		[3.0, {PY: 0.8, PX: 0.15}, "a hard pull", false],
		[6.0, {}, "level again", true],
		[4.0, {RT: 1.0, LT: 1.0}, "full afterburner", true],
		[6.0, {}, "slowing", true],
		[0.9, {RIGHT: 1.0}, "D-pad right held: rudder, no orders", false],
		[2.0, {}, "level", true],
		[1.0, {UP: 1.0}, "D-pad up held: the gear, no orders", true],
		[1.5, {}, "level", true],
		[1.0, {UP: 1.0}, "and up again", true],
		[1.5, {}, "level", true],
		[0.12, {UP: 1.0}, "tap D-pad up: home", true],
		[25.0, {}, "coming home", true],
		[0.12, {UP: 1.0}, "tap: out again", true],
		[6.0, {}, "six out", true],
	],
	"hunt": [
		[1.0, {}, "level at 250 m/s", true],
		[0.1, {}, "three enemy jets and a site", true, "hunt"],
		[0.12, {RIGHT: 1.0}, "tap D-pad right: launch and attack", true],
		[60.0, {}, "the drones at work", true],
		[0.12, {LEFT: 1.0}, "tap D-pad left: form up", true],
		[14.0, {}, "forming up", true],
	],
	"strike": [
		[1.0, {}, "level at 250 m/s", true],
		[0.1, {}, "a ground site ahead", true, "site_ahead"],
		[0.12, {DOWN: 1.0}, "tap D-pad down: strike", true],
		[30.0, {}, "the strike", true],
	],
	"guard": [
		[1.0, {}, "level at 250 m/s", true],
		[0.12, {UP: 1.0}, "tap D-pad up: launch", true],
		[6.0, {}, "six out", true],
		[2.5, {}, "a radar missile from ahead", true, "r77_ahead"],
		[2.5, {}, "a heat seeker from behind", true, "r73_behind"],
		[14.0, {}, "another from far ahead", true, "r77_far"],
	],
	"parked": [
		[2.0, {}, "parked", false],
		[0.12, {UP: 1.0}, "tap D-pad up: launch", false],
		[10.0, {}, "six round the jet", false],
		[0.12, {UP: 1.0}, "tap D-pad up: home", false],
		[30.0, {}, "coming home", false],
	],
	"rebuild": [
		[1.0, {}, "level at 250 m/s", true],
		[0.12, {UP: 1.0}, "tap D-pad up: launch", true],
		[5.0, {}, "six out", true],
		[3.0, {}, "one is shot down", true, "lose_one"],
		[45.0, {}, "built again", true],
	],
	"gone": [
		[1.0, {}, "level at 250 m/s", true],
		[0.12, {UP: 1.0}, "tap D-pad up: launch", true],
		[5.0, {}, "six out", true],
		[4.0, {}, "the jet is lost", false, "lose_jet"],
		[1.0, {}, "back to Build", false, "build"],
	],
}
var drone_mode := ""
var drones: Node = null
var worst_gap := 0.0
var drone_clock := 0.0
var over := false


func _initialize() -> void:
	nose_z = 50.0
	names_file = "res://tools/f35_mini.names.json"
	for arg in OS.get_cmdline_user_args():
		if arg in DRONE_MODES:
			drone_mode = arg
	super()
	if drone_mode == "parked":
		mode = "ground"


func _process(delta: float) -> bool:
	if drone_mode == "" or frame < 12:
		if drone_mode != "":
			own_mode = "weigh"       # no flight of its own
		return super(delta)
	if frame == 12:
		frame += 1
		drones = main.get_node("Drones")
		_pad_y = Origin.to_map(main_body.global_position).y
		_quiet_enemies()
		if drone_mode == "parked":
			cruise = 0.0
		else:
			cruise = 250.0
			_reset_to(Origin.to_map(main_body.global_position) + Vector3(0, 1500.0, 0), _flat(main_body.global_transform.basis.z), cruise)
		return false
	return _drone_step(delta)


func _drone_step(delta: float) -> bool:
	var script: Array = SCRIPTS[drone_mode]
	if step == -1 or clock >= float(script[step][0]):
		if step >= 0:
			print("DRONES: ", _drone_report())
		step += 1
		clock = 0.0
		worst_gap = 0.0
		if step >= script.size():
			print("DRONES: done, %d parts of the jet lost; %s" % [lost, str(drones.stats)])
			return true
		print("DRONES: --- %5.1fs %s" % [drone_clock, script[step][2]])
		if (script[step] as Array).size() > 4:
			_drone_scene(str(script[step][4]))
	if over and is_instance_valid(main_body) == false:
		Gamepad.fake = {}
	else:
		_log_breaks()
		var held: Dictionary = (script[step][1] as Dictionary).duplicate()
		if drone_mode != "parked" and not over:
			_pilot(held, bool(script[step][3]), 1500.0 + _pad_y)
		Gamepad.fake = held
	clock += delta
	drone_clock += delta
	worst_gap = maxf(worst_gap, _gap())
	if fmod(clock, 1.0) < delta:
		print("DRONES: %5.1fs %s" % [drone_clock, _drone_report()])
	if OS.get_environment("DRONE_PATHS") != "" and fmod(clock, 0.2) < delta:
		_paths()
	return false


func _drone_scene(what: String) -> void:
	match what:
		"hunt":
			_set_up("three_ahead")
			_set_up("site_ahead")
			load("res://scripts/enemy_fire.gd").enabled = true
		"lose_one":
			var drone: Dictionary = (drones.bays()[0] as Dictionary)["drones"][2]
			drones._hurt(drone, 1000.0)
		"lose_jet":
			over = true
			spawner._destroy_parts(grid.all_uids())
		"build":
			main.get_node("BuildController").toggle_spawn()
		_:
			_set_up(what)


## How far the worst of those flying itself is from its place beside the jet.
func _gap() -> float:
	if drones.bays().is_empty() or not is_instance_valid(main_body):
		return 0.0
	var bay: Dictionary = drones.bays()[0]
	var worst := 0.0
	for item in bay["drones"]:
		if str((item as Dictionary)["state"]) == "out":
			worst = maxf(worst, Origin.to_world((item as Dictionary)["at"]).distance_to(main_body.global_position))
	return worst


## DRONE_PATHS=1: every missile after the jet, and the drones' own at it.
func _paths() -> void:
	for item in main.get_node("EnemyFire").missiles():
		var missile: Dictionary = item
		var line := "DRONES: %5.1fs %s %.0f m from the jet, %.0f m/s, lost %s |" % [drone_clock, missile["kind"],
				Origin.to_world(missile["at"]).distance_to(main_body.global_position), (missile["velocity"] as Vector3).length(), str(missile["lost"])]
		for shot in drones._shots:
			var aim: Dictionary = (shot as Dictionary)["target"]
			if aim.has("missile") and is_same(aim["missile"], missile):
				line += " %d: %.0f m off at %.0f m/s" % [int(shot["slot"]), (shot["at"] as Vector3).distance_to(missile["at"]), (shot["velocity"] as Vector3).length()]
		print(line)


func _drone_report() -> String:
	if drones.bays().is_empty():
		return "no bay; %d nodes left" % drones.get_child_count()
	var bay: Dictionary = drones.bays()[0]
	var states := ""
	for item in bay["drones"]:
		var drone: Dictionary = item
		var loaded := 0
		for wait in drone["shots"]:
			loaded += 1 if float(wait) <= 0.0 else 0
		states += " %s%d" % [str(drone["state"]), loaded]
	var out: Dictionary = bay["out"]
	return "%s:%s | stored %.0f out %.0f ready %.0f open %.0f doors %.0f | furthest %.0f m (worst %.0f) | jets %d ground %d | jet %.0f m/s, missiles at it %d, gear %.0f | shots %d hits %d kills %d stopped %d lost %d" % [
			str(bay["mode"]), states, out["stored"], out["out"], out["ready"], out["open"], _out("door_0", "angle") if is_instance_valid(main_body) else 0.0,
			_gap(), worst_gap, main.get_node("EnemyJets").air_targets().size(), main.get_node("GroundTargets").ground_targets().size(),
			main_body.linear_velocity.length() if is_instance_valid(main_body) else 0.0, main.get_node("EnemyFire").missiles().size(),
			_out("g_gearup", "result") if is_instance_valid(main_body) else 0.0,
			drones.stats["shots"], drones.stats["hits"], drones.stats["kills"], drones.stats["intercepted"], drones.stats["lost"]]
