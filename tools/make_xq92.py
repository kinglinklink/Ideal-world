"""Writes the XQ-92: an experimental stealth drone with a closed-diamond box
wing that hovers on two counter-rotating lift fans and goes supersonic on a
detonation engine. It is our own take on a War Frontier 3D render that went
round as a reel; the real aircraft doesn't exist.

    python3 tools/make_xq92.py [out.json]       (default saves/XQ-92.json)

Grid cells are 0.25 m; everything below is laid out in metres and turned
into cells as it is placed. The nose points along +Z, up is +Y and the left
is +X. Ground is y 0. Lengthwise stations are metres from the tail end
forward to the nose's tip at 13.

The shape:
- A chined body: a flat-topped six-sided middle section (the chines along
  its sides) that narrows ahead of the wing to a diamond and a pyramid nose.
- The closed-diamond box wing: a lower wing swept back from the chines and
  an upper wing swept forward from the tops of two fins at the tail, drooping
  out to meet the lower wing's tips on two upright tip plates. From above,
  each side is a diamond.
- Lift fans: two six-bladed fans one above the other in a well through the
  middle of the body, turning opposite ways (the lower on a motor on a beam
  across the bottom of the well, the upper on a motor on the lower fan's
  hub). Four louvres over the well snap open when they run.
- The engine: a hidden thruster in a dark duct at the tail with a ring of
  cyan lights, the detonation engine's glow.
- Two coilguns in pods under the nose, copper coils along their barrels.
- Gear that folds into the belly: a nose leg folding back, two main legs
  folding inward (staggered fore and aft, so the folded wheels don't meet).

How it flies:
- In the air it flies on the box wing with a flight computer (the Super
  Mustang's): the stick asks for a pitch rate and a roll rate, it holds the
  attitude when let go, within a g limit and an angle-of-attack limit. The
  upper wing's inboard trailing edges are the elevators, the lower wing's
  middle sections the elevons. There is no rudder: the D-pad turns it with
  a hidden yaw jet in the tail.
- RT is the throttle. The engine gives up to T_MAX, but no more than it
  takes to speed up at A_MAX against the drag, so it can't hit the pilot
  with 10 g off the line; top speed is where T_MAX meets the drag, so the
  thinner the air the faster: about Mach 1.2 low down and well past Mach 2
  high up. LT (Shift) is the boost: BOOST times the push.
- RB (or V), held, is the hover. Fast, it is a brake: the engine reverses
  to slow it at BRAKE_A and the louvres open as air brakes below 250 m/s.
  Below VTOL_ENTER m/s it hovers: the fans spin up and take the weight, the
  louvres open, and a hidden jet in each wing tip and one in the tail hold
  it level. In the hover RB climbs, D-pad down (or Q) comes down, the stick
  moves it about (forward and back on the engine, sideways by banking), and
  the D-pad turns it. With nothing held it holds its spot and its height.
  Throttle up and it flies off: past VTOL_EXIT m/s the wing has it and the
  fans stop. On the ground with nothing held for 2 s, the fans stop.
- The gear folds up by itself past 25 m above the ground and comes down
  below 18 m; D-pad up (G) does it by hand.

How it fights:
- Two coilguns (hit-scan, 4 km) that lock on to the target nearest the
  crosshair: Triangle (or the left mouse button).
- Four radar-guided missiles under the lower wings: Circle (or R).
- Flares and chaff: Cross (or Y). Stealth (a radar return cut by 85 %).
"""
import json
import math
import os
import sys

sys.path.insert(0, os.path.dirname(__file__))
from build_kit import Build, X0, IDENT, cross  # noqa: E402
from weapons_kit import Arsenal, missile_seek, part_mass  # noqa: E402

OUT = sys.argv[1] if len(sys.argv) > 1 and not sys.argv[1].startswith("--") else os.path.join(
    os.path.dirname(os.path.abspath(__file__)), "..", "saves", "XQ-92.json")
MAT = "cobalt_titanium"

# Colours: dark gunmetal with darker panels, black ducts, copper coils,
# cyan detonation glow.
GUN = "#2b2e34"
PANEL = "#222429"
EDGE = "#383c43"
DARK = "#1c1e22"
BLACK = "#121316"
COPPER = "#b8692e"
GOLD = "#c9a23a"
GLASS = "#1b2430"
TYRE = "#141414"
METAL = "#6a6e75"
CYAN = "#7fe8ff"

b = Build("XQ-92")
SIDES = (1, -1)
UP, DOWN, FWD, AFT = (0, 1, 0), (0, -1, 0), (0, 0, 1), (0, 0, -1)
C = 4.0                    # cells per metre
Z_OFF = 40.0               # the tail end, in cells along the grid


def snapm(v):
    """Metres to 2.5 mm (a hundredth of a cell), so the middles of boxes
    land on the file's 0.005-cell steps and pieces that meet in metres meet
    exactly in cells."""
    return round(v * 400.0) / 400.0


def mb(x0, x1, y0, y1, z0, z1):
    """A box in metres (x across from the centreline) to cells."""
    x0, x1, y0, y1, z0, z1 = (snapm(v) for v in (x0, x1, y0, y1, z0, z1))
    return (X0 + C * x0, X0 + C * x1, C * y0, C * y1, Z_OFF + C * z0, Z_OFF + C * z1)


def sb(s, d0, d1, y0, y1, z0, z1):
    """A box d0..d1 out from the centreline on side s (+1 left, -1 right)."""
    a, c = s * d0, s * d1
    return mb(min(a, c), max(a, c), y0, y1, z0, z1)


def part(ptype, box, axes, color, **kw):
    kw.setdefault("material", MAT)
    return b.add(ptype, box, axes, color, **kw)


def blk(box, color, ptype="block", **kw):
    return part(ptype, box, IDENT, color, **kw)


def along(ptype, box, direction, color, **kw):
    kw.setdefault("material", MAT)
    return b.along(ptype, box, direction, color, **kw)


def wedge(box, full_a, full_b, color, **kw):
    kw.setdefault("material", MAT)
    return b.wedge(box, full_a, full_b, color, **kw)


def corner(box, a, b_, c, color, **kw):
    kw.setdefault("material", MAT)
    return b.corner(box, a, b_, c, color, **kw)


def tri_panel(box, u, v, color, ptype="aero_panel_triangle_skin", **kw):
    kw.setdefault("material", MAT)
    return b.tri_panel(box, u, v, color, ptype=ptype, **kw)


def panel(box, color, ptype="aero_panel_skin", **kw):
    return part(ptype, box, IDENT, color, **kw)


def holes_cut(rect, holes):
    """Splits rectangle (a0, a1, b0, b1) into pieces that leave out the holes."""
    pieces = [rect]
    for h in holes:
        out = []
        for (a0, a1, b0, b1) in pieces:
            if h[1] <= a0 or h[0] >= a1 or h[3] <= b0 or h[2] >= b1:
                out.append((a0, a1, b0, b1))
                continue
            if h[0] > a0:
                out.append((a0, h[0], b0, b1))
            if h[1] < a1:
                out.append((h[1], a1, b0, b1))
            m0, m1 = max(a0, h[0]), min(a1, h[1])
            if h[2] > b0:
                out.append((m0, m1, b0, h[2]))
            if h[3] < b1:
                out.append((m0, m1, h[3], b1))
        pieces = out
    return [p for p in pieces if p[1] - p[0] > 1e-6 and p[3] - p[2] > 1e-6]


UPRIGHT = ([0, 1, 0], [1, 0, 0], [0, 0, -1])        # an aero panel standing on edge (a fin)
LOOK_FWD = ([-1, 0, 0], [0, 1, 0], [0, 0, -1])      # own -Z forward: seats, sensors, guns, thrusters
SPAN_AXES = {s: ([0, 0, 1], [s, 0, 0], [0, s, 0]) for s in SIDES}   # servos turning about a spanwise axis
X_AXIS = ([0, 0, 1], [1, 0, 0], [0, 1, 0])          # servos turning about +X (output on the +X face)

# ---------------------------------------------------------------------------
# The body. YC is the chine line, TOP the flat top, BELLY the flat bottom.
YC = 1.35
TOP, BELLY = 2.00, 0.90
HU, HD = TOP - YC, YC - BELLY
W_IN = 0.95                # the flat top's and bottom's half width
W_CH = 1.55                # the chines' half width
Z_TAIL = 0.25              # the body's back face (the engine duct behind it)
Z_MID = 7.40               # where the six-sided middle meets the diamond forward body
Z_NOSE0 = 10.0             # the pyramid nose's base
Z_TIP = 13.0

