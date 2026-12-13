extends RefCounted
## Mirror (symmetry) helpers for the build tools (Build 52).
##
## The mirror plane is upright and runs front to back: every point at grid
## x (in units) = `plane` maps to itself, and a part at x maps to 2 * plane - x.
## A part's facing is mirrored too: its quarter-turn rotation B becomes
## M * B * M, where M flips x. That is a proper rotation again, the one that
## points the part's own axes the mirror way (a wing's left-hand panel turns
## into the right-hand one's facing).

const M := Basis(Vector3(-1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1))


## The mirror image of a record across the plane (links left as they are).
static func mirrored(record: Dictionary, plane: int) -> Dictionary:
	var copy: Dictionary = record.duplicate(true)
	var pos: Vector3i = record["pos"]
	copy["pos"] = Vector3i(2 * plane - pos.x, pos.y, pos.z)
	var rot: Basis = record["rot"]
	copy["rot"] = (M * rot * M).orthonormalized()
	copy.erase("copied_from")
	return copy


## True when the part sits across the plane (its mirror image would overlap
## it): such a part has no separate twin.
static func on_plane(record: Dictionary, plane: int, half_x: float) -> bool:
	var pos: Vector3i = record["pos"]
	return absf(float(pos.x - plane)) < half_x - 0.5


## The uid of the part that is the twin of `uid` across the plane (same type,
## at the mirror place), or 0.
static func twin_of(grid: Node, uid: int, plane: int) -> int:
	var record: Dictionary = grid.get_part(uid)
	if record.is_empty():
		return 0
	var pos: Vector3i = record["pos"]
	var want := Vector3i(2 * plane - pos.x, pos.y, pos.z)
	if want == pos:
		return 0
	for other in grid.all_uids():
		if int(other) == uid:
			continue
		var candidate: Dictionary = grid.get_part(int(other))
		if candidate["pos"] == want and str(candidate["type"]) == str(record["type"]):
			return int(other)
	return 0


## The uids of the parts whose centres lie in the box of cells from `a` to `b`
## (both corners included).
static func parts_in_box(grid: Node, a: Vector3i, b: Vector3i, units_per_cell: int) -> Array:
	var low := Vector3i(mini(a.x, b.x), mini(a.y, b.y), mini(a.z, b.z)) * units_per_cell
	var high := (Vector3i(maxi(a.x, b.x), maxi(a.y, b.y), maxi(a.z, b.z)) + Vector3i.ONE) * units_per_cell
	var found: Array = []
	for item in grid.all_uids():
		var pos: Vector3i = grid.get_part(int(item))["pos"]
		if pos.x >= low.x and pos.x < high.x and pos.y >= low.y and pos.y < high.y and pos.z >= low.z and pos.z < high.z:
			found.append(int(item))
	return found
