extends RefCounted
## The player character's look (Build 57): a stylized figure modelled on
## Daniel. 5 ft 11 in (1.80 m) as built, dirty-blonde hair swept up at the
## front, green eyes, a black T-shirt under an open tan canvas work jacket
## (short and boxy, blanket-lined, with a dark brown corduroy collar, a
## chest pocket and ribbed cuffs), blue jeans stacked over tan nubuck work
## boots with thick dark lug soles. Cartoon shading (shaders/toon.gdshader)
## and an ink outline (shaders/toon_outline.gdshader).
##
## The game draws the figure at Player.BODY_SCALE, like every character,
## so it fits the seats and doors builds already have.
##
## The joints are exactly where the old figure's were, so the walk, run,
## swim, climb, seated and parachute poses (player.gd _animate) are
## unchanged, and nothing here touches the physics: the collider is
## player.gd's own cylinder. Each jointed piece of the body is one mesh with
## its colours in the vertices, so the whole figure is 10 meshes (20 draws
## with the outline) however much detail it has.

const SHADER = preload("res://shaders/toon.gdshader")
const OUTLINE = preload("res://shaders/toon_outline.gdshader")

const HEIGHT := 1.803          # metres, 5 ft 11 in, crown of the hair as built
const SKIN := Color(0.93, 0.76, 0.64)
const HAIR := Color(0.76, 0.62, 0.38)          # dirty blonde
const HAIR_DARK := Color(0.58, 0.45, 0.27)     # its darker roots and underside
const BROWS := Color(0.55, 0.42, 0.25)
const EYE_WHITE := Color(0.97, 0.97, 0.95)
const EYE_GREEN := Color(0.27, 0.62, 0.33)
const PUPIL := Color(0.05, 0.06, 0.06)
const LIPS := Color(0.72, 0.45, 0.42)
const SHIRT := Color(0.09, 0.09, 0.10)         # black T-shirt
const JACKET := Color(0.77, 0.57, 0.33)        # tan duck canvas
const JACKET_SEAM := Color(0.62, 0.44, 0.24)   # its seams, cuffs and waistband
const CORDUROY := Color(0.34, 0.22, 0.13)      # dark brown collar
const LABEL := Color(0.93, 0.68, 0.18)         # a small plain patch on the pocket
const DENIM := Color(0.20, 0.31, 0.52)
const DENIM_FADED := Color(0.33, 0.45, 0.66)
const BELT := Color(0.24, 0.15, 0.09)
const BUCKLE := Color(0.75, 0.75, 0.72)
const BOOT := Color(0.84, 0.61, 0.30)          # tan (wheat) nubuck
const BOOT_DARK := Color(0.64, 0.44, 0.20)
const SOLE := Color(0.27, 0.17, 0.10)
const LACES := Color(0.58, 0.40, 0.19)

static var _skin_look: ShaderMaterial = null
static var _ink: ShaderMaterial = null


