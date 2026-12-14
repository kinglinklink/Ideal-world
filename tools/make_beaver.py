"""Writes the Beaver: a bush plane on amphibious floats, in the style of a
turbine (PT6-engined) de Havilland Beaver, built of the game's parts at real
size. It flies on its propeller, lands on water or on its wheels, and taxis
on both.

    python3 tools/make_beaver.py [out.json]      (default saves/Beaver.json)

One metre is 4 cells. Up is +Y and the ground is y 0; the nose points along
+X (east). Its left is -Z. Measurements below are metres: a back from the
propeller, w out to the left, h up from the ground.

How it flies:
- A four-bladed, 2.8 m propeller on a motor held at 2,200 rpm. The throttle
  sets the blade pitch (a constant-speed propeller, as on a turboprop): more
  pitch, more thrust, up to the engine's power. LT (or Ctrl) turns the blades
  past flat for reverse thrust, to slow down on the water or a short strip.
- High wings of living skin, with flaps inboard and ailerons outboard; a
  tailplane with elevators, a fin and rudder.
- Floats of thin sealed shells, so they hold the plane high on the water.
  A water rudder under each float's stern turns with the rudder pedals,
  and works only in the water. Four wheels poke out of the floats: two at
  the front on steering servos (they turn with the pedals) and two at the
  back, so it rolls on a runway as well.
- A flight computer helps, gently: below flying speed the stick moves the
  elevator directly (pull to lift the nose for takeoff); above it the stick
  asks for a pitch rate and holds the nose where you leave it. The stick
  rolls it at a rate you ask for, and let go it levels the wings.

Controls (controller; keys in brackets):
    left stick        pitch and roll (W S A D)
    LB / RB           rudder, nose wheels and water rudders (Q / E)
    RT                throttle (Shift); M sets cruise power on and off
    LT                reverse thrust (Ctrl)
    Y                 flaps down and up (F)
    D-pad up          gear up and down (G): up for the water, down for land
"""
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from build_kit import Build, IDENT, cross  # noqa: E402

ARGS = [a for a in sys.argv[1:] if not a.startswith("--")]
OUT = ARGS[0] if ARGS else os.path.join(HERE, "..", "saves", "Beaver.json")

YELLOW = "#e2b21a"       # bush-plane yellow
RED = "#b3241c"          # the trim stripe and the floats' decks
WHITE = "#ece9e2"
METAL = "#6a6e73"
DARK = "#17181b"
GLASS = "#7d97a3"
LAMP_RED = "#ff2a20"
LAMP_GREEN = "#30ff60"
LAMP_WHITE = "#ffffff"
SKIN = "cobalt_titanium"     # light and the game's strongest

b = Build("Beaver", pad_width=512)
M = 4.0                  # cells per metre
XN = 470.0               # the propeller's plane, 10.5 m in from the pad's east edge
ZC = 100.0               # the centreline, 25 m in: clear of the wing's span
SIDES = (1, -1)          # +1 the left side (-Z), -1 the right (+Z)
FWD, AFT = [1, 0, 0], [-1, 0, 0]
LEFT, RIGHT = [0, 0, -1], [0, 0, 1]
UP, DOWN = [0, 1, 0], [0, -1, 0]
IDENTITY = ([1, 0, 0], [0, 1, 0], [0, 0, 1])
NOSE_AXES = ([0, 0, 1], [0, 1, 0], [-1, 0, 0])     # own -Z forward, Y up (sensors)
PROP_AXES = ([0, 1, 0], [1, 0, 0], [0, 0, -1])     # own Y forward: the motor's and propeller's spin axis
DOWN_AXES = ([1, 0, 0], [0, -1, 0], [0, 0, -1])    # own Y down: a servo turning about the vertical, base on top
# Door hinge servos (hinge along their own X): base on the forward face,
# the leaf and what hangs behind turning about the hinge.
SPAN_HINGE = ([0, 0, 1], [-1, 0, 0], [0, -1, 0])   # hinge across the plane (flaps, ailerons, elevators)
UPRIGHT_HINGE = ([0, 1, 0], [-1, 0, 0], [0, 0, 1])  # hinge upright (the rudder)
SIDE_PANEL = ([1, 0, 0], [0, 0, 1], [0, -1, 0])   # a panel standing upright along the plane


def snap(v):
    return round(v * 200.0) / 200.0


def box(a0, a1, w0, w1, h0, h1):
    """a0 to a1 metres back from the propeller, w0 to w1 out to the left, h0 to h1 up."""
    xs = sorted((XN - a0 * M, XN - a1 * M))
    zs = sorted((ZC - w0 * M, ZC - w1 * M))
    return (snap(xs[0]), snap(xs[1]), snap(h0 * M), snap(h1 * M), snap(zs[0]), snap(zs[1]))


def sbox(s, w0, w1, a0, a1, h0, h1):
    """As box, mirrored: w0 to w1 out to side s (+1 left, -1 right)."""
    return box(a0, a1, s * w0, s * w1, h0, h1)


def side(s):
    return LEFT if s > 0 else RIGHT


