extends Node3D
## Smarter police (Build 53), on top of the police cars in ground_targets.gd
## and the wanted system in wanted.gd:
##
## Road chases. A police car chasing you from farther than ground_targets'
## ROAD_CHASE follows the roads: road_goal() plans a route along the town
## and country roads (towns.gd's road_lines_near) and hands back the next
## point on it. The road network round the chase is read once into a graph
## and kept while the chase stays inside it; a route is planned at most once
## a tick for all the cars together, and again every REPLAN s or when you
## have moved on.
##
## Roadblocks. From wanted level BLOCK_LEVEL, while you drive, two police
## cars park across a road BLOCK_AHEAD m ahead of where you are going, with
## striped barriers at the road's edges. At most BLOCK_MAX at a time; each
## goes once you are BLOCK_DROP m from it or nobody is after you.
##
## The helicopter. From wanted level HELI_LEVEL a police helicopter comes
## in from HELI_FROM m off, circles over you (or where you were last seen)
## at HELI_HEIGHT m and watches: it sees far, and is a unit of the wanted
## system's like any car. At night a spotlight follows you. It flies off when
## the level drops below HELI_LEVEL, and can be shot down (a crime against
## the police).
##
## Nothing here runs while nobody is after you: the timers check the level
## every couple of seconds, and the helicopter and roadblocks only exist
## while they are needed.

const Origin = preload("res://scripts/origin.gd")
const MapInfo = preload("res://scripts/map_info.gd")
const Units = preload("res://scripts/units.gd")
const Wanted = preload("res://scripts/wanted.gd")
const Sound = preload("res://scripts/sound.gd")

static var enabled := true

var terrain: Node = null          # terrain.gd: heights, and towns.gd for the roads
var sites: Node = null            # ground_targets.gd: the police cars
var wanted: Node = null           # wanted.gd
var fire: Node = null             # enemy_fire.gd: target()
var daylight: Node = null         # daylight.gd: night for the spotlight

# --- Roads --------------------------------------------------------------------------------

const SNAP := 2.0              # m: road points this close are one junction
const GRAPH_MARGIN := 700.0    # m round a chase that the graph reaches
const GRAPH_MAX := 2600.0      # m: the farthest the graph reaches from its middle
const PLAN_REACH := 3000.0     # m: a longer chase plans this far along the way
const REPLAN := 5.0            # s between plans for one car
const MOVED := 150.0           # m you move before a car plans again
const REACHED := 18.0          # m from a route point that counts as there
const MAX_SNAP := 220.0        # m: a car or a goal farther than this from a road goes straight

var stats := {"plans": 0, "routed": 0, "graphs": 0, "graph_ms": 0.0, "nodes": 0, "blocks": 0, "helis": 0}
var _graph: Dictionary = {}    # {"centre", "radius", "points" PackedVector2Array, "links" Array of PackedInt32Array}
var _plans_left := 1
var _clock := 0.0

# --- Roadblocks ---------------------------------------------------------------------------

const BLOCK_LEVEL := 2
const BLOCK_MAX := 2
const BLOCK_GAP := 20.0        # s between new roadblocks
const BLOCK_AHEAD := [450.0, 1300.0]
const BLOCK_DROP := 3000.0
var _blocks: Array = []        # {"site", "at" (map Vector2), "node"}
var _block_wait := 6.0
var _timer := 0.0

# --- Helicopter ---------------------------------------------------------------------------

const HELI_LEVEL := 3
const HELI_FROM := 3200.0
const HELI_HEIGHT := 110.0     # m over the ground where it circles
const HELI_ORBIT := 170.0      # m round you
const HELI_SPEED := 70.0       # m/s
const HELI_ACCEL := 9.0
const HELI_HP := 450.0
const HELI_GONE := 4500.0      # m off once it leaves: then it is gone
var heli: Dictionary = {}
var _heli_count := 0


func setup() -> void:
	add_to_group("police_plus")


func _physics_process(delta: float) -> void:
	_clock += delta
	_plans_left = 1
	_timer -= delta
	if _timer <= 0.0:
		_timer = 2.0
		_think(2.0)
	if not heli.is_empty():
		_fly(delta)


