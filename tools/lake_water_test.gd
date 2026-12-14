extends SceneTree
## Build 60: water on every lake.
##     godot --headless --path . -s tools/lake_water_test.gd -- [lakes|drag]
## lakes: each far lake (Whitefish, Swan, Hungry Horse, Tally, Ashley) has
##   water along its lane and none on the land beside it; the character
##   swims there; a raft put on the water floats at its level and stays.
## drag: the same raft, about a floatplane's weight, pushed along the water
##   at Flathead with a floatplane's thrust: how fast it gets going.
## Prints LAKE: ok / FAIL lines.

const Origin = preload("res://scripts/origin.gd")
const MapInfo = preload("res://scripts/map_info.gd")
const SaveManager = preload("res://scripts/save_manager.gd")
const Traffic = preload("res://scripts/traffic.gd")

var LAKES := ["Whitefish Lake", "Swan Lake", "Hungry Horse Reservoir", "Tally Lake", "Ashley Lake"]
const PUSH := 4000.0          # N: about a Beaver's propeller at full power, standing

var main: Node
var spawner: Node
var grid: Node
var player: Node
var terrain: Node
var frame := 0
var mode := "lakes"
var failures := 0
var stage := 0
var stage_frame := 0
var lake_index := 0
var level := 0.0
var lane: Array = []
var raft: RigidBody3D = null


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	mode = args[0] if not args.is_empty() else "lakes"
	if args.size() > 1:
		LAKES = [args[1]]
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _check(ok: bool, text: String) -> void:
	print("LAKE: ", "ok    " if ok else "FAIL  ", text)
	if not ok:
		failures += 1


func _raft_file() -> String:
	# A balsa slab 4 m by 2 m by 0.5 m with a steel block on top: about 1.8 t.
	var parts := [
		{"type": "block", "pos": [128.0, 1.0, 128.0], "size": [8.0, 2.0, 16.0], "material": "balsa", "color": "#c8a060"},
		{"type": "block", "pos": [128.0, 3.25, 128.0], "size": [2.0, 2.5, 2.0], "material": "steel", "color": "#606060"},
	]
	var data := {"format": "ideal-world-build", "version": 1, "name": "_lake_raft", "block_size_m": 0.25, "parts": parts}
	var path := SaveManager.path_for("_lake_raft")
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(data))
	f.close()
	return "_lake_raft"


func _spawn_raft() -> void:
	var save_name := _raft_file()
	SaveManager.load_build(grid, save_name)
	DirAccess.remove_absolute(SaveManager.path_for(save_name))
	main.get_node("BuildController").toggle_spawn()
	raft = spawner.heaviest_body()
	print("LAKE: raft %.0f kg" % raft.mass)


## Puts the character, then the raft, on the water at a map point.
func _go_to(map_point: Vector2, water: float) -> void:
	var stand := Origin.to_world(Vector3(map_point.x, water - 1.0, map_point.y))
	player.teleport(stand, 0.0)


func _put_raft(map_point: Vector2, water: float) -> void:
	var at := Origin.to_world(Vector3(map_point.x, water + 0.3, map_point.y + 20.0))
	var move := Transform3D(Basis.IDENTITY, at - raft.global_position)
	spawner.teleport(move)
	raft.linear_velocity = Vector3.ZERO
	raft.angular_velocity = Vector3.ZERO
	terrain.make_solid_now()


func _process(_delta: float) -> bool:
	frame += 1
	if frame == 1:
		spawner = main.get_node("Spawner")
		grid = main.get_node("BuildGrid")
		player = main.get_node("Player")
		terrain = main.get_node("Terrain")
	if frame == 5:
		main.get_node("Menus").start_game()
		main.get_node("Weather").set_season("summer")
		Traffic.enabled = false
		var weather: Node = main.get_node("Weather")
		weather.wind_override = 0.0
		weather.gust = 0.0
		player.damage_enabled = false
	if frame == 8:
		_spawn_raft()
		stage_frame = frame
	if frame < 10:
		return false
	if mode == "drag":
		return _drag()
	return _lakes()


