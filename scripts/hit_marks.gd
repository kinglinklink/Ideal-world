extends RefCounted
## Build 62 (overhaul package 3): marks where builds are hit. Bullet holes,
## blast scorch and scrapes from knocks are Decal nodes on the body that was
## hit, so they ride with it and go when it goes. combat.gd adds holes and
## scorch, spawner.gd scrapes.
##
## There are only so many: low effects keeps 32, medium 128, high 512
## (Settings > Display > Effects); past that the oldest goes first. The
## pictures are drawn here when first needed, from noise and circles, so no
## files ship with them.

const CAP := {"low": 32, "medium": 128, "high": 512}
const FADE_FROM := 60.0       # m: a mark fades out beyond this, and isn't drawn past FADE_FROM + FADE_OVER
const FADE_OVER := 20.0

## "hole", "scorch", "scrape" -> [albedo texture, normal texture or null]
static var _pictures: Dictionary = {}
static var _marks: Array = []      # Decal, oldest first
static var cap := 512
static var added := 0              # all marks ever made (for the tests)


## Sets how many marks stay, from the effects level ("low", "medium", "high").
static func set_level(effects: String) -> void:
	cap = int(CAP.get(effects, 512))
	_trim()


static func count() -> int:
	_marks = _marks.filter(func(mark: Variant) -> bool: return is_instance_valid(mark))
	return _marks.size()


## A mark of `kind` on `body` at world point `at`, facing out along the
## surface's `normal`, `size` metres across. A body that isn't a Node3D in
## the tree (the ground, nothing) gets none.
static func add(kind: String, body: Object, at: Vector3, normal: Vector3, size: float) -> void:
	if cap <= 0 or body == null or not is_instance_valid(body) or not (body is Node3D):
		return
	var parent := body as Node3D
	if not parent.is_inside_tree() or normal.length_squared() < 0.0001:
		return
	var picture: Array = _picture(kind)
	var mark := Decal.new()
	mark.name = "HitMark"
	mark.texture_albedo = picture[0]
	if picture[1] != null:
		mark.texture_normal = picture[1]
	mark.size = Vector3(size, maxf(size * 0.6, 0.3), size * (2.2 if kind == "scrape" else 1.0))
	mark.normal_fade = 0.0 if kind == "scrape" else 0.4   # not onto faces at right angles to the hit one
	mark.upper_fade = 0.2
	mark.lower_fade = 0.2
	mark.distance_fade_enabled = true
	mark.distance_fade_begin = FADE_FROM
	mark.distance_fade_length = FADE_OVER
	mark.albedo_mix = 1.0
	parent.add_child(mark)
	# A decal projects down its own -Y: point that into the surface, and
	# turn it a random way round so no two look alike.
	var up := normal.normalized()
	var side := up.cross(Vector3.UP if absf(up.y) < 0.95 else Vector3.RIGHT).normalized()
	var basis := Basis(side, up, side.cross(up)).rotated(up, randf() * TAU)
	mark.global_transform = Transform3D(basis, at)
	_marks.append(mark)
	added += 1
	_trim()


static func clear() -> void:
	for mark in _marks:
		if is_instance_valid(mark):
			(mark as Node).queue_free()
	_marks.clear()


static func _trim() -> void:
	_marks = _marks.filter(func(mark: Variant) -> bool: return is_instance_valid(mark))
	while _marks.size() > cap:
		var oldest: Variant = _marks.pop_front()
		if is_instance_valid(oldest):
			(oldest as Node).queue_free()


## The picture for a kind of mark ("hole", "scorch", "scrape"): [albedo,
## normal or null]. vfx.gd uses the scorch for craters on the ground.
static func picture(kind: String) -> Array:
	return _picture(kind)


