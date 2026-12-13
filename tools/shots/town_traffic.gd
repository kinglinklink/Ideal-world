extends RefCounted
## Town traffic (Build 58): a junction with traffic lights in Polson by day,
## the same at night with the cars' lamps lit, and a stop sign.

const Origin = preload("res://scripts/origin.gd")
const Traffic = preload("res://scripts/traffic.gd")

var eye: Camera3D = null
var light_at := Vector3.ZERO
var light_way := Vector3.FORWARD
var stop_at := Vector3.ZERO
var stop_way := Vector3.FORWARD
var found := false


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	var terrain: Node = main.get_node("Terrain")
	var town: Node3D = main.get_node("TownTraffic")
	if frame == 5:
		main.get_node("Menus").start_game()
		main.get_node("Weather").set_mode("clear")
		main.get_node("Player").damage_enabled = false
		main.get_node("Daylight").set_time(0.12)
		Traffic.enabled = true
	if frame == 8:
		var spot := Vector3(4350.0, 0.0, 17660.0)
		spot.y = terrain.height_at(spot.x, spot.z) + 1.0
		main._controller.respawn(Origin.to_world(spot), 0.0)
	if frame > 8 and not found and not town.juncs.is_empty():
		found = true
		var here: Vector3 = Origin.to_map(main.get_node("Player").global_position)
		var best_light := INF
		var best_stop := INF
		for j in town.juncs.size():
			var junc: Dictionary = town.juncs[j]
			var at: Vector3 = junc["at"]
			var d := Vector2(at.x - here.x, at.z - here.z).length()
			if str(junc.get("control", "")) == "light" and d < best_light:
				best_light = d
				light_at = at
				for key in junc["arrivals"]:
					light_way = junc["arrivals"][key][0]
			if str(junc.get("control", "")) == "stop" and bool(town.segs[int((junc["ends"] as Array)[0][0])]["core"]) and d < best_stop:
				best_stop = d
				stop_at = at
				for key in junc["stops"]:
					stop_way = junc["arrivals"][key][0]
		# Stand by the lights, so the cars there are real.
		main._controller.respawn(Origin.to_world(light_at - light_way * 25.0 + Vector3(6.0, 1.0, 0.0)), 0.0)
	if frame >= 20:
		if eye == null:
			for layer in main.find_children("*", "CanvasLayer", true, false):
				(layer as CanvasLayer).visible = false
			eye = Camera3D.new()
			eye.far = 6000.0
			main.add_child(eye)
		var target := light_at if frame < 270 else stop_at
		var way := light_way if frame < 270 else stop_way
		var right := Vector3(-way.z, 0.0, way.x)
		var ground := Origin.to_world(target)
		if frame < 270:
			eye.global_position = ground - way * 30.0 - right * 8.0 + Vector3(0.0, 22.0, 0.0)
		else:
			eye.global_position = ground - way * 18.0 + right * 5.0 + Vector3(0.0, 7.0, 0.0)
		eye.look_at(ground + Vector3(0.0, 1.5, 0.0), Vector3.UP)
		eye.current = true
	if frame == 262 and found:
		main._controller.respawn(Origin.to_world(stop_at - stop_way * 20.0 + Vector3(5.0, 1.0, 0.0)), 0.0)
	if frame == 150:
		tree.snap("town_lights_day")
	if frame == 152:
		main.get_node("Daylight").set_time(0.75)
	if frame == 260:
		tree.snap("town_lights_night")
	if frame == 264:
		main.get_node("Daylight").set_time(0.12)
	if frame == 380:
		tree.snap("town_stop_sign")
	return frame > 382