# The lift fans. Their well is at the centre of mass (FAN_Z, from a weigh-in
# of an earlier pass).
FAN_Z = 5.10
FAN_R = 0.85
FAN_BLADES = 6
FAN_RPM = 2400.0           # the lower fan; the upper turns as fast the other way
FW = FAN_R + 0.06          # the well's half width
FAN_GAP = 0.0025           # the fans are thin: light, so poor gyroscopes
Y_BEAM = BELLY + 0.08      # the beam across the bottom of the well, its top
Y_PA = Y_BEAM + 0.22       # the lower fan
Y_PB = Y_PA + FAN_GAP + 0.22   # the upper fan
GW_ROOF = 1.25             # the main gear wells' roof

# The main gear: a leg on a servo turning about a fore-and-aft axis just
# inside each side of the flat belly; it folds inward, the wheel lying flat
# in a well under the body. The left one is ahead of the right one.
G_DX = 0.87
G_Y = 1.12
G_ZS = {1: FAN_Z - FW - 0.38, -1: FAN_Z - FW - 1.00}    # each servo's front face
G_WHEEL_D, G_WHEEL_W = 0.44, 0.18
LEG_W = 0.08


def main_well(s):
    """The well a main leg folds into: x, z ranges (in metres, signed x)."""
    gz = G_ZS[s]
    xs = sorted((s * -0.28, s * W_IN))
    return (xs[0], xs[1], gz - 0.30, gz + 0.32)


# The nose gear: a leg on a servo turning about +X in a slot under the
# forward body, folding back.
NG_Z = 9.40
NG_Y = 1.10
NG_WHEEL_D, NG_WHEEL_W = 0.36, 0.10
NG_HALF = 0.16             # the slot's half width
NG_ROOF = 1.30
NG_WELL = (NG_Z - 1.16, NG_Z + 0.10)

# The centre body: a solid core between the flat top and bottom, in two
# layers (the gear wells only go through the lower one); sloping sides out
# to the chines.
fan_hole = (-FW, FW, FAN_Z - FW, FAN_Z + FW)
gear_holes = [main_well(s) for s in SIDES]
for (x0, x1, z0, z1) in holes_cut((-W_IN, W_IN, Z_TAIL, Z_MID), [fan_hole] + gear_holes):
    blk(mb(x0, x1, BELLY, GW_ROOF, z0, z1), PANEL)
for (x0, x1, z0, z1) in holes_cut((-W_IN, W_IN, Z_TAIL, Z_MID), [fan_hole]):
    blk(mb(x0, x1, GW_ROOF, TOP, z0, z1), GUN)
for s in SIDES:
    out = (-s, 0, 0)
    wedge(sb(s, W_IN, W_CH, YC, TOP, Z_TAIL, Z_MID), out, DOWN, GUN)
    wedge(sb(s, W_IN, W_CH, BELLY, YC, Z_TAIL, Z_MID), out, UP, PANEL)

# The forward body: a diamond from the chines to the ridge and the keel,
# with the nose gear's slot through its underside.
for s in SIDES:
    out = (-s, 0, 0)
    wedge(sb(s, 0.0, W_CH, YC, TOP, Z_MID, Z_NOSE0), out, DOWN, GUN)
    y_slot = BELLY + HD * NG_HALF / W_CH
    for (z0, z1) in [(Z_MID, NG_WELL[0]), (NG_WELL[1], Z_NOSE0)]:
        wedge(sb(s, 0.0, W_CH, BELLY, YC, z0, z1), out, UP, PANEL)
    wedge(sb(s, NG_HALF, W_CH, y_slot, YC, NG_WELL[0], NG_WELL[1]), out, UP, PANEL)
blk(mb(-NG_HALF, NG_HALF, NG_ROOF, YC, NG_WELL[0], NG_WELL[1]), DARK)

# The nose: four corner wedges meeting at the tip on the chine line.
for s in SIDES:
    for v in (1, -1):
        y0, y1 = (YC, TOP) if v > 0 else (BELLY, YC)
        corner(sb(s, 0.0, W_CH, y0, y1, Z_NOSE0, Z_TIP), (-s, 0, 0), (0, -v, 0), AFT, GUN if v > 0 else PANEL)
# An electro-optical blister on the ridge just behind the nose: the drone's
# eye (the camera sits just ahead of it).
EYE_Z = 10.35
ridge = TOP - HU * (EYE_Z - Z_NOSE0) / (Z_TIP - Z_NOSE0)
part("rounded_wedge", mb(-0.10, 0.10, ridge - 0.10, ridge + 0.12, EYE_Z - 0.30, EYE_Z + 0.10),
     ([1, 0, 0], [0, 1, 0], [0, 0, 1]), GLASS)

# ---------------------------------------------------------------------------
# The lift fans and louvres.
blk(mb(-FW, FW, BELLY, Y_BEAM, FAN_Z - 0.08, FAN_Z + 0.08), DARK)       # the beam
m_ = 0.11
FAN_MOTOR_A = along("motor", mb(-m_, m_, Y_BEAM, Y_PA, FAN_Z - m_, FAN_Z + m_), UP, BLACK,
                    settings={"max_torque": 1000000.0, "max_speed": FAN_RPM, "acceleration": 4000.0,
                              "when_idle": "Hold still", "speed_input": "Target speed"})
FAN_A = along("propeller", mb(-FAN_R, FAN_R, Y_PA, Y_PA + FAN_GAP, FAN_Z - FAN_R, FAN_Z + FAN_R), UP, BLACK,
              settings={"blades": float(FAN_BLADES), "pitch": 0.0})
m_ = 0.10
FAN_MOTOR_B = along("motor", mb(-m_, m_, Y_PA + FAN_GAP, Y_PB, FAN_Z - m_, FAN_Z + m_), UP, BLACK,
                    settings={"max_torque": 1000000.0, "max_speed": 2.0 * FAN_RPM, "acceleration": 8000.0,
                              "when_idle": "Hold still", "speed_input": "Target speed"})
FAN_B = along("propeller", mb(-FAN_R, FAN_R, Y_PB, Y_PB + FAN_GAP, FAN_Z - FAN_R, FAN_Z + FAN_R), UP, BLACK,
              settings={"blades": float(FAN_BLADES), "pitch": 0.0})
along("cone", mb(-0.12, 0.12, Y_PB + FAN_GAP, Y_PB + 0.14, FAN_Z - 0.12, FAN_Z + 0.12), UP, METAL)
# Glow in the well when the fans run.
WELL_LIGHTS = []
for s in SIDES:
    WELL_LIGHTS.append(part("light_panel", sb(s, FW - 0.01, FW, Y_PB + 0.05, Y_PB + 0.15, FAN_Z - 0.6, FAN_Z + 0.6),
                            ([0, 0, 1], [-s, 0, 0], [0, -s, 0]),
                            BLACK, settings={"color": CYAN, "brightness": 2.0}))
# The louvres: four slats across the top of the well, each on a servo on
# the well's right wall turning about +X.
LOUVRES = []
N_LOUVRE = 4
L_Y = 1.94
L_T = 0.05
L_SV = 0.10
pitch_l = 2.0 * FW / N_LOUVRE
for i in range(N_LOUVRE):
    z0 = FAN_Z - FW + i * pitch_l + 0.005
    z1 = z0 + pitch_l - 0.01
    zc = (z0 + z1) / 2.0
    servo = part("servo", mb(-FW, -FW + L_SV, L_Y - L_SV / 2, L_Y + L_SV / 2, zc - L_SV / 2, zc + L_SV / 2), X_AXIS,
                 DARK, settings={"default_angle": 0.0, "positive_angle": 80.0, "negative_angle": 0.0,
                                 "speed": 400.0, "easing": 4000.0, "max_torque": 300000.0,
                                 "when_idle": "Return to default angle"})
    blk(mb(-FW + L_SV, FW - 0.02, L_Y - L_T / 2, L_Y + L_T / 2, z0, z1), EDGE)
    LOUVRES.append(servo)

# ---------------------------------------------------------------------------
# The box wing. The lower wing: from inside the chines out to the tip plates,
# its middle section an elevon. The upper wing: from the fins' tops out and
# down to the tip plates in seven steps, the inboard two elevators.
TIP_X = 5.00
LW_ROOT = W_CH
LW_LE = (8.50, 5.70)       # the lower wing's leading edge at the chine and at the tip
LW_TE = (5.30, 4.50)
LW_Y = YC
LW_T = 0.14
UW_ROOT = 0.85
UW_LE = (1.60, 5.70)
UW_TE = (0.30, 4.50)
UW_Y = 2.85                # the upper wing's middle
UW_T = 0.14
CS = 0.38                  # control surface chord
SL = 0.02                  # the gap between the wing and a surface
SV = 0.12                  # the surfaces' servos (a cube)
PT = 0.05                  # the surfaces' thickness
SURFACES = {}              # (wing, side, section) -> servo


