extends RefCounted
## The highway traffic's cars: real builds (made by tools/make_traffic.py,
## kept in traffic/), a sedan, a hatchback, an SUV, a pickup and a box
## truck. traffic.gd spawns one as a working vehicle when it comes near you
## (traffic_driver.gd drives it) and, far off, draws the same parts as one
## mesh sliding along its lane, so the swap can't be seen.
##
## A car's records are read once per model; each car repaints its PAINT
## parts its own colour. A Frame (a stand-in for the build grid) hands the
## spawner the records placed where the car is.

const SaveManager = preload("res://scripts/save_manager.gd")
const BuildGrid = preload("res://scripts/build_grid.gd")
const PartLibrary = preload("res://scripts/part_library.gd")
const MaterialLibrary = preload("res://scripts/material_library.gd")
const Units = preload("res://scripts/units.gd")

const FOLDER := "res://traffic/"
const PAINT := Color("#a01818")
## The share of each kind among the cars (the lorries are all box trucks).
const SHARES := {"sedan": 0.34, "hatch": 0.22, "suv": 0.26, "pickup": 0.18}
const PAINTS := [Color(0.62, 0.08, 0.08), Color(0.08, 0.2, 0.55), Color(0.88, 0.88, 0.86), Color(0.1, 0.1, 0.11),
		Color(0.5, 0.52, 0.55), Color(0.78, 0.6, 0.12), Color(0.12, 0.38, 0.22), Color(0.3, 0.33, 0.38),
		Color(0.55, 0.3, 0.12)]


## Hands the spawner a car's records as if from the build grid, at a place.
class Frame extends Node3D:
	var records: Dictionary = {}

	func all_uids() -> Array:
		return records.keys()

	func get_part(uid: int) -> Dictionary:
		return (records[uid] as Dictionary).duplicate(true)


var models: Dictionary = {}     # name -> its entry in models.json, plus "records", "mesh", "paint_surface"
var _paints: Dictionary = {}    # Color -> material


## Reads every model. `host` holds the build grid each is loaded into, briefly.
func load_models(host: Node) -> void:
	var listed: Variant = JSON.parse_string(FileAccess.get_file_as_string(FOLDER + "models.json"))
	if not (listed is Dictionary):
		push_warning("traffic: no traffic/models.json")
		return
	for name in listed:
		var entry: Dictionary = listed[name]
		var grid: Node3D = BuildGrid.new()
		grid.visible = false
		host.add_child(grid)
		var loaded: Dictionary = SaveManager.load_build_file(grid, FOLDER + str(entry["file"]))
		if str(loaded.get("error", "")) != "":
			push_warning("traffic: %s: %s" % [name, loaded["error"]])
			grid.queue_free()
			continue
		var records := {}
		for uid in grid.all_uids():
			records[uid] = grid.get_part(uid)
		grid.queue_free()
		entry["records"] = records
		var ref: Array = entry["ref"]
		entry["ref_point"] = Vector3(float(ref[0]), float(ref[1]), float(ref[2]))
		entry["uids"] = _uids_by_name(entry, records)
		_make_mesh(entry)
		models[name] = entry


## The part names (from models.json, each a place in the file) as the
## uids the build grid gave those parts: matched by type and position.
func _uids_by_name(entry: Dictionary, records: Dictionary) -> Dictionary:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(FOLDER + str(entry["file"])))
	var parts: Array = data["parts"]
	var by_place := {}
	for uid in records:
		var record: Dictionary = records[uid]
		by_place["%s %s" % [record["type"], str(record["pos"])]] = uid
	var uids := {}
	var names: Dictionary = entry["names"]
	for name in names:
		var part: Dictionary = parts[int(names[name])]
		var p: Array = part["pos"]
		var pos := Vector3i(roundi(float(p[0]) * Units.UNITS_PER_CELL), roundi(float(p[1]) * Units.UNITS_PER_CELL),
				roundi(float(p[2]) * Units.UNITS_PER_CELL))
		var uid := int(by_place.get("%s %s" % [part["type"], str(pos)], 0))
		if uid != 0:
			uids[name] = uid
	return uids


