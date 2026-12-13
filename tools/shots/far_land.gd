extends RefCounted
## The far land of Build 46: towns, lakes, the airport and the high peaks.

const Origin = preload("res://scripts/origin.gd")

## [name, map x, map z, height above ground, heading, camera zoom]
const SPOTS := [
	["far_kalispell", -6600.0, -38000.0, 60.0, 0.6, 90.0],
	["far_whitefish_lake", -10300.0, -62500.0, 120.0, 2.6, 140.0],
	["far_hungry_horse", 16500.0, -30000.0, 250.0, 0.2, 160.0],
	["far_glacier_park_intl", -2900.0, -52100.0, 40.0, 0.3, 110.0],
	["far_swan_range", 30000.0, -4000.0, 400.0, 1.2, 200.0],
	["far_us93", -5200.0, -45000.0, 30.0, 0.2, 60.0],
]

var index := 0
var started := 0


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	if frame == 5:
		main.get_node("Menus").start_game()
		started = 20
	if frame == started and index < SPOTS.size():
		var spot: Array = SPOTS[index]
		var terrain: Node = main.get_node("Terrain")
		var x: float = spot[1]
		var z: float = spot[2]
		main._controller.respawn(Origin.to_world(Vector3(x, terrain.height_at(x, z) + float(spot[3]), z)), float(spot[4]))
	if frame == started + 2 and index < SPOTS.size():
		var player: Node = main.get_node("Player")
		player.set("zoom", float(SPOTS[index][5]))
		player.set_physics_process(false)   # hold the camera where it was put
	if frame == started + 150 and index < SPOTS.size():
		tree.snap(SPOTS[index][0])
		main.get_node("Player").set_physics_process(true)
		index += 1
		started = frame + 5
	return index >= SPOTS.size()