static func _picture(kind: String) -> Array:
	if not _pictures.has(kind):
		match kind:
			"hole":
				_pictures[kind] = _draw_hole()
			"scorch":
				_pictures[kind] = [_draw_scorch(), null]
			_:
				_pictures[kind] = [_draw_scrape(), null]
	return _pictures[kind]


## A punched hole: black in the middle, a ring of bright torn metal, and
## soot round it. With a normal map, so the rim catches the light.
static func _draw_hole() -> Array:
	var size := 64
	var colour := Image.create(size, size, true, Image.FORMAT_RGBA8)
	var bumps := Image.create(size, size, true, Image.FORMAT_RGBA8)
	var noise := FastNoiseLite.new()
	noise.seed = 7
	noise.frequency = 0.15
	for y in size:
		for x in size:
			var d := Vector2(x - size * 0.5 + 0.5, y - size * 0.5 + 0.5) / (size * 0.5)
			var r := d.length() * (1.0 + noise.get_noise_2d(x, y) * 0.25)
			var pixel := Color(0, 0, 0, 0)
			if r < 0.22:
				pixel = Color(0.02, 0.02, 0.02, 1.0)
			elif r < 0.34:
				pixel = Color(0.55, 0.53, 0.5, 1.0)                      # bare metal at the rim
			elif r < 1.0:
				pixel = Color(0.05, 0.04, 0.03, (1.0 - r) * 0.8)         # soot
			colour.set_pixel(x, y, pixel)
			# The rim bulges out: its tilt points away from the middle.
			var rise := clampf(1.0 - absf(r - 0.3) / 0.12, 0.0, 1.0)
			var tilt := d.normalized() * rise * 0.8 if d.length() > 0.0 else Vector2.ZERO
			bumps.set_pixel(x, y, Color(tilt.x * 0.5 + 0.5, -tilt.y * 0.5 + 0.5, 1.0, 1.0))
	colour.generate_mipmaps()
	bumps.generate_mipmaps()
	return [ImageTexture.create_from_image(colour), ImageTexture.create_from_image(bumps)]


## Blast scorch: soft black in the middle, broken up toward the edge.
static func _draw_scorch() -> ImageTexture:
	var size := 128
	var image := Image.create(size, size, true, Image.FORMAT_RGBA8)
	var noise := FastNoiseLite.new()
	noise.seed = 13
	noise.frequency = 0.05
	noise.fractal_octaves = 4
	for y in size:
		for x in size:
			var r := Vector2(x - size * 0.5 + 0.5, y - size * 0.5 + 0.5).length() / (size * 0.5)
			var broken := r + noise.get_noise_2d(x, y) * 0.45
			var a := clampf(1.0 - smoothstep(0.35, 1.0, broken), 0.0, 1.0) * 0.92
			var tone := lerpf(0.02, 0.09, clampf(r, 0.0, 1.0))
			image.set_pixel(x, y, Color(tone, tone * 0.9, tone * 0.8, a))
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)


## A scrape: streaks along the picture's v, paint rubbed off to bright metal
## in the middle and dark smears at the ends.
static func _draw_scrape() -> ImageTexture:
	var width := 64
	var height := 128
	var image := Image.create(width, height, true, Image.FORMAT_RGBA8)
	var noise := FastNoiseLite.new()
	noise.seed = 21
	noise.frequency = 0.08
	for y in height:
		for x in width:
			var u := (x + 0.5) / width * 2.0 - 1.0
			var v := (y + 0.5) / height * 2.0 - 1.0
			var lines := noise.get_noise_2d(x * 3.0, y * 0.15) * 0.5 + 0.5
			var body := (1.0 - smoothstep(0.4, 1.0, absf(u))) * (1.0 - smoothstep(0.6, 1.0, absf(v)))
			var a := clampf(body * smoothstep(0.35, 0.7, lines), 0.0, 1.0)
			var bright := 0.6 - absf(v) * 0.4
			image.set_pixel(x, y, Color(bright, bright, bright * 0.97, a * 0.85))
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)
