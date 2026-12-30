extends RefCounted
## Build 83: turns a jointed build into one with the two native blocks.
##   - Each servo, door hinge servo or sweep actuator whose moving side holds
##     only wings and plain shapes becomes a control-surface hinge (its
##     "Control surface (no joint)" switch on).
##   - Each wheel with what makes it a wheel unit (its hub motor, spring,
##     steering servo, gear-leg retract servo or piston, brake, and the
##     uprights and arms between them) becomes a wheel block with the same
##     settings, sizes, materials, colours and links.
## Works on a build that is spawned as it was built (jointed): `plan` reads the
## bodies and joints, `apply` changes the build grid. The caller saves.
## Used by tools/convert_blocks.gd.

const BuildGrid = preload("res://scripts/build_grid.gd")
const PartLibrary = preload("res://scripts/part_library.gd")
const MaterialLibrary = preload("res://scripts/material_library.gd")
const Spawner = preload("res://scripts/spawner.gd")

const PIECES := 8
const UPC := 200.0                    # grid units per block (Units.UNITS_PER_CELL)
const CELL := 0.25                    # metres per block
const SERVO_LIKE := ["servo", "door_hinge_servo", "sweep_actuator"]
## Parts that may ride on a wheel unit and stay where they are, welded on.
const KEEPABLE := ["Basic", "Structural", "Advanced"]
const KEEP_TYPES := ["launch_bar"]
## Machines a wheel unit is made of (any other machine in it: not converted).
const UNIT_MACHINES := ["wheel", "motor", "servo", "door_hinge_servo", "piston", "spring", "brake"]
## Which machine's place a wheel block takes, best first.
const MOUNT_ORDER := ["steer", "retract", "spring", "hub", "brake", "other"]
## A wheel with no spring stands on a stiff one: this much give at its share
## of the weight.
const STIFF_GIVE := 0.02


## What to change, worked out from the spawned (jointed) build:
##   {"hinges": [uid], "units": [unit], "skipped": [[what, why]]}
## A unit: {"wheels": [uid], "remove": [uid], "keep": [uid], "blocks": [record],
##   "owner": {removed uid: index into blocks}, "outputs": {removed uid: {output: output}}}
static func plan(spawner: Node, grid: Node) -> Dictionary:
	var out := {"hinges": [], "units": [], "skipped": []}
	var chassis: RigidBody3D = spawner.heaviest_body()
	if chassis == null:
		return out
	var joints: Array = spawner.get("_joints")
	# Which joint parts each body touches.
	var around: Dictionary = {}   # body -> [[other body, joint entry]]
	for joint in joints:
		var a: RigidBody3D = spawner.piece_body(joint["a"])
		var b: RigidBody3D = spawner.piece_body(joint["b"])
		if a == null or b == null:
			continue
		if not around.has(a):
			around[a] = []
		if not around.has(b):
			around[b] = []
		(around[a] as Array).append([b, joint])
		(around[b] as Array).append([a, joint])
	out["hinges"] = _plan_hinges(spawner, chassis, joints)
	# The outline each hinge's moving side caught the air with, on its own.
	var hinge_outline := {}
	for joint in joints:
		if (out["hinges"] as Array).has(int(joint["uid"])):
			var moving: RigidBody3D = spawner.piece_body(joint["b"])
			hinge_outline[int(joint["uid"])] = [outline(spawner, moving), outline_point(spawner, moving)]
	out["hinge_outline"] = hinge_outline
	var total_mass := 0.0
	for body in spawner.all_bodies():
		total_mass += (body as RigidBody3D).mass
	var done: Dictionary = {}   # body -> true once in a unit
	var units: Array = []
	var uids: Array = grid.all_uids()
	uids.sort()
	for uid in uids:
		if grid.type_of(uid) != "wheel":
			continue
		var wheel_body: RigidBody3D = _last_body(spawner, uid)
		if wheel_body == null or done.has(wheel_body):
			continue
		if wheel_body == chassis:
			out["skipped"].append(["wheel #%d" % uid, "welded to the main body"])
			continue
		# The unit: every body reached from the wheel's without going through
		# the main body.
		var bodies := {wheel_body: true}
		var stack: Array = [wheel_body]
		var unit_joints := {}
		while not stack.is_empty():
			var body: RigidBody3D = stack.pop_back()
			for pair in around.get(body, []):
				unit_joints[int((pair[1] as Dictionary)["uid"])] = pair[1]
				var other: RigidBody3D = pair[0]
				if other == chassis or bodies.has(other):
					continue
				bodies[other] = true
				stack.append(other)
		for body in bodies:
			done[body] = true
		var unit := _plan_unit(spawner, grid, chassis, bodies, unit_joints, total_mass)
		var caught := Vector3.ZERO
		var where := Vector3.ZERO
		var weight := 0.0
		for body in bodies:
			var own := outline(spawner, body)
			caught += own
			where += outline_point(spawner, body) * (own.x + own.y + own.z)
			weight += own.x + own.y + own.z
		if weight > 0.0:
			where /= weight
		# A leg a servo swings up catches the air as it is up, where it flies.
		if unit.has("swing"):
			var turn: Basis = unit["swing"]
			var swung := Vector3.ZERO
			for row in 3:
				for column in 3:
					swung[row] += absf(turn[column][row]) * caught[column]
			caught = swung
			var pivot: Vector3 = unit["swing_pivot"]
			where = pivot + turn * (where - pivot)
		unit["outline"] = [caught, where]
		# Gear that folds takes its weight up with it (Build 85): where its
		# bodies' mass goes as it folds. A guess from how its mover turns or
		# slides; tools/convert_blocks.gd then raises the jointed gear and
		# measures it (measure_folds), and set_folds writes it down.
		if (unit.has("swing") or unit.has("lift")) and not unit.has("why"):
			var frame: Transform3D = spawner.get("_grid_frame")
			var moved := Vector3.ZERO
			var pieces: Array = []
			for body in bodies:
				var rb: RigidBody3D = body
				var at: Vector3 = frame.affine_inverse() * (rb.global_transform * rb.center_of_mass)
				var went: Vector3 = unit.get("lift", Vector3.ZERO)
				if unit.has("swing"):
					went = (unit["swing_pivot"] as Vector3) + (unit["swing"] as Basis) * (at - (unit["swing_pivot"] as Vector3)) - at
				moved += went * rb.mass
				var own: Array = spawner.body_pieces(rb)
				if not own.is_empty():
					pieces.append(int(own[0]))
			unit["moved"] = moved
			unit["fold_pieces"] = pieces
		if unit.has("why"):
			out["skipped"].append([unit["what"], unit["why"]])
		else:
			units.append(unit)
	out["units"] = units
	# The stiff springs share the weight over every wheel block.
	var count := 0
	for unit in units:
		count += (unit["blocks"] as Array).size()
	for unit in units:
		for record in unit["blocks"]:
			var props: Dictionary = record["props"]
			if props.has("_stiff"):
				props.erase("_stiff")
				var share := total_mass * 9.8 / maxf(count, 1)
				var k := share / STIFF_GIVE
				props["stiffness"] = snappedf(k, 1.0)
				props["damping"] = snappedf(2.0 * 0.7 * sqrt(k * total_mass / maxf(count, 1)), 1.0)
				props["spring_length"] = 1.0
				props["rest_length"] = snappedf(1.0 + STIFF_GIVE / CELL, 0.005)
				props["travel_up"] = 0.4
				props["travel_down"] = 0.4
	return out


