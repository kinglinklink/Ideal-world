extends RefCounted
## Overhaul package 4b (Build 64): the native plants. First a lineup of
## every species, its three shapes side by side and its name over it, on
## the build pad: the small plants (grasses, wildflowers, ferns, ground
## cover) in summer and in spring, then the shrubs, marsh plants and
## beargrass in summer and in autumn. Then each of the six communities from
## the ground in spring, summer, autumn and winter, at a spot found from the
## map (plants.gd, communities_at). Taken on every preset in SHOT_PRESETS
## (default "ultra"), HUD hidden, as /tmp/shots/<SHOT_TAG>_<preset>_<view>.png:
##     SHOT_TAG=after xvfb-run -a -s "-screen 0 1920x1080x24" godot --path . --rendering-driver vulkan \
##         --resolution 1920x1080 -s tools/shot.gd -- plants
## SHOT_VIEWS=lineup_small_summer,prairie_summer picks some views. The spots
## found are written to /tmp/shots/plant_spots.json; with SHOT_SPOTS set to
## such a file the plan uses those spots instead, so the same views can be
## taken on a build without plants.gd ("before"): there the lineups are
## skipped.

const Origin = preload("res://scripts/origin.gd")
const MapInfo = preload("res://scripts/map_info.gd")
const Settings = preload("res://scripts/settings.gd")
const Traffic = preload("res://scripts/traffic.gd")

const SEASONS := {"spring": 0.15, "summer": 0.32, "autumn": 0.55, "winter": 0.82}
const COMMUNITY_VIEWS := ["prairie", "dry_forest", "moist_forest", "subalpine", "shore", "wet_meadow"]
const SETTLE := 30

var VIEWS: Array = []
var presets: Array = ["ultra"]
var tag := "now"
var index := 0
var preset := 0
var next_at := 40
var camera: Camera3D = null
var spots: Dictionary = {}       # community -> [eye (map), aim (map)]
var lineup: Node3D = null
var Plants: GDScript = null


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	if frame == 5:
		var wanted := OS.get_environment("SHOT_PRESETS")
		if wanted != "":
			presets = Array(wanted.split(","))
		var name_tag := OS.get_environment("SHOT_TAG")
		if name_tag != "":
			tag = name_tag
		if ResourceLoader.exists("res://scripts/plants.gd"):
			Plants = load("res://scripts/plants.gd")
		for view in ["lineup_grasses_summer", "lineup_flowers1_summer", "lineup_flowers1_spring", "lineup_flowers2_summer", "lineup_flowers2_spring", "lineup_shrubs_summer", "lineup_shrubs_autumn"]:
			if Plants != null:
				VIEWS.append(view)
		for community in COMMUNITY_VIEWS:
			for season in SEASONS:
				VIEWS.append("%s_%s" % [community, season])
		var only := OS.get_environment("SHOT_VIEWS")
		if only != "":
			VIEWS = VIEWS.filter(func(v: String) -> bool: return v in only.split(","))
		main.get_node("Menus").start_game()
		main.get_node("Player").damage_enabled = false
		main.get_node("Birds").process_mode = Node.PROCESS_MODE_DISABLED
		Traffic.enabled = false
	if frame == 10:
		camera = Camera3D.new()
		camera.name = "ShotCamera"
		camera.far = 20000.0
		camera.fov = 55.0
		main.add_child(camera)
		main.get_node("Player").set_physics_process(false)
		_find_spots(main.get_node("Terrain"))
		if Plants != null:
			lineup = _make_lineup(main)
	if frame < 22:
		return false
	for layer in main.find_children("*", "CanvasLayer", true, false):
		(layer as CanvasLayer).visible = false
	if index >= VIEWS.size():
		return true
	var view: String = VIEWS[index]
	if frame == next_at:
		_set_up(main, view)
	if frame >= next_at:
		_place(main, view)
	if frame == next_at + SETTLE:
		tree.snap("%s_%s_%s" % [tag, presets[preset], view])
		preset += 1
		if preset >= presets.size():
			preset = 0
			index += 1
		next_at = frame + 2
	return false


