"""Writes the Dodge Viper build: a souped-up Viper ACR at its real size, on
four electric hub motors, with a front splitter and a big rear wing for
downforce.

    python3 tools/make_viper.py [out.json]      (default saves/Dodge Viper.json)

One metre is 4 cells (0.25 m cells), so the car is the real one: 4.46 m long,
1.94 m wide, 1.25 m tall, on a 2.51 m wheelbase. It fits a highway lane with
room either side. Up is +Y and ground is y 0; the nose points along +X
(east), so it sits on the pad facing the Wild Horse bridge road, which
starts just off the pad's east edge. Its left is -Z.

Drive (controller): RT gas, LT brake (held at a stop, it backs up), RB the
parking brake (locks the rear wheels: drift), left stick steers. The
keyboard works too: W, S, A and D, and Shift for the parking brake.

How it goes: each wheel is a solid rubber tyre on its own hub motor, set as
a throttle (torque, not speed), held to 1.9 MW as the speed rises (the
game's drag on a car is several times a real one's), so it pulls hard to
about 300 km/h and tops out near 315. Traction control cuts an axle when
its tyres spin, and the front hands its share to the rear at speed. The
brakes are the motors holding their wheels, harder at the front, with
anti-lock; the parking brake locks the rear ones. Each wheel rides on a
coil spring; the front springs hang from steering servos in the fenders,
and full stick asks for about as tight a turn as the tyres can hold at
that speed. The rear wing and the splitter under the nose are aero panels
on servos, angled for downforce; the wing stands up as an air brake when
you brake hard at speed. A battery pack in the floor keeps the weight low.
"""
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(__file__))
from build_kit import Build, IDENT, cross  # noqa: E402

ARGS = [a for a in sys.argv[1:] if not a.startswith("--")]
HERE = os.path.dirname(os.path.abspath(__file__))
OUT = ARGS[0] if ARGS else os.path.join(HERE, "..", "saves", "Dodge Viper.json")
MAT = "cobalt_titanium"


def material_density(name):
    text = open(os.path.join(HERE, "..", "scripts", "material_library.gd")).read()
    m = re.search(r'"%s":\s*\{[^}]*?"density":\s*([0-9.]+)' % name, text)
    return float(m.group(1))


# Colours: Viper blue with twin white stripes, carbon aero, black trim.
BLUE = "#1d3f9e"
DEEP = "#16317c"
WHITE = "#f1f3f6"
CARBON = "#1b1c20"
BLACK = "#0c0d10"
TINT = "#20262e"
TYRE = "#141414"
STEEL = "#8a8f97"
RED = "#b3121b"
AMBER = "#e8a317"
LAMP = "#f4f1e6"

b = Build("Dodge Viper", pad_width=512)

# ---------------------------------------------------------------------------
# Real metres to cells. a: metres back from the nose; w: metres out to the
# driver's left (+) or right (-); h: metres up.
M = 4.0                  # cells per metre
XN = 470.0               # the nose, 10 m in from the pad's east edge
ZC = 80.0                # the centreline: 20 m up the bridge road from its start
SIDES = (1, -1)          # +1 the left side (-Z), -1 the right (+Z)
FWD, AFT = [1, 0, 0], [-1, 0, 0]
LEFT, RIGHT = [0, 0, -1], [0, 0, 1]
UP, DOWN = [0, 1, 0], [0, -1, 0]


def snap(v):
    return round(v * 100.0) / 100.0


def box(a0, a1, w0, w1, h0, h1):
    """A box a0 to a1 back from the nose, w0 to w1 out to the left, h0 to h1 up."""
    xs = sorted((XN - a0 * M, XN - a1 * M))
    zs = sorted((ZC - w0 * M, ZC - w1 * M))
    return (snap(xs[0]), snap(xs[1]), snap(h0 * M), snap(h1 * M), snap(zs[0]), snap(zs[1]))


def sbox(s, w0, w1, a0, a1, h0, h1):
    """A box w0 to w1 out from the centreline on side s."""
    return box(a0, a1, s * w0, s * w1, h0, h1)


def side(s):
    return LEFT if s > 0 else RIGHT


def axes_from(x, y):
    return (list(x), list(y), cross(x, y))


def part(ptype, bx, axes, color, **kw):
    kw.setdefault("material", MAT)
    return b.add(ptype, bx, axes, color, **kw)


def blk(bx, color, **kw):
    return part("block", bx, IDENT, color, **kw)


def wedge(bx, full_a, full_b, color, **kw):
    kw.setdefault("material", MAT)
    return b.wedge(bx, full_a, full_b, color, **kw)


