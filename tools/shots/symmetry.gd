extends RefCounted
## Symmetry in the hangar: a wing built on one side, its twin on the other,
## and the mirror plane between them (Build 52).

const Units = preload("res://scripts/units.gd")

var eye: Camera3D = null


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	var controller: Node = main.get_node("BuildController")
	var grid: Node3D = main.get_node("BuildGrid")
	if frame == 5:
		main.get_node("Menus").start_game()
		main.get_node("Weather").set_mode("clear")
		for uid in grid.all_uids():
			grid.remove_part(uid)
	if frame == 10:
		controller.set_tool(0)
		controller.toggle_symmetry()
		controller._has_target = true
		controller._target_axis = 1
		controller._target_sign = 1
		# A fuselage on the plane, then wings, a fin and engines placed on
		# one side only: the twins come by themselves.
		controller.part_type = "block"
		controller.brush_color = Color(0.55, 0.6, 0.65)
		controller.mirror_plane = 256 * Units.UNITS_PER_CELL + Units.HALF_CELL_UNITS
		for z in range(240, 262):
			controller._target_cell = Vector3i(256, 2, z)
			controller._use_place()
		controller.brush_color = Color(0.85, 0.3, 0.25)
		for x in range(250, 256):
			for z in range(248, 252 + (255 - x) / 2):
				controller._target_cell = Vector3i(x, 2, z)
				controller._use_place()
		controller.part_type = "wedge"
		controller.brush_color = Color(0.95, 0.8, 0.2)
		controller.place_rotation = Basis(Vector3.UP, PI * 0.5)
		for x in range(250, 256):
			controller._target_cell = Vector3i(x, 2, 247)
			controller._use_place()
	if frame >= 10:
		if eye == null:
			eye = Camera3D.new()
			eye.far = 5000.0
			main.add_child(eye)
		var middle := Vector3(64.0, 0.6, 62.5)
		eye.global_position = grid.global_transform * (middle + Vector3(7.0, 6.5, 9.0))
		eye.look_at(grid.global_transform * middle, Vector3.UP)
		eye.current = true
	if frame == 120:
		tree.snap("symmetry_wing")
		return true
	return false
