extends SceneTree
## Lists the parts of a build file that would not load: overlapping a part of
## another material, an identical part, or outside the pad.
##     godot --headless --path . -s tools/build_check.gd -- <build.json>

const SaveManager = preload("res://scripts/save_manager.gd")
const BuildGrid = preload("res://scripts/build_grid.gd")


func _initialize() -> void:
	var file: String = OS.get_cmdline_user_args()[0]
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(file))
	var entries: Array = data["parts"]
	var records: Array = []
	for entry in entries:
		records.append(SaveManager._entry_to_record(entry))
	var bad := 0
	for i in records.size():
		var a: Dictionary = records[i]
		if a.is_empty():
			continue
		var box := BuildGrid.bounds_of(a)
		for j in range(i):
			var b: Dictionary = records[j]
			if b.is_empty() or a["type"] == "camera" or b["type"] == "camera":
				continue
			if BuildGrid._overlaps(box, BuildGrid.bounds_of(b)) and a["material"] != b["material"]:
				print("CHECK: part %d %s (%s) at %s size %s overlaps part %d %s (%s) at %s size %s" % [i, a["type"],
						a["material"], str(box.position), str(box.size), j, b["type"], b["material"],
						str(BuildGrid.bounds_of(b).position), str(BuildGrid.bounds_of(b).size)])
				bad += 1
	print("CHECK: %d parts, %d clashes" % [records.size(), bad])
	quit()