def axes_from(x, y):
    return (list(x), list(y), cross(x, y))


def part(ptype, bx, axes, color, **kw):
    kw.setdefault("material", SKIN)
    return b.add(ptype, bx, axes, color, **kw)


def blk(bx, color=YELLOW, **kw):
    return part("block", bx, IDENTITY, color, **kw)


def wedge(bx, full_a, full_b, color=YELLOW, **kw):
    kw.setdefault("material", SKIN)
    return b.wedge(bx, full_a, full_b, color, **kw)


def panel(bx, color=YELLOW, ptype="aero_panel_skin", axes=IDENTITY, **kw):
    return part(ptype, bx, axes, color, **kw)


def shell(a0, a1, w, h0, h1, t, color=YELLOW, ends=True):
    """A hollow box: four walls t thick round a0..a1, and end walls."""
    blk(box(a0, a1, -w, w, h0, h0 + t), color)                       # floor
    blk(box(a0, a1, -w, w, h1 - t, h1), color)                       # roof
    for s in SIDES:
        blk(sbox(s, w - t, w, a0, a1, h0 + t, h1 - t), color)        # walls
    if ends:
        blk(box(a0, a0 + t, -(w - t), w - t, h0 + t, h1 - t), color)
        blk(box(a1 - t, a1, -(w - t), w - t, h0 + t, h1 - t), color)


SERVO_FAST = {"default_angle": 0.0, "positive_angle": 30.0, "negative_angle": -30.0,
              "speed": 120.0, "easing": 1200.0, "max_torque": 200000.0,
              "when_idle": "Return to default angle"}

# ---------------------------------------------------------------------------
# The floats: thin sealed shells, so the air in them holds the plane up; a
# bow sweeping up in front, a deck on top.
F_W = (0.95, 1.75)       # inner and outer side, out from the centreline
F_H = (0.55, 1.20)       # bottom and top
F_A = (-0.60, 6.40)      # front and back of the box (the bow is ahead of it)
T = 0.05
FLOAT_MID = (F_W[0] + F_W[1]) / 2
for s in SIDES:
    blk(sbox(s, F_W[0], F_W[1], F_A[0], F_A[1], F_H[0], F_H[0] + T), WHITE)            # bottom
    blk(sbox(s, F_W[0], F_W[1], F_A[0], F_A[1], F_H[1] - T, F_H[1]), RED)              # deck
    blk(sbox(s, F_W[0], F_W[0] + T, F_A[0], F_A[1], F_H[0] + T, F_H[1] - T), WHITE)    # inner side
    blk(sbox(s, F_W[1] - T, F_W[1], F_A[0], F_A[1], F_H[0] + T, F_H[1] - T), WHITE)    # outer side
    blk(sbox(s, F_W[0] + T, F_W[1] - T, F_A[0], F_A[0] + T, F_H[0] + T, F_H[1] - T), WHITE)   # front bulkhead
    blk(sbox(s, F_W[0] + T, F_W[1] - T, F_A[1] - T, F_A[1], F_H[0] + T, F_H[1] - T), WHITE)   # back bulkhead
    blk(sbox(s, F_W[0] + T, F_W[1] - T, 2.90, 2.90 + T, F_H[0] + T, F_H[1] - T), WHITE)       # a middle bulkhead
    # The bow: solid, its bottom sweeping up to the front.
    wedge(sbox(s, F_W[0], F_W[1], F_A[0] - 0.70, F_A[0], F_H[0], F_H[1]), UP, AFT, WHITE)
    # The stern: the bottom sweeps up behind, as a float's does past its step.
    wedge(sbox(s, F_W[0], F_W[1], F_A[1], F_A[1] + 0.60, F_H[0] + 0.25, F_H[1]), UP, FWD, WHITE)

# The gear, amphibious-float style: each wheel hangs on a piston from a
# bracket on the float's outer side, and the pistons pull all four up out of
# the water (D-pad up or G), so they don't drag on a water takeoff. The nose
# wheels turn on steering servos above their pistons. Built down.
WHEEL_AXES = ([0, 0, 1], [0, 1, 0], [-1, 0, 0])     # the axle (own X) across
NOSE_A = 1.05
NOSE_D, NOSE_WD = 0.45, 0.15
MAIN_A = 3.55
MAIN_D, MAIN_WD = 0.56, 0.17
GEAR_TRAVEL = 0.60       # metres the wheels rise
GEAR_PISTON = {"current_length": GEAR_TRAVEL * 4, "target_length": 0.0, "max_length": GEAR_TRAVEL * 4,
               "speed": 0.4, "easing": 1.0, "max_force": 100000.0,
               "when_idle": "Return to starting length"}
