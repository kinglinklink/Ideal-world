extends CompositorEffect
## Build 66 (overhaul package 5): motion blur, which Godot doesn't have
## built in. A compositor effect after the see-through pass, so it never
## touches the HUD or any window (they are drawn later, over the picture).
## It blurs only what moves on the screen by itself: see
## shaders/motion_blur.glsl. camera_fx.gd puts it on the camera and turns
## it off in menus and while building.

const STRENGTH := 0.5        # smear over half of a frame's motion
const MAX_PIXELS := 28.0     # the longest smear, at 1080p
const THRESHOLD := 2.0       # pixels a frame of own motion before any blur

var _rd: RenderingDevice
var _shader: RID
var _pipeline: RID
var _sampler: RID
var _views: RID
var _copy: RID
var _copy_size := Vector2i.ZERO
var _dummy_read: RID      # 1×1 stand-ins, see _render_callback
var _dummy_write: RID
var _previous := Projection.IDENTITY
var _has_previous := false
var frames := 0              # frames it has drawn, for the tests


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	needs_motion_vectors = true
	_rd = RenderingServer.get_rendering_device()
	if _rd != null:
		RenderingServer.call_on_render_thread(_set_up)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rd != null:
		for rid in [_copy, _dummy_read, _dummy_write, _views, _sampler, _shader]:
			if (rid as RID).is_valid():
				_rd.free_rid(rid)


func _set_up() -> void:
	var file: RDShaderFile = load("res://shaders/motion_blur.glsl")
	if file == null:
		return
	var spirv := file.get_spirv()
	if spirv == null or spirv.compile_error_compute != "":
		push_warning("motion blur: shader did not compile: %s" % (spirv.compile_error_compute if spirv != null else "no SPIR-V"))
		return
	_shader = _rd.shader_create_from_spirv(spirv)
	_pipeline = _rd.compute_pipeline_create(_shader)
	var state := RDSamplerState.new()
	state.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	state.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	state.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	state.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	_sampler = _rd.sampler_create(state)
	_views = _rd.storage_buffer_create(128)
	_dummy_read = _make_texture(Vector2i.ONE)
	_dummy_write = _make_texture(Vector2i.ONE)


func _render_callback(callback_type: int, render_data: RenderData) -> void:
	if _rd == null or not _pipeline.is_valid() or callback_type != EFFECT_CALLBACK_TYPE_POST_TRANSPARENT:
		return
	var buffers := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	var scene := render_data.get_render_scene_data()
	if buffers == null or scene == null:
		return
	var size := buffers.get_internal_size()
	if size.x <= 0 or size.y <= 0:
		return
	var correction := Projection.create_depth_correction(true)
	var view_projection: Projection = correction * scene.get_cam_projection() * Projection(scene.get_cam_transform().affine_inverse())
	if not _has_previous:
		_previous = view_projection
		_has_previous = true
	var matrices := PackedFloat32Array()
	for matrix in [view_projection.inverse(), _previous]:
		var m: Projection = matrix
		for column in [m.x, m.y, m.z, m.w]:
			var c: Vector4 = column
			matrices.append_array([c.x, c.y, c.z, c.w])
	_previous = view_projection
	_rd.buffer_update(_views, 0, matrices.size() * 4, matrices.to_byte_array())
	var color := buffers.get_color_layer(0)
	var velocity := buffers.get_velocity_layer(0)
	var depth := buffers.get_depth_layer(0)
	if not color.is_valid() or not velocity.is_valid() or not depth.is_valid():
		return
	_ensure_copy(size)
	# The copy can't be read and written in the same pass, so each pass gets
	# its own set: the copy as the target in the first (and a stand-in where
	# it is read), as the source in the second (and a stand-in target).
	var groups := Vector2i(ceili(size.x / 8.0), ceili(size.y / 8.0))
	var scale := float(size.y) / 1080.0
	for mode in [0, 1]:
		var uniforms: Array[RDUniform] = [
			_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 0, [color]),
			_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 1, [_sampler, _copy if mode == 1 else _dummy_read]),
			_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 2, [_sampler, velocity]),
			_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 3, [_sampler, depth]),
			_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 4, [_views]),
			_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 5, [_copy if mode == 0 else _dummy_write]),
		]
		var uniform_set := UniformSetCacheRD.get_cache(_shader, 0, uniforms)
		var push := PackedFloat32Array([size.x, size.y, STRENGTH, MAX_PIXELS * scale, THRESHOLD * scale, float(mode), 0.0, 0.0])
		var list := _rd.compute_list_begin()
		_rd.compute_list_bind_compute_pipeline(list, _pipeline)
		_rd.compute_list_bind_uniform_set(list, uniform_set, 0)
		_rd.compute_list_set_push_constant(list, push.to_byte_array(), push.size() * 4)
		_rd.compute_list_dispatch(list, groups.x, groups.y, 1)
		_rd.compute_list_end()
	frames += 1


func _ensure_copy(size: Vector2i) -> void:
	if _copy.is_valid() and _copy_size == size:
		return
	if _copy.is_valid():
		_rd.free_rid(_copy)
	_copy = _make_texture(size)
	_copy_size = size


func _make_texture(size: Vector2i) -> RID:
	var format := RDTextureFormat.new()
	format.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
	format.width = size.x
	format.height = size.y
	format.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
	return _rd.texture_create(format, RDTextureView.new())


static func _uniform(type: int, binding: int, ids: Array) -> RDUniform:
	var uniform := RDUniform.new()
	uniform.uniform_type = type
	uniform.binding = binding
	for id in ids:
		uniform.add_id(id)
	return uniform