## One jointed piece of the body: parts added in its own space, merged into
## one mesh with a second surface for the outline.
class Kit:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var line_verts := PackedVector3Array()
	var line_pushes := PackedVector3Array()
	var line_colors := PackedColorArray()
	var line_indices := PackedInt32Array()

	## Adds a primitive mesh placed by `place`. Outlined parts are pushed out
	## along their normals; `rounded` (boxes and cylinders, whose edges have
	## split normals) pushes out from their middle instead, so the outline
	## has no gaps at the corners.
	func add(mesh: PrimitiveMesh, place: Transform3D, color: Color, outline: bool, rounded: bool) -> void:
		var arrays := mesh.get_mesh_arrays()
		var from: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normal_from: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var index_from: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var turn := place.basis.inverse().transposed()
		var bounds := mesh.get_aabb()
		var middle := bounds.get_center()
		var half := (bounds.size * 0.5).max(Vector3(0.001, 0.001, 0.001))
		var base := verts.size()
		for i in from.size():
			verts.append(place * from[i])
			normals.append((turn * normal_from[i]).normalized())
			colors.append(color)
		for i in index_from:
			indices.append(base + i)
		if not outline:
			return
		var line_base := line_verts.size()
		for i in from.size():
			var push: Vector3
			if rounded:
				var local := (from[i] - middle) / half
				push = (turn * (local / half)).normalized()
			else:
				push = (turn * normal_from[i]).normalized()
			line_verts.append(place * from[i])
			line_pushes.append(push)
			line_colors.append(color)
		for i in index_from:
			line_indices.append(line_base + i)

	func build(name: String, look: Material, ink: Material) -> MeshInstance3D:
		var mesh := ArrayMesh.new()
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_INDEX] = indices
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(0, look)
		if not line_verts.is_empty():
			var lines := []
			lines.resize(Mesh.ARRAY_MAX)
			lines[Mesh.ARRAY_VERTEX] = line_verts
			lines[Mesh.ARRAY_NORMAL] = line_pushes
			lines[Mesh.ARRAY_COLOR] = line_colors
			lines[Mesh.ARRAY_INDEX] = line_indices
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, lines)
			mesh.surface_set_material(1, ink)
		var instance := MeshInstance3D.new()
		instance.name = name
		instance.mesh = mesh
		return instance

	# --- Shapes -------------------------------------------------------------------

	func ball(radius: float, at: Vector3, color: Color, stretch := Vector3.ONE, turn := Vector3.ZERO, outline := true) -> void:
		var mesh := SphereMesh.new()
		mesh.radius = radius
		mesh.height = radius * 2.0
		mesh.radial_segments = 16
		mesh.rings = 8
		add(mesh, Transform3D(Basis.from_euler(turn) * Basis.from_scale(stretch), at), color, outline, false)

	func capsule(radius: float, height: float, at: Vector3, color: Color, turn := Vector3.ZERO, stretch := Vector3.ONE) -> void:
		var mesh := CapsuleMesh.new()
		mesh.radius = radius
		mesh.height = height
		mesh.radial_segments = 14
		mesh.rings = 4
		add(mesh, Transform3D(Basis.from_euler(turn) * Basis.from_scale(stretch), at), color, true, false)

	func tube(top: float, bottom: float, height: float, at: Vector3, color: Color, stretch := Vector3.ONE, turn := Vector3.ZERO, outline := true) -> void:
		var mesh := CylinderMesh.new()
		mesh.top_radius = top
		mesh.bottom_radius = bottom
		mesh.height = height
		mesh.radial_segments = 16
		mesh.rings = 1
		add(mesh, Transform3D(Basis.from_euler(turn) * Basis.from_scale(stretch), at), color, outline, true)

	func box(size: Vector3, at: Vector3, color: Color, turn := Vector3.ZERO, outline := false) -> void:
		var mesh := BoxMesh.new()
		mesh.size = size
		add(mesh, Transform3D(Basis.from_euler(turn), at), color, outline, true)


static func _finish(kit: Kit, name: String) -> MeshInstance3D:
	return kit.build(name, _skin_material(), _ink_material())


static func _skin_material() -> ShaderMaterial:
	if _skin_look == null:
		_skin_look = ShaderMaterial.new()
		_skin_look.shader = SHADER
	return _skin_look


static func _ink_material() -> ShaderMaterial:
	if _ink == null:
		_ink = ShaderMaterial.new()
		_ink.shader = OUTLINE
	return _ink


## Builds the figure, 1.8 m tall, feet at the origin, facing -Z. Returns the
## model and its joints: {model, hips, head, leg_left, leg_right, knee_left,
## knee_right, arm_left, arm_right, elbow_left, elbow_right}. The model's
## own right is +X.
static func build() -> Dictionary:
	var model := Node3D.new()
	model.name = "Model"
	var hips := Node3D.new()
	hips.name = "Hips"
	hips.position = Vector3(0.0, 0.95, 0.0)
	model.add_child(hips)

	hips.add_child(_finish(_torso(), "Body"))
	var head := _joint(hips, "Head", Vector3(0.0, 0.545, 0.0))
	var face := _finish(_head(), "Face")
	face.scale = Vector3(0.96, 0.96, 0.96)
	head.add_child(face)

	var joints := {"model": model, "hips": hips, "head": head}
	for side in [-1.0, 1.0]:
		var name := "left" if side < 0.0 else "right"
		var leg := _joint(hips, "Leg_" + name, Vector3(0.1 * side, -0.04, 0.0))
		leg.add_child(_finish(_thigh(side), "Thigh"))
		var knee := _joint(leg, "Knee_" + name, Vector3(0.0, -0.43, 0.0))
		knee.add_child(_finish(_shin(side), "Shin"))
		var arm := _joint(hips, "Arm_" + name, Vector3(0.235 * side, 0.53, 0.0))
		arm.add_child(_finish(_upper_arm(), "Sleeve"))
		var elbow := _joint(arm, "Elbow_" + name, Vector3(0.0, -0.3, 0.0))
		elbow.add_child(_finish(_forearm(side), "Forearm"))
		joints["leg_" + name] = leg
		joints["knee_" + name] = knee
		joints["arm_" + name] = arm
		joints["elbow_" + name] = elbow
	return joints


