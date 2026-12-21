extends SceneTree
## What moving a body costs for the part nodes under it: 36 bodies moved
## every physics tick (240 a second), with 0, or 1268 part meshes shared out
## under them (hidden, as merged parts are, or shown), plus a collision
## shape each. Drawing is switched off so only the upkeep is timed.
##     xvfb-run -a godot --path . --rendering-driver opengl3 -s tools/xform_cost.gd -- hidden

var mode := "none"
var bodies: Array = []
var ticks := 0
var started := 0
var t := 0.0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		mode = args[0]
	RenderingServer.render_loop_enabled = false
	var world := Node3D.new()
	root.add_child(world)
	var mesh := BoxMesh.new()
	var shape := BoxShape3D.new()
	for b in 36:
		var body := AnimatableBody3D.new()
		body.sync_to_physics = false
		world.add_child(body)
		bodies.append(body)
	if mode != "none":
		for p in 1268:
			var body: Node3D = bodies[p % 36]
			var mi := MeshInstance3D.new()
			mi.mesh = mesh
			mi.position = Vector3(p % 7, p % 5, p % 3) * 0.25
			mi.visible = mode == "shown"
			body.add_child(mi)
			var cs := CollisionShape3D.new()
			cs.shape = shape
			cs.position = mi.position
			body.add_child(cs)


func _physics_process(_delta: float) -> bool:
	ticks += 1
	t += 1.0 / 240.0
	for i in bodies.size():
		var body: Node3D = bodies[i]
		body.global_transform = Transform3D(Basis(Vector3.UP, t + i), Vector3(i * 10.0, 100.0 + sin(t), t * 50.0))
	if ticks == 240:
		started = Time.get_ticks_usec()
	if ticks == 240 + 2400:
		var ms := float(Time.get_ticks_usec() - started) / 1000.0
		print("XFORM: %s: %.3f ms a tick (36 bodies moved; wall time over 2400 ticks)" % [mode, ms / 2400.0])
		return true
	return false