STEER = []
WHEELS = []
GEAR_PISTONS = []
for s in SIDES:
    o = F_W[1]
    # Nose: bracket, steering servo, piston, fork, wheel.
    blk(sbox(s, o, o + 0.10, NOSE_A - 0.15, NOSE_A + 0.15, 1.05, 1.20), METAL)             # the bracket
    STEER.append(part("servo", sbox(s, o + 0.10, o + 0.26, NOSE_A - 0.15, NOSE_A + 0.15, 0.95, 1.25), DOWN_AXES,
                      METAL, settings=dict(SERVO_FAST, positive_angle=25.0, negative_angle=-25.0)))
    GEAR_PISTONS.append(part("piston", sbox(s, o + 0.10, o + 0.38, NOSE_A - 0.12, NOSE_A + 0.12, 0.46, 0.95),
                             DOWN_AXES, METAL, settings=dict(GEAR_PISTON)))
    blk(sbox(s, o + 0.32, o + 0.46, NOSE_A - 0.04, NOSE_A + 0.04, NOSE_D / 2 - 0.05, 0.46), METAL)   # the fork
    WHEELS.append(part("wheel", sbox(s, o + 0.46, o + 0.46 + NOSE_WD, NOSE_A - NOSE_D / 2, NOSE_A + NOSE_D / 2,
                                     0.0, NOSE_D),
                       WHEEL_AXES, DARK, material="rubber", settings={"free_spinning": True, "friction": 4.0}))
    # Main: bracket, piston, leg, wheel.
    blk(sbox(s, o, o + 0.10, MAIN_A - 0.10, MAIN_A + 0.10, 1.00, 1.20), METAL)             # the bracket
    GEAR_PISTONS.append(part("piston", sbox(s, o + 0.10, o + 0.28, MAIN_A - 0.10, MAIN_A + 0.10, 0.62, 1.20),
                             DOWN_AXES, METAL, settings=dict(GEAR_PISTON)))
    blk(sbox(s, o + 0.18, o + 0.36, MAIN_A - 0.05, MAIN_A + 0.05, MAIN_D / 2 - 0.06, 0.62), METAL)   # the leg
    WHEELS.append(part("wheel", sbox(s, o + 0.36, o + 0.36 + MAIN_WD, MAIN_A - MAIN_D / 2, MAIN_A + MAIN_D / 2, 0.0,
                                     MAIN_D), WHEEL_AXES, DARK, material="rubber",
                       settings={"free_spinning": True, "friction": 4.0}))

# The water rudders: a small upright blade under each float's stern on a
# servo turning about the vertical. Under water a panel works as a hydrofoil.
WATER_RUDDERS = []
for s in SIDES:
    WATER_RUDDERS.append(part("servo", sbox(s, FLOAT_MID - 0.06, FLOAT_MID + 0.06, F_A[1] - 0.30, F_A[1] - 0.10,
                                            F_H[0] - 0.15, F_H[0]), DOWN_AXES, METAL,
                              settings=dict(SERVO_FAST, positive_angle=30.0, negative_angle=-30.0)))
    panel(sbox(s, FLOAT_MID - 0.02, FLOAT_MID + 0.02, F_A[1] - 0.40, F_A[1] - 0.05, F_H[0] - 0.35, F_H[0] - 0.15),
          METAL, ptype="aero_panel", axes=SIDE_PANEL)

# The struts: two cross tubes under the fuselage, a leg down from each end
# to the float's deck.
FUS_B = 1.85             # the fuselage's bottom
for (a0, a1) in ((0.55, 0.75), (3.30, 3.50)):
    blk(box(a0, a1, -1.45, 1.45, FUS_B - 0.10, FUS_B), METAL)
    for s in SIDES:
        blk(sbox(s, 1.25, 1.45, a0, a1, F_H[1], FUS_B - 0.10), METAL)

# ---------------------------------------------------------------------------
# The engine and the propeller. The motor sits in front of the cowl, the
# propeller on its front face, a spinner on that.
HUB_H = 2.65
R_PROP = 1.40
PROP_RPM = 2200.0
POWER_W = 750000.0                                    # about 1,000 hp
MOTOR_TORQUE = round(POWER_W / (PROP_RPM * 2 * 3.14159265 / 60.0), -1)
MOTOR = part("motor", box(0.06, 0.36, -0.20, 0.20, HUB_H - 0.20, HUB_H + 0.20), PROP_AXES, METAL,
             settings={"max_torque": MOTOR_TORQUE, "max_speed": PROP_RPM, "acceleration": 600.0,
                       "when_idle": "Hold still", "speed_input": "Target speed"})
PROP = part("propeller", box(0.0, 0.06, -R_PROP, R_PROP, HUB_H - R_PROP, HUB_H + R_PROP), PROP_AXES, DARK,
            material="balsa", settings={"blades": 4.0, "pitch": 0.0})
SPINNER = b.along("cone", box(-0.40, 0.0, -0.18, 0.18, HUB_H - 0.18, HUB_H + 0.18), FWD, WHITE, material=SKIN)
# The cowl, the long turbine nose of a Turbo Beaver, with its exhausts.
blk(box(0.42, 1.30, -0.55, 0.55, 2.10, 3.20))
blk(box(0.36, 0.42, -0.30, 0.30, 2.35, 2.95), DARK)                                 # the intake
blk(box(0.60, 1.30, -0.55, 0.55, FUS_B, 2.10), YELLOW)                              # the chin
for s in SIDES:
    blk(sbox(s, 0.55, 0.62, 0.70, 1.00, 2.40, 2.70), DARK)                            # the exhausts

