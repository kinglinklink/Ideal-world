"""Writes the B-1B Lancer build: a full-size swing-wing bomber in grey
cobalt-titanium alloy.

    python3 tools/make_b1.py <out.json> [dry_newtons_per_engine] [afterburner_newtons_per_engine]

The nose points along +Z, up is +Y, and the pilot's left is +X. Full size:
four cells (0.25 m) to the metre, about 45 m long, 42 m across with the wings
spread and 26 m swept. Ground is y 0.

The shape follows the B-1B: a long pointed nose with the cockpit hump, a
slim fuselage blended into the fixed wing gloves, wings that pivot near the
gloves' tips and sweep from 15 to about 67 degrees, the four engines in two
pairs under the gloves, a tall swept fin with the all-moving tailplanes low
on its root, and three weapons bays in a row under the body.

What it carries: four big bombs (500 m blast, about 6.5 t each) in the two
forward bays, each with a seeker of its own that looks for ground targets
and steers the bomb onto one once it is let go; and four air-to-air
missiles in the aft bay that home on air targets, as the J-27's do. Every
bay has doors that open just before it lets go, and hangs fresh weapons a
few seconds later. Two radars in the nose (one for each kind of target)
draw the lock boxes on the screen.

It flies like the F-14: the right trigger is the throttle, the left adds
the afterburners on top once that is all the way in, the four nozzles
swivel for pitch and (each side against the other) roll, and LB sweeps the
wings back and forth. Past SWEEP_SPEED the wings stay swept whatever LB
says, as the real one's would. With the afterburners lit the nozzles also
tip so the push goes through the centre of mass.

The game holds every servo to 1 MN m whatever its setting says, so the
servos here ask for no more, and the parts they turn are shaped for it:
the split surfaces hang on short hinges, not full-span ones, whose blunt
faces at twice the speed of sound would drag the wings back past where
their sweep servos can hold them.
"""
import json
import math
import os
import re
import sys

sys.path.insert(0, os.path.dirname(__file__))
from build_kit import Build, X0, side_box, holes_cut, IDENT, cross  # noqa: E402
import build_kit  # noqa: E402
from weapons_kit import Arsenal  # noqa: E402

# --mk2 writes the B-1B Lancer Mark 2: the same bomber and bays, with a
# radar that cues the seekers, bombs that see all round them close in and
# missiles that look for air targets and then ground ones, every rack
# reloading in 0.8 s, one weapon a press on the F-35's controls, flares,
# chaff and a strong ECM (no stealth), and a HUD.
MK2 = "--mk2" in sys.argv
ARGS = [a for a in sys.argv[1:] if not a.startswith("--")]
OUT = ARGS[0] if len(ARGS) > 0 else "/tmp/b1.json"
DRY = float(ARGS[1]) if len(ARGS) > 1 else 300000.0          # each of four engines, right trigger
BURN = float(ARGS[2]) if len(ARGS) > 2 else 4000000.0        # each, left trigger on top
MAT = "cobalt_titanium"


def material_density(name):
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "scripts", "material_library.gd")
    text = open(path).read()
    m = re.search(r'"%s":\s*\{[^}]*?"density":\s*([0-9.]+)' % name, text)
    return float(m.group(1))


DENSITY_ALLOY = material_density(MAT)

TOP_SPEED = float(os.environ.get("B1_TOP", "1200.0"))   # m/s: the afterburners ease off here
A_MAX = 30.0               # m/s^2: the afterburners push it along no harder than about 3 g
SWEEP_SPEED = 320.0        # m/s: past this the wings stay swept back
BOMB_RADIUS = 500.0        # m, each bomb's blast
BOMB_RELOAD = 0.8 if MK2 else 4.0    # s, each bomb bay's rack
BOMB_SAFE = 2.0 if MK2 else 1.5      # s after the rack before a bomb's charge is armed
BOMB_FLOOR = 800.0         # m above the ground: no bombs below this (the blast reaches 500 m)
BOMB_SEEK = {"looks_for": "Ground targets", "range": 9000.0, "cone": 75.0, "steer": "When let go",
             "turn_g": 6.0, "delay": 0.8, "fuse": 25.0, "spread": True}
MISSILE_BLAST = 100.0 if MK2 else 40.0       # m
MISSILE_RELOAD = 0.8 if MK2 else 3.0         # s
MISSILE_SAFE = 2.0 if MK2 else 1.5
MISSILE_FLOOR = 30.0       # m above the ground: the bay doors would hit it lower down
MISSILE_SEEK = {"looks_for": "Air targets", "range": 6000.0, "cone": 30.0, "steer": "When let go",
                "turn_g": 30.0, "delay": 0.8, "fuse": 15.0, "spread": True}
MK2_RADAR = 10000.0        # m: the Mark 2's radar, which cues the seekers
MK2_ECM = (15.0, 12.0)     # s: the Mark 2's stronger ECM, its burst and its cool-down
MISSILE_G = 25.0 if MK2 else 15.0    # each missile's motor, in g of its own weight
if MK2:
    BOMB_SEEK = dict(BOMB_SEEK, all_round=2000.0)
    MISSILE_SEEK = dict(MISSILE_SEEK, looks_for="Air, then ground", range=6500.0, all_round=2000.0, turn_g=60.0,
                        fuse=40.0)
GEAR_UP_AT = 50.0          # m above the ground: the gear goes up by itself
GEAR_DOWN_AT = 35.0        # and comes down by itself below this
REVERSE = 0.06             # reverse thrust on the ground, a share of dry thrust
VEC_LIMIT = 18.0           # degrees the nozzles swivel
STAB_LIMIT = 25.0          # degrees the all-moving tailplanes turn
STAB_SIGN = float(os.environ.get("B1_STAB_SIGN", "1.0"))
FLAP_DROOP = 25.0          # degrees the inner flaps droop with the gear down, slow and spread
# The engines sit below the centre of mass, so their push alone pitches the
# nose up, and cutting the afterburners at speed would drop it hard. With
# the afterburners lit the nozzles tip (exhaust down a little) so the push
# points through the centre of mass instead; see NOZ_TRIM below the engines.
NOZ_TRIM_SIGN = float(os.environ.get("B1_NOZ_SIGN", "-1.0"))

# Colour scheme. The B-1B: "Gunship grey", the real jet's dark grey all over.
# The Mark 2: "Night Lancer", near-black charcoal with the same red trim.
SKIN = "#4b4e51"           # gunship grey
DARK = "#2f3236"
NOSE_C = "#3b3f44"
if MK2:
    SKIN = "#26292e"       # night charcoal
    DARK = "#1a1c20"
    NOSE_C = "#202328"
GLASS = "#12181f"
ENGINE = "#0d0d0f"
METAL = "#5a5e66"
GREY = "#3a3e46"
WHITE = "#e9e9e6"
RED = "#a1111b"
BOMB_C = "#4b5233"         # olive drab
BOMB_NOSE = "#3c3f2a"

b = Build("B-1B Lancer Mark 2" if MK2 else "B-1B Lancer")
SIDES = (1, -1)          # +1 the pilot's left (+X), -1 the right (-X)
UP, DOWN, FWD, AFT = (0, 1, 0), (0, -1, 0), (0, 0, 1), (0, 0, -1)

# ---------------------------------------------------------------------------
# Layout, in cells (4 to the metre).
NOSE_Z = 226.0           # the tip of the nose (redesign: 2.5 m longer)
CONE_Z = 196.0           # where the nose cone meets the cockpit section
TAIL_CUT = 72.0          # where the tail cone starts
TAIL_END = 40.0
FW = 9.0                 # the fuselage's half width
BELLY, DECK = 11.0, 26.0  # its bottom and top
MID_Y = 18.5             # half way up
WALL = 0.5
RT = 3.0                 # the top edges' rounding
RB = 2.0                 # the bottom edges'
# Weapons bays under the body, nose to tail: two of bombs, one of missiles.
# The front bay stops a block short of the cockpit section, whose floor
# starts at z 172: a bomb's nose under that lip would catch on it.
BAYS = {"front": (145.0, 172.0), "middle": (114.0, 142.0), "aft": (80.0, 104.0)}
BAY_DX = 7.5             # each bay runs out this far each side of the centreline
# The nose gear folds aft into a well under the cockpit floor (y 20), its
# hinge far enough forward that the folded wheels stop short of the front
# bay's end wall at z 172.5.
NOSE_GEAR_Z = 186.5
NG_W = 3.0               # the well's half width
NG_HINGE_Y = 13.5        # the hinge: the folded wheels sit between 11.7 and 15.3
NG_ROOF = 19.5           # the well's roof, half a block under the cockpit floor
NW_D, NW_W, NW_DX = 3.6, 1.2, 1.6
NG_HS = 1.2              # the hinge servo
NOSE_WELL = (NOSE_GEAR_Z - (NG_HINGE_Y - NW_D / 2) - NW_D / 2 - 0.4, NOSE_GEAR_Z + NG_HS / 2 + 0.1)   # z0, z1
# Nacelles: two engines side by side in each, under the gloves.
NAC_IN, NAC_OUT = FW, 23.0
NAC_Y0, NAC_Y1 = 9.0, 19.0
NAC_Z0, NAC_Z1 = 68.0, 128.0
NAC_R = 3.0              # the rounding of each nacelle's outer bottom edge
INLET_RAKE = 5.0        # the intakes' bottom lip reaches this far ahead of the top
ENG_DX = (12.5, 19.5)
ENG_Y = 14.0
MAIN_DX = 14.5
MAIN_Z = float(os.environ.get("B1_MAIN_Z", "112.0"))
MAIN_WELL = (11.0, 18.0, MAIN_Z - 3.0, MAIN_Z + 3.0)       # dx0, dx1, z0, z1 in the nacelle's floor
MAIN_POCKET = (11.0, 18.0, MAIN_Z - 9.6, MAIN_Z - 3.0)
# The gloves and the wings.
GLOVE_Y0, GLOVE_Y1 = 21.0, 23.5
GLOVE_DX = 27.0
GLOVE_Z0, GLOVE_Z1 = 104.0, 136.0          # the glove's box; the strake runs on forward
STRAKE_Z = 178.0                            # where the strake meets the fuselage side
PIVOT_DX, PIVOT_Z = 25.0, 128.0
WING_Y0, WING_Y1 = 19.3, 20.3
WING_ROOT_DX = 24.0
WING_KINK_DX = 30.0
TIP_DX = 84.0
LE_ROOT_Z, LE_TIP_Z = 138.0, 122.0
HINGE_Z = 118.0
SURF_CHORD = 4.0
WING_SEGS = [(30.2, 55.8), (56.4, 83.6)]   # inboard and outboard split surfaces (dx), clear of their neighbours
SWEEP = 52.0             # degrees the wings swing back
HINGE_SPAN = 3.0         # cells: the split surfaces' hinges, each in the middle of its surface
# The tail.
FIN_Y0, FIN_Y1 = 28.0, 44.0
STAB_Y = 27.0            # the tailplanes' underside, clear of the tail cone
STAB_DX0, STAB_TIP = 3.5, 27.0