## Every couple of seconds: roadblocks and the helicopter come and go.
func _think(step: float) -> void:
	var on := enabled and Wanted.enabled and wanted != null and sites != null
	var level: int = int(wanted.level) if on else 0
	var police: bool = on and level > 0 and bool(wanted.class_active("police"))
	var you := Vector2.INF
	if on:
		var focus: Vector3 = wanted.focus()
		you = Vector2(focus.x, focus.z)
	# Roadblocks.
	for index in range(_blocks.size() - 1, -1, -1):
		var block: Dictionary = _blocks[index]
		var gone: bool = int(sites.site_alive(int(block["site"]))) <= 0 if sites != null else true
		if not police or level < BLOCK_LEVEL or gone or (block["at"] as Vector2).distance_to(you) > BLOCK_DROP:
			_drop_block(index)
	_block_wait -= step
	if police and level >= BLOCK_LEVEL and _blocks.size() < BLOCK_MAX and _block_wait <= 0.0 \
			and str(wanted.mode()) == "ground":
		_block_wait = BLOCK_GAP
		_add_block()
	elif not police or level < BLOCK_LEVEL:
		_block_wait = minf(_block_wait, 6.0)
	# The helicopter.
	if heli.is_empty() and police and level >= HELI_LEVEL:
		_add_heli(you)
	elif not heli.is_empty() and (not police or level < HELI_LEVEL):
		heli["leaving"] = true


# --- Road chases -----------------------------------------------------------------------------

## For ground_targets.gd: where a police car at `flat` chasing toward
## `target` (map) should head now: the next point of its road route, or the
## target itself if there is no road to follow.
func road_goal(vehicle: Dictionary, flat: Vector2, target: Vector2) -> Vector2:
	if not enabled or terrain == null or terrain.get("towns") == null:
		return target
	var path: PackedVector2Array = vehicle.get("road_path", PackedVector2Array())
	var planned_for: Vector2 = vehicle.get("road_for", Vector2.INF)
	var age := _clock - float(vehicle.get("road_time", -1.0e9))
	if (path.is_empty() and age > 1.0) or planned_for.distance_to(target) > MOVED or age > REPLAN:
		if _plans_left > 0:
			_plans_left -= 1
			path = plan(flat, target)
			vehicle["road_path"] = path
			vehicle["road_for"] = target
			vehicle["road_time"] = _clock
			vehicle["road_at"] = 0
	if path.is_empty():
		return target
	var index := int(vehicle.get("road_at", 0))
	# On to the farthest of the next few points it is already at or past.
	var best := index
	for ahead in range(index, mini(index + 6, path.size())):
		if flat.distance_to(path[ahead]) < REACHED:
			best = ahead + 1
	index = best
	vehicle["road_at"] = index
	if index >= path.size():
		return target
	return path[index]


## A route along the roads from `from` to `to` (map), as map points, or
## empty if either end is off the roads or they don't join.
func plan(from: Vector2, to: Vector2) -> PackedVector2Array:
	stats["plans"] = int(stats["plans"]) + 1
	if from.distance_to(to) > PLAN_REACH:
		to = from + (to - from).normalized() * PLAN_REACH
	var middle := (from + to) * 0.5
	var radius := minf(from.distance_to(to) * 0.5 + GRAPH_MARGIN, GRAPH_MAX)
	if not _covers(from) or not _covers(to):
		_build_graph(middle, radius)
	var points: PackedVector2Array = _graph.get("points", PackedVector2Array())
	if points.is_empty():
		return PackedVector2Array()
	var start := _nearest(points, from)
	var goal := _nearest(points, to)
	if start < 0 or goal < 0 or points[start].distance_to(from) > MAX_SNAP or points[goal].distance_to(to) > MAX_SNAP:
		return PackedVector2Array()
	var route := _search(start, goal)
	if not route.is_empty():
		stats["routed"] = int(stats["routed"]) + 1
	return route