def lerp_edge(edge, root, x):
    a, c = edge
    t = (max(x, root) - root) / (TIP_X - root)
    return a + (c - a) * t


def trapezoid(s, a, c, y0, y1, front_a, front_c, back_a, back_c, color):
    """Fills a wing section from dx a to c between a straight front edge and
    a straight back edge (z at a and at c): a panel between them and a
    triangle each side where they slope."""
    f_lo, b_hi = min(front_a, front_c), max(back_a, back_c)
    if f_lo - b_hi > 1e-6:
        panel(sb(s, a, c, y0, y1, b_hi, f_lo), color)
    if abs(front_a - front_c) > 1e-6:
        if front_a > front_c:
            tri_panel(sb(s, a, c, y0, y1, front_c, front_a), (s, 0, 0), FWD, color)
        else:
            tri_panel(sb(s, a, c, y0, y1, front_a, front_c), (-s, 0, 0), FWD, color)
    if abs(back_a - back_c) > 1e-6:
        if back_a > back_c:
            tri_panel(sb(s, a, c, y0, y1, back_c, back_a), (-s, 0, 0), AFT, color)
        else:
            tri_panel(sb(s, a, c, y0, y1, back_a, back_c), (s, 0, 0), AFT, color)


def section(wing, s, k, a, c, ym, t, le, te, root, surface, color):
    """One wing section from dx a to c, centred at height ym, t thick. With a
    surface: the fixed part ends at a hinge line across the section; a servo
    at the inboard end of the surface, turning about a spanwise axis just
    behind the hinge line, its housing welded to the wing ahead of it; the
    surface on its outer face back to the trailing edge, 2 cm clear of the
    wing."""
    le_a, le_c = snapm(lerp_edge(le, root, a)), snapm(lerp_edge(le, root, c))
    te_a, te_c = snapm(lerp_edge(te, root, a)), snapm(lerp_edge(te, root, c))
    y0, y1 = ym - t / 2, ym + t / 2
    if not surface:
        trapezoid(s, a, c, y0, y1, le_a, le_c, te_a, te_c, color)
        return None
    hinge = snapm(max(te_a, te_c) + CS + SV)
    trapezoid(s, a, c, y0, y1, le_a, le_c, hinge, hinge, color)
    a_, c_ = snapm(a + 0.0125), snapm(c - 0.0125)
    servo = part("servo", sb(s, a_, a_ + SV, ym - SV / 2, ym + SV / 2, hinge - SV, hinge), SPAN_AXES[s],
                 DARK, settings={"default_angle": 0.0, "positive_angle": 45.0, "negative_angle": -45.0,
                                 "speed": 220.0, "easing": 2000.0, "max_torque": 300000.0,
                                 "when_idle": "Return to default angle"})
    te_in, te_out = snapm(lerp_edge(te, root, a_ + SV)), snapm(lerp_edge(te, root, c_))
    trapezoid(s, a_ + SV, c_, ym - PT / 2, ym + PT / 2, hinge - SL, hinge - SL, te_in, te_out, EDGE)
    SURFACES[(wing, s, k)] = servo
    return servo


# (On the forward-swept upper wing a hinge line straight across has to stay
# behind the leading edge at the inboard end and ahead of the trailing edge
# at the outboard end, so its elevators are two short sections.)
LW_SECTIONS = [(1.20, 2.60, False), (2.60, 3.90, True), (3.90, TIP_X, False)]
UW_SECTIONS = [(UW_ROOT, 1.30, False), (1.30, 1.90, True), (1.90, 2.50, True), (2.50, TIP_X, False)]
for s in SIDES:
    for k, (a, c, surf) in enumerate(LW_SECTIONS):
        section("lower", s, k, a, c, LW_Y, LW_T, LW_LE, LW_TE, LW_ROOT, surf, GUN)
    for k, (a, c, surf) in enumerate(UW_SECTIONS):
        section("upper", s, k, a, c, UW_Y, UW_T, UW_LE, UW_TE, UW_ROOT, surf, GUN)
UW_TIP_Y = UW_Y

# The fins: upright on the body's top under the upper wing's roots, swept.
FIN_X = UW_ROOT
FIN_T = 0.08
FIN_TOP = UW_Y
for s in SIDES:
    part("aero_panel_skin", sb(s, FIN_X - FIN_T / 2, FIN_X + FIN_T / 2, TOP - 0.05, FIN_TOP, UW_TE[0], UW_LE[0]),
         UPRIGHT, GUN)
    tri_panel(sb(s, FIN_X - FIN_T / 2, FIN_X + FIN_T / 2, TOP - 0.05, FIN_TOP, UW_LE[0], 2.90), UP, FWD, GUN)

# The tip plates, joining the two wings; navigation lights on their outsides.
TIP_T = 0.08
TIPS = {}
for s in SIDES:
    part("aero_panel_skin", sb(s, TIP_X - TIP_T, TIP_X + 0.0, LW_Y - LW_T / 2, UW_TIP_Y + UW_T / 2,
                               LW_TE[1], LW_LE[1]), UPRIGHT, GUN)
    color = "#ff2222" if s > 0 else "#22ff44"
    TIPS[s] = part("light_panel", sb(s, TIP_X, TIP_X + 0.02, LW_Y + 0.15, LW_Y + 0.27, LW_LE[1] - 0.45,
                                     LW_LE[1] - 0.25), ([0, 0, 1], [s, 0, 0], [0, s, 0]), color,
                   settings={"color": color, "brightness": 2.0})

# ---------------------------------------------------------------------------
# The engine duct at the tail: a frame round a dark recess, a ring of cyan
# lights on its back wall (the detonation ring), the thruster in the middle.
# Its height is the thrust line's (through the centre of mass).
Y_T = 1.53
DX, DY0, DY1 = 0.80, Y_T - 0.34, Y_T + 0.34
DT = 0.08
blk(mb(-DX, DX, DY1, DY1 + DT, 0.0, Z_TAIL), DARK)
blk(mb(-DX, DX, DY0 - DT, DY0, 0.0, Z_TAIL), DARK)
for s in SIDES:
    blk(sb(s, DX, DX + DT, DY0 - DT, DY1 + DT, 0.0, Z_TAIL), DARK)
blk(mb(-DX, DX, DY0, DY1, Z_TAIL - 0.005, Z_TAIL), BLACK)
RING = []
FACING_BACK = ([1, 0, 0], [0, 0, -1], [0, 1, 0])
for (x0, x1, y0, y1) in [(-0.72, -0.34, DY0 + 0.06, DY1 - 0.06), (0.34, 0.72, DY0 + 0.06, DY1 - 0.06),
                         (-0.34, 0.34, DY1 - 0.12, DY1 - 0.06), (-0.34, 0.34, DY0 + 0.06, DY0 + 0.12)]:
    RING.append(part("light_panel", mb(x0, x1, y0, y1, Z_TAIL - 0.02, Z_TAIL - 0.005), FACING_BACK, BLACK,
                     settings={"color": CYAN, "brightness": 3.0}))
THRUSTER = part("thruster", mb(-0.25, 0.25, Y_T - 0.25, Y_T + 0.25, 0.02, Z_TAIL), LOOK_FWD, BLACK,
                settings={"thrust": 1000.0, "ideal": True})

# Hidden jets: pitch and yaw in the tail, roll in the lower wings' tips.
JET = 0.04
PITCH_JET = part("thruster", mb(-JET, JET, Y_T + 0.40, Y_T + 0.40 + 2 * JET, 0.60, 0.60 + 2 * JET),
                 ([-1, 0, 0], [0, 0, 1], [0, 1, 0]), GUN, settings={"thrust": 1000.0, "ideal": True})
YAW_JET = part("thruster", mb(-JET, JET, Y_T + 0.25, Y_T + 0.25 + 2 * JET, 0.40, 0.40 + 2 * JET),
               ([0, 0, 1], [0, 1, 0], [-1, 0, 0]), GUN, settings={"thrust": 1000.0, "ideal": True})
UPWARD = ([1, 0, 0], [0, 0, 1], [0, -1, 0])
ROLL_JETS = {}
for s in SIDES:
    zm = (lerp_edge(LW_LE, LW_ROOT, 4.6) + lerp_edge(LW_TE, LW_ROOT, 4.6)) / 2.0
    ROLL_JETS[s] = part("thruster", sb(s, 4.6 - JET, 4.6 + JET, LW_Y - JET / 2, LW_Y + JET / 2, zm - JET, zm + JET),
                        UPWARD, GUN, settings={"thrust": 1000.0, "ideal": True})

