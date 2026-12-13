extends RefCounted
## Build 56: the ground at each texture quality, Low, Medium and High, from
## the same spots: close grass, a runway, and a mountainside.

const Origin = preload("res://scripts/origin.gd")
const Settings = preload("res://scripts/settings.gd")

## [name, map x, map z, height above ground, heading, camera zoom]
## The cliff spot is found when the plan starts: the steepest ground near
## the Swan Range, seen from 300 m off.
var SPOTS := [
	["grass", -520.0, 900.0, 2.0, 0.0, 6.0],
	["runway", -303.0, 781.0, 3.0, 0.0, 14.0],
	["cliff", 30000.0, -4000.0, 0.0, 0.0, 30.0],
]
const LEVELS := ["low", "medium", "high"]

var index := 0
var level := 0
var started := 0


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	if frame == 5:
		main.get_node("Menus").start_game()
		started = 20
	if index >= SPOTS.size():
		return true
	var spot: Array = SPOTS[index]
	if frame == started and level == 0 and spot[0] == "cliff":
		_find_cliff(main.get_node("Terrain"), spot)
	if frame == started and level == 0:
		var terrain: Node = main.get_node("Terrain")
		var x: float = spot[1]
		var z: float = spot[2]
		main._controller.respawn(Origin.to_world(Vector3(x, terrain.height_at(x, z) + float(spot[3]), z)), float(spot[4]))
	if frame == started + 2 and level == 0:
		var player: Node = main.get_node("Player")
		player.set("zoom", float(spot[5]))
		player.set_physics_process(false)
	if frame == started + 100 + level * 20 - 5:
		var panel: Node = main.get_node("Menus").settings_panel
		panel.values["texture_quality"] = LEVELS[level]
		panel.values["sky"] = "day"
		panel.call("_commit")
	if frame == started + 100 + level * 20:
		tree.snap("tex_%s_%s" % [spot[0], LEVELS[level]])
		level += 1
		if level >= LEVELS.size():
			level = 0
			index += 1
			started = frame + 5
			main.get_node("Player").set_physics_process(true)
	return false


func _find_cliff(terrain: Node, spot: Array) -> void:
	var best := 0.0
	var at := Vector2(spot[1], spot[2])
	var centre := at
	for i in range(-30, 31):
		for j in range(-30, 31):
			var x := centre.x + i * 100.0
			var z := centre.y + j * 100.0
			var drop: float = absf(terrain.height_at(x + 20.0, z) - terrain.height_at(x - 20.0, z)) \
					+ absf(terrain.height_at(x, z + 20.0) - terrain.height_at(x, z - 20.0))
			if drop > best:
				best = drop
				at = Vector2(x, z)
	# Stand off 300 m downhill, looking back up at it.
	var gx: float = terrain.height_at(at.x + 20.0, at.y) - terrain.height_at(at.x - 20.0, at.y)
	var gz: float = terrain.height_at(at.x, at.y + 20.0) - terrain.height_at(at.x, at.y - 20.0)
	var downhill := -Vector2(gx, gz).normalized()
	var stand := at + downhill * 300.0
	spot[1] = stand.x
	spot[2] = stand.y
	spot[3] = maxf(terrain.height_at(at.x, at.y) - terrain.height_at(stand.x, stand.y), 0.0) * 0.5 + 20.0
	# Heading: the player faces -Z turned by the heading.
	var look := -downhill
	spot[4] = atan2(-look.x, -look.y)
	print("SHOT: cliff at ", at, " drop ", best)