# ---------------------------------------------------------------------------
# The cabin: a thin shell with windows, the pilot's seat inside.
CAB_A = (1.30, 4.60)
CAB_W = 0.62
CAB_H = (FUS_B, 3.45)
blk(box(CAB_A[0], CAB_A[1], -CAB_W, CAB_W, CAB_H[0], CAB_H[0] + T))                  # floor
blk(box(CAB_A[0], CAB_A[1], -CAB_W, CAB_W, CAB_H[1] - T, CAB_H[1]))                  # roof
blk(box(CAB_A[1] - T, CAB_A[1], -(CAB_W - T), CAB_W - T, CAB_H[0] + T, CAB_H[1] - T))   # back wall
WIN_H = (2.60, 3.30)
for s in SIDES:
    blk(sbox(s, CAB_W - T, CAB_W, CAB_A[0], CAB_A[1], CAB_H[0] + T, WIN_H[0]))          # lower wall
    blk(sbox(s, CAB_W - T, CAB_W, CAB_A[0], CAB_A[1], WIN_H[1], CAB_H[1] - T))          # over the windows
    frames = [CAB_A[0], 1.40, 2.60, 2.70, 3.70, 3.80, CAB_A[1]]
    for k in range(0, len(frames) - 1):
        a0, a1 = frames[k], frames[k + 1]
        if k % 2 == 0:
            blk(sbox(s, CAB_W - T, CAB_W, a0, a1, WIN_H[0], WIN_H[1]))                   # a frame
        else:
            part("block", sbox(s, CAB_W - 0.015, CAB_W, a0, a1, WIN_H[0], WIN_H[1]), IDENTITY, GLASS,
                 material="acrylic")                                                    # a window
# The windscreen, sloping back from the cowl's top to the roof.
wedge(box(1.30, 1.75, -(CAB_W - T), CAB_W - T, 3.20, CAB_H[1] - T), DOWN, AFT, GLASS, material="acrylic")
blk(box(1.30, 1.75, -(CAB_W - T), CAB_W - T, 2.10, 3.20), YELLOW)                    # the panel under it
SEAT = part("seat", box(2.00, 2.70, -0.35, 0.35, CAB_H[0] + T, CAB_H[0] + T + 0.70), axes_from(RIGHT, UP), DARK,
            material="foam")
blk(box(3.10, 3.70, -0.55, 0.55, CAB_H[0] + T, CAB_H[0] + 0.45), DARK, material="foam")   # the back bench

# The tail cone: hollow sections, narrowing and rising to the tail.
TAIL = [(4.60, 6.40, 0.50, 2.05, 3.40), (6.40, 7.80, 0.36, 2.40, 3.30), (7.80, 9.00, 0.22, 2.75, 3.15)]
for (a0, a1, hw, h0, h1) in TAIL:
    shell(a0, a1, hw, h0, h1, 0.04)
wedge(box(4.60, 6.40, -0.50, 0.50, FUS_B, 2.05), UP, FWD)                             # the belly sweeping up

# ---------------------------------------------------------------------------
# The wing: high, on the cabin roof. Fixed in front, door hinge servos along
# the hinge line, flaps inboard and ailerons outboard behind it.
W_H = (CAB_H[1], CAB_H[1] + 0.03)
W_A = (1.95, 2.95, 3.20, 3.60)        # leading edge, hinge line front, back of the servos, trailing edge
SPAN = 7.30
FLAP_W = (0.70, 4.00)
AIL_W = (4.00, 7.20)
panel(box(W_A[0], W_A[1], -SPAN, SPAN, *W_H))                                        # the main wing
panel(box(W_A[1], W_A[3], -0.70, 0.70, *W_H))                                        # over the cabin
FLAPS, AILERONS = [], []
for s in SIDES:
    for (w0, w1, out) in ((FLAP_W[0], FLAP_W[1], FLAPS), (AIL_W[0], AIL_W[1], AILERONS)):
        w0_, w1_ = w0 + 0.025, w1 - 0.025
        servo = part("door_hinge_servo", sbox(s, w0_, w1_, W_A[1], W_A[2], W_H[0], W_H[0] + 0.10), SPAN_HINGE, METAL,
                     settings=dict(SERVO_FAST, positive_angle=40.0, negative_angle=-40.0))
        panel(sbox(s, w0_, w1_, W_A[2], W_A[3], *W_H))
        out.append((s, servo))
    panel(sbox(s, AIL_W[1], SPAN, W_A[1], W_A[3], *W_H))                              # the tip, behind
# Navigation lights on the wing tips and the tail.
for s, color in ((1, LAMP_RED), (-1, LAMP_GREEN)):
    part("light_panel", sbox(s, SPAN, SPAN + 0.02, 2.20, 2.60, W_H[0] - 0.05, W_H[1] + 0.05),
         axes_from(FWD, side(s)), color, material="plastic", settings={"color": color, "brightness": 0.6})