func _covers(spot: Vector2) -> bool:
	if _graph.is_empty():
		return false
	return (_graph["centre"] as Vector2).distance_to(spot) < float(_graph["radius"]) - 250.0


## Reads the roads round `centre` into a graph: every road point a node
## (points within SNAP m are one, so roads that share a junction join),
## each linked to the points before and after it along its road.
func _build_graph(centre: Vector2, radius: float) -> void:
	var started := Time.get_ticks_usec()
	var lines: Array = terrain.towns.road_lines_near(centre, radius)
	var index_of: Dictionary = {}
	var points := PackedVector2Array()
	var links: Array = []
	for item in lines:
		var line: PackedVector2Array = item
		var last := -1
		for point in line:
			if point.distance_to(centre) > radius + 400.0:
				last = -1
				continue
			var key := Vector2i(roundi(point.x / SNAP), roundi(point.y / SNAP))
			var node: int = index_of.get(key, -1)
			if node < 0:
				node = points.size()
				index_of[key] = node
				points.append(point)
				links.append(PackedInt32Array())
			if last >= 0 and last != node:
				var there: PackedInt32Array = links[last]
				if not there.has(node):
					there.append(node)
					links[last] = there
					var back: PackedInt32Array = links[node]
					back.append(last)
					links[node] = back
			last = node
	_graph = {"centre": centre, "radius": radius, "points": points, "links": links}
	stats["graphs"] = int(stats["graphs"]) + 1
	stats["nodes"] = points.size()
	stats["graph_ms"] = maxf(float(stats["graph_ms"]), (Time.get_ticks_usec() - started) / 1000.0)


static func _nearest(points: PackedVector2Array, spot: Vector2) -> int:
	var best := -1
	var best_d := INF
	for index in points.size():
		var d := points[index].distance_squared_to(spot)
		if d < best_d:
			best_d = d
			best = index
	return best


## A* over the graph, shortest by length; returns the points along it.
func _search(start: int, goal: int) -> PackedVector2Array:
	var points: PackedVector2Array = _graph["points"]
	var links: Array = _graph["links"]
	var count := points.size()
	var cost := PackedFloat32Array()
	cost.resize(count)
	cost.fill(INF)
	var came := PackedInt32Array()
	came.resize(count)
	came.fill(-1)
	var closed := PackedByteArray()
	closed.resize(count)
	var heap_f := PackedFloat32Array()
	var heap_n := PackedInt32Array()
	var end := points[goal]
	cost[start] = 0.0
	_push(heap_f, heap_n, points[start].distance_to(end), start)
	var steps := 0
	while not heap_n.is_empty():
		var node := _pop(heap_f, heap_n)
		if closed[node] == 1:
			continue
		closed[node] = 1
		steps += 1
		if node == goal or steps > 40000:
			break
		var here := points[node]
		for next in (links[node] as PackedInt32Array):
			if closed[next] == 1:
				continue
			var through := cost[node] + here.distance_to(points[next])
			if through < cost[next]:
				cost[next] = through
				came[next] = node
				_push(heap_f, heap_n, through + points[next].distance_to(end), next)
	if came[goal] < 0 and goal != start:
		return PackedVector2Array()
	var backwards := PackedVector2Array()
	var at := goal
	while at >= 0:
		backwards.append(points[at])
		at = came[at]
	backwards.reverse()
	# Thin it: a point every 25 m or so is enough to steer by.
	var route := PackedVector2Array()
	for point in backwards:
		if route.is_empty() or route[route.size() - 1].distance_to(point) > 25.0:
			route.append(point)
	if route[route.size() - 1] != backwards[backwards.size() - 1]:
		route.append(backwards[backwards.size() - 1])
	return route


static func _push(heap_f: PackedFloat32Array, heap_n: PackedInt32Array, f: float, node: int) -> void:
	heap_f.append(f)
	heap_n.append(node)
	var i := heap_f.size() - 1
	while i > 0:
		var parent := (i - 1) >> 1
		if heap_f[parent] <= heap_f[i]:
			break
		var tf := heap_f[parent]
		heap_f[parent] = heap_f[i]
		heap_f[i] = tf
		var tn := heap_n[parent]
		heap_n[parent] = heap_n[i]
		heap_n[i] = tn
		i = parent