def r2(v):
    return round(v * 100.0) / 100.0


# ---------------------------------------------------------------------------
# Logic parts: weightless and hidden once spawned, in rows on the floor in a
# corner of the grid, clear of the plane.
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
    s = {"control": control, "mode": mode, "curve": curve, "deadzone": deadzone, "scale": scale,
         "output": "Number from two controls" if second else "One control"}
    if second:
        s["second_control"] = second
    return logic("gamepad_input", s)


def key(k, mode="Hold", second=None):
    s = {"key": k, "mode": mode, "output": "Number from two keys" if second else "Boolean",
         "second_key": second or ""}
    return logic("input_block", s)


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


def sym_clamp(src, limit):
    """Clamps a signal to within +-limit; limit is a number or a gate."""
    if isinstance(limit, int):
        neg = gate("Multiply", R(limit), value=-1.0)
        hi = gate("Min", R(src), R(limit))
        return gate("Max", R(hi), R(neg))
    hi = gate("Min", R(src), value=limit)
    return gate("Max", R(hi), value=-limit)


def lag(src, rate, low=0.0, high=1.0):
    """Follows a signal smoothly: a PID integrating the gap to its own output."""
    p = logic("pid_controller", {"kp": 0.0, "ki": rate, "kd": 0.0, "output_min": low, "output_max": high},
              {"setpoint": src})
    b.link(p, "measurement", p, "output")
    return p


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


# ---------------------------------------------------------------------------
# Shape helpers. Everything is the alloy unless it says otherwise.
def part(ptype, box, axes, color, **kw):
    kw.setdefault("material", MAT)
    return b.add(ptype, box, axes, color, **kw)


def box_(box, color, ptype="block", **kw):
    return part(ptype, box, IDENT, color, **kw)


def along(ptype, box, direction, color, **kw):
    kw.setdefault("material", MAT)
    return b.along(ptype, box, direction, color, **kw)


def wedge(box, full_a, full_b, color, **kw):
    kw.setdefault("material", MAT)
    return b.wedge(box, full_a, full_b, color, **kw)


def flat_tri(box, u, v, color, **kw):
    kw.setdefault("material", MAT)
    return b.flat_tri(box, u, v, color, **kw)


def tri_panel(box, u, v, color, ptype="aero_panel_triangle", **kw):
    kw.setdefault("material", MAT)
    return b.tri_panel(box, u, v, color, ptype=ptype, **kw)


def half(ptype, box, along_, up, color, **kw):
    """A half cylinder, half cone or tapered half cylinder: its length runs
    along `along_` (toward the point or the narrow end), its round side looks
    along `up` and its flat face the other way."""
    z = list(along_)
    y = list(up)
    x = cross(y, z)
    return part(ptype, box, (x, y, z), color, **kw)


def rounded(box, thin, up, color, ptype="rounded_wedge", **kw):
    """A rounded (or curved) wedge: its thin edge toward `thin`, its curved
    top looking along `up`."""
    x = list(thin)
    y = list(up)
    z = cross(x, y)
    return part(ptype, box, (x, y, z), color, **kw)


def quarter(box, out1, out2, color, **kw):
    """A convex curve (a quarter round, extruded) bulging along out1 and out2."""
    x = list(out1)
    y = list(out2)
    z = cross(x, y)
    return part("convex_curve", box, (x, y, z), color, **kw)


def fuselage_run(z0, z1, holes, color=SKIN):
    """The fuselage's shell from z0 to z1: a bottom skin with `holes` cut
    from it (x0, x1, z0, z1 in world cells), side walls, a top skin, and the
    four rounded edges."""
    for (x0, x1, za, zb) in holes_cut((X0 - FW + RB, X0 + FW - RB, z0, z1), holes):
        box_((x0, x1, BELLY, BELLY + WALL, za, zb), color)
    for s in SIDES:
        box_(side_box(s, FW - WALL, FW, BELLY + RB, DECK - RT, z0, z1), color)
        quarter(side_box(s, FW - RB, FW, BELLY, BELLY + RB, z0, z1), (s, 0, 0), DOWN, color)
        quarter(side_box(s, FW - RT, FW, DECK - RT, DECK, z0, z1), (s, 0, 0), UP, color)
    box_((X0 - FW + RT, X0 + FW - RT, DECK - WALL, DECK, z0, z1), color)


# ---------------------------------------------------------------------------
# The nose: a long cone, its tip low, the radome a shade darker.
NOSE_TIP_Y = 16.5
# (Redesign: an ogive, longer and more slender, like the real B-1B's: a
# tapered half cylinder to half size, then a half cone to the tip.)
OGIVE_Z = CONE_Z + 12.0
half("half_frustum", (X0 - FW, X0 + FW, NOSE_TIP_Y, DECK, CONE_Z, OGIVE_Z), FWD, UP, NOSE_C)
half("half_frustum", (X0 - FW, X0 + FW, BELLY, NOSE_TIP_Y, CONE_Z, OGIVE_Z), FWD, DOWN, NOSE_C)
half("half_cone", (X0 - FW / 2, X0 + FW / 2, NOSE_TIP_Y, NOSE_TIP_Y + (DECK - NOSE_TIP_Y) / 2, OGIVE_Z, NOSE_Z),
     FWD, UP, NOSE_C)
half("half_cone", (X0 - FW / 2, X0 + FW / 2, NOSE_TIP_Y - (NOSE_TIP_Y - BELLY) / 2, NOSE_TIP_Y, OGIVE_Z, NOSE_Z),
     FWD, DOWN, NOSE_C)
# A bulkhead behind the radome.
box_((X0 - FW + WALL, X0 + FW - WALL, BELLY + WALL, DECK - WALL, CONE_Z - WALL, CONE_Z), DARK)

# The cockpit section, and the hump with its windows: a rounded windscreen
# sloping down onto the nose, the roof, and a long fairing behind running
# back onto the spine.
CK_Z0 = 172.0
fuselage_run(CK_Z0, CONE_Z, [(X0 - NG_W, X0 + NG_W, NOSE_WELL[0], NOSE_WELL[1])])
HUMP_W, HUMP_TOP = 6.0, 30.5
rounded((X0 - HUMP_W, X0 + HUMP_W, DECK - 1.0, HUMP_TOP, 192.0, 201.0), FWD, UP, GLASS)
half("half_cylinder", (X0 - HUMP_W, X0 + HUMP_W, DECK - 1.0, HUMP_TOP, 182.0, 192.0), FWD, UP, SKIN)
for s in SIDES:   # the side windows, a dark band along the roof's lower edge
    box_(side_box(s, HUMP_W - 1.6, HUMP_W - 0.9, 26.8, 28.4, 184.0, 191.6), GLASS)
rounded((X0 - HUMP_W, X0 + HUMP_W, DECK - 1.0, HUMP_TOP, 158.0, 182.0), AFT, UP, SKIN)
box_((X0 - FW + WALL, X0 + FW - WALL, 20.0, 20.5, CK_Z0, CONE_Z - WALL), DARK)    # the cockpit floor
# The pilot sits front left, as in the real one, near the boarding ladder.
PILOT_X = X0 + 3.0
SEAT = part("ejection_seat", (PILOT_X - 1.5, PILOT_X + 1.5, 20.5, 23.5, 186.0, 189.0), ([-1, 0, 0], [0, 1, 0], [0, 0, -1]),
            GREY, settings={"key": "O", "clear": 20.0, "g_proof": MK2})   # Mark 2: its missiles may turn hard
CAMERA = b.add("camera", (PILOT_X - 0.25, PILOT_X + 0.25, 27.0, 27.5, 189.0, 189.5), ([-1, 0, 0], [0, 1, 0], [0, 0, -1]),
               DARK, material="plastic", settings={"fov": 80.0})
b.link(CAMERA, "seat", SEAT, "occupied")
# The other three crew seats, for looks.
for (sx, sz) in [(-3.0, 186.0), (-1.6, 178.0), (1.6, 178.0)]:
    box_((X0 + sx - 1.2, X0 + sx + 1.2, 20.5, 21.5, sz, sz + 2.5), GREY)
    box_((X0 + sx - 1.2, X0 + sx + 1.2, 20.5, 24.0, sz - 0.5, sz), GREY)

# The middle of the fuselage, the bays cut from its belly, and the main
# keel beams either side of the bays that carry it all.
bay_holes = [(X0 - BAY_DX, X0 + BAY_DX, z0, z1) for (z0, z1) in BAYS.values()]
fuselage_run(TAIL_CUT, CK_Z0, bay_holes)
for s in SIDES:
    box_(side_box(s, BAY_DX, FW - WALL, BELLY, BELLY + 3.0, TAIL_CUT, CK_Z0), DARK)
# Bay roofs, wall to wall, and end walls up to them: the racks hang from
# the roofs.
for (z0, z1) in BAYS.values():
    box_((X0 - FW + WALL, X0 + FW - WALL, 19.0, 19.5, z0, z1), DARK)
    for zw in (z0 - WALL, z1):
        box_((X0 - BAY_DX, X0 + BAY_DX, BELLY, 19.5, zw, zw + WALL), DARK)
# A spine beam under the top skin, nose to tail.
box_((X0 - 1.5, X0 + 1.5, DECK - 2.5, DECK - WALL, TAIL_CUT, CK_Z0), DARK)

# The tail cone: tapering halves top and bottom, and a pointed cap.
half("half_frustum", (X0 - FW, X0 + FW, MID_Y, DECK, TAIL_END, TAIL_CUT), AFT, UP, SKIN)
half("half_frustum", (X0 - FW, X0 + FW, BELLY, MID_Y, TAIL_END, TAIL_CUT), AFT, DOWN, SKIN)
along("cone", (X0 - FW / 2, X0 + FW / 2, MID_Y - (MID_Y - BELLY) / 2, MID_Y + (DECK - MID_Y) / 2, TAIL_END - 6.0, TAIL_END),
      AFT, DARK)
box_((X0 - FW + WALL, X0 + FW - WALL, BELLY + WALL, DECK - WALL, TAIL_CUT, TAIL_CUT + WALL), DARK)

# ---------------------------------------------------------------------------
# The gloves: the fixed inner wing, from the fuselage out to the pivots, and
# the long strake running forward along the body.
for s in SIDES:
    box_(side_box(s, FW, GLOVE_DX, GLOVE_Y0, GLOVE_Y1, GLOVE_Z0, GLOVE_Z1), SKIN, ptype="aero_panel")
    tri_panel(side_box(s, FW, GLOVE_DX, GLOVE_Y0, GLOVE_Y1, GLOVE_Z1, STRAKE_Z), (s, 0, 0), FWD, SKIN)
    # The trailing edge: a wedge thinning back.
    wedge(side_box(s, FW, GLOVE_DX, GLOVE_Y0, GLOVE_Y1, GLOVE_Z0 - 4.0, GLOVE_Z0), FWD, UP, SKIN)
    # Blending: a fillet between the glove's top and the fuselage side.
    quarter(side_box(s, FW, FW + 2.0, GLOVE_Y1, GLOVE_Y1 + 2.0, GLOVE_Z0, 170.0), (-s, 0, 0), UP, SKIN)
    # The pivot's fairing on top.
    along("cylinder", side_box(s, PIVOT_DX - 2.0, PIVOT_DX + 2.0, GLOVE_Y1, GLOVE_Y1 + 0.5, PIVOT_Z - 2.0, PIVOT_Z + 2.0),
          UP, DARK)

