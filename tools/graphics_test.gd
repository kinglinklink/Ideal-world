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

const MaterialLibrary = preload("res://scripts/material_library.gd")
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
		_new_steps()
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
		"smaa": [Viewport.MSAA_DISABLED, Viewport.SCREEN_SPACE_AA_SMAA, false],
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

	# Build 60: bounce light, reflections and the tonemap take effect at once,
	# and off puts back the look as it was.
	for mode in Settings.GI_MODES:
		_change("gi", mode)
		var sdfgi: bool = mode.begins_with("sdfgi")
		_check(environment.ssil_enabled == (mode == "ssil") and environment.sdfgi_enabled == sdfgi,
				"bounce light %s: SSIL %s, SDFGI %s" % [mode, environment.ssil_enabled, environment.sdfgi_enabled])
	for mode in Settings.REFLECTIONS:
		_change("reflections", mode)
		var want_ssr: bool = mode == "ssr" or mode == "ssr_half"
		_check(environment.ssr_enabled == want_ssr, "reflections %s: SSR %s" % [mode, environment.ssr_enabled])
	_change("tonemap", "agx")
	_check(environment.tonemap_mode == Environment.TONE_MAPPER_AGX, "tonemap AgX")
	_change("tonemap", "filmic")
	_change("gi", "off")
	_change("reflections", "off")
	_check(environment.tonemap_mode == Environment.TONE_MAPPER_FILMIC and not environment.ssil_enabled
			and not environment.sdfgi_enabled and not environment.ssr_enabled and is_equal_approx(environment.tonemap_exposure, 1.0)
			and environment.sky.radiance_size == Sky.RADIANCE_SIZE_64, "all off: Filmic, no SSIL, SDFGI or SSR, the old sky radiance")
	# Build 61's other switches.
	_change("auto_exposure", true)
	var attributes: CameraAttributes = hud.daylight.get("_exposure")
	_check(attributes.auto_exposure_enabled, "auto exposure on")
	_change("auto_exposure", false)
	_check(not attributes.auto_exposure_enabled, "auto exposure off")
	for level in Settings.CLOUDS:
		_change("clouds", level)
	_change("clouds", "flat")
	_check(float(hud.daylight.get("_sky_material").get_shader_parameter("flat_clouds")) == 1.0, "clouds flat: the sky draws its own clouds")
	for key in ["clouds", "grass", "wear", "effects", "dof", "motion_blur", "auto_exposure", "lamp_shadows"]:
		_check(panel.get("_choices").has(key) or panel.get("_checks").has(key), "the settings window has a row for %s" % key)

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
	_check(Engine.physics_ticks_per_second == int(ProjectSettings.get_setting("physics/common/physics_ticks_per_second")), "physics still the project's physics rate")
	_check(Engine.max_physics_steps_per_frame == 8, "up to 8 physics steps a frame by default")
	_change("hold_frame_rate", true)
	_check(Engine.max_physics_steps_per_frame == 5, "holding the frame rate: at most 5 physics steps a frame")
	_change("hold_frame_rate", false)
	_check(Engine.max_physics_steps_per_frame == 8 and Engine.physics_ticks_per_second == int(ProjectSettings.get_setting("physics/common/physics_ticks_per_second")),
			"not holding it: 8 again, still the project's physics rate")


