extends SceneTree
## Tests for Build 56's graphics settings (settings.gd, settings_panel.gd,
## auto_quality.gd, view_distance.gd, the texture_detail shader global):
##     godot --headless --path . -s tools/graphics_test.gd
## Every setting, changed through the settings window as a player would,
## takes effect at once with the game running; the settings are saved and
## load back the same; auto mode steps down while slow and back up with room
## to spare, skips steps that would change nothing, never saves what it
## lowers and never goes above the player's own settings; and the physics
## rate never changes. Prints GRAPHICS: FAIL lines and GRAPHICS: N failures.

const Settings = preload("res://scripts/settings.gd")
const AutoQuality = preload("res://scripts/auto_quality.gd")
const ViewDistance = preload("res://scripts/view_distance.gd")
const SurfaceDetail = preload("res://scripts/surface_detail.gd")
const Birds = preload("res://scripts/birds.gd")
const Quality = preload("res://scripts/quality.gd")

var main: Node
var frame := 0
var failures := 0
var panel: Node
var auto: Node
var probe: MeshInstance3D
var late: MeshInstance3D
var saved_before: PackedByteArray


func _initialize() -> void:
	if FileAccess.file_exists(Settings.PATH):
		saved_before = FileAccess.get_file_as_bytes(Settings.PATH)
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _check(ok: bool, what: String) -> void:
	if ok:
		print("GRAPHICS: ok   %s" % what)
	else:
		failures += 1
		print("GRAPHICS: FAIL %s" % what)


func _change(key: String, value: Variant) -> void:
	panel.values[key] = value
	panel.call("_commit")


func _process(_delta: float) -> bool:
	frame += 1
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame == 20:
		panel = main.get_node("Menus").settings_panel
		auto = main.get_node("AutoQuality")
		Settings.use_preset(panel.values, "high")
		panel.values["frame_mode"] = "unlimited"
		panel.values["auto_quality"] = false
		panel.call("_commit")
		# Something with a drawing range of its own, made by some script.
		probe = MeshInstance3D.new()
		probe.mesh = BoxMesh.new()
		probe.visibility_range_end = 1000.0
		probe.visibility_range_end_margin = 100.0
		main.add_child(probe)
	if frame == 24:
		_live_settings()
	if frame == 26:
		late = MeshInstance3D.new()
		late.mesh = BoxMesh.new()
		main.add_child(late)
		late.visibility_range_end = 400.0   # set after adding, as some scripts do
	if frame == 30:
		_check(is_equal_approx(late.visibility_range_end, 200.0),
				"view distance 50%%: a range set just after adding is scaled too (%.0f m)" % late.visibility_range_end)
		_change("view_distance", 100)
	if frame == 32:
		_check(is_equal_approx(probe.visibility_range_end, 1000.0) and is_equal_approx(late.visibility_range_end, 400.0),
				"view distance back to 100%%: ranges back as their scripts set them (%.0f, %.0f m)"
				% [probe.visibility_range_end, late.visibility_range_end])
		_saving()
		_auto_mode()
		_presets()
		_finish()
		return true
	return false