def quarter(bx, out1, out2, color, **kw):
    """A convex curve: a quarter round, bulging along out1 and out2."""
    return part("convex_curve", bx, axes_from(out1, out2), color, **kw)


def half(ptype, bx, along_, up, color, **kw):
    """A half cylinder: its length along `along_`, its round side looking along `up`."""
    y = list(up)
    z = list(along_)
    return part(ptype, bx, (cross(y, z), y, z), color, **kw)


# ---------------------------------------------------------------------------
# The running gear.
AF, AR = 0.98, 3.49              # the axles, back from the nose
FD, FW = 0.66, 0.30              # front tyres: diameter, width (295/30 R19)
RD, RW = 0.70, 0.35              # rear (355/30 R19)
F_OUT, R_OUT = 0.95, 0.97        # their outer faces, out from the centreline
TOP_SPEED = 115.0                # m/s at the motors' max speed: the drag stops it short of this
FRONT_TORQUE = 1400.0            # N m each: the front carries less of the weight
REAR_TORQUE = 2400.0
ARCH_F = (AF - 0.42, AF + 0.42)  # the front wheel arches, along the car
ARCH_R = (AR - 0.42, AR + 0.42)


def rpm_for(diameter):
    return round(TOP_SPEED / (diameter / 2.0) * 60.0 / 6.2832)


def motor(s, w0, w1, a, h, diameter, torque):
    """A hub motor with its shaft out to side s, its housing inboard."""
    return part("motor", sbox(s, w0, w1, a - 0.1, a + 0.1, h - 0.1, h + 0.1), axes_from(UP, side(s)), STEEL,
                material="steel",
                settings={"max_torque": torque, "max_speed": rpm_for(diameter), "acceleration": 100000.0,
                          "when_idle": "Spin freely", "speed_input": "Torque (a throttle)"})


def tyre(s, w0, w1, a, diameter):
    return part("wheel", sbox(s, w0, w1, a - diameter / 2, a + diameter / 2, 0.0, diameter),
                axes_from(side(s), UP), TYRE, material="rubber", settings={"free_spinning": False})


# The suspension: a coil spring over each wheel. Its spring and damping are
# set so that, standing, each spring is at its built length (the car sits as
# drawn) and bobs at about 2.3 times a second, firm, as a sports car's.
CELL = 0.25
F_SPRING = {"k": 80000.0, "c": 2500.0, "load": 2750.0}   # N/m, N s/m, N standing, each
R_SPRING = {"k": 80000.0, "c": 3800.0, "load": 3410.0}


def spring(s, w0, w1, a, h0, h1, spec):
    built = h1 - h0
    rest = built + spec["load"] / spec["k"]
    return part("spring", sbox(s, w0, w1, a - 0.06, a + 0.06, h0, h1), axes_from(FWD, UP), STEEL,
                material="steel",
                settings={"rest_length": round(rest / CELL, 3), "stiffness": spec["k"], "damping": spec["c"]})


FRONT_MOTORS, REAR_MOTORS, STEERS, SPRINGS = {}, {}, {}, {}
for s in SIDES:
    # Front: tyre and hub motor; the knuckle (an upright beside the motor
    # and an arm over the tyre) on the spring; the spring under a heavy
    # plate that the steering servo, bolted to the fender, turns. The
    # servo pushes against the car itself, and nothing light sits between
    # it and the wheel: the steering holds its angle.
    tyre(s, F_OUT - FW, F_OUT, AF, FD)
    FRONT_MOTORS[s] = motor(s, 0.53, F_OUT - FW, AF, FD / 2, FD, FRONT_TORQUE)
    blk(sbox(s, 0.46, 0.53, AF - 0.09, AF + 0.09, 0.22, 0.72), STEEL, material="steel")   # the upright
    blk(sbox(s, 0.46, 0.86, AF - 0.09, AF + 0.09, 0.68, 0.72), STEEL, material="steel")   # the arm
    SPRINGS[(s, "F")] = spring(s, 0.74, 0.86, AF, 0.72, 0.77, F_SPRING)
    blk(sbox(s, 0.70, 0.90, AF - 0.10, AF + 0.10, 0.77, 0.82), STEEL, material="tungsten")   # the plate
    STEERS[s] = part("servo", sbox(s, 0.73, 0.87, AF - 0.07, AF + 0.07, 0.82, 0.92), axes_from(FWD, DOWN), STEEL,
                     material="steel",
                     settings={"default_angle": 0.0, "positive_angle": 30.0, "negative_angle": -30.0,
                               "speed": 240.0, "easing": 3000.0, "max_torque": 30000.0,
                               "when_idle": "Return to default angle"})
    blk(sbox(s, 0.70, 0.90, AF - 0.10, AF + 0.10, 0.92, 0.94), CARBON)         # its mount, under the fender
    blk(sbox(s, 0.44, 0.53, AF - 0.12, AF + 0.12, 0.82, 0.86), BLUE)           # a bump stop over the upright, between the webs
    # Rear: tyre and hub motor, the motor on an upright with an arm over
    # the tyre, hung on the spring from the hip over the wheel.
    tyre(s, R_OUT - RW, R_OUT, AR, RD)
    REAR_MOTORS[s] = motor(s, 0.50, R_OUT - RW, AR, RD / 2, RD, REAR_TORQUE)
    blk(sbox(s, 0.43, 0.50, AR - 0.09, AR + 0.09, 0.22, 0.76), STEEL, material="steel")   # the upright
    blk(sbox(s, 0.43, 0.86, AR - 0.09, AR + 0.09, 0.72, 0.76), STEEL, material="steel")   # the arm
    SPRINGS[(s, "R")] = spring(s, 0.74, 0.86, AR, 0.76, 0.84, R_SPRING)

