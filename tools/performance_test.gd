extends SceneTree
## Tests for Build 67's performance pass (overhaul package 7):
##     godot --headless --path . -s tools/performance_test.gd
## Occlusion culling is on, every cave has an occluder made of its rock and
## a town's built squares have occluders for their buildings; a mesh made
## without a visibility range gets one from its size (fading), one that set
## its own or is marked always drawn keeps it; the effects are drawn once at
## the start; small things cast no shadows; and the physics rate never
## changes. Prints PERF: FAIL lines and PERF: N failures.

const Origin = preload("res://scripts/origin.gd")
const ViewDistance = preload("res://scripts/view_distance.gd")

var main: Node
var frame := 0
var failures := 0
var small: MeshInstance3D
var kept: MeshInstance3D
var marked: MeshInstance3D


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _check(ok: bool, what: String) -> void:
	if ok:
		print("PERF: ok   %s" % what)
	else:
		failures += 1
		print("PERF: FAIL %s" % what)


func _process(_delta: float) -> bool:
	frame += 1
	if frame == 5:
		main.get_node("Menus").start_game()
	if frame == 10:
		_check(bool(ProjectSettings.get_setting("rendering/occlusion_culling/use_occlusion_culling")), "occlusion culling is on")
		var caves: Node = main.find_child("Caves", true, false)
		var cave_occluders := 0
		var cave_count := 0
		if caves != null:
			for child in caves.get_children():
				if child is OccluderInstance3D:
					cave_occluders += 1
				if str(child.name).begins_with("CaveRock"):
					cave_count += 1
		_check(cave_count > 0 and cave_occluders == cave_count, "every cave has a rock occluder (%d of %d)" % [cave_occluders, cave_count])
		# Ranges: a small box with none gets one; one with its own keeps it;
		# one marked always drawn gets none.
		for i in 3:
			var mesh := MeshInstance3D.new()
			var box := BoxMesh.new()
			box.size = Vector3.ONE
			mesh.mesh = box
			main.add_child(mesh)
			if i == 0:
				small = mesh
			elif i == 1:
				mesh.visibility_range_end = 123.0
				kept = mesh
			else:
				mesh.add_to_group("always_drawn")
				marked = mesh
	if frame == 14:
		var share: float = ViewDistance.share
		_check(small.visibility_range_end >= 499.0 * share and small.visibility_range_end <= 501.0 * share
				and small.visibility_range_fade_mode == GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF,
				"a 1 m box with no range gets 500 m, fading (%.0f m)" % small.visibility_range_end)
		_check(is_equal_approx(kept.visibility_range_end, 123.0 * share), "a range a script set is kept (%.0f m)" % kept.visibility_range_end)
		_check(marked.visibility_range_end == 0.0, "always drawn: no range")
		var vfx: Node = main.get_node_or_null("Vfx")
		_check(vfx != null and bool(vfx.get("warmed")), "the effects were drawn once at the start")
		# Small things cast no shadows: grass, plants' small kinds, clutter.
		var shadowing: Array = []
		for node in main.find_children("*", "MultiMeshInstance3D", true, false):
			var multi := node as MultiMeshInstance3D
			if multi.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF and multi.get_aabb().size.y < 0.6 \
					and multi.get_parent() != null and str(multi.get_parent().name) != "Forest":
				shadowing.append(str(multi.name))
		_check(shadowing.is_empty(), "nothing under 60 cm casts a shadow %s" % str(shadowing.slice(0, 5)))
		# A town: go to Polson and let its squares build.
		main.get_node("Player").global_position = Origin.to_world(Vector3(4400.0, main.get_node("Terrain").height_at(4400.0, 17900.0) + 2.0, 17900.0))
	if frame == 120:
		var towns: Node = main.find_child("Towns", true, false)
		var occluders := 0
		if towns != null:
			for child in towns.get_children():
				if child is OccluderInstance3D:
					occluders += 1
		_check(occluders > 0, "the town's built squares have building occluders (%d)" % occluders)
		_check(Engine.physics_ticks_per_second == int(ProjectSettings.get_setting("physics/common/physics_ticks_per_second")), "physics still the project's physics rate")
		print("PERF: %d failures" % failures)
		return true
	return false
