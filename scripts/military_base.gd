extends Node3D
## The military base: a fenced airfield on the flat shore east of Polson.
##
## What is here: a perimeter fence with two guarded gates (south, to the
## lake highway, and north, to the shore), watchtowers at the corners and
## along the sides, a runway with an apron, three hangars and a control
## tower, parked MiG-29s, the headquarters, barracks, a motor pool of tanks
## and armoured carriers, fuel tanks, a radar, and two SAM launchers. The
## soldiers and vehicles are ground_targets.gd's (one base site of its own);
## this script lays the base out, makes its buildings solid and breakable,
## and gives wanted.gd its two zones:
##   "fence": the fenced area (and the air over it below
##            wanted.gd's OVERFLIGHT_HEIGHT): crossing it sets the wanted
##            level to at least 3, in anything, on foot included.
##   "airspace": a circle AIRSPACE_RADIUS round the base, up to
##            AIRSPACE_CEILING: flying into it sets the level to at least 2.
## Attacking anything here (a building, a fence panel, a parked jet, a
## soldier) is an attack on the base: wanted.gd counts it more heavily, and
## inside the fence it soon takes the level to 4 or 5.
##
## Positions here are map metres (this node sits at the world's origin and
## moves with it when the world is re-centred, like every other Node3D under
## main). terrain.gd levels the ground under the base to GROUND_Y.

const Origin = preload("res://scripts/origin.gd")
const Units = preload("res://scripts/units.gd")
const FireFx = preload("res://scripts/fire_fx.gd")
const Sound = preload("res://scripts/sound.gd")
const Wanted = preload("res://scripts/wanted.gd")

# --- Layout: change these to move or resize the base ------------------------------------

const CENTRE := Vector2(9200.0, 17500.0)   # map x, z of the middle of the fenced area
const HALF := Vector2(680.0, 430.0)        # half its width (east-west) and depth (north-south), m
const GROUND_Y := 3.0                      # m: terrain.gd levels the base to this
const LEVEL_MARGIN := 40.0                 # m levelled beyond the fence...
const LEVEL_BLEND := 160.0                 # ...then blended back into the land over this
const AIRSPACE_RADIUS := 3000.0            # m round CENTRE
const AIRSPACE_CEILING := 2500.0           # m above the pad's level
const GARRISON_NEAR := 12000.0             # m from you: the soldiers and vehicles are put out...
const GARRISON_FAR := 14000.0              # ...and taken away again past this (when nobody is after you)
const RUNWAY := Rect2(-575.0, -270.0, 1150.0, 40.0)   # local x, z (to CENTRE): east-west
const APRON := Rect2(-520.0, -210.0, 380.0, 130.0)
const MOTOR_POOL := Rect2(-420.0, 190.0, 240.0, 140.0)
const SOUTH_GATE := Vector2(0.0, 430.0)
const NORTH_GATE := Vector2(445.0, -430.0)
const GATE_WIDTH := 30.0
const ROAD_END := 18130.0                  # map z of the lake highway south of the base
const FENCE_STEP := 50.0                   # m of fence per panel
const FENCE_HEIGHT := 3.2
const FENCE_HEALTH := 500.0

## Buildings: [name, local x, local z, width (x), height, depth (z), health HP, look].
const BUILDINGS := [
	["Hangar 1", -450.0, -50.0, 70.0, 16.0, 60.0, 9000.0, "hangar"],
	["Hangar 2", -330.0, -50.0, 70.0, 16.0, 60.0, 9000.0, "hangar"],
	["Hangar 3", -210.0, -50.0, 70.0, 16.0, 60.0, 9000.0, "hangar"],
	["Control tower", -80.0, -130.0, 10.0, 24.0, 10.0, 5000.0, "tower"],
	["Headquarters", 150.0, 150.0, 60.0, 12.0, 30.0, 8000.0, "block"],
	["Barracks A", 300.0, 110.0, 50.0, 7.0, 18.0, 4000.0, "block"],
	["Barracks B", 300.0, 190.0, 50.0, 7.0, 18.0, 4000.0, "block"],
	["Barracks C", 420.0, 110.0, 50.0, 7.0, 18.0, 4000.0, "block"],
	["Barracks D", 420.0, 190.0, 50.0, 7.0, 18.0, 4000.0, "block"],
	["Mess hall", 200.0, 260.0, 40.0, 6.0, 24.0, 3000.0, "block"],
	["Workshop", -300.0, 350.0, 60.0, 9.0, 24.0, 4000.0, "shed"],
	["Fuel tank 1", 520.0, 300.0, 20.0, 9.0, 20.0, 1500.0, "fuel"],
	["Fuel tank 2", 560.0, 300.0, 20.0, 9.0, 20.0, 1500.0, "fuel"],
	["Fuel tank 3", 540.0, 345.0, 20.0, 9.0, 20.0, 1500.0, "fuel"],
	["Radar", 40.0, 60.0, 6.0, 16.0, 6.0, 2500.0, "radar"],
	["South gatehouse", 26.0, 414.0, 5.0, 3.2, 4.0, 800.0, "booth"],
	["North gatehouse", 472.0, -414.0, 5.0, 3.2, 4.0, 800.0, "booth"],
]
## Watchtowers: local x, z. A soldier stands guard at the foot of each.
const TOWERS := [Vector2(-665.0, -415.0), Vector2(665.0, -415.0), Vector2(-665.0, 415.0), Vector2(665.0, 415.0),
		Vector2(0.0, -415.0), Vector2(-330.0, 415.0), Vector2(330.0, 415.0)]