## A body's outline against the air along the build's three axes (m², as
## spawner.gd's body drag counts it).
static func outline(spawner: Node, body: RigidBody3D) -> Vector3:
	if body == null:
		return Vector3.ZERO
	var axes: Array = (spawner.get("_drag").get(body, {}) as Dictionary).get("axes", [])
	if axes.size() < 3:
		return Vector3.ZERO
	var own := Vector3(float(axes[0][0]), float(axes[1][0]), float(axes[2][0]))
	return (body.global_transform.basis.orthonormalized() * own).abs()


## Where a body's outline catches the air, in the build (metres, the pad's
## frame): along each axis its outline's middle, put together.
static func outline_point(spawner: Node, body: RigidBody3D) -> Vector3:
	var axes: Array = (spawner.get("_drag").get(body, {}) as Dictionary).get("axes", [])
	if body == null or axes.size() < 3:
		return Vector3.ZERO
	var x: Vector3 = axes[0][1]
	var y: Vector3 = axes[1][1]
	var z: Vector3 = axes[2][1]
	var own := Vector3((y.x + z.x) * 0.5, (x.y + z.y) * 0.5, (x.z + y.z) * 0.5)
	var frame: Transform3D = spawner.get("_grid_frame")
	return frame.affine_inverse() * (body.global_transform * own)


## A wheel spinning on its own body catches less of the air than it would
## standing still: the game resolves a body's drag along the body's own axes,
## and those turn with the wheel, so across the wheel's plane its outline
## counts, on average over a turn, (|cos|³ + |sin|³) of itself = 8 / (3π).
const SPINNING_SEEN := 8.0 / (3.0 * PI)


## How much less than its outline a jointed build's wheels caught at speed:
## the part across each turning wheel's plane, (1 - SPINNING_SEEN) of it, for
## the wheels of units that are not landing gear (a plane's wheels stand
## still in the air it flies in, folded or not).
static func spinning_discount(spawner: Node, the_plan: Dictionary) -> Vector3:
	var less := Vector3.ZERO
	var chassis: RigidBody3D = spawner.heaviest_body()
	var frame: Transform3D = spawner.get("_grid_frame")
	for unit in the_plan["units"]:
		var gear := false
		for record in unit["blocks"]:
			if float((record as Dictionary).get("props", {}).get("retract_up", 0.0)) > 0.0:
				gear = true
		if gear:
			continue
		for wheel_uid in unit["wheels"]:
			var body: RigidBody3D = spawner.piece_body(int(wheel_uid) * PIECES)
			if body == null or body == chassis:
				continue
			var axle: Vector3 = (frame.basis * (spawner.record_of(int(wheel_uid))["rot"] as Basis) * Vector3.RIGHT).normalized().abs()
			var own: Vector3 = outline(spawner, body)
			less += own * (Vector3.ONE - axle) * (1.0 - SPINNING_SEEN)
	return less


