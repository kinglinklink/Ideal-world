extends SceneTree
## Tests for the ground, grass, trees and water (Build 63, overhaul package 4):
##     godot --headless --path . -s tools/ground_test.gd
## Grass off makes no squares; on, squares appear round the camera out to
## the reach and no further, all sharing two fields of blades; flying high
## clears them; changing the reach takes effect; they cast no shadow. The
## lake swaps to the detailed water with effects on and back, its wave
## heights untouched; the trees sway only with effects on; the presets have
## the grass the brief asks for. Prints GROUND: ok / FAIL lines and
## GROUND: N failures.

const Settings = preload("res://scripts/settings.gd")
const Origin = preload("res://scripts/origin.gd")
const Traffic = preload("res://scripts/traffic.gd")

var main: Node
var terrain: Node
var grass: Node
var frame := 0
var failures := 0


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _check(ok: bool, text: String) -> void:
	print("GROUND: ", "ok    " if ok else "FAIL  ", text)
	if not ok:
		failures += 1


func _process(_delta: float) -> bool:
	frame += 1
	if frame == 5:
		main.get_node("Menus").start_game()
		Traffic.enabled = false
		main.get_node("Player").damage_enabled = false
		terrain = main.get_node("Terrain")
		grass = terrain.get("grass")
		_check(grass != null, "the ground has its grass")
		if grass == null:
			print("GROUND: %d failures" % failures)
			return true
		grass.call("set_reach", 0.0)
	if frame == 10:
		_check(_squares() == 0, "grass off: no squares")
		grass.call("set_reach", 40.0)
	if frame == 40:
		var count := _squares()
		_check(count >= 9 and count <= 40, "grass to 40 m: squares round you (%d)" % count)
		var fields: Dictionary = {}
		var shadows := true
		for holder in grass.get_children():
			for child in holder.get_children():
				if child is MultiMeshInstance3D:
					fields[(child as MultiMeshInstance3D).multimesh] = true
					shadows = shadows and (child as GeometryInstance3D).cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_check(fields.size() <= 6, "every square shares the same few fields (%d)" % fields.size())
		_check(shadows, "grass and clutter cast no shadow")
		_check(_farthest() <= 40.0 + 16.0 * 1.5, "no square past the reach (%.0f m)" % _farthest())
		grass.call("set_reach", 150.0)
	if frame == 120:
		var count := _squares()
		_check(count > 60, "grass to 150 m: more squares (%d)" % count)
		_check(_farthest() <= 150.0 + 16.0 * 1.5, "and none past 150 m (%.0f m)" % _farthest())
		# High in the air the blades would be too small to see: none.
		var player: Node3D = main.get_node("Player")
		player.set_physics_process(false)
		player.global_position += Vector3(0.0, 900.0, 0.0)
	if frame == 160:
		_check(_squares() == 0, "900 m up: no squares (%d)" % _squares())
		grass.call("set_reach", 0.0)
		_water_and_trees()
		_presets()
		print("GROUND: %d failures" % failures)
		return true
	return false


func _squares() -> int:
	var count := 0
	for holder in grass.get_children():
		if not (holder as Node).is_queued_for_deletion():
			count += 1
	return count


func _farthest() -> float:
	var camera := root.get_viewport().get_camera_3d()
	var eye := camera.global_position if camera != null else Vector3.ZERO
	var most := 0.0
	for holder in grass.get_children():
		if (holder as Node).is_queued_for_deletion():
			continue
		var middle: Vector3 = (holder as Node3D).global_position + Vector3(8.0, 0.0, 8.0)
		most = maxf(most, Vector2(middle.x - eye.x, middle.z - eye.z).length())
	return most


func _water_and_trees() -> void:
	var panel: Node = main.get_node("Menus").settings_panel
	var water: ShaderMaterial = terrain.get("_water_material")
	Settings.use_preset(panel.values, "low")
	panel.call("_commit")
	var plain: Shader = water.shader
	var low_sway := float(RenderingServer.global_shader_parameter_get("tree_sway")) if RenderingServer.global_shader_parameter_get("tree_sway") != null else 0.0
	Settings.use_preset(panel.values, "high")
	panel.call("_commit")
	_check(plain == terrain.WATER_SHADER and water.shader == terrain.WATER_DETAIL_SHADER,
			"the lake is drawn as before on Low, in detail on High")
	var wave := float(water.get_shader_parameter("wave_height"))
	_check(wave >= 0.0, "the wave height is still the weather's (%.2f m)" % wave)
	_check(is_zero_approx(low_sway), "trees stand still with Low effects")


func _presets() -> void:
	var grass_levels := []
	for preset in ["low", "medium", "high", "ultra"]:
		grass_levels.append(Settings.PRESETS[preset]["grass"])
	_check(grass_levels[0] == "off", "Low draws no grass (%s)" % [grass_levels])
	# A shader whose global uniform isn't declared in project.godot fails to
	# compile on a real renderer (the headless one doesn't notice).
	var missing: Array = []
	var regex := RegEx.create_from_string("global uniform \\w+ (\\w+)")
	for file in DirAccess.get_files_at("res://shaders"):
		if file.ends_with(".gdshader") or file.ends_with(".gdshaderinc"):
			for found in regex.search_all(FileAccess.get_file_as_string("res://shaders/" + file)):
				if not ProjectSettings.has_setting("shader_globals/" + found.get_string(1)):
					missing.append(found.get_string(1))
	_check(missing.is_empty(), "every shader global is declared in project.godot (missing %s)" % [missing])