# The tail: a tailplane on the tail cone with elevators behind, a fin with a
# rudder behind it.
S_H = (TAIL[2][4], TAIL[2][4] + 0.03)
S_A = (7.90, 8.60, 8.85, 9.30)
S_SPAN = 2.50
panel(box(S_A[0], S_A[1], -S_SPAN, S_SPAN, *S_H))
panel(box(S_A[1], 9.00, -0.22, 0.22, *S_H))                                          # over the cone's end
ELEVATORS = []
for s in SIDES:
    servo = part("door_hinge_servo", sbox(s, 0.25, S_SPAN, S_A[1], S_A[2], S_H[0], S_H[0] + 0.10), SPAN_HINGE,
                 METAL, settings=dict(SERVO_FAST, positive_angle=30.0, negative_angle=-30.0))
    panel(sbox(s, 0.25, S_SPAN, S_A[2], S_A[3], *S_H))
    ELEVATORS.append((s, servo))
FIN_H = (S_H[1], 4.70)
panel(box(7.80, 8.60, -0.015, 0.015, *FIN_H), axes=SIDE_PANEL)
RUDDER = part("door_hinge_servo", box(8.60, 8.85, -0.05, 0.05, 3.35, FIN_H[1]), UPRIGHT_HINGE, METAL,
              settings=dict(SERVO_FAST, positive_angle=30.0, negative_angle=-30.0))
panel(box(8.85, 9.40, -0.015, 0.015, 3.35, FIN_H[1]), axes=SIDE_PANEL)
part("light_panel", box(9.40, 9.42, -0.05, 0.05, 4.30, 4.50), axes_from(LEFT, AFT), LAMP_WHITE,
     material="plastic", settings={"color": LAMP_WHITE, "brightness": 0.6})

# ---------------------------------------------------------------------------
# Sensors, under the cabin floor's middle.
SENS_A = 2.60
ATT = part("attitude_sensor", box(SENS_A - 0.10, SENS_A, -0.05, 0.05, FUS_B - 0.10, FUS_B), NOSE_AXES, DARK,
           material="plastic")
SPEED = part("speed_sensor", box(SENS_A, SENS_A + 0.10, -0.05, 0.05, FUS_B - 0.10, FUS_B), NOSE_AXES, DARK,
             material="plastic")
ALT = part("altitude_sensor", box(SENS_A + 0.10, SENS_A + 0.20, -0.05, 0.05, FUS_B - 0.10, FUS_B), NOSE_AXES, DARK,
           material="plastic")


# ---------------------------------------------------------------------------
# Weights: every part's volume share from the game's part list.
def _fills():
    text = open(os.path.join(HERE, "..", "scripts", "part_library.gd")).read()
    out = {}
    for m in re.finditer(r'^\t"([a-z_]+)": \["[^"]*", "[^"]*", Vector3\([^)]*\), ([0-9.]+),', text, re.M):
        out[m.group(1)] = float(m.group(2))
    return out


def _densities():
    text = open(os.path.join(HERE, "..", "scripts", "material_library.gd")).read()
    return {m.group(1): float(m.group(2)) for m in re.finditer(r'"([a-z_]+)": \{"name": "[^"]*", "density": ([0-9.]+)', text)}


FILL = _fills()
DENSITY = _densities()
CONTROL = {"input_block", "boolean_gate", "number_gate", "pid_controller", "pwm_generator", "mouse_click",
           "gamepad_input", "camera", "hud_indicator"}


def hidden(p_):
    return p_["type"] in CONTROL and not p_.get("settings", {}).get("visible_after_spawn")


def mass_of(p_):
    if hidden(p_):
        return 0.0
    sx, sy, sz = p_["size"]
    return sx * sy * sz / 64.0 * FILL.get(p_["type"], 1.0) * DENSITY[p_["material"]]


def centre(indices):
    total, moment = 0.0, [0.0, 0.0, 0.0]
    for i in indices:
        m = mass_of(b.parts[i])
        total += m
        for k in range(3):
            moment[k] += m * b.parts[i]["pos"][k]
    return [v / total for v in moment], total


# Ballast: a tungsten plate in the cowl's floor puts the centre of mass a
# third of the way back along the wing's chord, ahead of where the tail
# would let it go.
CG_WANT = 2.65
(cx, cy, cz), total = centre(range(len(b.parts)))
at = 1.05
need = total * (cx - (XN - CG_WANT * M)) / ((XN - CG_WANT * M) - (XN - at * M))   # kg at `at` to bring it forward
need = max(need, 0.0)
length = need / (DENSITY["tungsten"] * 1.00 * 0.10) if need > 0 else 0.0
if need > 0:
    blk(box(at - length / 2, at + length / 2, -0.50, 0.50, FUS_B - 0.10, FUS_B), DARK, material="tungsten")
BALLAST_KG = need
(CGX, CGY, CGZ), MASS = centre(range(len(b.parts)))
CG_A = (XN - CGX) / M
CG_H = CGY / M

# ---------------------------------------------------------------------------
# Logic: weightless and hidden once spawned, in rows on the pad's floor.
_logic_slot = [0]


