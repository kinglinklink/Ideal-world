extends SceneTree
## Engine checks at racing-jet speed (1000 m/s, about 4.2 m per physics step
## at 240 steps a second):
##     godot --headless --path . -s tools/speed_check.gd -- <build.json> [rail|dive|wall] [speed] [height]
## rail: the build is carried level at `speed` (default 1000 m/s), `height`
## metres (default 60) over the ground, straight across the map for 40 s, its
## speed and turning set every step. Each step it checks the solid ground
## square under it and the one half a second ahead, and how many squares wait
## to be built.
## dive: from `height` (default 150 m) it is aimed 20 degrees down at `speed`
## and let go; it reports whether it hit the ground or went through it.
## wall: carried level at `speed` straight at the map's edge wall.

const SaveManager = preload("res://scripts/save_manager.gd")
const Origin = preload("res://scripts/origin.gd")
const MapInfo = preload("res://scripts/map_info.gd")

var main: Node
var spawner: Node
var grid: Node
var terrain: Node
var frame := 0
var file := ""
var mode := "rail"
var speed := 1000.0
var height := 60.0
var main_body: RigidBody3D
var heading := Vector3.FORWARD
var ticks := 0
var missing_under := 0
var missing_ahead := 0
var most_pending := 0
var lowest := INF
var went_under := false
var hit_at := -1.0
var start_parts := 0
var ended := false
var step_ms_total := 0.0
var wall_x := INF
var beyond := false


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	file = args[0]
	if args.size() > 1:
		mode = args[1]
	if args.size() > 2:
		speed = float(args[2])
	if args.size() > 3:
		height = float(args[3])
	elif mode == "dive":
		height = 150.0
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _process(_delta: float) -> bool:
	frame += 1
	if frame == 1:
		spawner = main.get_node("Spawner")
		grid = main.get_node("BuildGrid")
		terrain = main.get_node("Terrain")
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame == 8:
		var save_name := "_speed_check"
		DirAccess.copy_absolute(file, SaveManager.path_for(save_name))
		print("CHECK: loaded ", SaveManager.load_build(grid, save_name))
		DirAccess.remove_absolute(SaveManager.path_for(save_name))
		main.get_node("BuildController").toggle_spawn()
		main_body = spawner.heaviest_body()
		start_parts = spawner._records.size()
		print("CHECK: seated ", main.get_node("BuildController").sit_in(spawner))
		main.get_node("Player").damage_enabled = false
	if frame == 12:
		_place()
	return ended


func _place() -> void:
	var at := Origin.to_map(main_body.global_position)
	var low := Vector2(MapInfo.EDGE.x, MapInfo.EDGE.y)
	var high := Vector2(MapInfo.EDGE.z, MapInfo.EDGE.w)
	var start := Vector2(at.x, at.z)
	var aim := Vector2(high.x - 3000.0, high.y - 3000.0) - start
	if mode == "wall":
		# Straight east at the wall, 6 km short of it.
		start = Vector2(high.x - 400.0, at.z)
		aim = Vector2(1.0, 0.0)
		wall_x = high.x
	heading = Vector3(aim.x, 0.0, aim.y).normalized()
	var ground: float = terrain.height_at(start.x, start.y)
	if mode == "wall":
		# Clear of every hill on the way to the wall.
		var top := ground
		for k in 60:
			top = maxf(top, terrain.height_at(start.x + k * 45.0, start.y))
		ground = top
	var place := Vector3(start.x, ground + height, start.y)
	var shift: Vector3 = Origin.to_world(place) - main_body.global_position
	for body in spawner.all_bodies():
		var rb := body as RigidBody3D
		rb.global_position += shift
		rb.angular_velocity = Vector3.ZERO
	var direction := heading
	if mode == "dive":
		direction = (heading * cos(deg_to_rad(20.0)) - Vector3.UP * sin(deg_to_rad(20.0))).normalized()
	for body in spawner.all_bodies():
		(body as RigidBody3D).linear_velocity = direction * speed
	terrain.make_solid_now()
	print("CHECK: %s at %.0f m/s from map %s, %.0f m over the ground (%.0f), heading %s" % [mode, speed,
			str(place.snapped(Vector3.ONE)), height, ground, str(heading.snapped(Vector3.ONE * 0.01))])


