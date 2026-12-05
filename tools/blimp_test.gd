extends SceneTree
## Headless test of the blimps: they come up round you, cruise at their
## heights, can be hit, come down burning when shot down, are replaced, and
## go away when switched off.
##     godot --headless --path . -s tools/blimp_test.gd

const Origin = preload("res://scripts/origin.gd")
const Units = preload("res://scripts/units.gd")
const Blimps = preload("res://scripts/blimps.gd")

var main: Node = null
var frame := 0
var start := -1
var stage := 0
var victim := -1
var victim_body: Node3D = null
var next_print := 0.0
var last_at := {}


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _seconds() -> float:
	return float(Engine.get_physics_frames() - start) / 240.0


func _report(blimps: Node, label: String) -> void:
	var player: Node3D = main.get_node("Player")
	var terrain: Node = main.get_node("Terrain")
	print("BLIMP: %s: %d flying, %d in all, %d air targets" % [label, blimps.blimp_count(), blimps._blimps.size(),
			blimps.air_targets().size()])
	for item in blimps._blimps:
		var at: Vector3 = item["at"]
		var ground: float = maxf(terrain.height_at(at.x, at.z), -20.4)
		var here := Origin.to_map(player.global_position)
		var moved := -1.0
		if last_at.has(int(item["id"])):
			moved = (last_at[int(item["id"])] as Vector3).distance_to(at)
		last_at[int(item["id"])] = at
		print("BLIMP:   #%d %-7s %5.0f m above the ground, %5.0f m away, hp %5.0f%s, moved %.0f m" % [int(item["id"]),
				item["kind"], at.y - ground, Vector2(at.x, at.z).distance_to(Vector2(here.x, here.z)),
				float(item["health"]), " FALLING" if bool(item["falling"]) else "", moved])


func _process(_delta: float) -> bool:
	frame += 1
	var blimps: Node = main.get_node("Blimps")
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
			if t >= 12.0:
				_report(blimps, "after 12 s")
				stage = 1
		1:
			if t >= 22.0:
				_report(blimps, "after 22 s")
				# Can a bullet's ray hit one?
				var first: Dictionary = blimps._blimps[0]
				var body: Node3D = first["body"]
				var query := PhysicsRayQueryParameters3D.create(body.global_position + Vector3(0, 60, 0),
						body.global_position, Units.LAYER_WORLD | Units.LAYER_BODIES)
				var hit := main.get_viewport().world_3d.direct_space_state.intersect_ray(query)
				print("BLIMP: a ray from above hits it: ", not hit.is_empty() and hit["collider"] == body,
						" (structure meta ", body.has_meta("structure"), ")")
				# Machine gun rounds, then a missile's blast.
				for i in 100:
					main.get_node("Combat")._damage_structure(body, 0, 4.0)
				print("BLIMP: after 100 rounds: hp %.0f of %.0f" % [float(first["health"]), float(Blimps.KINDS[first["kind"]][3])])
				var target: Dictionary = blimps.air_target(int(first["id"]))
				var near_skin: Vector3 = body.global_position + Vector3(0, float(target["radius"]) + 15.0, 0)
				print("BLIMP: 15 m above its skin: %.1f m from the skin" % Blimps.surface_distance(target, near_skin))
				blimps.blast(near_skin, 40.0, 40000.0)
				victim = int(first["id"])
				victim_body = body
				print("BLIMP: after a 40 m blast 15 m off: hp %.0f, falling %s, waiting %.0f s" % [float(first["health"]),
						first["falling"], blimps._waiting])
				print("BLIMP: still a target: ", not blimps.air_target(victim).is_empty())
				next_print = t
				stage = 2
		2:
			var found := false
			for item in blimps._blimps:
				if int(item["id"]) == victim:
					found = true
					if t >= next_print:
						next_print = t + 3.0
						var at: Vector3 = item["at"]
						var ground: float = maxf(main.get_node("Terrain").height_at(at.x, at.z), -20.4)
						print("BLIMP:   falling: %4.0f m above the ground, sinking %.1f m/s, pitch %.0f°" % [at.y - ground,
								-(item["velocity"] as Vector3).y, rad_to_deg(float(item["pitch"]))])
			if not found:
				print("BLIMP: crashed and gone after %.1f s; body freed %s" % [t - 22.0, not is_instance_valid(victim_body)])
				_report(blimps, "now")
				blimps._waiting = 1.0
				next_print = t
				stage = 3
			elif t > 22.0 + 150.0:
				print("BLIMP: FAIL: still falling after 150 s")
				return true
		3:
			if blimps.blimp_count() >= Blimps.MAX_BLIMPS:
				print("BLIMP: replaced %.1f s after the wait ran out: %d flying" % [t - next_print - 1.0, blimps.blimp_count()])
				Blimps.enabled = false
				next_print = t + 3.0
				stage = 4
			elif fmod(t, 5.0) < 0.02:
				print("BLIMP:   waiting for a replacement: %d flying" % blimps.blimp_count())
		4:
			if t >= next_print:
				print("BLIMP: switched off: %d left" % blimps._blimps.size())
				Blimps.enabled = true
				next_print = t + 12.0
				stage = 5
		5:
			if t >= next_print:
				print("BLIMP: switched on again: %d flying" % blimps.blimp_count())
				return true
	return false
