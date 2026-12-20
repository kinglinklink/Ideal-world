extends SceneTree
## Turns plants/geometry.json (written by tools/make_plants.py) into Godot
## mesh resources, plants/meshes/<species>.res (three shapes in one, told
## apart by UV2.y) and <species>_far.res (crossed cards). Run by
## make_plants.py, or by hand:
##     godot --headless --path . -s tools/save_plants.gd


func _initialize() -> void:
	var geometry: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://plants/geometry.json"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://plants/meshes"))
	var count := 0
	for id in geometry:
		for which in ["full", "far"]:
			var data: Dictionary = geometry[id][which]
			var mesh := _mesh(data)
			var path := "res://plants/meshes/%s%s.res" % [id, "" if which == "full" else "_far"]
			var error := ResourceSaver.save(mesh, path, ResourceSaver.FLAG_COMPRESS)
			if error != OK:
				printerr("PLANTS: could not save ", path, " (", error, ")")
			count += 1
	print("PLANTS: saved %d meshes" % count)
	quit()


func _mesh(data: Dictionary) -> ArrayMesh:
	var pos: Array = data["pos"]
	var nrm: Array = data["nrm"]
	var uv: Array = data["uv"]
	var col: Array = data["col"]
	var uv2: Array = data["uv2"]
	var count := pos.size() / 3
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var uvs2 := PackedVector2Array()
	var colours := PackedColorArray()
	vertices.resize(count)
	normals.resize(count)
	uvs.resize(count)
	uvs2.resize(count)
	colours.resize(count)
	for i in count:
		vertices[i] = Vector3(pos[i * 3], pos[i * 3 + 1], pos[i * 3 + 2])
		normals[i] = Vector3(nrm[i * 3], nrm[i * 3 + 1], nrm[i * 3 + 2])
		uvs[i] = Vector2(uv[i * 2], uv[i * 2 + 1])
		uvs2[i] = Vector2(uv2[i * 2], uv2[i * 2 + 1])
		colours[i] = Color(col[i * 4], col[i * 4 + 1], col[i * 4 + 2], col[i * 4 + 3])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TEX_UV2] = uvs2
	arrays[Mesh.ARRAY_COLOR] = colours
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