# ---------------------------------------------------------------------------
# Nacelles: a box under each glove, two engines side by side in it, the
# intakes in front and the main gear's well in its floor.
for s in SIDES:
    holes = []
    for rect in [MAIN_WELL, MAIN_POCKET]:
        a, c = sorted((X0 + s * rect[0], X0 + s * rect[1]))
        holes.append((a, c, rect[2], rect[3]))
    a, c = sorted((X0 + s * NAC_IN, X0 + s * NAC_OUT))
    a, c = sorted((X0 + s * NAC_IN, X0 + s * (NAC_OUT - NAC_R)))
    for (x0, x1, z0, z1) in holes_cut((a, c, NAC_Z0, NAC_Z1 - 2.0), holes):
        box_((x0, x1, NAC_Y0, NAC_Y0 + WALL, z0, z1), SKIN)
    box_(side_box(s, NAC_OUT - WALL, NAC_OUT, NAC_Y0 + NAC_R, NAC_Y1, NAC_Z0, NAC_Z1 - 2.0), SKIN)
    box_(side_box(s, NAC_IN, NAC_OUT, NAC_Y1 - WALL, NAC_Y1, NAC_Z0, NAC_Z1 - 2.0), SKIN)
    # The outer bottom edge rounded (redesign, like the real B-1B's).
    quarter(side_box(s, NAC_OUT - NAC_R, NAC_OUT, NAC_Y0, NAC_Y0 + NAC_R, NAC_Z0 + WALL, NAC_Z1 - 2.0), (s, 0, 0), DOWN, SKIN)
    # Tail plate.
    box_(side_box(s, NAC_IN, NAC_OUT, NAC_Y0, NAC_Y1, NAC_Z0, NAC_Z0 + WALL), DARK)
    # Intakes: dark lips round two openings, the engine faces back inside.
    lip = (NAC_Z1 - 2.0, NAC_Z1)
    box_(side_box(s, NAC_IN, NAC_OUT, NAC_Y0, NAC_Y0 + 1.0, lip[0], lip[1]), DARK)
    box_(side_box(s, NAC_IN, NAC_OUT, NAC_Y1 - 1.0, NAC_Y1, lip[0], lip[1]), DARK)
    box_(side_box(s, NAC_OUT - 1.0, NAC_OUT, NAC_Y0 + 1.0, NAC_Y1 - 1.0, lip[0], lip[1]), DARK)
    box_(side_box(s, 15.6, 16.4, NAC_Y0 + 1.0, NAC_Y1 - 1.0, lip[0] - 6.0, lip[1]), DARK)     # the splitter
    # The mouths raked back from the bottom, like the real B-1B's (looks
    # pass): the floor runs forward of the top lip, and the side walls and
    # the splitter taper from full height at the lip to nothing at its tip.
    box_(side_box(s, NAC_IN, NAC_OUT, NAC_Y0, NAC_Y0 + 1.0, NAC_Z1, NAC_Z1 + INLET_RAKE), DARK)
    for (w0, w1) in ((NAC_OUT - 1.0, NAC_OUT), (15.6, 16.4)):
        b.flat_tri(side_box(s, w0, w1, NAC_Y0 + 1.0, NAC_Y1, NAC_Z1, NAC_Z1 + INLET_RAKE), (0, 1, 0), (0, 0, 1), DARK,
                   material=MAT)
    box_(side_box(s, NAC_IN + WALL, NAC_OUT - WALL, NAC_Y0 + WALL, NAC_Y1 - WALL, 118.0, 118.5), ENGINE)
    for dx in ENG_DX:
        cx = X0 + s * dx
        along("cone", (cx - 1.5, cx + 1.5, ENG_Y - 1.5, ENG_Y + 1.5, 118.5, 120.5), FWD, GREY)
    # The main wheel well's walls, up to the nacelle's top.
    x0, x1, z0, z1 = MAIN_WELL
    box_(side_box(s, x0 - WALL, x0, NAC_Y0 + WALL, NAC_Y1 - WALL, MAIN_POCKET[2], z1), DARK)
    box_(side_box(s, x1, x1 + WALL, NAC_Y0 + WALL, NAC_Y1 - WALL, MAIN_POCKET[2], z1), DARK)
    box_(side_box(s, x0, x1, NAC_Y0 + WALL, NAC_Y1 - WALL, z1, z1 + WALL), DARK)
    box_(side_box(s, x0, x1, NAC_Y0 + 2.6, NAC_Y0 + 3.1, MAIN_POCKET[2], z0), DARK)   # roof over the door pocket

# ---------------------------------------------------------------------------
# Wings: each hangs from its sweep servo under the glove. The trailing edge
# is two split surfaces, each a top and a bottom panel on door hinge
# servos: the inner ones flaps (and spoilers), the outer ones roll.
SURFACES = {}    # (side, name, "top"/"bottom") -> servo index
PIVOTS, TIPS = {}, {}
TOP_AXES = ([-1, 0, 0], [0, 0, -1], [0, -1, 0])
BOTTOM_AXES = ([1, 0, 0], [0, 0, -1], [0, 1, 0])


def split_surface(s, dx0, dx1, y0, y1, hinge_z, chord, name, color=SKIN):
    """A split trailing edge: two door hinge servos (top and bottom) just
    behind hinge_z, each with a thin panel behind it."""
    mid = (y0 + y1) / 2
    servo_settings = {"default_angle": 0.0, "positive_angle": 60.0, "negative_angle": -60.0,
                      "speed": 120.0, "easing": 900.0, "max_torque": 1000000.0,
                      "when_idle": "Return to default angle"}
    # The hinges are short, in the middle of each surface: a solid hinge
    # block the whole span would be a blunt face in the airflow, and at
    # twice the speed of sound its drag would swing the wing back past
    # where its sweep servo (1 MN m at most) can hold it.
    hx = (dx0 + dx1) / 2
    top = part("door_hinge_servo", side_box(s, hx - HINGE_SPAN / 2, hx + HINGE_SPAN / 2, mid, y1, hinge_z - 1.0, hinge_z),
               TOP_AXES, DARK, settings=dict(servo_settings))
    bottom = part("door_hinge_servo", side_box(s, hx - HINGE_SPAN / 2, hx + HINGE_SPAN / 2, y0, mid, hinge_z - 1.0, hinge_z),
                  BOTTOM_AXES, DARK, settings=dict(servo_settings))
    # The rest of the hinge line, either side of the hinge: wing skin (an
    # aero panel, so it adds no blunt drag), a hair clear of the hinge and of
    # the surfaces so it doesn't weld them to the wing.
    gap = 0.05
    for (fa, fb) in [(dx0, hx - HINGE_SPAN / 2 - gap), (hx + HINGE_SPAN / 2 + gap, dx1)]:
        box_(side_box(s, fa, fb, y0, y1, hinge_z - 1.0 + gap, hinge_z), SKIN, ptype="aero_panel")
    t = min(0.2, (y1 - y0) / 3)
    box_(side_box(s, dx0, dx1, y1 - t, y1, hinge_z - 1.0 - chord, hinge_z - 1.0), color, ptype="aero_panel")
    box_(side_box(s, dx0, dx1, y0, y0 + t, hinge_z - 1.0 - chord, hinge_z - 1.0), color, ptype="aero_panel")
    SURFACES[(s, name, "top")] = top
    SURFACES[(s, name, "bottom")] = bottom


for s in SIDES:
    # The sweep servo hangs under the glove; the wing hangs from its output.
    PIVOTS[s] = part("servo", side_box(s, PIVOT_DX - 1.5, PIVOT_DX + 1.5, WING_Y1, GLOVE_Y0 + 0.5,
                                        PIVOT_Z - 1.5, PIVOT_Z + 1.5),
                     ([1, 0, 0], [0, -1, 0], [0, 0, -1]), DARK,
                     settings={"default_angle": 0.0, "positive_angle": -SWEEP * s, "negative_angle": 0.0,
                               "speed": 10.0, "easing": 20.0, "max_torque": 1000000.0,
                               "when_idle": "Return to default angle"})
    # The wing: a root block under the glove's edge, the main box out to the
    # tip with the swept leading edge, the surfaces behind.
    box_(side_box(s, WING_ROOT_DX, WING_KINK_DX, WING_Y0, WING_Y1, HINGE_Z - 1.0 - SURF_CHORD, LE_ROOT_Z), SKIN,
         ptype="aero_panel")
    box_(side_box(s, WING_KINK_DX, TIP_DX, WING_Y0, WING_Y1, HINGE_Z, LE_TIP_Z), SKIN, ptype="aero_panel")
    tri_panel(side_box(s, WING_KINK_DX, TIP_DX, WING_Y0, WING_Y1, LE_TIP_Z, LE_ROOT_Z), (s, 0, 0), FWD, SKIN)
    box_(side_box(s, TIP_DX, TIP_DX + 0.6, WING_Y0, WING_Y1, HINGE_Z - 1.0 - SURF_CHORD, LE_TIP_Z), DARK)
    box_(side_box(s, 55.9, 56.3, WING_Y0, WING_Y1, HINGE_Z - 1.0 - SURF_CHORD + 0.5, HINGE_Z), SKIN)   # gap filler
    split_surface(s, WING_SEGS[0][0], WING_SEGS[0][1], WING_Y0, WING_Y1, HINGE_Z, SURF_CHORD, "inner")
    split_surface(s, WING_SEGS[1][0], WING_SEGS[1][1], WING_Y0, WING_Y1, HINGE_Z, SURF_CHORD, "outer")
    TIPS[s] = part("light_panel", side_box(s, TIP_DX + 0.6, TIP_DX + 0.725, WING_Y0 + 0.1, WING_Y1 - 0.1, 116.0, 120.0),
                   ([0, 0, 1], [s, 0, 0], [0, s, 0]), "#ff2222" if s > 0 else "#22ff44",
                   settings={"color": "#ff2222" if s > 0 else "#22ff44", "brightness": 2.0})