## Raises each unit's jointed gear leg, as its mover would, with the rest of
## the build held still, and returns how far each unit's bodies' mass went
## and how far its wheels rose: {unit index: [moved (kg m, the build's
## frame), [rise of each wheel (m)]]}. Needs the build spawned as built, with
## the C++ off (the sliders' and servos' state is read and set here), and
## physics_frame waited out by the caller: call start, wait, then finish.
static func fold_start(spawner: Node, grid: Node, the_plan: Dictionary) -> Dictionary:
	var movers := {}
	for index in (the_plan["units"] as Array).size():
		var unit: Dictionary = the_plan["units"][index]
		if unit.has("mover") and int(unit["mover"]) != 0:
			movers[int(unit["mover"])] = index
	if movers.is_empty():
		return {}
	var frame: Transform3D = spawner.get("_grid_frame")
	var before := {}
	for index in movers.values():
		var unit: Dictionary = the_plan["units"][index]
		var at: Array = []
		for piece in unit.get("fold_pieces", []):
			var rb: RigidBody3D = spawner.piece_body(int(piece))
			at.append(frame.affine_inverse() * (rb.global_transform * rb.center_of_mass) if rb != null else Vector3.INF)
		var wheels_at: Array = []
		for wheel_uid in unit["wheels"]:
			var wb: RigidBody3D = spawner.piece_body(int(wheel_uid) * PIECES)
			wheels_at.append(frame.affine_inverse() * wb.global_position if wb != null else Vector3.INF)
		# Each kept leg part's body, and each wheel block's place's: where they
		# start, to see how the jointed leg turns going up.
		var legs := {}
		for uid in (unit["keep"] as Array) + (unit["places"] as Array):
			var lb: RigidBody3D = spawner.piece_body(int(uid) * PIECES)
			if lb != null:
				legs[int(uid)] = lb.global_transform
		before[index] = [at, wheels_at, legs]
	var longest := 1.0
	for slider in spawner.get("_sliders"):
		if movers.has(int(slider["uid"])):
			var props: Dictionary = slider["props"]
			(slider["links"] as Dictionary).clear()
			props["when_idle"] = "Hold position"
			slider["hold"] = float(props.get("target_length", 1.0)) * CELL - float(slider["start"])
			longest = maxf(longest, absf(float(slider["hold"])) / maxf(float(props.get("speed", 0.5)) * CELL, 0.01))
	for turner in spawner.get("_turners"):
		if movers.has(int(turner["uid"])):
			var unit: Dictionary = the_plan["units"][movers[int(turner["uid"])]]
			var props: Dictionary = turner["props"]
			(turner["links"] as Dictionary).clear()
			props["when_idle"] = "Return to default angle"
			props["default_angle"] = float(unit["blocks"][0]["props"].get("retract_to", 0.0))
			longest = maxf(longest, absf(float(unit["blocks"][0]["props"].get("retract_to", 0.0))
					- float(unit["blocks"][0]["props"].get("retract_from", 0.0))) / maxf(float(props.get("speed", 60.0)), 1.0))
	var chassis: RigidBody3D = spawner.heaviest_body()
	chassis.freeze = true
	# The legs meet what they meet (the airframe, the doors as built): a leg
	# that jams there leaves its weight and its drag where it stopped, which
	# is what kept the converted F-35 within 1% of the jointed one on the
	# bench (with the legs let through, 3 to 11% fast). The brakes that lock
	# them down let go.
	var folding := {}
	for index in movers.values():
		for piece in (the_plan["units"][index] as Dictionary).get("fold_pieces", []):
			var rb: RigidBody3D = spawner.piece_body(int(piece))
			if rb != null and rb != chassis:
				folding[rb] = true
	for turner in spawner.get("_turners"):
		if str(turner["role"]) == "brake":
			var ta: RigidBody3D = spawner.piece_body(int(turner["a"])) if turner.has("a") else null
			var tb: RigidBody3D = spawner.piece_body(int(turner["b"])) if turner.has("b") else null
			if folding.has(ta) or folding.has(tb):
				(turner["links"] as Dictionary).clear()
	return {"movers": movers, "before": before, "seconds": minf(longest + 3.0, 20.0)}


static func fold_finish(spawner: Node, the_plan: Dictionary, started: Dictionary) -> void:
	var frame: Transform3D = spawner.get("_grid_frame")
	for index in (started["before"] as Dictionary):
		var unit: Dictionary = the_plan["units"][index]
		var before: Array = started["before"][index]
		var moved := Vector3.ZERO
		var pieces: Array = unit.get("fold_pieces", [])
		var ok := true
		var counted := {}   # each body once, however many of its pieces are listed
		for at in pieces.size():
			var rb: RigidBody3D = spawner.piece_body(int(pieces[at]))
			if rb == null or (before[0][at] as Vector3) == Vector3.INF:
				ok = false
				break
			if counted.has(rb):
				continue
			counted[rb] = true
			moved += (frame.affine_inverse() * (rb.global_transform * rb.center_of_mass) - (before[0][at] as Vector3)) * rb.mass
		var rises: Array = []
		for at in (unit["wheels"] as Array).size():
			var wb: RigidBody3D = spawner.piece_body(int(unit["wheels"][at]) * PIECES)
			if wb == null or (before[1][at] as Vector3) == Vector3.INF:
				ok = false
				break
			var up: Vector3 = (unit["blocks"][at]["rot"] as Basis).y
			rises.append((frame.affine_inverse() * wb.global_position - (before[1][at] as Vector3)).dot(up))
		if ok:
			unit["moved"] = moved
			unit["rises"] = rises
			var chassis: RigidBody3D = spawner.heaviest_body()
			var folds := {}
			var legs: Dictionary = before[2] if before.size() > 2 else {}
			for uid in legs:
				var lb: RigidBody3D = spawner.piece_body(int(uid) * PIECES)
				if lb == null or lb == chassis:
					continue
				var record: Dictionary = spawner.record_of(int(uid))
				var middle := Vector3(record["pos"] as Vector3i) * CELL / UPC
				var move: Transform3D = frame.affine_inverse() * lb.global_transform * (legs[uid] as Transform3D).affine_inverse() * frame
				move = drawn_fold(move, unit)
				folds[int(uid)] = [move, leg_fold(move, middle)]
			unit["leg_folds"] = folds
			# And the air it catches as it is up, where it is up.
			var caught := Vector3.ZERO
			var where := Vector3.ZERO
			var weight := 0.0
			for body in counted:
				var own := outline(spawner, body)
				caught += own
				where += outline_point(spawner, body) * (own.x + own.y + own.z)
				weight += own.x + own.y + own.z
			if weight > 0.0:
				unit["outline"] = [caught, where / weight]