func _saving() -> void:
	var loaded := Settings.load_settings()
	var same := true
	for key in ["render_scale", "upscaler", "msaa", "texture_quality", "view_distance", "shadow_distance", "ssao",
			"glow", "real_cars", "birds", "auto_quality", "target_fps", "atmosphere", "gi", "reflections", "clouds",
			"grass", "wear", "effects", "dof", "motion_blur", "tonemap", "auto_exposure", "lamp_shadows"]:
		if str(loaded[key]) != str(panel.values[key]):
			same = false
			print("GRAPHICS:   %s saved %s, chosen %s" % [key, loaded[key], panel.values[key]])
	_check(same, "every graphics setting is saved and loads back the same")
	# A settings file from before Build 60 with "Ultra extras" on loads with
	# its SSIL and SSR as their own settings; one with it off gets neither.
	for extras in [true, false]:
		var old := Settings.DEFAULTS.duplicate()
		old["ultra_extras"] = extras
		old["quality"] = "custom"
		Settings.upgrade(old, 1, ["ultra_extras", "quality"])
		_check(str(old["gi"]) == ("ssil" if extras else "off") and str(old["reflections"]) == ("ssr" if extras else "off"),
				"an old file with Ultra extras %s loads with bounce light %s, reflections %s"
				% ["on" if extras else "off", old["gi"], old["reflections"]])
	var mine := Settings.DEFAULTS.duplicate()
	mine["ultra_extras"] = true
	mine["gi"] = "off"
	mine["quality"] = "custom"
	Settings.upgrade(mine, 2, ["ultra_extras", "gi", "quality"])
	_check(str(mine["gi"]) == "off", "a Build 60 file keeps the bounce light it chose")
	# A player still on High in Build 60 gets Build 61's High; one who changed
	# a setting by hand keeps it; one on Low stays exactly as they were.
	var on_high := Settings.DEFAULTS.duplicate()
	for step in Settings.BEFORE:
		for key in Settings.BEFORE[step]:
			on_high[key] = Settings.BEFORE[step][key][2]
	on_high["quality"] = "high"
	Settings.upgrade(on_high, 2, Settings.DEFAULTS.keys())
	_check(str(on_high["reflections"]) == "ssr_half" and str(on_high["clouds"]) == "volumetric_low" and bool(on_high["auto_exposure"]),
			"a Build 60 file on High moves to Build 61's High (reflections %s, clouds %s)" % [on_high["reflections"], on_high["clouds"]])
	var on_low := Settings.DEFAULTS.duplicate()
	Settings.use_preset(on_low, "low")
	for step in Settings.BEFORE:
		for key in Settings.BEFORE[step]:
			on_low[key] = Settings.BEFORE[step][key][0]
	var low_before := on_low.duplicate()
	Settings.upgrade(on_low, 2, Settings.DEFAULTS.keys())
	_check(on_low == low_before, "a Build 60 file on Low is unchanged")
	var hand := Settings.DEFAULTS.duplicate()
	for step in Settings.BEFORE:
		for key in Settings.BEFORE[step]:
			hand[key] = Settings.BEFORE[step][key][2]
	hand["quality"] = "high"
	hand["render_scale"] = 80
	Settings.upgrade(hand, 2, Settings.DEFAULTS.keys())
	_check(str(hand["reflections"]) == "off" and str(hand["clouds"]) == "flat" and str(hand["wear"]) == "off",
			"a Build 60 file changed by hand keeps its old look")
	# Build 62 puts light wear on Medium and up; a Build 61 file on Ultra gets
	# it, one on Low doesn't, and a file with no wear key at all reads as off.
	var b61 := Settings.DEFAULTS.duplicate()
	Settings.use_preset(b61, "ultra")
	_as_before(b61, 3, 3)
	Settings.upgrade(b61, 3, Settings.DEFAULTS.keys())
	_check(str(b61["wear"]) == "light", "a Build 61 file on Ultra gets light wear (%s)" % b61["wear"])
	var b61_low := Settings.DEFAULTS.duplicate()
	Settings.use_preset(b61_low, "low")
	_as_before(b61_low, 3, 0)
	Settings.upgrade(b61_low, 3, Settings.DEFAULTS.keys())
	_check(str(b61_low["wear"]) == "off", "a Build 61 file on Low keeps wear off")
	var b61_hand := Settings.DEFAULTS.duplicate()
	Settings.use_preset(b61_hand, "high")
	_as_before(b61_hand, 3, 2)
	b61_hand["msaa"] = "4x"
	b61_hand["quality"] = "high"
	Settings.upgrade(b61_hand, 3, Settings.DEFAULTS.keys())
	_check(str(b61_hand["wear"]) == "off", "a Build 61 file changed by hand keeps wear off")
	# Build 63 puts grass on Medium and up: a Build 62 file on High gets it,
	# one on Low doesn't, one changed by hand keeps its ground bare.
	var b62 := Settings.DEFAULTS.duplicate()
	Settings.use_preset(b62, "high")
	_as_before(b62, 4, 2)
	Settings.upgrade(b62, 4, Settings.DEFAULTS.keys())
	_check(str(b62["grass"]) == "medium", "a Build 62 file on High gets grass to 80 m (%s)" % b62["grass"])
	var b62_low := Settings.DEFAULTS.duplicate()
	Settings.use_preset(b62_low, "low")
	_as_before(b62_low, 4, 0)
	Settings.upgrade(b62_low, 4, Settings.DEFAULTS.keys())
	_check(str(b62_low["grass"]) == "off", "a Build 62 file on Low keeps grass off")
	var b62_hand := Settings.DEFAULTS.duplicate()
	Settings.use_preset(b62_hand, "ultra")
	_as_before(b62_hand, 4, 3)
	b62_hand["render_scale"] = 80
	Settings.upgrade(b62_hand, 4, Settings.DEFAULTS.keys())
	_check(str(b62_hand["grass"]) == "off", "a Build 62 file changed by hand keeps grass off")
	# The wear switch, and a word it doesn't know reads as off.
	MaterialLibrary.set_wear("heavy")
	var heavy := MaterialLibrary.wear_level
	MaterialLibrary.set_wear("shiny")
	_check(heavy == "heavy" and MaterialLibrary.wear_level == "off", "wear heavy, then a bad word, reads as off")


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
	# The first step that changes something with High's settings (since
	# Build 61, reflections to probes only); steps that would change nothing
	# are skipped.
	var first: int = _effective_levels()[0]
	_check(AutoQuality.level == first and Settings.in_effect != panel.values
			and is_equal_approx(view.scaling_3d_scale, float(Settings.in_effect["render_scale"]) / 100.0),
			"two slow seconds: down a step, to level %d (%s)" % [AutoQuality.level, AutoQuality.STEPS[AutoQuality.level - 1]["name"]])
	_check(int(panel.values["render_scale"]) == 100 and int(Settings.load_settings()["render_scale"]) == 100,
			"your own resolution stays 100%, in the window and saved")
	_check(Settings.preset_of(panel.values) == "high", "your settings still read as High")

	# Keep it slow: it goes down step by step, and ends with everything lowest.
	for i in 80:
		auto.judge(20.0, 50.0)
	var lowest: Dictionary = Settings.in_effect
	_check(AutoQuality.level == AutoQuality.STEPS.size(), "all the way down after a long slow spell (level %d)" % AutoQuality.level)
	_check(int(lowest["render_scale"]) == 50 and not bool(lowest["shadows"]) and str(lowest["texture_quality"]) == "low"
			and int(lowest["real_cars"]) == 2, "lowest: 50% resolution, no shadows, low textures, 2 real cars")
	_check(int(lowest["event_distance"]) == int(panel.values["event_distance"]), "nothing about the game itself is lowered")
	_check(Engine.physics_ticks_per_second == int(ProjectSettings.get_setting("physics/common/physics_ticks_per_second")), "physics still the project's physics rate at the lowest")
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
	_check(AutoQuality.level == _effective_levels()[1] and not _effective_levels().has(_level_after("no ambient occlusion")),
			"with ambient occlusion already off, its step is skipped (level %d)" % AutoQuality.level)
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
	_check(_effective(AutoQuality.level) == _effective(held_level) - 1, "held at 60 with 6 ms of work a frame: room, up a step")

	# Off puts back exactly what you chose.
	panel.values["frame_mode"] = "unlimited"
	auto.judge(30.0, 30.0)
	auto.judge(30.0, 30.0)
	_change("auto_quality", false)
	_check(AutoQuality.level == 0 and is_equal_approx(view.scaling_3d_scale, 1.0) and Settings.in_effect == panel.values,
			"auto off: your settings exactly")