# ---------------------------------------------------------------------------
# The tail: a fairing on the tail cone carrying the fin and, low on its
# sides, the all-moving tailplanes on their servos.
box_((X0 - 1.5, X0 + 1.5, 22.0, FIN_Y0, 44.0, 76.0), SKIN)
wedge((X0 - 1.5, X0 + 1.5, DECK - 1.0, FIN_Y0, 76.0, 84.0), AFT, DOWN, SKIN)
FIN_LE_ROOT, FIN_LE_TIP = 76.0, 58.0
FIN_HINGE = 50.0
box_((X0 - 0.5, X0 + 0.5, FIN_Y0, FIN_Y1, FIN_HINGE, FIN_LE_TIP), SKIN, ptype="aero_panel_dragless")
tri_panel((X0 - 0.5, X0 + 0.5, FIN_Y0, FIN_Y1, FIN_LE_TIP, FIN_LE_ROOT), FWD, DOWN, SKIN)
box_((X0 - 0.5, X0 + 0.5, FIN_Y0, FIN_Y0 + 1.0, 44.0, FIN_HINGE), SKIN)
box_((X0 - 0.55, X0 + 0.55, FIN_Y1 - 0.4, FIN_Y1, 48.0, FIN_LE_TIP), DARK)
RUDDER = part("door_hinge_servo", (X0 - 0.5, X0 + 0.5, FIN_Y0 + 1.2, FIN_Y1 - 0.5, FIN_HINGE - 1.0, FIN_HINGE),
              ([0, 1, 0], [0, 0, -1], [-1, 0, 0]), DARK,
              settings={"default_angle": 0.0, "positive_angle": 30.0, "negative_angle": -30.0,
                        "speed": 90.0, "easing": 600.0, "max_torque": 1000000.0,
                        "when_idle": "Return to default angle"})
box_((X0 - 0.4, X0 + 0.4, FIN_Y0 + 1.2, FIN_Y1 - 0.6, 44.0, FIN_HINGE - 1.0), SKIN, ptype="aero_panel")
BEACON = part("light_panel", (X0 - 0.5, X0 + 0.5, FIN_Y1, FIN_Y1 + 0.125, 52.0, 54.0), IDENT, "#ff1010",
              settings={"color": "#ff1010", "brightness": 3.0})
STABS = {}
STAB_LE_ROOT, STAB_LE_TIP = 70.0, 54.0
STAB_TE = 46.0
for s in SIDES:
    # The servo against the fairing's side, turning about the span; the
    # tailplane on its output face.
    axes = ([0, 0, 1], [1, 0, 0], [0, 1, 0]) if s > 0 else ([0, 0, -1], [-1, 0, 0], [0, 1, 0])
    STABS[s] = part("servo", side_box(s, 1.5, STAB_DX0, STAB_Y - 0.5, STAB_Y + 1.5, 54.0, 60.0), axes, DARK,
                    settings={"default_angle": 0.0, "positive_angle": STAB_LIMIT, "negative_angle": -STAB_LIMIT,
                              "speed": 60.0, "easing": 400.0, "max_torque": 1000000.0,
                              "when_idle": "Return to default angle"})
    box_(side_box(s, STAB_DX0, STAB_TIP, STAB_Y, STAB_Y + 1.0, STAB_TE, STAB_LE_TIP), SKIN, ptype="aero_panel")
    tri_panel(side_box(s, STAB_DX0, STAB_TIP, STAB_Y, STAB_Y + 1.0, STAB_LE_TIP, STAB_LE_ROOT), (s, 0, 0), FWD, SKIN)
    box_(side_box(s, STAB_TIP, STAB_TIP + 0.5, STAB_Y, STAB_Y + 1.0, STAB_TE, STAB_LE_TIP), DARK)

# ---------------------------------------------------------------------------
# Engines: each nozzle turns on a servo for thrust vectoring, carrying a
# hidden thruster and afterburner and the lights that glow with them.
NOZZLES = {1: [], -1: []}
THRUSTERS, BURNERS, LIGHTS_RING, LIGHTS_CORE = [], [], [], []
NZ = NAC_Z0              # the nacelle's tail
for s in SIDES:
    for dx in ENG_DX:
        cx = X0 + s * dx
        box_((cx - 1.0, cx + 0.45, ENG_Y - 1.0, ENG_Y + 1.0, NZ - 1.0, NZ), DARK)
        servo = part("servo", (cx - 1.0, cx + 1.0, ENG_Y - 1.0, ENG_Y + 1.0, NZ - 3.0, NZ - 1.0),
                     ([0, 0, 1], [1, 0, 0], [0, 1, 0]), DARK,
                     settings={"default_angle": 0.0, "positive_angle": VEC_LIMIT, "negative_angle": -VEC_LIMIT,
                               "speed": 60.0, "easing": 400.0, "max_torque": 1000000.0,
                               "when_idle": "Return to default angle"})
        NOZZLES[s].append(servo)
        b.box((cx + 1.0, cx + 1.6, ENG_Y - 1.0, ENG_Y + 1.0, NZ - 4.5, NZ - 1.0), DARK, material=MAT)
        b.box((cx - 1.6, cx + 1.6, ENG_Y - 1.4, ENG_Y + 1.4, NZ - 5.1, NZ - 4.5), DARK, material=MAT)
        r_out = 3.0
        z_end = NZ - 10.0
        for (a0, a1, b0, b1) in [(-r_out, r_out, r_out - 0.6, r_out), (-r_out, r_out, -r_out, -r_out + 0.6),
                                 (-r_out, -r_out + 0.6, -r_out + 0.6, r_out - 0.6),
                                 (r_out - 0.6, r_out, -r_out + 0.6, r_out - 0.6)]:
            box_((cx + a0, cx + a1, ENG_Y + b0, ENG_Y + b1, z_end, NZ - 0.4), ENGINE)
        for (fx, fy) in [(1, 1), (1, -1), (-1, 1), (-1, -1)]:
            bx = (cx + fx * (r_out - 0.6) - (1.0 if fx > 0 else 0), cx + fx * (r_out - 0.6) + (0 if fx > 0 else 1.0))
            by = (ENG_Y + fy * (r_out - 0.6) - (1.0 if fy > 0 else 0), ENG_Y + fy * (r_out - 0.6) + (0 if fy > 0 else 1.0))
            b.corner((min(bx), max(bx), min(by), max(by), z_end, NZ - 0.4), (-fx, 0, 0), (0, -fy, 0), AFT, ENGINE,
                     material=MAT)
        # The turbine face: a thick plug filling the can up to the hub, and
        # behind it a steel plate the thrusters push on.
        box_((cx - 2.4, cx + 2.4, ENG_Y - 2.4, ENG_Y + 2.4, NZ - 7.1, NZ - 5.1), "#1a1110")
        b.box((cx - 1.4, cx + 1.4, ENG_Y - 2.4, ENG_Y + 2.4, NZ - 7.2, NZ - 7.1), "#1a1110", material="steel")
        THRUSTERS.append(b.add("thruster", (cx - 1.0, cx + 1.0, ENG_Y - 1.0, ENG_Y + 1.0, NZ - 9.4, NZ - 7.2),
                               ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), ENGINE, material="steel",
                               settings={"thrust": DRY, "ideal": True}))
        BURNERS.append(b.add("thruster", (cx - 1.0, cx + 1.0, ENG_Y - 1.0, ENG_Y + 1.0, NZ - 10.4, NZ - 9.4),
                             ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), ENGINE, material="steel",
                             settings={"thrust": BURN, "ideal": True}))
        LIGHTS_CORE.append(b.add("light_panel", (cx - 1.0, cx + 1.0, ENG_Y - 1.0, ENG_Y + 1.0, NZ - 10.52, NZ - 10.4),
                                 ([1, 0, 0], [0, 0, -1], [0, 1, 0]), "#ffd36a", material=MAT,
                                 settings={"color": "#ffd36a", "brightness": 5.0}))
        # The glow round the thrusters, on the steel plate: four pieces.
        for (x0, x1, y0, y1) in [(-2.4, -1.0, -1.0, 1.0), (1.0, 2.4, -1.0, 1.0), (-1.0, 1.0, 1.0, 2.4),
                                 (-1.0, 1.0, -2.4, -1.0)]:
            LIGHTS_RING.append(b.add("light_panel", (cx + x0, cx + x1, ENG_Y + y0, ENG_Y + y1, NZ - 7.32, NZ - 7.2),
                                     ([1, 0, 0], [0, 0, -1], [0, 1, 0]), "#ff5a14", material=MAT,
                                     settings={"color": "#ff5a14", "brightness": 3.0}))

# ---------------------------------------------------------------------------
# Landing gear: each leg a piston that pulls it up into its well, and a door
# that slides forward under it once it is up.
GEAR_PISTONS, DOOR_PISTONS = [], []


def gear_leg(cx, cz, belly, travel, wheel_d, wheel_w, wheels, steer=False):
    """A leg at (cx, cz) whose piston hangs from `belly`. wheels: the x
    offset of each wheel's middle."""
    p = b.add("piston", (cx - 0.9, cx + 0.9, belly, belly + 1.5, cz - 0.9, cz + 0.9),
              ([1, 0, 0], [0, -1, 0], [0, 0, -1]), GREY, material="steel",
              settings={"current_length": travel, "target_length": 0.0, "max_length": travel,
                        "speed": 1.2, "easing": 2.0, "max_force": 20000000.0,
                        "when_idle": "Return to starting length"})
    GEAR_PISTONS.append(p)
    top = belly
    steer_servo = None
    if steer:
        steer_servo = b.add("servo", (cx - 0.9, cx + 0.9, top - 1.5, top, cz - 0.9, cz + 0.9),
                            ([1, 0, 0], [0, -1, 0], [0, 0, -1]), GREY, material="steel",
                            settings={"default_angle": 0.0, "positive_angle": 30.0, "negative_angle": -30.0,
                                      "speed": 60.0, "easing": 400.0, "max_torque": 1000000.0,
                                      "when_idle": "Return to default angle"})
        top -= 1.5
    axle_y = wheel_d / 2
    b.box((cx - 0.5, cx + 0.5, axle_y + 0.6, top, cz - 0.5, cz + 0.5), METAL, material="steel")
    xs = [cx + o for o in wheels]
    lo = min(xs) + wheel_w / 2
    hi = max(xs) - wheel_w / 2
    b.box((lo, hi, axle_y - 0.6, axle_y + 0.6, cz - 0.6, cz + 0.6), METAL, material="steel")
    for x in xs:
        # The alloy, as everywhere else: for its weight twenty times as
        # strong as aluminium, so a bump on the runway or the gear coming
        # down with a thump doesn't shatter them (as it did aluminium ones).
        part("wheel", (x - wheel_w / 2, x + wheel_w / 2, 0.0, wheel_d, cz - wheel_d / 2, cz + wheel_d / 2),
             IDENT, "#151515", settings={"free_spinning": True, "friction": 20.0})
    return p, steer_servo