static func _pop(heap_f: PackedFloat32Array, heap_n: PackedInt32Array) -> int:
	var top := heap_n[0]
	var last := heap_f.size() - 1
	heap_f[0] = heap_f[last]
	heap_n[0] = heap_n[last]
	heap_f.resize(last)
	heap_n.resize(last)
	var i := 0
	while true:
		var left := i * 2 + 1
		var right := left + 1
		var smallest := i
		if left < last and heap_f[left] < heap_f[smallest]:
			smallest = left
		if right < last and heap_f[right] < heap_f[smallest]:
			smallest = right
		if smallest == i:
			break
		var tf := heap_f[smallest]
		heap_f[smallest] = heap_f[i]
		heap_f[i] = tf
		var tn := heap_n[smallest]
		heap_n[smallest] = heap_n[i]
		heap_n[i] = tn
		i = smallest
	return top


# --- Roadblocks -----------------------------------------------------------------------------

## Two police cars across a road ahead of where you are heading.
func _add_block() -> bool:
	var aim: Dictionary = fire.target() if fire != null else {}
	if str(aim.get("kind", "none")) == "none":
		return false
	var you3 := Origin.to_map(aim["position"])
	var you := Vector2(you3.x, you3.z)
	var velocity: Vector3 = aim.get("velocity", Vector3.ZERO)
	var heading := Vector2(velocity.x, velocity.z)
	var moving := heading.length() > 4.0
	heading = heading.normalized() if moving else Vector2.RIGHT.rotated(randf() * TAU)
	var lines: Array = terrain.towns.road_lines_near(you + heading * 850.0, 700.0, 4)
	var best := Vector2.INF
	var best_way := Vector2.ZERO
	var best_score := INF
	for item in lines:
		var line: PackedVector2Array = item
		for index in range(1, line.size() - 1):
			var point := line[index]
			var away := point.distance_to(you)
			if away < float(BLOCK_AHEAD[0]) or away > float(BLOCK_AHEAD[1]):
				continue
			var ahead := (point - you).normalized().dot(heading)
			if moving and ahead < 0.5:
				continue
			var score := absf(away - 800.0) - ahead * 300.0
			var taken := false
			for block in _blocks:
				if (block["at"] as Vector2).distance_to(point) < 400.0:
					taken = true
			if taken or score >= best_score:
				continue
			if not sites._drivable(point):
				continue
			best_score = score
			best = point
			best_way = (line[index + 1] - line[index - 1]).normalized()
	if best == Vector2.INF:
		return false
	place_block(best, best_way)
	return true


## A roadblock at map point `at` on a road running along `way`.
func place_block(at: Vector2, way: Vector2) -> int:
	var across := Vector2(-way.y, way.x)
	var road_heading := atan2(way.x, -way.y)
	var spots := [at + across * 2.6 + way * 1.5, at - across * 2.6 - way * 1.5]
	var headings := [road_heading + PI * 0.5 + 0.35, road_heading - PI * 0.5 + 0.35]
	var site: int = sites.add_roadblock(at, spots, headings)
	var node := _barriers(at, way, across)
	_blocks.append({"site": site, "at": at, "node": node})
	stats["blocks"] = int(stats["blocks"]) + 1
	if wanted != null:
		for car in sites.police_cars():
			if int(car["site"]) == site:
				wanted.enlist(str(car["key"]))
		wanted.note("roadblock %d m from you" % roundi(at.distance_to(_you_flat())))
	return site


func _you_flat() -> Vector2:
	var aim: Dictionary = fire.target() if fire != null else {}
	if str(aim.get("kind", "none")) == "none":
		return Vector2.ZERO
	var you := Origin.to_map(aim["position"])
	return Vector2(you.x, you.z)


