extends Node
## Keeps the world's busy-ness within the quality preset (settings.gd):
## how many highway cars near you may be real at once. A real car is a whole
## build with joints and stress, and on a slow computer a handful of them
## costs more than the rest of the world put together.
##
## traffic.gd already lowers its own limit when the frame rate drops; this
## only keeps that limit at or under the preset's, checking twice a second.

static var real_cars := 8   # set by Settings.apply

var traffic: Node = null    # traffic.gd
var _wait := 0.0


func _process(delta: float) -> void:
	_wait -= delta
	if _wait > 0.0 or traffic == null:
		return
	_wait = 0.5
	if int(traffic.max_real) > real_cars:
		traffic.max_real = real_cars