def door(x0, x1, floor, pocket_z0, pocket_z1, travel):
    """A door waiting in a pocket inside the floor at `floor`, aft of its
    well, and the piston behind it that slides it forward by `travel`."""
    d = box_((x0 + 0.05, x1 - 0.05, floor + WALL + 0.05, floor + WALL + 0.45, pocket_z0 + 0.05, pocket_z1 - 0.05), DARK)
    cx = (x0 + x1) / 2
    p = b.add("piston", (cx - 0.7, cx + 0.7, floor + WALL + 0.05, floor + WALL + 0.95, pocket_z0 - 1.95, pocket_z0 + 0.05),
              ([1, 0, 0], [0, 0, 1], [0, -1, 0]), GREY, material=MAT,
              settings={"current_length": 0.0, "target_length": travel, "max_length": travel,
                        "speed": 1.6, "easing": 3.0, "max_force": 500000.0,
                        "when_idle": "Return to starting length"})
    DOOR_PISTONS.append(p)
    box_((cx - 0.7, cx + 0.7, floor + WALL, floor + WALL + 1.0, pocket_z0 - 2.5, pocket_z0 - 1.95), DARK)
    return d


MAIN_TRAVEL = 7.5
# The wheels are clear of the pillar each piston hangs from, so they can
# rise past it into the well.
# The nose leg swings aft on a hinge servo into its well, behind two doors.
NOSE_GEAR = build_kit.nose_gear(
    b, x0=X0, z_hinge=NOSE_GEAR_Z, y_hinge=NG_HINGE_Y, wheel_d=NW_D, wheel_w=NW_W, wheel_dx=NW_DX, belly=BELLY,
    roof=NG_ROOF, well_w=NG_W, fold=1, hinge_size=NG_HS, steer_size=1.8, skin=WALL, material="steel",
    leg_color=METAL, servo_color=GREY, door_color=SKIN, wheel_material=MAT, steer_torque=1000000.0,
    well_material=MAT)
assert abs(NOSE_GEAR["well"][2] - NOSE_WELL[0]) < 0.02 and abs(NOSE_GEAR["well"][3] - NOSE_WELL[1]) < 0.02, \
    (NOSE_GEAR["well"], NOSE_WELL)
NOSE_STEER = NOSE_GEAR["steer"]
for s in SIDES:
    cx = X0 + s * MAIN_DX
    gear_leg(cx, MAIN_Z, NAC_Y0, MAIN_TRAVEL, 4.8, 1.8, [-1.9, 1.9])
    box_((cx - 0.9, cx + 0.9, NAC_Y0 + 1.5, NAC_Y1 - WALL, MAIN_Z - 0.9, MAIN_Z + 0.9), DARK)
    x0, x1, z0, z1 = MAIN_WELL
    xa, xb = sorted((X0 + s * x0, X0 + s * x1))
    door(xa, xb, NAC_Y0, MAIN_POCKET[2], MAIN_POCKET[3], z1 - z0)

# Boarding ladder on the left against the side of the cockpit, from near
# the ground up to the cockpit floor, beside the pilot's seat: from its top
# the seat is in reach. It folds away once the engines run or the gear is up.
LADDER = part("ladder", side_box(1, FW, FW + 0.25, 1.0, 21.0, 186.0, 191.0), ([0, 0, -1], [0, 1, 0], [1, 0, 0]),
              METAL)

# ---------------------------------------------------------------------------
# Weapons bays: each has two doors along its outer edges, hinged there and
# swinging down; the bombs and missiles hang inside on reload gates.
BAY_DOORS = {name: [] for name in BAYS}


def bay_door(name, s):
    z0, z1 = BAYS[name]
    across = (-s, 0, 0)                  # from the hinge in toward the middle
    x_axis = cross(list(across), [0, 1, 0])
    a, c = sorted((X0 + s * BAY_DX, X0 + s * (BAY_DX - 1.0)))
    servo = part("door_hinge_servo", (a, c, BELLY, BELLY + 1.0, z0 + 0.05, z1 - 0.05),
                 (x_axis, list(across), [0, 1, 0]), DARK,
                 settings={"default_angle": 0.0, "positive_angle": -100.0, "negative_angle": 0.0,
                           "speed": 360.0, "easing": 3000.0, "max_torque": 1000000.0,
                           "when_idle": "Return to default angle"})
    BAY_DOORS[name].append(servo)
    a, c = sorted((X0 + s * (BAY_DX - 1.0), X0 + s * 0.05))
    box_((a, c, BELLY, BELLY + 0.4, z0 + 0.05, z1 - 0.05), SKIN)


for name in BAYS:
    for s in SIDES:
        bay_door(name, s)

BOMBS = []       # (bay, gate, explosive, fuse gate, seeker)


def bomb(name, cx):
    """A big bomb hanging nose forward on a gate under the bay's roof: a
    plastic casing with a steel nose, the charge and the impact detector
    inside, and a seeker behind the detector that steers it once let go."""
    z0_bay, z1_bay = BAYS[name]
    dia, nose, body, tail = 4.0, 6.0, 15.0, 4.0
    ceiling = 19.0
    top = ceiling - 0.25
    r = dia / 2
    y0, y1 = top - dia, top
    yc = (y0 + y1) / 2
    z0 = z0_bay + 1.5
    zb0, zb1 = z0 + tail, z0 + tail + body
    q = dia * 0.34
    exp = b.add("explosive_block", (cx - q, cx + q, yc - q, yc + q, zb0 + 1.0, zb1 - 3.5), IDENT, BOMB_C,
                material="plastic", settings={"blast_radius": BOMB_RADIUS})
    det = b.add("impact_detector", (cx - 0.5, cx + 0.5, yc - 0.5, yc + 0.5, zb1 - 1.25, zb1 - 0.25), IDENT,
                BOMB_C, material="plastic", settings={"threshold": 30.0, "pulse": 0.2})
    seek = b.add("seeker", (cx - 0.5, cx + 0.5, yc - 0.5, yc + 0.5, zb1 - 2.25, zb1 - 1.25),
                 ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), DARK, material="plastic", settings=dict(BOMB_SEEK))
    fuse = b.add("boolean_gate", (cx - 0.5, cx + 0.5, yc - 0.25, yc + 0.25, zb1 - 3.25, zb1 - 2.25), IDENT, DARK,
                 material="plastic", settings={"operation": "OR", "seconds": 1.0, "visible_after_spawn": True},
                 links={"a": {"part": det, "output": "triggered"}, "b": {"part": seek, "output": "near"}})
    b.along("cylinder", (cx - r, cx + r, y0, y1, zb0, zb1), FWD, BOMB_C, material="plastic")
    b.along("cone", (cx - r, cx + r, y0, y1, zb1, zb1 + nose), FWD, BOMB_NOSE, material="steel")
    b.along("cone", (cx - r, cx + r, y0, y1, z0, zb0), AFT, BOMB_C, material="plastic")
    t = 0.05
    b.box((cx - r, cx + r, yc - t, yc + t, z0, zb0), BOMB_C, material="plastic")
    b.box((cx - t, cx + t, y0, y1, z0, zb0), BOMB_C, material="plastic")
    zm = (zb0 + zb1) / 2
    rack = b.add("reload_gate", (cx - 1.0, cx + 1.0, top, ceiling, zm - 4.0, zm + 4.0),
                 ([1, 0, 0], [0, -1, 0], [0, 0, -1]), METAL, material="aluminum",
                 settings={"reload_time": BOMB_RELOAD, "reloads": 0.0, "safe_time": BOMB_SAFE, "push_speed": 3.0})
    BOMBS.append((name, rack, exp, fuse, seek))


BOMB_FIRST = len(b.parts)
for name in ("front", "middle"):
    for s in SIDES:
        bomb(name, X0 + s * 3.0)
BOMB_LAST = len(b.parts)

MISSILES = []    # (gate, rocket, fuse gate, explosive, seeker)


def missile(cx, z, push):
    """An air-to-air missile on a gate under the aft bay's roof, as the
    J-27's: a solid rocket, a seeker, the contact fuse and the warhead."""
    d = 1.2
    rail = 19.0 - 0.25
    y0, y1 = rail - d, rail
    yc = (y0 + y1) / 2
    rocket = b.add("solid_rocket", (cx - d / 2, cx + d / 2, y0, y1, z, z + 7.0),
                   ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), WHITE, material="aluminum",
                   settings={"thrust": 0.0, "burn_time": 8.0, "ideal": False})
    b.along("cylinder", (cx - d / 2, cx + d / 2, y0, y1, z + 7.0, z + 12.0), FWD, WHITE, material="aluminum")
    det = b.add("impact_detector", (cx - 0.45, cx + 0.45, yc - 0.45, yc + 0.45, z + 12.0, z + 12.9),
                IDENT, RED, material="aluminum", settings={"threshold": 40.0, "pulse": 0.2})
    seek = b.add("seeker", (cx - 0.45, cx + 0.45, yc - 0.45, yc + 0.45, z + 11.1, z + 12.0),
                 ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), DARK, material="aluminum", settings=dict(MISSILE_SEEK))
    fuse = b.add("boolean_gate", (cx - 0.45, cx + 0.45, yc - 0.25, yc + 0.25, z + 10.2, z + 11.1), IDENT, DARK,
                 material="aluminum", settings={"operation": "OR", "seconds": 1.0, "visible_after_spawn": True},
                 links={"a": {"part": det, "output": "triggered"}, "b": {"part": seek, "output": "near"}})
    b.along("cylinder", (cx - d / 2, cx + d / 2, y0, y1, z + 12.0, z + 13.4), FWD, RED, material="aluminum")
    exp = b.add("explosive_block", (cx - d / 2, cx + d / 2, y0, y1, z + 13.4, z + 16.0), IDENT, WHITE,
                material="aluminum", settings={"blast_radius": MISSILE_BLAST})
    b.along("cone", (cx - d / 2, cx + d / 2, y0, y1, z + 16.0, z + 19.0), FWD, WHITE, material="aluminum")
    for (zf, span, chord) in [(z, 0.7, 2.2), (z + 13.6, 0.5, 1.5)]:
        for (ux, uy) in [(1, 0), (-1, 0), (0, -1)]:
            if ux:
                xa = cx + ux * d / 2
                fb = (min(xa, xa + ux * span), max(xa, xa + ux * span), yc - 0.05, yc + 0.05, zf, zf + chord)
            else:
                ya = yc + uy * d / 2
                fb = (cx - 0.05, cx + 0.05, min(ya, ya + uy * span), max(ya, ya + uy * span), zf, zf + chord)
            b.tri_panel(fb, (ux, uy, 0), FWD, WHITE, material="aluminum")
    rack = b.add("reload_gate", (cx - 0.3, cx + 0.3, rail, 19.0, z + 5.0, z + 13.0),
                 ([1, 0, 0], [0, -1, 0], [0, 0, -1]), METAL, material="aluminum",
                 settings={"reload_time": MISSILE_RELOAD, "reloads": 0.0, "safe_time": MISSILE_SAFE,
                           "push_speed": push})
    MISSILES.append((rack, rocket, fuse, exp, seek))


MISSILE_FIRST = len(b.parts)
for s in SIDES:
    missile(X0 + s * 2.0, BAYS["aft"][0] + 3.0, 10.0)
    missile(X0 + s * 5.2, BAYS["aft"][0] + 3.0, 15.0)
