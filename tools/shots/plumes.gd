extends RefCounted
## Build 96: pictures of the afterburner plume (thrust_plume.gd) at each
## step of the afterburner, on each preset in SHOT_PRESETS (default
## "ultra,low"), saved as /tmp/shots/<SHOT_TAG>_<preset>_<step>.png:
##     SHOT_TAG=plume xvfb-run -a -s "-screen 0 1280x720x24" godot --path . --rendering-driver vulkan \
##         --resolution 1280x720 --fixed-fps 30 -s tools/shot.gd -- plumes
## The jet (PLUME_FILE, default the F-35) stands on the pad with its
## engines off and its main engine's plume held at a set throttle and afterburner
## (its `held`), so each picture shows one step exactly:
## dry (full throttle, no afterburner), low (15%), medium (50%), full.
## PLUME_TIME: time of day (0.25 noon, 0.47 dusk; default 0.42). PLUME_STEPS=full,dry
## picks some steps; PLUME_VIEW=rear looks from behind. PLUME_FLY=1 puts the jet
## 300 m up at 220 m/s, held level on a rail (as benchmark.gd's f35_lake), so
## its trail streams out behind it.

const SaveManager = preload("res://scripts/save_manager.gd")
const Settings = preload("res://scripts/settings.gd")
const ThrustPlume = preload("res://scripts/thrust_plume.gd")
const Origin = preload("res://scripts/origin.gd")
const Gamepad = preload("res://scripts/gamepad.gd")

const STEPS := [["dry", 1.0, 0.0], ["low", 1.0, 0.15], ["medium", 1.0, 0.5], ["full", 1.0, 1.0]]
const HOLD := 24   # frames at each step before the picture (0.8 s at 30 a second: the trail fills in)

var presets: Array = ["ultra", "low"]
var tag := "plume"
var preset := 0
var step_index := 0
var held := 0
var spawner: Node = null
var flying := false
var height := 0.0


func _hud(main: Node, on: bool) -> void:
	for child in main.get_children():
		if child is CanvasLayer:
			(child as CanvasLayer).visible = on