# ---------------------------------------------------------------------------
# The body. Everything below is welded into one shell, kept clear of the
# tyres, motors and steering by the arches.
F_TOP = 0.94             # the front fenders' underside over the steering; their skin is above


def hood_h(a):
    """The hood's height at a, from 0.60 at the nose's top to 0.86 at the windscreen."""
    return 0.60 + 0.26 * (a - 0.56) / 1.39


# The nose: a low bumper with big round corners and the nose sloping up to
# the hood. A pocket in its middle holds the splitter's servo.
POCKET = (-0.11, 0.21)   # w: the splitter servo and its hub
blk(box(0.05, 0.56, POCKET[1], 0.70, 0.18, 0.40), BLUE)
blk(box(0.05, 0.56, -0.70, POCKET[0], 0.18, 0.40), BLUE)
blk(box(0.36, 0.56, POCKET[0], POCKET[1], 0.18, 0.40), BLUE)       # behind the pocket
blk(box(0.05, 0.18, POCKET[0], POCKET[1], 0.18, 0.40), BLUE)       # in front of it
blk(box(0.18, 0.36, POCKET[0], POCKET[1], 0.36, 0.40), BLUE)       # over it
blk(box(0.04, 0.05, -0.45, 0.45, 0.22, 0.36), BLACK)                # the grille
wedge(box(0.0, 0.56, -0.70, 0.70, 0.40, 0.60), DOWN, AFT, BLUE)  # the nose, sloping up
HEADLIGHTS = []
for s in SIDES:
    quarter(sbox(s, 0.70, 0.95, 0.05, 0.30, 0.18, 0.40), FWD, side(s), BLUE)   # the round corner
    blk(sbox(s, 0.70, 0.95, 0.30, 0.56, 0.18, 0.40), BLUE)
    wedge(sbox(s, 0.44, 0.95, 0.18, 0.56, 0.40, 0.80), DOWN, AFT, BLUE)       # the fender's front
    wedge(sbox(s, 0.05, 0.28, 0.0, 0.56, 0.41, 0.61), DOWN, AFT, WHITE)       # the stripe up the nose
    HEADLIGHTS.append(part("light_panel", sbox(s, 0.71, 0.90, 0.17, 0.18, 0.40, 0.47), axes_from(side(s), FWD),
                           LAMP, material="plastic", settings={"color": "#fff6e0", "brightness": 2.0}))

# Between the front arches: the bay (where an engine would be) under the
# hood, which rises to the windscreen with a vent either side of the
# stripes; over each wheel the fender, its skin high over the steering.
blk(box(ARCH_F[0], 1.95, -0.44, 0.44, 0.20, 0.60), BLUE)
wedge(box(0.56, 1.95, -0.44, 0.44, 0.60, 0.86), DOWN, AFT, BLUE)
for s in SIDES:
    wedge(sbox(s, 0.05, 0.28, 0.56, 1.95, 0.61, 0.87), DOWN, AFT, WHITE)     # the stripe on the hood
    wedge(sbox(s, 0.30, 0.42, 0.95, 1.45, hood_h(0.95) + 0.005, hood_h(1.45) + 0.005), DOWN, AFT, BLACK)   # a vent
    wedge(sbox(s, 0.44, 0.97, ARCH_F[0], 0.80, 0.80, 0.97), DOWN, AFT, BLUE)
    blk(sbox(s, 0.44, 0.97, 0.80, 1.22, F_TOP, 0.97), BLUE)
    wedge(sbox(s, 0.44, 0.97, 1.22, ARCH_F[1], F_TOP, 0.97), DOWN, FWD, BLUE)
    blk(sbox(s, 0.93, 0.97, ARCH_F[0], ARCH_F[1], 0.84, F_TOP), BLUE)          # the lip over the arch's side
    blk(sbox(s, 0.44, 0.93, 0.80, 0.86, 0.80, F_TOP), BLUE)                    # webs under the skin
    blk(sbox(s, 0.44, 0.93, 1.10, 1.16, 0.80, F_TOP), BLUE)
    # Behind the arch to the door: the side, with the gills.
    blk(sbox(s, 0.44, 0.97, ARCH_F[1], 1.95, 0.18, 0.93), BLUE)
    for i in range(3):
        blk(sbox(s, 0.97, 0.985, 1.50, 1.88, 0.46 + i * 0.08, 0.50 + i * 0.08), BLACK)