# ---------------------------------------------------------------------------
# Landing gear.
MAIN_SERVOS = {}
for s in SIDES:
    gz = G_ZS[s]
    MAIN_SERVOS[s] = part("servo", sb(s, G_DX - 0.08, W_IN, G_Y - 0.08, G_Y + 0.08, gz - 0.16, gz),
                          ([1, 0, 0], [0, 0, 1], [0, -1, 0]), DARK,
                          settings={"default_angle": 0.0, "positive_angle": -90.0 * s, "negative_angle": 0.0,
                                    "speed": 90.0, "easing": 300.0, "max_torque": 300000.0,
                                    "when_idle": "Return to default angle"})
    axle = G_WHEEL_D / 2
    part("aero_panel_dragless", sb(s, G_DX - LEG_W / 2, G_DX + LEG_W / 2, axle - 0.04, G_Y + 0.08, gz, gz + LEG_W),
         UPRIGHT, METAL)
    w0 = G_DX + LEG_W / 2
    wz = gz + LEG_W / 2
    part("wheel", sb(s, w0, w0 + G_WHEEL_W, 0.0, G_WHEEL_D, wz - axle, wz + axle), IDENT, TYRE,
         material="rubber", settings={"free_spinning": True, "friction": 20.0})
NOSE_SERVO = part("servo", mb(-NG_HALF, -0.04, NG_Y - 0.06, NG_Y + 0.06, NG_Z - 0.06, NG_Z + 0.06), X_AXIS, DARK,
                  settings={"default_angle": 0.0, "positive_angle": 90.0, "negative_angle": 0.0,
                            "speed": 90.0, "easing": 300.0, "max_torque": 300000.0,
                            "when_idle": "Return to default angle"})
n_axle = NG_WHEEL_D / 2
part("aero_panel_dragless", mb(-0.04, 0.04, n_axle - 0.04, NG_Y + 0.06, NG_Z - 0.04, NG_Z + 0.04), UPRIGHT, METAL,
     material="steel")
part("wheel", mb(0.04, 0.04 + NG_WHEEL_W, 0.0, NG_WHEEL_D, NG_Z - n_axle, NG_Z + n_axle), IDENT, TYRE,
     material="rubber", settings={"free_spinning": True, "friction": 2.0})

# ---------------------------------------------------------------------------
# Weapons. The coilguns: a pod under each side of the forward body, a barrel
# with twelve copper coils, the hit-scan gun at its muzzle.
GUN_SET = {"fire_rate": 8.0, "range": 4000.0, "unlimited_ammo": True, "cone": 16.0, "trigger": "Fire input only",
           "aims": "A target near your aim (locks on)", "round_blast": 3.0}
GUNS = []
CG_X = 0.55
for s in SIDES:
    blk(sb(s, CG_X - 0.10, CG_X + 0.10, 0.96, 1.09, 7.55, 10.55), DARK)
    along("cylinder", sb(s, CG_X - 0.05, CG_X + 0.05, 0.86, 0.96, 7.50, 10.90), FWD, BLACK)
    for i in range(12):
        z0 = 7.70 + i * 0.25
        along("pipe", sb(s, CG_X - 0.07, CG_X + 0.07, 0.84, 0.98, z0, z0 + 0.10), FWD, COPPER)
    GUNS.append(part("hitscan_gun", sb(s, CG_X - 0.04, CG_X + 0.04, 0.87, 0.95, 10.60, 11.00), LOOK_FWD, BLACK,
                     settings=dict(GUN_SET)))


# Logic parts: weightless and hidden once spawned, in rows on the floor in a
# corner of the grid, clear of the drone.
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


def pad(control, scale=1.0, mode="Hold", curve=1.0, deadzone=0.12, second=None):
    s_ = {"control": control, "mode": mode, "curve": curve, "deadzone": deadzone, "scale": scale,
          "output": "Number from two controls" if second else "One control"}
    if second:
        s_["second_control"] = second
    return logic("gamepad_input", s_)


def key(k, mode="Hold", second=None):
    s_ = {"key": k, "mode": mode, "output": "Number from two keys" if second else "Boolean",
          "second_key": second or ""}
    return logic("input_block", s_)


def gate(op, a=None, b_=None, c=None, value=0.0):
    links = {}
    if a is not None:
        links["a"] = a
    if b_ is not None:
        links["b"] = b_
    if c is not None:
        links["c"] = c
    return logic("number_gate", {"operation": op, "value": value}, links)


def bgate(op, a=None, b_=None, seconds=1.0):
    links = {}
    if a is not None:
        links["a"] = a
    if b_ is not None:
        links["b"] = b_
    return logic("boolean_gate", {"operation": op, "seconds": seconds}, links)


arms = Arsenal(b, logic, gate, bgate, pad, key, material=MAT, white="#8e939b", red="#c4161c", dark=DARK,
               metal=METAL)
M_LEN, M_D = 2.375, 0.20     # 9.5 cells: the missile's sections land on whole half cells
SEEK = missile_seek(range_m=16000.0, cone=30.0, all_round=3000.0, turn_g=60.0, delay=0.5, fuse=30.0)
RAIL = LW_Y - LW_T / 2
for s in SIDES:
    for d in (1.95, 2.45):
        r_ = M_D / 2
        yc = RAIL - 0.15 - r_
        arms.missile(X0 + C * s * d, C * yc, Z_OFF + C * 5.20, C * RAIL, length=C * M_LEN, d=C * M_D,
                     seek=dict(SEEK), blast=60.0, reload=0.8, safe=2.0, push=6.0, burn=25.0)
RADAR = arms.radar(mb(-0.25, 0.25, YC + 0.05, YC + 0.30, 8.0, 8.5), 16000.0, color=DARK)
# share: enemy radars see it at this share of their range (lower is
# stealthier). 0.85 until Build 95, read as the cut: only 15% (bug 5).
arms.stealth(mb(-0.20, 0.20, YC + 0.05, YC + 0.25, 7.5, 7.9), 0.15)
arms.dispenser(mb(-0.55, -0.30, BELLY, BELLY + 0.25, 1.0, 1.25), "Flares", salvo=4.0, load=60.0)
arms.dispenser(mb(0.30, 0.55, BELLY, BELLY + 0.25, 1.0, 1.25), "Chaff", salvo=4.0, load=60.0)

# ---------------------------------------------------------------------------
# The seat (hidden in the body behind the fans), the eye at the nose
# blister, and the sensors.
SEAT = part("seat", mb(-0.30, 0.30, BELLY + 0.02, BELLY + 0.40, 1.40, 2.00), LOOK_FWD, DARK,
            settings={"g_proof": True})
# The camera sits just ahead of the blister, not in it: the blister's curved
# face would show from inside as a dark streak across the view.
CAMERA = b.add("camera", mb(-0.0625, 0.0625, ridge + 0.02, ridge + 0.145, EYE_Z + 0.115, EYE_Z + 0.24), LOOK_FWD,
               DARK, material="plastic", settings={"fov": 85.0})
b.link(CAMERA, "seat", SEAT, "occupied")
ATT = part("attitude_sensor", mb(-0.125, 0.125, Y_T - 0.10, Y_T + 0.15, 2.30, 2.55), LOOK_FWD, DARK)
SPEED = part("speed_sensor", mb(-0.125, 0.125, Y_T - 0.10, Y_T + 0.15, 2.60, 2.85), LOOK_FWD, DARK)
ACCEL = part("impact_detector", mb(-0.125, 0.125, Y_T - 0.10, Y_T + 0.15, 2.90, 3.15), IDENT, DARK,
             settings={"threshold": 100000.0, "pulse": 0.1})
ALT = part("altitude_sensor", mb(-0.125, 0.125, Y_T - 0.10, Y_T + 0.15, 2.00, 2.25), IDENT, DARK)
DIST = part("distance_sensor", mb(-0.125, 0.125, BELLY, BELLY + 0.125, 2.55, 2.80),
            ([1, 0, 0], [0, 0, -1], [0, 1, 0]), DARK, settings={"range": 3000.0})


# ---------------------------------------------------------------------------
# A weigh-in (overlaps counted twice): the weight, its centre, and the
# middle of the lifting area.
def weigh(parts):
    mass = mx = my = mz = 0.0
    area = az = 0.0
    for p_ in parts:
        m = part_mass(p_)
        if p_["type"] in ("propeller",):
            m *= 0.3
        mass += m
        mx += m * p_["pos"][0]
        my += m * p_["pos"][1]
        mz += m * p_["pos"][2]
        if p_["type"].startswith("aero_panel") and abs(p_["y_axis"][1]) > 0.5:
            sx, sy, sz = p_["size"]
            a = sx * sz / 16.0 * (0.5 if "triangle" in p_["type"] else 1.0)
            area += a
            az += a * p_["pos"][2]
    return mass, ((mx / mass - X0) / C, my / mass / C, (mz / mass - Z_OFF) / C), ((az / area - Z_OFF) / C), area