const TOWER_HEIGHT := 11.0
const TOWER_HEALTH := 2500.0
## Parked jets on the apron: local x, z, all facing the runway (north).
const PARKED := [Vector2(-470.0, -170.0), Vector2(-410.0, -170.0), Vector2(-350.0, -170.0), Vector2(-290.0, -170.0)]
const PARKED_HEALTH := 900.0

var terrain: Node = null          # terrain.gd
var player: Node3D = null
var wanted: Node = null           # wanted.gd
var ground_targets: Node = null   # ground_targets.gd: the garrison
var enemy_jets: Node = null       # enemy_jets.gd: the parked jets' looks, and scrambles

var _pieces: Array = []           # {"name", "body", "health", "max", "kind", "at" (map), "size", "down", "look"}
var _site := -1                   # the garrison's site in ground_targets.gd, or -1 while it is away
var _materials: Dictionary = {}
var _meshes: Dictionary = {}
var _timer := 0.0


# --- Where things are ---------------------------------------------------------------------

## A local point (x, z from CENTRE) as a map point (x, z).
static func map_point(local: Vector2) -> Vector2:
	return CENTRE + local


## The fence's corners, map x and z, clockwise from the north-west.
static func fence_polygon() -> PackedVector2Array:
	return PackedVector2Array([CENTRE + Vector2(-HALF.x, -HALF.y), CENTRE + Vector2(HALF.x, -HALF.y),
			CENTRE + Vector2(HALF.x, HALF.y), CENTRE + Vector2(-HALF.x, HALF.y)])