# The cabin: the battery under the floor, the doors and sills, the dash,
# two seats, the windscreen and side glass (clear), the double-bubble roof
# (the bubbles are the stripes).
CAB = (1.95, ARCH_R[0])
BATTERY = (1.45, 2.95)
blk(box(BATTERY[0], BATTERY[1], -0.42, 0.42, 0.15, 0.20), STEEL, material="aluminum")   # the battery pack, under the floor
blk(box(CAB[0], CAB[1], -0.78, 0.78, 0.20, 0.24), CARBON)                    # the floor
blk(box(CAB[0], CAB[1], -0.12, 0.12, 0.24, 0.46), CARBON)                    # the tunnel
for s in SIDES:
    blk(sbox(s, 0.78, 0.97, CAB[0], CAB[1], 0.14, 0.80), BLUE)               # the door and sill
    blk(sbox(s, 0.966, 0.976, 2.10, 2.90, 0.30, 0.34), BLACK)                # the door's line
blk(box(CAB[0], 2.30, -0.78, 0.78, 0.50, 0.80), BLACK)                       # the dash
# The seat and the camera face the nose: their own -Z (their x right, y up).
SEAT = part("seat", sbox(1, 0.12, 0.68, 2.45, 3.03, 0.24, 0.84), axes_from(RIGHT, UP), BLACK, material="foam")
blk(sbox(-1, 0.14, 0.66, 2.55, 3.03, 0.24, 0.44), BLACK, material="foam")   # the passenger's seat
blk(sbox(-1, 0.14, 0.66, 2.93, 3.03, 0.44, 0.84), BLACK, material="foam")
CAMERA = part("camera", sbox(1, 0.35, 0.40, 2.80, 2.85, 1.02, 1.07), axes_from(RIGHT, UP), BLACK,
              material="plastic", settings={"fov": 78.0})
b.link(CAMERA, "seat", SEAT, "occupied")
wedge(box(CAB[0], 2.55, -0.70, 0.70, 0.86, 1.20), DOWN, AFT, TINT, material="acrylic")   # the windscreen
for s in SIDES:
    wedge(sbox(s, 0.70, 0.78, CAB[0], 2.55, 0.86, 1.20), DOWN, AFT, BLUE)    # the A-pillar
    part("block", sbox(s, 0.76, 0.78, 2.55, 2.95, 0.80, 1.14), IDENT, TINT, material="acrylic")   # the side glass
    blk(sbox(s, 0.70, 0.80, 2.95, CAB[1], 0.80, 1.20), BLUE)                 # the B-pillar
    blk(sbox(s, 0.70, 0.80, 2.55, 2.95, 1.14, 1.20), BLUE)                   # the rail over the glass
    half("half_cylinder", sbox(s, 0.03, 0.30, 2.55, CAB[1], 1.20, 1.26), AFT, UP, WHITE)   # a bubble
blk(box(2.55, CAB[1], -0.74, 0.74, 1.16, 1.20), BLUE)                         # the roof

# Behind the cabin: the rear arches, the hips over them, the fastback, the
# deck and the tail.
blk(box(ARCH_R[0], ARCH_R[1], -0.38, 0.38, 0.14, 0.40), BLUE)                # between the arches: low,
blk(box(ARCH_R[0], ARCH_R[1], -0.50, 0.50, 0.88, 0.96), BLUE)                # a deck over it,
blk(box(ARCH_R[0], ARCH_R[1], -0.38, -0.32, 0.40, 0.88), BLUE)               # and walls each side,
blk(box(ARCH_R[0], ARCH_R[1], 0.32, 0.38, 0.40, 0.88), BLUE)                 # clear of the uprights
for s in SIDES:
    blk(sbox(s, 0.50, 0.98, ARCH_R[0], ARCH_R[1], 0.84, 0.96), BLUE)         # the hip over the wheel, the spring under it
    blk(sbox(s, 0.50, 0.98, ARCH_R[1], 4.46, 0.18, 0.96), BLUE)              # behind the wheel
