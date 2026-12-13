extends SceneTree
## Tests the Build 52 building tools: symmetry, mirror copies, box select,
## and Undo / Redo after every tool.
##     godot --headless --path . -s tools/build_qol_test.gd
## Prints QOL: ok / FAIL lines and QOL: N failures.

const BuildGrid = preload("res://scripts/build_grid.gd")
const Units = preload("res://scripts/units.gd")
const MirrorTools = preload("res://scripts/mirror_tools.gd")

var main: Node = null
var frame := 0
var failures := 0
var grid: Node
var controller: Node
var c := Units.UNITS_PER_CELL
var h := Units.HALF_CELL_UNITS


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _check(ok: bool, text: String) -> void:
	print("QOL: ", "ok    " if ok else "FAIL  ", text)
	if not ok:
		failures += 1


func _process(_delta: float) -> bool:
	frame += 1
	if frame == 5:
		main.get_node("Menus").start_game()
		grid = main.get_node("BuildGrid")
		controller = main._controller
		for uid in grid.all_uids():
			grid.remove_part(uid)
		_symmetry()
		_mirror_copy()
		_box()
		_undo_every_tool()
		print("QOL: %d failures" % failures)
		return true
	return false


func _at(cell: Vector3i) -> int:
	for uid in grid.all_uids():
		var pos: Vector3i = grid.get_part(int(uid))["pos"]
		if Vector3i(floori(pos.x / float(c)), floori(pos.y / float(c)), floori(pos.z / float(c))) == cell:
			return int(uid)
	return 0


## Aims the tools at the empty cell `cell`, on top of the floor.
func _aim(cell: Vector3i, hit: int = 0) -> void:
	controller._has_target = true
	controller._target_cell = cell
	controller._target_axis = 1
	controller._target_sign = 1
	controller._hit_uid = hit


func _symmetry() -> void:
	var plane: int = controller.mirror_plane
	_check(plane == 256 * c, "the mirror plane starts on the grid's centre line")
	controller.toggle_symmetry()
	_check(controller.symmetry, "X turns symmetry on")
	controller.set_tool(0)   # Place
	controller.part_type = "wedge"
	controller.place_rotation = Basis(Vector3.UP, PI * 0.5) * Basis(Vector3.RIGHT, PI * 0.5)
	var before: int = grid.part_count()
	_aim(Vector3i(250, 0, 100))
	controller._use_place()
	_check(grid.part_count() == before + 2, "placing one wedge puts down its twin too (%d parts)" % (grid.part_count() - before))
	var left := _at(Vector3i(250, 0, 100))
	var right := _at(Vector3i(261, 0, 100))
	_check(left != 0 and right != 0, "the twin is at the mirror cell (250 -> 261)")
	if left != 0 and right != 0:
		var a: Basis = grid.get_part(left)["rot"]
		var b: Basis = grid.get_part(right)["rot"]
		var want: Basis = MirrorTools.M * a * MirrorTools.M
		_check(b.is_equal_approx(want) and absf(b.determinant() - 1.0) < 0.001, "the twin faces the mirror way (a proper rotation)")
		# Its shape is the mirror image: each corner of one maps onto a corner of the other.
		var half := Vector3(0.5, 0.5, 0.5)
		var same := true
		for corner in [Vector3(1, 1, 1), Vector3(-1, 1, 1), Vector3(1, -1, 1), Vector3(1, 1, -1)]:
			var p: Vector3 = a * (corner * half)
			var mirrored := Vector3(-p.x, p.y, p.z)
			var q: Vector3 = b * (Vector3(-corner.x, corner.y, corner.z) * half)
			if not mirrored.is_equal_approx(q):
				same = false
		_check(same, "the twin's corners are the mirror images of the wedge's")
	grid.undo()
	_check(_at(Vector3i(250, 0, 100)) == 0 and _at(Vector3i(261, 0, 100)) == 0, "one Undo takes both away")
	grid.redo()
	left = _at(Vector3i(250, 0, 100))
	right = _at(Vector3i(261, 0, 100))
	_check(left != 0 and right != 0, "Redo puts both back")
	# A part straddling the plane has no twin.
	controller.part_type = "block"
	controller.place_rotation = Basis.IDENTITY
	before = grid.part_count()
	controller._target_cell = Vector3i(256, 0, 110)
	controller.mirror_plane = 256 * c + h   # through the middle of cell 256
	controller._use_place()
	_check(grid.part_count() == before + 1, "a block on the plane is placed once")
	controller.mirror_plane = 256 * c
	# Paint and delete act on both.
	controller.set_tool(4)   # Paint
	controller.brush_color = Color(0.1, 0.9, 0.2)
	_aim(Vector3i(250, 0, 100), left)
	controller._use_tool()
	_check((grid.get_part(right)["color"] as Color).is_equal_approx(Color(0.1, 0.9, 0.2)), "painting one paints its twin")
	controller.set_tool(1)   # Delete
	_aim(Vector3i(250, 0, 100), left)
	controller._use_tool()
	_check(not grid.has_part(left) and not grid.has_part(right), "deleting one deletes its twin")
	grid.undo()
	_check(grid.has_part(left) and grid.has_part(right), "one Undo brings both back")
	controller.toggle_symmetry()
	_check(not controller.symmetry, "X turns symmetry off again")