## The auto level once the step whose name starts with `name` is in effect.
func _level_after(name: String) -> int:
	for i in AutoQuality.STEPS.size():
		if str(AutoQuality.STEPS[i]["name"]).begins_with(name):
			return i + 1
	return -1


## The levels auto mode can stop at with the panel's settings: after each
## step that changes something.
func _effective_levels() -> Array:
	var levels: Array = []
	for i in AutoQuality.STEPS.size():
		if AutoQuality.capped(panel.values, i + 1) != AutoQuality.capped(panel.values, i):
			levels.append(i + 1)
	return levels


## How many of the first `level` steps change something with the panel's
## settings (the others are skipped).
func _effective(level: int) -> int:
	var count := 0
	for i in level:
		if AutoQuality.capped(panel.values, i + 1) != AutoQuality.capped(panel.values, i):
			count += 1
	return count


func _new_steps() -> void:
	# On Ultra the new steps give up the new effects first, cheapest first,
	# and the status lists only the steps that changed something.
	Settings.use_preset(panel.values, "ultra")
	panel.values["frame_mode"] = "unlimited"
	panel.values["motion_blur"] = true
	panel.values["dof"] = true
	panel.values["clouds"] = "volumetric"
	panel.values["grass"] = "long"
	panel.values["gi"] = "sdfgi"
	_change("auto_quality", true)
	var expect := [["motion_blur", false], ["dof", false], ["heat_haze", false], ["effects", "medium"], ["clouds", "volumetric_low"], ["wear", "off"], ["grass", "short"],
			["gi", "sdfgi_half"], ["reflections", "probes"], ["gi", "ssil"], ["gi", "off"]]
	for want in expect:
		auto.judge(40.0, 25.0)
		auto.judge(40.0, 25.0)
		_check(str(Settings.in_effect[want[0]]) == str(want[1]), "auto step down: %s to %s (level %d)"
				% [want[0], want[1], AutoQuality.level])
	_check(AutoQuality.status_text().contains("lowered 11 steps"), "status: %s" % AutoQuality.status_text())
	_change("auto_quality", false)
	_check(Settings.in_effect == panel.values and str(panel.values["gi"]) == "sdfgi", "auto off: the new effects back as you set them")
	Settings.use_preset(panel.values, "high")
	panel.call("_commit")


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


## Sets `values` (a preset's) back to what that preset was in a file of
## settings_version `version`: every setting a later build raised takes the
## value it had then (column 0 Low to 3 Ultra).
func _as_before(values: Dictionary, version: int, column: int) -> void:
	for step in Settings.BEFORE:
		if int(step) > version:
			for key in Settings.BEFORE[step]:
				values[key] = Settings.BEFORE[step][key][column]