blk(box(ARCH_R[1], 4.46, -0.50, 0.50, 0.18, 0.96), BLUE)
wedge(box(CAB[1], 3.85, -0.70, 0.70, 0.96, 1.20), DOWN, FWD, TINT)         # the fastback's glass
for s in SIDES:
    wedge(sbox(s, 0.70, 0.86, CAB[1], 3.85, 0.96, 1.20), DOWN, FWD, BLUE)
    wedge(sbox(s, 0.05, 0.28, CAB[1], 3.85, 0.97, 1.21), DOWN, FWD, WHITE)   # the stripes down the glass
    blk(sbox(s, 0.05, 0.28, 3.85, 4.46, 0.96, 0.97), WHITE)                  # and along the deck
wedge(box(4.30, 4.46, -0.90, 0.90, 0.96, 1.02), DOWN, FWD, BLUE)            # the ducktail lip
# The tail: lights, the diffuser's fins, the twin pipes in the middle.
TAIL_LIGHTS = []
for s in SIDES:
    TAIL_LIGHTS.append(part("light_panel", sbox(s, 0.45, 0.88, 4.46, 4.475, 0.76, 0.86),
                            axes_from(side(s), AFT), RED, material="plastic",
                            settings={"color": "#ff1a1a", "brightness": 3.0}))
blk(box(4.30, 4.47, -0.70, 0.70, 0.12, 0.18), CARBON, material=MAT)
for i in range(5):
    w = -0.56 + i * 0.28
    blk(box(4.05, 4.47, w - 0.02, w + 0.02, 0.10, 0.18), CARBON, material=MAT)
for s in SIDES:
    b.along("cylinder", sbox(s, 0.06, 0.18, 4.46, 4.53, 0.26, 0.38), AFT, STEEL, material="steel")

# ---------------------------------------------------------------------------
# Aero. The splitter under the nose and the rear wing are aero panels, each
# on a servo across the car (its shaft to the left), on a hub off the servo's
# turning end, set at an angle for downforce: the air strikes their tops.
def aero_servo(a, h, angle):
    return part("servo", box(a - 0.07, a + 0.07, -0.11, 0.10, h - 0.07, h + 0.07), axes_from(UP, LEFT), CARBON,
                material=MAT,
                settings={"default_angle": angle, "positive_angle": angle, "negative_angle": angle,
                          "speed": 60.0, "easing": 400.0, "max_torque": 60000.0,
                          "when_idle": "Return to default angle"})


SPLITTER_ANGLE, WING_ANGLE, AIRBRAKE_ANGLE = 12.0, 12.0, 38.0
# The splitter: its servo in the nose's pocket, the hub down to the blade.
SPLIT_SERVO = aero_servo(0.27, 0.28, SPLITTER_ANGLE)    # its housing bolted to the bumper beside the pocket
blk(box(0.22, 0.32, 0.10, 0.16, 0.13, 0.35), CARBON, material=MAT)   # the hub
SPLITTER = part("aero_panel", box(-0.04, 0.42, -0.86, 0.86, 0.10, 0.13), axes_from(FWD, UP), CARBON,
                material=MAT)
# The wing: on a centre post on the deck, the hub up to the main plane; end
# plates and a flap on the plane; two swan-neck posts beside it for show.
blk(box(4.13, 4.27, -0.04, 0.04, 0.96, 1.12), CARBON, material=MAT)   # the centre post
WING_SERVO = aero_servo(4.20, 1.19, WING_ANGLE)
blk(box(4.15, 4.25, 0.10, 0.16, 1.14, 1.30), CARBON, material=MAT)    # the hub
WING = part("aero_panel", box(3.98, 4.44, -0.88, 0.88, 1.30, 1.33), axes_from(FWD, UP), CARBON,
            material=MAT)
WING_FLAP = part("aero_panel", box(4.34, 4.56, -0.88, 0.88, 1.38, 1.40), axes_from(FWD, UP), CARBON,
                 material=MAT)
for s in SIDES:
    blk(sbox(s, 0.88, 0.90, 3.96, 4.58, 1.22, 1.44), CARBON, material=MAT)   # end plate
    blk(sbox(s, 0.44, 0.47, 4.08, 4.26, 0.96, 1.20), CARBON, material=MAT)   # swan neck (short of the wing)