## How much of the base's levelling reaches map point (x, z): 1 inside the
## fence and LEVEL_MARGIN round it, falling to 0 over LEVEL_BLEND (terrain.gd).
static func level_share(x: float, z: float) -> float:
	var dx := maxf(absf(x - CENTRE.x) - HALF.x - LEVEL_MARGIN, 0.0)
	var dz := maxf(absf(z - CENTRE.y) - HALF.y - LEVEL_MARGIN, 0.0)
	var out := Vector2(dx, dz).length()
	var t := clampf(1.0 - out / LEVEL_BLEND, 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


## The ground's surface kind at map point (x, z) for terrain.gd's pictures:
## -1 to leave it, 1 asphalt (the runway, apron, motor pool and the road to
## the highway) or 3 a levelled site (the rest inside the fence).
static func surface_kind(x: float, z: float) -> int:
	var local := Vector2(x, z) - CENTRE
	for area in [RUNWAY, APRON, MOTOR_POOL]:
		if (area as Rect2).grow(4.0).has_point(local):
			return 1
	if absf(local.x - SOUTH_GATE.x) < 8.0 and z > CENTRE.y + 300.0 and z < ROAD_END:
		return 1
	if absf(local.x) <= HALF.x + 8.0 and absf(local.y) <= HALF.y + 8.0:
		return 3
	return -1


## The motor pool's middle (map x, z): where ground convoys roll out from.
func motor_pool() -> Vector2:
	return map_point(MOTOR_POOL.get_center() + Vector2(0.0, 20.0))


## Where scrambled jets start: [map point over the runway's west end, heading east].
func scramble_point() -> Array:
	var start := map_point(Vector2(RUNWAY.position.x + 150.0, RUNWAY.get_center().y))
	return [Vector3(start.x, GROUND_Y + 60.0, start.y), PI * 0.5]


# --- Setting up -------------------------------------------------------------------------

func setup() -> void:
	add_to_group("military_base")
	_build_ground_marks()
	for item in BUILDINGS:
		var spec: Array = item
		_add_building(str(spec[0]), Vector2(float(spec[1]), float(spec[2])), Vector3(float(spec[3]), float(spec[4]), float(spec[5])),
				float(spec[6]), str(spec[7]))
	for index in TOWERS.size():
		_add_tower(index, TOWERS[index])
	for index in PARKED.size():
		_add_parked_jet(index, PARKED[index])
	_build_fence()
	if wanted != null:
		wanted.base = self
		wanted.add_zone("fence", "fence", fence_polygon(), CENTRE, 0.0, 0.0)
		wanted.add_zone("airspace", "airspace", PackedVector2Array(), CENTRE, AIRSPACE_RADIUS, AIRSPACE_CEILING)
	if ground_targets != null:
		ground_targets.avoid(CENTRE, 2500.0)


func _ground(local: Vector2) -> float:
	var spot := map_point(local)
	return terrain.height_at(spot.x, spot.y) if terrain != null else GROUND_Y


## Runway, apron and motor pool surfaces and their markings, a hair over the
## levelled ground.
func _build_ground_marks() -> void:
	var asphalt := _material("asphalt", Color(0.16, 0.16, 0.17), 0.95)
	var paint := _material("paint", Color(0.92, 0.92, 0.88), 0.8)
	var yellow := _material("yellow", Color(0.95, 0.78, 0.2), 0.8)
	for area in [RUNWAY, APRON, MOTOR_POOL]:
		var rect: Rect2 = area
		_box(self, Vector3(rect.size.x, 0.1, rect.size.y), _at(rect.get_center(), 0.06), asphalt)
	# Runway centre dashes and threshold bars.
	var mid := RUNWAY.get_center()
	var x := RUNWAY.position.x + 60.0
	while x < RUNWAY.end.x - 60.0:
		_box(self, Vector3(18.0, 0.12, 0.8), _at(Vector2(x, mid.y), 0.07), paint)
		x += 36.0
	for end in [RUNWAY.position.x + 12.0, RUNWAY.end.x - 12.0]:
		for lane in range(-4, 5):
			if lane == 0:
				continue
			_box(self, Vector3(14.0, 0.12, 1.6), _at(Vector2(float(end), mid.y + lane * 4.0), 0.07), paint)
	# Taxi line from the apron to the runway.
	_box(self, Vector3(0.6, 0.12, 60.0), _at(Vector2(-330.0, APRON.position.y - 30.0), 0.07), yellow)
	_box(self, Vector3(12.0, 0.1, 60.0), _at(Vector2(-330.0, APRON.position.y - 30.0), 0.05), asphalt)


func _at(local: Vector2, up: float) -> Vector3:
	var spot := map_point(local)
	return Vector3(spot.x, _ground(local) + up, spot.y)


# --- Buildings ------------------------------------------------------------------------

func _add_building(building_name: String, local: Vector2, size: Vector3, health: float, look_kind: String) -> void:
	var body := StaticBody3D.new()
	body.name = building_name.replace(" ", "")
	body.collision_layer = Units.LAYER_WORLD
	body.collision_mask = 0
	body.set_meta("structure", self)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	shape.position = Vector3(0.0, size.y * 0.5, 0.0)
	body.add_child(shape)
	var look := Node3D.new()
	look.name = "Look"
	body.add_child(look)
	_dress(look, size, look_kind)
	body.position = _at(local, 0.0)
	add_child(body)
	var spot := map_point(local)
	_pieces.append({"name": building_name, "body": body, "health": health, "max": health, "kind": look_kind,
			"at": Vector3(spot.x, _ground(local) + size.y * 0.5, spot.y), "size": size, "down": false, "look": look})


## A building's look, its bottom at 0, from its kind.
func _dress(look: Node3D, size: Vector3, kind: String) -> void:
	var concrete := _material("concrete", Color(0.62, 0.62, 0.58), 0.9)
	var green := _material("base_green", Color(0.36, 0.40, 0.30), 0.9)
	var metal := _material("base_metal", Color(0.48, 0.50, 0.50), 0.5)
	var dark := _material("base_dark", Color(0.08, 0.09, 0.1), 0.6)
	var glass := _material("base_glass", Color(0.2, 0.32, 0.4), 0.15)
	var red := _material("base_red", Color(0.75, 0.15, 0.12), 0.7)
	var white := _material("base_white", Color(0.9, 0.9, 0.88), 0.8)
	match kind:
		"hangar":
			# A curved-roof hangar (stepped), its doors on the north side.
			_box(look, Vector3(size.x, size.y * 0.6, size.z), Vector3(0.0, size.y * 0.3, 0.0), green)
			_box(look, Vector3(size.x * 0.8, size.y * 0.25, size.z), Vector3(0.0, size.y * 0.72, 0.0), green)
			_box(look, Vector3(size.x * 0.45, size.y * 0.15, size.z), Vector3(0.0, size.y * 0.92, 0.0), green)
			_box(look, Vector3(size.x * 0.7, size.y * 0.55, 0.3), Vector3(0.0, size.y * 0.28, -size.z * 0.5 - 0.1), dark)
		"tower":
			# A concrete shaft, a glass cab on top and a mast.
			_box(look, Vector3(size.x * 0.7, size.y * 0.8, size.z * 0.7), Vector3(0.0, size.y * 0.4, 0.0), concrete)
			_box(look, Vector3(size.x * 1.4, size.y * 0.18, size.z * 1.4), Vector3(0.0, size.y * 0.89, 0.0), glass)
			_box(look, Vector3(size.x * 1.5, 0.5, size.z * 1.5), Vector3(0.0, size.y * 0.99, 0.0), concrete)
			_box(look, Vector3(0.3, 6.0, 0.3), Vector3(0.0, size.y + 3.0, 0.0), red)
		"fuel":
			_cylinder(look, size.x * 0.5, size.y, Vector3(0.0, size.y * 0.5, 0.0), white)
			_cylinder(look, size.x * 0.52, 0.4, Vector3(0.0, size.y, 0.0), metal)
		"radar":
			_box(look, Vector3(1.2, size.y, 1.2), Vector3(0.0, size.y * 0.5, 0.0), metal)
			var dish := Node3D.new()
			dish.name = "Dish"
			dish.position = Vector3(0.0, size.y, 0.0)
			look.add_child(dish)
			_box(dish, Vector3(9.0, 3.0, 0.4), Vector3(0.0, 1.5, 0.0), white)
			_box(dish, Vector3(0.6, 0.6, 2.0), Vector3(0.0, 1.0, 0.8), metal)
		"booth":
			_box(look, size, Vector3(0.0, size.y * 0.5, 0.0), white)
			_box(look, Vector3(size.x + 0.4, 0.25, size.z + 0.4), Vector3(0.0, size.y + 0.1, 0.0), red)
			_box(look, Vector3(size.x * 0.8, 1.0, 0.1), Vector3(0.0, size.y * 0.6, size.z * 0.5 + 0.05), glass)
		"shed":
			_box(look, size, Vector3(0.0, size.y * 0.5, 0.0), metal)
			_box(look, Vector3(size.x * 0.3, size.y * 0.7, 0.3), Vector3(-size.x * 0.25, size.y * 0.35, -size.z * 0.5 - 0.1), dark)
			_box(look, Vector3(size.x * 0.3, size.y * 0.7, 0.3), Vector3(size.x * 0.25, size.y * 0.35, -size.z * 0.5 - 0.1), dark)
		_:
			# A plain block with a strip of windows on each long side.
			_box(look, size, Vector3(0.0, size.y * 0.5, 0.0), concrete)
			var floors := maxi(int(size.y / 3.5), 1)
			for level in floors:
				for side in [-1.0, 1.0]:
					_box(look, Vector3(size.x * 0.85, 1.0, 0.1), Vector3(0.0, 2.0 + level * 3.5, float(side) * (size.z * 0.5 + 0.05)), glass)
			_box(look, Vector3(size.x + 0.6, 0.4, size.z + 0.6), Vector3(0.0, size.y + 0.2, 0.0), green)


func _add_tower(index: int, local: Vector2) -> void:
	var body := StaticBody3D.new()
	body.name = "Watchtower%d" % index
	body.collision_layer = Units.LAYER_WORLD
	body.collision_mask = 0
	body.set_meta("structure", self)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(4.0, TOWER_HEIGHT + 3.0, 4.0)
	shape.shape = box
	shape.position = Vector3(0.0, (TOWER_HEIGHT + 3.0) * 0.5, 0.0)
	body.add_child(shape)
	var look := Node3D.new()
	look.name = "Look"
	body.add_child(look)
	var wood := _material("tower_wood", Color(0.40, 0.33, 0.24), 0.95)
	var roof := _material("base_green", Color(0.36, 0.40, 0.30), 0.9)
	for corner in [Vector2(-1.6, -1.6), Vector2(1.6, -1.6), Vector2(-1.6, 1.6), Vector2(1.6, 1.6)]:
		_box(look, Vector3(0.3, TOWER_HEIGHT, 0.3), Vector3(corner.x, TOWER_HEIGHT * 0.5, corner.y), wood)
	_box(look, Vector3(4.2, 0.3, 4.2), Vector3(0.0, TOWER_HEIGHT, 0.0), wood)
	_box(look, Vector3(4.2, 1.1, 0.15), Vector3(0.0, TOWER_HEIGHT + 0.7, 2.05), wood)
	_box(look, Vector3(4.2, 1.1, 0.15), Vector3(0.0, TOWER_HEIGHT + 0.7, -2.05), wood)
	_box(look, Vector3(0.15, 1.1, 4.2), Vector3(2.05, TOWER_HEIGHT + 0.7, 0.0), wood)
	_box(look, Vector3(0.15, 1.1, 4.2), Vector3(-2.05, TOWER_HEIGHT + 0.7, 0.0), wood)
	_box(look, Vector3(4.8, 0.3, 4.8), Vector3(0.0, TOWER_HEIGHT + 2.9, 0.0), roof)
	var lamp := SpotLight3D.new()
	lamp.position = Vector3(0.0, TOWER_HEIGHT + 2.4, 0.0)
	lamp.rotation = Vector3(-0.6, float(index) * 1.3, 0.0)
	lamp.spot_range = 120.0
	lamp.spot_angle = 14.0
	lamp.light_energy = 3.0
	look.add_child(lamp)
	body.position = _at(local, 0.0)
	add_child(body)
	var spot := map_point(local)
	_pieces.append({"name": "Watchtower %d" % (index + 1), "body": body, "health": TOWER_HEALTH, "max": TOWER_HEALTH,
			"kind": "watchtower", "at": Vector3(spot.x, _ground(local) + TOWER_HEIGHT, spot.y),
			"size": Vector3(4.0, TOWER_HEIGHT + 3.0, 4.0), "down": false, "look": look, "tower": index})


func _add_parked_jet(index: int, local: Vector2) -> void:
	var body := StaticBody3D.new()
	body.name = "ParkedJet%d" % index
	body.collision_layer = Units.LAYER_BODIES
	body.collision_mask = 0
	body.set_meta("structure", self)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(11.0, 4.0, 17.0)
	shape.shape = box
	shape.position = Vector3(0.0, 2.0, 0.0)
	body.add_child(shape)
	var look: Node3D = enemy_jets._build_look("MiG-29") if enemy_jets != null else Node3D.new()
	look.position = Vector3(0.0, 2.2, 0.0)
	body.add_child(look)
	var dark := _material("base_dark", Color(0.08, 0.09, 0.1), 0.6)
	for wheel in [Vector3(0.0, 0.5, -5.5), Vector3(-1.6, 0.5, 1.2), Vector3(1.6, 0.5, 1.2)]:
		_box(body, Vector3(0.3, 1.8, 0.3), wheel + Vector3(0.0, 0.4, 0.0), dark)
	body.position = _at(local, 0.0)
	add_child(body)
	var spot := map_point(local)
	_pieces.append({"name": "Parked MiG-29 %d" % (index + 1), "body": body, "health": PARKED_HEALTH,
			"max": PARKED_HEALTH, "kind": "jet", "at": Vector3(spot.x, _ground(local) + 2.0, spot.y),
			"size": Vector3(11.0, 4.0, 17.0), "down": false, "look": look})


# --- The fence --------------------------------------------------------------------------

## Panels of chain-link fence FENCE_STEP long all round, with the two gate
## gaps left open (each with a striped barrier arm, which does not stop you).
func _build_fence() -> void:
	var corners := [Vector2(-HALF.x, -HALF.y), Vector2(HALF.x, -HALF.y), Vector2(HALF.x, HALF.y), Vector2(-HALF.x, HALF.y)]
	var panel := 0
	for side in 4:
		var from: Vector2 = corners[side]
		var to: Vector2 = corners[(side + 1) % 4]
		var length := from.distance_to(to)
		var count := int(ceil(length / FENCE_STEP))
		for index in count:
			var a := from.lerp(to, float(index) / count)
			var b := from.lerp(to, float(index + 1) / count)
			for piece in _gap_cut(a, b):
				var ends: Array = piece
				_add_panel(panel, ends[0], ends[1])
				panel += 1
	var red := _material("base_red", Color(0.75, 0.15, 0.12), 0.7)
	var white := _material("base_white", Color(0.9, 0.9, 0.88), 0.8)
	for gate in [SOUTH_GATE, NORTH_GATE]:
		var spot: Vector2 = gate
		for stripe in 5:
			var along := -GATE_WIDTH * 0.5 + 1.0 + stripe * (GATE_WIDTH - 2.0) / 5.0
			_box(self, Vector3((GATE_WIDTH - 2.0) / 5.0, 0.25, 0.25),
					_at(Vector2(spot.x + along + (GATE_WIDTH - 2.0) / 10.0, spot.y), 1.1), red if stripe % 2 == 0 else white)


## A stretch of fence from local `a` to `b`, less any gate gap: [[a, b], ...].
func _gap_cut(a: Vector2, b: Vector2) -> Array:
	var pieces: Array = [[a, b]]
	for gate in [SOUTH_GATE, NORTH_GATE]:
		var spot: Vector2 = gate
		var next: Array = []
		for item in pieces:
			var ends: Array = item
			var p: Vector2 = ends[0]
			var q: Vector2 = ends[1]
			if absf(p.y - spot.y) > 1.0 or absf(q.y - spot.y) > 1.0:
				next.append(ends)
				continue
			var low := minf(p.x, q.x)
			var high := maxf(p.x, q.x)
			var gap_low := spot.x - GATE_WIDTH * 0.5
			var gap_high := spot.x + GATE_WIDTH * 0.5
			if high <= gap_low or low >= gap_high:
				next.append(ends)
				continue
			if low < gap_low - 1.0:
				next.append([Vector2(low, p.y), Vector2(gap_low, p.y)])
			if high > gap_high + 1.0:
				next.append([Vector2(gap_high, p.y), Vector2(high, p.y)])
		pieces = next
	return pieces


func _add_panel(index: int, a: Vector2, b: Vector2) -> void:
	var middle := (a + b) * 0.5
	var length := a.distance_to(b)
	var turn := atan2(b.x - a.x, b.y - a.y)
	var body := StaticBody3D.new()
	body.name = "Fence%d" % index
	body.collision_layer = Units.LAYER_WORLD
	body.collision_mask = 0
	body.set_meta("structure", self)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.3, FENCE_HEIGHT, length)
	shape.shape = box
	shape.position = Vector3(0.0, FENCE_HEIGHT * 0.5, 0.0)
	body.add_child(shape)
	var look := Node3D.new()
	look.name = "Look"
	body.add_child(look)
	var post := _material("fence_post", Color(0.55, 0.56, 0.55), 0.5)
	var mesh := _material("fence_mesh", Color(0.7, 0.72, 0.72, 0.35), 0.5)
	mesh.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mesh.cull_mode = BaseMaterial3D.CULL_DISABLED
	_box(look, Vector3(0.05, FENCE_HEIGHT - 0.4, length), Vector3(0.0, (FENCE_HEIGHT - 0.4) * 0.5 + 0.1, 0.0), mesh)
	var posts := maxi(int(length / 5.0), 1)
	for step in posts + 1:
		var along := -length * 0.5 + length * step / posts
		_box(look, Vector3(0.12, FENCE_HEIGHT + 0.4, 0.12), Vector3(0.0, (FENCE_HEIGHT + 0.4) * 0.5, along), post)
	_box(look, Vector3(0.08, 0.08, length), Vector3(0.0, FENCE_HEIGHT - 0.3, 0.0), post)
	# Barbed wire on outward-leaning arms.
	_box(look, Vector3(0.04, 0.04, length), Vector3(0.25, FENCE_HEIGHT + 0.3, 0.0), post)
	_box(look, Vector3(0.04, 0.04, length), Vector3(0.45, FENCE_HEIGHT + 0.5, 0.0), post)
	body.position = _at(middle, 0.0)
	body.rotation = Vector3(0.0, turn, 0.0)
	add_child(body)
	var spot := map_point(middle)
	_pieces.append({"name": "Fence panel %d" % index, "body": body, "health": FENCE_HEALTH, "max": FENCE_HEALTH,
			"kind": "fence", "at": Vector3(spot.x, _ground(middle) + FENCE_HEIGHT * 0.5, spot.y),
			"size": Vector3(length, FENCE_HEIGHT, 0.3), "down": false, "look": look})