static func _joint(parent: Node3D, name: String, at: Vector3) -> Node3D:
	var pivot := Node3D.new()
	pivot.name = name
	pivot.position = at
	parent.add_child(pivot)
	return pivot


## The hips and chest, from the jeans' seat up to the collar (hip joint at
## the origin).
static func _torso() -> Kit:
	var kit := Kit.new()
	# Jeans and belt.
	kit.tube(0.178, 0.165, 0.2, Vector3(0.0, -0.03, 0.0), DENIM, Vector3(1.0, 1.0, 0.7))
	kit.tube(0.182, 0.18, 0.045, Vector3(0.0, 0.085, 0.0), BELT, Vector3(1.0, 1.0, 0.71))
	kit.box(Vector3(0.05, 0.035, 0.012), Vector3(0.0, 0.085, -0.128), BUCKLE)
	kit.box(Vector3(0.012, 0.1, 0.008), Vector3(0.0, 0.01, -0.117), DENIM_FADED)   # fly seam
	# The black T-shirt, seen where the jacket hangs open.
	kit.tube(0.195, 0.172, 0.46, Vector3(0.0, 0.33, 0.0), SHIRT, Vector3(1.0, 1.0, 0.62), Vector3.ZERO, false)
	# The jacket: short and boxy, ending at a waistband just above the belt.
	kit.tube(0.218, 0.205, 0.44, Vector3(0.0, 0.345, 0.0), JACKET, Vector3(1.0, 1.0, 0.66))
	kit.tube(0.209, 0.207, 0.055, Vector3(0.0, 0.135, 0.0), JACKET_SEAM, Vector3(1.0, 1.0, 0.68))
	kit.tube(0.22, 0.22, 0.02, Vector3(0.0, 0.5, 0.0), JACKET_SEAM, Vector3(1.0, 1.0, 0.67), Vector3.ZERO, false)   # yoke seam
	# Open down the front: the shirt between the two edges, which have a
	# zip tape and a line of stitching.
	kit.box(Vector3(0.1, 0.39, 0.02), Vector3(0.0, 0.335, -0.137), SHIRT, Vector3(-0.05, 0.0, 0.0))
	for side in [-1.0, 1.0]:
		kit.box(Vector3(0.022, 0.42, 0.03), Vector3(0.061 * side, 0.33, -0.135), JACKET, Vector3(-0.05, 0.0, 0.0), true)
		kit.box(Vector3(0.006, 0.4, 0.004), Vector3(0.069 * side, 0.33, -0.151), JACKET_SEAM, Vector3(-0.05, 0.0, 0.0))
		# Pockets low on each front, a slanted welt.
		kit.box(Vector3(0.075, 0.012, 0.006), Vector3(0.135 * side, 0.21, -0.128), JACKET_SEAM, Vector3(0.0, 0.0, 0.5 * side))
		# Arm holes' seams.
		kit.tube(0.075, 0.075, 0.01, Vector3(0.205 * side, 0.52, 0.0), JACKET_SEAM, Vector3.ONE, Vector3(0.0, 0.0, PI * 0.5), false)
	# The chest pocket on the left (-X), its flap and a small plain patch.
	kit.box(Vector3(0.085, 0.1, 0.012), Vector3(-0.122, 0.405, -0.125), JACKET, Vector3(-0.08, 0.25, 0.0), true)
	kit.box(Vector3(0.09, 0.03, 0.016), Vector3(-0.122, 0.455, -0.13), JACKET_SEAM, Vector3(-0.08, 0.25, 0.0), true)
	kit.box(Vector3(0.03, 0.022, 0.004), Vector3(-0.118, 0.41, -0.134), LABEL, Vector3(-0.08, 0.25, 0.0))
	# The corduroy collar: round the neck, with its points lying on the chest.
	kit.tube(0.105, 0.135, 0.07, Vector3(0.0, 0.565, 0.005), CORDUROY, Vector3(1.0, 1.0, 0.82))
	for side in [-1.0, 1.0]:
		kit.box(Vector3(0.07, 0.085, 0.022), Vector3(0.07 * side, 0.525, -0.152), CORDUROY, Vector3(-0.18, 0.0, 0.5 * side), true)
	# Neck.
	kit.capsule(0.055, 0.14, Vector3(0.0, 0.59, 0.0), SKIN)
	kit.box(Vector3(0.06, 0.05, 0.01), Vector3(0.0, 0.53, -0.105), SHIRT)   # the shirt's crew neck under the collar
	return kit


