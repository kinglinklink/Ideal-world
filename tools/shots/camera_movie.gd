extends RefCounted
## Build 66 (overhaul package 5): 10 s of moving footage, to check the
## camera's effects (motion blur, haze, grade, shake) on the move, not just
## on a still. SHOT_CLIP picks it:
##   jet:  the F-35 low over the lake at 180 m/s, from a chase camera.
##   wolf: the Wolf trotting off across the meadow, from beside and behind.
## Record with Godot's movie maker at a fixed 30 frames a second, so the
## footage plays at real speed however slow the computer draws it:
##     SHOT_CLIP=jet xvfb-run -a -s "-screen 0 1280x720x24" godot --path . --rendering-driver vulkan \
##         --resolution 1280x720 --fixed-fps 30 --write-movie /tmp/jet.avi -s tools/shot.gd -- camera_movie
## Everything before the 10 s (the game starting, the spawn and WARM_UP
## frames to settle) is printed as SHOT: clip starts ... trim N frames, for
## ffmpeg to cut (-ss). SHOT_PRESET sets the preset (default ultra). Runs on any build.

const Origin = preload("res://scripts/origin.gd")
const MapInfo = preload("res://scripts/map_info.gd")
const SaveManager = preload("res://scripts/save_manager.gd")
const Gamepad = preload("res://scripts/gamepad.gd")
const Traffic = preload("res://scripts/traffic.gd")
const Settings = preload("res://scripts/settings.gd")

const WARM_UP := 60       # frames (2 s) from the spawn to the start of the 10 s
const LENGTH := 300       # frames (10 s)
const RT := "RT / R2 trigger"
const LT := "LT / L2 trigger"
const PY := "Left stick Y (up +)"
const PX := "Left stick X (right +)"

var clip := "jet"
var camera: Camera3D = null
var spawner: Node = null
var body: RigidBody3D = null
var height := 120.0
var start_at := -1
var trim := 0.0


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	if frame == 3:
		clip = OS.get_environment("SHOT_CLIP") if OS.get_environment("SHOT_CLIP") != "" else "jet"
		main.get_node("Menus").start_game()
	# The game is paused until it has picked its save slot, and picking one
	# sends the character back to the hangar: start only after that.
	if start_at < 0:
		if frame < 10 or tree.paused:
			return false
		start_at = frame + 20
	if frame < start_at:
		return false
	var f := frame - start_at   # frames since the clip's set-up began
	if f == 0:
		main.get_node("Weather").set_mode("clear")
		main.get_node("Weather").year_fraction = 0.3
		main.get_node("Weather").wind_override = 0.0
		main.get_node("Player").damage_enabled = false
		Traffic.enabled = false
		var panel: Node = main.get_node("Menus").settings_panel
		var preset := OS.get_environment("SHOT_PRESET") if OS.get_environment("SHOT_PRESET") != "" else "ultra"
		Settings.use_preset(panel.values, preset)
		panel.values["sky"] = "cycle"
		panel.values["frame_mode"] = "unlimited"
		panel.values["auto_quality"] = false
		panel.values["structural_failure"] = false   # a clip of the look, not of the airframe
		panel.call("_commit")
		var daylight: Node = main.get_node("Daylight")
		daylight.mode = "cycle"
		daylight.set_time(0.32)
		daylight.mode = "day"
		var file := "res://saves/J-27.json" if clip == "jet" else "res://saves/Wolf.json"
		DirAccess.copy_absolute(ProjectSettings.globalize_path(file), SaveManager.path_for("_movie_shot"))
		print("SHOT: loaded ", SaveManager.load_build(main.get_node("BuildGrid"), "_movie_shot"))
		DirAccess.remove_absolute(SaveManager.path_for("_movie_shot"))
		main.get_node("BuildController").toggle_spawn()
		spawner = main.get_node("Spawner")
		body = spawner.heaviest_body()
		print("SHOT: clip starts at frame %d; trim %d frames (%.1f s)" % [frame, start_at + WARM_UP, (start_at + WARM_UP) / 30.0])
	if f == 1 and clip == "jet":
		# Level over the lake, on a way clear of hills and towers.
		var start := Vector3(-600.0, MapInfo.LAKE_Y + height, -1200.0)
		var dir := _clear_way(main, start)
		var basis := Basis(Vector3.UP.cross(dir).normalized(), Vector3.UP, dir)
		var now := Transform3D(body.global_transform.basis, body.global_position)
		spawner.teleport(Transform3D(basis, Origin.to_world(start)) * now.affine_inverse())
		for item in spawner.all_bodies():
			(item as RigidBody3D).linear_velocity = dir * 180.0
			(item as RigidBody3D).angular_velocity = Vector3.ZERO
	if f == 2:
		# Seated after the move, so the jump isn't felt as a crash.
		main.get_node("BuildController").sit_in(spawner)
	if f == 3:
		camera = Camera3D.new()
		camera.name = "MovieCamera"
		camera.far = 60000.0
		camera.fov = 65.0
		main.add_child(camera)
		camera.make_current()
	if f < 3:
		return false
	for layer in main.find_children("*", "CanvasLayer", true, false):
		var canvas := layer as CanvasLayer
		canvas.visible = canvas.name == "SunGlare"
	if body == null or not is_instance_valid(body):
		body = spawner.heaviest_body() if spawner != null else null
		if body == null:
			return f > WARM_UP + LENGTH
	if clip == "jet":
		_fly()
		var b := body.global_transform.basis.orthonormalized()
		var dir := b.z.normalized()
		var side := Vector3.UP.cross(dir).normalized()
		camera.make_current()
		camera.look_at_from_position(body.global_position - dir * 28.0 + side * 9.0 + Vector3.UP * 5.0,
				body.global_position + dir * 20.0, Vector3.UP)
	else:
		Gamepad.fake = {PY: 1.0} if f > 30 else {}
		var b := body.global_transform.basis.orthonormalized()
		var right := b.x.cross(Vector3.UP).normalized()
		var nose := Vector3.UP.cross(right).normalized()
		camera.make_current()
		camera.look_at_from_position(body.global_position - nose * 11.0 + right * 7.0 + Vector3.UP * 3.5,
				body.global_position + nose * 4.0, Vector3.UP)
	if OS.get_environment("SHOT_DEBUG") != "" and f % 30 == 0:
		var thrust := 0.0
		for uid in spawner.live_parts():
			thrust += float((spawner.outputs_of(uid) as Dictionary).get("thrust", 0.0))
		print("SHOT: f%d at %s v %.0f thrust %.0f seated %s fake %s" % [f, str(Origin.to_map(body.global_position).snapped(Vector3.ONE)),
				body.linear_velocity.length(), thrust, str(main.get_node("Player").get("seated")), str(Gamepad.fake)])
	if f >= WARM_UP + LENGTH:
		Gamepad.fake = {}
		return true
	return false