def logic(ptype, settings, links=None):
    n = _logic_slot[0]
    _logic_slot[0] += 1
    col, row = n % 16, n // 16
    x, z = 4 + col * 1.5, 4 + row * 1.5
    d = {}
    if links:
        d = {port: {"part": src, "output": out} for port, (src, out) in links.items()}
    return b.add(ptype, (x, x + 1, 0, 0.5, z, z + 1), IDENT, "#2a2c33", material="plastic",
                 settings=settings, links=d)


def pad(control, deadzone=0.12, mode="Hold", curve=1.0):
    return logic("gamepad_input", {"control": control, "mode": mode, "curve": curve, "deadzone": deadzone,
                                   "scale": 1.0, "output": "One control"})


def key(k, second=None, mode="Hold"):
    return logic("input_block", {"key": k, "mode": mode,
                                 "output": "Number from two keys" if second else "Boolean",
                                 "second_key": second or ""})


def gate(op, a=None, b_=None, c=None, value=0.0):
    links = {}
    for port, src in (("a", a), ("b", b_), ("c", c)):
        if src is not None:
            links[port] = src
    return logic("number_gate", {"operation": op, "value": value}, links)


def bgate(op, a=None, b_=None, seconds=1.0):
    links = {}
    for port, src in (("a", a), ("b", b_)):
        if src is not None:
            links[port] = src
    return logic("boolean_gate", {"operation": op, "seconds": seconds}, links)


def pid(setpoint, measured, kp, ki=0.0, kd=0.0, lo=-1.0, hi=1.0):
    links = {}
    if setpoint is not None:
        links["setpoint"] = setpoint
    if measured is not None:
        links["measurement"] = measured
    return logic("pid_controller", {"kp": kp, "ki": ki, "kd": kd, "output_min": lo, "output_max": hi}, links)


def V(i):
    return (i, "value")


def R(i):
    return (i, "result")


def T_(i):
    return (i, "is_true")


def P(i):
    return (i, "pressed")


def O(i):
    return (i, "output")


def const(v):
    return R(gate("Constant", value=v))


def clamp(src, lo, hi):
    return R(gate("Clamp", src, const(lo), const(hi)))


def add(a, b_):
    return R(gate("Add", a, b_))


def sub(a, b_):
    return R(gate("Subtract", a, b_))


def mul(a, k):
    return R(gate("Multiply", a, value=k))


def times(a, b_):
    return R(gate("Multiply", a, b_))


def select(cond, yes, no):
    return R(gate("Select", cond, yes, no))


# Signs: which way each servo's positive angle moves its surface (checked in
# tools/beaver_test.gd).
TE_DOWN = 1.0            # a span hinge's positive angle: trailing edge down
TE_RIGHT = 1.0           # the rudder's positive angle: trailing edge to the right
FRONT_RIGHT = 1.0        # a servo turning about the vertical: its front to the right
# The attitude sensor's signs.
PITCH_UP = 1.0           # pitch and pitch rate: + nose up
ROLL_RIGHT = 1.0         # roll and roll rate: + right wing down
YAW_RIGHT = 1.0          # yaw rate: + nose right

# What you ask for.
CRUISE = 0.7             # the power M sets
stick_pitch = clamp(add(V(pad("Left stick Y (up +)")), V(key("W", "S"))), -1.0, 1.0)     # + : stick forward
stick_roll = clamp(add(V(pad("Left stick X (right +)")), V(key("D", "A"))), -1.0, 1.0)   # + : roll right
pedal = clamp(add(sub(V(pad("RB / R1")), V(pad("LB / L1"))), V(key("E", "Q"))), -1.0, 1.0)   # + : yaw right
cruise = V(key("M", mode="Toggle"))
throttle = clamp(R(gate("Max", R(gate("Max", V(pad("RT / R2 trigger", 0.05)), V(key("Shift")))),
                        mul(cruise, CRUISE))), 0.0, 1.0)
reverse = clamp(R(gate("Max", V(pad("LT / L2 trigger", 0.05)), V(key("Ctrl")))), 0.0, 1.0)
flaps_on = R(bgate("OR", V(pad("Y / Triangle", mode="Toggle")), V(key("F", mode="Toggle"))))
# Gear: either button flips it (two toggles, compared).
gear_up = R(bgate("XOR", V(pad("D-pad up", mode="Toggle")), V(key("G", mode="Toggle"))))
for piston in GEAR_PISTONS:
    b.link(piston, "extend", *gear_up)

pitch = mul((ATT, "pitch"), PITCH_UP)
roll = mul((ATT, "roll"), ROLL_RIGHT)
pitch_rate = mul((ATT, "pitch_rate"), PITCH_UP)
roll_rate = mul((ATT, "roll_rate"), ROLL_RIGHT)
yaw_rate = mul((ATT, "yaw_rate"), YAW_RIGHT)
v_fwd = (SPEED, "forward")