# ---------------------------------------------------------------------------
# Sensors, on the floor under the passenger's seat.
SPEED = part("speed_sensor", sbox(-1, 0.30, 0.38, 2.30, 2.38, 0.24, 0.32), axes_from(RIGHT, UP), BLACK,
             material="plastic")
INSTRUMENT = part("instrument", sbox(1, 0.30, 0.44, 2.30, 2.31, 0.63, 0.77), axes_from(RIGHT, UP), BLACK,
                  material="plastic", settings={"kind": "Airspeed", "top": 100.0, "label": "m/s"})

# ---------------------------------------------------------------------------
# Logic: weightless and hidden once spawned, in rows on the pad's floor in
# its corner. As the jets'.
_logic_slot = [0]


def logic(ptype, settings, links=None):
    n = _logic_slot[0]
    _logic_slot[0] += 1
    col, row = n % 14, n // 14
    x, z = 4 + col * 1.5, 4 + row * 1.5
    d = {}
    if links:
        d = {port: {"part": src, "output": out} for port, (src, out) in links.items()}
    return b.add(ptype, (x, x + 1, 0, 0.5, z, z + 1), IDENT, "#2a2c33", material="plastic",
                 settings=settings, links=d)


def pad(control, deadzone=0.08, curve=1.0, mode="Hold"):
    return logic("gamepad_input", {"control": control, "mode": mode, "curve": curve, "deadzone": deadzone,
                                   "scale": 1.0, "output": "One control"})


def key(k, second=None):
    return logic("input_block", {"key": k, "mode": "Hold",
                                 "output": "Number from two keys" if second else "Boolean",
                                 "second_key": second or ""})


def gate(op, a=None, b_=None, c=None, value=0.0):
    links = {}
    for port, src in (("a", a), ("b", b_), ("c", c)):
        if src is not None:
            links[port] = src
    return logic("number_gate", {"operation": op, "value": value}, links)


def bgate(op, a=None, b_=None):
    links = {}
    for port, src in (("a", a), ("b", b_)):
        if src is not None:
            links[port] = src
    return logic("boolean_gate", {"operation": op}, links)


def V(i):
    return (i, "value")


def R(i):
    return (i, "result")


def T(i):
    return (i, "is_true")


FV = (SPEED, "forward")                      # m/s along the car, + forward

# The controls: the controller, or the keys.
rt, lt = pad("RT / R2 trigger", 0.04), pad("LT / L2 trigger", 0.04)
rb = pad("RB / R1")
stick = pad("Left stick X (right +)", 0.12, 1.5)
kw, ks, ksh = key("W"), key("S"), key("Shift")
kturn = key("D", "A")
gas = gate("Max", V(rt), V(kw))
brake = gate("Max", V(lt), V(ks))
handbrake = gate("Max", V(rb), V(ksh))
turn = gate("Max", R(gate("Min", R(gate("Add", V(stick), V(kturn))), value=1.0)), value=-1.0)

# Gas: a share of the motors' torque, held to a steady power as the speed
# rises (full torque up to POWER / full force, about 85 m/s). The game's air
# drag counts a car's whole outline as a flat plate, several times a real
# Viper's drag, so it takes about 1.9 MW (2,500 hp) to hold 330 km/h; the
# traction control keeps that from just spinning the tyres.
POWER = 1900000.0                            # W
LAUNCH = 1.0                                 # the most of the motors' torque the gas asks for
full_force = 2 * FRONT_TORQUE / (FD / 2.0) + 2 * REAR_TORQUE / (RD / 2.0)
v_floor = gate("Max", FV, value=1.0)
power_share = gate("Divide", R(gate("Constant", value=POWER / full_force)), R(v_floor))
share = gate("Min", R(power_share), value=LAUNCH)
push = gate("Multiply", R(gas), R(share))

# Backing up: LT (or S) held at a stop for a quarter of a second, gas off,
# and not already going back fast. The wait is a PID following the "held at
# a stop" signal, so a stop at the end of braking stays a stop.
rolling = gate("Compare", FV, value=0.6)
asking = gate("Compare", R(brake), value=0.15)
gas_on = gate("Compare", R(gas), value=0.05)
held_at_stop = bgate("AND", T(asking), R(bgate("NOR", T(rolling), T(gas_on))))
waited = logic("pid_controller", {"kp": 0.0, "ki": 5.0, "kd": 0.0, "output_min": 0.0, "output_max": 1.0},
               {"setpoint": R(held_at_stop)})