# --- The garrison -----------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	_timer -= delta
	if _timer > 0.0 or player == null or ground_targets == null:
		return
	_timer = 1.0
	var here := Origin.to_map(player.global_position)
	var distance := Vector2(here.x, here.z).distance_to(CENTRE)
	var calm := wanted == null or int(wanted.level) <= 0
	if _site < 0 and distance < GARRISON_NEAR and bool(ground_targets.get("enabled")) != false:
		_put_out_garrison()
	elif _site >= 0 and distance > GARRISON_FAR and calm:
		ground_targets.drop_site(_site)
		_site = -1
	# The radar turns.
	for piece in _pieces:
		if str(piece["kind"]) == "radar" and not bool(piece["down"]):
			var dish := (piece["look"] as Node3D).get_node_or_null("Dish") as Node3D
			if dish != null:
				dish.rotation.y += 0.9


## The soldiers and vehicles: guards at the gates, the towers and the
## apron, two pairs patrolling inside the fence, the motor pool's tanks and
## carriers, two SAM launchers and a supply truck on its rounds.
func _put_out_garrison() -> void:
	_site = ground_targets.add_base_site(CENTRE)
	var posts: Array = []
	for side in [-8.0, 8.0]:
		posts.append(SOUTH_GATE + Vector2(float(side), 12.0))
		posts.append(NORTH_GATE + Vector2(float(side), -12.0))
	for tower in TOWERS:
		var spot: Vector2 = tower
		posts.append(spot * 0.985)
	for spot in [Vector2(-380.0, -120.0), Vector2(-260.0, -120.0), Vector2(140.0, 125.0), Vector2(170.0, 125.0)]:
		posts.append(spot)
	for spot in posts:
		var map_spot := map_point(spot)
		ground_targets.add_unit(_site, "soldier", map_spot, 0.0, {"post": map_spot})
	var loop := [Vector2(-640.0, -390.0), Vector2(640.0, -390.0), Vector2(640.0, 390.0), Vector2(-640.0, 390.0)]
	var route: Array = []
	for spot in loop:
		route.append(map_point(spot))
	for start in [0, 2]:
		for buddy in 2:
			var at: Vector2 = route[start] + Vector2(float(buddy) * 3.0, float(buddy) * 3.0)
			ground_targets.add_unit(_site, "soldier", at, 0.0, {"route": route, "route_at": start + 1})
	var pool := MOTOR_POOL.get_center()
	var kinds := ["tank", "tank", "tank", "carrier", "carrier", "carrier"]
	for index in kinds.size():
		var spot := pool + Vector2(-90.0 + (index % 3) * 45.0, -25.0 + int(index / 3.0) * 45.0)
		var map_spot := map_point(spot)
		ground_targets.add_unit(_site, str(kinds[index]), map_spot, 0.0, {"post": map_spot})
	for spot in [Vector2(-560.0, 320.0), Vector2(560.0, -340.0)]:
		var map_spot := map_point(spot)
		ground_targets.add_unit(_site, "launcher", map_spot, 0.0, {"post": map_spot})
	var drive: Array = []
	for spot in [Vector2(-250.0, 140.0), Vector2(250.0, 60.0), Vector2(480.0, 260.0), Vector2(-100.0, 330.0)]:
		drive.append(map_point(spot))
	ground_targets.add_unit(_site, "truck", drive[0], 0.0, {"route": drive})


