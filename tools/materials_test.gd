extends SceneTree
## Tests for the building materials (Build 62, overhaul package 3):
##     godot --headless --path . -s tools/materials_test.gd
## Wear on puts each part's middle and size into its body's merged mesh
## (CUSTOM0 and CUSTOM1), wear off leaves them out (so Low draws as before),
## and switching it rebuilds the meshes; every part has its own number;
## hit marks go on the body that was hit, ride with it, stay within the cap
## for the effects level, oldest first, and weigh nothing; glass bends the
## view behind it only with effects on; Low textures keep the 256 px set and
## Medium and up get the 1024 px one; rain wets the parts and dries off.
## None of it changes a body's mass or where it goes. Prints MATERIALS: ok /
## FAIL lines and MATERIALS: N failures.

const SaveManager = preload("res://scripts/save_manager.gd")
const MaterialLibrary = preload("res://scripts/material_library.gd")
const HitMarks = preload("res://scripts/hit_marks.gd")
const Traffic = preload("res://scripts/traffic.gd")
const Settings = preload("res://scripts/settings.gd")

var main: Node
var spawner: Node
var frame := 0
var failures := 0
var stage_at := 0
var before_mass := 0.0
var drop: Array = []     # the chassis's height at each check, wear off then on


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _check(ok: bool, text: String) -> void:
	print("MATERIALS: ", "ok    " if ok else "FAIL  ", text)
	if not ok:
		failures += 1


func _process(_delta: float) -> bool:
	frame += 1
	if frame == 5:
		main.get_node("Menus").start_game()
		Traffic.enabled = false
		main.get_node("Player").damage_enabled = false
		spawner = main.get_node("Spawner")
		MaterialLibrary.set_wear("off")
		_lay_out()
		main.get_node("BuildController").toggle_spawn()
		stage_at = frame + 20
	if frame == stage_at:
		_merged_without_wear()
		MaterialLibrary.set_wear("light")
	if frame == stage_at + 5:
		_merged_with_wear()
		_hit_marks()
		_glass()
		_detail()
	if frame == stage_at + 10:
		_marks_ride_along()
		_weather()
		_presets()
		print("MATERIALS: %d failures" % failures)
		return true
	return false


## Two rows: steel blocks on a steel plate (one body, merged), and a glass
## pane (never merged).
func _lay_out() -> void:
	var axes := {"x_axis": [1.0, 0.0, 0.0], "y_axis": [0.0, 1.0, 0.0], "z_axis": [0.0, 0.0, 1.0]}
	var parts: Array = []
	for entry in [["steel", [256.0, 0.5, 256.0], [16.0, 1.0, 8.0]], ["steel", [252.0, 3.0, 256.0], [4.0, 4.0, 4.0]],
			["steel", [260.0, 3.0, 256.0], [4.0, 4.0, 4.0]], ["glass", [256.0, 3.0, 270.0], [8.0, 4.0, 1.0]]]:
		var part := {"type": "block", "material": entry[0], "color": "#" + MaterialLibrary.default_color(entry[0]).to_html(false),
				"pos": entry[1], "size": entry[2]}
		part.merge(axes)
		parts.append(part)
	var build := {"format": "ideal-world-build", "version": 1, "name": "materials test", "block_size_m": 0.25,
			"pad_width_blocks": 512, "parts": parts}
	var path := SaveManager.path_for("_materials_test")
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify(build))
	file.close()
	SaveManager.load_build(main.get_node("BuildGrid"), "_materials_test")
	DirAccess.remove_absolute(path)


func _steel_body() -> RigidBody3D:
	var best: RigidBody3D = null
	for body in main.find_children("*", "RigidBody3D", true, false):
		if (body as Node).get_node_or_null("Merged") != null:
			best = body
	return best


func _merged_format(body: RigidBody3D) -> int:
	var drawn := body.get_node_or_null("Merged") as MeshInstance3D
	return (drawn.mesh as ArrayMesh).surface_get_format(0) if drawn != null else -1


func _merged_without_wear() -> void:
	var body := _steel_body()
	_check(body != null, "the steel blocks are drawn as one merged mesh")
	if body == null:
		return
	before_mass = body.mass
	drop.append(body.global_position.y)
	var format := _merged_format(body)
	_check(format >= 0 and (format & Mesh.ARRAY_FORMAT_CUSTOM0) == 0,
			"wear off: the merged mesh carries nothing extra (Low draws as before)")


func _merged_with_wear() -> void:
	var body := _steel_body()
	if body == null:
		_check(false, "the steel body is still there with wear on")
		return
	var format := _merged_format(body)
	_check((format & Mesh.ARRAY_FORMAT_CUSTOM0) != 0 and (format & Mesh.ARRAY_FORMAT_CUSTOM1) != 0,
			"wear on: the merged mesh is rebuilt with each part's middle and size")
	var arrays: Array = (body.get_node("Merged").mesh as ArrayMesh).surface_get_arrays(0)
	var sizes: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM1]
	var halves: Dictionary = {}
	var seeds: Dictionary = {}
	for i in range(0, sizes.size(), 4):
		halves[snappedf(sizes[i + 1], 0.01)] = true
		seeds[snappedf(sizes[i + 3], 0.001)] = true
	# The plate is 0.25 m tall (half 0.125), the blocks 1 m (half 0.5).
	_check(halves.has(0.13) or halves.has(0.12), "the plate's half height is in its vertices (%s)" % [halves.keys()])
	_check(halves.has(0.5), "the blocks' half height is in theirs")
	_check(seeds.size() >= 3, "each of the three parts has a number of its own (%d)" % seeds.size())