## The head (its joint at the bottom of the neck).
static func _head() -> Kit:
	var kit := Kit.new()
	kit.ball(0.145, Vector3(0.0, 0.14, 0.0), SKIN, Vector3(1.0, 1.06, 1.02))
	kit.ball(0.1, Vector3(0.0, 0.07, -0.03), SKIN, Vector3(1.05, 0.8, 1.0))   # jaw and chin
	for side in [-1.0, 1.0]:
		kit.ball(0.032, Vector3(0.143 * side, 0.135, 0.005), SKIN, Vector3(0.55, 1.0, 0.8))   # ears
		# Big cartoon eyes, green.
		var eye := Vector3(0.053 * side, 0.148, -0.129)
		kit.ball(0.033, eye, EYE_WHITE, Vector3(1.0, 1.1, 0.42), Vector3.ZERO, false)
		kit.ball(0.022, eye + Vector3(-0.002 * side, -0.003, -0.011), EYE_GREEN, Vector3(1.0, 1.08, 0.38), Vector3.ZERO, false)
		kit.ball(0.011, eye + Vector3(-0.002 * side, -0.003, -0.0175), PUPIL, Vector3(1.0, 1.1, 0.35), Vector3.ZERO, false)
		kit.ball(0.0065, eye + Vector3(0.008 - 0.002 * side, 0.007, -0.0205), EYE_WHITE, Vector3(1.0, 1.0, 0.4), Vector3.ZERO, false)
		kit.box(Vector3(0.06, 0.014, 0.014), Vector3(0.054 * side, 0.197, -0.132), BROWS, Vector3(0.0, 0.18 * side, -0.1 * side))
	kit.ball(0.021, Vector3(0.0, 0.112, -0.147), SKIN.darkened(0.06), Vector3(0.85, 1.1, 1.0), Vector3.ZERO, false)   # nose
	kit.box(Vector3(0.05, 0.009, 0.008), Vector3(0.0, 0.068, -0.122), LIPS, Vector3(0.25, 0.0, 0.0))   # mouth
	# Hair: short at the back and sides, a cap over the crown and a messy
	# swept-up front, all dirty blonde with darker roots.
	kit.ball(0.152, Vector3(0.0, 0.175, 0.018), HAIR_DARK, Vector3(1.03, 0.82, 1.04))
	kit.ball(0.122, Vector3(0.0, 0.12, 0.075), HAIR, Vector3(1.12, 0.92, 0.75))
	for side in [-1.0, 1.0]:
		kit.ball(0.06, Vector3(0.128 * side, 0.185, 0.0), HAIR, Vector3(0.55, 1.0, 1.35))
	var tufts := [
		[Vector3(-0.07, 0.24, -0.075), Vector3(-0.55, 0.0, 0.3), 0.06],
		[Vector3(-0.015, 0.265, -0.09), Vector3(-0.65, 0.0, 0.05), 0.065],
		[Vector3(0.045, 0.26, -0.08), Vector3(-0.6, 0.0, -0.2), 0.062],
		[Vector3(0.09, 0.23, -0.05), Vector3(-0.45, 0.0, -0.45), 0.055],
		[Vector3(-0.04, 0.255, 0.0), Vector3(-0.2, 0.0, 0.2), 0.07],
		[Vector3(0.04, 0.25, 0.03), Vector3(-0.1, 0.0, -0.2), 0.07],
	]
	for tuft in tufts:
		kit.ball(float(tuft[2]), tuft[0], HAIR, Vector3(1.0, 0.62, 1.35), tuft[1])
	return kit