func _live_settings() -> void:
	var view: Viewport = root
	var hud: Node = main.get_node("Hud")
	var sun: DirectionalLight3D = hud.daylight.get("_sun")
	var environment: Environment = hud.daylight.environment

	_change("render_scale", 70)
	_change("upscaler", "fsr1")
	_check(is_equal_approx(view.scaling_3d_scale, 0.7) and view.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR,
			"resolution 70%% with FSR 1 (scale %.2f, mode %d)" % [view.scaling_3d_scale, view.scaling_3d_mode])
	_change("upscaler", "fsr2")
	_check(view.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR2, "FSR 2 upscaling")
	_change("upscaler", "fsr1")
	_change("render_scale", 100)
	_check(view.scaling_3d_mode == Viewport.SCALING_3D_MODE_BILINEAR, "FSR 1 at full resolution stretches nothing (bilinear)")

	var expect := {
		"off": [Viewport.MSAA_DISABLED, Viewport.SCREEN_SPACE_AA_DISABLED, false],
		"fxaa": [Viewport.MSAA_DISABLED, Viewport.SCREEN_SPACE_AA_FXAA, false],
		"2x": [Viewport.MSAA_2X, Viewport.SCREEN_SPACE_AA_DISABLED, false],
		"4x": [Viewport.MSAA_4X, Viewport.SCREEN_SPACE_AA_DISABLED, false],
		"8x": [Viewport.MSAA_8X, Viewport.SCREEN_SPACE_AA_DISABLED, false],
		"taa": [Viewport.MSAA_DISABLED, Viewport.SCREEN_SPACE_AA_DISABLED, true],
	}
	for aa in expect:
		_change("msaa", aa)
		var want: Array = expect[aa]
		_check(view.msaa_3d == want[0] and view.screen_space_aa == want[1] and view.use_taa == want[2],
				"edge smoothing %s (msaa %d, screen %d, taa %s)" % [aa, view.msaa_3d, view.screen_space_aa, view.use_taa])
	_change("msaa", "2x")

	var aniso := [Viewport.ANISOTROPY_2X, Viewport.ANISOTROPY_4X, Viewport.ANISOTROPY_16X]
	var tarmac := StandardMaterial3D.new()
	tarmac.albedo_color = Color(0.19, 0.19, 0.21)
	SurfaceDetail.register(tarmac)
	for level in 3:
		_change("texture_quality", Settings.TEXTURES[level])
		var detail := float(Settings.texture_level)
		_check(is_equal_approx(detail, float(level)) and view.anisotropic_filtering_level == aniso[level],
				"textures %s: ground detail %.0f, anisotropy %d, mipmap bias %.2f"
				% [Settings.TEXTURES[level], detail, view.anisotropic_filtering_level, view.texture_mipmap_bias])
		var grain := tarmac.albedo_texture != null
		var plain := tarmac.albedo_color.is_equal_approx(Color(0.19, 0.19, 0.21))
		_check(grain == (level == 2) and plain == (level != 2),
				"textures %s: runway and road grain %s" % [Settings.TEXTURES[level], "on" if grain else "off"])

	_change("shadows", false)
	_change("ssao", true)
	_check(not sun.shadow_enabled and environment.ssao_enabled, "ambient occlusion on with shadows off")
	_change("shadows", true)
	_change("ssao", false)
	_check(sun.shadow_enabled and not environment.ssao_enabled, "shadows on with ambient occlusion off")
	_change("shadow_distance", 600.0)
	_check(is_equal_approx(sun.directional_shadow_max_distance, 600.0), "shadow reach 600 m")
	_change("glow", false)
	_check(not environment.glow_enabled, "glow off")
	_change("glow", true)
	_change("real_cars", 3)
	_change("birds", 40)
	_check(Quality.real_cars == 3 and Birds.max_birds == 40, "3 real cars and 40 birds")
	_change("view_distance", 50)
	main.get_node("ViewDistance")._process(0.0)
	_check(is_equal_approx(probe.visibility_range_end, 500.0) and is_equal_approx(probe.visibility_range_end_margin, 50.0),
			"view distance 50%%: a 1 km range drawn to %.0f m" % probe.visibility_range_end)
	_check(Engine.physics_ticks_per_second == 240, "physics still 240 steps a second")


func _saving() -> void:
	var loaded := Settings.load_settings()
	var same := true
	for key in ["render_scale", "upscaler", "msaa", "texture_quality", "view_distance", "shadow_distance", "ssao",
			"glow", "real_cars", "birds", "auto_quality", "target_fps", "atmosphere"]:
		if str(loaded[key]) != str(panel.values[key]):
			same = false
			print("GRAPHICS:   %s saved %s, chosen %s" % [key, loaded[key], panel.values[key]])
	_check(same, "every graphics setting is saved and loads back the same")


