extends RefCounted
## The police helicopter's spotlight at night over Polson, and a roadblock
## by day (Build 53).

const Origin = preload("res://scripts/origin.gd")
const EnemyFire = preload("res://scripts/enemy_fire.gd")

var eye: Camera3D = null
var you := Vector3.ZERO
var block := Vector2.ZERO
var block_way := Vector2.RIGHT


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	var terrain: Node = main.get_node("Terrain")
	var police: Node = main.get_node("PolicePlus")
	var wanted: Node = main.get_node("Wanted")
	if frame == 5:
		main.get_node("Menus").start_game()
		main.get_node("Weather").set_mode("clear")
		main.get_node("Player").damage_enabled = false
	if frame == 8:
		var town: Dictionary = (terrain.world.get("town_names", []) as Array)[0]
		var at: Array = town["at"]
		var spot := Vector2(float(at[0]) + 60.0, float(at[1]) + 40.0)
		# Onto a road, for the roadblock and a clear view.
		var best := INF
		for item in terrain.towns.road_lines_near(spot, 400.0, 3):
			var line: PackedVector2Array = item
			for index in range(1, line.size() - 1):
				var d := line[index].distance_to(spot)
				if d < best:
					best = d
					block = line[index]
					block_way = (line[index + 1] - line[index - 1]).normalized()
		you = Vector3(block.x - block_way.x * 60.0, terrain.height_at(block.x - block_way.x * 60.0, block.y - block_way.y * 60.0) + 1.0,
				block.y - block_way.y * 60.0)
		main.get_node("Player").global_position = Origin.to_world(you) + Vector3(8.0, 0.0, 8.0)
		EnemyFire.test_target = {"position": you, "velocity": Vector3.ZERO, "airborne": false, "radius": 4.0}
		main.get_node("Daylight").set_time(0.75)
	if frame == 30:
		wanted.raise_to(3, "civil", you, "shot")
		police._add_heli(Vector2(you.x, you.z))
		var h: Dictionary = police.heli
		h["at"] = you + Vector3(140.0, 110.0, 60.0)
	if frame >= 30 and frame < 400:
		if eye == null:
			eye = Camera3D.new()
			eye.far = 20000.0
			main.add_child(eye)
		var h: Dictionary = police.heli
		var heli_at: Vector3 = Origin.to_world(h["at"]) if not h.is_empty() else Origin.to_world(you + Vector3(0, 110, 0))
		var ground := Origin.to_world(you)
		eye.global_position = ground + (ground - heli_at).normalized() * Vector3(1, 0, 1) * 90.0 + Vector3(0.0, 25.0, 0.0)
		eye.look_at(ground.lerp(heli_at, 0.45), Vector3.UP)
		eye.current = true
	if frame == 360:
		tree.snap("police_heli")
	if frame == 362:
		main.get_node("Daylight").set_time(0.3)
		police.place_block(block, block_way)
	if frame >= 362:
		var centre := Origin.to_world(Vector3(block.x, terrain.height_at(block.x, block.y), block.y))
		eye.global_position = centre + Vector3(block_way.x, 0.0, block_way.y) * -32.0 + Vector3(10.0, 7.0, 4.0)
		eye.look_at(centre + Vector3(0.0, 1.0, 0.0), Vector3.UP)
		eye.current = true
	if frame == 560:
		tree.snap("roadblock")
		return true
	return false