## A way over open water from `start` (map): the first of every 10 degrees
## with nothing higher than the lake for 5 km.
func _clear_way(main: Node, start: Vector3) -> Vector3:
	var terrain: Node = main.get_node("Terrain")
	for i in 36:
		var angle := deg_to_rad(180.0 + i * 10.0)
		var dir := Vector3(cos(angle), 0.0, sin(angle))
		var clear := true
		for step in range(1, 51):
			var at := start + dir * (step * 100.0)
			if float(terrain.height_at(at.x, at.z)) > MapInfo.LAKE_Y + 2.0:
				clear = false
				break
		if clear:
			# Nothing built in the way either (towers, bridges, the carrier).
			var space := (main as Node3D).get_world_3d().direct_space_state
			for side in [-12.0, 0.0, 12.0]:
				var across: Vector3 = Vector3(-dir.z, 0.0, dir.x) * float(side)
				var query := PhysicsRayQueryParameters3D.create(Origin.to_world(start + across),
						Origin.to_world(start + across + dir * 5000.0))
				if not space.intersect_ray(query).is_empty():
					clear = false
		if clear:
			print("SHOT: heading %.0f degrees" % (180.0 + i * 10.0))
			return dir
	return Vector3(-1.0, 0.0, 0.0)


## Holding 180 m/s, the height and the wings level (the F-35 test's
## pilot, tools/f35_test.gd).
func _fly() -> void:
	var b := body.global_transform.basis
	var fwd := body.linear_velocity.dot(b.z)
	var held := {RT: clampf((180.0 - fwd) * 0.08 + 0.45, 0.0, 1.0)}
	var roll := rad_to_deg(atan2(b.x.y, b.y.y))
	var pitch := rad_to_deg(asin(clampf(b.z.y, -1, 1)))
	var alt := Origin.to_map(body.global_position).y - MapInfo.LAKE_Y
	var v := maxf(body.linear_velocity.length(), 40.0)
	var want_climb := clampf((height - alt) * 0.1, -15.0, 15.0)
	var gamma := rad_to_deg(asin(clampf(want_climb / v, -0.5, 0.5)))
	var path := rad_to_deg(asin(clampf(body.linear_velocity.y / v, -1.0, 1.0)))
	var want_pitch := clampf(gamma + (pitch - path), -25.0, 25.0)
	var rate := rad_to_deg((b.inverse() * body.angular_velocity).x)
	# A slow trim on top, so a jet that sinks at this speed is held up.
	trim = clampf(trim + (height - alt) * 0.00015 - body.linear_velocity.y * 0.0004, -0.4, 0.4)
	var cmd := (want_pitch - pitch) * 0.03 - rate * 0.004 + trim
	if absf(roll) > 60.0:
		cmd = 0.0
	held[PY] = clampf(cmd, -0.6, 0.6)
	held[PX] = clampf(-roll * 0.015, -0.6, 0.6)
	Gamepad.fake = held