## A thigh, in jeans (from the hip joint).
static func _thigh(side: float) -> Kit:
	var kit := Kit.new()
	kit.capsule(0.087, 0.48, Vector3(0.0, -0.21, 0.0), DENIM)
	kit.box(Vector3(0.006, 0.4, 0.006), Vector3(0.086 * side, -0.21, 0.0), DENIM_FADED)   # the outside seam
	kit.ball(0.06, Vector3(0.0, -0.12, -0.04), DENIM_FADED, Vector3(1.0, 1.9, 0.8), Vector3.ZERO, false)   # worn front
	return kit


## A shin and its boot (from the knee joint).
static func _shin(side: float) -> Kit:
	var kit := Kit.new()
	kit.capsule(0.074, 0.42, Vector3(0.0, -0.18, 0.0), DENIM)
	kit.box(Vector3(0.006, 0.3, 0.006), Vector3(0.073 * side, -0.17, 0.0), DENIM_FADED)
	# The jeans stack in a loose hem over the top of the boot.
	kit.tube(0.084, 0.087, 0.06, Vector3(0.0, -0.335, 0.0), DENIM, Vector3.ONE)
	kit.tube(0.0885, 0.0885, 0.008, Vector3(0.0, -0.366, 0.0), DENIM_FADED, Vector3.ONE, Vector3.ZERO, false)
	# The boot: a padded shaft, a round chunky toe, the heel, and a thick
	# dark lug sole on a lighter welt.
	kit.tube(0.077, 0.074, 0.1, Vector3(0.0, -0.38, 0.0), BOOT)
	kit.ball(0.076, Vector3(0.0, -0.43, -0.09), BOOT, Vector3(1.0, 0.62, 1.45))
	kit.ball(0.073, Vector3(0.0, -0.425, 0.02), BOOT, Vector3(1.0, 0.75, 0.95))
	kit.ball(0.03, Vector3(0.0, -0.435, -0.175), BOOT_DARK, Vector3(1.6, 0.9, 1.0), Vector3.ZERO, false)   # scuffed toe
	kit.box(Vector3(0.158, 0.012, 0.318), Vector3(0.0, -0.44, -0.05), BOOT_DARK, Vector3.ZERO, true)   # welt
	kit.box(Vector3(0.155, 0.032, 0.31), Vector3(0.0, -0.464, -0.05), SOLE, Vector3.ZERO, true)
	for lace in 3:
		kit.box(Vector3(0.07, 0.008, 0.012), Vector3(0.0, -0.385 - 0.017 * lace, -0.078 - 0.022 * lace), LACES, Vector3(-0.6, 0.0, 0.0))
	return kit


## An upper arm in its sleeve (from the shoulder joint).
static func _upper_arm() -> Kit:
	var kit := Kit.new()
	kit.ball(0.078, Vector3.ZERO, JACKET)
	kit.capsule(0.068, 0.36, Vector3(0.0, -0.15, 0.0), JACKET)
	return kit


## A forearm, its ribbed cuff and the hand (from the elbow joint).
static func _forearm(side: float) -> Kit:
	var kit := Kit.new()
	kit.tube(0.063, 0.058, 0.25, Vector3(0.0, -0.115, 0.0), JACKET)
	kit.ball(0.064, Vector3.ZERO, JACKET)
	kit.tube(0.058, 0.058, 0.045, Vector3(0.0, -0.255, 0.0), JACKET_SEAM)
	kit.ball(0.05, Vector3(0.0, -0.315, 0.0), SKIN, Vector3(0.8, 1.15, 1.0))
	kit.ball(0.02, Vector3(-0.03 * side, -0.3, -0.025), SKIN, Vector3(1.0, 1.4, 1.0), Vector3(0.0, 0.0, 0.4 * side))   # thumb
	return kit