## How a leg is drawn going up (Build 94, bug 3). The measured move is the
## jointed leg's with the gear doors shut, as built: a nose leg meets its own
## doors after 0 to 5 degrees (in flight they open first and it goes all the
## way), so its strut was drawn hanging down. A leg that turns (Retract angle
## up not 0) is drawn turned that far, about the measured hinge, or, where it
## didn't turn at all, about the side-to-side axis (every nose leg here folds
## back, build_kit.nose_gear) through the upper of the unit's wheel blocks.
## The weight and the drag stay where the jammed leg left them (fold_finish).
## tools/straighten_nose_legs.py does the same to a converted save.
static func drawn_fold(move: Transform3D, unit: Dictionary) -> Transform3D:
	var blocks: Array = unit.get("blocks", [])
	if blocks.is_empty():
		return move
	var want := deg_to_rad(absf(float((blocks[0] as Dictionary)["props"].get("retract_to", 0.0))))
	if want <= 0.0:
		return move
	var turn: Quaternion = move.basis.orthonormalized().get_rotation_quaternion()
	var angle: float = turn.get_angle()
	var axis := Vector3.RIGHT
	var pin := Vector3.ZERO
	if angle > 0.002:
		axis = turn.get_axis().normalized()
		if angle > PI:
			angle = TAU - angle
			axis = -axis
		var slide: Vector3 = axis * move.origin.dot(axis)
		var across: Vector3 = move.origin - slide
		pin = 0.5 * (across + axis.cross(across) / tan(angle * 0.5))
	else:
		var top := -INF
		for record in blocks:
			var at := Vector3((record as Dictionary)["pos"] as Vector3i) * CELL / UPC
			if at.y > top:
				top = at.y
				pin = at
	var drawn := Basis(axis, want)
	return Transform3D(drawn, pin - drawn * pin)


## A jointed leg's move going up (in the build's axes, metres) as a part's
## Leg fold setting: [axis x y z, pin relative to the part's middle x y z,
## angle (radians), slide x y z]; a turn about the pin and a slide along it.
static func leg_fold(move: Transform3D, middle: Vector3) -> Array:
	var turn: Quaternion = move.basis.orthonormalized().get_rotation_quaternion()
	var angle: float = turn.get_angle()
	var axis := Vector3.ZERO
	var pin := middle
	var slide: Vector3 = move.origin
	if angle > 0.002:
		axis = turn.get_axis().normalized()
		if angle > PI:
			angle = TAU - angle
			axis = -axis
		slide = axis * move.origin.dot(axis)
		var across: Vector3 = move.origin - slide
		pin = 0.5 * (across + axis.cross(across) / tan(angle * 0.5))   # on the axis: (1 - turn) pin = across
		pin += axis * (middle - pin).dot(axis)   # the point of the axis nearest the part
	var out: Array = [axis.x, axis.y, axis.z]
	for value in [pin.x - middle.x, pin.y - middle.y, pin.z - middle.z, angle, slide.x, slide.y, slide.z]:
		out.append(snappedf(float(value), 0.0001))
	for i in 3:
		out[i] = snappedf(float(out[i]), 0.0001)
	return out


## Writes each folding unit's wheel blocks' Folded mass (and, measured, how
## far up the wheel really goes: the jointed leg can stop short against the
## airframe) into the plan's blocks.
static func set_folds(the_plan: Dictionary) -> void:
	for unit in the_plan["units"]:
		if not unit.has("moved"):
			continue
		var carried := 0.0
		for record in unit["blocks"]:
			carried += float(record["props"].get("mass", 0.0))
		if carried <= 0.0:
			continue
		for index in (unit["blocks"] as Array).size():
			var record: Dictionary = unit["blocks"][index]
			var fold: Vector3 = (record["rot"] as Basis).transposed() * (unit["moved"] as Vector3) / carried / CELL
			record["props"]["fold_x"] = snappedf(fold.x, 0.005)
			record["props"]["fold_y"] = snappedf(fold.y, 0.005)
			record["props"]["fold_z"] = snappedf(fold.z, 0.005)
			var leg_folds: Dictionary = unit.get("leg_folds", {})
			var places: Array = unit.get("places", [])
			if index < places.size() and leg_folds.has(int(places[index])):
				record["props"]["leg_fold"] = leg_fold(leg_folds[int(places[index])][0], Vector3(record["pos"] as Vector3i) * CELL / UPC)
			var rises: Array = unit.get("rises", [])
			if index < rises.size() and float(rises[index]) > 0.05:
				var up: float = float(rises[index]) / CELL
				var asked: float = float(record["props"].get("retract_up", 0.0))
				if up < asked:
					record["props"]["retract_speed"] = snappedf(float(record["props"].get("retract_speed", 1.0)) * up / asked, 0.01)
					record["props"]["retract_up"] = snappedf(up, 0.005)


## Every body's outline, added up: what the whole build catches the air with.
static func total_outline(spawner: Node) -> Vector3:
	var sum := Vector3.ZERO
	for body in spawner.all_bodies():
		sum += outline(spawner, body)
	return sum