func _hit_marks() -> void:
	var body := _steel_body()
	if body == null:
		return
	HitMarks.clear()
	HitMarks.set_level("low")
	var top := body.global_position + Vector3(0.0, 0.5, 0.0)
	for i in 40:
		HitMarks.add("hole", body, top + Vector3(i * 0.01, 0.0, 0.0), Vector3.UP, 0.16)
	HitMarks.add("scorch", body, top, Vector3.UP, 1.0)
	HitMarks.add("scrape", body, top, Vector3.FORWARD, 0.8)
	_check(HitMarks.count() == 32, "low effects keeps 32 marks, dropping the oldest (%d)" % HitMarks.count())
	var on_body := 0
	for child in body.get_children():
		if child is Decal:
			on_body += 1
	_check(on_body >= 32, "the marks are on the body that was hit (%d)" % on_body)
	HitMarks.set_level("high")
	for i in 100:
		HitMarks.add("hole", body, top, Vector3.UP, 0.16)
	_check(HitMarks.count() == 132, "high effects keeps up to 512 (%d now)" % HitMarks.count())
	HitMarks.add("hole", null, top, Vector3.UP, 0.16)
	HitMarks.add("hole", body, top, Vector3.ZERO, 0.16)
	_check(HitMarks.count() == 132, "nothing hit, or no surface, leaves no mark")
	_check(is_equal_approx(body.mass, before_mass), "marks weigh nothing (%.1f kg)" % body.mass)


func _marks_ride_along() -> void:
	var body := _steel_body()
	if body == null:
		return
	var mark: Decal = null
	for child in body.get_children():
		if child is Decal:
			mark = child
	_check(mark != null and mark.global_position.distance_to(body.global_position) < 2.0, "a mark stays on its body")
	drop.append(body.global_position.y)
	_check(absf(float(drop[1]) - float(drop[0])) < 0.05, "the body settles the same with wear and marks on")


func _glass() -> void:
	MaterialLibrary.set_refraction(false)
	var pane: ShaderMaterial = MaterialLibrary.surface("glass", MaterialLibrary.default_color("glass"))
	var flat := pane.shader == MaterialLibrary.TINT_SHADER
	MaterialLibrary.set_refraction(true)
	_check(flat and pane.shader == MaterialLibrary.REFRACT_SHADER, "glass bends the view behind it with effects on, not off")
	MaterialLibrary.set_refraction(false)
	_check(pane.shader == MaterialLibrary.TINT_SHADER, "and goes back to a plain tint")


func _detail() -> void:
	MaterialLibrary.set_detail("low")
	var look: ShaderMaterial = MaterialLibrary.surface("oak", MaterialLibrary.default_color("oak"))
	var simple := (look.get_shader_parameter("detail") as Texture2D).resource_path
	MaterialLibrary.set_detail("medium")
	var detailed := (look.get_shader_parameter("detail") as Texture2D).resource_path
	_check(simple.ends_with("oak.png") and detailed.ends_with("detailed/oak.jpg") and float(look.get_shader_parameter("use_orm")) == 1.0,
			"Low textures use the 256 px set, Medium the 1024 px set with its packed map (%s, %s)" % [simple, detailed])
	var orm_count := 0
	for id in MaterialLibrary.ids():
		if MaterialLibrary.texture("detailed/" + id + "_orm", "jpg") != null:
			orm_count += 1
	_check(orm_count == MaterialLibrary.ids().size(), "every material has a detailed set (%d)" % orm_count)
	MaterialLibrary.set_detail("low")
	_check(float(look.get_shader_parameter("use_orm")) == 0.0, "and back to the 256 px set")


func _weather() -> void:
	var daylight: Node = main.get_node("Daylight")
	var weather: Node = main.get_node("Weather")
	weather.set_mode("rain")
	weather.precipitation = 1.0
	daylight.part_wet = 0.0
	for i in 30:
		daylight.call("_apply_part_weather", 1.0)
	var wet: float = daylight.part_wet
	weather.set_mode("clear")
	weather.precipitation = 0.0
	for i in 60:
		daylight.call("_apply_part_weather", 1.0)
	_check(wet > 0.4 and daylight.part_wet < wet, "rain wets the parts and they dry (%.2f then %.2f)" % [wet, daylight.part_wet])


func _presets() -> void:
	var wear := []
	for preset in ["low", "medium", "high", "ultra"]:
		wear.append(Settings.PRESETS[preset]["wear"])
	_check(wear == ["off", "light", "light", "light"], "Low has no wear, Medium and up light (%s)" % [wear])
