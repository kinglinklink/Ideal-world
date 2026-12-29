extends SceneTree
## Tests for Build 66's camera (camera_fx.gd, motion_blur.gd, photo mode,
## overhaul package 5):
##     godot --headless --path . -s tools/camera_test.gd
## The presets switch each part as planned, an older settings file on a
## preset gets them and one changed by hand keeps its look; the game's grade
## stays close to no grade at all and black and white has no colour; the far
## blur in play only comes high up and starts kilometres out (never on the
## build you drive), and photo mode focuses on what is ahead; blasts shake
## the camera more the nearer they are, not at all far off or with the
## setting at 0; motion blur is on the camera only while you drive or fly,
## and off when paused or building; heat haze follows its setting; and the
## physics rate never changes. Prints CAMERA: FAIL lines and CAMERA: N failures.

const Settings = preload("res://scripts/settings.gd")
const CameraFx = preload("res://scripts/camera_fx.gd")
const Origin = preload("res://scripts/origin.gd")
const MapInfo = preload("res://scripts/map_info.gd")

var main: Node
var frame := 0
var failures := 0
var fx: Node
var panel: Node
var camera: Camera3D
var looked := Basis()


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _check(ok: bool, what: String) -> void:
	if ok:
		print("CAMERA: ok   %s" % what)
	else:
		failures += 1
		print("CAMERA: FAIL %s" % what)


func _change(key: String, value: Variant) -> void:
	panel.values[key] = value
	panel.call("_commit")


func _presets() -> void:
	var low: Dictionary = Settings.PRESETS["low"]
	_check(not bool(low["grading"]) and not bool(low["heat_haze"]) and not bool(low["sun_glare"]) and not bool(low["dof"])
			and not bool(low["motion_blur"]), "Low: none of the camera's effects")
	_check(bool(Settings.PRESETS["medium"]["grading"]) and bool(Settings.PRESETS["medium"]["sun_glare"])
			and not bool(Settings.PRESETS["medium"]["heat_haze"]), "Medium: grade and glare, no haze")
	_check(bool(Settings.PRESETS["high"]["heat_haze"]) and bool(Settings.PRESETS["high"]["dof"])
			and not bool(Settings.PRESETS["high"]["motion_blur"]), "High: haze and far blur, no motion blur")
	_check(bool(Settings.PRESETS["ultra"]["motion_blur"]), "Ultra: motion blur")
	_check(not Settings.PRESETS["ultra"].has("camera_shake"), "camera shake is your own, not a preset's")
	# An older file still on High gets the new parts; one changed by hand
	# keeps the old look; one with no camera_shake reads 50%.
	var old := Settings.DEFAULTS.duplicate()
	Settings.use_preset(old, "high")
	for step in Settings.BEFORE:
		if int(step) > 5:
			for key in Settings.BEFORE[step]:
				old[key] = Settings.BEFORE[step][key][2]
	Settings.upgrade(old, 5, Settings.DEFAULTS.keys())
	_check(bool(old["grading"]) and bool(old["heat_haze"]) and bool(old["dof"]), "a Build 65 file on High gets the camera's new parts")
	var hand := Settings.DEFAULTS.duplicate()
	Settings.use_preset(hand, "ultra")
	for step in Settings.BEFORE:
		if int(step) > 5:
			for key in Settings.BEFORE[step]:
				hand[key] = Settings.BEFORE[step][key][3]
	hand["render_scale"] = 80
	Settings.upgrade(hand, 5, Settings.DEFAULTS.keys())
	_check(not bool(hand["motion_blur"]) and not bool(hand["grading"]), "a Build 65 file changed by hand keeps its look")
	_check(int(Settings.DEFAULTS["camera_shake"]) == 50, "camera shake starts at 50%")


func _grades() -> void:
	var worst := 0.0
	for r in 5:
		for g in 5:
			for b in 5:
				var c := Color(r / 4.0, g / 4.0, b / 4.0)
				var out := CameraFx.grade(c, "neutral")
				worst = maxf(worst, maxf(absf(out.r - c.r), maxf(absf(out.g - c.g), absf(out.b - c.b))))
	_check(worst < 0.07, "the game's grade moves no colour far (most %.3f)" % worst)
	var mono := CameraFx.grade(Color(0.9, 0.2, 0.1), "mono")
	_check(is_equal_approx(mono.r, mono.g) and is_equal_approx(mono.g, mono.b), "black and white has no colour")
	var warm := CameraFx.grade(Color(0.5, 0.5, 0.5), "warm")
	_check(warm.r > warm.b, "warm is warmer")
	var table := CameraFx.lut("film")
	_check(table != null and table.get_width() == CameraFx.LUT_SIZE and table.get_depth() == CameraFx.LUT_SIZE, "a lookup table per look")