## The game counts each body's outline on its own, so parts welded into the
## main body would catch less air than they did as bodies of their own: the
## hinges and wheel blocks that took their places carry the difference, each
## in proportion to the outline its own bodies had, where those caught it.
## Changes the grid.
static func keep_drag(grid: Node, the_plan: Dictionary, lost: Vector3) -> void:
	var weights := Vector3.ZERO
	var hinge_outline: Dictionary = the_plan.get("hinge_outline", {})
	for uid in hinge_outline:
		weights += hinge_outline[uid][0] as Vector3
	for unit in the_plan["units"]:
		weights += (unit.get("outline", [Vector3.ZERO, Vector3.ZERO]) as Array)[0] as Vector3
	# An axis none of them faced (a sedan's wheels show the air nothing from
	# above) is shared out evenly between them.
	var takers := maxi(hinge_outline.size() + (the_plan["units"] as Array).size(), 1)
	var updates := {}
	var give := func(uid: int, own: Vector3, where: Vector3, share: int) -> void:
		var part: Vector3 = Vector3.ZERO
		for axis in 3:
			if lost[axis] <= 0.0:
				continue
			if weights[axis] > 0.0:
				part[axis] = lost[axis] * own[axis] / weights[axis] / float(share)
			else:
				part[axis] = lost[axis] / float(takers) / float(share)
		if part == Vector3.ZERO or not grid.has_part(uid):
			return
		var record: Dictionary = (updates[uid] if updates.has(uid) else grid.get_part(uid)).duplicate(true)
		var turned: Basis = record["rot"]
		var local: Vector3 = (turned.transposed() * part).abs()
		record["props"]["drag_x"] = snappedf(local.x, 0.0001)
		record["props"]["drag_y"] = snappedf(local.y, 0.0001)
		record["props"]["drag_z"] = snappedf(local.z, 0.0001)
		var offset: Vector3 = turned.transposed() * (where - _centre(record) * CELL) / CELL
		record["props"]["drag_at_x"] = snappedf(offset.x, 0.005)
		record["props"]["drag_at_y"] = snappedf(offset.y, 0.005)
		record["props"]["drag_at_z"] = snappedf(offset.z, 0.005)
		updates[uid] = record
	for uid in hinge_outline:
		give.call(int(uid), hinge_outline[uid][0], hinge_outline[uid][1], 1)
	for unit in the_plan["units"]:
		var blocks: Array = unit.get("new_uids", [])
		var caught: Array = unit.get("outline", [Vector3.ZERO, Vector3.ZERO])
		for block_uid in blocks:
			if int(block_uid) != 0:
				give.call(int(block_uid), caught[0], caught[1], blocks.size())
	if not updates.is_empty():
		grid.begin_batch()
		grid.update_parts(updates)
		grid.end_batch()


## Servo-like parts whose moving side holds wings and plain shapes only, and
## nothing else hangs off it.
static func _plan_hinges(spawner: Node, chassis: RigidBody3D, joints: Array) -> Array:
	var picked: Array = []
	for joint in joints:
		var uid: int = joint["uid"]
		var record: Dictionary = spawner.record_of(uid)
		if not SERVO_LIKE.has(str(record["type"])):
			continue
		var b: RigidBody3D = spawner.piece_body(joint["b"])
		if b == null or b == chassis:
			continue
		var ok := true
		var wings := 0
		for other in joints:
			if other != joint and (spawner.piece_body(other["a"]) == b or spawner.piece_body(other["b"]) == b):
				ok = false
		for piece in spawner.body_pieces(b):
			var type := str(spawner.record_of(int(piece) / PIECES)["type"])
			if PartLibrary.is_aero_panel(type):
				wings += 1
			elif int(piece) / PIECES != uid and not KEEPABLE.has(PartLibrary.category(type)):
				ok = false
		if ok and wings > 0:
			picked.append(uid)
	picked.sort()
	return picked


static func _last_body(spawner: Node, uid: int) -> RigidBody3D:
	var found: RigidBody3D = null
	for index in PIECES:
		var body: RigidBody3D = spawner.piece_body(uid * PIECES + index)
		if body != null:
			found = body
	return found


## A machine part's axis and the point it turns or slides about, in the build.
static func _axis_of(record: Dictionary) -> Array:
	var type := str(record["type"])
	var rot: Basis = record["rot"]
	var centre: Vector3 = Vector3(record["pos"] as Vector3i) / UPC
	var spec: Array = (Spawner.MACHINES[type]["joints"] as Array)[0]
	var size: Vector3 = Vector3(record["size"] as Vector3i) / UPC
	return [rot[int(spec[3])], centre + rot * ((spec[4] as Vector3) * size)]


static func _centre(record: Dictionary) -> Vector3:
	return Vector3(record["pos"] as Vector3i) / UPC