AIR_MASS, AIR_CG, LIFT_Z, AREA = weigh(b.parts)
MISSILE_MASS, MISSILE_PUSH = arms.set_motors(g=30.0)
WEIGHT = AIR_MASS * 9.81

if "--shape" in sys.argv:
    b.write(OUT)
    print("shape: parts %d | ~%.2f t, centre of mass (%.2f, %.2f, %.2f) m, lift middle z %.2f m, area %.1f m2" % (
        len(b.parts), AIR_MASS / 1000.0, AIR_CG[0], AIR_CG[1], AIR_CG[2], LIFT_Z, AREA))
    sys.exit(0)

# ===========================================================================
# The flight logic.
GROUND_READ = BELLY        # the belly's height finder on the ground, m
K_FAN = 2.0 * math.pi * FAN_R ** 2 * 0.04 * FAN_BLADES   # both discs' area x the blades' factor
PITCH_MAX = 80.0           # degrees of fan blade pitch at most

# The engine.
CDA = 3.3                  # m^2: the outline the air pushes on (measured in the game)
DRAG_K = 0.5 * 1.225 * CDA
T_MAX = 400000.0           # N
BOOST = 1.3                # LT (Shift) multiplies the push by this
A_MAX = 30.0               # m/s^2: no harder than this along the path
BRAKE_A = 60.0             # m/s^2: the hover brake's deceleration
T_RATING = T_MAX * BOOST

# The hover.
VTOL_ENTER = 100.0         # m/s forward or less: RB starts a hover
VTOL_EXIT = 140.0          # m/s forward: hovering gives way to flying
VTOL_CLIMB = 10.0          # m/s up while RB is held
VTOL_SINK = 12.0           # m/s down while D-pad down is held (slowing to a touch near the ground)
VTOL_TILT = 12.0           # degrees of bank the stick asks for
VTOL_DRIFT = 2.5           # degrees of bank per m/s of sideways drift it leans against
VTOL_DRIFT_MAX = 10.0
HOVER_FWD = 25.0           # m/s forward (and back) the stick asks for
HOLD_A = 12.0              # m/s^2: the most the engine pushes to hold the spot
HOVER_NOSE = 8.0           # degrees nose up it eases to from 20 to 80 m/s, for the wing's lift
LIFT_RATING = 1.5          # the fans' most lift, in the weight
# The hidden jets (N each) and the hover's gains: per degree off, per degree/s.
PITCH_RATING = 60000.0
ROLL_RATING = 25000.0
YAW_RATING = 80000.0
HP = (3200.0, 1500.0)      # pitch
HR = (650.0, 300.0)        # roll, each jet
HY = 1500.0                # yaw, per degree/s off

# Flight computer limits.
PITCH_G = 9.0
G_PULL = 9.5
PITCH_RATE = 90.0
ROLL_RATE = 240.0
YAW_RATE = 20.0
YAW_G = 3.0
AOA_LIMIT = 24.0
PITCH_FF = 150.0
ROLL_FF = 40.0
SCHED_K = 12000.0           # the flight computer's gains: full up to this v^2 (sea-level air), then down as 1/q
ROLL_MIX = 0.5             # the share of the roll command the upper wing's surfaces take
ELEVATOR = 25.0
ELEVON = 25.0
GEAR_UP_AT = 25.0
GEAR_DOWN_AT = 18.0


def V(i):
    return (i, "value")


def P(i):
    return (i, "pressed")


def R(i):
    return (i, "result")


def T(i):
    return (i, "is_true")


def O(i):
    return (i, "output")


def sym_clamp(src, limit):
    hi = gate("Min", R(src), value=limit)
    return gate("Max", R(hi), value=-limit)


def lag(src, rate, low=0.0, high=1.0):
    """Follows a signal smoothly: a PID integrating the gap to its own output."""
    p_ = logic("pid_controller", {"kp": 0.0, "ki": rate, "kd": 0.0, "output_min": low, "output_max": high},
               {"setpoint": src})
    b.link(p_, "measurement", p_, "output")
    return p_


def num(bool_src):
    return gate("Multiply", bool_src, value=1.0)


# ---------------------------------------------------------------------------
# Controls. Each reads the controller and its keyboard twin together.
pitch_in = gate("Add", V(pad("Left stick Y (up +)", curve=1.6, deadzone=0.1)), V(key("W", second="S")))
roll_in = gate("Add", V(pad("Left stick X (right +)", curve=1.6, deadzone=0.1)), V(key("D", second="A")))
yaw_in = gate("Add", V(pad("D-pad right", second="D-pad left")), V(key("X", second="Z")))
cruise = gate("Multiply", V(key("M", mode="Toggle")), value=0.55)
throttle = gate("Max", V(pad("RT / R2 trigger", deadzone=0.05)), R(cruise))
throttle = gate("Max", R(throttle), V(key("K")))
boost = gate("Max", V(pad("LT / L2 trigger", deadzone=0.05)), V(key("Shift")))
boost_on = gate("Compare", R(boost), value=0.05)
rb_held = bgate("OR", P(pad("RB / R1")), P(key("V")))
down_held = bgate("OR", P(pad("D-pad down")), P(key("Q")))
one = gate("Constant", value=1.0)

# Speed, height and the airflow.
fwd = (SPEED, "forward")
v_fwd = gate("Max", fwd, value=0.0)
v_floor = gate("Max", (SPEED, "speed"), value=40.0)
v2 = gate("Multiply", (SPEED, "speed"), (SPEED, "speed"))
fwd_floor = gate("Max", fwd, value=20.0)
aoa = gate("Multiply", R(gate("Divide", (SPEED, "upward"), R(fwd_floor))), value=-57.2958)
# The air's thickness, from the height: exp(-h / 8500 m) as (1 - h/272000)^32.
sig = gate("Add", R(gate("Multiply", (ALT, "altitude"), value=-1.0 / (32.0 * 8500.0))), value=1.0)
sig = gate("Max", R(sig), value=0.0)
for _ in range(5):
    sig = gate("Multiply", R(sig), R(sig))
sig_floor = gate("Max", R(sig), value=0.05)
q_est = gate("Multiply", R(v2), R(sig))                          # 1/2 rho v^2 over 1/2 rho0
q_floor = gate("Max", R(q_est), value=1.0)
drag_est = gate("Multiply", R(q_est), value=DRAG_K)

# Below about 25 m/s, and on the ground, the sticks move the surfaces
# straight; the flight computer has it all by 50 m/s and a few metres up.
v_fade = gate("Clamp", R(gate("Multiply", R(gate("Subtract", (SPEED, "speed"), value=25.0)), value=1.0 / 25.0)),
              value=1.0)
h_fade = gate("Clamp", R(gate("Multiply", R(gate("Subtract", (DIST, "distance"), value=GROUND_READ + 1.0)),
                              value=1.0 / 2.0)), value=1.0)
fade = gate("Min", R(v_fade), R(h_fade))
unfade = gate("Subtract", R(one), R(fade))

# ---------------------------------------------------------------------------
# The hover: RB (or V) starts it at or below VTOL_ENTER m/s forward. It ends
# by itself past VTOL_EXIT m/s, or once it has sat on the ground for 2 s with
# nothing held.
slow_enough = gate("Compare", R(gate("Constant", value=VTOL_ENTER)), fwd)
vtol_go = bgate("AND", (rb_held, "result"), T(slow_enough))
too_fast = gate("Compare", fwd, value=VTOL_EXIT)
on_ground = bgate("NOT", T(gate("Compare", (DIST, "distance"), value=GROUND_READ + 0.6)))
nothing_held = bgate("NOT", (bgate("OR", (rb_held, "result"), (down_held, "result")), "result"))
resting = bgate("AND", (on_ground, "result"), (nothing_held, "result"))
rest_s = lag(R(num((resting, "result"))), 1.5)
rested = gate("Compare", O(rest_s), value=0.95)
unrest = gate("Subtract", R(one), O(rest_s))       # 1 flying, fading to 0 as it settles on the ground
vtol = bgate("Latch")
b.link(vtol, "a", vtol_go, "result")
b.link(vtol, "b", bgate("OR", T(too_fast), T(rested)), "result")
vb = lag(R(num((vtol, "result"))), 1.5)                        # blends in and out
fwd_room = gate("Clamp", R(gate("Add", R(gate("Multiply", fwd, value=-1.0 / (VTOL_EXIT - VTOL_ENTER))),
                                value=VTOL_EXIT / (VTOL_EXIT - VTOL_ENTER))), value=1.0)
