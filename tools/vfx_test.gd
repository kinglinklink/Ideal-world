extends SceneTree
## Tests for Build 65's effects (vfx.gd, overhaul package 6):
##     godot --headless --path . -s tools/vfx_test.gd
## The pools stay inside each effects level's particle budget and caps, a
## burst of hundreds of hits, muzzle flashes and blasts never makes more
## emitters, lights, craters or tyre marks than the level allows, Low has
## none of the new extras, nothing the effects make can touch the physics,
## jets show an afterburner at full throttle and a contrail high up, a
## rocket's trail stays in the air after it burns out, and the physics rate
## never changes. Prints VFX: FAIL lines and VFX: N failures.

const Vfx = preload("res://scripts/vfx.gd")
const Settings = preload("res://scripts/settings.gd")
const Origin = preload("res://scripts/origin.gd")
const MapInfo = preload("res://scripts/map_info.gd")

var main: Node
var frame := 0
var failures := 0
var fx: Node3D
var flame_low: Node3D
var flame_high: Node3D
var trail: GPUParticles3D


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _check(ok: bool, what: String) -> void:
	if ok:
		print("VFX: ok   %s" % what)
	else:
		failures += 1
		print("VFX: FAIL %s" % what)


func _pool_sizes() -> Dictionary:
	var sizes := {}
	var pools: Dictionary = fx.get("_pools")
	for kind in pools:
		sizes[kind] = (pools[kind] as Array).size()
	return sizes


func _within_caps(what: String) -> void:
	var sizes := _pool_sizes()
	var over: Array = []
	for kind in sizes:
		if int(sizes[kind]) > int(Vfx.POOLS[kind][Vfx.level]):
			over.append("%s %d" % [kind, sizes[kind]])
	_check(over.is_empty(), "%s: every pool within its cap %s" % [what, str(over)])
	_check((fx.get("_lights") as Array).size() <= int(Vfx.LIGHTS[Vfx.level]),
			"%s: lights %d of at most %d" % [what, (fx.get("_lights") as Array).size(), Vfx.LIGHTS[Vfx.level]])
	_check((fx.get("_craters") as Array).size() <= int(Vfx.CRATERS[Vfx.level]),
			"%s: craters %d of at most %d" % [what, (fx.get("_craters") as Array).size(), Vfx.CRATERS[Vfx.level]])
	var live := 0
	for kind in fx.get("_pools"):
		for node in fx.get("_pools")[kind]:
			live += (node as GPUParticles3D).amount
	_check(live <= int(Vfx.BUDGET[Vfx.level]), "%s: %d pooled particles, budget %d" % [what, live, Vfx.BUDGET[Vfx.level]])


func _storm() -> void:
	var at := Vector3(0.0, 40.0, 0.0)
	for i in 300:
		var spot := at + Vector3(randf_range(-30, 30), randf_range(-5, 5), randf_range(-30, 30))
		Vfx.impact(main, spot, Vector3.UP, ["metal", "wood", "ground", "water", "other"][i % 5], randf_range(0.5, 3.0))
		Vfx.muzzle(main, "gun%d" % (i % 40), spot, Vector3.FORWARD, 0.05, i % 2 == 0)
		if i % 10 == 0:
			Vfx.explosion(main, spot, randf_range(1.0, 12.0))
	# A salvo of thirty missiles' blasts at once.
	for i in 30:
		Vfx.explosion(main, at + Vector3(i * 3.0, 0.0, 0.0), 4.0)


