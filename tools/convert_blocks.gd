extends SceneTree

const Native = preload("res://scripts/native.gd")
## Build 83: converts builds to the two native blocks (scripts/block_converter.gd):
## servo-like parts carrying only wings become control-surface hinges, and
## each wheel with its hub motor, spring, steering servo and gear-leg mover
## becomes a wheel block. Each file is read, spawned as built to find its
## bodies and joints, converted, spawned again to check nothing came loose,
## and written back over itself (or to --out).
##
##   godot --headless --path . -s tools/convert_blocks.gd -- [options] <build.json>...
##     --out <folder>         write there instead of over each file
##     --names <file.json>    also renumber a names file ({"name": part index})
##                            for the build given just before it
##     --no-hinges / --no-wheels   leave that kind alone
##     --dry                  only say what it would do
## With no files: every build in the game's own saves folder (user://saves),
## each one copied first to "<name> (jointed).json" if no copy is there yet.

const SaveManager = preload("res://scripts/save_manager.gd")
const BlockConverter = preload("res://scripts/block_converter.gd")
const BuildGrid = preload("res://scripts/build_grid.gd")

var main: Node
var frame := 0
var jobs: Array = []        # [path, names path or ""]
var out_dir := ""
var hinges := true
var wheels := true
var dry := false
var failed := 0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var index := 0
	while index < args.size():
		var arg := str(args[index])
		match arg:
			"--out":
				index += 1
				out_dir = str(args[index])
			"--names":
				index += 1
				if not jobs.is_empty():
					jobs[jobs.size() - 1][1] = str(args[index])
			"--no-hinges":
				hinges = false
			"--no-wheels":
				wheels = false
			"--dry":
				dry = true
			_:
				jobs.append([arg, ""])
		index += 1
	if jobs.is_empty():
		for name in SaveManager.list_saves():
			if str(name).ends_with("(jointed)"):
				continue
			var path := SaveManager.path_for(name)
			var copy := SaveManager.path_for("%s (jointed)" % name)
			if not dry and not FileAccess.file_exists(copy):
				DirAccess.copy_absolute(path, copy)
			jobs.append([path, ""])
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


var busy := false
var next_job := 0


func _process(_delta: float) -> bool:
	frame += 1
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame >= 8 and not busy:
		if next_job >= jobs.size():
			print("CONVERT: done, %d failed" % failed)
			quit(1 if failed > 0 else 0)
			return true
		_run(next_job)
		next_job += 1
	return false


func _run(at: int) -> void:
	busy = true
	await _convert(str(jobs[at][0]), str(jobs[at][1]))
	busy = false


func _spawn(on: bool) -> void:
	var spawner: Node = main.get_node("Spawner")
	if bool(spawner.spawned) != on:
		main.get_node("BuildController").toggle_spawn()


