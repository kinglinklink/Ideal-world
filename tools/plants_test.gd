extends SceneTree
## Tests for the native plants (Build 64, overhaul package 4b):
##     godot --headless --path . -s tools/plants_test.gd
## The catalog's 45 species each have a mesh with three shapes and a far
## mesh; the communities add up to one on natural ground and are empty on
## the lake and on roads; all six are found on the map; the grass setting
## off draws none, Short only grasses and the bigger shrubs, Long
## everything; no species is more than about 40% of a square but rough
## fescue on the prairie; nothing grows on the build pad; shrubs over a
## metre are solid and nothing else is; the squares are picked again only
## once the eye has moved a few metres (Build 69). Prints PLANTS: ok / FAIL lines and
## PLANTS: N failures.

const Settings = preload("res://scripts/settings.gd")
const Traffic = preload("res://scripts/traffic.gd")
const Origin = preload("res://scripts/origin.gd")
const Plants = preload("res://scripts/plants.gd")

var main: Node
var terrain: Node
var plants: Node
var camera: Camera3D
var frame := 0
var failures := 0
var spot := Vector3.ZERO


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _check(ok: bool, text: String) -> void:
	print("PLANTS: ", "ok    " if ok else "FAIL  ", text)
	if not ok:
		failures += 1


func _process(_delta: float) -> bool:
	frame += 1
	if frame == 5:
		main.get_node("Menus").start_game()
		Traffic.enabled = false
		main.get_node("Player").damage_enabled = false
		main.get_node("Player").set_physics_process(false)
		terrain = main.get_node("Terrain")
		plants = terrain.get("plants")
		_check(plants != null, "the ground has its plants")
		if plants == null:
			return _done()
		_check_catalog()
		_check_communities()
		camera = Camera3D.new()
		main.add_child(camera)
		camera.make_current()
		camera.global_position = Origin.to_world(spot + Vector3(0.0, 1.7, 0.0))
		plants.set_level("off")
	if frame == 10:
		_check(plants.squares() == 0, "grass off: no plants")
		plants.set_level("long")
	if plants == null:
		return false
	if frame > 10 and frame < 400 and plants.squares() < 60:
		return false
	if frame > 10 and plants.level == "long" and not has_meta("long_done"):
		set_meta("long_done", true)
		_check_long()
		plants.set_level("short")
		return false
	if plants.level == "short" and not has_meta("short_done"):
		if plants.squares() < 20 and frame < 800:
			return false
		set_meta("short_done", true)
		_check_short()
		_check_repick()
		return _done()
	return false


func _done() -> bool:
	print("PLANTS: %d failures" % failures)
	return true


func _check_catalog() -> void:
	_check(plants.species.size() == 45, "45 species (%d)" % plants.species.size())
	var shapes_ok := true
	var missing: Array = []
	for row in plants.species:
		# Build 67: one mesh a shape, each holding that shape alone.
		var parts: Array = plants._full[int(row["index"])]
		var far: Mesh = plants._far[int(row["index"])]
		if parts.size() != 3 or far == null:
			missing.append(row["id"])
			continue
		for shape in 3:
			var uv2: PackedVector2Array = (parts[shape] as Mesh).surface_get_arrays(0)[Mesh.ARRAY_TEX_UV2]
			for v in uv2:
				if int(round(v.y)) != shape:
					shapes_ok = false
					break
			if uv2.is_empty():
				shapes_ok = false
	_check(missing.is_empty(), "every species has its meshes (missing %s)" % [missing])
	_check(shapes_ok, "every species has a mesh for each of its three shapes, holding that shape alone")


## The communities: one in all on natural ground, none on the lake or a
## road, and all six somewhere on the map. Also picks a prairie spot.
func _check_communities() -> void:
	var found := {}
	var sums_ok := true
	var lake_empty := true
	for gx in range(-40, 41):
		for gz in range(-40, 41):
			var x := gx * 120.0
			var z := gz * 120.0
			var y: float = terrain.height_at(x, z)
			var slope := Vector2(terrain.height_at(x + 4.0, z) - y, terrain.height_at(x, z + 4.0) - y) / 4.0
			var surface: Vector2i = terrain.surface_at(x, z)
			var shares: PackedFloat32Array = Plants.communities_at(x, z, y, slope, surface.x, Plants.woods_at(terrain, x, z))
			var total := 0.0
			for v in shares:
				total += v
			if surface.x != 0 or terrain.is_lake(x, z):
				if total > 0.0:
					lake_empty = false
				continue
			if y > -15.0 and absf(total - 1.0) > 0.001:
				sums_ok = false
			for c in shares.size():
				if shares[c] > 0.6:
					found[Plants.COMMUNITIES[c]] = true
			if spot == Vector3.ZERO and shares[Plants.PRAIRIE] > 0.95 and Vector2(x, z).length() > 200.0:
				spot = Vector3(x, y, z)
	_check(sums_ok, "the communities add up to one on natural ground")
	_check(lake_empty, "nothing grows on the lake or on roads")
	var six := ["prairie", "dry_forest", "moist_forest", "shore", "wet_meadow", "burn"]
	var missing := six.filter(func(n: String) -> bool: return not found.has(n))
	_check(missing.is_empty(), "the communities near the lake are all on the map (missing %s)" % [missing])


