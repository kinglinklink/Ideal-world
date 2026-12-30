extends SceneTree
## Tests for Build 96's afterburner plumes (thrust_plume.gd):
##     godot --headless --path . -s tools/plume_test.gd
## Spawns the F-35 and checks that its thrusters became nozzles (the dry
## thruster and the afterburner thruster behind it are one plume, the
## steering jets are control jets), that the colour goes orange, red,
## purple with the afterburner, that a dry engine shows no afterburner, that
## Low draws only the flame and a trail and Ultra adds the light, that
## the plumes hold no physics, and then flies the real controls on the pad:
## full throttle shows the dry glow, half the left trigger shows half
## afterburner (red), the whole trigger full (purple), and throttle off puts
## the plume out. Prints PLUME: FAIL lines and
## PLUME: N failures.

const ThrustPlume = preload("res://scripts/thrust_plume.gd")
const Vfx = preload("res://scripts/vfx.gd")
const SaveManager = preload("res://scripts/save_manager.gd")
const Gamepad = preload("res://scripts/gamepad.gd")

const FILE := "F-35 Lightning II"

var main: Node
var spawner: Node
var frame := 0
var failures := 0
var stage := 0
var clock := 0.0
var main_plume: Array = []


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _check(ok: bool, what: String) -> void:
	if ok:
		print("PLUME: ok   %s" % what)
	else:
		failures += 1
		print("PLUME: FAIL %s" % what)


func _near(a: Color, b: Color) -> bool:
	return absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) < 0.02


func _finish() -> bool:
	Gamepad.fake = {}
	print("PLUME: %d failures" % failures)
	return true


func _process(delta: float) -> bool:
	frame += 1
	if frame == 5:
		main.get_node("Menus").start_game()
		main.get_node("Player").damage_enabled = false
		Vfx.set_level("high")
		ThrustPlume.ultra = false
		return false
	if frame == 7:
		var grid: Node = main.get_node("BuildGrid")
		DirAccess.copy_absolute(ProjectSettings.globalize_path("res://saves/%s.json" % FILE), SaveManager.path_for("_plume_test"))
		var loaded: Dictionary = SaveManager.load_build(grid, "_plume_test")
		DirAccess.remove_absolute(SaveManager.path_for("_plume_test"))
		_check(not loaded.is_empty(), "loaded the F-35")
		main.get_node("BuildController").toggle_spawn()
		spawner = main.get_node("Spawner")
		return false
	if frame < 40:
		return false
	if stage == 0:
		stage = 1
		_static_checks()
		print("PLUME: --- seated %s" % str(main.get_node("BuildController").sit_in(spawner)))
		return false
	if stage == 1:
		# The real controls, on the pad: full throttle (RT), then the left
		# trigger to light the afterburner.
		clock += delta
		var entry: Array = main_plume
		var plume: Node3D = entry[0]
		if clock < 2.5:
			Gamepad.fake = {"RT / R2 trigger": 1.0}
			return false
		if not bool(main.get_meta("plume_dry_checked", false)):
			main.set_meta("plume_dry_checked", true)
			print("PLUME: --- full throttle: dry %.2f, afterburner %.2f" % [plume.get("power"), plume.get("burn")])
			_check(float(plume.get("power")) > 0.8 and float(plume.get("burn")) < 0.05,
					"full dry throttle: the dry glow, no afterburner (dry %.2f, burner %.2f)" % [plume.get("power"), plume.get("burn")])
			_check(plume.visible, "full dry throttle: the plume shows")
		if clock < 4.5:
			Gamepad.fake = {"RT / R2 trigger": 1.0, "LT / L2 trigger": 0.5}
			return false
		if not bool(main.get_meta("plume_half_checked", false)):
			main.set_meta("plume_half_checked", true)
			print("PLUME: --- half the left trigger: dry %.2f, afterburner %.2f" % [plume.get("power"), plume.get("burn")])
			_check(absf(float(plume.get("burn")) - 0.5) < 0.12, "half the left trigger: half afterburner, red (%.2f)" % plume.get("burn"))
		if clock < 6.5:
			Gamepad.fake = {"RT / R2 trigger": 1.0, "LT / L2 trigger": 1.0}
			return false
		print("PLUME: --- full afterburner: dry %.2f, afterburner %.2f" % [plume.get("power"), plume.get("burn")])
		_check(float(plume.get("burn")) > 0.9, "the whole left trigger: full afterburner, purple (%.2f)" % plume.get("burn"))
		var path: Array = plume.get("_path")
		_check(path.size() >= 2, "afterburner lit: the trail runs back from the nozzle (%d points)" % path.size())
		var controls: Array = main_plume[5]
		_check(controls.size() == 2, "the afterburner's controls are the left trigger and Shift (%d found)" % controls.size())
		stage = 2
		clock = 0.0
		return false
	if stage == 2:
		# Throttle off: the afterburner thrusters take a moment to wind down
		# (the jet's own lags); once nothing pushes, the plume goes out.
		clock += delta
		Gamepad.fake = {}
		var outs: Dictionary = spawner.get("_outputs")
		var m: Array = main_plume[2]
		var pushing := absf(float(outs.get(int(m[0][0]), {}).get("thrust", 0.0))) + absf(float(outs.get(int(m[1][0]), {}).get("thrust", 0.0)))
		if pushing > 0.0 and clock < 20.0:
			main.set_meta("plume_quiet", clock)
			return false
		if clock < float(main.get_meta("plume_quiet", 0.0)) + 1.5:
			return false
		var plume: Node3D = main_plume[0]
		print("PLUME: --- throttle off: nothing pushing after %.1f s" % float(main.get_meta("plume_quiet", 0.0)))
		_check(pushing == 0.0 and not plume.visible, "throttle off: once the thrusters stop, the plume goes out")
		return _finish()
	return false


