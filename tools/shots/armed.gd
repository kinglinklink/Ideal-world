extends RefCounted
## Pictures of the Viper Interceptor and the Heavy Tank on the pad.
##     ARMED_SHOT=viper xvfb-run -s "-screen 0 1280x720x24" godot --path . --rendering-driver opengl3 -s tools/shot.gd -- armed
##     ARMED_SHOT=tank  (the same); ARMED_VIEWS=tank_front,tank_fire takes only those

const SaveManager = preload("res://scripts/save_manager.gd")
const Origin = preload("res://scripts/origin.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const Traffic = preload("res://scripts/traffic.gd")
const TrafficDriver = preload("res://scripts/traffic_driver.gd")
const Combat = preload("res://scripts/combat.gd")

## [name, camera offset from the vehicle's middle in metres (x toward the
## nose, y up, z to its right), the point it looks at (the same way), what
## to do first: "", "arm", "fire_missile", "turn", "fire_gun"]
const VIPER := [
	["interceptor_front", Vector3(4.6, 1.3, -3.2), Vector3(0.3, 0.1, 0.0), ""],
	["interceptor_armed", Vector3(3.4, 1.9, -2.4), Vector3(-0.2, 0.45, 0.0), "arm"],
	["interceptor_launch", Vector3(-3.0, 2.2, -6.5), Vector3(9.0, 0.8, 0.0), "fire_missile"],
]
const TANK := [
	["tank_front", Vector3(9.5, 2.8, -7.0), Vector3(0.0, 0.6, 0.0), ""],
	["tank_turret", Vector3(-11.0, 4.5, 5.0), Vector3(60.0, 1.0, -70.0), "turn"],
	["tank_fire", Vector3(-6.0, 3.0, -9.0), Vector3(70.0, -0.3, 0.0), "fire_gun"],
]

var views: Array = []
var view := 0
var started := -1       # the physics frame this view began
var acted := -1         # the physics frame its action went
var camera: Camera3D = null
var tank := false
var car: Node = null


func _hud(main: Node, on: bool) -> void:
	for child in main.get_children():
		if child is CanvasLayer:
			(child as CanvasLayer).visible = on


func _target_car(main: Node, spot: Vector3, facing: Vector3) -> void:
	var traffic: Node = main.get_node("Traffic")
	var kit: RefCounted = traffic._kit
	var place := Transform3D(Basis.looking_at(facing.normalized(), Vector3.UP), Origin.to_world(spot))
	var frame_node: Node3D = kit.frame_for("sedan", Color(0.62, 0.07, 0.07), place)
	traffic.add_child(frame_node)
	car = main.get_node("Fleet").spawn_traffic(frame_node)
	traffic.remove_child(frame_node)
	frame_node.free()
	TrafficDriver.new().start(car, kit.models["sedan"], {"road": 0, "way": 1, "lane": 0, "at": 0.0, "target": 0.0, "speed": 0.0}, 0.0)


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	var grid: Node3D = main.get_node("BuildGrid")
	var spawner: Node = main.get_node("Spawner")
	if frame == 5:
		tank = OS.get_environment("ARMED_SHOT") == "tank"
		views = TANK if tank else VIPER
		main.get_node("Menus").start_game()
		main.get_node("Weather").set_mode("clear")
		main.get_node("Daylight").set_mode("cycle")
		main.get_node("Daylight").set_time(0.16)
		main.get_node("Player").damage_enabled = false
		main.get_node("Birds").process_mode = Node.PROCESS_MODE_DISABLED
		Traffic.enabled = false
		Combat.aim_at_middle = true
		return false
	if frame == 7:
		var file := "Heavy Tank" if tank else "Viper Interceptor"
		DirAccess.copy_absolute(ProjectSettings.globalize_path("res://saves/%s.json" % file), SaveManager.path_for("_armed_shot"))
		print("SHOT: loaded ", SaveManager.load_build(grid, "_armed_shot"))
		DirAccess.remove_absolute(SaveManager.path_for("_armed_shot"))
		main.get_node("BuildController").toggle_spawn()
		if not tank:
			main.get_node("BuildController").sit_in(spawner)
		camera = Camera3D.new()
		camera.name = "ShotCamera"
		camera.fov = 50.0
		camera.far = 20000.0
		main.add_child(camera)
		return false
	if frame < 40:
		return false
	_hud(main, false)
	var only := OS.get_environment("ARMED_VIEWS")
	while only != "" and view < views.size() and not (str(views[view][0]) in only.split(",")):
		view += 1
	if view >= views.size():
		return true
	var spec: Array = views[view]
	var ticks := Engine.get_physics_frames()
	if started < 0:
		started = ticks
		acted = -1
		# The tank's turret follows the aim of whoever sits in it, here the
		# picture's own camera: sit in only for the views that want that.
		if tank and str(spec[3]) != "":
			main.get_node("BuildController").sit_in(spawner)
	var chassis: RigidBody3D = spawner.heaviest_body()
	if tank:
		# The hull: the heaviest body that sits low.
		for body in spawner.all_bodies():
			if (body as RigidBody3D).mass > 20000.0 and (body as Node3D).global_position.y < chassis.global_position.y:
				chassis = body
	var frame_basis := chassis.global_transform.basis.orthonormalized()
	var up := Vector3.UP
	var right := frame_basis.x.cross(up).normalized()
	var nose := up.cross(right).normalized()
	var middle := chassis.global_position
	var eye_offset: Vector3 = spec[1]
	var aim_offset: Vector3 = spec[2]
	var eye := middle + nose * eye_offset.x + up * eye_offset.y + right * eye_offset.z
	var aim := middle + nose * aim_offset.x + up * aim_offset.y + right * aim_offset.z
	camera.make_current()
	camera.look_at_from_position(eye, aim, Vector3.UP)
	var action: String = spec[3]
	var since := ticks - started
	var shoot := false
	match action:
		"":
			shoot = since > 240 * 2
		"arm":
			Gamepad.fake = {"LB / L1": 1.0} if since < 30 else {}
			shoot = since > 240 * 3
		"fire_missile":
			if since > 240 and acted < 0:
				acted = ticks
			Gamepad.fake = {"B / Circle": 1.0} if acted >= 0 and ticks - acted < 30 else {}
			shoot = acted >= 0 and ticks - acted > 70
		"turn":
			# The middle of the screen is where the turret aims: it comes round.
			shoot = since > 240 * 6
		"fire_gun":
			if car == null:
				var spot := Origin.to_map(middle + nose * 70.0)
				spot.y = 0.05
				_target_car(main, spot, right)
			if since > 240 * 6 and acted < 0:
				acted = ticks
			Gamepad.fake = {"RT / R2 trigger": 1.0} if acted >= 0 and ticks - acted < 30 else {}
			shoot = acted >= 0 and ticks - acted > 40
	if shoot:
		Gamepad.fake = {}
		tree.snap(str(spec[0]))
		view += 1
		started = -1
	return false