## Striped barriers at both edges of the road, solid (they stop a car and
## hide you like a wall).
func _barriers(at: Vector2, way: Vector2, across: Vector2) -> Node3D:
	var holder := Node3D.new()
	holder.name = "Roadblock"
	add_child(holder)
	var body := StaticBody3D.new()
	body.collision_layer = Units.LAYER_WORLD
	body.collision_mask = 0
	holder.add_child(body)
	var red := StandardMaterial3D.new()
	red.albedo_color = Color(0.85, 0.12, 0.1)
	var white := StandardMaterial3D.new()
	white.albedo_color = Color(0.95, 0.95, 0.95)
	for side in [-1.0, 1.0]:
		var spot: Vector2 = at + across * 7.0 * side
		var ground: float = terrain.height_at(spot.x, spot.y)
		var place := Transform3D(Basis.from_euler(Vector3(0.0, -atan2(across.x, -across.y), 0.0)),
				Origin.to_world(Vector3(spot.x, ground, spot.y)))
		var board := BoxShape3D.new()
		board.size = Vector3(0.25, 1.1, 3.4)
		var shape := CollisionShape3D.new()
		shape.shape = board
		shape.transform = place * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.55, 0.0))
		body.add_child(shape)
		for stripe in 5:
			var piece := MeshInstance3D.new()
			var mesh := BoxMesh.new()
			mesh.size = Vector3(0.12, 0.3, 0.68)
			piece.mesh = mesh
			piece.material_override = red if stripe % 2 == 0 else white
			piece.transform = place * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.9, -1.36 + stripe * 0.68))
			holder.add_child(piece)
		for leg in [-1.3, 1.3]:
			var post := MeshInstance3D.new()
			var post_mesh := BoxMesh.new()
			post_mesh.size = Vector3(0.1, 0.9, 0.1)
			post.mesh = post_mesh
			post.material_override = white
			post.transform = place * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.45, leg))
			holder.add_child(post)
	return holder


func _drop_block(index: int) -> void:
	var block: Dictionary = _blocks[index]
	if sites != null:
		sites.drop_site(int(block["site"]))
	var node: Node = block["node"]
	if is_instance_valid(node):
		node.queue_free()
	_blocks.remove_at(index)


func roadblocks() -> Array:
	return _blocks


# --- The helicopter ----------------------------------------------------------------------------

func _add_heli(you: Vector2) -> void:
	if you == Vector2.INF or terrain == null:
		return
	var from := you + Vector2.RIGHT.rotated(randf() * TAU) * HELI_FROM
	var at := Vector3(from.x, float(terrain.height_at(from.x, from.y)) + HELI_HEIGHT + 60.0, from.y)
	_heli_count += 1
	var key := "heli%d" % _heli_count
	var body := AnimatableBody3D.new()
	body.name = "PoliceHeli"
	body.collision_layer = Units.LAYER_BODIES
	body.collision_mask = 0
	body.sync_to_physics = false
	body.set_meta("structure", self)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(2.4, 2.6, 9.0)
	shape.shape = box
	shape.position = Vector3(0.0, 1.3, 1.5)
	body.add_child(shape)
	var look := _heli_look()
	body.add_child(look)
	var light := SpotLight3D.new()
	light.name = "Spotlight"
	light.spot_range = 450.0
	light.spot_angle = 8.0
	light.spot_attenuation = 0.4
	light.light_energy = 14.0
	light.light_color = Color(1.0, 0.97, 0.88)
	light.shadow_enabled = false
	light.visible = false
	light.position = Vector3(0.0, -0.2, -1.6)
	body.add_child(light)
	var beam := MeshInstance3D.new()
	beam.name = "Beam"
	var cone := CylinderMesh.new()
	cone.top_radius = 0.3
	cone.bottom_radius = 1.0
	cone.height = 1.0
	cone.radial_segments = 16
	cone.rings = 1
	cone.cap_top = false
	cone.cap_bottom = false
	beam.mesh = cone
	var glow := StandardMaterial3D.new()
	glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	glow.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glow.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	glow.cull_mode = BaseMaterial3D.CULL_DISABLED
	glow.albedo_color = Color(1.0, 0.95, 0.8, 0.07)
	beam.material_override = glow
	beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	beam.visible = false
	body.add_child(beam)
	var heading := atan2(you.x - from.x, -(you.y - from.y))
	body.transform = global_transform.affine_inverse() * Transform3D(Basis.from_euler(Vector3(0.0, -heading, 0.0)),
			Origin.to_world(at))
	add_child(body)
	var hum := Sound.make_loop("prop_loop", "Machines")
	if hum != null:
		hum.unit_size = 10.0
		hum.max_distance = 1500.0
		hum.pitch_scale = 1.6
		hum.volume_db = -2.0
		body.add_child(hum)
		hum.play()
	heli = {"key": key, "body": body, "at": at, "velocity": Vector3.ZERO, "heading": heading, "hp": HELI_HP,
			"falling": false, "fall_time": 0.0, "leaving": false, "left_for": 0.0, "orbit": randf() * TAU,
			"rotor": look.get_node("Rotor"), "tail": look.get_node("TailRotor"), "light": light, "beam": beam,
			"go": Vector3(you.x, 0.0, you.y), "lit": false}
	stats["helis"] = int(stats["helis"]) + 1
	if wanted != null:
		wanted.enlist(key)
		wanted.note("police helicopter from %d m" % roundi(HELI_FROM))


