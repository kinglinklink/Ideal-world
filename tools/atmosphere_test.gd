extends SceneTree
## Tests for Build 57's atmosphere (daylight.gd, sky.gdshader, the Atmosphere
## setting in settings.gd, settings_panel.gd and auto_quality.gd):
##     godot --headless --path . -s tools/atmosphere_test.gd
## The setting changes the haze at once with the game running, is saved and
## loads back the same, and the presets pick it (Low on the Low preset, never
## High on its own). Auto mode drops High to Medium as one step and never
## saves it. The haze is a depth haze, complete farther away from high up
## than from the ground, always by the edge of the world, and much nearer in
## fog and rain. The physics rate never changes. Prints ATMOSPHERE: FAIL
## lines and ATMOSPHERE: N failures.

const Settings = preload("res://scripts/settings.gd")
const AutoQuality = preload("res://scripts/auto_quality.gd")
const Weather = preload("res://scripts/weather.gd")
const Origin = preload("res://scripts/origin.gd")
const MapInfo = preload("res://scripts/map_info.gd")

var main: Node
var frame := 0
var failures := 0
var panel: Node
var daylight: Node
var camera: Camera3D
var saved_before: PackedByteArray
var ground_reach := 0.0


func _initialize() -> void:
	if FileAccess.file_exists(Settings.PATH):
		saved_before = FileAccess.get_file_as_bytes(Settings.PATH)
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _check(ok: bool, what: String) -> void:
	if ok:
		print("ATMOSPHERE: ok   %s" % what)
	else:
		failures += 1
		print("ATMOSPHERE: FAIL %s" % what)


func _change(key: String, value: Variant) -> void:
	panel.values[key] = value
	panel.call("_commit")


func _place(x: float, height: float, z: float) -> void:
	camera.global_position = Origin.to_world(Vector3(x, MapInfo.LAKE_Y + height, z))
	daylight.call("_apply_haze")


func _process(_delta: float) -> bool:
	frame += 1
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame == 20:
		panel = main.get_node("Menus").settings_panel
		daylight = main.get_node("Hud").daylight
		panel.values["auto_quality"] = false
		panel.call("_commit")
		camera = Camera3D.new()
		camera.far = 60000.0   # as the player's camera
		main.add_child(camera)
		camera.make_current()
		var weather: Node = Weather.instance
		if weather != null:
			weather.set_mode("clear")
	if frame == 24:
		_setting()
		_presets()
		_auto_step()
	if frame == 26:
		_reach_clear()
		var weather: Node = Weather.instance
		if weather != null:
			weather.set_mode("fog")
			weather.haze = 1.0
			weather.precipitation = 0.0
	if frame == 28:
		_place(0.0, 30.0, 0.0)
		var fog_reach: float = daylight.haze_reach()
		_check(fog_reach < ground_reach / 20.0,
				"in fog the haze is complete within %.0f m (clear: %.0f m)" % [fog_reach, ground_reach])
		_check(daylight.environment.fog_depth_curve < 1.0, "in fog it starts close by (curve %.2f)" % daylight.environment.fog_depth_curve)
		var weather: Node = Weather.instance
		weather.haze = 0.0
		weather.precipitation = 1.0
		daylight.call("_apply_haze")
		var rain_reach: float = daylight.haze_reach()
		_check(rain_reach < ground_reach * 0.5 and rain_reach > fog_reach,
				"in rain it is nearer than clear air, farther than fog (%.0f m)" % rain_reach)
		weather.set_mode("clear")
		weather.precipitation = 0.0
		_check(Engine.physics_ticks_per_second == int(ProjectSettings.get_setting("physics/common/physics_ticks_per_second")), "physics still the project's physics rate")
		_finish()
		return true
	return false


func _setting() -> void:
	var environment: Environment = daylight.environment
	_check(environment.fog_enabled and environment.fog_mode == Environment.FOG_MODE_DEPTH,
			"the haze is a depth haze (fog mode %d)" % environment.fog_mode)
	var sky: ShaderMaterial = daylight.get("_sky_material")
	_change("atmosphere", "low")
	_check(daylight.atmosphere == "low" and not environment.volumetric_fog_enabled
			and is_zero_approx(float(sky.get_shader_parameter("detail"))),
			"Low: haze only, no sky scattering, no volumetric haze")
	_change("atmosphere", "medium")
	_check(daylight.atmosphere == "medium" and not environment.volumetric_fog_enabled
			and is_equal_approx(float(sky.get_shader_parameter("detail")), 1.0),
			"Medium: sky scattering on, no volumetric haze")
	_change("atmosphere", "high")
	var volume: FogVolume = daylight.get("_volume")
	_check(environment.volumetric_fog_enabled and volume != null and volume.visible,
			"High: volumetric haze on, with its ground-haze box")
	var loaded := Settings.load_settings()
	_check(str(loaded["atmosphere"]) == "high", "the setting is saved and loads back (%s)" % loaded["atmosphere"])
	_change("atmosphere", "medium")
	_check(not environment.volumetric_fog_enabled and not volume.visible, "back to Medium: the volumetric haze goes")
	_check(str(Settings.load_settings()["atmosphere"]) == "medium", "Medium saved")