func _static_checks() -> void:
	var plumes: Array = spawner.get("_plumes")
	var thrusters: Array = spawner.get("_thrusters")
	print("PLUME: --- %d thrusters, %d plumes" % [thrusters.size(), plumes.size()])
	_check(plumes.size() > 0 and plumes.size() < thrusters.size(), "the thrusters are grouped into nozzles (%d into %d)" % [thrusters.size(), plumes.size()])
	for entry in plumes:
		var members: Array = entry[2]
		print("PLUME:     %d thrusters, burner stage %s, engine %s, %.2f m across" % [members.size(), entry[3], entry[4], (entry[0] as Node3D).get("diameter")])
		if bool(entry[3]) and main_plume.is_empty():
			main_plume = entry
	_check(not main_plume.is_empty(), "the main engine is a dry thruster with an afterburner behind it")
	if main_plume.is_empty():
		return
	var members: Array = main_plume[2]
	_check(float(members[0][1]) < float(members[1][1]), "the dry thruster is the one with less thrust")
	var control_jets := 0
	for entry in plumes:
		if not bool(entry[4]):
			control_jets += 1
	_check(control_jets >= 2, "the roll and steering jets are control jets (%d)" % control_jets)

	_check(_near(ThrustPlume.colour_at(0.0), ThrustPlume.ORANGE), "low afterburner: orange")
	_check(_near(ThrustPlume.colour_at(0.5), ThrustPlume.RED), "half afterburner: red")
	_check(_near(ThrustPlume.colour_at(1.0), ThrustPlume.PURPLE), "full afterburner: purple")
	var quarter := ThrustPlume.colour_at(0.25)
	_check(quarter.g > ThrustPlume.RED.g and quarter.g < ThrustPlume.ORANGE.g, "a quarter: between orange and red")

	# One plume driven by hand, each tier.
	var plume: Node3D = ThrustPlume.make(1.0)
	root.add_child(plume)
	for level in ["low", "medium", "high"]:
		for extras in [false, true]:
			Vfx.set_level(level)
			ThrustPlume.ultra = extras
			for i in 30:
				plume.call("show_thrust", 1.0, 1.0, 0.1)
			var alive := func(n: Node) -> bool: return not n.is_queued_for_deletion()
			var meshes := plume.find_children("*", "MeshInstance3D", false, false).filter(alive).size()
			var trails := plume.find_children("Trail", "MeshInstance3D", false, false).filter(alive).size()
			var lights := plume.find_children("*", "OmniLight3D", false, false).filter(alive).size()
			var tier := ThrustPlume.tier()
			print("PLUME: --- %s%s: tier %d, %d meshes (%d trail), %d lights" % [level, " (ultra extras)" if extras else "", tier, meshes, trails, lights])
			if level == "low":
				_check(meshes == 2 and trails == 1 and lights == 0, "Low: the flame and a short trail, no core, no light")
			elif level == "high" and extras:
				_check(meshes == 3 and trails == 1 and lights == 1, "Ultra: flame, core, trail and the light")
			else:
				_check(meshes == 3 and trails == 1 and lights == 0, "%s: flame, core and trail, no light" % level)
	Vfx.set_level("high")
	ThrustPlume.ultra = false
	for i in 30:
		plume.call("show_thrust", 1.0, 0.0, 0.1)
	_check(float(plume.get("burn")) < 0.01, "dry only: no afterburner")
	var dry_length: float = (plume.get("_sheath") as Node3D).transform.basis.y.length()
	for i in 30:
		plume.call("show_thrust", 1.0, 1.0, 0.1)
	var wet_length: float = (plume.get("_sheath") as Node3D).transform.basis.y.length()
	_check(wet_length > dry_length * 3.0, "full afterburner: a flame over three times the dry glow (%.1f m against %.1f)" % [wet_length, dry_length])
	for i in 30:
		plume.call("show_thrust", 0.0, 0.0, 0.1)
	_check(not plume.visible, "off: hidden")
	plume.queue_free()

	# Only looks.
	var bodies := 0
	for entry in plumes:
		bodies += (entry[0] as Node).find_children("*", "CollisionObject3D", true, false).size()
		bodies += (entry[0] as Node).find_children("*", "CollisionShape3D", true, false).size()
	_check(bodies == 0, "the plumes hold no bodies or collision shapes")
	_check(Engine.physics_ticks_per_second == 120, "physics still 120 a second")