## A spot for each community: where it is thickest, nearest the pad, with
## open ground ahead. Saved for the "before" run, or read from SHOT_SPOTS.
func _find_spots(terrain: Node) -> void:
	var given := OS.get_environment("SHOT_SPOTS")
	if given != "" and FileAccess.file_exists(given):
		var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(given))
		for community in saved:
			var pair: Array = saved[community]
			spots[community] = [Vector3(pair[0], pair[1], pair[2]), Vector3(pair[3], pair[4], pair[5])]
		return
	if Plants == null:
		return
	var found: Dictionary = {}
	for ring in range(1, 120):
		var r := ring * 180.0
		var steps := ring * 8
		for k in steps:
			var a := TAU * k / steps
			var x := 60.0 + r * cos(a)
			var z := 60.0 + r * sin(a)
			var y: float = terrain.height_at(x, z)
			var slope := Vector2(terrain.height_at(x + 4.0, z) - y, terrain.height_at(x, z + 4.0) - y) / 4.0
			var surface: Vector2i = terrain.surface_at(x, z)
			var shares: PackedFloat32Array = Plants.communities_at(x, z, y, slope, surface.x, Plants.woods_at(terrain, x, z))
			for c in COMMUNITY_VIEWS.size():
				var community: String = COMMUNITY_VIEWS[c]
				var at: int = Plants.COMMUNITIES.find(community)
				if found.has(community) or shares[at] < 0.85 or slope.length() > 0.35:
					continue
				# Looking downhill (or anywhere on the flat), ground 14 m ahead;
				# in the forests, toward the most trees.
				var way := -slope.normalized() if slope.length() > 0.02 else Vector2(cos(a + 1.0), sin(a + 1.0))
				if community in ["dry_forest", "moist_forest", "subalpine"]:
					var most := -1.0
					for d in 8:
						var try_way := Vector2(cos(TAU * d / 8.0), sin(TAU * d / 8.0))
						var trees := float(Plants.woods_at(terrain, x + try_way.x * 60.0, z + try_way.y * 60.0))
						if trees > most:
							most = trees
							way = try_way
				var ahead := Vector2(x, z) + way * 14.0
				var eye := Vector3(x, y + 1.7, z)
				var aim := Vector3(ahead.x, float(terrain.height_at(ahead.x, ahead.y)) + 0.4, ahead.y)
				found[community] = [eye, aim]
		if found.size() == COMMUNITY_VIEWS.size():
			break
	spots = found
	var out: Dictionary = {}
	for community in spots:
		var pair: Array = spots[community]
		out[community] = [pair[0].x, pair[0].y, pair[0].z, pair[1].x, pair[1].y, pair[1].z]
	DirAccess.make_dir_recursive_absolute("/tmp/shots")
	var file := FileAccess.open("/tmp/shots/plant_spots.json", FileAccess.WRITE)
	file.store_string(JSON.stringify(out))
	file.close()
	print("SHOT: spots ", out)


## Every species with its three shapes side by side and its name above, in
## two groups: the small plants in rows in front, the shrubs and tall ones
## behind. On the pad, which grows nothing of its own.
func _make_lineup(main: Node) -> Node3D:
	var terrain: Node = main.get_node("Terrain")
	var plants: Node = terrain.get("plants")
	var holder := Node3D.new()
	holder.name = "PlantLineup"
	main.add_child(holder)
	var grid: Node3D = main.get_node("BuildGrid")
	var origin := grid.global_position + Vector3(20.0, 0.6, 20.0)
	var small_count := 0
	var flower_count := 0
	var big_count := 0
	for row in plants.species:
		var big: bool = str(row["form"]) == "shrub" or str(row["kind"]) in ["tall_shrub", "marsh"] or str(row["form"]) == "beargrass"
		var heights: Array = row["height"]
		# Small plants in rows of 8 two metres apart; the big ones in two rows of 8 behind.
		var spacing := 0.45
		var at := Vector3.ZERO
		if big:
			spacing = 1.45
			at = Vector3((big_count % 8) * 4.6, 0.0, 30.0 + (big_count / 8) * 7.0)
			big_count += 1
		else:
			# The grasses, ferns and ground cover in two rows; the wildflowers in
			# three rows further on, each group framed in a picture of its own.
			# Groups of up to 10 in rows of 5: the grasses, ferns and ground
			# cover; then the wildflowers in two groups, each in a picture of its own.
			var group := 0
			var slot := small_count
			if str(row["kind"]) == "wildflower":
				group = 1 + flower_count / 10
				slot = flower_count % 10
				flower_count += 1
			else:
				small_count += 1
			at = Vector3((slot % 5) * 1.3, 0.0, group * 8.0 + (slot / 5) * 1.6)
		var width := spacing
		var field := MultiMesh.new()
		field.transform_format = MultiMesh.TRANSFORM_3D
		field.use_custom_data = true
		field.mesh = load("res://plants/meshes/%s.res" % row["id"])   # all three shapes in one
		field.instance_count = 3
		for shape in 3:
			field.set_instance_transform(shape, Transform3D(Basis(Vector3.UP, 0.4 + shape * 1.3), Vector3(width * shape, 0.0, 0.0)))
			var tall: float = [lerpf(heights[0], heights[1], 0.15), heights[1], (heights[0] + heights[1]) * 0.5][shape]
			field.set_instance_custom_data(shape, Color(float(shape), 0.3 * shape + 0.2, 500.0, tall))
		var instance := MultiMeshInstance3D.new()
		instance.multimesh = field
		instance.material_override = plants._look
		instance.custom_aabb = AABB(Vector3(-3.0, -1.0, -3.0), Vector3(width * 3.0 + 6.0, 8.0, 6.0))
		instance.position = origin + at
		holder.add_child(instance)
		var label := Label3D.new()
		label.text = str(row["name"])
		label.font_size = 40 if not big else 56
		label.pixel_size = 0.0028 if not big else 0.005
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.modulate = Color(1, 1, 1)
		label.outline_size = 8
		label.position = origin + at + Vector3(width, float(heights[1]) + (0.25 if not big else 0.5), 0.0)
		holder.add_child(label)
	holder.set_meta("origin", origin)
	return holder