func _set_preset(main: Node) -> void:
	var panel: Node = main.get_node("Menus").settings_panel
	Settings.use_preset(panel.values, str(presets[preset]))
	panel.values["sky"] = "cycle"
	panel.values["frame_mode"] = "unlimited"
	panel.values["auto_quality"] = false
	panel.call("_commit")
	var daylight: Node = main.get_node("Daylight")
	daylight.mode = "cycle"
	daylight.set_time(float(OS.get_environment("PLUME_TIME")) if OS.get_environment("PLUME_TIME") != "" else 0.42)
	daylight.mode = "day"


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	if frame == 5:
		main.get_node("Menus").start_game()
		main.get_node("Weather").set_mode("clear")
		main.get_node("Player").damage_enabled = false
		if OS.get_environment("SHOT_TAG") != "":
			tag = OS.get_environment("SHOT_TAG")
		if OS.get_environment("SHOT_PRESETS") != "":
			presets = Array(OS.get_environment("SHOT_PRESETS").split(","))
		return false
	if frame == 7:
		var file := OS.get_environment("PLUME_FILE") if OS.get_environment("PLUME_FILE") != "" else "F-35 Lightning II"
		DirAccess.copy_absolute(ProjectSettings.globalize_path("res://saves/%s.json" % file), SaveManager.path_for("_plume_shot"))
		print("SHOT: loaded ", not SaveManager.load_build(main.get_node("BuildGrid"), "_plume_shot").is_empty())
		DirAccess.remove_absolute(SaveManager.path_for("_plume_shot"))
		main.get_node("BuildController").toggle_spawn()
		spawner = main.get_node("Spawner")
		return false
	if frame < 30:
		return false
	var only := OS.get_environment("PLUME_STEPS")
	while only != "" and step_index < STEPS.size() and not (STEPS[step_index][0] in only.split(",")):
		step_index += 1
	if step_index >= STEPS.size():
		return true
	if frame == 30:
		_hud(main, false)
		_set_preset(main)
		if OS.get_environment("PLUME_FLY") != "":
			_fly(main)
	if flying:
		var chassis: RigidBody3D = spawner.heaviest_body()
		for body in spawner.all_bodies():
			var rb := body as RigidBody3D
			rb.angular_velocity = Vector3.ZERO
			rb.linear_velocity = Vector3(rb.linear_velocity.x, (height - chassis.global_position.y) * 2.0, rb.linear_velocity.z)
	# The biggest plume: the main engine.
	var best: Node3D = null
	for entry in spawner.get("_plumes"):
		var plume: Node3D = entry[0]
		if best == null or float(plume.get("diameter")) > float(best.get("diameter")):
			best = plume
	if best == null:
		print("SHOT: no plumes")
		return true
	best.set("held", Vector2(float(STEPS[step_index][1]), float(STEPS[step_index][2])))
	var camera: Camera3D = main.get_node_or_null("ShotCamera")
	if camera == null:
		camera = Camera3D.new()
		camera.name = "ShotCamera"
		camera.fov = 50.0
		camera.far = 4000.0
		main.add_child(camera)
	camera.make_current()
	var d: float = best.get("diameter")
	var out := best.global_basis.z
	var side := out.cross(Vector3.UP).normalized()
	# From the side and a little behind, far enough back for the whole flame
	# and some of the trail; PLUME_VIEW=rear from behind the jet's quarter.
	var at := best.global_position + out * d * 6.0
	var from := best.global_position + out * d * 7.0 + side * d * 15.0 + Vector3.UP * d * 2.5
	if OS.get_environment("PLUME_VIEW") == "rear":
		from = best.global_position + out * d * 14.0 + side * d * 9.0 + Vector3.UP * d * 3.0
		at = best.global_position + out * d * 3.0
	camera.look_at_from_position(from, at, Vector3.UP)
	held += 1
	if held >= HOLD:
		print("SHOT: plume %.2f m across, starts %.2f m past the thruster, burn %.2f, trail %d points" % [d, best.get("start"),
				best.get("burn"), (best.get("_path") as Array).size()])
		tree.snap("%s_%s_%s" % [tag, presets[preset], STEPS[step_index][0]])
		held = 0
		step_index += 1
		if step_index >= STEPS.size():
			step_index = 0
			preset += 1
			if preset >= presets.size():
				best.set("held", Vector2(-1.0, -1.0))
				Gamepad.fake = {}
				return true
			_set_preset(main)
	return false


## Up into the air, flying along its nose at 220 m/s.
func _fly(main: Node) -> void:
	var chassis: RigidBody3D = spawner.heaviest_body()
	var ground: float = main.get_node("Terrain").height_at(600.0, 0.0)
	var where: Vector3 = Origin.to_world(Vector3(600.0, ground + 300.0, 0.0))
	height = where.y
	var along := Vector3(1.0, 0.0, 0.0)
	var basis := Basis(along, Vector3.UP, along.cross(Vector3.UP).normalized())
	var now := Transform3D(chassis.global_transform.basis, chassis.global_position)
	spawner.teleport(Transform3D(basis, where) * now.affine_inverse())
	# Along the jet's nose: back up its main engine's flame.
	var ahead := chassis.global_transform.basis.x.normalized()
	for entry in spawner.get("_plumes"):
		if bool(entry[3]):
			var out := ((entry[1] as Node3D).global_basis.y).normalized()
			ahead = Vector3(-out.x, 0.0, -out.z).normalized()
			break
	for body in spawner.all_bodies():
		var rb := body as RigidBody3D
		rb.linear_velocity = ahead * 220.0
		rb.angular_velocity = Vector3.ZERO
	# Sit in after the move (standing, the player falls and the crash replay
	# starts), and run the engines flat out so the jet keeps its speed.
	main.get_node("BuildController").sit_in(spawner)
	Gamepad.fake = {"RT / R2 trigger": 1.0, "LT / L2 trigger": 1.0}
	flying = true
