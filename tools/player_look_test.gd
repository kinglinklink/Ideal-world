extends SceneTree
## Build 57: the player character's new look (scripts/player_look.gd).
##     godot --headless --path . -s tools/player_look_test.gd
## Checks it stands 5 ft 11 in (1.80 m) as built with its feet on the
## ground, that every joint is where the old figure had it (so the poses and
## animations are the same), that it is a handful of meshes, that it wears
## what it should, and that the character's collider and sizes (the
## physics) are what they were.

const PlayerLook = preload("res://scripts/player_look.gd")
const Player = preload("res://scripts/player.gd")

var failures := 0


func _check(ok: bool, text: String) -> void:
	print("LOOK: %s %s" % ["ok  " if ok else "FAIL", text])
	if not ok:
		failures += 1


## Where `node` sits relative to `top`, walking up its parents.
func _place(node: Node3D, top: Node3D) -> Transform3D:
	var place := Transform3D.IDENTITY
	var at: Node = node
	while at != null and at != top:
		place = (at as Node3D).transform * place
		at = at.get_parent()
	return place


## Colours are kept to 8 bits a channel in the mesh.
func _near(a: Color, b: Color) -> bool:
	return absf(a.r - b.r) < 0.006 and absf(a.g - b.g) < 0.006 and absf(a.b - b.b) < 0.006


func _bounds(model: Node3D) -> AABB:
	var box := AABB()
	var first := true
	for found in model.find_children("*", "MeshInstance3D", true, false):
		var part: MeshInstance3D = found
		var part_box: AABB = _place(part, model) * part.mesh.get_aabb()
		box = part_box if first else box.merge(part_box)
		first = false
	return box


func _initialize() -> void:
	var joints: Dictionary = PlayerLook.build()
	var model: Node3D = joints["model"]

	# Height and feet. The mesh bounds include the outline shell's base
	# (no push), so they are the figure's own size.
	var box := _bounds(model)
	_check(absf(box.end.y - PlayerLook.HEIGHT) < 0.025, "stands %.3f m tall as built (5 ft 11 in is 1.803 m)" % box.end.y)
	_check(absf(box.position.y) < 0.03, "feet on the ground (lowest point %.3f m)" % box.position.y)
	_check(box.size.x > 0.5 and box.size.x < 0.75, "shoulders %.2f m across" % box.size.x)
	_check(absf(box.end.y * Player.BODY_SCALE - 1.53) < 0.03, "drawn %.2f m tall in the game, at the body scale every character uses" % (box.end.y * Player.BODY_SCALE))

	# Joints where the old figure had them.
	var expected := {
		"hips": Vector3(0.0, 0.95, 0.0),
		"leg_left": Vector3(-0.1, -0.04, 0.0), "leg_right": Vector3(0.1, -0.04, 0.0),
		"knee_left": Vector3(0.0, -0.43, 0.0), "knee_right": Vector3(0.0, -0.43, 0.0),
		"arm_left": Vector3(-0.235, 0.53, 0.0), "arm_right": Vector3(0.235, 0.53, 0.0),
		"elbow_left": Vector3(0.0, -0.3, 0.0), "elbow_right": Vector3(0.0, -0.3, 0.0),
	}
	for name in expected:
		var joint: Node3D = joints.get(name)
		_check(joint != null and joint.position.is_equal_approx(expected[name]), "joint %s at %s" % [name, expected[name]])

	# A few meshes, each with an outline.
	var parts := model.find_children("*", "MeshInstance3D", true, false)
	var draws := 0
	var outlined := 0
	for found in parts:
		var part: MeshInstance3D = found
		draws += part.mesh.get_surface_count()
		if part.mesh.get_surface_count() == 2:
			outlined += 1
	_check(parts.size() == 10, "%d meshes (one per jointed piece)" % parts.size())
	_check(outlined == parts.size() and draws == 20, "every piece outlined: %d draws" % draws)

	# What it wears: each colour is somewhere in the vertex colours.
	var colours: Array = []
	for found in parts:
		var part: MeshInstance3D = found
		var arrays := part.mesh.surface_get_arrays(0)
		for colour in (arrays[Mesh.ARRAY_COLOR] as PackedColorArray):
			if not colours.any(func(seen: Color) -> bool: return _near(seen, colour)):
				colours.append(colour)
	for item in [["black T-shirt", PlayerLook.SHIRT], ["tan jacket", PlayerLook.JACKET], ["corduroy collar", PlayerLook.CORDUROY],
			["blue jeans", PlayerLook.DENIM], ["tan boots", PlayerLook.BOOT], ["dirty-blonde hair", PlayerLook.HAIR],
			["green eyes", PlayerLook.EYE_GREEN]]:
		_check(colours.any(func(seen: Color) -> bool: return _near(seen, item[1])), "wears or has: %s" % item[0])

	# Green eyes on the front of the face (-Z), below the hairline.
	var face: MeshInstance3D = (joints["head"] as Node3D).get_node("Face")
	var arrays := face.mesh.surface_get_arrays(0)
	var eye_points := 0
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var cols: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	for i in verts.size():
		if _near(cols[i], PlayerLook.EYE_GREEN) and verts[i].z < -0.12:
			eye_points += 1
	_check(eye_points > 20, "green eyes face forward (%d points)" % eye_points)

	# The physics is untouched: the character's sizes are as before.
	_check(is_equal_approx(Player.BODY_SCALE, 0.85) and is_equal_approx(Player.BODY_HEIGHT, 1.8 * 0.85)
			and is_equal_approx(Player.BODY_RADIUS, 0.3 * 0.85) and is_equal_approx(Player.MASS, 70.0),
			"collider %.3f m tall, %.3f m radius, 70 kg, as before" % [Player.BODY_HEIGHT, Player.BODY_RADIUS])
	model.free()
	print("LOOK: done, %d failed" % failures)
	quit(1 if failures > 0 else 0)