func _convert(path: String, names_path: String) -> void:
	var grid: Node = main.get_node("BuildGrid")
	var spawner: Node = main.get_node("Spawner")
	_spawn(false)
	var original: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	var loaded: Dictionary = SaveManager.load_build_file(grid, path)
	if str(loaded["error"]) != "":
		print("CONVERT: FAIL %s: %s" % [path.get_file(), loaded["error"]])
		failed += 1
		return
	var old_uids: Array = grid.all_uids()
	old_uids.sort()
	if old_uids.size() != (original["parts"] as Array).size():
		print("CONVERT: FAIL %s: %d of %d parts loaded" % [path.get_file(), old_uids.size(), (original["parts"] as Array).size()])
		failed += 1
		return
	_spawn(true)
	var bodies_before: int = spawner.all_bodies().size()
	var the_plan: Dictionary = BlockConverter.plan(spawner, grid)
	if not hinges:
		the_plan["hinges"] = []
	if not wheels:
		the_plan["units"] = []
	# Which kept parts sat on a jointed body of the unit's own (a leg, an arm,
	# a steering head), not on the chassis: their loads came in through a
	# joint, so as part of the body they load nothing either (Build 85).
	var chassis_now: RigidBody3D = spawner.heaviest_body()
	for unit in the_plan["units"]:
		var off := {}
		for uid in unit["keep"]:
			var kb: RigidBody3D = spawner.piece_body(int(uid) * BlockConverter.PIECES)
			if kb != null and kb != chassis_now:
				off[int(uid)] = true
		unit["off_chassis"] = off
	# Gear that folds: raise the jointed legs once, the rest held still, and
	# see where their weight goes and how far up the wheels really get.
	var outline_up := Vector3.INF
	if not dry:
		var native_was: bool = Native.enabled
		Native.enabled = false
		_spawn(false)
		_spawn(true)
		var started: Dictionary = BlockConverter.fold_start(spawner, grid, the_plan)
		if not started.is_empty():
			for tick in int(float(started["seconds"]) * Engine.physics_ticks_per_second):
				await physics_frame
			BlockConverter.fold_finish(spawner, the_plan, started)
			# The air it catches as it flies, its gear up (Build 85): what the
			# wheel blocks carry is the up gear's, as the jointed legs had then.
			outline_up = BlockConverter.total_outline(spawner)
		_spawn(false)
		Native.enabled = native_was
		_spawn(true)
		BlockConverter.set_folds(the_plan)
	# What its outline caught the air with, its cars' turning wheels at 85%.
	var outline_before: Vector3 = (outline_up if outline_up != Vector3.INF else BlockConverter.total_outline(spawner)) \
			- BlockConverter.spinning_discount(spawner, the_plan)
	_spawn(false)
	var line := "%s: %d hinges, %d wheel units (%d wheel blocks)" % [path.get_file(), (the_plan["hinges"] as Array).size(),
			(the_plan["units"] as Array).size(), _block_count(the_plan)]
	for item in the_plan["skipped"]:
		line += "; left %s (%s)" % [item[0], item[1]]
	if (the_plan["hinges"] as Array).is_empty() and (the_plan["units"] as Array).is_empty():
		print("CONVERT: %s: nothing to convert%s" % [path.get_file(), line.substr(line.find(";")) if line.find(";") >= 0 else ""])
		return
	if dry:
		print("CONVERT: (dry) " + line)
		return
	var applied: Dictionary = BlockConverter.apply(grid, the_plan)
	var map: Dictionary = applied["map"]
	# The leg parts a folding gear kept go up with it (Build 85): each its own
	# fold, as its jointed body turned.
	var leg_updates := {}
	for unit in the_plan["units"]:
		var folds: Dictionary = unit.get("leg_folds", {})
		var off: Dictionary = unit.get("off_chassis", {})
		for uid in unit["keep"]:
			if (folds.has(int(uid)) or off.has(int(uid))) and grid.get_part(int(uid)) != null and not (grid.get_part(int(uid)) as Dictionary).is_empty():
				var record: Dictionary = grid.get_part(int(uid)).duplicate(true)
				var props: Dictionary = record.get("props", {})
				props["leg_fold"] = folds[int(uid)][1] if folds.has(int(uid)) else [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
				record["props"] = props
				leg_updates[int(uid)] = record
	if not leg_updates.is_empty():
		grid.update_parts(leg_updates)
	# Anything that came loose (an arm whose spring went): off too, its mass
	# on the wheel block that took that unit's place.
	for attempt in 3:
		_spawn(true)
		var loose: Array = _loose_parts(spawner, grid, the_plan)
		_spawn(false)
		if loose.is_empty():
			break
		var add := {}
		for uid in loose:
			var unit: Dictionary = loose_unit(the_plan, uid)
			var block_uid := _nearest_block(grid, unit, uid)
			add[block_uid] = float(add.get(block_uid, 0.0)) + BuildGrid.mass_of(grid.get_part(uid))
			map[uid] = block_uid
		grid.begin_batch()
		grid.remove_parts(loose)
		var updates := {}
		for block_uid in add:
			var record: Dictionary = grid.get_part(block_uid).duplicate(true)
			record["props"]["mass"] = snappedf(float(record["props"]["mass"]) + float(add[block_uid]), 0.01)
			updates[block_uid] = record
		grid.update_parts(updates)
		grid.end_batch()
		line += "; %d loose parts folded into their wheel blocks" % loose.size()
	# The air drag as it was: what the welded parts no longer catch, carried
	# by the parts that took their places.
	_spawn(true)
	var lost: Vector3 = outline_before - BlockConverter.total_outline(spawner)
	_spawn(false)
	BlockConverter.keep_drag(grid, the_plan, lost)
	_spawn(true)
	var bodies_after: int = spawner.all_bodies().size()
	var outline_after: Vector3 = BlockConverter.total_outline(spawner)
	_spawn(false)
	line += "; bodies %d -> %d; outline (m², X Y Z) %.2f %.2f %.2f -> %.2f %.2f %.2f" % [bodies_before, bodies_after,
			outline_before.x, outline_before.y, outline_before.z, outline_after.x, outline_after.y, outline_after.z]
	for note in applied["notes"]:
		line += "; " + str(note)
	# Written as the game writes a build, then back where it was on the pad if
	# the file was from before pads were wider, so the file changes no more
	# than it must.
	var error: String = SaveManager.save_build(grid, "_convert")
	if error != "":
		print("CONVERT: FAIL %s: %s" % [path.get_file(), error])
		failed += 1
		return
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SaveManager.path_for("_convert")))
	DirAccess.remove_absolute(SaveManager.path_for("_convert"))
	data["name"] = original.get("name", data["name"])
	if not original.has("pad_width_blocks"):
		data.erase("pad_width_blocks")
		var shift := float((BuildGrid.SIZE.x - BuildGrid.OLD_WIDTH) / 2)
		for entry in data["parts"]:
			var pos: Array = entry["pos"]
			pos[0] = float(pos[0]) - shift
	var target := path if out_dir == "" else out_dir.path_join(path.get_file())
	var file := FileAccess.open(target, FileAccess.WRITE)
	file.store_string(JSON.stringify(data, "\t") + "\n")
	file.close()
	# Old part positions to new ones, for names files.
	var new_uids: Array = grid.all_uids()
	new_uids.sort()
	var new_index := {}
	for index in new_uids.size():
		new_index[new_uids[index]] = index
	if names_path != "":
		var names: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(names_path))
		for key in names:
			var old_uid: int = old_uids[int(names[key])]
			var now: int = int(map.get(old_uid, old_uid))
			if new_index.has(now):
				names[key] = new_index[now]
			else:
				print("CONVERT: %s: name %s points at a part that went" % [names_path.get_file(), key])
		var out := FileAccess.open(names_path, FileAccess.WRITE)
		out.store_string(JSON.stringify(names) + "\n")
		out.close()
	print("CONVERT: " + line)