func _presets() -> void:
	var want := {"low": "low", "medium": "medium", "high": "medium", "ultra": "high"}   # Ultra since Build 59
	for preset in want:
		var values := Settings.DEFAULTS.duplicate()
		Settings.use_preset(values, preset)
		_check(str(values["atmosphere"]) == want[preset], "preset %s picks atmosphere %s" % [preset, values["atmosphere"]])
	var values := Settings.DEFAULTS.duplicate()
	Settings.use_preset(values, "high")
	values["atmosphere"] = "high"
	_check(Settings.preset_of(values) == "custom", "High atmosphere on top of a preset reads as Custom")


func _auto_step() -> void:
	var names: Array = []
	for step in AutoQuality.STEPS:
		names.append(str(step.get("name", "")))
	var index := names.find("no volumetric haze")
	_check(index >= 0 and str(AutoQuality.STEPS[index]["atmosphere"]) == "medium",
			"auto mode has a step that drops High to Medium (step %d)" % index)
	Settings.use_preset(panel.values, "high")
	panel.values["atmosphere"] = "high"
	panel.values["frame_mode"] = "unlimited"
	_change("auto_quality", true)
	_change("target_fps", 60)
	var auto: Node = main.get_node("AutoQuality")
	for i in 2 * (index + 1):
		auto.judge(30.0, 33.0)
	_check(AutoQuality.level >= index + 1 and str(Settings.in_effect["atmosphere"]) == "medium"
			and not daylight.environment.volumetric_fog_enabled,
			"slow: auto mode turns the volumetric haze off (level %d)" % AutoQuality.level)
	_check(str(panel.values["atmosphere"]) == "high" and str(Settings.load_settings()["atmosphere"]) == "high",
			"your own choice stays High, in the window and saved")
	_change("auto_quality", false)
	_change("atmosphere", "medium")


func _reach_clear() -> void:
	# From the middle of the map, where the edge is farthest.
	var edge := MapInfo.EDGE
	var mid_x := (edge.x + edge.z) * 0.5
	var mid_z := (edge.y + edge.w) * 0.5
	_place(mid_x, 30.0, mid_z)
	ground_reach = daylight.haze_reach()
	var curve_ground: float = daylight.environment.fog_depth_curve
	_place(mid_x, 12000.0, mid_z)
	var high_reach: float = daylight.haze_reach()
	var curve_high: float = daylight.environment.fog_depth_curve
	_check(ground_reach > 50000.0, "clear air from the ground: haze complete at %.0f km" % (ground_reach / 1000.0))
	_check(high_reach >= ground_reach,
			"12 km up the haze reaches as far (%.0f km) as from the ground (%.0f km)" % [high_reach / 1000.0, ground_reach / 1000.0])
	_check(high_reach <= camera.far * 0.97 + 1.0 and ground_reach <= camera.far * 0.97 + 1.0,
			"the haze is complete before the camera's far plane (%.0f km)" % (camera.far / 1000.0))
	_check(curve_high > curve_ground and curve_ground > 1.0,
			"the haze builds later from high up, so the ground below stays clear (curve %.2f aloft, %.2f low)" % [curve_high, curve_ground])
	# Near the edge of the world the haze is complete by the wall.
	_place(edge.x + 3000.0, 30.0, 0.0)
	var near_edge: float = daylight.haze_reach()
	_check(near_edge <= 6001.0, "3 km from the edge, the haze is complete within %.0f m" % near_edge)
	_place(edge.x + 3000.0, 12000.0, 0.0)
	var aloft_edge: float = daylight.haze_reach()
	var to_wall := sqrt(3000.0 * 3000.0 + 12000.0 * 12000.0)
	_check(aloft_edge <= to_wall + 1.0, "12 km over the edge, complete by %.0f m (wall %.0f m away)" % [aloft_edge, to_wall])
	_place(0.0, 30.0, 0.0)


func _finish() -> void:
	if saved_before.is_empty():
		DirAccess.remove_absolute(ProjectSettings.globalize_path(Settings.PATH))
	else:
		var file := FileAccess.open(Settings.PATH, FileAccess.WRITE)
		file.store_buffer(saved_before)
		file.close()
	print("ATMOSPHERE: %d failures" % failures)
	quit(1 if failures > 0 else 0)
