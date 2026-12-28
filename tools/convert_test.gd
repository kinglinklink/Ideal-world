extends SceneTree
## Converter test (Build 83): runs tools/convert_blocks.gd, as you would, on
## copies of the Dodge Viper, the F-35 and the traffic sedan as they were
## built, joints and all (since Build 85 the saves are converted: the jointed
## Viper is kept in saves/, the F-35 and the sedan in tools/fixtures/), and
## checks:
##   - each comes down to the bodies it should (the wheels and moving
##     surfaces no longer bodies of their own);
##   - every link in the converted file reads a part and an output that are
##     there (links that read a motor, servo or spring read the wheel block);
##   - a names file is renumbered onto the wheel blocks;
##   - its outline against the air (what body drag counts) is as it was;
##   - spawned, the converted Viper stands on its four wheel blocks at the
##     height it was built at, their loads adding up to its weight.
##     godot --headless --path . -s tools/convert_test.gd
## Prints CONVERT TEST: ok / FAIL lines and exits 1 on any failure.

const SaveManager = preload("res://scripts/save_manager.gd")
const PartPorts = preload("res://scripts/part_ports.gd")
const BlockConverter = preload("res://scripts/block_converter.gd")

const BUILDS := [
	# file, bodies after, wheel blocks, hinges, names file
	["res://saves/Dodge Viper (jointed).json", 1, 4, 2, "res://tools/viper_jointed.names.json"],
	["res://tools/fixtures/F-35 Lightning II (jointed).json", 10, 4, 18, ""],
	["res://tools/fixtures/sedan (jointed).json", 1, 4, 0, ""],
]

var main: Node
var frame := 0
var failed := 0
var folder := ""
var viper_path := ""
var settle := 0.0


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _check(ok: bool, text: String) -> void:
	print("CONVERT TEST: ", "ok    " if ok else "FAIL  ", text)
	if not ok:
		failed += 1


func _process(delta: float) -> bool:
	frame += 1
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame == 8:
		_convert_all()
		if failed > 0:
			return _finish()
		var grid: Node = main.get_node("BuildGrid")
		SaveManager.load_build_file(grid, viper_path)
		main.get_node("BuildController").toggle_spawn()
	if frame > 8:
		settle += delta
		if settle >= 3.0:
			_check_viper()
			return _finish()
	return false


func _finish() -> bool:
	print("CONVERT TEST: ", "PASS" if failed == 0 else "FAIL (%d)" % failed)
	quit(1 if failed > 0 else 0)
	return true


func _convert_all() -> void:
	folder = OS.get_user_data_dir().path_join("convert_test")
	DirAccess.make_dir_recursive_absolute(folder)
	var args := ["--headless", "--path", ProjectSettings.globalize_path("res://"), "-s", "tools/convert_blocks.gd", "--"]
	var names_copies := {}
	for build in BUILDS:
		var copy := folder.path_join(str(build[0]).get_file())
		DirAccess.copy_absolute(ProjectSettings.globalize_path(build[0]), copy)
		args.append(copy)
		if str(build[4]) != "":
			var names_copy := folder.path_join(str(build[4]).get_file())
			DirAccess.copy_absolute(ProjectSettings.globalize_path(build[4]), names_copy)
			args.append_array(["--names", names_copy])
			names_copies[copy] = names_copy
	var output: Array = []
	var code := OS.execute(OS.get_executable_path(), args, output, true)
	var text := "\n".join(output)
	_check(code == 0 and text.contains("CONVERT: done, 0 failed"), "the converter ran (exit %d)" % code)
	for build in BUILDS:
		var copy := folder.path_join(str(build[0]).get_file())
		var line := ""
		for item in text.split("\n"):
			if item.begins_with("CONVERT: %s:" % copy.get_file()):
				line = item
		var bodies := line.get_slice("; bodies ", 1).get_slice(";", 0).strip_edges()
		_check(bodies.ends_with("-> %d" % int(build[1])), "%s: bodies %s" % [copy.get_file(), bodies])
		_check(line.contains("%d hinges" % int(build[3])) and line.contains("(%d wheel blocks)" % int(build[2])),
				"%s: %d hinges, %d wheel blocks" % [copy.get_file(), int(build[3]), int(build[2])])
		var outline := line.get_slice("outline (m², X Y Z) ", 1).get_slice(";", 0)
		var halves := outline.split(" -> ")
		_check(halves.size() == 2 and halves[0].strip_edges() == halves[1].strip_edges(),
				"%s: its outline against the air is as it was (%s)" % [copy.get_file(), outline])
		_check_links(copy)
		if names_copies.has(copy):
			_check_names(copy, names_copies[copy])
		if str(build[0]).contains("Viper"):
			viper_path = copy


## Every link reads a part that is in the file and an output that part has.
func _check_links(path: String) -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	var parts: Array = data["parts"]
	var bad: Array = []
	var into_blocks := 0
	for index in parts.size():
		var links: Dictionary = (parts[index] as Dictionary).get("links", {})
		for input in links:
			var source := int(links[input]["part"])
			var output := str(links[input]["output"])
			if source < 0 or source >= parts.size():
				bad.append("%d.%s" % [index, input])
				continue
			var type := str(parts[source]["type"])
			var outputs: Array = []
			for port in PartPorts.outputs_of(type):
				outputs.append(port[0])
			if not outputs.has(output) and not PartPorts.outputs_of(type).is_empty():
				bad.append("%d.%s <- %s.%s" % [index, input, type, output])
			if type == "wheel_block":
				into_blocks += 1
	_check(bad.is_empty(), "%s: every link reads a part and output that are there %s" % [path.get_file(), str(bad.slice(0, 4))])
	if path.contains("Viper"):
		_check(into_blocks >= 4, "Dodge Viper: the traction control reads the wheel blocks (%d links)" % into_blocks)


func _check_names(path: String, names_path: String) -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	var names: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(names_path))
	var parts: Array = data["parts"]
	var ok := true
	for key in ["motor_FL", "steer_L", "spring_RR"]:
		if not names.has(key) or str(parts[int(names[key])]["type"]) != "wheel_block":
			ok = false
	_check(ok, "%s: the names of its motors, servos and springs now name its wheel blocks" % names_path.get_file())


func _check_viper() -> void:
	var spawner: Node = main.get_node("Spawner")
	var wheels: Array = spawner.get("_wheels")
	_check(wheels.size() == 4, "the converted Viper spawns with 4 wheel blocks (%d)" % wheels.size())
	var chassis: RigidBody3D = spawner.heaviest_body()
	var load := 0.0
	var worst := 0.0
	for item in wheels:
		var wheel: Dictionary = item
		load += float(spawner.read_output(int(wheel["uid"]), "load", 0.0))
		worst = maxf(worst, absf(float(spawner.read_output(int(wheel["uid"]), "travel", 0.0))))
	var weight := 0.0
	for body in spawner.all_bodies():
		weight += (body as RigidBody3D).mass * 9.8
	_check(absf(load - weight) < 0.03 * weight, "it stands on them: %.0f N for its %.0f N" % [load, weight])
	_check(worst < 0.01, "at the height it was built at (%.1f cm off at most)" % (worst * 100.0))
	_check(chassis != null and chassis.global_transform.basis.y.dot(Vector3.UP) > 0.999, "level")