## For tests and the report: how many of the garrison stand, or -1 if it is away.
func garrison() -> int:
	return ground_targets.site_alive(_site) if _site >= 0 and ground_targets != null else -1


# --- What wanted.gd asks ------------------------------------------------------------------

## The watchtowers' lookouts and the radar: {"key", "cls", "sensor", "at", "eye"}.
func wanted_units() -> Array:
	var list: Array = []
	for piece in _pieces:
		if bool(piece["down"]):
			continue
		var kind := str(piece["kind"])
		if kind == "watchtower":
			var at: Vector3 = piece["at"]
			list.append({"key": "wt%d" % int(piece["tower"]), "cls": "guard", "sensor": "tower", "at": at,
					"eye": Origin.to_world(at + Vector3.UP * 2.0), "state": "watch"})
		elif kind == "radar":
			var top: Vector3 = piece["at"] + Vector3.UP * 10.0
			list.append({"key": "radar", "cls": "aa", "sensor": "aa", "at": top, "eye": Origin.to_world(top), "state": "watch"})
	return list


# --- Damage (combat.gd treats these like buildings) ------------------------------------

func _piece_of(collider: Object) -> Dictionary:
	for piece in _pieces:
		if piece["body"] == collider:
			return piece
	return {}


func damage_piece(collider: Object, _shape: int, amount: float) -> Array:
	var piece := _piece_of(collider)
	if piece.is_empty():
		return []
	return _hurt(piece, amount)