func _set_up(main: Node, view: String) -> void:
	var panel: Node = main.get_node("Menus").settings_panel
	Settings.use_preset(panel.values, str(presets[preset]))
	panel.values["sky"] = "cycle"
	panel.values["frame_mode"] = "unlimited"
	panel.values["auto_quality"] = false
	for pair in OS.get_environment("SHOT_SET").split(",", false):
		var kv := pair.split("=")
		panel.values[kv[0]] = kv[1] == "true" if kv[1] in ["true", "false"] else (float(kv[1]) if kv[1].is_valid_float() else kv[1])
	panel.call("_commit")
	var season := view.get_slice("_", view.get_slice_count("_") - 1)
	var weather: Node = main.get_node("Weather")
	weather.year_fraction = float(SEASONS.get(season, 0.32))
	if view.begins_with("lineup") and season == "summer":
		weather.year_fraction = 0.26   # late June, when most are out
	weather.call("_update_season")
	weather.set_mode("clear")
	var settled: Array = weather.PRESETS["clear"]
	weather.cloud = settled[0]
	weather.precipitation = settled[1]
	weather.haze = settled[4]
	weather.darkness = settled[5]
	# Winter: snow lying in the valley, as after a snowfall.
	var grass: Variant = main.get_node("Terrain").get("grass")
	if grass != null:
		grass.set("_snow", 1.0 if season == "winter" else 0.0)
		(grass as Node).call("_process", 0.0)
	var daylight: Node = main.get_node("Daylight")
	daylight.mode = "cycle"
	daylight.set_time(0.27 if season != "winter" else 0.3)
	daylight.mode = "day"
	if lineup != null:
		lineup.visible = view.begins_with("lineup")


func _place(main: Node, view: String) -> void:
	var eye := Vector3.ZERO
	var aim := Vector3.ZERO
	if view.begins_with("lineup"):
		var origin: Vector3 = lineup.get_meta("origin")
		if view.begins_with("lineup_grasses") or view.begins_with("lineup_flowers"):
			var group := 0 if view.begins_with("lineup_grasses") else int(view.substr(14, 1))
			var z := group * 8.0
			if group == 0:
				eye = origin + Vector3(2.6, 1.7, z + 2.0 + 4.2)
				aim = origin + Vector3(2.6, 0.1, z + 1.0)
			else:
				# Wildflowers are small: closer.
				eye = origin + Vector3(2.6, 1.05, z + 1.6 + 2.4)
				aim = origin + Vector3(2.6, 0.05, z + 0.5)
		else:
			eye = origin + Vector3(16.1, 5.0, 37.0 + 15.0)
			aim = origin + Vector3(16.1, 1.2, 33.5)
		camera.make_current()
		camera.look_at_from_position(eye, aim, Vector3.UP)
		return
	var community := view.substr(0, view.rfind("_"))
	if not spots.has(community):
		return
	var pair: Array = spots[community]
	camera.make_current()
	camera.look_at_from_position(Origin.to_world(pair[0]), Origin.to_world(pair[1]), Vector3.UP)
	# Fill the plants and grass in at once (they build a few squares a frame).
	var terrain: Node = main.get_node("Terrain")
	for i in 40:
		for name in ["grass", "plants"]:
			var node: Variant = terrain.get(name)
			if node != null and (node as Node).is_processing():
				(node as Node).call("_process", 0.0)