hover = gate("Multiply", O(vb), R(fwd_room))
not_hover = gate("Subtract", R(one), R(hover))
fans_on = vtol
# The brake: RB held, flying.
brake_on = bgate("AND", (rb_held, "result"), (bgate("NOT", (vtol, "result")), "result"))

# Vertical speed from the height, smoothed.
dhdt = logic("pid_controller", {"kp": 0.0, "ki": 0.0, "kd": -1.0, "output_min": -2000.0, "output_max": 2000.0},
             {"measurement": (ALT, "altitude")})
vz = lag(O(dhdt), 8.0, -2000.0, 2000.0)
# Climb while RB is held, sink while D-pad down is (slower near the ground),
# otherwise hold the height.
climb = gate("Multiply", O(lag(R(num((rb_held, "result"))), 2.5)), value=VTOL_CLIMB)
sink_room = gate("Subtract", (DIST, "distance"), value=GROUND_READ)
sink_room = gate("Add", R(gate("Multiply", R(sink_room), value=0.25)), value=0.6)
sink_room = gate("Min", R(sink_room), value=VTOL_SINK)
sink = gate("Multiply", (down_held, "result"), R(sink_room))
vz_ask = gate("Subtract", R(climb), R(sink))
# The height it holds follows it until it has stopped climbing or sinking.
still_going = gate("Compare", R(gate("Absolute value", O(vz))), value=1.0)
moving = bgate("OR", (rb_held, "result"), (down_held, "result"))
moving = bgate("OR", (moving, "result"), T(still_going))
moving_or_off = bgate("OR", (moving, "result"), (bgate("NOT", (vtol, "result")), "result"))
hold_h = logic("pid_controller", {"kp": 0.0, "ki": 6.0, "kd": 0.0, "output_min": -1000.0, "output_max": 20000.0})
b.link(hold_h, "setpoint", gate("Select", (moving_or_off, "result"), (ALT, "altitude"), O(hold_h)), "result")
b.link(hold_h, "measurement", hold_h, "output")
h_fix = sym_clamp(gate("Multiply", R(gate("Subtract", O(hold_h), (ALT, "altitude"))), value=0.8), 4.0)
h_fix = gate("Multiply", R(h_fix), (bgate("NOT", (moving, "result")), "result"))
vz_target = gate("Add", R(vz_ask), R(h_fix))
lift_pid = logic("pid_controller", {"kp": 0.3, "ki": 0.2, "kd": 0.0, "output_min": -0.8, "output_max": 0.45},
                 {"setpoint": R(vz_target), "measurement": O(vz)})
# The lift: the weight, over the cosine of the tilt, plus the correction.
pitch_r = gate("Multiply", (ATT, "pitch"), value=1.0 / 57.2958)
roll_r = gate("Multiply", (ATT, "roll"), value=1.0 / 57.2958)
tilt2 = gate("Add", R(gate("Multiply", R(pitch_r), R(pitch_r))), R(gate("Multiply", R(roll_r), R(roll_r))))
cos_t = gate("Max", R(gate("Add", R(gate("Multiply", R(tilt2), value=-0.5)), value=1.0)), value=0.6)
lift_g = gate("Divide", R(gate("Add", O(lift_pid), value=1.0)), R(cos_t))
lift_g = gate("Min", R(lift_g), value=LIFT_RATING)
lift_total = gate("Multiply", R(gate("Multiply", R(lift_g), R(hover))), value=WEIGHT)
lift_total = gate("Multiply", R(lift_total), R(unrest))

# The fans: both spin while hovering; their blade pitch gives the lift asked
# for. D: the push over (both discs' factor x the air's density); the blade
# speed x solves x (x - v) = D, v the air coming up through the fans (the
# drone's own upward speed): a guess from a tangent to the square root, then
# Newton's method.
b.link(FAN_MOTOR_A, "speed", num((fans_on, "result")), "result")
b.link(FAN_MOTOR_B, "speed", gate("Multiply", (fans_on, "result"), value=-1.0), "result")
v_ax = (SPEED, "upward")
D = gate("Divide", R(lift_total), R(gate("Multiply", R(sig_floor), value=K_FAN * 1.225)))
X_STATIC = math.sqrt(WEIGHT / (K_FAN * 1.225))
x = gate("Add", R(gate("Multiply", v_ax, value=0.5)),
         R(gate("Add", R(gate("Multiply", R(D), value=1.0 / (2.0 * X_STATIC))), value=X_STATIC / 2.0)))
for _ in range(4):
    num_ = gate("Add", R(gate("Multiply", R(x), R(x))), R(D))
    den = gate("Max", R(gate("Subtract", R(gate("Multiply", R(x), value=2.0)), v_ax)), value=1.0)
    x = gate("Divide", R(num_), R(den))
x = gate("Max", R(x), value=0.0)
# The blade pitch: atan(blade speed / (spin x 0.75 R)), in degrees, from the
# lower fan's measured turning speed. atan(u) = 45 deg + atan((u-1)/(u+1)),
# and atan(y) ~ y (pi/4 + 0.273 (1 - |y|)) for |y| <= 1.
rpm = gate("Max", (FAN_MOTOR_A, "shaft_speed"), value=60.0)
u = gate("Divide", R(x), R(gate("Multiply", R(rpm), value=2.0 * math.pi / 60.0 * 0.75 * FAN_R)))
y_ = gate("Divide", R(gate("Subtract", R(u), value=1.0)), R(gate("Add", R(u), value=1.0)))
y_t = gate("Add", R(gate("Multiply", R(gate("Subtract", R(one), R(gate("Absolute value", R(y_))))), value=0.273)),
           value=math.pi / 4.0)
fan_pitch = gate("Add", R(gate("Multiply", R(gate("Multiply", R(y_), R(y_t))), value=57.2958)), value=45.0)
fan_pitch = gate("Clamp", R(fan_pitch), value=PITCH_MAX)
fan_pitch = gate("Multiply", R(fan_pitch), (fans_on, "result"))
b.link(FAN_A, "pitch", fan_pitch, "result")
b.link(FAN_B, "pitch", gate("Multiply", R(fan_pitch), value=-1.0), "result")

# ---------------------------------------------------------------------------
# The engine. Flying, the throttle's share of the push it may give: no more
# than T_MAX (x BOOST), and no more than speeds it up at A_MAX against the
# drag. The brake: reversed, to slow it at BRAKE_A with the drag's help,
# fading out toward VTOL_ENTER m/s. Hovering, it holds the spot (or the speed
# the stick asks for) along the nose, the throttle adding to it.
boost_k = gate("Add", R(gate("Multiply", R(boost), value=BOOST - 1.0)), value=1.0)
cap = gate("Add", R(drag_est), value=AIR_MASS * A_MAX)
cap = gate("Min", R(cap), R(gate("Multiply", R(boost_k), value=T_MAX)))
fly_push = gate("Multiply", R(cap), R(throttle))
not_braking = bgate("NOT", (brake_on, "result"))
fly_push = gate("Multiply", R(fly_push), (not_braking, "result"))
rev = gate("Subtract", R(gate("Constant", value=AIR_MASS * BRAKE_A)), R(drag_est))
rev = gate("Clamp", R(rev), value=T_RATING)
brake_share = gate("Clamp", R(gate("Multiply", R(gate("Subtract", fwd, value=VTOL_ENTER)), value=1.0 / 15.0)),
                   value=1.0)
rev = gate("Multiply", R(gate("Multiply", R(rev), R(brake_share))), (brake_on, "result"))
v_t = gate("Multiply", R(pitch_in), value=HOVER_FWD)
hold_push = sym_clamp(gate("Multiply", R(gate("Subtract", R(v_t), fwd)), value=AIR_MASS * 1.0), AIR_MASS * HOLD_A)
hold_push = gate("Multiply", R(hold_push), R(hover))
push = gate("Subtract", R(gate("Add", R(fly_push), R(hold_push))), R(rev))
b.link(THRUSTER, "throttle", gate("Multiply", R(push), value=1.0 / T_RATING), "result")
b.link(THRUSTER, "on", gate("Compare", R(gate("Absolute value", R(push))), value=50.0), "is_true")

# ---------------------------------------------------------------------------
# The flight computer.
sched = gate("Min", R(gate("Divide", R(gate("Constant", value=SCHED_K)), R(q_floor))), value=1.0)
own_fly = gate("Multiply", R(fade), R(not_hover))
own_direct = gate("Multiply", R(unfade), R(not_hover))


