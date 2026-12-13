extends RefCounted
## A sedan runs into the back of a parked one at 25 m/s on the Wild Horse
## Island runway (Build 48): the striker's front and the parked car's back
## break; the rest of both holds.

const Origin = preload("res://scripts/origin.gd")
const Traffic = preload("res://scripts/traffic.gd")
const Units = preload("res://scripts/units.gd")

var along := Vector3.ZERO
var spot := Vector3.ZERO
var striker: Node


func _car(main: Node, at: Vector3, nose: Vector3) -> Node:
	var traffic: Node = main.get_node("Traffic")
	var kit: RefCounted = traffic._kit
	var frame_node: Node3D = kit.frame_for("sedan", Color(0.75, 0.1, 0.1), Transform3D(Basis.looking_at(nose, Vector3.UP), at + Vector3.UP * 0.6))
	traffic.add_child(frame_node)
	var car: Node = main.get_node("Fleet").spawn_traffic(frame_node)
	traffic.remove_child(frame_node)
	frame_node.free()
	return car


func step(main: Node, frame: int, tree: SceneTree) -> bool:
	if frame == 5:
		main.get_node("Menus").start_game()
		main.get_node("Weather").set_mode("clear")
		Traffic.enabled = false
		main.get_node("Player").damage_enabled = false
	if frame == 10:
		var terrain: Node = main.get_node("Terrain")
		var runway: Dictionary = terrain.world["runways"][0]
		var centre: Array = runway["centre"]
		var heading := deg_to_rad(float(runway["heading"]))
		along = Vector3(sin(heading), 0.0, -cos(heading))
		var x := float(centre[0])
		var z := float(centre[1])
		spot = Origin.to_world(Vector3(x, 0.0, z))
		var space: PhysicsDirectSpaceState3D = (main as Node3D).get_world_3d().direct_space_state
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(spot + Vector3.UP * 500.0, spot + Vector3.DOWN * 500.0))
		spot.y = float((hit["position"] as Vector3).y) if not hit.is_empty() else spot.y
		_car(main, spot, along)
		striker = _car(main, spot - along * 14.0, along)
		var side := along.cross(Vector3.UP).normalized()
		var eye := Origin.to_map(spot + side * 9.0 + along * 4.0)
		main._controller.respawn(Origin.to_world(eye + Vector3(0, 1.0, 0)), heading + PI * 0.5 - 0.35)
	if frame == 13:
		main.get_node("Player").set_physics_process(false)
	if frame == 40:
		var speed := along * 25.0
		for item in striker.all_bodies():
			var body := item as RigidBody3D
			body.linear_velocity = speed
			for piece in striker._body_pieces.get(body, []):
				var record: Dictionary = striker.record_of(striker._uid_of(piece))
				if str(record.get("type", "")) == "wheel":
					var size: Vector3 = Units.to_metres(record["size"])
					body.angular_velocity = Vector3.UP.cross(speed) / (maxf(size.x, maxf(size.y, size.z)) * 0.5)
					break
		striker._speed_history.clear()
	if frame == 140:
		tree.snap("crash_rear_end")
	return frame > 142