MISSILE_LAST = len(b.parts)

# ---------------------------------------------------------------------------
# Sensors in the spine, the height finder under the belly behind the nose
# gear, and the two radars in the nose.
SENS_Z = 150.0           # under the spine beam
ATT = part("attitude_sensor", (X0 - 0.5, X0 + 0.5, DECK - 3.5, DECK - 2.5, SENS_Z, SENS_Z + 1.0), ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), DARK)
SPEED = part("speed_sensor", (X0 - 0.5, X0 + 0.5, DECK - 3.5, DECK - 2.5, SENS_Z + 2.0, SENS_Z + 3.0), ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), DARK)
DIST = part("distance_sensor", (X0 - 0.5, X0 + 0.5, BELLY, BELLY + 0.5, 190.0, 191.0),
            ([1, 0, 0], [0, 0, -1], [0, 1, 0]), DARK, settings={"range": 3000.0})
AIR_RADAR = part("seeker", (X0 - 0.5, X0 + 0.5, 19.0, 20.0, 197.0, 198.0), ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), DARK,
                 settings=dict(MISSILE_SEEK, steer="Never", turn_g=0.0, delay=0.0, fuse=0.0, spread=False))
GROUND_RADAR = part("seeker", (X0 - 0.5, X0 + 0.5, 17.0, 18.0, 197.0, 198.0), ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), DARK,
                    settings=dict(BOMB_SEEK, steer="Never", turn_g=0.0, delay=0.0, fuse=0.0, spread=False,
                                  cone=60.0, range=12000.0))
if MK2:
    # The radar (it cues the seekers when nothing is in their own sight)
    # under the two lock-box radars in the nose; the ECM pod in the tail
    # cone; flares and chaff under the tail, the tubes down.
    arms = Arsenal(b, logic, gate, bgate, pad, key, material=MAT, white=WHITE, red=RED, dark=DARK, metal=METAL)
    arms.radar((X0 - 0.5, X0 + 0.5, 15.0, 16.0, 197.0, 198.0), MK2_RADAR, color=DARK)
    arms.ecm((X0 - 0.5, X0 + 0.5, DECK - 3.5, DECK - 2.5, 108.0, 109.0), burst=MK2_ECM[0], cooldown=MK2_ECM[1])
    for s in SIDES:
        arms.dispenser(side_box(s, 1.0, 2.5, BELLY, BELLY + 1.0, 74.0, 76.0), "Flares", load=60.0)
        arms.dispenser(side_box(s, 3.0, 4.5, BELLY, BELLY + 1.0, 74.0, 76.0), "Chaff", load=60.0)
    arms.missiles = list(MISSILES)
    arms.bombs = [(rack, fuse, exp, seek) for (name, rack, exp, fuse, seek) in BOMBS]

# ---------------------------------------------------------------------------
# A weigh-in (overlaps counted twice), for the gear's place and for tuning.
FILL = {"wedge": 0.5, "corner_wedge": 1 / 6, "cylinder": 0.785, "cone": 0.262, "half_cylinder": 0.785,
        "half_cone": 0.262, "half_frustum": 0.458, "rounded_wedge": 0.524, "convex_curve": 0.785,
        "aero_panel_triangle": 0.5, "aero_panel_triangle_dragless": 0.5, "servo": 0.5, "door_hinge_servo": 0.5,
        "piston": 0.5, "wheel": 0.5, "light_panel": 0.5, "impact_detector": 0.4, "explosive_block": 0.8,
        "reload_gate": 0.8, "ladder": 0.3, "seat": 0.4, "ejection_seat": 0.4, "attitude_sensor": 0.3, "speed_sensor": 0.3,
        "distance_sensor": 0.3, "seeker": 0.4, "thruster": 0.4, "solid_rocket": 0.5, "radar": 0.45,
        "countermeasures": 0.6, "ecm_pod": 0.5}
LOGIC = {"gamepad_input", "input_block", "number_gate", "boolean_gate", "pid_controller", "pwm_generator",
         "camera", "mouse_click", "hud_indicator"}
DENSITY = {MAT: DENSITY_ALLOY, "aluminum": 2700.0, "steel": 7850.0, "plastic": 1050.0}


def weigh(parts):
    mass = mx = my = mz = 0.0
    area = az = 0.0
    for p_ in parts:
        if p_["type"] in LOGIC:
            continue
        sx, sy, sz = p_["size"]
        m = sx * sy * sz / 64.0 * FILL.get(p_["type"], 1.0) * DENSITY.get(p_["material"], 1000.0)
        mass += m
        mx += m * p_["pos"][0]
        my += m * p_["pos"][1]
        mz += m * p_["pos"][2]
        if p_["type"].startswith("aero_panel") and abs(p_["y_axis"][1]) > 0.5:
            a = sx * sz / 16.0 * (0.5 if "triangle" in p_["type"] else 1.0)
            area += a
            az += a * p_["pos"][2]
    return mass, (mx / mass, my / mass, mz / mass), (az / area if area else 0.0), area


AIR_MASS, AIR_CG, LIFT_Z, AREA = weigh(b.parts)
_mm = weigh([p_ for p_ in b.parts[MISSILE_FIRST:MISSILE_LAST]
             if p_["material"] == "aluminum" and p_["type"] != "reload_gate"])[0] / 4.0
MISSILE_THRUST = round(MISSILE_G * 9.81 * _mm, -2)
for m_ in MISSILES:
    b.parts[m_[1]]["settings"]["thrust"] = MISSILE_THRUST
_bomb_mass = weigh([p_ for p_ in b.parts[BOMB_FIRST:BOMB_LAST] if p_["type"] != "reload_gate"])[0] / 4.0
# The nozzles' resting tilt: the angle from the thrusters up to the centre
# of mass, loaded (the bombs hang a little below it, so it rises a little as
# they go; near enough).
_thrust_z = NZ - 8.3
NOZ_TRIM = NOZ_TRIM_SIGN * math.degrees(math.atan2(AIR_CG[1] - ENG_Y, AIR_CG[2] - _thrust_z))

# ---------------------------------------------------------------------------
# Controls. Each reads the controller and its keyboard twin together.
pad_pitch = pad("Left stick Y (up +)", curve=1.6, deadzone=0.1)
key_pitch = key("W", second="S")
pitch_in = gate("Add", V(pad_pitch), V(key_pitch))
pad_roll = pad("Left stick X (right +)", curve=1.6, deadzone=0.1)
key_roll = key("D", second="A")
roll_in = gate("Add", V(pad_roll), V(key_roll))
pad_yaw = pad("D-pad right", second="D-pad left")
key_yaw = key("X", second="Z")
yaw_in = gate("Add", V(pad_yaw), V(key_yaw))

# Throttle: the right trigger, M for cruise, K for full power. Once that is
# all the way in, the left trigger (or Shift) lights the afterburners on top.
pad_rt = pad("RT / R2 trigger", deadzone=0.05)
key_k = key("K")
key_m = key("M", mode="Toggle")
cruise = gate("Multiply", V(key_m), value=0.55)
t1 = gate("Max", V(pad_rt), R(cruise))
throttle = gate("Max", R(t1), V(key_k))
engines_on = gate("Compare", R(throttle), value=0.02)
full_power = gate("Compare", R(throttle), value=0.97)
pad_lt = pad("LT / L2 trigger", deadzone=0.05)
key_shift = key("Shift")
burn_ask = gate("Max", V(pad_lt), V(key_shift))
burn_wanted = gate("Multiply", R(burn_ask), T(full_power))
# The afterburners give no more than the push that keeps the bomber under
# A_MAX along its path, and ease off in the last few m/s short of
# TOP_SPEED. They light up and die away over a second or two.
top_k = gate("Constant", value=TOP_SPEED + 2.0)
top_room = gate("Subtract", R(top_k), (SPEED, "speed"))
top_share = gate("Multiply", R(top_room), value=1.0 / 6.0)
top_cap = gate("Clamp", R(top_share), value=1.0)
burn_target = gate("Min", R(burn_wanted), R(top_cap))
dvdt = logic("pid_controller", {"kp": 0.0, "ki": 0.0, "kd": -1.0, "output_min": -5000.0, "output_max": 5000.0},
             {"measurement": (SPEED, "speed")})
dv_s = lag(O(dvdt), 20.0, -5000.0, 5000.0)
a_over = gate("Subtract", O(dv_s), value=A_MAX)
a_over = gate("Max", R(a_over), value=0.0)
a_cut = gate("Multiply", R(a_over), value=0.5)
burn_set = gate("Subtract", R(burn_target), R(a_cut))
burn = lag(R(burn_set), 0.8)
burning = gate("Compare", O(burn), value=0.002)

# Gain schedule: the faster it goes, the less surface a turn takes: commands
# scaled by 120 m/s / speed, up to 1.3, and past 250 m/s by 30000 / speed
# squared, so the surfaces' push stays about the same.
v2 = gate("Multiply", (SPEED, "speed"), (SPEED, "speed"))
v_sched = gate("Max", (SPEED, "speed"), value=92.3)
k_const = gate("Constant", value=120.0)
sched_slow = gate("Divide", R(k_const), R(v_sched))
v2_sched = gate("Max", R(v2), value=1.0)
k2_const = gate("Constant", value=30000.0)
sched_fast = gate("Divide", R(k2_const), R(v2_sched))
sched = gate("Min", R(sched_slow), R(sched_fast))
# Below about 25 m/s the stability system lets go and the sticks move the
# surfaces straight; it takes over fully by 55 m/s.
v_over = gate("Subtract", (SPEED, "speed"), value=25.0)
v_share = gate("Multiply", R(v_over), value=1.0 / 30.0)
fade = gate("Clamp", R(v_share), value=1.0)
one = gate("Constant", value=1.0)
unfade = gate("Subtract", R(one), R(fade))


def stability_axis(stick, rate_per_unit, measured, pid_settings, direct_gain, schedule=None):
    """A rate-command, attitude-hold loop for one axis, with the stick moving
    the surfaces straight at low speed. Returns the command, in degrees."""
    if schedule is None:
        schedule = sched
    if isinstance(rate_per_unit, int):
        cmd = gate("Multiply", R(stick), R(rate_per_unit))
    else:
        cmd = gate("Multiply", R(stick), value=rate_per_unit)
    err = gate("Subtract", R(cmd), measured)
    err_f = gate("Multiply", R(err), R(fade))
    setpoint = gate("Add", measured, R(err_f))
    pid = logic("pid_controller", pid_settings, {"setpoint": R(setpoint), "measurement": measured})
    flying = gate("Multiply", O(pid), R(schedule))
    direct = gate("Multiply", R(stick), value=direct_gain)
    direct_f = gate("Multiply", R(direct), R(unfade))
    return gate("Add", R(flying), R(direct_f))