func _block_count(the_plan: Dictionary) -> int:
	var count := 0
	for unit in the_plan["units"]:
		count += (unit["blocks"] as Array).size()
	return count


## Parts a unit kept (uprights, arms) that now hold on to nothing: a body of
## their own made of nothing else.
func _loose_parts(spawner: Node, grid: Node, the_plan: Dictionary) -> Array:
	var kept := {}
	for unit in the_plan["units"]:
		for uid in unit["keep"]:
			kept[uid] = true
	var chassis: RigidBody3D = spawner.heaviest_body()
	var loose: Array = []
	for body in spawner.all_bodies():
		if body == chassis:
			continue
		var parts := {}
		var all_kept := true
		for piece in spawner.body_pieces(body):
			var uid := int(piece) / BlockConverter.PIECES
			parts[uid] = true
			if not kept.has(uid):
				all_kept = false
		if all_kept and not parts.is_empty():
			loose.append_array(parts.keys())
	return loose


func loose_unit(the_plan: Dictionary, uid: int) -> Dictionary:
	for unit in the_plan["units"]:
		if (unit["keep"] as Array).has(uid):
			return unit
	return {}


func _nearest_block(grid: Node, unit: Dictionary, uid: int) -> int:
	var at := Vector3(grid.get_part(uid)["pos"] as Vector3i)
	var best := 0
	for block_uid in unit.get("new_uids", []):
		if int(block_uid) == 0:
			continue
		if best == 0 or Vector3(grid.get_part(block_uid)["pos"] as Vector3i).distance_to(at) \
				< Vector3(grid.get_part(best)["pos"] as Vector3i).distance_to(at):
			best = block_uid
	return best