func _check_long() -> void:
	var grass_long := 0
	var long_counts: Dictionary = plants.count()
	for row in plants.species:
		if bool(row["grass"]):
			grass_long += int(long_counts.get(row["id"], 0))
	set_meta("grass_long", grass_long)
	var counts: Dictionary = plants.count()
	var total := 0
	for id in counts:
		total += int(counts[id])
	_check(total > 500, "long: plants round you (%d, %d species)" % [total, counts.size()])
	_check(counts.size() >= 12, "long: many species on the prairie (%d)" % counts.size())
	# No species over about 40% of a square's small plants, but rough fescue.
	var worst := 0.0
	var worst_id := ""
	var pad_clear := true
	var solid_ok := true
	var pad := Rect2(-2.0, -2.0, 132.0, 132.0)
	for square in plants._tiles:
		var tile: Dictionary = plants._tiles[square]
		var small_total := 0
		# Keyed species * 3 + shape since Build 67: add up each species' shapes.
		var by_species: Dictionary = {}
		for key in tile["meshes"]:
			var count := (tile["meshes"][key] as MultiMeshInstance3D).multimesh.instance_count
			by_species[int(key) / 3] = int(by_species.get(int(key) / 3, 0)) + count
			if bool(plants.species[int(key) / 3]["small"]) or bool(plants.species[int(key) / 3]["grass"]):
				small_total += count
		for key in tile["meshes"]:
			var index: int = int(key) / 3
			var row: Dictionary = plants.species[index]
			var field: MultiMesh = (tile["meshes"][key] as MultiMeshInstance3D).multimesh
			if (bool(row["small"]) or bool(row["grass"])) and small_total > 80 and str(row["id"]) != "rough_fescue":
				var share := float(by_species[index]) / small_total
				if share > worst:
					worst = share
					worst_id = str(row["id"])
			var holder: Node3D = tile["holder"]
			for i in field.instance_count:
				var at := Origin.to_map(holder.global_transform * field.get_instance_transform(i).origin)
				if pad.has_point(Vector2(at.x, at.z)):
					pad_clear = false
		var body: Node = (tile["holder"] as Node).get_node_or_null("Shrubs")
		if body != null:
			for collider in body.get_children():
				if not ((collider as CollisionShape3D).shape is CylinderShape3D) or ((collider as CollisionShape3D).shape as CylinderShape3D).height <= 1.0:
					solid_ok = false
			if (body as StaticBody3D).collision_layer != 16 or (body as StaticBody3D).collision_mask != 2:
				solid_ok = false
	_check(worst <= 0.5, "no species much over 40%% of a square, but rough fescue (worst %s %.0f%%)" % [worst_id, worst * 100.0])
	_check(pad_clear, "nothing grows on the build pad")
	_check(solid_ok, "only shrubs over a metre are solid, and only to the character")


func _check_short() -> void:
	var counts: Dictionary = plants.count()
	var wrong: Array = []
	for row in plants.species:
		if counts.has(row["id"]) and not bool(row["grass"]) and not bool(row["solid"]):
			wrong.append(row["id"])
	_check(wrong.is_empty(), "short: only grasses and the bigger shrubs (also %s)" % [wrong])
	_check(not counts.is_empty(), "short: some plants (%d species)" % counts.size())
	var grass_short := 0
	for row in plants.species:
		if bool(row["grass"]):
			grass_short += int(counts.get(row["id"], 0))
	var grass_long := int(get_meta("grass_long", 0))
	_check(grass_short <= grass_long * 1.25 + 50, "short: the grasses at their own share, not every plant as grass (%d, %d with everything)" % [grass_short, grass_long])


## Build 69: the squares are only picked again once the eye has moved;
## Build 76: once it is in another square. Moved further, the new squares
## are picked and built.
func _check_repick() -> void:
	var before: Vector2i = plants._picked_tile
	var squares_before: Array = plants._tiles.keys()
	camera.global_position += Vector3(1.0, 0.0, 0.0)
	plants._process(0.0)
	var eye := Origin.to_map(camera.global_position)
	var same_square := Vector2i(floori(eye.x / plants.TILE), floori(eye.z / plants.TILE)) == before
	_check(not same_square or (plants._picked_tile == before and plants._tiles.keys() == squares_before),
			"moved 1 m in the same square: the same squares, not picked again")
	camera.global_position += Vector3(60.0, 0.0, 0.0)
	plants._process(0.0)
	_check(plants._picked_tile != before, "moved 60 m: picked again")
	for i in 400:
		if plants._missing.is_empty():
			break
		plants._process(0.0)
		# Build 98: squares are worked out on worker threads; this loop runs
		# within one frame, so it waits for them as the frames would.
		plants.wait_for_jobs()
	var here: Vector2i = plants._picked_tile
	var wrong := 0
	for square in plants._wanted:
		if not plants._tiles.has(square):
			wrong += 1
	for square in plants._tiles:
		if not plants._wanted.has(square):
			wrong += 1
	_check(wrong == 0 and not plants._tiles.is_empty(), "moved 60 m: every square wanted there is built and no other (%d squares, %d wrong, at %s)" % [plants._tiles.size(), wrong, here])
