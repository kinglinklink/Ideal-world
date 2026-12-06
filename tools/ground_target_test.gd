extends SceneTree
## Headless test of the ground targets: sites come up round you on dry
## ground away from the towns, their vehicles drive about following the
## ground, a seeker set to ground targets locks them, guns and blasts wear
## them down, a knocked-out site is replaced, and they go when switched off.
##     godot --headless --path . -s tools/ground_target_test.gd

const Origin = preload("res://scripts/origin.gd")
const Units = preload("res://scripts/units.gd")
const MapInfo = preload("res://scripts/map_info.gd")
const GroundTargets = preload("res://scripts/ground_targets.gd")

var main: Node = null
var frame := 0
var start := -1
var stage := 0
var next_print := 0.0
var last_at := {}
var wiped := -1


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _seconds() -> float:
	return float(Engine.get_physics_frames() - start) / 240.0


func _report(targets: Node, label: String) -> void:
	var player: Node3D = main.get_node("Player")
	var terrain: Node = main.get_node("Terrain")
	var here := Origin.to_map(player.global_position)
	print("GROUND: %s: %d sites, %d standing, %d in all, %d targets" % [label, targets._sites.size(),
			targets.vehicle_count(), targets._vehicles.size(), targets.ground_targets().size()])
	for site in targets._sites:
		var centre: Vector2 = site["centre"]
		var nearest := INF
		for item in terrain.world.get("town_names", []):
			nearest = minf(nearest, centre.distance_to(Vector2(float(item["at"][0]), float(item["at"][1]))))
		print("GROUND:   site #%d %5.0f m away, %d standing, nearest town %5.0f m, ground %.0f m" % [int(site["id"]),
				centre.distance_to(Vector2(here.x, here.z)), int(site["alive"]), nearest,
				terrain.height_at(centre.x, centre.y)])
	for item in targets._vehicles:
		var at: Vector3 = item["at"]
		var ground: float = terrain.height_at(at.x, at.z)
		var moved := -1.0
		if last_at.has(int(item["id"])):
			moved = (last_at[int(item["id"])] as Vector3).distance_to(at)
		last_at[int(item["id"])] = at
		var body: Node3D = item["body"]
		var tilt := rad_to_deg(body.global_transform.basis.y.angle_to(Vector3.UP))
		print("GROUND:     #%d %-8s site %d  %.2f m off the ground, lake %s, tilt %4.1f°, speed %.1f, hp %5.0f%s, moved %.0f m" % [
				int(item["id"]), item["kind"], int(item["site"]), at.y - ground, terrain.is_lake(at.x, at.z), tilt,
				float(item["speed"]), float(item["health"]), " DEAD" if bool(item["dead"]) else "", moved])


func _process(_delta: float) -> bool:
	frame += 1
	var targets: Node = main.get_node("GroundTargets")
	if frame == 5:
		main.get_node("Menus").start_game()
		main.get_node("Player").damage_enabled = false
		start = Engine.get_physics_frames()
		return false
	if start < 0:
		return false
	var t := _seconds()
	match stage:
		0:
			if t >= 10.0:
				_report(targets, "after 10 s")
				stage = 1
		1:
			if t >= 30.0:
				_report(targets, "after 30 s")
				var first: Dictionary = targets._vehicles[0]
				var body: Node3D = first["body"]
				var query := PhysicsRayQueryParameters3D.create(body.global_position + Vector3(0, 40, 0),
						body.global_position + Vector3(0, 0.5, 0), Units.LAYER_WORLD | Units.LAYER_BODIES)
				var hit := main.get_viewport().world_3d.direct_space_state.intersect_ray(query)
				print("GROUND: a ray from above hits it: ", not hit.is_empty() and hit["collider"] == body)
				for i in 100:
					main.get_node("Combat")._damage_structure(body, 0, 4.0)
				print("GROUND: after 100 rounds: hp %.0f of %.0f" % [float(first["health"]),
						float(GroundTargets.KINDS[first["kind"]][4])])
				stage = 2
		2:
			# A seeker set to look for ground targets, pointed down at the
			# first site from 1 km up, through logic's own target lists.
			var logic: Node = main.get_node("Logic")
			var list: Array = logic._targets(true)
			var air: Array = logic._targets(false)
			print("GROUND: logic sees %d ground targets and %d air targets" % [list.size(), air.size()])
			var site: Dictionary = targets._sites[0]
			var centre: Vector2 = site["centre"]
			var above := Origin.to_world(Vector3(centre.x, main.get_node("Terrain").height_at(centre.x, centre.y) + 1000.0, centre.y))
			var best := -1
			var best_angle := INF
			for item in list:
				var angle: float = logic._off_nose(Vector3.DOWN, above, item)
				if angle < best_angle:
					best_angle = angle
					best = int(item["id"])
			print("GROUND: from 1 km above the site, straight down: nearest %d, %.1f° off" % [best, rad_to_deg(best_angle)])
			# A 500 m blast in the middle of the site.
			var ground_y: float = main.get_node("Terrain").height_at(centre.x, centre.y)
			wiped = int(site["id"])
			targets.blast(Origin.to_world(Vector3(centre.x, ground_y + 2.0, centre.y)), 500.0, 500000.0)
			_report(targets, "after a 500 m blast in site #%d" % wiped)
			print("GROUND: waiting %.0f s before a new site" % targets._waiting)
			next_print = t
			stage = 3
		3:
			if t >= next_print + 5.0:
				_report(targets, "5 s later (wrecks)")
				targets._waiting = 0.0
				for site in targets._sites:
					if int(site["id"]) == wiped:
						site["wiped_at"] = -1000.0
				next_print = t
				stage = 4
		4:
			if t >= next_print + 6.0:
				var still := false
				for site in targets._sites:
					still = still or int(site["id"]) == wiped
				print("GROUND: wiped-out site cleared: ", not still)
				_report(targets, "with a new site")
				GroundTargets.enabled = false
				next_print = t
				stage = 5
		5:
			if t >= next_print + 3.0:
				print("GROUND: switched off: %d sites, %d vehicles" % [targets._sites.size(), targets._vehicles.size()])
				return true
	return false