func _physics_process(delta: float) -> bool:
	if frame < 13 or ended or not is_instance_valid(main_body):
		if frame >= 13 and not ended and not is_instance_valid(main_body):
			print("CHECK: main body gone")
			ended = true
		return ended
	ticks += 1
	var t := ticks * delta
	var at := Origin.to_map(main_body.global_position)
	var ground: float = terrain.height_at(at.x, at.z)
	var clearance := at.y - ground
	lowest = minf(lowest, clearance)
	if mode == "wall" and at.x > wall_x + 5.0 and not beyond:
		beyond = true
		print("CHECK: %.3fs past the wall: map x %.1f (wall %.1f) at %.0f m/s" % [t, at.x, wall_x, main_body.linear_velocity.length()])
	if mode == "wall" and hit_at < 0.0 and main_body.linear_velocity.length() < speed * 0.5:
		hit_at = t
		print("CHECK: %.3fs hit the wall: speed %.0f m/s, map x %.1f (wall %.1f), %d of %d parts left" % [t,
				main_body.linear_velocity.length(), at.x, wall_x, spawner._records.size(), start_parts])
	if mode == "wall" and at.x < wall_x - 30.0 and hit_at < 0.0:
		for body in spawner.all_bodies():
			(body as RigidBody3D).linear_velocity = heading * speed
			(body as RigidBody3D).angular_velocity = Vector3.ZERO
	if mode == "rail":
		# On rails: level, along the heading, the ground `height` below.
		for body in spawner.all_bodies():
			var rb := body as RigidBody3D
			rb.linear_velocity = heading * speed
			rb.angular_velocity = Vector3.ZERO
		if true:
			var lift := (ground + height) - at.y
			for body in spawner.all_bodies():
				(body as RigidBody3D).global_position.y += clampf(lift, -2.0, 2.0)
	var square := Vector2i(floori(at.x / MapInfo.TILE), floori(at.z / MapInfo.TILE))
	var ahead_at := at + main_body.linear_velocity * 0.5
	var ahead := Vector2i(floori(ahead_at.x / MapInfo.TILE), floori(ahead_at.z / MapInfo.TILE))
	if not terrain._tiles.has(square):
		missing_under += 1
	if not terrain._tiles.has(ahead):
		missing_ahead += 1
	most_pending = maxi(most_pending, terrain._pending.size())
	if mode == "dive":
		if clearance < -3.0 and not went_under:
			went_under = true
			print("CHECK: %.3fs the main body is %.1f m under the ground at %.0f m/s" % [t, -clearance,
					main_body.linear_velocity.length()])
		if hit_at < 0.0 and main_body.linear_velocity.length() < speed * 0.8:
			hit_at = t
			print("CHECK: %.3fs hit: speed %.0f m/s, %.1f m over the ground, %d of %d parts left" % [t,
					main_body.linear_velocity.length(), clearance, spawner._records.size(), start_parts])
	if ticks % 240 == 0 or (mode == "dive" and ticks % 24 == 0 and t < 3.0):
		print("CHECK: %5.2fs map %s over ground %.1f v %.0f | squares built %d, waiting %d | under missing %d ahead missing %d" % [
				t, str(at.snapped(Vector3.ONE)), clearance, main_body.linear_velocity.length(), terrain._tiles.size(),
				terrain._pending.size(), missing_under, missing_ahead])
	var limit := 40.0 if mode == "rail" else 8.0
	if t >= limit:
		print("CHECK: done %s | steps %d | ground square missing under the build %d steps, half a second ahead %d steps | most waiting %d | lowest over ground %.1f m | went under %s | parts %d of %d" % [
				mode, ticks, missing_under, missing_ahead, most_pending, lowest, str(went_under),
				spawner._records.size(), start_parts])
		ended = true
	return ended