## A blast hurts each piece by how near it is to its box.
func blast(centre: Vector3, radius: float, peak: float) -> Array:
	var gone: Array = []
	var at := Origin.to_map(centre)
	for piece in _pieces:
		if bool(piece["down"]):
			continue
		var middle: Vector3 = piece["at"]
		var size: Vector3 = piece["size"]
		var reach := maxf(maxf(size.x, size.z), size.y) * 0.5
		var distance := maxf(middle.distance_to(at) - reach, 0.0)
		if distance < radius:
			gone.append_array(_hurt(piece, peak * (1.0 - distance / radius)))
	return gone


func _hurt(piece: Dictionary, amount: float) -> Array:
	if bool(piece["down"]) or amount <= 0.0:
		return []
	piece["health"] = float(piece["health"]) - amount
	var body: Node3D = piece["body"]
	var down := float(piece["health"]) <= 0.0
	if wanted != null and Wanted.by_player > 0:
		wanted.report("destroy_base" if down else "attack_base", "base:%s" % str(piece["name"]), body.global_position, "", true)
	if not down:
		return []
	_knock_down(piece)
	return [body.global_position + Vector3.UP * float((piece["size"] as Vector3).y) * 0.5]


## Down: a fence panel or a jet is gone; a building is a burnt-out shell;
## a fuel tank goes up in a fireball.
func _knock_down(piece: Dictionary) -> void:
	piece["down"] = true
	var body: Node3D = piece["body"]
	var kind := str(piece["kind"])
	for child in body.get_children():
		if child is CollisionShape3D:
			(child as CollisionShape3D).set_deferred("disabled", true)
	var size: Vector3 = piece["size"]
	if kind == "fence":
		(piece["look"] as Node3D).visible = false
		return
	var burnt := _material("base_burnt", Color(0.12, 0.11, 0.1), 1.0)
	for mesh in (piece["look"] as Node).find_children("*", "MeshInstance3D", true, false):
		(mesh as MeshInstance3D).material_override = burnt
	var look: Node3D = piece["look"]
	if kind in ["hangar", "block", "shed", "booth", "tower", "watchtower", "radar"]:
		look.scale = Vector3(1.0, 0.35, 1.0)
	FireFx.fireball(self, body.global_position + Vector3.UP * size.y * 0.5, maxf(size.x, size.z) * (0.9 if kind == "fuel" else 0.4),
			10.0, 3000.0)
	var flames := FireFx.make_fire(minf(maxf(size.x, size.z) * 0.3, 12.0), kind == "fuel")
	flames.position = Vector3(0.0, size.y * 0.35, 0.0)
	body.add_child(flames)
	var smoke := FireFx.make_smoke(minf(maxf(size.x, size.z) * 0.4, 14.0))
	smoke.position = Vector3(0.0, size.y * 0.4, 0.0)
	body.add_child(smoke)