static func _plan_unit(spawner: Node, grid: Node, chassis: RigidBody3D, bodies: Dictionary,
		unit_joints: Dictionary, _total_mass: float) -> Dictionary:
	# Every part with a piece in the unit's bodies.
	var parts := {}
	for body in bodies:
		for piece in spawner.body_pieces(body):
			parts[int(piece) / PIECES] = true
	var wheels: Array = []
	var roles := {}   # uid -> role
	for uid in parts:
		var type: String = grid.type_of(uid)
		if type == "wheel":
			wheels.append(uid)
		elif Spawner.MACHINES.has(type):
			if not UNIT_MACHINES.has(type):
				return {"what": "wheel #%d" % parts.keys()[0], "why": "its leg has a %s" % PartLibrary.part_name(type).to_lower()}
		elif not KEEPABLE.has(PartLibrary.category(type)) and not KEEP_TYPES.has(type):
			return {"what": "wheel unit with %s" % PartLibrary.part_name(type).to_lower(),
					"why": "it carries a %s" % PartLibrary.part_name(type).to_lower()}
	wheels.sort()
	var what := "wheel #%d" % wheels[0]
	var wheel_bodies := {}
	for uid in wheels:
		wheel_bodies[_last_body(spawner, uid)] = uid
	# The machines' parts in it: what each one does.
	var steer := 0
	var retract := 0
	var spring := 0
	var hubs := {}     # wheel uid -> motor uid
	var brakes := {}   # wheel uid -> brake uid
	var others: Array = []
	for uid in parts:
		var type: String = grid.type_of(uid)
		if not Spawner.MACHINES.has(type) or type == "wheel":
			continue
		var record: Dictionary = grid.get_part(uid)
		var axis: Vector3 = _axis_of(record)[0]
		if type == "motor":
			var top: RigidBody3D = spawner.piece_body(uid * PIECES + 1)
			if wheel_bodies.has(top):
				hubs[wheel_bodies[top]] = uid
				continue
			return {"what": what, "why": "a motor in it drives something other than a wheel"}
		if type == "brake":
			var hub: RigidBody3D = spawner.piece_body(uid * PIECES + 1)
			if wheel_bodies.has(hub):
				brakes[wheel_bodies[hub]] = uid
			else:
				others.append(uid)   # a lock on the leg: the wheel block's latch holds it
			continue
		if type == "spring":
			if spring != 0:
				return {"what": what, "why": "two springs"}
			spring = uid
			continue
		var links: Dictionary = record.get("links", {})
		var is_retract: bool = type == "piston" or ((links.has("go_positive") or links.has("go_negative")) \
				and not links.has("angle") and absf(axis.dot(Vector3.UP)) < 0.5)
		if is_retract:
			if retract != 0:
				return {"what": what, "why": "two gear-leg movers"}
			retract = uid
		elif absf(axis.dot(Vector3.UP)) > 0.9 and SERVO_LIKE.has(type):
			if steer != 0:
				return {"what": what, "why": "two steering servos"}
			steer = uid
		else:
			return {"what": what, "why": "a %s that neither steers nor raises the leg" % PartLibrary.part_name(type).to_lower()}
	# Up: the steering axis, or the spring's, or the build's.
	var up := Vector3.UP
	var reverse := false
	if steer != 0:
		up = _axis_of(grid.get_part(steer))[0]
		if up.dot(Vector3.UP) < 0.0:
			up = -up
			reverse = true
	elif spring != 0:
		up = _axis_of(grid.get_part(spring))[0]
		if up.dot(Vector3.UP) < 0.0:
			up = -up
	up = up.round()
	# Places the wheel blocks can take: the machines', best first.
	var places: Array = []
	if steer != 0:
		places.append(steer)
	if retract != 0:
		places.append(retract)
	if spring != 0:
		places.append(spring)
	for uid in wheels:
		if hubs.has(uid):
			places.append(hubs[uid])
	for uid in wheels:
		if brakes.has(uid):
			places.append(brakes[uid])
	places.append_array(others)
	# More wheels than machines (twin wheels on one leg): the leg's own plain
	# blocks nearest each extra wheel make room for its wheel block.
	var taken := {}
	for uid in places:
		taken[uid] = true
	var extra := wheels.size() - places.size()
	while extra > 0:
		var best := 0
		var best_distance := INF
		for uid in parts:
			if taken.has(uid) or grid.type_of(uid) == "wheel" or Spawner.MACHINES.has(grid.type_of(uid)) \
					or not KEEPABLE.has(PartLibrary.category(grid.type_of(uid))):
				continue
			var distance := _centre(grid.get_part(uid)).distance_to(_centre(grid.get_part(wheels[places.size()])))
			if distance < best_distance:
				best_distance = distance
				best = uid
		if best == 0:
			return {"what": what, "why": "no place for each wheel's block (a wheel straight on the body)"}
		places.append(best)
		taken[best] = true
		extra -= 1
	# What goes: the wheels and every machine in the unit, and the joint parts
	# that tie it to the body. The rest (uprights, arms, plates) stays, welded.
	var remove: Array = []
	var keep: Array = []
	var removed_mass := 0.0
	for uid in parts:
		var type: String = grid.type_of(uid)
		if Spawner.MACHINES.has(type) or taken.has(uid):
			remove.append(uid)
			removed_mass += BuildGrid.mass_of(grid.get_part(uid))
		else:
			keep.append(uid)
	remove.sort()
	keep.sort()
	var weights := []
	var wheel_mass_sum := 0.0
	for uid in wheels:
		wheel_mass_sum += BuildGrid.mass_of(grid.get_part(uid))
	var blocks: Array = []
	var owner := {}
	var outputs := {}
	var swing := Basis.IDENTITY
	var swing_pivot := Vector3.ZERO
	var lift := Vector3.ZERO
	var dt := 1.0 / float(Engine.physics_ticks_per_second)
	for index in wheels.size():
		var wheel_uid: int = wheels[index]
		var wheel: Dictionary = grid.get_part(wheel_uid)
		var mount: Dictionary = grid.get_part(places[index])
		var wheel_props: Dictionary = wheel.get("props", {})
		# Its axes: X the axle (the hub motor's turning way), Y up.
		var axle: Vector3 = (wheel["rot"] as Basis).x
		if hubs.has(wheel_uid):
			axle = _axis_of(grid.get_part(hubs[wheel_uid]))[0]
		axle = axle.round()
		if absf(axle.dot(up)) > 0.01:
			return {"what": what, "why": "its axle is not square to the leg"}
		var rot := Basis(axle, up, axle.cross(up))
		var mount_rot: Basis = mount["rot"]
		var world_size: Vector3 = (mount_rot * Vector3(mount["size"] as Vector3i)).abs()
		var size := Vector3i((rot.transposed() * world_size).abs().round())
		var record := BuildGrid.make_record("wheel_block", mount["pos"], rot, size, str(mount.get("material", "steel")),
				mount.get("color", Color(0.5, 0.5, 0.5)))
		var props: Dictionary = record["props"]
		var mount_centre := _centre(mount)
		var offset: Vector3 = rot.transposed() * (_centre(wheel) - mount_centre)
		props["wheel_x"] = snappedf(offset.x, 0.005)
		props["wheel_y"] = snappedf(offset.y, 0.005)
		props["wheel_z"] = snappedf(offset.z, 0.005)
		var wheel_size: Vector3 = Vector3(wheel["size"] as Vector3i) / UPC
		props["diameter"] = snappedf(wheel_size.y, 0.005)
		props["width"] = snappedf(wheel_size.x, 0.005)
		props["tyre_material"] = str(wheel.get("material", "rubber"))
		props["tyre_color"] = wheel.get("color", Color(0.08, 0.08, 0.08))
		var own := BuildGrid.mass_of(wheel)
		props["wheel_mass"] = snappedf(own, 0.01)
		props["mass"] = snappedf(own + (removed_mass - wheel_mass_sum) / wheels.size(), 0.01)
		props["hub_friction"] = float(wheel_props.get("friction", 0.0)) if bool(wheel_props.get("free_spinning", true)) else 0.0
		var links := {}
		# The hub motor (and its brake).
		props["max_torque"] = 0.0
		if hubs.has(wheel_uid):
			var motor: Dictionary = grid.get_part(hubs[wheel_uid])
			var m: Dictionary = motor.get("props", {})
			for key in ["max_torque", "max_speed", "acceleration", "when_idle", "speed_input"]:
				if m.has(key):
					props[key] = m[key]
			for key in ["speed", "clockwise", "counterclockwise", "brake"]:
				if (motor.get("links", {}) as Dictionary).has(key):
					links[key] = motor["links"][key]
		if brakes.has(wheel_uid):
			var brake: Dictionary = grid.get_part(brakes[wheel_uid])
			props["max_torque"] = maxf(float(props["max_torque"]), float(brake.get("props", {}).get("max_torque", 0.0)))
			var brake_links: Dictionary = brake.get("links", {})
			if brake_links.has("amount"):
				links["brake"] = brake_links["amount"]
			elif brake_links.has("brake"):
				links["brake"] = brake_links["brake"]
		# The spring: as the spring was, at the stiffness the spring could
		# really reach (a spring is held below what its two bodies' masses
		# can take in one tick, and so is a wheel block's, by other masses).
		if spring != 0:
			# What hung below the spring (the wheel, the upright) it never carried;
			# in a wheel block all of it is on the chassis, so the spring is that
			# much longer at rest to sit where it sat.
			var below := {}
			var stack: Array = []
			for body in wheel_bodies:
				below[body] = true
				stack.append(body)
			while not stack.is_empty():
				var at: RigidBody3D = stack.pop_back()
				for joint_uid in unit_joints:
					if int(joint_uid) == spring:
						continue
					var joint: Dictionary = unit_joints[joint_uid]
					var a: RigidBody3D = spawner.piece_body(joint["a"])
					var b: RigidBody3D = spawner.piece_body(joint["b"])
					for pair in [[a, b], [b, a]]:
						if pair[0] == at and pair[1] != null and pair[1] != chassis and not below.has(pair[1]):
							below[pair[1]] = true
							stack.append(pair[1])
			var unsprung := 0.0
			for body in below:
				unsprung += (body as RigidBody3D).mass
			props["_unsprung"] = unsprung / wheels.size()
			var sp: Dictionary = grid.get_part(spring)
			var s: Dictionary = sp.get("props", {})
			var built: float = Vector3(sp["size"] as Vector3i).y / UPC
			var a: RigidBody3D = spawner.piece_body(spring * PIECES)
			var b: RigidBody3D = spawner.piece_body(spring * PIECES + 1)
			var looseness := 0.0
			for body in [a, b]:
				if body != null and not body.freeze:
					looseness += 1.0 / body.mass
			var shared := 1.0 / looseness if looseness > 0.0 else 1000.0
			props["stiffness"] = minf(float(s.get("stiffness", 1000.0)), 0.25 * shared / (dt * dt))
			props["damping"] = minf(float(s.get("damping", 10.0)), 0.5 * shared / dt)
			props["spring_length"] = snappedf(built, 0.005)
			props["rest_length"] = snappedf(float(s.get("rest_length", 1.0))
					+ float(props["_unsprung"]) * 9.8 / maxf(float(props["stiffness"]), 1.0) / CELL, 0.001)
			props.erase("_unsprung")
			props["travel_up"] = snappedf(built + 0.4, 0.005)
			props["travel_down"] = snappedf(maxf(float(s.get("rest_length", 1.0)) - built, 0.0) + 0.5, 0.005)
		else:
			props["_stiff"] = true
		# The steering, as its servo.
		if steer != 0:
			var servo: Dictionary = grid.get_part(steer)
			var sv: Dictionary = servo.get("props", {})
			props["steers"] = true
			for key in ["default_angle", "positive_angle", "negative_angle", "speed", "easing"]:
				if sv.has(key):
					props[key] = sv[key]
			props["steer_idle"] = str(sv.get("when_idle", "Return to default angle"))
			props["steer_reverse"] = reverse
			var pivot: Vector3 = rot.transposed() * (_axis_of(servo)[1] - mount_centre)
			props["pivot_x"] = snappedf(pivot.x, 0.005)
			props["pivot_z"] = snappedf(pivot.z, 0.005)
			for key in ["angle", "go_positive", "go_negative"]:
				if (servo.get("links", {}) as Dictionary).has(key):
					links[key] = servo["links"][key]
		# The gear leg: up as far, and as fast, as its servo or piston took it.
		if retract != 0:
			var mover: Dictionary = grid.get_part(retract)
			var mp: Dictionary = mover.get("props", {})
			var ml: Dictionary = mover.get("links", {})
			var centre := _centre(wheel)
			if grid.type_of(retract) == "piston":
				var axis: Vector3 = _axis_of(mover)[0]
				var from := float(mp.get("current_length", 0.0))
				var to := float(mp.get("target_length", 1.0))
				var rise := axis.dot(Vector3.UP) * (to - from)
				props["retract_up"] = snappedf(absf(rise), 0.005)
				props["retract_speed"] = float(mp.get("speed", 0.5))
				props["retract_from"] = from
				props["retract_to"] = to
				if ml.has("extend"):
					links["retract"] = ml["extend"]
				props["retract_inverted"] = rise < 0.0
				lift = Vector3.UP * absf(rise) * CELL
			else:
				var turn: Array = _axis_of(mover)
				var default := float(mp.get("default_angle", 0.0))
				var best := 0.0
				var target := default
				var way := 1.0
				for angle in [float(mp.get("positive_angle", 0.0)), float(mp.get("negative_angle", 0.0))]:
					for sign in [1.0, -1.0]:
						var moved: Vector3 = turn[1] + Basis(turn[0], sign * deg_to_rad(angle - default)) * (centre - turn[1])
						if moved.y - centre.y > best:
							best = moved.y - centre.y
							target = angle
							way = sign
				props["retract_up"] = snappedf(best, 0.005)
				var seconds: float = absf(target - default) / maxf(float(mp.get("speed", 60.0)), 0.001)
				props["retract_speed"] = snappedf(best / maxf(seconds, 0.05), 0.01)
				props["retract_from"] = default
				props["retract_to"] = target
				swing = Basis((turn[0] as Vector3).round(), way * deg_to_rad(target - default))   # the way that raised it
				swing_pivot = (turn[1] as Vector3) * CELL
				var up_key := "go_positive" if target == float(mp.get("positive_angle", 0.0)) else "go_negative"
				var down_key := "go_negative" if up_key == "go_positive" else "go_positive"
				if ml.has(up_key):
					links["raise"] = ml[up_key]
				if ml.has(down_key):
					links["lower"] = ml[down_key]
		record["links"] = links
		blocks.append(record)
	# Which wheel block answers for each part that goes (for links read from
	# it, and for names of parts): the nearest one.
	for uid in remove:
		var at := _centre(grid.get_part(uid))
		var nearest := 0
		for index in blocks.size():
			if _centre(blocks[index]).distance_to(at) < _centre(blocks[nearest]).distance_to(at):
				nearest = index
		owner[uid] = nearest
		var type: String = grid.type_of(uid)
		var map := {}
		match type:
			"motor":
				map = {"shaft_speed": "shaft_speed", "speed": "speed"}
			"wheel":
				map = {"speed": "speed", "shaft_speed": "shaft_speed"}
			"spring":
				map = {"length": "length"}
			"piston":
				map = {"length": "retract_angle"}
			_:
				map = {"angle": "retract_angle" if uid == retract else "angle"}
		outputs[uid] = map
	var unit := {"what": what, "wheels": wheels, "remove": remove, "keep": keep, "blocks": blocks,
			"owner": owner, "outputs": outputs, "places": places.slice(0, wheels.size())}
	if swing != Basis.IDENTITY:
		unit["swing"] = swing
		unit["swing_pivot"] = swing_pivot
	if lift != Vector3.ZERO:
		unit["lift"] = lift
	if swing != Basis.IDENTITY or lift != Vector3.ZERO:
		unit["mover"] = retract
	return unit