# The propeller: the motor holds its speed; the throttle sets the blades'
# pitch from flat to full, and reverse turns them back past flat.
PITCH_IDLE, PITCH_FULL, PITCH_REVERSE = 3.0, 34.0, -14.0
# A governor keeps the engine at its speed, as a real constant-speed
# propeller does: when the blades take more than the engine can turn, the
# rpm sags and it flattens them until the engine holds 2,150 rpm again. So
# full throttle is the engine's full power at any airspeed: fine pitch on
# the water, coarse in cruise.
GOV_RPM = PROP_RPM - 50.0
gov_trim = O(pid((PROP, "speed"), const(GOV_RPM), 0.05, ki=0.15, lo=-(PITCH_FULL - 1.0), hi=0.0))
gov = add(const(PITCH_FULL), gov_trim)
blade = add(const(PITCH_IDLE), mul(throttle, PITCH_FULL - PITCH_IDLE))
blade = R(gate("Min", blade, gov))
back = R(gate("Max", add(const(PITCH_IDLE), mul(reverse, PITCH_REVERSE - PITCH_IDLE)), mul(gov, -1.0)))
blade = select(T_(gate("Compare", reverse, value=0.1)), back, blade)
b.link(PROP, "pitch", *blade)
b.link(MOTOR, "speed", *const(1.0))

# Flying speed: above it the flight computer flies the stick; below it the
# stick moves the surfaces straight (it fades in from 20 to 30 m/s).
V_FLY0, V_FLY1 = 20.0, 30.0
fly = clamp(mul(sub(v_fwd, const(V_FLY0)), 1.0 / (V_FLY1 - V_FLY0)), 0.0, 1.0)
flying = T_(gate("Compare", v_fwd, value=V_FLY0))
# Surfaces bite harder the faster it goes: their gain falls as (40 / v)^2.
v_safe = R(gate("Max", v_fwd, value=15.0))
sched = clamp(R(gate("Divide", const(1600.0), times(v_safe, v_safe))), 0.25, 4.0)

# Pitch: the stick asks for a pitch rate (forward: nose down).
ELEV_MAX = 25.0
PITCH_RATE_MAX = 20.0
q_want = mul(stick_pitch, -PITCH_RATE_MAX)
q_set = select(flying, q_want, pitch_rate)
pitch_pid = pid(q_set, pitch_rate, 1.2, 0.8, 0.0, -ELEV_MAX, ELEV_MAX)   # + : more nose up wanted
elev_fly = clamp(times(O(pitch_pid), sched), -ELEV_MAX, ELEV_MAX)
elev_direct = mul(stick_pitch, -ELEV_MAX)
# Nose up command +: blend from direct to flown.
elev = add(times(elev_fly, fly), times(elev_direct, sub(const(1.0), fly)))
for (s, servo) in ELEVATORS:
    b.link(servo, "angle", *mul(elev, -TE_DOWN))             # nose up: trailing edge up

# Roll: the stick asks for a roll rate; let go, the wings come level.
AIL_MAX = 20.0
ROLL_RATE_MAX = 60.0
BANK_MAX = 45.0
rolling = T_(gate("Compare", R(gate("Absolute value", stick_roll)), value=0.08))
p_stick = mul(stick_roll, ROLL_RATE_MAX)
p_level = clamp(mul(roll, -1.5), -20.0, 20.0)
p_want = select(rolling, p_stick, p_level)
p_set = select(flying, p_want, roll_rate)
roll_pid = pid(p_set, roll_rate, 0.25, 0.2, 0.0, -AIL_MAX, AIL_MAX)     # + : more roll right wanted
ail_fly = clamp(times(O(roll_pid), sched), -AIL_MAX, AIL_MAX)
ail_direct = mul(stick_roll, AIL_MAX)
ail = add(times(ail_fly, fly), times(ail_direct, sub(const(1.0), fly)))
for (s, servo) in AILERONS:
    # Roll right: the left aileron down, the right one up.
    b.link(servo, "angle", *mul(ail, TE_DOWN * s))

# Flaps: down 30 degrees when set.
FLAP_DOWN = 30.0
flap = select(flaps_on, const(FLAP_DOWN), const(0.0))
for (s, servo) in FLAPS:
    b.link(servo, "angle", *mul(flap, TE_DOWN))

# Yaw: the pedals, with a damper on the yaw rate in the air.
RUDDER_MAX = 25.0
rudder = clamp(add(mul(pedal, RUDDER_MAX), times(mul(yaw_rate, -0.3), fly)), -RUDDER_MAX, RUDDER_MAX)
b.link(RUDDER, "angle", *mul(rudder, TE_RIGHT))
for servo in STEER:
    b.link(servo, "angle", *mul(pedal, 20.0 * FRONT_RIGHT))      # the wheels' fronts to the right
for servo in WATER_RUDDERS:
    b.link(servo, "angle", *mul(pedal, -25.0 * FRONT_RIGHT))     # the blades' backs to the right


# On the screen.
def hud(label, color, show_value, on=None, value=None):
    h = logic("hud_indicator", {"label": label, "color": color, "show_value": show_value})
    if on is not None:
        b.link(h, "on", *on)
    if value is not None:
        b.link(h, "value", *value)
    return h


