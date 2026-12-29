extends SceneTree
## Pictures of a build file alone, against a plain sky, in seconds: for
## checking a new build's shape while making it (tools/shot.gd shows it in the
## game's world, which takes minutes without a graphics card).
##     LOOK_FILE=/tmp/x.json LOOK_OUT=/tmp/shots/x xvfb-run -s "-screen 0 1600x900x24" godot --path . \
##         --rendering-driver opengl3 -s tools/build_look.gd
## LOOK_VIEWS: which, separated by commas (default all below). LOOK_CLOSE=1.0:
## how close the camera stands, in lengths of the build. LOOK_AT="x,y,z": the
## point looked at, in metres from the build's middle. LOOK_PLAIN=1: plain
## paint in place of the game's materials (the textures speckle in software
## rendering).

const BuildGrid = preload("res://scripts/build_grid.gd")
const SaveManager = preload("res://scripts/save_manager.gd")
const MaterialLibrary = preload("res://scripts/material_library.gd")
const VIEWS := {
	"front_quarter": Vector3(0.62, 0.42, 0.85),
	"front_low": Vector3(0.55, 0.12, 0.95),
	"rear_quarter": Vector3(-0.62, 0.5, -0.85),
	"rear": Vector3(0.0, 0.2, -1.1),
	"side": Vector3(1.15, 0.05, 0.0),
	"top": Vector3(0.0, 1.2, 0.001),
	"front": Vector3(0.0, 0.08, 1.1),
	"below": Vector3(0.45, -0.6, 0.7),
	"bottom": Vector3(0.0, -1.2, 0.001),
	"cockpit": Vector3(0.35, 0.3, 0.3),
}

var grid: Node3D
var camera: Camera3D
var middle := Vector3.ZERO
var length := 10.0
var names: Array = []
var index := 0
var wait := 0


func _initialize() -> void:
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(-0.95, 0.75, 0.0)
	sun.light_energy = 0.55
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 90.0
	root.add_child(sun)
	var fill := DirectionalLight3D.new()
	fill.rotation = Vector3(0.6, -2.2, 0.0)
	fill.light_energy = 0.15
	root.add_child(fill)
	var world := WorldEnvironment.new()
	world.environment = Environment.new()
	world.environment.background_mode = Environment.BG_COLOR
	world.environment.background_color = Color(0.62, 0.70, 0.78)
	world.environment.ambient_light_color = Color(0.72, 0.76, 0.82)
	world.environment.ambient_light_energy = 0.32
	world.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	world.environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	root.add_child(world)
	grid = BuildGrid.new()
	root.add_child(grid)
	var file := OS.get_environment("LOOK_FILE")
	print("LOOK: ", SaveManager.load_build_file(grid, file))
	var low := Vector3.INF
	var high := -Vector3.INF
	var looks: Dictionary = {}
	for uid in grid.all_uids():
		var record: Dictionary = grid.get_part(uid)
		var node: Node3D = grid.get_node_for(uid)
		if BuildGrid.is_hidden_control(record):
			node.visible = false
			continue
		var bounds: AABB = BuildGrid.bounds_of(record)
		low = low.min(bounds.position)
		high = high.max(bounds.end)
		if OS.get_environment("LOOK_PLAIN") != "":
			var key := "%s%s" % [record["color"], record["material"]]
			if not looks.has(key):
				var paint := StandardMaterial3D.new()
				paint.albedo_color = record["color"]
				paint.roughness = 0.5
				paint.metallic = 0.15
				if MaterialLibrary.is_clear(str(record["material"])):
					paint.albedo_color.a = 0.45
					paint.roughness = 0.08
					paint.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
				looks[key] = paint
			for child in node.get_children():
				if child is MeshInstance3D:
					(child as MeshInstance3D).set_surface_override_material(0, looks[key])
	middle = (low + high) * 0.5
	length = maxf(high.x - low.x, high.z - low.z)
	print("LOOK: size ", high - low)
	camera = Camera3D.new()
	camera.fov = 40.0
	camera.far = 1000.0
	root.add_child(camera)
	camera.make_current()
	var wanted := OS.get_environment("LOOK_VIEWS")
	names = wanted.split(",") if wanted != "" else VIEWS.keys()


func _process(_delta: float) -> bool:
	if index >= names.size():
		return true
	var way: Vector3 = VIEWS[names[index]]
	var close := float(OS.get_environment("LOOK_CLOSE")) if OS.get_environment("LOOK_CLOSE") != "" else 1.0
	var at := middle
	var text := OS.get_environment("LOOK_AT")
	if text != "":
		var bits := text.split(",")
		at += Vector3(float(bits[0]), float(bits[1]), float(bits[2]))
	var up := Vector3.UP if absf(way.normalized().y) < 0.95 else Vector3.RIGHT
	camera.look_at_from_position(at + way * length * 0.95 / close, at, up)
	wait += 1
	if wait == 4:
		root.get_viewport().get_texture().get_image().save_png("%s_%s.png" % [OS.get_environment("LOOK_OUT"), names[index]])
		index += 1
		wait = 0
	return false