## A gate driving a solenoid, plus a solenoid listening to a part outside
## the selection: mirrored, the copy's gate drives the copy's solenoid and
## the outside link stays.
func _mirror_copy() -> void:
	controller.set_tool(3)   # Transform
	var gate: int = grid.add_part(BuildGrid.make_record("boolean_gate", Vector3i(240 * c + h, h, 120 * c + h),
			Basis.IDENTITY, Vector3i(c, c, c), "steel", Color.WHITE))
	var outside: int = grid.add_part(BuildGrid.make_record("boolean_gate", Vector3i(256 * c + h, h, 130 * c + h),
			Basis.IDENTITY, Vector3i(c, c, c), "steel", Color.WHITE))
	var near: Dictionary = BuildGrid.make_record("solenoid", Vector3i(241 * c + h, h, 120 * c + h),
			Basis(Vector3.UP, PI * 0.5), Vector3i(c, c, c), "steel", Color.WHITE)
	var solenoid: int = grid.add_part(near)
	grid.set_links(solenoid, {"on": {"uid": gate, "output": "result"}})
	var far: int = grid.add_part(BuildGrid.make_record("solenoid", Vector3i(242 * c + h, h, 120 * c + h),
			Basis.IDENTITY, Vector3i(c, c, c), "steel", Color.WHITE))
	grid.set_links(far, {"on": {"uid": outside, "output": "result"}})
	controller.selection = [gate, solenoid, far]
	var before: int = grid.part_count()
	controller.mirror_selection()
	_check(grid.part_count() == before + 3, "Mirror copy adds 3 parts")
	var gate_copy := _at(Vector3i(271, 0, 120))
	var solenoid_copy := _at(Vector3i(270, 0, 120))
	var far_copy := _at(Vector3i(269, 0, 120))
	_check(gate_copy != 0 and solenoid_copy != 0 and far_copy != 0, "the copies stand at the mirror cells")
	if solenoid_copy != 0:
		var link: Dictionary = (grid.get_part(solenoid_copy)["links"] as Dictionary).get("on", {})
		_check(int(link.get("uid", 0)) == gate_copy, "the copied solenoid listens to the copied gate")
		var rot: Basis = grid.get_part(solenoid_copy)["rot"]
		_check(rot.is_equal_approx(MirrorTools.M * Basis(Vector3.UP, PI * 0.5) * MirrorTools.M), "the copy is turned the mirror way")
	if far_copy != 0:
		var link: Dictionary = (grid.get_part(far_copy)["links"] as Dictionary).get("on", {})
		_check(int(link.get("uid", 0)) == outside, "a link from outside the selection stays on the outside part")
	_check(controller.selection.size() == 3 and controller.selection.has(gate_copy), "the copies become the selection")
	grid.undo()
	_check(grid.part_count() == before, "one Undo takes the mirror copy away")


