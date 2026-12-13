extends SceneTree
## Tests for Build 55's quality presets (settings.gd PRESETS, quality.gd):
##     godot --headless --path . -s tools/quality_test.gd
## Each preset, applied as the settings window applies it, sets the real-car
## and bird limits, the shadow distance, ambient occlusion and glow; the
## settings it sets read back as that preset, and as Custom once one is
## changed by hand; High is the old defaults; and quality.gd holds
## traffic.gd's real-car limit at or under the preset's.
## Prints QUALITY: FAIL lines and QUALITY: N failures total.

const Settings = preload("res://scripts/settings.gd")
const Birds = preload("res://scripts/birds.gd")
const Quality = preload("res://scripts/quality.gd")

var main: Node
var frame := 0
var failures := 0


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _check(ok: bool, what: String) -> void:
	if ok:
		print("QUALITY: ok   %s" % what)
	else:
		failures += 1
		print("QUALITY: FAIL %s" % what)


func _process(_delta: float) -> bool:
	frame += 1
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame < 20:
		return false
	var hud: Node = main.get_node("Hud")
	var daylight: Node = hud.daylight
	var sun: DirectionalLight3D = daylight.get("_sun")
	var environment: Environment = daylight.environment
	var traffic: Node = main.get_node("Traffic")
	var forest: Node = main.get_node("Terrain").forest

	# High is the old defaults.
	var defaults: Dictionary = Settings.DEFAULTS.duplicate()
	_check(Settings.preset_of(defaults) == "high", "the defaults read as High (got %s)" % Settings.preset_of(defaults))

	for name in ["low", "medium", "high", "ultra"]:
		var values: Dictionary = Settings.DEFAULTS.duplicate()
		values["frame_mode"] = "unlimited"
		Settings.use_preset(values, name)
		Settings.apply(values, forest)
		hud.call("_on_settings_changed", values)
		var preset: Dictionary = Settings.PRESETS[name]
		_check(Settings.preset_of(values) == name, "%s reads back as %s" % [name, Settings.preset_of(values)])
		_check(Quality.real_cars == int(preset["real_cars"]), "%s: %d real cars allowed" % [name, Quality.real_cars])
		_check(Birds.max_birds == int(preset["birds"]), "%s: %d birds" % [name, Birds.max_birds])
		_check(sun.shadow_enabled == bool(preset["shadows"]), "%s: shadows %s" % [name, sun.shadow_enabled])
		_check(is_equal_approx(sun.directional_shadow_max_distance, float(preset["shadow_distance"])),
				"%s: shadows reach %.0f m" % [name, sun.directional_shadow_max_distance])
		_check(environment.ssao_enabled == (bool(preset["ssao"]) and bool(preset["shadows"])),
				"%s: ambient occlusion %s" % [name, environment.ssao_enabled])
		_check(environment.glow_enabled == bool(preset["glow"]), "%s: glow %s" % [name, environment.glow_enabled])
		var scale: float = root.scaling_3d_scale
		_check(is_equal_approx(scale, float(preset["render_scale"]) / 100.0), "%s: render scale %.2f" % [name, scale])
		# traffic.gd raises its own limit when the game runs fast; quality.gd
		# brings it back down within half a second.
		traffic.max_real = 8
		var quality: Node = main.get_node("Quality")
		quality.set("_wait", 0.0)
		quality._process(0.1)
		_check(int(traffic.max_real) <= int(preset["real_cars"]), "%s: traffic.gd held to %d real cars" % [name, int(traffic.max_real)])

	var changed: Dictionary = Settings.DEFAULTS.duplicate()
	Settings.use_preset(changed, "medium")
	changed["msaa"] = "4x"
	_check(Settings.preset_of(changed) == "custom", "a hand change reads as Custom")

	# Back to the defaults for whatever runs next.
	var back: Dictionary = Settings.DEFAULTS.duplicate()
	back["frame_mode"] = "unlimited"
	Settings.apply(back, forest)
	print("QUALITY: %d failures" % failures)
	quit(1 if failures > 0 else 0)
	return true