func reset_damage() -> void:
	pass


## For tests: {name: [health, down]}.
func pieces() -> Dictionary:
	var out: Dictionary = {}
	for piece in _pieces:
		out[str(piece["name"])] = [float(piece["health"]), bool(piece["down"])]
	return out


## A piece's collision body by name (tests).
func piece_body(piece_name: String) -> Node3D:
	for piece in _pieces:
		if str(piece["name"]) == piece_name:
			return piece["body"]
	return null


# --- Looks -----------------------------------------------------------------------------

func _material(key: String, color: Color, roughness: float) -> StandardMaterial3D:
	if not _materials.has(key):
		var look := StandardMaterial3D.new()
		look.albedo_color = color
		look.roughness = roughness
		_materials[key] = look
	return _materials[key]


func _box(parent: Node3D, size: Vector3, at: Vector3, material: Material) -> MeshInstance3D:
	var key := "box%s" % str(size)
	if not _meshes.has(key):
		var mesh := BoxMesh.new()
		mesh.size = size
		_meshes[key] = mesh
	var piece := MeshInstance3D.new()
	piece.mesh = _meshes[key]
	piece.position = at
	piece.material_override = material
	parent.add_child(piece)
	return piece


func _cylinder(parent: Node3D, radius: float, height: float, at: Vector3, material: Material) -> MeshInstance3D:
	var key := "cyl%s_%s" % [str(radius), str(height)]
	if not _meshes.has(key):
		var mesh := CylinderMesh.new()
		mesh.top_radius = radius
		mesh.bottom_radius = radius
		mesh.height = height
		mesh.radial_segments = 20
		_meshes[key] = mesh
	var piece := MeshInstance3D.new()
	piece.mesh = _meshes[key]
	piece.position = at
	piece.material_override = material
	parent.add_child(piece)
	return piece