func _box() -> void:
	controller.set_tool(3)
	controller.selection = []
	var count := 0
	for x in 4:
		for z in 4:
			if grid.add_part(BuildGrid.make_record("block", Vector3i((200 + x) * c + h, h, (200 + z) * c + h),
					Basis.IDENTITY, Vector3i(c, c, c), "steel", Color.GRAY)) != 0:
				count += 1
	controller.select_box(Vector3i(201, 0, 201), Vector3i(202, 3, 202), false)
	_check(controller.selection.size() == 4, "a 2 x 2 box selects 4 of the 16 blocks (%d)" % controller.selection.size())
	controller.select_box(Vector3i(200, 0, 200), Vector3i(200, 0, 203), true)
	_check(controller.selection.size() == 8, "Shift adds a row of 4 more (%d)" % controller.selection.size())
	# Alt+click twice does the same through the tool.
	_aim(Vector3i(203, 1, 203), _at(Vector3i(203, 0, 203)))
	controller._box_click()
	_check(controller._box_pending, "the first Alt+click sets a corner")
	_aim(Vector3i(203, 1, 200), _at(Vector3i(203, 0, 200)))
	controller._box_click()
	_check(not controller._box_pending and controller.selection.size() == 4, "the second Alt+click selects the column (%d)" % controller.selection.size())
	# The group moves and copies together, keeping its links.
	var before: int = grid.part_count()
	controller.copy_selection()
	controller._paste_at(controller._clipboard_anchor + Vector3i(0, 0, 10 * c))
	_check(grid.part_count() == before + 4, "the box selection copies and pastes as a group")


## Every tool's change comes back with one Ctrl+Z.
func _undo_every_tool() -> void:
	var probe: int = grid.add_part(BuildGrid.make_record("block", Vector3i(300 * c + h, h, 300 * c + h),
			Basis.IDENTITY, Vector3i(c, c, c), "steel", Color.GRAY))
	var steps := {
		"Place": func() -> void:
			controller.set_tool(0)
			controller.part_type = "block"
			_aim(Vector3i(300, 1, 300), probe)
			controller._use_place(),
		"Delete": func() -> void:
			controller.set_tool(1)
			_aim(Vector3i(300, 1, 300), probe)
			controller._use_tool(),
		"Config": func() -> void:
			controller.set_tool(2)
			controller.selection = [probe]
			controller.set_config_size(0, 2.0),
		"Transform": func() -> void:
			controller.set_tool(3)
			controller.selection = [probe]
			controller.move_selection(Vector3i(c, 0, 0)),
		"Paint": func() -> void:
			controller.set_tool(4)
			controller.brush_color = Color(0.9, 0.1, 0.1)
			_aim(Vector3i(300, 1, 300), probe)
			controller._use_tool(),
		"Scale": func() -> void:
			controller.set_tool(5)
			controller.selection = [probe]
			controller._drag = {"bounds": controller._selection_bounds(), "records": {probe: grid.get_part(probe)}}
			controller._apply(controller._scaled(c, 2, 1, false)),
		"Link": func() -> void:
			controller.set_tool(2)
			grid.set_links(probe, {"x": {"uid": probe, "output": "y"}}),
		"Rotate": func() -> void:
			controller.set_tool(3)
			controller.selection = [probe]
			controller.rotate_selection(Vector3.UP),
	}
	for name in steps:
		var state: Dictionary = grid._snapshot()
		(steps[name] as Callable).call()
		var changed: bool = grid._snapshot() != state
		grid.undo()
		var back: bool = grid._snapshot() == state
		_check(changed and back, "%s: changes the build and one Undo puts it back" % name)
		grid.redo()
		var redone: bool = grid._snapshot() != state
		grid.undo()
		_check(redone, "%s: Redo does it again" % name)
