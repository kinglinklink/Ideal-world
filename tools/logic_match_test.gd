extends SceneTree
## Checks that the fast logic gates (logic.gd, _run_gates_fast) give exactly
## what the old way of running them gives (_run_gates_reference). The game
## isn't the same twice (wind, birds and traffic are random), so the two are
## compared in step instead: every physics tick of a real flight the gates
## run the old way, what that left is noted, everything is put back, they
## run the fast way, and every gate's outputs and memory (latches, timers,
## PID and PWM state) must be the same to the last bit. What flies the build
## is then the same too: the motors, fins and guns only read those outputs.
##     godot --headless --path . -s tools/logic_match_test.gd -- [seconds] [build.json ...]
## With no builds named it flies the F-35, B-2 Mark 2, Apache, F-14 Mark 3,
## SR-72 and Dart, each in its own run of the game, from 900 m at 160 m/s,
## with the stick, triggers and buttons moving the same way each time
## (missiles let go, gear and modes switched); halfway, a few gates are
## destroyed. Prints PASS or FAIL per build
## and exits 1 if any differ. One build on its own (what the check starts):
##     godot --headless --fixed-fps 60 --path . -s tools/logic_match_test.gd -- fly <build.json> <seconds>

const SaveManager = preload("res://scripts/save_manager.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const Logic = preload("res://scripts/logic.gd")

const BUILDS := ["F-35 Lightning II.json", "B-2 Spirit Mark 2.json", "Apache.json", "F-14 Tomcat Mark 3.json",
		"SR-72.json", "Dart.json"]

var main: Node
var spawner: Node
var logic: Node
var frame := 0
var file := ""
var flying := false
var broke := false
var seconds := 6.0
var started := -1
var clock := 0.0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0 and args[0] == "fly":
		Logic.cross_check = true
		file = args[1]
		seconds = float(args[2])
		flying = true
		main = load("res://scenes/main.tscn").instantiate()
		root.add_child(main)
		return
	if args.size() > 0:
		seconds = float(args[0])
	var builds: Array = []
	for index in range(1, args.size()):
		builds.append(args[index])
	if builds.is_empty():
		for name in BUILDS:
			builds.append(ProjectSettings.globalize_path("res://saves/" + name))
	var failed := 0
	for build in builds:
		var output: Array = []
		OS.execute(OS.get_executable_path(), ["--headless", "--fixed-fps", "60", "--path",
				ProjectSettings.globalize_path("res://"), "-s", "res://tools/logic_match_test.gd", "--", "fly",
				build, str(seconds)], output, true)
		var text := "".join(output)
		var result := ""
		for line in text.split("\n"):
			if line.begins_with("LOGIC MATCH:"):
				result = line
				print(line)
		if not result.contains(" PASS "):
			failed += 1
			if result == "":
				print("LOGIC MATCH: FAIL %s: the run gave no result" % build.get_file())
				print(text.right(3000))
	print("LOGIC MATCH: %s" % ("all the same" if failed == 0 else "%d builds differ" % failed))
	quit(1 if failed > 0 else 0)


func _process(delta: float) -> bool:
	if not flying:
		return false
	frame += 1
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame == 8:
		spawner = main.get_node("Spawner")
		DirAccess.copy_absolute(file, SaveManager.path_for("_match"))
		SaveManager.load_build(main.get_node("BuildGrid"), "_match")
		DirAccess.remove_absolute(SaveManager.path_for("_match"))
		main.get_node("BuildController").toggle_spawn()
		main.get_node("BuildController").sit_in(spawner)
		main.get_node("Player").damage_enabled = false
		logic = main.get_node("Logic")
	if frame == 10:
		var body: RigidBody3D = spawner.heaviest_body()
		var forward: Vector3 = body.global_transform.basis.x
		for item in spawner.all_bodies():
			var rb := item as RigidBody3D
			rb.global_position += Vector3(0, 900.0, 0)
			rb.linear_velocity = forward * 160.0
			rb.angular_velocity = Vector3.ZERO
		started = Engine.get_physics_frames()
	if started < 0:
		return false
	clock += delta
	_drive()
	if clock >= seconds * 0.5 and not broke:
		# Halfway: break off a few gates, so what read them reads zero
		# (and gates folded from constants are worked out again).
		broke = true
		var gates: Array = (logic.get("_gates") as Array).duplicate()
		gates.sort()
		var picked: Array = []
		for index in range(0, gates.size(), maxi(gates.size() / 6, 1)):
			picked.append(gates[index])
		for uid in picked:
			spawner.destroy_part(int(uid))
	if clock >= seconds:
		var gates := (logic.get("_gates") as Array).size()
		var gone := 0
		for uid in logic.get("_gates"):
			if spawner.record_of(int(uid)).is_empty():
				gone += 1
		var ok := Logic.cross_differences == 0 and Logic.cross_ticks > 0 and gates > 0
		print("LOGIC MATCH: %s %s: %d gates (%d destroyed), %d ticks compared, %d gate-ticks different%s" % [
				"PASS" if ok else "FAIL", file.get_file(), gates, gone, Logic.cross_ticks, Logic.cross_differences,
				"" if Logic.cross_first == "" else "; first: " + Logic.cross_first.left(600)])
		return true
	return false


## The same stick, triggers and buttons in both runs, by time since the start.
func _drive() -> void:
	var t := clock
	var fake := {
		"Left stick X (right +)": 0.6 * sin(t * 1.3),
		"Left stick Y (up +)": 0.5 * sin(t * 0.9 + 1.0),
		"Right stick X (right +)": 0.4 * sin(t * 0.5),
		"Right stick Y (up +)": 0.3 * cos(t * 0.7),
		"RT / R2 trigger": 0.5 + 0.5 * sin(t * 0.4),
		"LT / L2 trigger": 1.0 if fmod(t, 3.0) < 0.3 else 0.0,
	}
	# Buttons pressed briefly, each at its own times: weapons, modes, gear.
	var presses := {"B / Circle": [1.0, 3.5], "X / Square": [2.0], "A / Cross": [1.5, 4.0], "Y / Triangle": [2.5],
			"RB / R1": [3.0], "LB / L1": [4.5], "D-pad up": [0.5], "D-pad down": [5.0], "D-pad left": [2.2],
			"D-pad right": [3.8]}
	for control in presses:
		for at in presses[control]:
			if t >= at and t < at + 0.2:
				fake[control] = 1.0
	Gamepad.fake = fake
