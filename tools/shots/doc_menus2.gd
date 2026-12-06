extends "res://tools/shots/doc_menus.gd"
## Second pass for the "Menus and Screens" document: the Sub-assemblies window
## with two saved cards, the Scale tool's handles round the whole J-27, the
## Inspector from close by on the pad, and the wind tunnel tab with a sweep.

var until_done := Callable()


func _missile_uids(main: Node) -> Array:
	var grid: Node = main.get_node("BuildGrid")
	var box := AABB()
	var first := true
	for uid in grid.all_uids():
		var record: Dictionary = grid.get_part(uid)
		if str(record["type"]) in ["solid_rocket", "explosive_block"]:
			var bounds: AABB = BuildGrid.bounds_of(record)
			box = bounds if first else box.merge(bounds)
			first = false
	box = box.grow(0.3)
	var picked: Array = []
	for uid in grid.all_uids():
		if box.has_point(BuildGrid.bounds_of(grid.get_part(uid)).get_center()):
			picked.append(uid)
	return picked


func _plan(main: Node) -> void:
	var hud: Node = main.get_node("Hud")
	var controller: Node = main.get_node("BuildController")
	var spawner: Node = main.get_node("Spawner")
	var grid: Node = main.get_node("BuildGrid")
	var stand: Node = main.get_node("TestStand")
	var none := func() -> void: pass

	steps.append(["", func() -> void:
		main.get_node("Menus").start_game()
		main.get_node("Weather").set_mode("clear")
		main.get_node("Daylight").set_mode("cycle")
		main.get_node("Daylight").set_time(0.13)
		main.get_node("Player").damage_enabled = false
		var overlay: Node = main.get_node("PerfOverlay")
		if overlay.visible:
			overlay.toggle()
		print("SHOT: loading J-27 ", SaveManager.load_build(grid, "J-27"))
		_frame_pad(main), 4, none])
	steps.append(["m2_assemblies", func() -> void:
		_select(main, 3, grid.all_uids())
		print("SHOT: module ", controller.save_selection_as_module("J-27"))
		_select(main, 3, _missile_uids(main))
		print("SHOT: module ", controller.save_selection_as_module("J-27 missiles"))
		_select(main, -1, [])
		hud.toggle_assemblies(), 12, func() -> void: hud.toggle_assemblies()])
	steps.append(["m2_scale", func() -> void: _select(main, 5, grid.all_uids()), 8, func() -> void: _select(main, -1, [])])

	steps.append(["", func() -> void:
		controller.toggle_spawn()
		var body: RigidBody3D = spawner.heaviest_body()
		var at: Vector3 = body.global_position
		var forward: Vector3 = body.global_transform.basis.z
		forward.y = 0.0
		forward = forward.normalized()
		var right := forward.cross(Vector3.UP)
		var camera := _shot_camera(main)
		camera.look_at_from_position(at + forward * 9.0 + right * 7.0 + Vector3(0, 5.0, 0), at + forward * 2.0, Vector3.UP)
		main.get_node("Inspector").call("_set_active", true), 14, none])
	steps.append(["m2_inspector", func() -> void: pass, 2, func() -> void:
		main.get_node("Inspector").call("_set_active", false)
		controller.toggle_spawn()])

	steps.append(["", func() -> void:
		print("SHOT: stand ", stand.open_stand())
		for tabs in stand.find_children("*", "TabContainer", true, false):
			(tabs as TabContainer).current_tab = 1
		_stand_camera(main, 48.0), 20, none])
	steps.append(["m2_stand", func() -> void: _stand_camera(main, 48.0), 3, none])
	steps.append(["m2_tunnel", func() -> void:
		Engine.max_physics_steps_per_frame = 40
		stand.start_tunnel(120.0, -4.0, 16.0, 4.0)
		until_done = func() -> bool: return str(stand.mode) == "", 400, none])


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	if until_done.is_valid() and waited > 2 and bool(until_done.call()):
		waited = int(steps[index][2]) - 4   # finished early: give the chart a few frames, then snap
		until_done = Callable()
	return super.step(main, frame, tree)
