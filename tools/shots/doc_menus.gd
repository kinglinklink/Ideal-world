extends RefCounted
## Pictures of every menu and screen for the "Menus and Screens" document:
## the title, save slots and pause menus, each Settings tab, the build tools
## with the J-27 on the pad, the top-bar windows, the HUD on foot and in
## flight, the full map, and the diagnostic tools. Saved as /tmp/shots/m_*.png.

const SaveManager = preload("res://scripts/save_manager.gd")
const Units = preload("res://scripts/units.gd")
const BuildGrid = preload("res://scripts/build_grid.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const Stress = preload("res://scripts/stress.gd")

var steps: Array = []   # [snap name or "", setup Callable, frames to wait, cleanup Callable]
var index := 0
var waited := 0
var flying := false


func _key(code: int) -> void:
	for pressed in [true, false]:
		var key := InputEventKey.new()
		key.keycode = code
		key.physical_keycode = code
		key.pressed = pressed
		Input.parse_input_event(key)
	Input.flush_buffered_events()


func _shot_camera(main: Node) -> Camera3D:
	var camera: Camera3D = main.get_node_or_null("ShotCamera")
	if camera == null:
		camera = Camera3D.new()
		camera.name = "ShotCamera"
		camera.fov = 55.0
		main.add_child(camera)
	camera.make_current()
	return camera


func _player_camera(main: Node) -> void:
	var shot: Node = main.get_node_or_null("ShotCamera")
	if shot != null:
		main.remove_child(shot)
		shot.free()
	var player: Node = main.get_node("Player")
	var camera: Camera3D = player.get("_camera")
	if camera != null:
		camera.make_current()


## Frames the build on the pad from the front-left, nudged so it sits right of
## the tool panels.
func _frame_pad(main: Node) -> void:
	var grid: Node3D = main.get_node("BuildGrid")
	var bounds := AABB()
	var first := true
	for uid in grid.all_uids():
		var part_bounds: AABB = BuildGrid.bounds_of(grid.get_part(uid))
		bounds = part_bounds if first else bounds.merge(part_bounds)
		first = false
	var centre: Vector3 = grid.global_transform * bounds.get_center()
	var size := bounds.size.length()
	var camera := _shot_camera(main)
	var from := centre + Vector3(-0.62, 0.42, 0.66).normalized() * size * 1.05
	camera.look_at_from_position(from, centre, Vector3.UP)
	camera.global_position -= camera.global_basis.x * size * 0.22


func _uid_of(main: Node, type: String) -> int:
	var grid: Node = main.get_node("BuildGrid")
	for uid in grid.all_uids():
		if str((grid.get_part(uid) as Dictionary)["type"]) == type:
			return uid
	return 0


func _select(main: Node, tool: int, uids: Array) -> void:
	var controller: Node = main.get_node("BuildController")
	controller.set_tool(tool)
	controller.selection = uids
	controller.selection_changed.emit()
	controller.call("_refresh_markers")


func _put(grid: Node, type: String, cell: Vector3i, size: Vector3i, material := "steel") -> int:
	var c := Units.UNITS_PER_CELL
	var units := size * c
	return grid.add_part(BuildGrid.make_record(type, cell * c + units / 2, Basis.IDENTITY, units, material, Color(0.6, 0.6, 0.6)))


func _plan(main: Node) -> void:
	var menus: Node = main.get_node("Menus")
	var hud: Node = main.get_node("Hud")
	var controller: Node = main.get_node("BuildController")
	var spawner: Node = main.get_node("Spawner")
	var grid: Node = main.get_node("BuildGrid")
	var none := func() -> void: pass

	# --- Starting the game ---
	steps.append(["m_title", func() -> void: menus.show_title(), 6, none])
	steps.append(["m_slots", func() -> void:
		menus.get("_title").visible = false
		menus.show_slots(), 6, none])
	steps.append(["", func() -> void:
		menus.start_game()
		main.get_node("Weather").set_mode("clear")
		main.get_node("Daylight").set_mode("cycle")
		main.get_node("Daylight").set_time(0.13)
		main.get_node("Player").damage_enabled = false
		var overlay: Node = main.get_node("PerfOverlay")
		if overlay.visible:
			overlay.toggle(), 3, none])
	steps.append(["m_hud_foot", func() -> void: pass, 10, none])
	steps.append(["m_pause", func() -> void: menus.pause(), 5, func() -> void: menus.resume()])

	# --- Settings, each tab ---
	for tab in 4:
		var which := tab
		steps.append(["m_settings_%d" % tab, func() -> void:
			if not menus.settings_panel.visible:
				menus.toggle_settings()
			var tabs: TabContainer = menus.settings_panel.find_children("*", "TabContainer", true, false)[0]
			tabs.current_tab = which, 5,
			func() -> void:
				if which == 3:
					menus.toggle_settings()])
	steps.append(["m_guide", func() -> void: menus.toggle_guide(), 6, func() -> void: menus.toggle_guide()])

	# --- Build mode, with the J-27 on the pad ---
	steps.append(["", func() -> void:
		print("SHOT: loading J-27 ", SaveManager.load_build(grid, "J-27"))
		_frame_pad(main), 4, none])
	steps.append(["m_build_none", func() -> void: _frame_pad(main), 6, none])
	steps.append(["m_build_place", func() -> void: controller.set_tool(0), 6, none])
	for category in ["Structural", "Advanced", "Mechanical", "Fluid and Engine", "Aero", "Logic", "Combat", "Misc"]:
		var name: String = category
		steps.append(["m_cat_%s" % name.to_lower().replace(" ", "_"), func() -> void:
			hud.call("_on_category_tab", name), 4, none])
	steps.append(["m_build_delete", func() -> void: controller.set_tool(1), 6, none])
	steps.append(["m_build_config_pid", func() -> void:
		_select(main, 2, [_uid_of(main, "pid_controller")]), 6, none])
	steps.append(["m_build_config_thruster", func() -> void:
		_select(main, 2, [_uid_of(main, "thruster")]), 6, none])
	steps.append(["m_build_transform", func() -> void:
		controller.set_tool(3)
		controller.select_all(), 6, none])
	steps.append(["m_build_paint", func() -> void:
		_select(main, 4, []), 6, none])
	steps.append(["m_build_scale", func() -> void:
		_select(main, 5, [_uid_of(main, "seat")]), 6, none])
	steps.append(["m_build_assemblies", func() -> void:
		_select(main, -1, [])
		hud.toggle_assemblies(), 8, func() -> void: hud.toggle_assemblies()])
	steps.append(["m_build_saves", func() -> void: hud.call("_on_saves_button"), 6,
		func() -> void: hud.call("_on_saves_button")])

	# --- Top-bar windows ---
	steps.append(["m_fleet", func() -> void:
		hud.get("_fleet_panel").visible = true
		hud.call("_refresh_fleet"), 6, func() -> void: hud.get("_fleet_panel").visible = false])
	steps.append(["m_weather", func() -> void: main.get("_weather_panel").toggle(), 6,
		func() -> void: main.get("_weather_panel").toggle()])
	steps.append(["m_missions", func() -> void:
		for node in main.get_tree().get_nodes_in_group("missions"):
			node.toggle(), 6,
		func() -> void:
			for node in main.get_tree().get_nodes_in_group("missions"):
				node.toggle()])
	steps.append(["m_birds", func() -> void: hud.birds_pressed.emit(), 6, func() -> void: hud.birds_pressed.emit()])

	# --- Playing: the J-27 in flight ---
	steps.append(["", func() -> void:
		_player_camera(main)
		Engine.max_physics_steps_per_frame = 24
		controller.toggle_spawn()
		controller.sit_in(spawner), 3, none])
	steps.append(["m_seated_pad", func() -> void: pass, 6, none])
	steps.append(["", func() -> void:
		var body: RigidBody3D = spawner.heaviest_body()
		var forward: Vector3 = body.global_transform.basis.z
		for item in spawner.all_bodies():
			var rb := item as RigidBody3D
			rb.global_position += Vector3(0, 450, 0)
			rb.linear_velocity = forward * 160.0
		flying = true, 30, none])
	steps.append(["m_flight_hud", func() -> void: pass, 4, none])
	steps.append(["m_map", func() -> void: hud.toggle_world_map(), 6, func() -> void: hud.toggle_world_map()])
	steps.append(["m_perf", func() -> void: main.get_node("PerfOverlay").toggle(), 12,
		func() -> void: main.get_node("PerfOverlay").toggle()])
	steps.append(["m_inspector", func() -> void: main.get_node("Inspector").call("_set_active", true), 8,
		func() -> void: main.get_node("Inspector").call("_set_active", false)])
	steps.append(["m_stress", func() -> void: _key(KEY_9), 8, func() -> void: _key(KEY_9)])
	steps.append(["m_failure_log", func() -> void: _key(KEY_L), 6, func() -> void: _key(KEY_L)])
	steps.append(["m_viewfinder", func() -> void: main.get_node("PhotoCamera").open(), 6,
		func() -> void:
			print("SHOT: photo ", main.get_node("PhotoCamera").take_photo())])
	steps.append(["", func() -> void: main.get_node("PhotoCamera").close(), 4, none])
	steps.append(["m_photos", func() -> void: hud.photos_pressed.emit(), 8, func() -> void: hud.photos_pressed.emit()])
	steps.append(["m_replay", func() -> void:
		print("SHOT: replay ", main.get_node("Replay").start("Replay (key 0)")), 10,
		func() -> void: main.get_node("Replay").stop()])

	# --- The test stand: wind tunnel with the J-27, dyno with a motor ---
	steps.append(["", func() -> void:
		flying = false
		Gamepad.fake = {}
		if int(controller.seat_uid) != 0:
			controller.call("_leave_seat")
		if bool(controller.spawned):
			controller.toggle_spawn(), 4, none])
	steps.append(["", func() -> void:
		print("SHOT: stand ", main.get_node("TestStand").open_stand())
		_stand_camera(main, 26.0), 20, none])
	steps.append(["m_stand", func() -> void: _stand_camera(main, 26.0), 3, none])
	steps.append(["m_tunnel", func() -> void:
		Engine.max_physics_steps_per_frame = 40
		main.get_node("TestStand").start_tunnel(120.0, -4.0, 12.0, 4.0), 150, none])
	steps.append(["", func() -> void:
		main.get_node("TestStand").close_stand()
		grid.clear()
		for x in 4:
			for z in 4:
				_put(grid, "block", Vector3i(40 + x, 0, 40 + z), Vector3i(1, 1, 1))
		var motor := _put(grid, "motor", Vector3i(42, 1, 42), Vector3i(1, 1, 1))
		_put(grid, "block", Vector3i(42, 2, 42), Vector3i(1, 1, 1), "aluminum")
		var gate := _put(grid, "number_gate", Vector3i(40, 1, 43), Vector3i(1, 1, 1))
		var record: Dictionary = grid.get_part(gate)
		record["props"] = {"operation": "Constant", "value": 1.0}
		grid.update_parts({gate: record})
		grid.set_links(motor, {"speed": {"uid": gate, "output": "result"}}), 3, none])
	steps.append(["m_dyno", func() -> void:
		main.get_node("TestStand").open_stand()
		main.get_node("TestStand").start_dyno()
		_stand_camera(main, 9.0), 140, none])


func _stand_camera(main: Node, back: float) -> void:
	var stand: Node3D = main.get_node("TestStand")
	var target: Vector3 = stand.global_transform * (stand.centre + Vector3(0.0, 2.0, 0.0))
	var camera := _shot_camera(main)
	camera.look_at_from_position(target + Vector3(-0.7, 0.45, 0.7).normalized() * back, target, Vector3.UP)
	camera.global_position -= camera.global_basis.x * back * 0.18


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	if frame < 4:
		return false
	if frame == 4:
		_plan(main)
	if flying:
		Gamepad.fake = {"RT / R2 trigger": 0.5}
	if index >= steps.size():
		return true
	var current: Array = steps[index]
	if waited == 0:
		print("SHOT: step ", index, " ", current[0])
		(current[1] as Callable).call()
	waited += 1
	if waited >= int(current[2]):
		if str(current[0]) != "":
			tree.snap(str(current[0]))
		(current[3] as Callable).call()
		index += 1
		waited = 0
	return false