func _fly(delta: float) -> void:
	var body: AnimatableBody3D = heli["body"]
	if not is_instance_valid(body):
		heli = {}
		return
	var at: Vector3 = heli["at"]
	var velocity: Vector3 = heli["velocity"]
	(heli["rotor"] as Node3D).rotate_y(delta * 38.0)
	(heli["tail"] as Node3D).rotate_x(delta * 60.0)
	if bool(heli["falling"]):
		velocity.y -= 9.8 * delta
		heli["fall_time"] = float(heli["fall_time"]) + delta
		at += velocity * delta
		heli["heading"] = float(heli["heading"]) + delta * 4.0
		var floor_y: float = maxf(terrain.height_at(at.x, at.z), MapInfo.LAKE_Y)
		if at.y < floor_y + 1.0:
			at.y = floor_y + 1.0
			velocity = Vector3.ZERO
		heli["at"] = at
		heli["velocity"] = velocity
		_place_heli(Vector3.ZERO)
		if float(heli["fall_time"]) > 12.0:
			body.queue_free()
			heli = {}
		return
	# Where to go: over you, or where it is told to look.
	var go: Vector3 = heli["go"]
	if wanted != null:
		var stance: Dictionary = wanted.stance(str(heli["key"]), "police", at)
		if stance.get("go") != null:
			go = stance["go"]
		elif bool(stance.get("see", false)):
			go = wanted.focus()
	heli["go"] = go
	var target := Vector2(go.x, go.z)
	var flat := Vector2(at.x, at.z)
	var aim := Vector3.ZERO
	if bool(heli["leaving"]):
		var away := (flat - target).normalized() if flat.distance_to(target) > 1.0 else Vector2.RIGHT
		aim = Vector3(away.x, 0.0, away.y) * HELI_SPEED
		heli["left_for"] = float(heli["left_for"]) + delta
		if flat.distance_to(target) > HELI_GONE or float(heli["left_for"]) > 60.0:
			body.queue_free()
			heli = {}
			return
	else:
		var orbit: float = float(heli["orbit"])
		if flat.distance_to(target) < HELI_ORBIT * 2.0:
			orbit += HELI_SPEED * 0.45 / HELI_ORBIT * delta
			heli["orbit"] = orbit
		var spot := target + Vector2(cos(orbit), sin(orbit)) * HELI_ORBIT
		var to := spot - flat
		var speed := minf(HELI_SPEED, to.length() * 0.6 + 12.0)
		aim = Vector3(to.x, 0.0, to.y).normalized() * speed if to.length() > 1.0 else Vector3.ZERO
	var ground: float = maxf(terrain.height_at(at.x, at.z), MapInfo.LAKE_Y)
	var ahead := at + Vector3(velocity.x, 0.0, velocity.z) * 4.0
	ground = maxf(ground, maxf(terrain.height_at(ahead.x, ahead.z), MapInfo.LAKE_Y))
	aim.y = clampf((ground + HELI_HEIGHT - at.y) * 0.5, -12.0, 15.0)
	velocity = velocity.move_toward(aim, HELI_ACCEL * delta)
	at += velocity * delta
	heli["at"] = at
	heli["velocity"] = velocity
	# Nose toward where it is going, or toward you while circling.
	var face := Vector2(velocity.x, velocity.z)
	if face.length() < 8.0 or (not bool(heli["leaving"]) and flat.distance_to(target) < HELI_ORBIT * 1.5):
		face = target - flat
	if face.length() > 0.5:
		var want := atan2(face.x, -face.y)
		heli["heading"] = float(heli["heading"]) + clampf(wrapf(want - float(heli["heading"]), -PI, PI), -1.2 * delta, 1.2 * delta)
	var tilt := Vector3(-clampf(velocity.length() / HELI_SPEED, 0.0, 1.0) * 0.18, 0.0, 0.0)
	_place_heli(tilt)
	_aim_light(go)