## Picks a kind of car: a box truck for a lorry.
func pick(lorry: bool, random: RandomNumberGenerator) -> String:
	if lorry and models.has("box"):
		return "box"
	var roll := random.randf()
	for name in SHARES:
		roll -= float(SHARES[name])
		if roll <= 0.0 and models.has(name):
			return name
	return models.keys()[0] if not models.is_empty() else ""


## A stand-in for the grid with the model's parts, painted, so that its
## between-the-axles point on the ground lands at `place` (a world transform:
## its -Z the way the car faces, as the rail cars).
func frame_for(name: String, paint: Color, place: Transform3D) -> Frame:
	var entry: Dictionary = models[name]
	var frame := Frame.new()
	var records: Dictionary = entry["records"]
	for uid in records:
		var record: Dictionary = records[uid]
		if record["color"] is Color and (record["color"] as Color).is_equal_approx(PAINT):
			record = record.duplicate()
			record["color"] = paint
		frame.records[uid] = record
	frame.transform = place * build_from_rail() * Transform3D(Basis.IDENTITY, -(entry["ref_point"] as Vector3))
	return frame


## A build's nose points along its +X and its right along +Z; a rail car's
## along -Z and +X.
static func build_from_rail() -> Transform3D:
	return Transform3D(Basis(Vector3(0, 0, -1), Vector3(0, 1, 0), Vector3(1, 0, 0)), Vector3.ZERO)


## The model's parts as one mesh, in rail-car space (its between-the-axles
## point on the ground at the origin, nose toward -Z), a surface for each
## look; the paint's surface is repainted per car.
func _make_mesh(entry: Dictionary) -> void:
	var buckets: Dictionary = {}   # "material color" -> [SurfaceTool, material id, color]
	var place := build_from_rail() * Transform3D(Basis.IDENTITY, -(entry["ref_point"] as Vector3))
	var records: Dictionary = entry["records"]
	for uid in records:
		var record: Dictionary = records[uid]
		if BuildGrid.is_hidden_control(record):
			continue
		var mesh: Mesh = PartLibrary.mesh_for_record(record)
		if mesh == null:
			continue
		var size_m: Vector3 = Units.to_metres(record["size"])
		var part := Transform3D((record["rot"] as Basis) * Basis.from_scale(size_m),
				Vector3(record["pos"] as Vector3i) * Units.UNIT)
		for surface_index in mesh.get_surface_count():
			var material := str(record["material"])
			var color: Color = record["color"]
			var key := "%s %s" % [material, color.to_html()] if surface_index == 0 else "detail"
			if not buckets.has(key):
				var tool := SurfaceTool.new()
				tool.begin(Mesh.PRIMITIVE_TRIANGLES)
				var look: Material = MaterialLibrary.surface(material, color) if surface_index == 0 \
						else mesh.surface_get_material(surface_index)
				buckets[key] = [tool, look]
			(buckets[key][0] as SurfaceTool).append_from(mesh, surface_index, place * part)
	var merged := ArrayMesh.new()
	var paint_key := "%s %s" % ["cobalt_titanium", PAINT.to_html()]
	entry["paint_surface"] = -1
	for key in buckets:
		var tool: SurfaceTool = buckets[key][0]
		tool.commit(merged)
		var index := merged.get_surface_count() - 1
		merged.surface_set_material(index, buckets[key][1])
		if key == paint_key:
			entry["paint_surface"] = index
	entry["mesh"] = merged


## The paint for a car of `color`, shared by every car that colour.
func paint_material(color: Color) -> Material:
	if not _paints.has(color):
		_paints[color] = MaterialLibrary.surface("cobalt_titanium", color)
	return _paints[color]
