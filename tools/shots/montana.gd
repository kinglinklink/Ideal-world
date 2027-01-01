extends RefCounted
## Montana (Build 97): Helena from the air, downtown Helena at street level,
## East Helena and the valley from low up, the Missouri at Great Falls, and
## the mountains round Bozeman from high up.
##     xvfb-run -s "-screen 0 1280x720x24" godot --path . --rendering-driver opengl3 -s tools/shot.gd -- montana

const Origin = preload("res://scripts/origin.gd")

var eye: Camera3D = null
## [name, map x, map z, height above the ground, look at map x, z, height above ground there]
const VIEWS := [
	["mt_helena_air", 165800.0, 145200.0, 700.0, 161800.0, 140300.0, 0.0],
	["mt_helena_downtown", 162790.0, 140880.0, 14.0, 162840.0, 140620.0, 4.0],
	["mt_east_helena", 176200.0, 141800.0, 260.0, 172800.0, 138900.0, 0.0],
	["mt_great_falls", 221500.0, 45500.0, 900.0, 217000.0, 38500.0, 0.0],
	["mt_bozeman_mountains", 228000.0, 230000.0, 2600.0, 245000.0, 252000.0, 0.0],
]
const FRAMES_PER_VIEW := 360

var view := -1


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	var terrain: Node = main.get_node("Terrain")
	if frame == 5:
		main.get_node("Menus").start_game()
		main.get_node("Weather").set_mode("clear")
		main.get_node("Player").damage_enabled = false
		main.get_node("Daylight").set_time(0.18)
	if frame < 10:
		return false
	var index := (frame - 10) / FRAMES_PER_VIEW
	if index >= VIEWS.size():
		return true
	var item: Array = VIEWS[index]
	if index != view:
		view = index
		# Stand the character under the camera, so the roads, buildings and
		# ground round it are built as they would be.
		var stand := Vector3(float(item[1]), 0.0, float(item[2]))
		stand.y = terrain.height_at(stand.x, stand.z) + 1.0
		main._controller.respawn(Origin.to_world(stand), 0.0)
		if eye == null:
			for layer in main.find_children("*", "CanvasLayer", true, false):
				(layer as CanvasLayer).visible = false
			eye = Camera3D.new()
			eye.far = 60000.0
			main.add_child(eye)
	var at := Vector3(float(item[1]), 0.0, float(item[2]))
	at.y = terrain.height_at(at.x, at.z) + float(item[3])
	var look := Vector3(float(item[4]), 0.0, float(item[5]))
	look.y = terrain.height_at(look.x, look.z) + float(item[6])
	eye.global_position = Origin.to_world(at)
	eye.look_at(Origin.to_world(look), Vector3.UP)
	eye.current = true
	if (frame - 10) % FRAMES_PER_VIEW == FRAMES_PER_VIEW - 2:
		tree.snap(str(item[0]))
	return false