def stability_axis(stick, rate_limit, measured, pid_settings, direct_gain, extra=None, ff=None, schedule=True):
    """Rate command, attitude hold for one axis; the stick moves the
    surface straight at low speed and on the ground, and not at all while
    hovering. ff: the surface (deg) a rate of 1 deg/s takes, steadily.
    Returns the surface's command in degrees."""
    cmd = gate("Multiply", R(stick), R(rate_limit))
    if extra is not None:
        cmd = gate("Add", R(cmd), R(extra))
    err_f = gate("Multiply", R(gate("Subtract", R(cmd), measured)), R(own_fly))
    pid = logic("pid_controller", pid_settings, {"setpoint": R(gate("Add", measured, R(err_f))),
                                                 "measurement": measured})
    flying = gate("Multiply", O(pid), R(sched)) if schedule else gate("Multiply", O(pid), R(own_fly))
    if ff is not None:
        flying = gate("Add", R(flying), R(gate("Multiply", R(gate("Multiply", R(cmd), R(ff))), R(own_fly))))
    direct = gate("Multiply", R(gate("Multiply", R(stick), value=direct_gain)), R(own_direct))
    return gate("Add", R(flying), R(direct)), pid


# Pitch: the rate the stick asks for, within the g limit, eased off past
# AOA_LIMIT and past G_PULL on the accelerometer; a level turn's own pitch
# rate added.
pitch_rate = gate("Min", R(gate("Divide", R(gate("Constant", value=PITCH_G * 9.81 * 57.2958)), R(v_floor))),
                  value=PITCH_RATE)
g_meas = gate("Clamp", R(gate("Multiply", R(gate("Subtract", (ACCEL, "acceleration"), value=G_PULL)),
                              value=1.0 / 3.0)), value=1.0)
pitch_rate = gate("Multiply", R(pitch_rate), R(gate("Subtract", R(one), R(g_meas))))
bank = gate("Multiply", (ATT, "roll"), value=1.0 / 57.2958)
bank_tan = gate("Multiply", R(bank), R(gate("Add", R(gate("Multiply", R(gate("Multiply", R(bank), R(bank))),
                                                          value=1.0 / 3.0)), value=1.0)))
turn_pitch = gate("Multiply", R(sym_clamp(bank_tan, 1.73)), (ATT, "yaw_rate"))
aoa_over = gate("Max", R(gate("Subtract", R(aoa), value=AOA_LIMIT)), value=0.0)
aoa_under = gate("Min", R(gate("Add", R(aoa), value=12.0)), value=0.0)
aoa_guard = gate("Multiply", R(gate("Multiply", R(gate("Add", R(aoa_over), R(aoa_under))), value=-6.0)), R(fade))
pitch_extra = gate("Add", R(turn_pitch), R(aoa_guard))
pitch_ff = gate("Multiply", R(gate("Divide", R(v_floor), R(q_floor))), value=PITCH_FF)
P_, P_PID = stability_axis(pitch_in, pitch_rate, (ATT, "pitch_rate"),
                           {"kp": 1.2, "ki": 2.5, "kd": 0.0, "output_min": -60.0, "output_max": 60.0},
                           ELEVATOR, extra=pitch_extra, ff=pitch_ff)
roll_rate = gate("Min", R(gate("Divide", R(gate("Constant", value=90000.0)), R(v_floor))), value=ROLL_RATE)
roll_ff = gate("Divide", R(gate("Constant", value=ROLL_FF)), R(v_floor))
R_, R_PID = stability_axis(roll_in, roll_rate, (ATT, "roll_rate"),
                           {"kp": 1.2, "ki": 0.8, "kd": 0.0, "output_min": -60.0, "output_max": 60.0}, ELEVON,
                           ff=roll_ff)
# Yaw: the D-pad asks for a turn, the sideslip for a turn into the airflow;
# a hidden jet in the tail does it (there is no rudder).
yaw_rate = gate("Min", R(gate("Divide", R(gate("Constant", value=YAW_G * 9.81 * 57.2958)), R(v_floor))),
                value=YAW_RATE)
slip = gate("Multiply", R(gate("Divide", (SPEED, "sideways"), R(fwd_floor))), value=57.2958)
slip_cmd = gate("Multiply", R(sym_clamp(slip, 12.0)), R(h_fade))
Y_, Y_PID = stability_axis(yaw_in, yaw_rate, (ATT, "yaw_rate"),
                           {"kp": 6.0, "ki": 2.0, "kd": 0.0, "output_min": -400.0, "output_max": 400.0}, 30.0,
                           extra=slip_cmd, schedule=False)

# Surfaces. A positive deflection lifts the trailing edge; the servos turn
# the left surface's trailing edge up for a positive angle, the right's down.
elev = sym_clamp(P_, ELEVATOR)
ail = sym_clamp(R_, ELEVON)
for s in SIDES:
    for (wing, side, k), sv in SURFACES.items():
        if side != s:
            continue
        if wing == "upper":
            d = gate("Add", R(elev), R(gate("Multiply", R(ail), value=(-1.0 if s > 0 else 1.0) * ROLL_MIX)))
            d = sym_clamp(d, ELEVATOR)
        else:
            # The left elevon drops (negative) for a roll right.
            d = gate("Multiply", R(ail), value=-1.0 if s > 0 else 1.0)
        b.link(sv, "angle", gate("Multiply", R(d), value=float(s)), "result")

# ---------------------------------------------------------------------------
# The hidden jets. Hovering they hold it level (nose up a little as it
# speeds up, so the wing takes some weight), leaning into the stick and
# against any sideways drift, and turn it with the D-pad; flying, the yaw
# jet does the flight computer's yaw.
hp_target = gate("Clamp", R(gate("Multiply", R(gate("Subtract", fwd, value=20.0)), value=1.0 / 60.0)), value=1.0)
hp_target = gate("Multiply", R(hp_target), value=HOVER_NOSE)
hp_err = gate("Subtract", R(hp_target), (ATT, "pitch"))
hover_jets = gate("Multiply", R(hover), R(unrest))     # and letting go as it settles on the ground
hp_i = logic("pid_controller", {"kp": 0.0, "ki": 400.0, "kd": 0.0, "output_min": -15000.0, "output_max": 15000.0},
             {"setpoint": R(gate("Multiply", R(hp_err), R(hover_jets))), "measurement": R(gate("Constant", value=0.0))})
hp = gate("Subtract", R(gate("Multiply", R(hp_err), value=HP[0])), R(gate("Multiply", (ATT, "pitch_rate"), value=HP[1])))
hp = gate("Add", R(hp), O(hp_i))
hp = gate("Multiply", R(sym_clamp(hp, PITCH_RATING)), R(hover_jets))
# Flying, the pitch jet adds to the elevators where the air is thin or slow
# (a game enhancement), fading out as 1/q^2.
fp = gate("Multiply", R(gate("Multiply", R(sym_clamp(P_, ELEVATOR)), value=PITCH_RATING / ELEVATOR)),
          R(gate("Multiply", R(sched), R(sched))))
hp = gate("Add", R(hp), R(gate("Multiply", R(fp), R(not_hover))))
b.link(PITCH_JET, "throttle", gate("Multiply", R(hp), value=1.0 / PITCH_RATING), "result")
lean = sym_clamp(gate("Multiply", (SPEED, "sideways"), value=-VTOL_DRIFT), VTOL_DRIFT_MAX)
free = gate("Subtract", R(one), R(gate("Clamp", R(gate("Absolute value", R(roll_in))), value=1.0)))
hr_target = gate("Add", R(gate("Multiply", R(roll_in), value=VTOL_TILT)), R(gate("Multiply", R(lean), R(free))))
hr = gate("Subtract", R(gate("Multiply", R(gate("Subtract", R(hr_target), (ATT, "roll"))), value=HR[0])),
          R(gate("Multiply", (ATT, "roll_rate"), value=HR[1])))
hr = gate("Multiply", R(sym_clamp(hr, ROLL_RATING)), R(hover_jets))
# Flying, the tip jets add to the elevons (a game enhancement: the box wing
# is stiff to roll).
fr = gate("Multiply", R(gate("Multiply", R(ail), value=ROLL_RATING / ELEVON)), R(not_hover))
hr = gate("Add", R(hr), R(fr))
for s in SIDES:
    # Rolling right lifts the left wing.
    b.link(ROLL_JETS[s], "throttle", gate("Multiply", R(hr), value=float(s) / ROLL_RATING), "result")