func _lakes() -> bool:
	var far: Node = terrain.far_land
	var since := frame - stage_frame
	match stage:
		0:
			var name: String = LAKES[lake_index]
			lane = far.water_lane(name)
			_check(not lane.is_empty(), "%s has a landing lane" % name)
			if lane.is_empty():
				return _next_lake()
			var a: Vector2 = lane[0]
			var b: Vector2 = lane[1]
			level = far.lake_level(a.x, a.y)
			print("LAKE: %s level %.1f lane %.0f m from (%.0f, %.0f) to (%.0f, %.0f)" % [name, level, a.distance_to(b), a.x, a.y, b.x, b.y])
			var wet := 0
			for share in [0.0, 0.25, 0.5, 0.75, 1.0]:
				var p: Vector2 = a.lerp(b, share)
				if is_equal_approx(far.lake_level(p.x, p.y), level):
					wet += 1
			_check(wet == 5, "%s: water all along the lane (%d of 5)" % [name, wet])
			# Dry land: well beyond the lake's box on each side.
			var box: Rect2 = (far.lakes[far.lakes.map(func(l: Array) -> String: return str(l[0])).find(name)] as Array)[3]
			var dry := 0
			for p in [box.position - Vector2(200, 200), box.end + Vector2(200, 200),
					Vector2(box.position.x - 200, box.get_center().y), Vector2(box.end.x + 200, box.get_center().y)]:
				if is_nan(far.lake_level(p.x, p.y)):
					dry += 1
			_check(dry == 4, "%s: no water on the land around it (%d of 4 dry)" % [name, dry])
			# The lake bed is under the water.
			var mid: Vector2 = a.lerp(b, 0.5)
			var bed: float = terrain.height_at(mid.x, mid.y)
			_check(bed < level - 1.0, "%s: the bed (%.1f) is under the water (%.1f)" % [name, bed, level])
			_go_to(mid, level)
			stage = 1
			stage_frame = frame
		1:
			if since == 120:
				var at: Vector3 = Origin.to_map(player.global_position)
				_check(bool(player.swimming), "%s: the character swims (at y %.2f, water %.1f)" % [LAKES[lake_index], at.y, level])
				_put_raft(lane[0].lerp(lane[1], 0.5), level)
				stage = 2
				stage_frame = frame
		2:
			if since == 600:
				var at: Vector3 = Origin.to_map(raft.global_position)
				var speed := Vector2(raft.linear_velocity.x, raft.linear_velocity.z).length()
				print("LAKE: %s raft at y %.2f (water %.1f), velocity %s spin %.2f" % [LAKES[lake_index], at.y, level, raft.linear_velocity.snapped(Vector3.ONE * 0.01), raft.angular_velocity.length()])
				_check(at.y > level - 1.0 and at.y < level + 1.0, "%s: the raft floats at the water's level" % LAKES[lake_index])
				_check(speed < 0.3, "%s: the raft doesn't drift (%.2f m/s)" % [LAKES[lake_index], speed])
				return _next_lake()
	return false


func _next_lake() -> bool:
	lake_index += 1
	stage = 0
	stage_frame = frame
	if lake_index >= LAKES.size():
		# And Flathead still floats as before.
		print("LAKE: %d failures" % failures)
		return true
	return false


## Flathead, off the hangar's shore: push the raft with a floatplane's thrust.
func _drag() -> bool:
	var since := frame - stage_frame
	match stage:
		0:
			# The middle of the lake, well clear of the shore.
			var spot := Vector2(-2000.0, -6000.0)
			for z in range(-20000, 20000, 1000):
				if terrain.is_lake(0.0, float(z)) and terrain.is_lake(300.0, float(z)) and terrain.is_lake(-300.0, float(z)) and terrain.is_lake(0.0, float(z) - 1500.0):
					spot = Vector2(0.0, float(z))
					break
			level = MapInfo.LAKE_Y
			_go_to(spot + Vector2(30, 0), level)
			_put_raft(spot, level)
			stage = 1
			stage_frame = frame
		1:
			if since == 240:
				raft.constant_force = Vector3.FORWARD * PUSH
				print("LAKE: pushing %.0f N" % PUSH)
				stage = 2
				stage_frame = frame
		2:
			if since % 60 == 0:
				var v := raft.linear_velocity
				print("LAKE: t %2d s speed %.2f m/s, y %.2f" % [since / 60, Vector2(v.x, v.z).length(), Origin.to_map(raft.global_position).y])
			if since == 60 * 20 and OS.get_environment("LAKE_DEBUG") != "":
				var data: Array = spawner._floats[raft]
				for i in (data[0] as PackedVector3Array).size():
					print("FLOAT ", data[0][i], " vol ", data[1][i], " open ", data[3][i])
				print("ROT ", raft.global_basis.get_euler(), " v ", raft.linear_velocity, " w ", raft.angular_velocity)
			if since >= 60 * 30:
				print("LAKE: %d failures" % failures)
				return true
	return false