func _place_heli(tilt: Vector3) -> void:
	var body: AnimatableBody3D = heli["body"]
	var at: Vector3 = heli["at"]
	var basis := Basis.from_euler(Vector3(0.0, -float(heli["heading"]), 0.0)) * Basis.from_euler(tilt)
	body.global_transform = Transform3D(basis, Origin.to_world(at))


## The spotlight at night: onto you (or where it is looking), with a faint
## beam drawn down to the ground.
func _aim_light(go: Vector3) -> void:
	var light: SpotLight3D = heli["light"]
	var beam: MeshInstance3D = heli["beam"]
	var night := daylight != null and float(daylight.night_amount()) > 0.5 and not bool(heli["leaving"])
	heli["lit"] = night
	light.visible = night
	beam.visible = night
	if not night:
		return
	var aim: Dictionary = fire.target() if fire != null else {}
	var spot := Origin.to_world(Vector3(go.x, float(terrain.height_at(go.x, go.z)), go.z))
	if str(aim.get("kind", "none")) != "none" and wanted != null and wanted.contact():
		spot = aim["position"]
	var from := light.global_position
	if from.distance_to(spot) < 1.0:
		return
	light.global_transform = Transform3D(Basis.looking_at(spot - from, Vector3.UP), from)
	var length := minf(from.distance_to(spot), light.spot_range)
	var wide := tan(deg_to_rad(light.spot_angle)) * length
	var down := (spot - from).normalized()
	var side := down.cross(Vector3.UP if absf(down.y) < 0.99 else Vector3.RIGHT).normalized()
	var basis := Basis(side * wide, -down * length, side.cross(-down).normalized() * wide)
	beam.global_transform = Transform3D(basis, from + down * length * 0.5)


