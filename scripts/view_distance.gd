extends Node
## View distance (Settings > Display): how far out buildings, towns, roads,
## far lakes and rivers, signs and lights are drawn, as a share of the
## distances each script chose (50 to 150%). The ground itself always
## reaches the horizon, and trees have their own Tree distance.
##
## It works on anything drawn with a visibility range, whoever made it and
## whenever: each one's own range is remembered the first time it is seen,
## and scaled from that, so changing the setting mid-flight is safe to do
## again and again. Trees (forest.gd sets their range itself) are left alone.

const META := "_view_base"   # Vector4: begin, end, begin margin, end margin as the script set them
const SHARE := "_view_share" # the share last applied to it

static var share := 1.0       # set by Settings.apply
static var instance: Node = null

var forest: Node = null       # forest.gd: left to its own setting
var _applied := 1.0
var _waiting: Array = []      # nodes added since the last frame


func _ready() -> void:
	instance = self
	_applied = share
	get_tree().node_added.connect(_on_node_added)
	_scan(get_tree().root)


func _exit_tree() -> void:
	if instance == self:
		instance = null


## Scales every range in the scene to `share` (called after a settings change).
func refresh() -> void:
	_applied = share
	_scan(get_tree().root)


func _on_node_added(node: Node) -> void:
	if node is GeometryInstance3D:
		# Scripts often set the range just after adding the node, so look next frame.
		_waiting.append(node)


func _process(_delta: float) -> void:
	if not is_equal_approx(_applied, share):
		refresh()
	if _waiting.is_empty():
		return
	var nodes := _waiting
	_waiting = []
	for node in nodes:
		if is_instance_valid(node):
			_fit(node)


func _scan(node: Node) -> void:
	if node == forest:
		return
	if node is GeometryInstance3D:
		_fit(node)
	for child in node.get_children():
		_scan(child)


## Build 67 (overhaul package 7): a mesh made with no visibility range of
## its own gets one from its size, so small things stop drawing far off: 250
## times its size across, between 500 m and 8 km, fading out over the last
## tenth. Particles, MultiMeshes (grass, plants and trees manage their own),
## the ground and anything in the "always_drawn" group are left alone.
## Returns whether it gave one.
const AUTO_PER_METRE := 250.0
const AUTO_NEAREST := 500.0
const AUTO_FURTHEST := 8000.0


func _give_range(item: GeometryInstance3D) -> bool:
	if not (item is MeshInstance3D) or item.is_in_group("always_drawn") or not item.is_inside_tree():
		return false
	for group_node in get_tree().get_nodes_in_group("terrain"):
		if (group_node as Node).is_ancestor_of(item):
			return false
	var box := (item as MeshInstance3D).get_aabb()
	if box.size == Vector3.ZERO:
		return false
	var across := (box.size * item.global_transform.basis.get_scale().abs()).length()
	var end := clampf(across * AUTO_PER_METRE, AUTO_NEAREST, AUTO_FURTHEST)
	item.visibility_range_end = end
	item.visibility_range_end_margin = end * 0.1
	item.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	auto_given += 1
	return true


static var auto_given := 0   # meshes given a range by _give_range, for the tests


func _fit(item: GeometryInstance3D) -> void:
	if forest != null and forest.is_ancestor_of(item):
		return
	var base: Vector4
	if item.has_meta(META):
		base = item.get_meta(META)
		var last: float = item.get_meta(SHARE, 1.0)
		# A script that set a new range since (a far town turned near, say)
		# set it unscaled: take that as the new base.
		if not is_equal_approx(item.visibility_range_end, base.y * last) \
				or not is_equal_approx(item.visibility_range_begin, base.x * last):
			base = Vector4(item.visibility_range_begin, item.visibility_range_end,
					item.visibility_range_begin_margin, item.visibility_range_end_margin)
			item.set_meta(META, base)
		elif is_equal_approx(last, _applied):
			return
	else:
		if item.visibility_range_end <= 0.0 and item.visibility_range_begin <= 0.0:
			if not _give_range(item):
				return
		base = Vector4(item.visibility_range_begin, item.visibility_range_end,
				item.visibility_range_begin_margin, item.visibility_range_end_margin)
		item.set_meta(META, base)
	item.visibility_range_begin = base.x * _applied
	item.visibility_range_end = base.y * _applied
	item.visibility_range_begin_margin = base.z * _applied
	item.visibility_range_end_margin = base.w * _applied
	item.set_meta(SHARE, _applied)
