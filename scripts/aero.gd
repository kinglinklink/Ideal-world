extends RefCounted
## The air: how thick it is, and what it does to a flat aero panel.
## Used by Spawn for the real forces and by build mode for the centre of
## lift marker, so the two can never disagree.

const MapInfo = preload("res://scripts/map_info.gd")

const SEA_LEVEL_AIR := 1.225       # kg/m^3
const AIR_SCALE_HEIGHT := 8500.0   # metres; air density falls by e over this height
const STALL_ANGLE := 15.0          # degrees
const STALL_BLEND := 2.0           # degrees either side of stall over which the lift curves are blended


## Air density in kg/m^3 at a height in game metres (above the build pad).
## It thins with real altitude above sea level, which gives wings a natural
## ceiling: the pad on Wild Horse Island is about 900 m up already.
static func air_density(height: float) -> float:
	return SEA_LEVEL_AIR * exp(-maxf(height + MapInfo.BASE_ELEVATION, 0.0) / AIR_SCALE_HEIGHT)


## The lift coefficient of a flat panel at an angle of attack in radians.
## Below stall lift rises steadily, 4.0 per radian. Past stall it follows a
## flat plate, sin(2 x angle). The two are blended around the stall angle.
static func lift_coefficient(angle: float) -> float:
	var attached: float = 4.0 * angle
	var stalled: float = sin(2.0 * angle)
	var blend: float = smoothstep(deg_to_rad(STALL_ANGLE - STALL_BLEND),
			deg_to_rad(STALL_ANGLE + STALL_BLEND), angle)
	return lerpf(attached, stalled, blend)


const SKIN_CL_MAX := 2.0           # the living skin's lift coefficient at most
const SKIN_HOLD_TO := 60.0         # degrees: it holds that much lift to here, then fades to 0 at 90


## The lift coefficient of a living skin panel at an angle of attack in
## radians: 4.0 per radian with no stall, up to SKIN_CL_MAX; held to
## SKIN_HOLD_TO degrees, then fading to nothing square on to the air.
static func skin_lift_coefficient(angle: float) -> float:
	var hold := deg_to_rad(SKIN_HOLD_TO)
	if angle <= hold:
		return minf(4.0 * angle, SKIN_CL_MAX)
	return SKIN_CL_MAX * sin((PI / 2.0 - angle) / (PI / 2.0 - hold) * (PI / 2.0))


## The force of the air on one flat panel, in newtons.
##
## `moving` is the panel's velocity through still air, `normal` the direction
## its flat faces look along, `area` its area in m^2 and `density` the air
## density. From the angle of attack:
##   lift = 1/2 x density x speed^2 x area x lift coefficient
##   drag = 1/2 x density x speed^2 x area x (0.01 + 2 sin^2 angle)
## Lift acts at right angles to the airflow, pushing the panel away from the
## face the air strikes, and drag acts along the airflow. A dragless panel
## makes the lift and no drag at all.
##
## Near the ground (see the ground effect below) `lift_gain` multiplies the
## lift before the stall and `drag_cut` the angle drag (the 2 sin^2 part, the
## wing's induced drag) before the stall; 1 and 1 away from it. A lift gain
## only acts on lift that pushes up, away from the ground.
static func panel_force(moving: Vector3, normal: Vector3, area: float, dragless: bool, density: float, skin: bool = false,
		lift_gain: float = 1.0, drag_cut: float = 1.0) -> Vector3:
	var speed: float = moving.length()
	if speed < 0.05:
		return Vector3.ZERO
	var heading: Vector3 = moving / speed
	# How squarely the panel meets the air: the sine of the angle of attack.
	# Its sign says which face the air strikes.
	var facing: float = heading.dot(normal)
	var sine: float = minf(absf(facing), 1.0)
	var angle: float = asin(sine)
	# How far past the stall: 0 attached, 1 stalled (a living skin doesn't stall
	# before SKIN_HOLD_TO).
	var stalled: float
	if skin:
		stalled = 0.0 if angle <= deg_to_rad(SKIN_HOLD_TO) else 1.0
	else:
		stalled = smoothstep(deg_to_rad(STALL_ANGLE - STALL_BLEND), deg_to_rad(STALL_ANGLE + STALL_BLEND), angle)
	var pressure: float = 0.5 * density * speed * speed * area
	var force := Vector3.ZERO
	if not dragless:
		force = -heading * (pressure * (0.01 + 2.0 * sine * sine * lerpf(drag_cut, 1.0, stalled)))
	var across: Vector3 = normal - heading * facing
	if across.length() > 0.0001:
		var lift_way: Vector3 = across.normalized() * -signf(facing)
		var gain: float = lift_gain if lift_way.y > 0.0 else 1.0
		var coefficient: float
		if skin:
			coefficient = skin_lift_coefficient(angle) * lerpf(gain, 1.0, stalled)
		else:
			coefficient = lerpf(4.0 * angle * gain, sin(2.0 * angle), stalled)
		force += lift_way * (pressure * coefficient)
	return force


# --- Ground effect ------------------------------------------------------------
# A wing close to the ground or water can't push its downwash and tip
# vortices down as far: the ground acts as a mirror wing below it. Its induced
# drag falls and it makes more lift at the same angle, as if its wings were
# longer. Both fade away by about one wingspan up.
#
# Induced drag: McCormick's factor (Aerodynamics, Aeronautics and Flight
# Mechanics, 1979), with h the wing's height and b its span:
#     phi = (16 h/b)^2 / (1 + (16 h/b)^2)
# multiplies the induced drag. Lift: the same wing with its aspect ratio
# raised to AR / phi (the drag it loses is the drag of that longer wing),
# through Helmbold's lift slope for a straight wing,
#     a(AR) = 2 pi AR / (2 + sqrt(AR^2 + 4)),
# so the lift rises by a(AR / phi) / a(AR). Short wide wings gain most,
# long thin ones (already near 2 pi) least.

const GROUND_EFFECT_REACH := 1.0       # spans: no ground effect above this
const GROUND_EFFECT_LOWEST := 0.02     # spans: heights below this count as this
const GROUND_EFFECT_MAX_GAIN := 1.6    # the lift never more than this many times its free-air lift


## McCormick's induced drag factor at a height of `high` wingspans.
static func ground_effect_drag_cut(high: float) -> float:
	if high >= GROUND_EFFECT_REACH:
		return 1.0
	var ratio := 16.0 * maxf(high, GROUND_EFFECT_LOWEST)
	return ratio * ratio / (1.0 + ratio * ratio)


## Helmbold's lift slope, per radian, of a straight wing of this aspect ratio.
static func finite_lift_slope(aspect: float) -> float:
	return TAU * aspect / (2.0 + sqrt(aspect * aspect + 4.0))


## How many times its free-air lift a wing of this aspect ratio makes in
## ground effect with induced drag factor `drag_cut`.
static func ground_effect_lift_gain(drag_cut: float, aspect: float) -> float:
	if drag_cut >= 1.0:
		return 1.0
	var free := finite_lift_slope(aspect)
	return minf(finite_lift_slope(aspect / maxf(drag_cut, 0.01)) / free, GROUND_EFFECT_MAX_GAIN)