b.link(waited, "measurement", waited, "output")
backing = bgate("AND", R(held_at_stop), T(gate("Compare", (waited, "output"), value=0.7)))
not_too_fast = gate("Compare", FV, value=-9.0)
backing_go = bgate("AND", R(backing), T(not_too_fast))
reverse = gate("Select", R(backing_go), R(gate("Multiply", R(brake), value=0.4)))
drive = gate("Subtract", R(push), R(reverse))
drive_right = gate("Multiply", R(drive), value=-1.0)     # the right-hand motors turn the other way

# Traction control: each wheel's rim speed against the car's; past 8 % and
# a metre a second more, the torque is cut, all of it by 2.5 m/s more. Both
# wheels on an axle are cut together, by the one slipping more, so it
# doesn't pull the car to one side. And the front motors hand over to the
# rear as the speed rises (all of their torque to 30 m/s, a fifth from 62):
# at speed the front is light, and its tyres would only spin.
speed_abs = gate("Absolute value", FV)
allowed = gate("Add", R(gate("Multiply", R(speed_abs), value=1.08)), value=1.0)
front_share = gate("Clamp", R(gate("Add", R(gate("Multiply", FV, value=-0.025)), value=1.75)),
                   c=R(gate("Constant", value=0.2)), value=1.0)
TRACTION, RIMS = {}, {}
for motors, diameter in ((FRONT_MOTORS, FD), (REAR_MOTORS, RD)):
    grips = []
    for s in SIDES:
        rim = gate("Absolute value", R(gate("Multiply", (motors[s], "shaft_speed"),
                                            value=6.2832 / 60.0 * diameter / 2.0)))
        RIMS[motors[s]] = rim
        spare = gate("Map range", R(gate("Subtract", R(rim), R(allowed))), value=2.5)   # 1 - excess / 2.5
        grips.append(gate("Clamp", R(spare), value=1.0))                               # 0 to 1
    grip = gate("Min", R(grips[0]), R(grips[1]))
    if motors is FRONT_MOTORS:
        grip = gate("Multiply", R(grip), R(front_share))
    for s in SIDES:
        TRACTION[motors[s]] = grip
        b.link(motors[s], "speed", *R(gate("Multiply", R(drive if s > 0 else drive_right), R(grip))))

# Brakes: the motors hold their wheels, the front harder, with anti-lock:
# a wheel turning slower than 90 % of the car's speed less a metre a second
# eases off its axle's brakes, all the way by 3 m/s slower still; a wheel
# that locks would neither steer nor hold the line. The parking brake holds
# the rear wheels fully, anti-lock or not: that's how you drift.
braking = gate("Select", R(backing), c=R(brake), value=0.0)
floor_speed = gate("Subtract", R(gate("Multiply", R(speed_abs), value=0.9)), value=1.0)
ANTILOCK = {}
for motors in (FRONT_MOTORS, REAR_MOTORS):
    holds = []
    for s in SIDES:
        under = gate("Subtract", R(floor_speed), R(RIMS[motors[s]]))
        holds.append(gate("Clamp", R(gate("Map range", R(under), value=3.0)), value=1.0))   # 1 - under / 3
    ANTILOCK[id(motors)] = gate("Min", R(holds[0]), R(holds[1]))
front_brake = gate("Multiply", R(braking), R(ANTILOCK[id(FRONT_MOTORS)]))
rear_brake = gate("Max", R(gate("Multiply", R(gate("Multiply", R(braking), value=0.6)), R(ANTILOCK[id(REAR_MOTORS)]))),
                  R(handbrake))
for s in SIDES:
    b.link(FRONT_MOTORS[s], "brake", *R(front_brake))
    b.link(REAR_MOTORS[s], "brake", *R(rear_brake))

# Steering: full stick asks for about as hard a turn as the tyres can hold
# at that speed (a lock of wheelbase x 13 m/s^2 / speed^2: 35 degrees up to
# 7 m/s, 8 at 15 m/s, 1.2 at 40), never more than 35; and in a slide, as
# much as the slide's angle, to steer into it.
STEER_G = 13.0
v_sq = gate("Multiply", R(v_floor), R(v_floor))
grip_lock = gate("Divide", R(gate("Constant", value=(AR - AF) * STEER_G * 57.3)), R(v_sq))
slide = gate("Multiply", R(gate("Divide", R(gate("Absolute value", (SPEED, "sideways"))), R(v_floor))), value=57.3)
slide_lock = gate("Multiply", R(gate("Subtract", R(slide), value=3.0)), value=1.3)
lock = gate("Min", R(gate("Max", R(grip_lock), R(slide_lock))), value=35.0)
steer_angle = gate("Multiply", R(turn), R(lock))
for s in SIDES:
    b.link(STEERS[s], "angle", *R(steer_angle))