hy = gate("Multiply", R(gate("Subtract", R(gate("Multiply", R(yaw_in), value=30.0)), (ATT, "yaw_rate"))), value=HY)
hy = gate("Multiply", R(sym_clamp(hy, YAW_RATING)), R(hover_jets))
fy = gate("Multiply", R(gate("Multiply", R(sym_clamp(Y_, 30.0)), value=YAW_RATING / 30.0)), R(not_hover))
b.link(YAW_JET, "throttle", gate("Multiply", R(gate("Add", R(hy), R(fy))), value=1.0 / YAW_RATING), "result")
for jet, rating in ((PITCH_JET, PITCH_RATING), (YAW_JET, YAW_RATING)) + tuple((ROLL_JETS[s], ROLL_RATING) for s in SIDES):
    b.parts[jet]["settings"]["thrust"] = rating
b.parts[THRUSTER]["settings"]["thrust"] = T_RATING

# ---------------------------------------------------------------------------
# Landing gear: up by itself climbing past GEAR_UP_AT m above the ground,
# down by itself sinking below GEAR_DOWN_AT. D-pad up (or G) also raises or
# lowers it any time off the ground.
gear_press = bgate("OR", P(pad("D-pad up")), P(key("G")))
tap = bgate("Timer", (gear_press, "result"), seconds=0.15)
airborne = gate("Compare", (DIST, "distance"), value=4.0)
high = gate("Compare", (DIST, "distance"), value=GEAR_UP_AT)
low = bgate("NOT", T(gate("Compare", (DIST, "distance"), value=GEAR_DOWN_AT)))
climbed_past = bgate("Timer", T(high), seconds=0.15)
sank_past = bgate("Timer", (low, "result"), seconds=0.15)
gear_up = bgate("Latch")
up_fresh = bgate("Timer", (gear_up, "result"), seconds=0.4)
gear_down_now = bgate("NOT", (gear_up, "result"))
down_fresh = bgate("Timer", (gear_down_now, "result"), seconds=0.4)
can_raise = bgate("AND", (gear_down_now, "result"), T(airborne))
can_raise = bgate("AND", (can_raise, "result"), (bgate("NOT", (down_fresh, "result")), "result"))
go_up = bgate("AND", (tap, "result"), (can_raise, "result"))
can_lower = bgate("AND", (gear_up, "result"), (bgate("NOT", (up_fresh, "result")), "result"))
go_down = bgate("AND", (tap, "result"), (can_lower, "result"))
b.link(gear_up, "a", bgate("OR", (go_up, "result"), (climbed_past, "result")), "result")
b.link(gear_up, "b", bgate("OR", (go_down, "result"), (sank_past, "result")), "result")
for sv in list(MAIN_SERVOS.values()) + [NOSE_SERVO]:
    b.link(sv, "go_positive", gear_up, "result")

# The louvres: open while the fans run, and as air brakes braking below 250 m/s.
slow_brake = bgate("AND", (brake_on, "result"), T(gate("Compare", R(gate("Constant", value=250.0)), (SPEED, "speed"))))
louvres_open = bgate("OR", (fans_on, "result"), (slow_brake, "result"))
for sv in LOUVRES:
    b.link(sv, "go_positive", louvres_open, "result")

# ---------------------------------------------------------------------------
# Weapons. Coilguns: Triangle (or the left mouse button). Missiles: Circle
# (or R), one a press, alternating sides. Flares and chaff: Cross (or Y).
guns_on = bgate("OR", P(pad("Y / Triangle")), P(logic("mouse_click", {"button": "Left", "mode": "Hold"})))
for g_ in GUNS:
    b.link(g_, "fire", guns_on, "result")
m_press = bgate("OR", P(pad("B / Circle", mode="Pulse")), P(key("R", mode="Pulse")))
m_shot = bgate("AND", R(m_press), T(gate("Compare", (DIST, "distance"), value=10.0)))
racks = arms.missiles
order = []
n_side = len(racks) // 2
for i in range(n_side):
    order.append(racks[n_side - 1 - i])          # left, outboard first
    order.append(racks[2 * n_side - 1 - i])      # right
for go, (rack, rocket, fuse, exp, seek) in zip(arms.one_at_a_time([m[0] for m in order], m_shot), order):
    b.link(rocket, "ignite", arms.pulse_after(go, 0.35), "result")
    b.link(exp, "detonate", fuse, "result")
cm = bgate("OR", P(pad("A / Cross", mode="Pulse")), P(key("Y", mode="Pulse")))
for d_ in arms.dispensers:
    b.link(d_, "fire", cm, "result")

# ---------------------------------------------------------------------------
# Lights: the detonation ring glows cyan with the push (white-hot with the
# boost), the fan well glows while the fans run.
push_abs = gate("Clamp", R(gate("Multiply", R(gate("Absolute value", R(push))), value=1.0 / T_MAX)), value=1.0)
ring_on = gate("Compare", R(push_abs), value=0.02)
ring_r = gate("Add", R(gate("Multiply", R(boost), value=180.0)), value=40.0)
ring_g = gate("Add", R(gate("Multiply", R(push_abs), value=120.0)), value=110.0)
ring_b = gate("Add", R(gate("Multiply", R(push_abs), value=55.0)), value=200.0)
for l_ in RING:
    b.link(l_, "on", ring_on, "is_true")
    b.link(l_, "red", ring_r, "result")
    b.link(l_, "green", ring_g, "result")
    b.link(l_, "blue", ring_b, "result")
for l_ in WELL_LIGHTS:
    b.link(l_, "on", fans_on, "result")

# The HUD: a few quiet lines.
arms.indicator("HOVER", "#7fe8ff", on=R(fans_on))
arms.indicator("BRAKE", "#ffb020", on=(brake_on, "result"))
arms.indicator("BOOST", "#ffb020", on=R(boost_on))
arms.indicator("MSL", "#8cff9a", value=R(arms.total([(m[0], "loaded") for m in arms.missiles])))
arms.indicator("MISSILE AWAY", "#ffd040", on=R(bgate("Timer", R(m_shot), seconds=1.5)))
arms.indicator("FLARES", "#ffd040", on=R(bgate("Timer", R(cm), seconds=1.2)))

b.write(OUT)

# Names of the parts the tests look at, by index in the file.
names = {"seat": SEAT, "camera": CAMERA, "att": ATT, "speed": SPEED, "dist": DIST, "alt": ALT, "accel": ACCEL,
         "fan_motor_a": FAN_MOTOR_A, "fan_motor_b": FAN_MOTOR_B, "fan_a": FAN_A, "fan_b": FAN_B,
         "thruster": THRUSTER, "pitch_jet": PITCH_JET, "yaw_jet": YAW_JET, "roll_L": ROLL_JETS[1],
         "roll_R": ROLL_JETS[-1], "main_L": MAIN_SERVOS[1], "main_R": MAIN_SERVOS[-1], "nose_gear": NOSE_SERVO,
         "tip_L": TIPS[1], "tip_R": TIPS[-1], "louvre_0": LOUVRES[0],
         "g_throttle": throttle, "g_boost": boost, "g_brake": brake_on, "g_push": push, "g_vtol": vtol,
         "g_hover": hover, "g_vz": vz, "g_hold": hold_h, "g_lift": lift_total, "g_x": x, "g_pitch": fan_pitch,
         "g_P": P_, "g_R": R_, "g_Y": Y_, "g_aoa": aoa, "g_q": q_est, "g_hp": hp, "g_hr": hr, "g_hy": hy,
         "g_gearup": gear_up, "g_fade": fade, "g_sched": sched, "g_guns": guns_on, "g_mshot": m_shot,
         "g_fans": fans_on, "g_rev": rev, "g_cap": cap}
for i, g_ in enumerate(GUNS):
    names["gun_%d" % i] = g_
for (wing, s_, k), idx in SURFACES.items():
    names["%s%d_%s" % (wing, k, "L" if s_ > 0 else "R")] = idx
arms.names(names)
# Next to the file, or for the saves folder's copy in tools/ (a .json in
# saves/ would be listed as a build).
NAMES = OUT + ".names.json" if len(sys.argv) > 1 and not sys.argv[1].startswith("--") else os.path.join(
    os.path.dirname(os.path.abspath(__file__)), "xq92.names.json")
with open(NAMES, "w") as f:
    json.dump(names, f)

print("parts %d logic %d | ~%.2f t, centre of mass (%.2f, %.2f, %.2f) m, lift middle z %.2f m, area %.1f m2 | "
      "fans: blade speed %.0f m/s for the weight, missile %.0f kg, push %.0f N" % (
          len(b.parts), _logic_slot[0], AIR_MASS / 1000.0, AIR_CG[0], AIR_CG[1], AIR_CG[2], LIFT_Z, AREA,
          X_STATIC, MISSILE_MASS, MISSILE_PUSH))
