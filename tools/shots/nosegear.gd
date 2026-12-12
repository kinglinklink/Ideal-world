extends RefCounted
## Close pictures of a plane's nose gear, down on the pad and then up in
## flight, from the side and from below:
##     NG_FILE=/tmp/f35.json NG_TAG=f35 xvfb-run -a -s "-screen 0 1600x900x24" godot --path . \
##         --rendering-driver opengl3 -s tools/shot.gd -- nosegear
## The file needs its <file>.names.json beside it (the generators write one),
## for the nose_hinge part. NG_BACK: how far the camera stands, m (default 16);
## NG_DROP: how far below the hinge the camera aims, m (default 2.5).
## Pictures go to /tmp/shots/<tag>_gear_down_side.png and so on.

const SaveManager = preload("res://scripts/save_manager.gd")
const BuildGrid = preload("res://scripts/build_grid.gd")

var stage := "load"
var wait_until := 0
var hinge := 0
var tag := "plane"
var shots: Array = []
var file := ""
var body: RigidBody3D = null


func _hud(main: Node, on: bool) -> void:
	for child in main.get_children():
		if child is CanvasLayer:
			(child as CanvasLayer).visible = on


func _find_hinge(grid: Node) -> int:
	var names: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(file + ".names.json"))
	if not names.has("nose_hinge"):
		return 0
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(file))
	var parts: Array = data["parts"]
	var width := int(data.get("pad_width_blocks", BuildGrid.OLD_WIDTH))
	var shift := (BuildGrid.SIZE.x - width) / 2 * 200 if width < BuildGrid.SIZE.x else 0
	var entry: Dictionary = parts[int(names["nose_hinge"])]
	var p: Array = entry["pos"]
	var pos := Vector3i(roundi(float(p[0]) * 200.0) + shift, roundi(float(p[1]) * 200.0), roundi(float(p[2]) * 200.0))
	for uid in grid.all_uids():
		var record: Dictionary = grid.get_part(uid)
		if record["type"] == entry["type"] and record["pos"] == pos:
			return uid
	return 0


func _aim(main: Node, spawner: Node, offset: Vector3) -> bool:
	var place: Array = spawner.part_place(hinge)
	if place.is_empty():
		return false
	var at: Vector3 = place[0]
	var basis: Basis = (place[1] as RigidBody3D).global_transform.basis
	var camera: Camera3D = main.get_node_or_null("ShotCamera")
	if camera == null:
		camera = Camera3D.new()
		camera.name = "ShotCamera"
		camera.fov = 50.0
		camera.far = 4000.0
		main.add_child(camera)
	var drop := float(OS.get_environment("NG_DROP")) if OS.get_environment("NG_DROP") != "" else 2.5
	var look_at := at - basis.y * drop
	var eye := look_at + basis * offset
	camera.global_position = eye
	camera.look_at(look_at, basis.y if absf(offset.normalized().dot(Vector3.UP)) < 0.9 else basis.z)
	camera.make_current()
	return true


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	var grid: Node3D = main.get_node("BuildGrid")
	var spawner: Node = main.get_node("Spawner")
	var back := float(OS.get_environment("NG_BACK")) if OS.get_environment("NG_BACK") != "" else 16.0
	if frame == 5:
		main.get_node("Menus").start_game()
		main.get_node("Weather").set_mode("clear")
		main.get_node("Daylight").set_mode("cycle")
		main.get_node("Daylight").set_time(0.14)
		main.get_node("Player").damage_enabled = false
		tag = OS.get_environment("NG_TAG") if OS.get_environment("NG_TAG") != "" else "plane"
		file = OS.get_environment("NG_FILE")
		return false
	if frame == 7:
		DirAccess.copy_absolute(file, SaveManager.path_for("_ng_shot"))
		print("SHOT: loaded ", SaveManager.load_build(grid, "_ng_shot"))
		DirAccess.remove_absolute(SaveManager.path_for("_ng_shot"))
		hinge = _find_hinge(grid)
		print("SHOT: nose hinge uid ", hinge)
		main.get_node("BuildController").toggle_spawn()
		body = spawner.heaviest_body()
		# Out of the way of the pictures.
		main.get_node("Player").global_position += Vector3(0, 0, 400)
		wait_until = Engine.get_physics_frames() + 240 * 4
		stage = "settle"
		return false
	if frame < 8 or hinge == 0:
		return frame > 8
	_hud(main, false)
	var weather: Node = main.get_node("Weather")
	weather.wind_override = 0.0
	weather.gust = 0.0
	var now := Engine.get_physics_frames()
	match stage:
		"settle":
			if now >= wait_until:
				shots = [["gear_down_side", Vector3(back, 0.6, 0.0)],
					["gear_down_low", Vector3(back * 0.6, 0.2, back * 0.6)]]
				stage = "down"
		"down", "up":
			if shots.is_empty():
				if stage == "up":
					return true
				# Up into the air, flying fast, well above the gear height:
				# the gear folds away by itself.
				var pivot: Vector3 = body.global_position
				spawner.teleport(Transform3D(Basis(), Vector3(0, 400, 0)))
				var fwd: Vector3 = body.global_transform.basis.z
				fwd.y = 0.0
				for b in spawner.all_bodies():
					(b as RigidBody3D).linear_velocity = fwd.normalized() * 130.0
					(b as RigidBody3D).angular_velocity = Vector3.ZERO
				wait_until = now + 240 * 6
				stage = "flying"
				return false
			var shot: Array = shots[0]
			if _aim(main, spawner, shot[1]):
				if int(shot.size()) < 3:
					shot.append(frame + 3)
				elif frame >= int(shot[2]):
					tree.snap("%s_%s" % [tag, shot[0]])
					shots.pop_front()
		"flying":
			_aim(main, spawner, Vector3(back, 0.6, 0.0))
			if now >= wait_until:
				shots = [["gear_up_side", Vector3(back, 0.6, 0.0)],
					["gear_up_below", Vector3(back * 0.35, -back, back * 0.2)]]
				stage = "up"
	return false
