extends SceneTree
## A small check that motion blur runs on this renderer: a box moving fast
## past a still one, drawn with the compositor effect on; saves
## /tmp/motion_blur_check.png. Needs a real renderer (not --headless):
##     xvfb-run -a godot --path . --rendering-driver vulkan --resolution 960x540 -s tools/motion_blur_check.gd
## BLUR_OFF=1 draws the same without it (saved as _off), to compare; CAM_SPIN=1
## turns and moves the camera instead of the box: nothing should blur then.

const MotionBlur = preload("res://scripts/motion_blur.gd")

var frame := 0
var mover: MeshInstance3D
var blur: CompositorEffect


func _initialize() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(-0.8, 0.4, 0.0)
	world.add_child(sun)
	var environment := WorldEnvironment.new()
	environment.environment = Environment.new()
	environment.environment.background_mode = Environment.BG_COLOR
	environment.environment.background_color = Color(0.5, 0.6, 0.7)
	world.add_child(environment)
	var camera := Camera3D.new()
	camera.position = Vector3(0.0, 1.0, 8.0)
	world.add_child(camera)
	camera.make_current()
	blur = MotionBlur.new()
	var compositor := Compositor.new()
	compositor.compositor_effects = [blur]
	camera.compositor = compositor
	for i in 2:
		var box := MeshInstance3D.new()
		var mesh := BoxMesh.new()
		mesh.size = Vector3(1.0, 1.0, 1.0)
		var look := StandardMaterial3D.new()
		look.albedo_color = Color(0.9, 0.2, 0.1) if i == 0 else Color(0.1, 0.5, 0.9)
		mesh.material = look
		box.mesh = mesh
		box.position = Vector3(-3.0 + i * 5.0, 1.0, 0.0)
		world.add_child(box)
		if i == 0:
			mover = box
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(40.0, 40.0)
	ground.mesh = plane
	world.add_child(ground)


func _process(_delta: float) -> bool:
	frame += 1
	if OS.get_environment("CAM_SPIN") != "":
		# The camera turning and moving, nothing else: nothing should blur.
		var camera := root.get_viewport().get_camera_3d()
		camera.rotation.y = frame * 0.03
		camera.position.x = frame * 0.3
	else:
		mover.position.x = -8.0 + frame * 0.6   # 0.6 m a frame across
	blur.enabled = OS.get_environment("BLUR_OFF") == ""
	if frame == 12:
		var image := root.get_viewport().get_texture().get_image()
		image.save_png("/tmp/motion_blur_check%s.png" % ("_off" if OS.get_environment("BLUR_OFF") != "" else ""))
		print("MOTIONBLUR: frames drawn %d" % int(blur.get("frames")))
		return true
	return false