# Pitch: the stick asks for a pitch rate (16 degrees a second, or no more
# than 4 g when fast); let go and the attitude holds.
v_floor = gate("Max", (SPEED, "speed"), value=60.0)
g_cap = gate("Constant", value=4.0 * 9.81 * 57.2958)
g_rate = gate("Divide", R(g_cap), R(v_floor))
pitch_rate = gate("Min", R(g_rate), value=16.0)
P_ = stability_axis(pitch_in, pitch_rate, (ATT, "pitch_rate"),
                    {"kp": 1.1, "ki": 0.9, "kd": 0.0, "output_min": -28.0, "output_max": 28.0}, 25.0)
# Roll: 70 degrees a second, or 20000 / speed when fast. A steady roll
# rate takes a deflection that falls as 1 / speed (the surfaces' push grows
# as speed squared but so does the air's resistance to rolling, as speed),
# so roll keeps the slow schedule all the way up.
roll_cap = gate("Constant", value=20000.0)
roll_fast = gate("Divide", R(roll_cap), R(v_floor))
roll_rate = gate("Min", R(roll_fast), value=70.0)
R_ = stability_axis(roll_in, roll_rate, (ATT, "roll_rate"),
                    {"kp": 0.35, "ki": 0.15, "kd": 0.0, "output_min": -40.0, "output_max": 40.0}, 30.0,
                    schedule=sched_slow)
# Yaw: the D-pad asks for a yaw rate; the rudder also damps any wagging.
side_cap = gate("Constant", value=1.5 * 9.81 * 57.2958)
side_rate = gate("Divide", R(side_cap), R(v_floor))
yaw_rate = gate("Min", R(side_rate), value=10.0)
Y_ = stability_axis(yaw_in, yaw_rate, (ATT, "yaw_rate"),
                    {"kp": 1.2, "ki": 0.0, "kd": 0.0, "output_min": -30.0, "output_max": 30.0}, 25.0)

# Wings: V on the keyboard or LB on the controller sweeps them back and
# forth. Past SWEEP_SPEED they stay back whatever it says.
key_v = key("V", mode="Toggle")
pad_lb = pad("LB / L1", mode="Toggle")
sweep_ask = bgate("XOR", P(key_v), P(pad_lb))
too_fast = gate("Compare", (SPEED, "speed"), value=SWEEP_SPEED)
sweep = bgate("OR", (sweep_ask, "result"), T(too_fast))
for s in SIDES:
    b.link(PIVOTS[s], "go_positive", sweep, "result")
spread = bgate("NOT", (sweep, "result"))

# Landing gear: up by itself climbing past GEAR_UP_AT m above the ground,
# down by itself sinking below GEAR_DOWN_AT. D-pad up (or G) also raises or
# lowers it any time off the ground, until the next time it climbs or sinks
# past those heights. The doors close after it is in, and open before it
# comes down.
pad_gear = pad("D-pad up")
key_gear = key("G")
gear_press = bgate("OR", P(pad_gear), P(key_gear))
tap = bgate("Timer", (gear_press, "result"), seconds=0.15)
airborne = gate("Compare", (DIST, "distance"), value=6.0)
high = gate("Compare", (DIST, "distance"), value=GEAR_UP_AT)
not_low = gate("Compare", (DIST, "distance"), value=GEAR_DOWN_AT)
low = bgate("NOT", T(not_low))
climbed_past = bgate("Timer", T(high), seconds=0.15)
sank_past = bgate("Timer", (low, "result"), seconds=0.15)
gear_up = bgate("Latch")
up_fresh = bgate("Timer", (gear_up, "result"), seconds=0.4)
gear_down_now = bgate("NOT", (gear_up, "result"))
down_fresh = bgate("Timer", (gear_down_now, "result"), seconds=0.4)
can_raise = bgate("AND", (gear_down_now, "result"), T(airborne))
can_raise2 = bgate("AND", (can_raise, "result"), (bgate("NOT", (down_fresh, "result")), "result"))
go_up = bgate("AND", (tap, "result"), (can_raise2, "result"))
can_lower = bgate("AND", (gear_up, "result"), (bgate("NOT", (up_fresh, "result")), "result"))
go_down = bgate("AND", (tap, "result"), (can_lower, "result"))
raise_gear = bgate("OR", (go_up, "result"), (climbed_past, "result"))
lower_gear = bgate("OR", (go_down, "result"), (sank_past, "result"))
b.link(gear_up, "a", raise_gear, "result")
b.link(gear_up, "b", lower_gear, "result")
been_up = bgate("Latch", (gear_up, "result"))
closing_wait = bgate("Timer", (gear_up, "result"), seconds=7.0)
not_closing_wait = bgate("NOT", (closing_wait, "result"))
doors_shut = bgate("AND", (gear_up, "result"), (not_closing_wait, "result"))
gear_down_wanted = bgate("NOT", (gear_up, "result"))
opening_wait = bgate("Timer", (gear_down_wanted, "result"), seconds=2.2)
hold_up = bgate("AND", (opening_wait, "result"), (been_up, "result"))
retract = bgate("OR", (gear_up, "result"), (hold_up, "result"))
for p in GEAR_PISTONS:
    b.link(p, "extend", retract, "result")
for p in DOOR_PISTONS:
    b.link(p, "extend", doors_shut, "result")
NOSE_GATES = build_kit.nose_gear_logic(b, logic, NOSE_GEAR, (gear_up, "result"))

# Air brake: D-pad down (or Q) opens the outer surfaces both ways, and the
# inner ones too with the wings spread; less when fast.
pad_brake = pad("D-pad down")
key_brake = key("Q")
brake_on = bgate("OR", P(pad_brake), P(key_brake))
brake_full = gate("Multiply", (brake_on, "result"), value=55.0)
brake_v2 = gate("Max", R(v2), value=22500.0)
brake_k = gate("Constant", value=22500.0)
brake_share = gate("Divide", R(brake_k), R(brake_v2))
brake = gate("Multiply", R(brake_full), R(brake_share))
brake_in = gate("Multiply", R(brake), (spread, "result"))

# Flaps: with the gear down, the wings spread and below 110 m/s (less up to
# 150), the inner surfaces droop.
v_room = gate("Multiply", (SPEED, "speed"), value=-1.0 / 40.0)
v_room = gate("Add", R(v_room), value=150.0 / 40.0)
v_room = gate("Clamp", R(v_room), value=1.0)
droop = gate("Multiply", R(v_room), (gear_down_now, "result"))
droop = gate("Multiply", R(droop), value=FLAP_DROOP)

# Mixing. A positive deflection lifts the trailing edge (the top panel
# opens); a negative one drops it (the bottom panel opens). Stick back lifts
# the trailing edges; stick right lifts the right side's and drops the
# left's. The inner surfaces lie still once the wings are swept (they slide
# in under the gloves).
half_r = gate("Multiply", R(R_), value=0.5)
p_in = gate("Subtract", R(P_), R(droop))
p_out = gate("Multiply", R(P_), value=0.4)
deflection = {
    (-1, "inner"): gate("Add", R(p_in), R(half_r)),
    (1, "inner"): gate("Subtract", R(p_in), R(half_r)),
    (-1, "outer"): gate("Add", R(p_out), R(R_)),
    (1, "outer"): gate("Subtract", R(p_out), R(R_)),
}
for key_, dsrc in list(deflection.items()):
    s, name = key_
    if name == "inner":
        dsrc = gate("Multiply", R(dsrc), (spread, "result"))
    br = brake_in if name == "inner" else brake
    neg_d = gate("Multiply", R(dsrc), value=-1.0)
    up_only = gate("Max", R(dsrc), value=0.0)
    down_only = gate("Max", R(neg_d), value=0.0)
    top_g = gate("Add", R(up_only), R(br))
    bottom_g = gate("Add", R(down_only), R(br))
    top_g = gate("Multiply", R(top_g), value=-1.0)       # positive turns both leaves inward
    bottom_g = gate("Multiply", R(bottom_g), value=-1.0)
    b.link(SURFACES[(s, name, "top")], "angle", top_g, "result")
    b.link(SURFACES[(s, name, "bottom")], "angle", bottom_g, "result")
# The tailplanes: both together for pitch, each against the other for roll.
st_p = gate("Multiply", R(P_), value=0.8 * STAB_SIGN)
st_r = gate("Multiply", R(R_), value=0.4 * STAB_SIGN)
for s in SIDES:
    cmd = gate("Add" if s < 0 else "Subtract", R(st_p), R(st_r))
    cmd = sym_clamp(cmd, STAB_LIMIT)
    # The two servos face opposite ways, so the same angle turns them
    # opposite ways round the span: one is flipped.
    if s < 0:
        cmd = gate("Multiply", R(cmd), value=-1.0)
    b.link(STABS[s], "angle", cmd, "result")
b.link(RUDDER, "angle", Y_, "result")
# Thrust vectoring: the pitch command swivels all four nozzles, the roll
# command each side against the other; less with the afterburners lit (the
# push they turn is that much bigger).
burn_ratio = gate("Multiply", O(burn), value=BURN / DRY)
thrust_ratio = gate("Add", R(burn_ratio), value=1.0)
vec_p = gate("Multiply", R(P_), value=0.7)
vec_r = gate("Multiply", R(R_), value=0.4)
# The afterburners' share of the push tips the nozzles to NOZ_TRIM: dry, the
# engines' small nose-up push helps the bomber rotate on the runway; with
# the afterburners' many times greater push it would take more tail than
# there is at speed, so then it goes through the centre of mass.
burn_share = gate("Divide", R(burn_ratio), R(thrust_ratio))
trim_now = gate("Multiply", R(burn_share), value=NOZ_TRIM)
for s in SIDES:
    v_side = gate("Subtract" if s > 0 else "Add", R(vec_p), R(vec_r))
    v_side = gate("Divide", R(v_side), R(thrust_ratio))
    v_side = gate("Add", R(v_side), R(trim_now))
    v_side = sym_clamp(v_side, VEC_LIMIT)
    for n in NOZZLES[s]:
        b.link(n, "angle", v_side, "result")