func _auto_mode() -> void:
	Settings.use_preset(panel.values, "high")
	panel.values["frame_mode"] = "unlimited"
	_change("auto_quality", true)
	_change("target_fps", 60)
	var view: Viewport = root
	_check(AutoQuality.enabled and AutoQuality.level == 0, "auto on: starts at your settings")

	# Two slow windows lower one step: resolution 90%.
	auto.judge(40.0, 25.0)
	_check(AutoQuality.level == 0, "one slow second changes nothing")
	auto.judge(40.0, 25.0)
	_check(AutoQuality.level == 1 and is_equal_approx(view.scaling_3d_scale, 0.9),
			"two slow seconds: down a step, resolution 90%% (level %d, scale %.2f)" % [AutoQuality.level, view.scaling_3d_scale])
	_check(int(panel.values["render_scale"]) == 100 and int(Settings.load_settings()["render_scale"]) == 100,
			"your own resolution stays 100%, in the window and saved")
	_check(Settings.preset_of(panel.values) == "high", "your settings still read as High")

	# Keep it slow: it goes down step by step, and ends with everything lowest.
	for i in 40:
		auto.judge(20.0, 50.0)
	var lowest: Dictionary = Settings.in_effect
	_check(AutoQuality.level == AutoQuality.STEPS.size(), "all the way down after a long slow spell (level %d)" % AutoQuality.level)
	_check(int(lowest["render_scale"]) == 50 and not bool(lowest["shadows"]) and str(lowest["texture_quality"]) == "low"
			and int(lowest["real_cars"]) == 2, "lowest: 50% resolution, no shadows, low textures, 2 real cars")
	_check(int(lowest["event_distance"]) == int(panel.values["event_distance"]), "nothing about the game itself is lowered")
	_check(Engine.physics_ticks_per_second == 240, "physics still 240 steps a second at the lowest")
	print("GRAPHICS:   status: %s" % AutoQuality.status_text())

	# Room to spare: up one step after five fast seconds.
	var before := AutoQuality.level
	for i in 4:
		auto.judge(120.0, 4.0)
	_check(AutoQuality.level == before, "four fast seconds change nothing")
	auto.judge(120.0, 4.0)
	_check(AutoQuality.level == before - 1, "five fast seconds: up a step (level %d)" % AutoQuality.level)
	# Straight back down: that step then waits before it is tried again.
	auto.judge(40.0, 25.0)
	auto.judge(40.0, 25.0)
	var held_at := AutoQuality.level
	for i in 10:
		auto.judge(120.0, 4.0)
	_check(AutoQuality.level == held_at, "a step that failed straight away is not retried at once")
	auto.set("_blocked_until", 0.0)
	for i in 200:
		auto.judge(120.0, 4.0)
	_check(AutoQuality.level == 0, "with room to spare it climbs all the way back to your settings")
	auto.judge(200.0, 2.0)
	_check(AutoQuality.level == 0 and is_equal_approx(view.scaling_3d_scale, 1.0), "never above your settings")

	# A step that would change nothing with your settings is skipped.
	panel.values["ssao"] = false
	panel.call("_commit")
	auto.judge(40.0, 25.0)
	auto.judge(40.0, 25.0)
	auto.judge(40.0, 25.0)
	auto.judge(40.0, 25.0)
	auto.set("_blocked_until", 0.0)
	_check(AutoQuality.level == 3 and is_equal_approx(view.scaling_3d_scale, 0.8),
			"with ambient occlusion already off, the second step down goes straight to 80%% (level %d)" % AutoQuality.level)
	for i in 10:
		auto.judge(120.0, 4.0)
	_check(AutoQuality.level == 0, "and back up skips it too")

	# Held by VSync at the target: room to spare is judged by frame work.
	panel.values["frame_mode"] = "cap"
	panel.values["frame_cap"] = 60
	panel.call("_commit")
	var aimed: Array = AutoQuality.aim(panel.values)
	_check(is_equal_approx(float(aimed[0]), 60.0) and bool(aimed[1]), "a 60 fps limit holds a 60 fps target")
	auto.judge(45.0, 20.0)
	auto.judge(45.0, 20.0)
	_check(AutoQuality.level > 0, "held: slow still steps down")
	var held_level := AutoQuality.level
	auto.set("_blocked_until", 0.0)
	for i in 5:
		auto.judge(60.0, 14.0)
	_check(AutoQuality.level == held_level, "held at 60 with 14 ms of work a frame: no room, stays")
	for i in 5:
		auto.judge(60.0, 6.0)
	_check(AutoQuality.level == held_level - 1, "held at 60 with 6 ms of work a frame: room, up a step")

	# Off puts back exactly what you chose.
	panel.values["frame_mode"] = "unlimited"
	auto.judge(30.0, 30.0)
	auto.judge(30.0, 30.0)
	_change("auto_quality", false)
	_check(AutoQuality.level == 0 and is_equal_approx(view.scaling_3d_scale, 1.0) and Settings.in_effect == panel.values,
			"auto off: your settings exactly")


func _presets() -> void:
	_check(Settings.preset_of(Settings.DEFAULTS.duplicate()) == "high", "the defaults read as High")
	for name in Settings.PRESETS:
		var values: Dictionary = Settings.DEFAULTS.duplicate()
		Settings.use_preset(values, name)
		_check(Settings.preset_of(values) == name, "%s reads back as %s" % [name, Settings.preset_of(values)])


func _finish() -> void:
	# Leave the saved settings as they were before the test.
	if saved_before.is_empty():
		DirAccess.remove_absolute(ProjectSettings.globalize_path(Settings.PATH))
	else:
		var file := FileAccess.open(Settings.PATH, FileAccess.WRITE)
		file.store_buffer(saved_before)
		file.close()
	print("GRAPHICS: %d failures" % failures)
	quit(1 if failures > 0 else 0)