hud("SPD km/h", "#8cff9a", True, value=mul(v_fwd, 3.6))
hud("ALT m", "#8cff9a", True, value=(ALT, "altitude"))
hud("PWR %", "#ffd040", True, value=mul(throttle, 100.0))
hud("REVERSE", "#ff8030", False, on=T_(gate("Compare", reverse, value=0.1)))
hud("FLAPS", "#80d0ff", False, on=flaps_on)
hud("GEAR UP", "#80d0ff", False, on=gear_up)
hud("CRUISE", "#d0d0d0", False, on=T_(gate("Compare", cruise, value=0.5)))

# ---------------------------------------------------------------------------
# Checks: no two parts of different materials overlap, and every joint's
# turning end touches only what it should.


def world_box(p_):
    half = [0.0, 0.0, 0.0]
    for axis, size in zip((p_["x_axis"], p_["y_axis"], p_["z_axis"]), p_["size"]):
        for k in range(3):
            half[k] += abs(axis[k]) * size / 2.0
    return [p_["pos"][k] - half[k] for k in range(3)], [p_["pos"][k] + half[k] for k in range(3)]


def shown(p_):
    return not hidden(p_)


def overlaps():
    boxes = [world_box(p_) for p_ in b.parts]
    found = []
    for i in range(len(b.parts)):
        if not shown(b.parts[i]):
            continue
        for j in range(i + 1, len(b.parts)):
            if not shown(b.parts[j]) or b.parts[i]["material"] == b.parts[j]["material"]:
                continue
            (l1, h1), (l2, h2) = boxes[i], boxes[j]
            if all(l1[k] < h2[k] - 1e-6 and l2[k] < h1[k] - 1e-6 for k in range(3)):
                found.append((i, b.parts[i]["type"], j, b.parts[j]["type"]))
    return found


def touching(i):
    lo, hi = world_box(b.parts[i])
    out = []
    for j, p_ in enumerate(b.parts):
        if j == i or not shown(p_):
            continue
        l2, h2 = world_box(p_)
        if all(lo[k] <= h2[k] + 0.001 and l2[k] <= hi[k] + 0.001 for k in range(3)):
            out.append(j)
    return out


def piece_box(i, piece):
    """The world box of a servo's or motor's base (3/4 at -Y) or top (1/4 at +Y)."""
    p_ = b.parts[i]
    lo, hi = world_box(p_)
    y = p_["y_axis"]
    k = max(range(3), key=lambda n: abs(y[n]))
    length = hi[k] - lo[k]
    lo, hi = list(lo), list(hi)
    at_high = y[k] > 0
    if piece == "top":
        if at_high:
            lo[k] = hi[k] - length * 0.25
        else:
            hi[k] = lo[k] + length * 0.25
    elif at_high:
        hi[k] = lo[k] + length * 0.75
    else:
        lo[k] = hi[k] - length * 0.75
    return lo, hi


def touches_box(j, bx):
    lo, hi = bx
    l2, h2 = world_box(b.parts[j])
    return all(lo[k] <= h2[k] + 0.001 and l2[k] <= hi[k] + 0.001 for k in range(3))


bad = overlaps()
assert not bad, bad
for joint in [MOTOR] + STEER + WATER_RUDDERS + GEAR_PISTONS:
    tops = [j for j in touching(joint) if touches_box(j, piece_box(joint, "top"))]
    bases = [j for j in touching(joint) if touches_box(j, piece_box(joint, "base"))]
    assert tops and bases, (joint, b.parts[joint]["type"], tops, bases)
    assert not set(tops) & set(bases), (joint, set(tops) & set(bases))


def main():
    b.write(OUT)
    names = {"seat": SEAT, "prop": PROP, "motor": MOTOR, "att": ATT, "speed": SPEED, "alt": ALT,
             "rudder": RUDDER, "elev_L": ELEVATORS[0][1], "elev_R": ELEVATORS[1][1],
             "ail_L": AILERONS[0][1], "ail_R": AILERONS[1][1], "flap_L": FLAPS[0][1], "flap_R": FLAPS[1][1],
             "steer_L": STEER[0], "steer_R": STEER[1],
             "gear_NL": GEAR_PISTONS[0], "gear_ML": GEAR_PISTONS[1], "gear_NR": GEAR_PISTONS[2], "gear_MR": GEAR_PISTONS[3], "water_L": WATER_RUDDERS[0], "water_R": WATER_RUDDERS[1],
             "g_blade": blade[0], "g_elev": elev[0], "g_ail": ail[0], "g_rudder": rudder[0], "g_fly": fly[0]}
    with open(os.path.join(HERE, "beaver.names.json"), "w") as f:
        json.dump(names, f)
    print("parts %d (logic %d) | %.0f kg, ballast %.0f kg | centre of mass %.2f m back, %.2f m up, %.3f m off | "
          "motor %.0f N m at %.0f rpm" % (len(b.parts), _logic_slot[0], MASS, BALLAST_KG, CG_A, CG_H,
                                          (CGZ - ZC) / M, MOTOR_TORQUE, PROP_RPM))


if __name__ == "__main__":
    main()