# Nose wheel steering from the yaw input and the roll stick, fully up to
# 15 m/s; by 40 m/s only the rudder pedals (the yaw input) still steer it,
# 6 degrees at most, as on a real jet: with no steering at all past 40 m/s
# the heading wandered a few degrees on the takeoff roll, and with wings that
# reach almost to the edges of a 45 m runway that put a tip on the ground.
steer_in = gate("Add", R(roll_in), R(yaw_in))
v_left = gate("Subtract", (SPEED, "speed"), value=40.0)
v_left_neg = gate("Multiply", R(v_left), value=-1.0 / 25.0)
steer_share = gate("Clamp", R(v_left_neg), value=1.0)
steer_scaled = gate("Multiply", R(steer_in), R(steer_share))
pedal_share = gate("Add", (gate("Multiply", R(steer_share), value=-0.2), "result"), value=0.2)
pedal = gate("Multiply", R(yaw_in), R(pedal_share))
steer_all = gate("Add", R(steer_scaled), R(pedal))
# (The stick and the rudder together ask for twice the angle: held to 30
# degrees, as past that the wheel skids and the plane hardly turns.)
steer_lim = gate("Min", (gate("Max", R(steer_all), value=-1.0), "result"), value=1.0)
steer = gate("Multiply", R(steer_lim), value=30.0)
b.link(NOSE_STEER, "angle", steer, "result")
# Reverse thrust, for taxiing: RB (or N) on the ground pushes it back gently.
pad_rb = pad("RB / R1")
key_n = key("N")
rev_ask = bgate("OR", P(pad_rb), P(key_n))
rev_high = gate("Compare", (DIST, "distance"), value=6.0)
rev_low = bgate("NOT", T(rev_high))
reversing = bgate("AND", (rev_ask, "result"), (rev_low, "result"))
not_reversing = bgate("NOT", (reversing, "result"))
fwd_part = gate("Multiply", R(throttle), (not_reversing, "result"))
rev_part = gate("Multiply", (reversing, "result"), value=-REVERSE)
engine_throttle = gate("Add", R(fwd_part), R(rev_part))
engine_run = bgate("OR", T(engines_on), (reversing, "result"))
for t in THRUSTERS:
    b.link(t, "throttle", engine_throttle, "result")
    b.link(t, "on", engine_run, "result")
for t in BURNERS:
    b.link(t, "throttle", burn, "output")
    b.link(t, "on", burning, "is_true")
# The glow: orange with the throttle, turning yellow and then white-blue at
# the core as the afterburners come in.
ring_r = gate("Multiply", R(throttle), value=255.0)
ring_g_dry = gate("Multiply", R(throttle), value=80.0)
ring_g_wet = gate("Multiply", O(burn), value=120.0)
ring_g = gate("Add", R(ring_g_dry), R(ring_g_wet))
ring_b = gate("Multiply", O(burn), value=40.0)
core_g_dry = gate("Multiply", R(throttle), value=200.0)
core_g_wet = gate("Multiply", O(burn), value=55.0)
core_g = gate("Add", R(core_g_dry), R(core_g_wet))
core_b = gate("Multiply", O(burn), value=255.0)
for l in LIGHTS_RING:
    b.link(l, "on", engines_on, "is_true")
    b.link(l, "red", ring_r, "result")
    b.link(l, "green", ring_g, "result")
    b.link(l, "blue", ring_b, "result")
for l in LIGHTS_CORE:
    b.link(l, "on", engines_on, "is_true")
    b.link(l, "red", ring_r, "result")
    b.link(l, "green", core_g, "result")
    b.link(l, "blue", core_b, "result")
beacon = logic("pwm_generator", {"frequency": 1.0, "duty": 12.0})
b.link(BEACON, "on", beacon, "output")

# ---------------------------------------------------------------------------
# Weapons. Every weapon waits behind its bay's doors: a press opens them,
# lets go a moment later, and they close again behind it.
def pulse_after(shot, seconds):
    """On for a moment, `seconds` after `shot` comes on."""
    longer = bgate("Timer", (shot, "result"), seconds=seconds + 0.05)
    shorter = bgate("Timer", (shot, "result"), seconds=seconds)
    return bgate("AND", (longer, "result"), (bgate("NOT", (shorter, "result")), "result"))


def one_tick(signal):
    """On for a single physics tick when `signal` comes on: a timer shorter
    than a tick. A longer pulse would let a one-at-a-time shot go on to the
    next rack as soon as the first one is empty."""
    return bgate("Timer", (signal, "result"), seconds=0.001)


def first_loaded(shot, racks):
    """Each shot goes to the first loaded rack in the list. Returns each
    rack's fire signal."""
    fires = []
    taken = None
    for rack in racks:
        fire = bgate("AND", (shot, "result"), (rack, "loaded"))
        if taken is not None:
            fire = bgate("AND", (fire, "result"), (bgate("NOT", (taken, "result")), "result"))
            taken = bgate("OR", (taken, "result"), (rack, "loaded"))
        else:
            taken = bgate("OR", (rack, "loaded"))
        fires.append(fire)
    return fires


if not MK2:
    # Bombs: Y (or 1) drops the next one, front bay first; X (or 2) drops every
    # loaded bomb at once. Only BOMB_FLOOR m or more above the ground, where
    # their blast can't reach the bomber. The bomb bays' doors open with the
    # press; the bombs go 0.5 s later; the doors close 2.5 s after that.
    bombs_ok = gate("Compare", (DIST, "distance"), value=BOMB_FLOOR)
    pad_y = pad("Y / Triangle", mode="Pulse")
    key_1 = key("1", mode="Pulse")
    one_ask = bgate("OR", P(pad_y), P(key_1))
    one_ask = bgate("AND", (one_ask, "result"), T(bombs_ok))
    pad_x = pad("X / Square", mode="Pulse")
    key_2 = key("2", mode="Pulse")
    all_ask = bgate("OR", P(pad_x), P(key_2))
    all_ask = bgate("AND", (all_ask, "result"), T(bombs_ok))
    any_ask = bgate("OR", (one_ask, "result"), (all_ask, "result"))
    bomb_doors = bgate("Timer", (any_ask, "result"), seconds=3.0)
    one_go = one_tick(pulse_after(one_ask, 0.5))
    all_go = pulse_after(all_ask, 0.5)
    order = [m for m in BOMBS]
    for (name, rack, exp, fuse, seek), fire in zip(order, first_loaded(one_go, [m[1] for m in order])):
        go = bgate("OR", (fire, "result"), (bgate("AND", (all_go, "result"), (rack, "loaded")), "result"))
        b.link(rack, "release", go, "result")
        b.link(exp, "detonate", fuse, "result")
    for name in ("front", "middle"):
        for sv in BAY_DOORS[name]:
            b.link(sv, "go_positive", bomb_doors, "result")

    # Missiles: RB (or R) in the air opens the aft bay, lets all four go
    # together a moment later, lights them once they have dropped clear, and
    # closes the doors. On the ground RB is reverse thrust.
    pad_rb_shot = pad("RB / R1", mode="Pulse")
    key_r = key("R", mode="Pulse")
    shot_raw = bgate("OR", P(pad_rb_shot), P(key_r))
    high_enough = gate("Compare", (DIST, "distance"), value=MISSILE_FLOOR)
    shot = bgate("AND", (shot_raw, "result"), T(high_enough))
    missile_doors = bgate("Timer", (shot, "result"), seconds=1.6)
    release = pulse_after(shot, 0.4)
    ignite = pulse_after(shot, 0.75)
    for sv in BAY_DOORS["aft"]:
        b.link(sv, "go_positive", missile_doors, "result")
    for (rack, rocket, fuse, exp, seek) in MISSILES:
        b.link(rack, "release", release, "result")
        b.link(rocket, "ignite", ignite, "result")
        b.link(exp, "detonate", fuse, "result")
    WIRED = None
else:
    # The F-35's layout: Circle (R) a missile a press (the aft bay opens
    # first), Square (T) a bomb a press, front bay first (both bomb bays
    # open first), Cross (Y) flares, chaff and the ECM. The HUD counts what
    # is left and lights SWEEP with the wings back. RB stays reverse thrust
    # on the ground.
    WIRED = arms.wire(DIST, missile_floor=MISSILE_FLOOR, bomb_floor=BOMB_FLOOR,
                      bomb_doors=BAY_DOORS["front"] + BAY_DOORS["middle"], missile_doors=BAY_DOORS["aft"],
                      bomb_release=0.5, missile_release=0.4, ignite=0.35, door_time=3.0,
                      modes=[("SWEEP", "#33e0ff", (sweep, "result"), None)])

# The ladder folds away while the engines run or the gear is up.
ladder_away = bgate("OR", T(engines_on), (gear_up, "result"))
b.link(LADDER, "stowed", ladder_away, "result")

b.write(OUT)

# Names of the parts the tests look at, by index in the file.
names = {"seat": SEAT, "camera": CAMERA, "att": ATT, "speed": SPEED, "dist": DIST, "ladder": LADDER,
         "steer": NOSE_STEER, "rudder": RUDDER, "stab_L": STABS[1], "stab_R": STABS[-1],
         "pivot_L": PIVOTS[1], "pivot_R": PIVOTS[-1], "tip_L": TIPS[1], "tip_R": TIPS[-1],
         "nozzle_L": NOZZLES[1][0], "nozzle_R": NOZZLES[-1][0], "thrust_L": THRUSTERS[0], "burner_L": BURNERS[0],
         "core_L": LIGHTS_CORE[0], "air_radar": AIR_RADAR, "ground_radar": GROUND_RADAR,
         "g_burn": burn, "g_P": P_, "g_R": R_, "g_Y": Y_, "g_sweep": sweep}
for (s_, name, half_), idx in SURFACES.items():
    names["%s_%s_%s" % (name, "L" if s_ > 0 else "R", half_)] = idx
for k_ in ("hinge", "brake", "pin"):
    names["nose_" + k_] = NOSE_GEAR[k_]
for i, d_ in enumerate(NOSE_GEAR["doors"]):
    names["nose_door_%d" % i] = d_
for k_, g_ in NOSE_GATES.items():
    names["g_ng_" + k_] = g_
for i, p_ in enumerate(GEAR_PISTONS):
    names["gear_%d" % i] = p_
for i, p_ in enumerate(DOOR_PISTONS):
    names["door_%d" % i] = p_
for name in BAYS:
    for i, sv in enumerate(BAY_DOORS[name]):
        names["bay_%s_%d" % (name, i)] = sv
for i, (name, rack, exp, fuse, seek) in enumerate(BOMBS):
    names["bomb_rack_%d" % i] = rack
    names["bomb_%d" % i] = exp
    names["bomb_seeker_%d" % i] = seek
if MK2:
    arms.names(names)
    names["g_doors"] = WIRED["doors"]
for i, (rack, rocket, fuse, exp, seek) in enumerate(MISSILES):
    names["rack_%d" % i] = rack
    names["missile_%d" % i] = rocket
    names["seeker_%d" % i] = seek
    names["warhead_%d" % i] = exp
# For the test (tools/b1_test.gd); not written into the saves folder, where
# the game would take it for a build.
if os.path.basename(os.path.dirname(os.path.abspath(OUT))) != "saves":
    with open(OUT + ".names.json", "w") as f:
        json.dump(names, f)

mass, cg, lift_z, area = weigh(b.parts)
print("parts %d logic %d | bombs %d (%.0f kg each), missiles %d (%.0f kg, %.0f N) | ~%.1f t, centre of mass "
      "(%.2f, %.2f, %.1f), main wheels z %.1f, of lift z %.1f, area %.0f m2" % (
          len(b.parts), _logic_slot[0], len(BOMBS), _bomb_mass, len(MISSILES), _mm, MISSILE_THRUST, mass / 1000.0,
          cg[0] - X0, cg[1], cg[2], MAIN_Z, lift_z, area))