func _process(_delta: float) -> bool:
	frame += 1
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame == 20:
		panel = main.get_node("Menus").settings_panel
		fx = main.get_node("CameraFx")
		camera = root.get_viewport().get_camera_3d()
		_presets()
		_grades()
		Settings.use_preset(panel.values, "low")
		panel.values["frame_mode"] = "unlimited"
		panel.call("_commit")
		var environment: Environment = main.get_node("Daylight").get("environment")
		_check(environment.adjustment_color_correction == null and not environment.adjustment_enabled,
				"Low: no grade and no adjustments, as before")
		Settings.use_preset(panel.values, "ultra")
		panel.call("_commit")
		_check(environment.adjustment_color_correction != null and environment.adjustment_enabled, "Ultra: the game's grade is on")
		_check(CameraFx.haze_on(), "Ultra: heat haze on")
		# Far blur in play: none at the pad, some 600 m up looking across,
		# none looking straight down.
		camera.global_position = Origin.to_world(Vector3(0.0, main.get_node("Terrain").height_at(0.0, 0.0) + 2.0, 0.0))
		fx.call("_run_dof", camera)
		_check(float(fx.get("dof_far")) == 0.0, "no far blur standing at the pad")
	if frame == 22:
		var ground: Node = main.get_node("Terrain")
		var high := Origin.to_world(Vector3(-2000.0, ground.height_at(-2000.0, -1500.0) + 600.0, -1500.0))
		camera.global_transform = Transform3D(Basis.looking_at(Vector3(-1.0, -0.1, -0.3).normalized(), Vector3.UP), high)
		fx.call("_run_dof", camera)
		_check(float(fx.get("dof_far")) >= CameraFx.DOF_NEAREST, "600 m up looking across: a far blur from %.0f m" % float(fx.get("dof_far")))
		camera.global_transform = Transform3D(Basis.looking_at(Vector3(0.0, -1.0, 0.01).normalized(), Vector3.FORWARD), high)
		fx.call("_run_dof", camera)
		_check(float(fx.get("dof_far")) == 0.0, "looking straight down: no blur")
		# Photo mode: focus on the ground ahead.
		camera.global_transform = Transform3D(Basis.looking_at(Vector3(0.0, -1.0, -1.0).normalized(), Vector3.UP),
				Origin.to_world(Vector3(-80.0, ground.height_at(-80.0, -80.0) + 30.0, -80.0)))
		fx.set("photo_focus", true)
		fx.call("_run_dof", camera)
		var focus := float(fx.get("focus_distance"))
		_check(focus > 30.0 and focus < 60.0, "photo mode focuses on the ground ahead (%.1f m, about 42)" % focus)
		fx.set("photo_focus", false)
		fx.call("set_look", "mono")
		_check(main.get_node("Daylight").get("environment").adjustment_color_correction == CameraFx.lut("mono"), "a photo look changes the grade")
		fx.call("set_look", "neutral")
		# Shake: near blasts shake, far ones don't; the setting scales it.
		CameraFx.trauma = 0.0
		CameraFx.blast(camera.global_position + Vector3(8.0, 0.0, 0.0), 4.0)
		var near := CameraFx.trauma
		CameraFx.trauma = 0.0
		CameraFx.blast(camera.global_position + Vector3(2000.0, 0.0, 0.0), 4.0)
		_check(near > 0.3 and CameraFx.trauma == 0.0, "a blast 8 m off shakes (%.2f), one 2 km off doesn't" % near)
		CameraFx.trauma = 0.6
		var kick := CameraFx.shake_now(0.016)
		_check(kick.length() > 0.0, "shaking turns the camera")
		_change("camera_shake", 0)
		CameraFx.trauma = 0.6
		_check(CameraFx.shake_now(0.016) == Vector3.ZERO, "camera shake at 0%: none")
		_change("camera_shake", 50)
		CameraFx.trauma = 0.0
		# Motion blur: only once spawned, never paused.
		fx.call("_set_blur")
		var player_camera := root.get_viewport().get_camera_3d()
		var effects: Array = player_camera.compositor.compositor_effects if player_camera.compositor != null else []
		var blur_on := effects.any(func(e: Variant) -> bool: return (e as CompositorEffect).enabled)
		_check(not blur_on, "building: no motion blur")
		main.get_node("BuildController").set("spawned", true)
		fx.call("_set_blur")
		effects = player_camera.compositor.compositor_effects if player_camera.compositor != null else []
		_check(effects.size() == 1 and (effects[0] as CompositorEffect).enabled, "driving on Ultra: motion blur on the camera")
		paused = true
		fx.call("_set_blur")
		_check(not (effects[0] as CompositorEffect).enabled, "paused: no motion blur")
		paused = false
		main.get_node("BuildController").set("spawned", false)
		# Heat haze off hides every haze.
		var haze := CameraFx.make_haze()
		main.add_child(haze)
		haze.visible = true
		_change("heat_haze", false)
		_check(not haze.visible and not CameraFx.haze_on(), "heat haze off: none shows")
		_check(Engine.physics_ticks_per_second == int(ProjectSettings.get_setting("physics/common/physics_ticks_per_second")), "physics still the project's physics rate")
		# Shaking turns only the picture, never the camera node that aiming
		# and walking read (player.gd _draw_kick).
		CameraFx.trauma = 1.0
	if frame == 23:
		looked = main.get_node("Player").call("get_camera_basis")
	if frame == 27:
		var player: Node = main.get_node("Player")
		_check((player.get("_kick") as Vector3) != Vector3.ZERO, "a shake is under way")
		var now: Basis = player.call("get_camera_basis")
		_check(now.z.angle_to(looked.z) < 0.0001 and now.x.angle_to(looked.x) < 0.0001,
				"shaking leaves the camera node, so aiming and heading, where it was")
		CameraFx.trauma = 0.0
		Settings.use_preset(panel.values, "high")
		panel.call("_commit")
		print("CAMERA: %d failures" % failures)
		return true
	return false