# The wing: stood up as an air brake when braking hard above 25 m/s.
air_brake = bgate("AND", T(gate("Compare", R(braking), value=0.4)), T(gate("Compare", FV, value=25.0)))
wing_angle = gate("Add", R(gate("Multiply", R(air_brake), value=AIRBRAKE_ANGLE - WING_ANGLE)), value=WING_ANGLE)
b.link(WING_SERVO, "angle", *R(wing_angle))

# Lights: the headlights are always on (nothing linked); the brake lights
# with the brakes.
brake_lit = gate("Compare", R(gate("Max", R(braking), R(handbrake))), value=0.05)
for i in TAIL_LIGHTS:
    b.link(i, "on", *T(brake_lit))

# On the screen: the speed in km/h, and R when backing up.
kmh = gate("Multiply", R(speed_abs), value=3.6)
# The indicators ride in the car (in the hollow between the rear arches),
# not on the pad with the logic, so they go where it goes.
def hud(label, color, show_value, a0):
    return part("hud_indicator", box(a0, a0 + 0.25, -0.125, 0.125, 0.40, 0.525), IDENT, "#2a2c33",
                material="plastic", settings={"label": label, "color": color, "show_value": show_value})


SPEEDO = hud("KM/H", "#ffffff", True, 3.10)
b.link(SPEEDO, "value", *R(kmh))
REV_LIT = hud("R", "#ffb020", False, 3.38)
b.link(REV_LIT, "on", *R(backing))
HB_LIT = hud("PARKING BRAKE", "#ff5040", False, 3.66)
b.link(HB_LIT, "on", *T(gate("Compare", R(handbrake), value=0.5)))

# ---------------------------------------------------------------------------
# A weigh-in (overlaps counted twice).
FILL = {"spring": 0.3, "wedge": 0.5, "cylinder": 0.785, "half_cylinder": 0.785, "convex_curve": 0.785, "wheel": 0.5,
        "servo": 0.5, "motor": 0.5, "seat": 0.4, "speed_sensor": 0.3, "light_panel": 0.5, "instrument": 0.6}
LOGIC = {"gamepad_input", "input_block", "number_gate", "boolean_gate", "pid_controller", "camera"}
DENSITY = {}


def weigh(parts, only=None):
    mass = mx = my = mz = 0.0
    for p_ in parts:
        if p_["type"] in LOGIC or (only and not only(p_)):
            continue
        sx, sy, sz = p_["size"]
        material = p_["material"]
        if material not in DENSITY:
            DENSITY[material] = material_density(material)
        m = sx * sy * sz / 64.0 * FILL.get(p_["type"], 1.0) * DENSITY[material]
        mass += m
        mx += m * p_["pos"][0]
        my += m * p_["pos"][1]
        mz += m * p_["pos"][2]
    return mass, (mx / mass, my / mass, mz / mass)



def main():
    b.write(OUT)
    names = {"seat": SEAT, "speed": SPEED, "wing_servo": WING_SERVO, "splitter_servo": SPLIT_SERVO,
             "steer_L": STEERS[1], "steer_R": STEERS[-1], "motor_FL": FRONT_MOTORS[1], "motor_FR": FRONT_MOTORS[-1],
             "motor_RL": REAR_MOTORS[1], "motor_RR": REAR_MOTORS[-1], "wing": WING, "flap": WING_FLAP, "splitter": SPLITTER,
             "g_drive": drive, "g_braking": braking, "g_rear_brake": rear_brake, "g_backing": backing,
             "g_steer": steer_angle, "g_wing": wing_angle, "g_share": share,
             "tc_FL": TRACTION[FRONT_MOTORS[1]], "tc_FR": TRACTION[FRONT_MOTORS[-1]],
             "tc_RL": TRACTION[REAR_MOTORS[1]], "tc_RR": TRACTION[REAR_MOTORS[-1]],
             "spring_FL": SPRINGS[(1, "F")], "spring_FR": SPRINGS[(-1, "F")],
             "spring_RL": SPRINGS[(1, "R")], "spring_RR": SPRINGS[(-1, "R")]}
    with open(os.path.join(HERE, "viper.names.json"), "w") as f:
        json.dump(names, f)
    mass, cg = weigh(b.parts)
    wheels, _ = weigh(b.parts, lambda p_: p_["type"] == "wheel")
    print("parts %d (logic %d) | %.0f kg (tyres %.0f) | centre of mass %.2f m back from the nose, %.2f m up, "
          "%.3f m to the left | front axle at %.2f, rear at %.2f" % (
              len(b.parts), _logic_slot[0], mass, wheels, (XN - cg[0]) / M, cg[1] / M, (ZC - cg[2]) / M, AF, AR))


if __name__ == "__main__":
    main()