## Changes the grid as planned. Returns {"map": {old uid: new uid (0: gone)},
## "notes": [text]}: every old part's uid now (a removed part's: the wheel
## block that took its place), and anything that did not carry over.
static func apply(grid: Node, the_plan: Dictionary) -> Dictionary:
	var notes: Array = []
	var map := {}
	for uid in grid.all_uids():
		map[uid] = uid
	# Every part's links as they are, before any part goes (removing a part
	# drops the links that read it).
	var before := {}
	for uid in grid.all_uids():
		before[uid] = (grid.get_part(uid).get("links", {}) as Dictionary).duplicate(true)
	grid.begin_batch()
	var updates := {}
	for uid in the_plan["hinges"]:
		var record: Dictionary = grid.get_part(uid).duplicate(true)
		var props: Dictionary = record.get("props", {})
		props["control_surface"] = true
		record["props"] = props
		updates[uid] = record
	if not updates.is_empty():
		var error: String = grid.update_parts(updates)
		if error != "":
			notes.append("hinges: " + error)
	var removed := {}   # old uid -> [new block uid, output map]
	for unit in the_plan["units"]:
		var gone: Array = unit["remove"]
		grid.remove_parts(gone)
		var new_uids: Array = []
		for record in unit["blocks"]:
			var uid: int = grid.add_part(record)
			if uid == 0:
				notes.append("%s: a wheel block would not fit where its mount was" % unit["what"])
			new_uids.append(uid)
		for uid in gone:
			var new_uid: int = new_uids[int(unit["owner"][uid])]
			removed[uid] = [new_uid, unit["outputs"][uid]]
			map[uid] = new_uid
		unit["new_uids"] = new_uids
	for unit in the_plan["units"]:
		for index in (unit["new_uids"] as Array).size():
			if int(unit["new_uids"][index]) != 0:
				grid.set_links(unit["new_uids"][index], _remap(unit["blocks"][index]["links"], removed, notes))
	# Links read from a part that went: from the wheel block now.
	for uid in grid.all_uids():
		if not before.has(uid):
			continue
		var links: Dictionary = before[uid]
		var touched := false
		for key in links:
			if removed.has(int((links[key] as Dictionary).get("uid", 0))):
				touched = true
		if touched:
			grid.set_links(uid, _remap(links, removed, notes))
	grid.end_batch()
	return {"map": map, "notes": notes}


static func _remap(links: Dictionary, removed: Dictionary, notes: Array) -> Dictionary:
	var out := {}
	for key in links:
		var link: Dictionary = links[key]
		var source := int(link.get("uid", 0))
		if not removed.has(source):
			out[key] = link
			continue
		var entry: Array = removed[source]
		var output := str(link.get("output", ""))
		var outputs: Dictionary = entry[1]
		if int(entry[0]) != 0 and outputs.has(output):
			out[key] = {"uid": entry[0], "output": outputs[output]}
		else:
			notes.append("a link reading %s of a part that went is dropped" % output)
	return out