func _process(_delta: float) -> bool:
	frame += 1
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame == 20:
		# The budget on paper, per level.
		for i in 3:
			_check(Vfx.pool_budget(i) <= int(Vfx.BUDGET[i]),
					"%s: pools can hold %d particles, budget %d" % [Vfx.LEVELS[i], Vfx.pool_budget(i), Vfx.BUDGET[i]])
		var on_low: Array = []
		for kind in Vfx.POOLS:
			if int(Vfx.POOLS[kind][0]) != 0:
				on_low.append(kind)
		_check(on_low.is_empty(), "low effects: none of the new pooled effects %s" % str(on_low))
		_check(int(Vfx.LIGHTS[0]) == 0 and int(Vfx.SKIDS[0]) == 0 and int(Vfx.CRATERS[0]) == 0,
				"low effects: no flash lights, tyre marks or craters")
		_check(str(Settings.PRESETS["low"]["effects"]) == "low", "the Low preset has low effects")
		_check(Vfx.surface_of("steel", Vector3.ZERO, false, main) == "metal", "steel is metal")
		_check(Vfx.surface_of("oak", Vector3.ZERO, false, main) == "wood", "oak is wood")
		_check(Vfx.surface_of("rubber", Vector3.ZERO, false, main) == "other", "rubber is other")
		_check(Vfx.surface_of("", Vector3(0.0, 100.0, 0.0), true, main) == "ground", "the ground away from the lake is ground")
		Vfx.set_level("high")
		Vfx.flash(main, Vector3(0.0, 30.0, 0.0), 1.0)
		fx = Vfx.get_node_for(main)
		_check(fx != null and fx.get_parent() == main, "one Vfx node, in the main scene (so origin shifts move it)")
		_storm()
	if frame == 24:
		_within_caps("high, 300 hits and 60 blasts")
		var craters := (fx.get("_craters") as Array).size()
		var ground: Node = main.get_node("Terrain")
		Vfx.explosion(main, Origin.to_world(Vector3(-80.0, ground.height_at(-80.0, -70.0) + 1.0, -70.0)), 4.0)
		_check((fx.get("_craters") as Array).size() == craters + 1, "a blast on the ground leaves a crater")
		var stats: Dictionary = fx.get("stats")
		_check(int(stats["impacts"]) >= 300 and int(stats["explosions"]) >= 60, "every hit and blast was drawn (%s)" % str(stats))
		# Nothing here can push anything.
		var bodies: Array = []
		for node in fx.find_children("*", "CollisionObject3D", true, false):
			bodies.append(node.name)
		_check(bodies.is_empty(), "no collision bodies among the effects %s" % str(bodies))
		# Jets: afterburner at full throttle, contrails up high.
		flame_low = MeshInstance3D.new()
		flame_high = MeshInstance3D.new()
		main.add_child(flame_low)
		main.add_child(flame_high)
		flame_low.global_position = Origin.to_world(Vector3(0.0, 1000.0, 0.0))
		flame_high.global_position = Origin.to_world(Vector3(0.0, 9000.0 - MapInfo.BASE_ELEVATION, 0.0))
		Vfx.jet_exhaust(flame_low, 1.0)
		Vfx.jet_exhaust(flame_high, 0.5)
		var burner: Node3D = flame_low.get_node_or_null("Burner")
		_check(burner != null and burner.visible, "full throttle: afterburner cone and shock diamonds")
		_check(not (flame_high.get_node("Burner") as Node3D).visible, "half throttle: no afterburner")
		_check(flame_low.get_node_or_null("Contrail") == null, "no contrail low down")
		var contrail: GPUParticles3D = flame_high.get_node_or_null("Contrail")
		_check(contrail != null and contrail.emitting, "a contrail above 8,000 m")
		# A rocket's trail stays when it burns out.
		trail = Vfx.add_rocket_trail(flame_low, 0.4)
		_check(trail.lifetime >= 5.0 and trail.lifetime <= 10.0, "a rocket trail lasts %.0f s" % trail.lifetime)
		Vfx.release_trail(trail)
		_check(is_instance_valid(trail) and trail.get_parent() == fx and not trail.emitting,
				"burnt out: the trail stays in the air, no longer growing")
	if frame == 30:
		Vfx.set_level("medium")
		_within_caps("medium, after turning down")
		_storm()
	if frame == 34:
		_within_caps("medium, 300 hits and 60 blasts")
		Vfx.set_level("low")
		_storm()
	if frame == 38:
		_within_caps("low, 300 hits and 60 blasts")
		_check(_pool_sizes().values().all(func(n: Variant) -> bool: return int(n) == 0), "low: every pool empty %s" % str(_pool_sizes()))
		var burner: Node3D = flame_low.get_node("Burner")
		Vfx.jet_exhaust(flame_low, 1.0)
		_check(not burner.visible, "low effects: no afterburner cone")
		_check(Engine.physics_ticks_per_second == int(ProjectSettings.get_setting("physics/common/physics_ticks_per_second")), "physics still the project's physics rate")
		Vfx.set_level("high")
		print("VFX: %d failures" % failures)
		return true
	return false
