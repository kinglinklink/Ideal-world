extends SceneTree
## Loads the B-1B save the way the game does and reports anything skipped
## or any signal the loader drops.
##     godot --headless --path . -s tools/b1_load.gd

const SaveManager = preload("res://scripts/save_manager.gd")
const BuildGrid = preload("res://scripts/build_grid.gd")


func _initialize() -> void:
	var grid := BuildGrid.new()
	root.add_child(grid)
	var text := FileAccess.get_file_as_string("res://saves/B-1B Lancer.json")
	var data: Dictionary = JSON.parse_string(text)
	var index := 0
	var bad := 0
	for entry in data["parts"]:
		var record: Dictionary = SaveManager._entry_to_record(entry)
		if record.is_empty():
			print("UNREADABLE ", index, " ", entry.get("type", "?"))
			bad += 1
		else:
			var why := grid.check(record)
			if why != "":
				print("SKIP ", index, " ", record["type"], " ", why, " pos ", record["pos"])
				bad += 1
			else:
				grid.add_part(record)
		index += 1
	print("PRECHECK bad ", bad, " of ", index)
	grid.clear()
	var result: Dictionary = SaveManager.load_build(grid, "B-1B Lancer")
	print("LOAD ", result)
	var linked := 0
	var parts := 0
	for uid in grid.all_uids():
		parts += 1
		var record: Dictionary = grid.get_part(uid)
		linked += int((record.get("links", {}) as Dictionary).size())
	print("PARTS ", parts, " LINKS ", linked)
	quit(0 if str(result.get("error", "")) == "" and int(result.get("skipped", 1)) == 0 else 1)