func _heli_look() -> Node3D:
	var look := Node3D.new()
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.08, 0.1, 0.16)
	var white := StandardMaterial3D.new()
	white.albedo_color = Color(0.9, 0.9, 0.92)
	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color(0.25, 0.35, 0.45)
	glass.metallic = 0.6
	glass.roughness = 0.15
	var parts := [
		[Vector3(2.2, 2.0, 4.2), Vector3(0.0, 1.4, 0.0), dark],          # cabin
		[Vector3(2.0, 1.2, 1.6), Vector3(0.0, 1.5, -2.7), glass],        # nose glass
		[Vector3(0.5, 0.6, 5.5), Vector3(0.0, 1.8, 4.6), dark],          # tail boom
		[Vector3(0.15, 1.6, 1.0), Vector3(0.0, 2.5, 7.1), white],        # fin
		[Vector3(2.24, 0.5, 4.0), Vector3(0.0, 1.1, 0.1), white],        # POLICE band
		[Vector3(0.12, 0.12, 3.6), Vector3(-1.0, 0.15, 0.0), dark],      # skids
		[Vector3(0.12, 0.12, 3.6), Vector3(1.0, 0.15, 0.0), dark],
		[Vector3(0.1, 0.5, 0.1), Vector3(-1.0, 0.4, -1.0), dark],
		[Vector3(0.1, 0.5, 0.1), Vector3(1.0, 0.4, -1.0), dark],
		[Vector3(0.1, 0.5, 0.1), Vector3(-1.0, 0.4, 1.0), dark],
		[Vector3(0.1, 0.5, 0.1), Vector3(1.0, 0.4, 1.0), dark],
		[Vector3(0.4, 0.5, 0.4), Vector3(0.0, 2.6, 0.0), dark],          # mast
	]
	for part in parts:
		var piece := MeshInstance3D.new()
		var mesh := BoxMesh.new()
		mesh.size = part[0]
		piece.mesh = mesh
		piece.position = part[1]
		piece.material_override = part[2]
		look.add_child(piece)
	var rotor := Node3D.new()
	rotor.name = "Rotor"
	rotor.position = Vector3(0.0, 2.9, 0.0)
	look.add_child(rotor)
	for blade in 4:
		var piece := MeshInstance3D.new()
		var mesh := BoxMesh.new()
		mesh.size = Vector3(0.35, 0.05, 5.2)
		piece.mesh = mesh
		piece.material_override = dark
		piece.transform = Transform3D(Basis.from_euler(Vector3(0.0, blade * PI * 0.5, 0.0)), Vector3.ZERO) \
				* Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, 2.6))
		rotor.add_child(piece)
	var tail := Node3D.new()
	tail.name = "TailRotor"
	tail.position = Vector3(0.35, 2.3, 7.2)
	look.add_child(tail)
	for blade in 2:
		var piece := MeshInstance3D.new()
		var mesh := BoxMesh.new()
		mesh.size = Vector3(0.05, 1.5, 0.18)
		piece.mesh = mesh
		piece.material_override = dark
		piece.rotation = Vector3(blade * PI * 0.5, 0.0, 0.0)
		tail.add_child(piece)
	return look


# --- The wanted system and combat ---------------------------------------------------------------

## For wanted.gd: the helicopter, if it is up and not leaving.
func wanted_units() -> Array:
	if heli.is_empty() or bool(heli["falling"]) or bool(heli["leaving"]):
		return []
	var body: AnimatableBody3D = heli["body"]
	if not is_instance_valid(body):
		return []
	return [{"key": heli["key"], "cls": "police", "sensor": "heli", "at": heli["at"],
			"eye": body.global_position + Vector3.DOWN * 0.5, "state": "pursue"}]


func damage_piece(collider: Object, _shape: int, amount: float) -> Array:
	if not heli.is_empty() and collider == heli["body"]:
		_hurt_heli(amount)
	return []


func blast(centre: Vector3, radius: float, peak: float) -> Array:
	if heli.is_empty() or not is_instance_valid(heli["body"]):
		return []
	var distance := maxf((heli["body"] as Node3D).global_position.distance_to(centre) - 3.0, 0.0)
	if distance < radius:
		_hurt_heli(peak * (1.0 - distance / radius))
	return []


func _hurt_heli(amount: float) -> void:
	if bool(heli["falling"]) or amount <= 0.0:
		return
	heli["hp"] = float(heli["hp"]) - amount
	var down := float(heli["hp"]) <= 0.0
	if down:
		heli["falling"] = true
		(heli["light"] as Node3D).visible = false
		(heli["beam"] as Node3D).visible = false
	if wanted != null and Wanted.by_player > 0:
		var where: Vector3 = (heli["body"] as Node3D).global_position
		wanted.report("destroy_police" if down else "attack_police", str(heli["key"]), where, str(heli["key"]))


## Everything gone at once (tests, a new game).
func clear() -> void:
	for index in range(_blocks.size() - 1, -1, -1):
		_drop_block(index)
	if not heli.is_empty() and is_instance_valid(heli["body"]):
		(heli["body"] as Node).queue_free()
	heli = {}
	_graph = {}
	_block_wait = 6.0


## Back to Build mode: a damaged helicopter is mended (as the other units are).
func reset_damage() -> void:
	if not heli.is_empty() and not bool(heli["falling"]):
		heli["hp"] = HELI_HP
