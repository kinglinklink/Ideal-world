"""Writes the Shrike: a small twin-engine stealth fighter that mixes the YF-22
and the YF-23, with every system the F-35 has, in cobalt-titanium alloy.

    python3 tools/make_shrike.py /tmp/Shrike.json
    godot --headless --path . -s tools/convert_blocks.gd -- /tmp/Shrike.json --names /tmp/Shrike.json.names.json
    python3 tools/finish_shrike.py /tmp/Shrike.json
    cp /tmp/Shrike.json saves/Shrike.json
    cp /tmp/Shrike.json.names.json tools/shrike.names.json

(--shape stops after the airframe, for a quick look with tools/build_look.gd.)

The nose points along +Z, up is +Y, and the pilot's left is +X. Ground is
y 0. Everything is laid out in game metres (4 cells each): m back from the
nose's tip, w out from the centreline, h up from the ground. It is 19.6 m
long and 13 m across, about the real aeroplanes' size and a little bigger
than the Dart. Laid out on the 512-block pad, centred on x 256.

From the YF-23: the chiselled, chined nose, the diamond wing, two big
all-moving tails leaning out 45 degrees, flat-topped engine humps and tiled
exhaust troughs. From the YF-22: the frameless bubble canopy, the slanted
inlets under the chines, and thrust vectoring: the troughs' floors are ramps
that tilt with the thrust.

How the skin is made. A part only turns in quarter turns, so a slope has to
come from a part that is sloped already. A corner wedge's slanted face can lie
at any angle, and an inverse corner is exactly what is left between corner
wedges, so the two together tile any flat facet whose edges run in a level,
an upright and a cross-section plane: `taper` does that. Every facet of the
nose is one flat plane, with no steps in it.

In Build mode the tails stand straight up. Each is a flat plate on a hinge
whose rest angle is 45 degrees, so it leans out on Spawn.
"""
import json
import math
import os
import re
import sys

sys.path.insert(0, os.path.dirname(__file__))
import build_kit  # noqa: E402
from build_kit import Build, WIDE_X0, holes_cut, IDENT, cross, det  # noqa: E402
from weapons_kit import Arsenal, bomb_seek, missile_seek  # noqa: E402

X0 = WIDE_X0
ARGS = [a for a in sys.argv[1:] if not a.startswith("--")]
OUT = ARGS[0] if len(ARGS) > 0 else "/tmp/shrike.json"
MAT = "cobalt_titanium"
SHAPE_ONLY = "--shape" in sys.argv


def material_density(name):
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "scripts", "material_library.gd")
    text = open(path).read()
    m_ = re.search(r'"%s":\s*\{[^}]*?"density":\s*([0-9.]+)' % name, text)
    return float(m_.group(1))


DENSITY_ALLOY = material_density(MAT)

# Colour scheme "Ghost": the YF-23 prototypes' greys, pale on top and
# charcoal below, slate edges, a smoked gold canopy.
TOP = "#8a929b"
PANEL = "#7d858e"         # flaps and doors on top: a shade darker, so they read as panels
EDGE = "#50575f"
BELLY = "#3b4047"
DARK = "#14171c"
SHADE = "#1c1b19"         # inside the cockpit: a warm black, which stays black behind the gold
GREY = "#3a3e46"
METAL = "#5a5e66"
GLASS = "#6b4a12"         # see-through acrylic: the gold it is tinted
ENGINE = "#0b0b0d"
TILE = "#2b2523"
TILE_LINE = "#5b4a40"
RED = "#b0121c"
WHITE = "#e9e9e6"

b = Build("Shrike", pad_width=512)
SIDES = (1, -1)          # +1 the pilot's left (+X), -1 the right (-X)
UP, DOWN, FWD, AFT = (0, 1, 0), (0, -1, 0), (0, 0, 1), (0, 0, -1)
M = 4.0                  # cells per metre
ZN = 180.0               # the nose's tip
MASS_KG = 13000.0        # the jet's weight and its centre of mass (m back, m up)
CG = (11.06, 2.0)        # with full racks and the gear up, as measured in the game


def Z(m):
    return ZN - m * M


def to_m(z):
    return (ZN - z) / M


def snap(v):
    """To a hundredth of a cell (2.5 mm), so neighbouring pieces meet exactly."""
    return round(v * 100.0) / 100.0


def sbox(s, w0, w1, h0, h1, m0, m1):
    a, c = X0 + s * w0 * M, X0 + s * w1 * M
    return (snap(min(a, c)), snap(max(a, c)), snap(min(h0, h1) * M), snap(max(h0, h1) * M),
            snap(Z(max(m0, m1))), snap(Z(min(m0, m1))))


def cbox(w, h0, h1, m0, m1):
    return sbox(1, -w, w, h0, h1, m0, m1)


# ---------------------------------------------------------------------------
# Shape helpers (all in the alloy unless told otherwise).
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


def tri_panel(box, u, v, color, ptype="aero_panel_triangle_skin", **kw):
    kw.setdefault("material", MAT)
    return b.tri_panel(box, u, v, color, ptype=ptype, **kw)


def half(ptype, box, along_, up, color, **kw):
    z, y = list(along_), list(up)
    return part(ptype, box, (cross(y, z), y, z), color, **kw)


def sgn(v):
    return 1 if v > 0 else -1


def tet(s, w, h, m, dw, dh, dm, color, **kw):
    """A corner wedge: its square corner at (w, h, m), its legs dw out, dh up
    and dm back (each may be negative). The slanted face joins the legs' ends."""
    kw.setdefault("material", MAT)
    return b.corner(sbox(s, w, w + dw, h, h + dh, m, m + dm),
                    (-s * sgn(dw), 0, 0), (0, -sgn(dh), 0), (0, 0, sgn(dm)), color, **kw)


def inv(s, w0, w1, h0, h1, m0, m1, dw, dh, dm, color, **kw):
    """A block with the corner toward (dw out, dh up, dm back) sliced off."""
    x, y, z = [s * dw, 0, 0], [0, dh, 0], [0, 0, -dm]
    if det(x, y, z) < 0:
        y, z = z, y
    return part("inverse_corner", sbox(s, w0, w1, h0, h1, m0, m1), (x, y, z), color, **kw)


def taper(s, w0, h0, cw, ch, n, m_narrow, m_wide, color, rows=99, fill_from=None, shade=None):
    """One flat facet of a body that widens from m_narrow to m_wide. Its
    section is a right triangle with the square corner at (w0, h0): n cells of
    cw by ch along each leg at the narrow end, n + 1 at the wide end. Only the
    first `rows` rows of cells are built (a flat top above them), and only
    fill_from metres out and beyond is filled inside (None: all of it).
    shade: the flat top is dark from there on back (the canopy's glare
    shield)."""
    away = sgn(m_narrow - m_wide)
    for j in range(min(n + 1, rows)):
        h = h0 + j * ch
        i = n - 1 - j
        if i >= 0:
            inv(s, w0 + i * cw, w0 + (i + 1) * cw, h, h + ch, m_narrow, m_wide, sgn(cw), sgn(ch), away, color)
            a = w0 if fill_from is None else max(w0, fill_from)
            if abs(w0 + i * cw - a) > 0.001 and (w0 + i * cw > a or cw < 0):
                if shade is not None and j == 1:
                    box_(sbox(s, a, w0 + i * cw, h, h + ch, m_narrow, shade), color)
                    box_(sbox(s, a, w0 + i * cw, h, h + ch, shade, m_wide), SHADE)
                else:
                    box_(sbox(s, a, w0 + i * cw, h, h + ch, m_narrow, m_wide), color)
        tet(s, w0 + (n - j) * cw, h, m_wide, cw, ch, m_narrow - m_wide, color)


# ---------------------------------------------------------------------------
# The body. YC is the chines' height: every upper facet starts there and
# every lower one ends there. The upper facets slope CH in CW, all along.
YC = 1.95
CW, CH = 0.22, 0.15
DECK = YC + 2 * CH                          # 2.25: the flat deck the canopy sits on
BELLY_H = 1.22                              # the flat belly
KEEL_W = 0.44                               # the nose's flat underside, half
LC = (YC - BELLY_H) / 2                     # the lower facets' cell height
SK = 0.045                                  # skins
NOSE_ST = [0.0, 1.3, 2.4, 3.7, 5.9]         # the nose's sections: 0, 2, 3, 4 and 5 cells wide
CAN_M0, CAN_M1, CAN_H = 2.45, 6.55, 0.62    # the canopy; the deck is flat from well ahead of it
TAIL_M = 17.05                              # the back of the body: the nozzles

TUB_M = (3.74, 4.94)                        # the cockpit
TUB_W = 0.42
TUB_FLOOR = DECK - 0.90

for s in SIDES:
    # Upper facets.
    tet(s, 0.0, YC, NOSE_ST[1], 2 * CW, 2 * CH, -NOSE_ST[1], TOP)
    taper(s, 0.0, YC, CW, CH, 2, NOSE_ST[1], NOSE_ST[2], TOP, rows=2)
    taper(s, 0.0, YC, CW, CH, 3, NOSE_ST[2], NOSE_ST[3], TOP, rows=2, shade=2.86)
    taper(s, 0.0, YC, CW, CH, 4, NOSE_ST[3], NOSE_ST[4], TOP, rows=2, fill_from=2 * CW)
    # Lower facets, down to a flat keel.
    tet(s, KEEL_W, YC, NOSE_ST[2], CW, -LC, NOSE_ST[1] - NOSE_ST[2], BELLY)
    taper(s, KEEL_W, YC, CW, -LC, 1, NOSE_ST[2], NOSE_ST[3], BELLY)
    # The tip's underside.
    tet(s, 0.0, YC, 1.95, 0.40, -0.17, -1.95, BELLY)
    flat_tri(sbox(s, 0.0, 2 * CW, YC - 0.01, YC, 0.0, NOSE_ST[1]), (s, 0, 0), FWD, BELLY)
    # And the ledge the chine makes over the lower facet, on back to the
    # leading-edge extensions.
    flat_tri(sbox(s, 2 * CW, 5 * CW, YC - 0.01, YC, NOSE_ST[3] - 0.65, NOSE_ST[4]), (s, 0, 0), FWD, BELLY)
    # On back at its full depth, to the inlets.
    wedge(sbox(s, KEEL_W, KEEL_W + 2 * CW, BELLY_H, YC, NOSE_ST[3], 6.97), (-s, 0, 0), UP, BELLY)   # to the bay: any further and it welds the front doors shut
    # The cheek ahead of the inlet: the body's side comes out to meet it.
    flat_tri(sbox(s, KEEL_W, 1.05, BELLY_H, YC, 4.7, 6.6), (s, 0, 0), FWD, BELLY)
    box_(sbox(s, KEEL_W, 1.05, BELLY_H, YC, 6.6, 6.86), BELLY)
# The keel under the nose, sloping down to the belly.
wedge(cbox(KEEL_W, YC - LC, YC, NOSE_ST[1], NOSE_ST[2]), AFT, UP, BELLY)
# Its front end is titanium: the radar's weight, which balances the engines'.
box_(cbox(KEEL_W, YC - LC, YC, NOSE_ST[2], NOSE_ST[2] + 0.15), BELLY, material="titanium")
box_(cbox(KEEL_W, YC - LC, YC, NOSE_ST[2] + 0.15, NOSE_ST[3]), BELLY)
wedge(cbox(KEEL_W, BELLY_H, YC - LC, NOSE_ST[2], NOSE_ST[3]), AFT, UP, BELLY)
# Under the cockpit, and the deck and the body behind it.
box_(cbox(KEEL_W, BELLY_H, TUB_FLOOR, NOSE_ST[3], TUB_M[1]), BELLY)
box_(cbox(KEEL_W, TUB_FLOOR, DECK, NOSE_ST[3] - 0.01, TUB_M[0]), SHADE)
box_(cbox(0.30, YC, DECK, TUB_M[1], NOSE_ST[4] - 0.1), SHADE)      # the shelf behind the seat
box_(cbox(0.30, YC, DECK, NOSE_ST[4] - 0.1, NOSE_ST[4]), TOP)
for s in SIDES:
    box_(sbox(s, 0.30, KEEL_W, YC, DECK, TUB_M[1], NOSE_ST[4]), TOP)
    box_(sbox(s, TUB_W, KEEL_W, TUB_FLOOR, DECK, *TUB_M), SHADE)       # the tub's sides

# The spine: the deck's section carried straight on back between the humps.
SPINE_W = 3 * CW
LIFT_M, LIFT_W = (7.62, 8.62), 0.46         # the lift louvres' opening in the deck
for (x0_, x1_, z0_, z1_) in holes_cut((-SPINE_W, SPINE_W, NOSE_ST[4], TAIL_M), [(-LIFT_W, LIFT_W, LIFT_M[0], LIFT_M[1])]):
    box_(sbox(1, x0_, x1_, DECK - 0.06, DECK, z0_, z1_), TOP)
for s in SIDES:
    wedge(sbox(s, SPINE_W, SPINE_W + 2 * CW, YC, DECK, NOSE_ST[4], TAIL_M), (-s, 0, 0), DOWN, TOP)

# The leading-edge extensions: from the nose's chines out over the inlets to
# the wings, bevelled to a sharp edge above and below.
LX0, LX1, LXW0, LXW1 = 4.2, 7.3, 0.88, 2.15
LX_T = 0.05
for s in SIDES:
    for dh in (LX_T, -LX_T):
        tet(s, LXW0, YC, LX1, LXW1 - LXW0, dh, LX0 - LX1, TOP if dh > 0 else BELLY)
    box_(sbox(s, KEEL_W, LXW0, YC - LX_T, YC, 5.0, LX1), BELLY)
    # The shoulders behind them, to the back of the body.
    box_(sbox(s, SPINE_W, LXW1, YC, YC + LX_T, LX1, TAIL_M), TOP)
    box_(sbox(s, 1.05, LXW1, YC - LX_T, YC, LX1, 11.88), BELLY)
    box_(sbox(s, 1.05, LXW1, YC - LX_T, YC, 12.84, TAIL_M), BELLY)

# The inlets: slanted mouths under the extensions. The outer wall runs back
# from its top, the lower lip back from the body's side.
IN_W0, IN_W1 = 1.10, 1.87
LIP_TOP, LIP_BOT = 6.72, 7.15
INLET_FACE = 7.75
for s in SIDES:
    box_(sbox(s, 1.05, IN_W1, BELLY_H + SK, YC - LX_T, INLET_FACE, INLET_FACE + 0.1), ENGINE)
    flat_tri(sbox(s, IN_W1 - 0.05, IN_W1, BELLY_H, YC, LIP_TOP, LIP_BOT), FWD, DOWN, EDGE)
    tet(s, IN_W1, YC, LIP_BOT, LXW1 - IN_W1, BELLY_H - YC, LIP_TOP - LIP_BOT, EDGE)
    box_(sbox(s, IN_W1 - 0.05, IN_W1, BELLY_H, YC, LIP_BOT, 13.5), BELLY)
    wedge(sbox(s, IN_W1, LXW1, BELLY_H, YC, LIP_BOT, 13.5), (-s, 0, 0), UP, BELLY)
    flat_tri(sbox(s, 1.05, IN_W1, BELLY_H, BELLY_H + SK, 6.55, LIP_BOT), (-s, 0, 0), FWD, EDGE)
    # Dark linings, so the mouths look deep.
    box_(sbox(s, 1.05, 1.09, BELLY_H + SK, YC - LX_T, 6.9, INLET_FACE), DARK)

# ---------------------------------------------------------------------------
# The belly: a flat skin with holes for the nose gear, the weapon bay and the
# main wheels, then a slope up to the tail.
NOSE_GEAR_M = 5.18
NG_HINGE_H = 1.56
NG_ROOF_H = 1.885
NG_W = 0.40
NW_D, NW_W, NW_DX = 0.54, 0.13, 0.135
NG_HS = 0.15
NOSE_WELL = (NOSE_GEAR_M - (NG_HS / 2 + 0.025), NOSE_GEAR_M + (NG_HINGE_H - NW_D / 2) + NW_D / 2 + 0.1)
BAY_M = (6.98, 11.72)
BAY_W = 0.98
BAY_MID = 9.45                              # the missile doors end here and the bomb doors begin
VENT_M, VENT_W = (12.98, 13.44), 0.90       # the lift vent behind the bay
MAIN_M = 12.36
MW_D = 0.76
WHEEL_W = (1.34, 1.58)
SLOT = (1.08, 1.64, MAIN_M - MW_D / 2 - 0.08, MAIN_M + MW_D / 2 + 0.08)
RISE_M = 13.5
RISE_H = 1.70

holes = [(-NG_W, NG_W, NOSE_WELL[0], NOSE_WELL[1]), (-BAY_W, BAY_W, BAY_M[0], BAY_M[1]),
         (-VENT_W, VENT_W, VENT_M[0], VENT_M[1])]
for s in SIDES:
    a_, c_ = sorted((s * SLOT[0], s * SLOT[1]))
    holes.append((a_, c_, SLOT[2], SLOT[3]))
for (w_, m0, m1) in [(KEEL_W, TUB_M[1], 6.6), (1.05, 6.6, LIP_BOT), (IN_W1, LIP_BOT, RISE_M)]:
    hs_ = [(h[0], h[1], max(h[2], m0), min(h[3], m1)) for h in holes if h[3] > m0 and h[2] < m1]
    for (w0, w1, a0, a1) in holes_cut((-w_, w_, m0, m1), hs_):
        box_(sbox(1, w0, w1, BELLY_H, BELLY_H + SK, a0, a1), BELLY)
wedge(cbox(IN_W1, BELLY_H, RISE_H, RISE_M, TAIL_M), FWD, UP, BELLY)
box_(cbox(IN_W1, RISE_H, RISE_H + SK, RISE_M, TAIL_M), BELLY)
RISE_W = IN_W1 + (LXW1 - IN_W1) * (RISE_H - BELLY_H) / (YC - BELLY_H)
for s in SIDES:
    tet(s, IN_W1, RISE_H, RISE_M, RISE_W - IN_W1, BELLY_H - RISE_H, TAIL_M - RISE_M, BELLY)
    box_(sbox(s, IN_W1 - 0.05, RISE_W, RISE_H, YC, RISE_M, TAIL_M), BELLY)
    wedge(sbox(s, RISE_W, LXW1, RISE_H, YC, RISE_M, TAIL_M), (-s, 0, 0), UP, BELLY)

# Inside: two keels either side of the bay, walls across, the bay's roof.
ROOF = DECK - 0.15
for s in SIDES:
    box_(sbox(s, BAY_W, 1.05, BELLY_H + SK, YC, 6.86, RISE_M), DARK)
    box_(sbox(s, BAY_W, 1.05, RISE_H, YC, RISE_M, TAIL_M), DARK)
    box_(sbox(s, 1.05, IN_W1 - 0.05, BELLY_H + SK, YC - LX_T, SLOT[3] + 0.05, RISE_M), DARK)
for (m0, m1) in [(6.86, BAY_M[0]), (BAY_M[1], SLOT[2] - 0.02), (SLOT[3] + 0.02, VENT_M[0])]:
    box_(cbox(BAY_W, BELLY_H + SK, YC, m0, m1), DARK)
    box_(cbox(SPINE_W, YC, DECK - 0.06, m0, m1), DARK)
box_(cbox(SPINE_W, ROOF, ROOF + 0.045, 6.86, SLOT[2] - 0.02), DARK)
# The bulkhead between the cockpit and the nose wheel's well.
box_(cbox(KEEL_W, BELLY_H + SK, YC, TUB_M[1], NOSE_WELL[0] - 0.025), DARK)
box_(cbox(1.05, RISE_H, 2.20, TAIL_M - 0.1, TAIL_M), DARK)
# The engines' cores, side by side between the humps: solid titanium, the
# weight at the back that a real jet's engines put there.
for s in SIDES:
    box_(sbox(s, 0.06, 0.50, RISE_H + SK, DECK - 0.07, 14.2, 15.8), ENGINE, material="titanium")

# ---------------------------------------------------------------------------
# The engine humps: flat tops with sloping sides, rising from the shoulders
# and falling a little to the nozzles.
HB = YC + LX_T                             # their foot, on the shoulders
HT = 2.64
HT_END = HT - (HT - HB) / 3
HF0, HF1, HR0 = 7.7, 10.3, 14.4            # the front ramp's foot and top, and where the back starts to fall
HW_IN, HW_OUT = 0.80, 1.68                 # the flat top, from and to
HS_IN, HS_OUT = 0.30, 0.37                 # the sides' feet beyond it
for s in SIDES:
    wedge(sbox(s, HW_IN, HW_OUT, HB, HT, HF0, HF1), AFT, DOWN, TOP)
    tet(s, HW_OUT, HB, HF1, HS_OUT, HT - HB, HF0 - HF1, TOP)
    tet(s, HW_IN, HB, HF1, -HS_IN, HT - HB, HF0 - HF1, TOP)
    box_(sbox(s, HW_IN, HW_OUT, HB, HT, HF1, HR0), TOP)
    wedge(sbox(s, HW_OUT, HW_OUT + HS_OUT, HB, HT, HF1, HR0), (-s, 0, 0), DOWN, TOP)
    wedge(sbox(s, HW_IN - HS_IN, HW_IN, HB, HT, HF1, HR0), (s, 0, 0), DOWN, TOP)
    # The fall at the back: the top comes down a third of the way, and each
    # side is one flat facet whose foot draws in with it.
    box_(sbox(s, HW_IN, HW_OUT, HB + 0.36, HT_END, HR0, TAIL_M), TOP)
    box_(sbox(s, HW_IN, HW_IN + 0.06, HB, HB + 0.36, HR0, TAIL_M), TOP)
    box_(sbox(s, HW_OUT - 0.06, HW_OUT, HB, HB + 0.36, HR0, TAIL_M), TOP)
    wedge(sbox(s, HW_IN, HW_OUT, HT_END, HT, HR0, TAIL_M), FWD, DOWN, TOP)
    taper(s, HW_OUT, HB, HS_OUT / 3, (HT - HB) / 3, 2, TAIL_M, HR0, TOP)
    taper(s, HW_IN, HB, -HS_IN / 3, (HT - HB) / 3, 2, TAIL_M, HR0, TOP)

# ---------------------------------------------------------------------------
# The canopy: one smoked gold bubble in see-through acrylic. Nothing in the
# alloy may share its box, so the deck under it is flat and the seat sits
# below, in the tub.
CANOPY = part("hemisphere", cbox(0.50, DECK, DECK + CAN_H, CAN_M0, CAN_M1), IDENT, GLASS, material="acrylic")
SEAT_M = 4.52
SEAT = part("ejection_seat", cbox(0.375, TUB_FLOOR, TUB_FLOOR + 0.75, SEAT_M - 0.375, SEAT_M + 0.375),
            ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), GREY, settings={"key": "O", "clear": 20.0, "g_proof": True})
CAMERA = b.add("camera", cbox(0.06, 2.50, 2.62, 4.28, 4.40), ([-1, 0, 0], [0, 1, 0], [0, 0, -1]),
               DARK, material="plastic", settings={"fov": 80.0})
b.link(CAMERA, "seat", SEAT, "occupied")
# The cockpit: a dark panel with three lit screens, a console either side.
PANEL_M = TUB_M[0]
box_(cbox(KEEL_W, DECK - 0.36, DECK - 0.02, PANEL_M, PANEL_M + 0.05), DARK)
SCREENS = []
for (w0, w1, tint) in [(-0.33, -0.13, "#35d07a"), (-0.10, 0.10, "#33c8ff"), (0.13, 0.33, "#35d07a")]:
    SCREENS.append(part("light_panel", sbox(1, w0, w1, DECK - 0.27, DECK - 0.07, PANEL_M + 0.05, PANEL_M + 0.06),
                        ([1, 0, 0], [0, 0, -1], [0, 1, 0]), DARK, settings={"color": tint, "brightness": 1.2}))

# ---------------------------------------------------------------------------
# Wings: a cropped diamond, the leading edge swept 42 degrees and the
# trailing edge swept 30 degrees forward, flat panels in the shoulders' plane.
# The front bevels away to a sharp edge with a slate band along it; the back
# is split flaps on hinges that open both ways. Each wing is a fixed glove
# and an outer wing that swings back on a sweep actuator under the glove's
# edge, just below its plane.
T42, T30 = math.tan(math.radians(42.0)), math.tan(math.radians(30.0))
WTH = 0.05                                  # half the wings' thickness
WING_ROOT, WING_SIDE, TIP = 1.90, 2.15, 6.50
LE0 = 7.35                                  # the leading edge at WING_SIDE
TIP_CHORD = 1.0
SEGMENTS = 3
FLAP_CHORD = 0.55
GLOVE_W = 3.85
PIVOT_W, PIVOT_M = 3.62, 11.1
OUT_DY = -(2 * WTH + 0.01)
SWEEP_BACK = 25.0
TIP_BAND = 0.16
SKIN_SQ, SKIN_TRI = "aero_panel_skin", "aero_panel_triangle_skin"
TOP_AXES = ([-1, 0, 0], [0, 0, -1], [0, -1, 0])
BOTTOM_AXES = ([1, 0, 0], [0, 0, -1], [0, 1, 0])
LE_AXES = ([1, 0, 0], [0, 0, 1], [0, -1, 0])
SURFACES, TIPS, PIVOTS, LEFLAPS = {}, {}, {}, {}


def le_at(w):
    return LE0 + (w - WING_SIDE) * T42


def te_at(w):
    return le_at(TIP) + TIP_CHORD + (TIP - w) * T30


def bevel(s, a, c, y, m_back, band=0.34):
    """The wing's front from a to c metres out: a thin lifting triangle with a
    slope above and below it down to the leading edge. Two slopes a side: a
    shallow slate one from the very edge and a steeper one in the wing's
    colour that comes up through it `band` metres back."""
    m_tip = le_at(a)
    deep = m_back - m_tip
    tri_panel(sbox(s, a, c, y - 0.005, y + 0.005, m_tip, m_back), (s, 0, 0), FWD, EDGE, ptype=SKIN_TRI)
    low = round(WTH * 0.5 * M * 200) / 200 / M          # as the game rounds it
    s0 = (WTH * band - low * band) / (WTH - low * band / deep)
    k = (deep - s0) / deep
    for up in (1, -1):
        tet(s, a, y, m_back, c - a, up * low, -deep, EDGE)
        tet(s, a, y, m_back, (c - a) * k, up * WTH, -deep * k, TOP if up > 0 else BELLY)


def flaperon(s, i, a, c, hinge, dy=0.0):
    settings = {"default_angle": 0.0, "positive_angle": 70.0, "negative_angle": -70.0,
                "speed": 220.0, "easing": 2000.0, "max_torque": 4000000.0,
                "when_idle": "Return to default angle"}
    a_, c_ = a + 0.01, c - 0.01
    hm, t, y = 0.10, 0.03, YC + dy
    top = part("door_hinge_servo", sbox(s, a_, c_, y, y + WTH, hinge, hinge + hm), TOP_AXES, EDGE,
               settings=dict(settings))
    bottom = part("door_hinge_servo", sbox(s, a_, c_, y - WTH, y, hinge, hinge + hm), BOTTOM_AXES, EDGE,
                  settings=dict(settings))
    te_a, te_c = te_at(a_), te_at(c_)
    for (h0, h1, col) in [(y + WTH - t, y + WTH, PANEL), (y - WTH, y - WTH + t, BELLY)]:
        box_(sbox(s, a_, c_, h0, h1, hinge + hm, te_c), col, ptype=SKIN_SQ)
        tri_panel(sbox(s, a_, c_, h0, h1, te_c, te_a), (s, 0, 0), AFT, col, ptype=SKIN_TRI)
    SURFACES[(s, i, "top")] = top
    SURFACES[(s, i, "bottom")] = bottom


def plank(s, a, c, y, m0, m1):
    """A flat stretch of wing: the lifting panel, pale above and dark below."""
    box_(sbox(s, a, c, y - 0.005, y + 0.005, m0, m1), TOP, ptype=SKIN_SQ)
    box_(sbox(s, a, c, y, y + WTH, m0, m1), TOP)
    box_(sbox(s, a, c, y - WTH, y, m0, m1), BELLY)


edges = [WING_SIDE, GLOVE_W, 5.12, TIP - TIP_BAND]
HINGES = [te_at(edges[i + 1]) - FLAP_CHORD for i in range(SEGMENTS)]
for s in SIDES:
    for i in range(SEGMENTS):
        a, c = edges[i], edges[i + 1]
        y = YC + (0.0 if i == 0 else OUT_DY)
        if i < SEGMENTS - 1:
            bevel(s, a, c, y, le_at(c))
            plank(s, a, c, y, le_at(c), HINGES[i])
        else:
            # The outer leading edge droops at a high angle of attack, on a
            # hinge across the wing behind it.
            le_h = le_at(c)
            LEFLAPS[(s, i)] = part("door_hinge_servo", sbox(s, a + 0.01, c - 0.01, y - WTH, y + WTH, le_h, le_h + 0.10),
                                   LE_AXES, EDGE, settings={"default_angle": 0.0, "positive_angle": 35.0,
                                                            "negative_angle": 0.0, "speed": 60.0, "easing": 600.0,
                                                            "max_torque": 1000000.0,
                                                            "when_idle": "Return to default angle"})
            bevel(s, a + 0.01, c - 0.01, y, le_h)
            plank(s, a, c, y, le_h + 0.10, HINGES[i])
        flaperon(s, i, a, c, HINGES[i], y - YC)
    # Into the body.
    box_(sbox(s, WING_ROOT, WING_SIDE, YC - WTH, YC + WTH, LE0, HINGES[0] + 0.1), TOP, ptype=SKIN_SQ)
    # The outer wing's root plate under the glove, and the sweep actuator
    # between the two, its turntable down.
    box_(sbox(s, PIVOT_W - 0.25, GLOVE_W, YC - WTH + OUT_DY, YC + WTH + OUT_DY, PIVOT_M - 0.7, PIVOT_M + 0.7), BELLY)
    PIVOTS[s] = part("sweep_actuator", sbox(s, PIVOT_W - 0.18, PIVOT_W + 0.18, YC + WTH + OUT_DY, YC - WTH,
                                            PIVOT_M - 0.18, PIVOT_M + 0.18),
                     ([1, 0, 0], [0, -1, 0], [0, 0, -1]), DARK,
                     settings={"default_angle": 0.0, "positive_angle": 0.0, "negative_angle": 0.0,
                               "speed": 20.0, "easing": 60.0, "max_torque": 60000000.0,
                               "when_idle": "Hold position"})
    # The tip: a slate band, and a light in its edge.
    yt = YC + OUT_DY
    bevel(s, TIP - TIP_BAND, TIP, yt, le_at(TIP), band=0.12)
    box_(sbox(s, TIP - TIP_BAND, TIP, yt - WTH, yt + WTH, le_at(TIP), te_at(TIP)), EDGE)
    flat_tri(sbox(s, TIP - TIP_BAND, TIP, yt - WTH, yt + WTH, te_at(TIP), te_at(TIP - TIP_BAND)), (s, 0, 0), AFT, EDGE)
    TIPS[s] = part("light_panel", sbox(s, TIP, TIP + 0.02, yt - 0.03, yt + 0.03, le_at(TIP) + 0.3, le_at(TIP) + 0.55),
                   ([0, 0, 1], [s, 0, 0], [0, s, 0]), "#ff2222" if s > 0 else "#22ff44",
                   settings={"color": "#ff2222" if s > 0 else "#22ff44", "brightness": 2.0})

# ---------------------------------------------------------------------------
# The tails: two all-moving surfaces leaning out 45 degrees. Parts only turn
# in quarter turns, so each is built standing straight up, one clean flat
# plate with bevelled edges, on a hinge along its root whose default angle is
# 45 degrees: on Spawn it leans out and locks there, and the air sees it
# leaning. That hinge stands on a crosswise servo in the boom, which turns the
# whole tail: leaning, it pitches, rolls and yaws the jet, as the YF-23's did.
TAIL_LEAN = 45.0
TAIL_TH = 0.045                             # half its thickness
TAIL_W = 2.295                              # its middle plane as built, out
TAIL_H0, TAIL_L = YC + 0.29, 2.60           # its root, up, and how long it is
TAIL_LE, TAIL_TE = 14.95, 19.6              # its root's edges
TAIL_AXIS_M = 16.95
TAILS, LEANS = {}, {}


def tail_edge(s, h0, h1, m_c, deep, band):
    """One swept edge: a thin lifting triangle and its bevels, from the root
    edge at m_c, `deep` metres long there, to nothing at the top. Slate at the
    very edge, as the wings' are."""
    span, d = h1 - h0, abs(deep)
    tri_panel(sbox(s, TAIL_W - 0.005, TAIL_W + 0.005, h0, h1, m_c, m_c + deep), UP, AFT if deep > 0 else FWD, EDGE)
    low = round(TAIL_TH * 0.5 * M * 200) / 200 / M
    s0 = (TAIL_TH * band - low * band) / (TAIL_TH - low * band / d)
    k = (d - s0) / d
    for way, col in ((-1, TOP), (1, BELLY)):         # inboard is the top once it leans
        tet(s, TAIL_W, h0, m_c, way * low, span, deep, EDGE)
        tet(s, TAIL_W, h0, m_c, way * TAIL_TH, span * k, deep * k, col)


for s in SIDES:
    TAILS[s] = part("servo", sbox(s, 1.98, 2.18, YC - 0.05, YC + 0.15, TAIL_AXIS_M - 0.10, TAIL_AXIS_M + 0.10),
                    ([0, 0, 1], [s, 0, 0], [0, s, 0]), EDGE,
                    settings={"default_angle": 0.0, "positive_angle": 65.0, "negative_angle": -65.0,
                              "speed": 200.0, "easing": 2000.0, "max_torque": 40000000.0,
                              "when_idle": "Return to default angle"})
    box_(sbox(s, 2.18, TAIL_W + TAIL_TH, YC + 0.03, TAIL_H0 - 0.16, TAIL_AXIS_M - 1.1, TAIL_AXIS_M + 1.3), EDGE)
    LEANS[s] = part("door_hinge_servo", sbox(s, TAIL_W - TAIL_TH, TAIL_W + TAIL_TH, TAIL_H0 - 0.16, TAIL_H0,
                                             TAIL_AXIS_M - 1.1, TAIL_AXIS_M + 1.3),
                    ([0, 0, s], [0, 1, 0], [-s, 0, 0]), EDGE,
                    settings={"default_angle": -TAIL_LEAN, "positive_angle": 0.0, "negative_angle": -TAIL_LEAN,
                              "speed": 90.0, "easing": 360.0, "max_torque": 1000000.0, "control_surface": True,
                              "when_idle": "Return to default angle"})
    h1 = TAIL_H0 + TAIL_L
    m_le, m_te = TAIL_LE + TAIL_L * T42, TAIL_TE - TAIL_L * T30       # the tip's edges
    box_t = lambda w0, w1, h_a, h_b: sbox(s, w0, w1, h_a, h_b, m_le, m_te)   # noqa: E731
    part(SKIN_SQ, box_t(TAIL_W - 0.005, TAIL_W + 0.005, TAIL_H0, h1), ([0, 1, 0], [1, 0, 0], [0, 0, -1]), EDGE)
    box_(box_t(TAIL_W - TAIL_TH, TAIL_W, TAIL_H0, h1 - 0.16), TOP)
    box_(box_t(TAIL_W, TAIL_W + TAIL_TH, TAIL_H0, h1 - 0.16), BELLY)
    box_(box_t(TAIL_W - TAIL_TH, TAIL_W + TAIL_TH, h1 - 0.16, h1), EDGE)
    tail_edge(s, TAIL_H0, h1, m_le, TAIL_LE - m_le, 0.30)
    tail_edge(s, TAIL_H0, h1, m_te, TAIL_TE - m_te, 0.22)

# ---------------------------------------------------------------------------
# The back: a bright mouth at the end of each hump, and behind it a tiled
# trough. The trough's floor is a ramp on a servo that tilts with the thrust.
# Between them a flat beaver tail, and booms outside: from above, a zigzag.
RAMP_W = (0.60, 1.90)
RAMP_H = (1.84, 1.92)
RAMP_M = (TAIL_M + 0.24, 18.5)
RAMP_PT = RAMP_M[1] + (RAMP_W[1] - RAMP_W[0]) / 2 * T30
MOUTH = (0.86, 1.62, 2.02, 2.34)
NOZZLES, LIGHTS_RING, LIGHTS_CORE = [], [], []
for s in SIDES:
    mid = (RAMP_W[0] + RAMP_W[1]) / 2
    box_(sbox(s, 0.66, 1.84, RISE_H, HB, TAIL_M - 0.05, TAIL_M), DARK)
    servo = part("servo", sbox(1, s * mid - 0.10, s * mid + 0.10, RAMP_H[0] - 0.06, RAMP_H[1] + 0.02, TAIL_M, TAIL_M + 0.2),
                 ([0, 0, 1], [1, 0, 0], [0, 1, 0]), DARK,
                 settings={"default_angle": 0.0, "positive_angle": 60.0, "negative_angle": -60.0,
                           "speed": 120.0, "easing": 1200.0, "max_torque": 8000000.0,
                           "when_idle": "Return to default angle"})
    NOZZLES.append(servo)
    box_(sbox(1, s * mid + 0.10, s * mid + 0.22, RAMP_H[0], RAMP_H[1], TAIL_M + 0.03, RAMP_M[0] + 0.1), DARK)
    box_(sbox(s, RAMP_W[0], RAMP_W[1], RAMP_H[0], RAMP_H[1], RAMP_M[0], RAMP_M[1]), TILE)
    for (w_, way) in [(RAMP_W[0], -s), (RAMP_W[1], s)]:
        flat_tri(sbox(s, min(w_, mid), max(w_, mid), RAMP_H[0], RAMP_H[1], RAMP_M[1], RAMP_PT), (way, 0, 0), AFT, TILE)
    for k in range(1, 4):
        box_(sbox(s, RAMP_W[0] + 0.03, RAMP_W[1] - 0.03, RAMP_H[1], RAMP_H[1] + 0.006, RAMP_M[0] + k * 0.31,
                  RAMP_M[0] + k * 0.31 + 0.025), TILE_LINE)
    for k in range(1, 4):
        w_ = RAMP_W[0] + k * (RAMP_W[1] - RAMP_W[0]) / 4
        box_(sbox(s, w_ - 0.012, w_ + 0.012, RAMP_H[1], RAMP_H[1] + 0.006, RAMP_M[0] + 0.02, RAMP_M[1]), TILE_LINE)
    # The mouth: a dark face with the glow on it, under a chevron lip.
    box_(sbox(s, MOUTH[0] - 0.05, MOUTH[1] + 0.05, MOUTH[2] - 0.02, MOUTH[3] + 0.04, TAIL_M - 0.02, TAIL_M + 0.01), ENGINE)
    LIGHTS_CORE.append(part("light_panel", sbox(s, mid - 0.18, mid + 0.18, 2.09, 2.27, TAIL_M + 0.01, TAIL_M + 0.03),
                            ([1, 0, 0], [0, 0, -1], [0, 1, 0]), ENGINE, settings={"color": "#ffd36a", "brightness": 5.0}))
    for (w0, w1, h0, h1) in [(MOUTH[0], mid - 0.18, MOUTH[2], MOUTH[3]), (mid + 0.18, MOUTH[1], MOUTH[2], MOUTH[3]),
                             (mid - 0.18, mid + 0.18, 2.27, MOUTH[3]), (mid - 0.18, mid + 0.18, MOUTH[2], 2.09)]:
        LIGHTS_RING.append(part("light_panel", sbox(s, w0, w1, h0, h1, TAIL_M + 0.01, TAIL_M + 0.03),
                                ([1, 0, 0], [0, 0, -1], [0, 1, 0]), ENGINE, settings={"color": "#ff5a14", "brightness": 3.0}))
    for (w_, way) in [(HW_IN, -s), (HW_OUT, s)]:
        flat_tri(sbox(s, min(w_, mid), max(w_, mid), HT_END - 0.05, HT_END, TAIL_M, TAIL_M + (HW_OUT - HW_IN) / 2 * T30),
                 (way, 0, 0), AFT, EDGE)
    # The boom outside the trough, to a point.
    box_(sbox(s, 1.93, 2.165, 1.76, HB, TAIL_M, 18.3), BELLY)
    wedge(sbox(s, 1.93, 2.165, 1.76, HB, 18.3, 19.1), FWD, UP, BELLY)
# The beaver tail.
BT_W = 0.57
wedge(cbox(BT_W, 1.92, DECK, TAIL_M, 18.9), FWD, DOWN, TOP)
box_(cbox(BT_W, 1.86, 1.92, TAIL_M, 18.9), BELLY)
wedge(cbox(BT_W, RISE_H, 1.86, TAIL_M, 18.2), FWD, UP, BELLY)
for s in SIDES:
    flat_tri(sbox(s, 0.0, BT_W, 1.86, 1.92, 18.9, 18.9 + BT_W * T30), (s, 0, 0), AFT, EDGE)
# ---------------------------------------------------------------------------
# Landing gear, thin and light. The nose leg swings back into its well on a
# hinge servo behind two doors (build_kit.nose_gear); the main legs go
# straight up into theirs on pistons, as the F-35's do, behind a door each.
GEAR_MAT = "titanium"
NOSE_GEAR = build_kit.nose_gear(
    b, x0=X0, z_hinge=snap(Z(NOSE_GEAR_M)), y_hinge=snap(NG_HINGE_H * M), wheel_d=snap(NW_D * M),
    wheel_w=snap(NW_W * M), wheel_dx=snap(NW_DX * M), belly=snap(BELLY_H * M), roof=snap(NG_ROOF_H * M),
    well_w=snap(NG_W * M), fold=1, hinge_size=snap(NG_HS * M), steer_size=0.4, skin=snap(SK * M),
    wall=0.1, material=GEAR_MAT, hinge_material=MAT, leg_color=METAL, servo_color=GREY, door_color=BELLY,
    wheel_material=MAT, steer_torque=1000000.0, well_material=MAT)
NOSE_STEER = NOSE_GEAR["steer"]
for d_ in NOSE_GEAR["doors"]:
    b.parts[d_]["settings"]["control_surface"] = True
MAIN_TOP = 1.46                             # the main pistons' tops, m up
MAIN_TRAVEL = 1.28                          # how far the wheels rise, m
GEAR_PISTONS, MAIN_PISTONS, MAIN_DOORS = [], [], []


def door(s, w_hinge, w_edge, m0, m1, color, up=False, swing=100.0, surface=False, notch=None):
    """A door flush with the belly (or, up=True, with the deck) from w_edge
    out to its hinge at w_hinge (w_hinge may be the inner edge), on a door
    hinge servo along it; it swings `swing` degrees out into the air.
    notch: (w, m0, m1), a cut in its edge as far as w, for a leg to stand in."""
    inward = -1 if w_edge < w_hinge else 1
    across = [s * inward, 0, 0]
    vert = [0, -1, 0] if up else [0, 1, 0]
    hw = 0.07
    h0, h1 = (DECK - 0.07, DECK) if up else (BELLY_H, BELLY_H + 0.07)
    servo = part("door_hinge_servo", sbox(s, w_hinge, w_hinge + inward * hw, h0, h1, m0 + 0.006, m1 - 0.006),
                 (cross(across, vert), across, vert), color,
                 settings={"default_angle": 0.0, "positive_angle": -swing, "negative_angle": 0.0,
                           "speed": 300.0, "easing": 3000.0, "max_torque": 4000000.0,
                           "control_surface": surface, "when_idle": "Return to default angle"})
    h0, h1 = (DECK - SK, DECK) if up else (BELLY_H, BELLY_H + SK)
    pieces = [(w_edge, m0 + 0.006, m1 - 0.006)]
    if notch:
        pieces = [(w_edge, m0 + 0.006, notch[1]), (notch[0], notch[1], notch[2]), (w_edge, notch[2], m1 - 0.006)]
    for (w_, a_, c_) in pieces:
        box_(sbox(s, w_hinge + inward * hw, w_, h0, h1, a_, c_), color)
    return servo


DOORC = "#464c54"           # the belly's doors: a shade off it, so their lines show
for s in SIDES:
    sx0, sx1 = 1.10, 1.22
    piston = part("piston", sbox(s, sx0, sx1, MAIN_TOP - 0.12, MAIN_TOP, MAIN_M - 0.06, MAIN_M + 0.06),
                  ([1, 0, 0], [0, -1, 0], [0, 0, -1]), GREY, material=GEAR_MAT,
                  settings={"current_length": MAIN_TRAVEL * M, "target_length": 0.0, "max_length": MAIN_TRAVEL * M,
                            "speed": 1.2, "easing": 2.0, "max_force": 40000000.0,
                            "when_idle": "Return to starting length"})
    GEAR_PISTONS.append(piston)
    MAIN_PISTONS.append(piston)
    # The piston's mount, on the keel beside the weapon bay; the leg; the axle.
    box_(sbox(s, 1.05, sx1, MAIN_TOP, MAIN_TOP + 0.1, MAIN_M - 0.08, MAIN_M + 0.08), METAL, material=GEAR_MAT)
    axle_h = MW_D / 2
    box_(sbox(s, sx0, sx1, axle_h - 0.06, MAIN_TOP - 0.12, MAIN_M - 0.06, MAIN_M + 0.06), METAL, material=GEAR_MAT)
    box_(sbox(s, sx1, WHEEL_W[0], axle_h - 0.05, axle_h + 0.05, MAIN_M - 0.05, MAIN_M + 0.05), METAL, material=GEAR_MAT)
    part("wheel", sbox(s, WHEEL_W[0], WHEEL_W[1], 0.0, MW_D, MAIN_M - MW_D / 2, MAIN_M + MW_D / 2),
         IDENT, "#151515", material=MAT, settings={"free_spinning": True, "friction": 20.0})
    MAIN_DOORS.append(door(s, SLOT[1], SLOT[0] + 0.004, SLOT[2], SLOT[3], DOORC, surface=True,
                           notch=(sx1 + 0.02, MAIN_M - 0.08, MAIN_M + 0.08)))

# The weapon bay's doors: a front pair over the missiles and a back pair over
# the bombs, so a missile shot never opens the bombs' doors. The lift louvres
# in the deck behind the canopy, and the lift vent's doors in the belly.
MISSILE_DOORS = [door(s, BAY_W, 0.004, BAY_M[0], BAY_MID, DOORC) for s in SIDES]
BOMB_DOORS = [door(s, BAY_W, 0.004, BAY_MID, BAY_M[1], DOORC) for s in SIDES]
LOUVRES = [door(s, LIFT_W, 0.004, LIFT_M[0], LIFT_M[1], PANEL, up=True, swing=75.0, surface=True) for s in SIDES]
VENTS = [door(s, VENT_W, 0.004, VENT_M[0], VENT_M[1], DOORC, surface=True) for s in SIDES]
# Slats across the lift opening, under the louvres.
for k in range(5):
    m_ = LIFT_M[0] + 0.12 + k * 0.19
    box_(cbox(LIFT_W, ROOF + 0.045, DECK - 0.08, m_, m_ + 0.03), METAL)
# Sawtooth ends: a row of teeth on the skin at each end of the doors.
for (m_, way, w_, n_) in [(BAY_M[0], -1, BAY_W, 4), (BAY_M[1], 1, BAY_W, 4)]:
    tw = 2 * w_ / n_
    for k in range(n_):
        c_ = -w_ + (k + 0.5) * tw
        for sd in (1, -1):
            flat_tri(sbox(1, min(c_, c_ + sd * tw / 2), max(c_, c_ + sd * tw / 2), BELLY_H - 0.004, BELLY_H,
                          m_, m_ + way * 0.13), (sd, 0, 0), AFT if way > 0 else FWD, DOORC)
# A small red hourglass under the tail of the bay, as one YF-23 briefly wore.
for way in (1, -1):
    for sd in (1, -1):
        flat_tri(sbox(1, min(0, sd * 0.24), max(0, sd * 0.24), BELLY_H - 0.004, BELLY_H, 12.36 + way * 0.34, 12.36),
                 (sd, 0, 0), FWD if way > 0 else AFT, RED)

# Lift: the wide flat body is a wing too, and so are the leading-edge
# extensions (hidden inside the body).
box_(cbox(1.9, YC + 0.005, YC + 0.035, LX1, 13.6), TOP, ptype="aero_panel_dragless")
for s in SIDES:
    tri_panel(sbox(s, LXW0, LXW1, YC - 0.01, YC + 0.01, LX0 + 0.1, LX1), (s, 0, 0), FWD, TOP,
              ptype="aero_panel_triangle_dragless")

# ---------------------------------------------------------------------------
# Sensors, under the deck near the centre of mass.
SENS_H = DECK - 0.06
SM = 11.95
ATT = part("attitude_sensor", cbox(0.05, SENS_H - 0.1, SENS_H, SM, SM + 0.1), ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), DARK)
SPEED = part("speed_sensor", cbox(0.05, SENS_H - 0.1, SENS_H, SM + 0.15, SM + 0.25), ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), DARK)
ACCEL = part("impact_detector", cbox(0.05, SENS_H - 0.1, SENS_H, SM + 0.3, SM + 0.4), IDENT, DARK,
             settings={"threshold": 100000.0, "pulse": 0.1})
ALT = part("altitude_sensor", cbox(0.05, SENS_H - 0.1, SENS_H, SM + 0.45, SM + 0.55), IDENT, DARK)
DIST = part("distance_sensor", cbox(0.05, BELLY_H - 0.004, BELLY_H + 0.05, 11.90, 11.98),
            ([1, 0, 0], [0, 0, -1], [0, 1, 0]), DARK, settings={"range": 3000.0})

# Guns: one in the front of each hump, the barrel standing clear of the ramp.
GUNS = []
GUN_W = (HW_IN + HW_OUT) / 2
for s in SIDES:
    GUNS.append(part("machine_gun", sbox(s, GUN_W - 0.05, GUN_W + 0.05, 2.03, 2.13, 7.75, 8.5),
                     ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), DARK,
                     settings={"fire_rate": 25.0, "range": 1500.0, "unlimited_ammo": True}))

# The boarding ladder, on the left ahead of the inlet; it folds away.
LADDER = part("ladder", sbox(1, 1.02, 1.05, 0.05, DECK, 4.45, 4.80), ([0, 0, -1], [0, 1, 0], [1, 0, 0]), GREY)


# ---------------------------------------------------------------------------
# Logic parts: weightless and hidden once spawned, in rows on the floor in a
# corner of the pad, clear of the plane. The helpers are the J-27's.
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


# A Timer of no length never shows on (the game notes the input as on before
# it checks for the switch), so a one-tick edge is a Timer shorter than a tick.
EDGE = 0.001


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
    p_ = logic("pid_controller", {"kp": 0.0, "ki": rate, "kd": 0.0, "output_min": low, "output_max": high},
               {"setpoint": src})
    b.link(p_, "measurement", p_, "output")
    return p_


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
# Weapons, sensors and defences, from the fleet's shared kit (weapons_kit.py):
# four seeker missiles abreast in the front of the bay and two guided bombs
# in the back of it, each on a reload gate.
MISSILE_L, MISSILE_D = 2.375, 0.25          # m (any thinner and the game counts no drag on it)
BOMB_L, BOMB_D = 2.0, 0.25
MISSILE_BLAST, BOMB_BLAST = 60.0, 300.0     # m
RELOAD = 0.8                                # s
MISSILE_FLOOR = 20.0                        # m above the ground, at least, to fire
BOMB_FLOOR = 350.0                          # and to drop: clear of the bomb's own blast
STEALTH_SHARE = 0.25                        # enemy radars see it at this share of their range
RADAR_RANGE = 8000.0
arms = Arsenal(b, logic, gate, bgate, pad, key, material=MAT, white=WHITE, red=RED, dark=DARK, metal=METAL)
# The outer pair goes first, a side at a time.
for w_ in (0.72, 0.24):
    for s in SIDES:
        arms.missile(X0 + s * w_ * M, 1.62 * M, Z(BAY_MID - 0.05), (YC if w_ > 0.5 else ROOF) * M,
                     length=MISSILE_L * M, d=MISSILE_D * M, seek=missile_seek(delay=0.8, fuse=30.0),
                     blast=MISSILE_BLAST, reload=RELOAD, safe=2.0, push=12.0, burn=12.0, fins=0.4)
for s in SIDES:
    arms.bomb(X0 + s * 0.40 * M, 1.66 * M, Z(BAY_M[1] - 0.13), ROOF * M, length=BOMB_L * M, d=BOMB_D * M,
              seek=bomb_seek(), blast=BOMB_BLAST, reload=RELOAD, safe=2.0, push=4.0)
MISSILE_MASS, MISSILE_THRUST = arms.set_motors(14.0)
RADAR = arms.radar(cbox(0.18, 1.72, 1.90, 2.75, 3.11), RADAR_RANGE, color=DARK)
# Flares and chaff flush with the sloping belly under the engines.
for s in SIDES:
    for kind, m0 in (("Flares", 14.70), ("Chaff", 15.02)):
        hb = BELLY_H + (m0 + 0.25 - RISE_M) * (RISE_H - BELLY_H) / (TAIL_M - RISE_M)
        arms.dispenser(sbox(s, 1.20, 1.45, hb, hb + 0.22, m0, m0 + 0.25), kind)
ECM = arms.ecm(cbox(0.12, 1.50, 1.70, 3.15, 3.55))
STEALTH = arms.stealth(cbox(0.12, 1.72, 1.90, 3.25, 3.50), STEALTH_SHARE)
POD = arms.targeting_pod(cbox(0.10, 1.40, 1.60, 2.85, 3.05))

# ---------------------------------------------------------------------------
# A weigh-in (overlaps counted twice): the weight, where its centre is, and
# where the lift centres. As the F-35's.
FILL = {"wedge": 0.5, "corner_wedge": 1 / 6, "inverse_corner": 5 / 6, "hemisphere": 0.5236, "cylinder": 0.785, "cone": 0.262, "pipe": 0.283,
        "half_cylinder": 0.785, "half_cone": 0.262, "half_frustum": 0.458, "aero_panel_triangle_dragless": 0.5,
        "aero_panel_triangle_skin": 0.5, "servo": 0.5, "sweep_actuator": 0.5, "door_hinge_servo": 0.5, "piston": 0.5,
        "wheel": 0.5, "light_panel": 0.5, "impact_detector": 0.4, "explosive_block": 0.8, "reload_gate": 0.8,
        "ladder": 0.3, "ejection_seat": 0.4, "attitude_sensor": 0.3, "speed_sensor": 0.3, "distance_sensor": 0.3,
        "altitude_sensor": 0.3, "machine_gun": 0.3, "seeker": 0.4, "thruster": 0.4, "solid_rocket": 0.5, "radar": 0.45,
        "countermeasures": 0.6, "ecm_pod": 0.5, "stealth_system": 0.5, "brake": 0.5}
LOGIC = {"gamepad_input", "input_block", "number_gate", "boolean_gate", "pid_controller", "pwm_generator",
         "camera", "hud_indicator", "mouse_click"}


def weigh(parts):
    mass = mx = my = mz = area = az = 0.0
    for p_ in parts:
        if p_["type"] in LOGIC and not (p_.get("settings") or {}).get("visible_after_spawn"):
            continue
        sx, sy, sz = p_["size"]
        m_ = sx * sy * sz / 64.0 * FILL.get(p_["type"], 1.0) * material_density(p_["material"])
        mass += m_
        mx += m_ * p_["pos"][0]
        my += m_ * p_["pos"][1]
        mz += m_ * p_["pos"][2]
        if p_["type"].startswith("aero_panel") and abs(p_["y_axis"][1]) > 0.5:
            a = sx * sz / 16.0 * (0.5 if "triangle" in p_["type"] else 1.0)
            z = p_["pos"][2] - (p_["z_axis"][2] * sz / 6.0 if "triangle" in p_["type"] else 0.0)
            area += a
            az += a * z
    return mass, (mx / mass, my / mass, mz / mass), (az / area if area else 0.0), area


# The centre of mass comes out here in the game (tools/shrike_test.gd ground
# prints it); the thrust, lift and balance below are laid out round it.
WEIGH = weigh(b.parts)
MASS = float(os.environ.get("SHRIKE_MASS", MASS_KG))
CG_M, CG_H = CG
WEIGHT = MASS * 9.81

# ===========================================================================
# Engines, hidden thrusters and the flight controls: the F-35's control laws
# (tools/make_f35.py), with two engines, the V-tail in place of its
# tailplanes and fins, the ramps in place of its nozzle, and the Dart's g
# limits, as a jet this small and light can pull far more g than its parts
# or its pilot stand.
DRY = 120000.0             # N, each engine, the right trigger
BURN = 2700000.0           # N, each engine, the left trigger on top
A_MAX = 64.0               # m/s^2: the afterburners push it along its path no harder than 6.5 g
TOP_SPEED = 1990.0         # m/s, just short of the game's limit (2000)
ALPHA_TW = 4.0             # thrust to weight allowed far past the stall
REVERSE = 0.5              # reverse thrust on the ground, a share of the dry thrust
GEAR_UP_AT = 25.0
GEAR_DOWN_AT = 18.0
DIFF_THRUST = 0.15         # the most each side's dry throttle moves for yaw

VEC = (20.0, 45.0)         # degrees the ramps tilt for pitch (normal, hyper)
VEC_GROUND = 15.0
YAW_VEC = (8.0, 35.0)      # degrees of sideways push for yaw (hidden)
STAB = (20.0, 45.0)        # the tails' limit
STAB_ROLL = 0.4            # share of the roll command the tails take (each against the other)
STAB_YAW = 0.6             # and of the yaw command
FLAP = (25.0, 50.0)
PITCH_RATE = (60.0, 200.0)     # deg/s the stick asks for, at most
PITCH_G = (12.0, 18.0)         # and no more than this
G_PULL = 18.5              # g on the accelerometer past which the stick is eased off
G_BAND = 6.0               # and gone this much past it
DC_G_PULL = 70.0           # decoupled
ROLL_RATE = (240.0, 360.0)
YAW_RATE = (20.0, 80.0)
YAW_G = (3.0, 8.0)
AOA_LIMIT = 28.0           # normal mode: past this the stick is eased off
FLAP_DROOP = 15.0
SCHED = float(os.environ.get("SHRIKE_SCHED", 0.22))   # surfaces on a jet this small turn it that much harder per degree
KV = 2600.0                # N of vectored push per unit of pitch command
KY = 2200.0                # per unit of yaw command
KRP = 260.0                # each roll post, per unit of roll command
# Game-style reaction control, as on the F-35: hidden jets that add to the
# surfaces and the vectoring. Caps in N (normal, hyper).
PITCH_RCS = (70000.0, 160000.0)
YAW_RCS = (40000.0, 100000.0)
ROLL_POST = (1.0, 3.0)
VERT_CAP = 200000.0
SIDE_CAP = 130000.0
ROLL_CAP = 80000.0
VERT_RATING = 4000000.0    # decoupled, they may push this hard
SIDE_RATING = 2400000.0
ROLL_RATING = 320000.0
DC_RATE = {"pitch": 180.0, "roll": 360.0, "yaw": 150.0}
# VTOL.
VTOL_CLIMB = 12.0
VTOL_SINK = 20.0
VTOL_DRIFT = 1.5
VTOL_DRIFT_MAX = 10.0
VTOL_EXIT = 110.0
VTOL_ENTER = 80.0
VTOL_TILT = 15.0
PARK_SPEED = 3.0           # m/s: the wheels brake by themselves below this
HOVER_RAMP = 40.0          # degrees the ramps droop in a hover
LIFT_RATING = 2.5 * WEIGHT
ASSIST_G = (1.5, 4.0)      # g of straight lift the fan and vent add at full stick in flight (normal, hyper)
LIFT_F_M, LIFT_R_M = 8.0, 13.2
ROLL_W_POS = 5.0

LOOK = ([-1, 0, 0], [0, 1, 0], [0, 0, -1])
THRUST, BURNER = {}, {}
for s in SIDES:
    e_w = (HW_IN + HW_OUT) / 2
    THRUST[s] = part("thruster", sbox(s, e_w - 0.2, e_w + 0.2, CG_H - 0.2, CG_H + 0.2, 15.9, 16.1), LOOK, ENGINE,
                     settings={"thrust": DRY, "ideal": True})
    BURNER[s] = part("thruster", sbox(s, e_w - 0.2, e_w + 0.2, CG_H - 0.2, CG_H + 0.2, 16.1, 16.3), LOOK, ENGINE,
                     settings={"thrust": BURN, "ideal": True})
# Positive throttle pushes the tail down (the nose up).
VERT = part("thruster", cbox(0.08, CG_H - 0.04, CG_H + 0.04, 16.5, 16.65), ([-1, 0, 0], [0, 0, 1], [0, 1, 0]), ENGINE,
            settings={"thrust": VERT_RATING, "ideal": True})
# Positive throttle pushes the tail to the left (+X): the nose right.
YAW = part("thruster", cbox(0.04, CG_H - 0.08, CG_H + 0.08, 16.7, 16.85), ([0, 0, 1], [0, 1, 0], [-1, 0, 0]), ENGINE,
           settings={"thrust": SIDE_RATING, "ideal": True})
# Something for those two to sit on, across the back between the keels.
box_(cbox(1.05, CG_H - 0.03, CG_H + 0.03, 16.4, 16.96), DARK)
# Lift: a fan under the louvres and a vent behind the bay; positive throttle
# pushes up.
UPWARD = ([1, 0, 0], [0, 0, 1], [0, -1, 0])
LIFT_F = part("thruster", cbox(0.14, ROOF - 0.16, ROOF, LIFT_F_M - 0.14, LIFT_F_M + 0.14), UPWARD, ENGINE,
              settings={"thrust": LIFT_RATING, "ideal": True})
LIFT_R = part("thruster", cbox(0.14, DECK - 0.26, DECK - 0.06, LIFT_R_M - 0.14, LIFT_R_M + 0.14), UPWARD, ENGINE,
              settings={"thrust": LIFT_RATING, "ideal": True})
# Roll posts in the outer wings: positive pushes that wing up.
ROLLS = {}
for s in SIDES:
    m_mid = (le_at(ROLL_W_POS) + te_at(ROLL_W_POS)) / 2
    ROLLS[s] = part("thruster", sbox(s, ROLL_W_POS - 0.04, ROLL_W_POS + 0.04, YC - 0.04 + OUT_DY, YC + 0.04 + OUT_DY,
                                     m_mid - 0.05, m_mid + 0.05), UPWARD, BELLY,
                    settings={"thrust": ROLL_RATING, "ideal": True})

if SHAPE_ONLY:
    b.write(OUT)
    print("shape: %d parts, ~%.2f t, centre of mass %.2f m back %.2f up, lift centre %.2f m back, panels %.0f m2" % (
        len(b.parts), WEIGH[0] / 1000, to_m(WEIGH[1][2]), WEIGH[1][1] / M, to_m(WEIGH[2]), WEIGH[3]))
    sys.exit(0)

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

# Hyper mode: full throttle and full afterburner, or LB (or H) on and off.
pad_lb = pad("LB / L1", mode="Toggle")
key_h = key("H", mode="Toggle")
hyper_switch = bgate("XOR", P(pad_lb), P(key_h))
burn_full = gate("Compare", R(burn_wanted), value=0.9)
hyper_auto = bgate("AND", T(full_power), T(burn_full))
hyper = bgate("OR", (hyper_switch, "result"), (hyper_auto, "result"))
hyper_n = gate("Multiply", (hyper, "result"), value=1.0)
hb = lag(R(hyper_n), 4.0)


def count(signal):
    """How many times a signal has switched on. The first PID gives the
    signal's rate of change, one over the length of a tick on the tick it
    switches on; the second adds that up over time, which makes exactly 1 at
    any physics rate. (Counting ticks themselves, as the F-35 does, adds 2 at
    120 steps a second, and an even count never switches anything.)"""
    step = logic("pid_controller", {"kp": 0.0, "ki": 0.0, "kd": -1.0, "output_min": 0.0, "output_max": 1.0e6},
                 {"measurement": signal})
    return logic("pid_controller", {"kp": 0.0, "ki": 1.0, "kd": 0.0, "output_min": 0.0, "output_max": 1.0e6},
                 {"setpoint": O(step)})


# L3 (or N): a tap turns decoupled flight on and off; held for a second, it
# steps the wings' sweep mode instead (morphing wings). A tap is a press let
# go within 0.8 s. An odd count of taps is on.
l3_held = bgate("OR", P(pad("Left stick click (L3)")), P(key("N")))
l3_recent = bgate("Timer", (l3_held, "result"), seconds=0.8)
l3_up = bgate("Timer", (bgate("NOT", (l3_held, "result")), "result"), seconds=EDGE)
l3_tap = bgate("AND", (l3_up, "result"), (l3_recent, "result"))
taps = count((l3_tap, "result"))
taps_r = gate("Add", O(taps), value=0.5)
dc_odd = gate("Modulo", R(taps_r), value=2.0)
decoupled = gate("Compare", R(dc_odd), value=1.0)
dc_n = gate("Multiply", (decoupled, "is_true"), value=1.0)
db = lag(R(dc_n), 3.0)                         # blends in and out over about a third of a second
l3_n = gate("Multiply", (l3_held, "result"), value=1.0)
l3_long_s = lag(R(l3_n), 1.0)
l3_long = gate("Compare", O(l3_long_s), value=0.63)    # held about a second
l3_long_go = bgate("Timer", T(l3_long), seconds=EDGE)   # one tick as it gets there

# Guns: Triangle (or the left mouse button).
guns_on = bgate("OR", P(pad("Y / Triangle")), P(logic("mouse_click", {"button": "Left", "mode": "Hold"})))
for g in GUNS:
    b.link(g, "fire", guns_on, "result")


def blend(pair):
    """normal + hb x (hyper - normal), as a gate."""
    n, h = pair
    part_ = gate("Multiply", O(hb), value=h - n)
    return gate("Add", R(part_), value=n)


# Speed, height and the airflow.
v_floor = gate("Max", (SPEED, "speed"), value=60.0)
v2 = gate("Multiply", (SPEED, "speed"), (SPEED, "speed"))
fwd_floor = gate("Max", (SPEED, "forward"), value=30.0)
aoa_raw = gate("Divide", (SPEED, "upward"), R(fwd_floor))
aoa = gate("Multiply", R(aoa_raw), value=-57.2958)
up_abs = gate("Absolute value", (SPEED, "upward"))
side_abs = gate("Absolute value", (SPEED, "sideways"))
across = gate("Add", R(up_abs), R(side_abs))
fwd_part = gate("Multiply", (SPEED, "forward"), value=0.577)
off_raw = gate("Subtract", R(across), R(fwd_part))
v_any = gate("Max", (SPEED, "speed"), value=30.0)
off_flow = gate("Divide", R(off_raw), R(v_any))

h_frac = gate("Multiply", (ALT, "altitude"), value=-1.0 / (32.0 * 8500.0))
sig = gate("Add", R(h_frac), value=1.0)
sig = gate("Max", R(sig), value=0.0)
for _ in range(5):
    sig = gate("Multiply", R(sig), R(sig))
q_est = gate("Multiply", R(v2), R(sig))
q_floor = gate("Max", R(q_est), value=1.0)

k_const = gate("Constant", value=120.0 * SCHED)
sched_slow = gate("Divide", R(k_const), R(v_floor))
sched_slow = gate("Min", R(sched_slow), value=1.3 * SCHED)
k2_const = gate("Constant", value=50000.0 * SCHED)
sched_fast = gate("Divide", R(k2_const), R(q_floor))
sched = gate("Min", R(sched_slow), R(sched_fast))
# What the belly's height finder reads on the ground.
GROUND_READ = BELLY_H
v_over = gate("Subtract", (SPEED, "speed"), value=25.0)
v_share = gate("Multiply", R(v_over), value=1.0 / 30.0)
v_fade = gate("Clamp", R(v_share), value=1.0)
h_over = gate("Subtract", (DIST, "distance"), value=GROUND_READ + 0.5)
h_share = gate("Multiply", R(h_over), value=1.0 / 6.0)
h_fade = gate("Clamp", R(h_share), value=1.0)
fade = gate("Min", R(v_fade), R(h_fade))
one = gate("Constant", value=1.0)
unfade = gate("Subtract", R(one), R(fade))
not_db = gate("Subtract", R(one), O(db))     # 1 in normal flight, 0 decoupled
dc_fly = gate("Multiply", O(db), R(fade))    # decoupled, and only once flying


def dc_blend(src, decoupled_value):
    """src in normal flight, eased to decoupled_value in decoupled flight."""
    gap = gate("Subtract", R(gate("Constant", value=decoupled_value)), R(src))
    return gate("Add", R(src), R(gate("Multiply", R(gap), O(db))))


def gain(k):
    """1 in normal flight, k when decoupled and flying."""
    return gate("Add", R(gate("Multiply", R(dc_fly), value=k - 1.0)), value=1.0)


def boost(cap, dc_cap):
    """A hidden jet's cap: `cap` in normal flight, `dc_cap` decoupled."""
    return gate("Add", R(gate("Multiply", R(dc_fly), value=dc_cap - cap)), value=cap)


# VTOL: RB (or V) starts a hover at or below VTOL_ENTER m/s forward; held, it
# climbs; let go, it holds its height. D-pad down (or Q) brings it down. It
# ends by itself past VTOL_EXIT m/s forward, or once it has sat on the
# ground for a moment with nothing held.
pad_rb = pad("RB / R1")
key_v = key("V")
rb_held = bgate("OR", P(pad_rb), P(key_v))
pad_down = pad("D-pad down")
key_q = key("Q")
down_held = bgate("OR", P(pad_down), P(key_q))
slow_enough = gate("Compare", R(gate("Constant", value=VTOL_ENTER)), (SPEED, "forward"))
vtol_go = bgate("AND", (rb_held, "result"), T(slow_enough))
too_fast = gate("Compare", (SPEED, "forward"), value=VTOL_EXIT)
on_ground = bgate("NOT", T(gate("Compare", (DIST, "distance"), value=GROUND_READ + 0.7)))
# Landed, the hover ends once RB and D-pad down are both let go: still held
# down, D-pad down would turn straight into reverse thrust.
nothing_held = bgate("NOT", (bgate("OR", (rb_held, "result"), (down_held, "result")), "result"))
resting = bgate("AND", (on_ground, "result"), (nothing_held, "result"))
rest_n = gate("Multiply", (resting, "result"), value=1.0)
rest_s = lag(R(rest_n), 2.0)
rested = gate("Compare", O(rest_s), value=0.95)
vtol_stop = bgate("OR", T(too_fast), T(rested))
vtol = bgate("Latch")
b.link(vtol, "a", vtol_go, "result")
b.link(vtol, "b", vtol_stop, "result")
vtol_n = gate("Multiply", (vtol, "result"), value=1.0)
vb = lag(R(vtol_n), 1.0)                        # blends in and out over a second
# The hover's share fades out from VTOL_ENTER to VTOL_EXIT m/s forward.
fwd_room = gate("Multiply", (SPEED, "forward"), value=-1.0 / (VTOL_EXIT - VTOL_ENTER))
fwd_room = gate("Add", R(fwd_room), value=VTOL_EXIT / (VTOL_EXIT - VTOL_ENTER))
fwd_room = gate("Clamp", R(fwd_room), value=1.0)
hover = gate("Multiply", O(vb), R(fwd_room))
not_hover = gate("Subtract", R(one), R(hover))

# Vertical speed from the height, smoothed.
dhdt = logic("pid_controller", {"kp": 0.0, "ki": 0.0, "kd": -1.0, "output_min": -2000.0, "output_max": 2000.0},
             {"measurement": (ALT, "altitude")})
vz = lag(O(dhdt), 8.0, -2000.0, 2000.0)
# What the hover asks: climb while RB is held (eased in), sink while D-pad
# down is held (slower near the ground), otherwise hold.
climb_n = gate("Multiply", (rb_held, "result"), value=1.0)
climb_s = lag(R(climb_n), 0.8)
climb = gate("Multiply", O(climb_s), value=VTOL_CLIMB)
sink_room = gate("Subtract", (DIST, "distance"), value=GROUND_READ)
sink_room = gate("Multiply", R(sink_room), value=0.15)
sink_room = gate("Add", R(sink_room), value=0.4)
sink_room = gate("Min", R(sink_room), value=VTOL_SINK)
sink = gate("Multiply", (down_held, "result"), R(sink_room))
vz_ask = gate("Subtract", R(climb), R(sink))
# The height to hold: it follows the height while climbing or sinking and
# stays put once nothing is held.
moving = bgate("OR", (rb_held, "result"), (down_held, "result"))
moving_or_off = bgate("OR", (moving, "result"), (bgate("NOT", (vtol, "result")), "result"))
hold_h = logic("pid_controller", {"kp": 0.0, "ki": 6.0, "kd": 0.0, "output_min": -1000.0, "output_max": 20000.0})
hold_src = gate("Select", (moving_or_off, "result"), (ALT, "altitude"), O(hold_h))
b.link(hold_h, "setpoint", hold_src, "result")
b.link(hold_h, "measurement", hold_h, "output")
h_err = gate("Subtract", O(hold_h), (ALT, "altitude"))
h_fix = gate("Multiply", R(h_err), value=0.8)
h_fix = sym_clamp(h_fix, 4.0)
still = bgate("NOT", (moving, "result"))
h_fix = gate("Multiply", R(h_fix), (still, "result"))
vz_target = gate("Add", R(vz_ask), R(h_fix))
lift_pid = logic("pid_controller", {"kp": 0.25, "ki": 0.15, "kd": 0.0, "output_min": -0.8, "output_max": 1.2},
                 {"setpoint": R(vz_target), "measurement": O(vz)})
# The lift: the weight, over the cosine of the tilt, plus the correction.
pitch_r = gate("Multiply", (ATT, "pitch"), value=1.0 / 57.2958)
roll_r = gate("Multiply", (ATT, "roll"), value=1.0 / 57.2958)
p2 = gate("Multiply", R(pitch_r), R(pitch_r))
r2_ = gate("Multiply", R(roll_r), R(roll_r))
tilt2 = gate("Add", R(p2), R(r2_))
cos_t = gate("Multiply", R(tilt2), value=-0.5)
cos_t = gate("Add", R(cos_t), value=1.0)
cos_t = gate("Max", R(cos_t), value=0.6)
lift_g = gate("Add", O(lift_pid), value=1.0)
lift_g = gate("Divide", R(lift_g), R(cos_t))
lift_total = gate("Multiply", R(lift_g), R(hover))
lift_total = gate("Multiply", R(lift_total), value=WEIGHT)

# Hover attitude: the stick asks for pitch and bank angles, D-pad for a turn.
# With the stick centred it leans against any drift, so a hover stays over
# one spot; the lean fades out as the stick moves.
def drift_lean(stick, drift, sign):
    lean = sym_clamp(gate("Multiply", drift, value=sign * VTOL_DRIFT), VTOL_DRIFT_MAX)
    free = gate("Subtract", R(one), R(gate("Clamp", R(gate("Absolute value", R(stick))), value=1.0)))
    return gate("Add", R(gate("Multiply", R(stick), value=VTOL_TILT)), R(gate("Multiply", R(lean), R(free))))
vp_pid = logic("pid_controller", {"kp": 0.06, "ki": 0.02, "kd": 0.05, "output_min": -0.6, "output_max": 0.6},
               {"setpoint": R(drift_lean(pitch_in, (SPEED, "forward"), 1.0)), "measurement": (ATT, "pitch")})
vr_pid = logic("pid_controller", {"kp": 0.06, "ki": 0.02, "kd": 0.05, "output_min": -0.6, "output_max": 0.6},
               {"setpoint": R(drift_lean(roll_in, (SPEED, "sideways"), -1.0)), "measurement": (ATT, "roll")})
vy_pid = logic("pid_controller", {"kp": 0.02, "ki": 0.01, "kd": 0.0, "output_min": -0.6, "output_max": 0.6},
               {"setpoint": R(gate("Multiply", R(yaw_in), value=30.0)), "measurement": (ATT, "yaw_rate")})
# Pitch: the lift moves between the fan and the nozzle. The share at the
# front balances the weight about the centre of mass, the PID trims it.
FRONT_SHARE = (LIFT_R_M - CG_M) / (LIFT_R_M - LIFT_F_M)
front = gate("Add", O(vp_pid), value=FRONT_SHARE)
front = gate("Clamp", R(front), value=1.0)
back = gate("Subtract", R(one), R(front))
# In flight the lift fan and the nozzle add a straight push along the
# jet's up with the stick (a game enhancement): it adds to the wings' lift
# in a turn, balanced about the centre of mass so it turns the path, not
# the nose.
assist_k = gate("Multiply", O(hb), value=(ASSIST_G[1] - ASSIST_G[0]) * WEIGHT)
assist_k = gate("Add", R(assist_k), value=ASSIST_G[0] * WEIGHT)
assist = gate("Multiply", R(pitch_in), R(assist_k))
assist = gate("Multiply", R(assist), R(not_hover))
assist = gate("Multiply", R(assist), R(not_db))        # decoupled, the stick only turns the jet
clear_of_ground = gate("Compare", (DIST, "distance"), value=GROUND_READ + 4.0)
assist = gate("Multiply", R(assist), T(clear_of_ground))   # not on the runway: it would rock the jet on its wheels
lift_f = gate("Add", R(gate("Multiply", R(lift_total), R(front))), R(gate("Multiply", R(assist), value=FRONT_SHARE)))
lift_r = gate("Add", R(gate("Multiply", R(lift_total), R(back))), R(gate("Multiply", R(assist), value=1.0 - FRONT_SHARE)))
b.link(LIFT_F, "throttle", gate("Multiply", R(lift_f), value=1.0 / LIFT_RATING), "result")
b.link(LIFT_R, "throttle", gate("Multiply", R(lift_r), value=1.0 / LIFT_RATING), "result")
hover_on = gate("Compare", R(hover), value=0.001)
assisting = gate("Compare", R(gate("Absolute value", R(assist))), value=1000.0)
lift_on = bgate("OR", T(hover_on), T(assisting))
b.link(LIFT_F, "on", lift_on, "result")
b.link(LIFT_R, "on", lift_on, "result")


def stability_axis(stick, rate_limit, measured, pid_settings, direct_gain, extra=None, share=None):
    """The J-27's: rate command, attitude hold for one axis; the stick moves
    the surfaces straight at low speed. Returns (the surfaces' command in
    degrees, the vectoring's command in the same units, unscheduled)."""
    own = fade if share is None else share[0]
    own_un = unfade if share is None else share[1]
    cmd = gate("Multiply", R(stick), R(rate_limit))
    if extra is not None:
        cmd = gate("Add", R(cmd), R(extra))
    err = gate("Subtract", R(cmd), measured)
    err_f = gate("Multiply", R(err), R(own))
    setpoint = gate("Add", measured, R(err_f))
    pid = logic("pid_controller", pid_settings, {"setpoint": R(setpoint), "measurement": measured})
    flying = gate("Multiply", O(pid), R(sched))
    direct = gate("Multiply", R(stick), value=direct_gain)
    direct_f = gate("Multiply", R(direct), R(own_un))
    surfaces = gate("Add", R(flying), R(direct_f))
    vec_fly = gate("Multiply", O(pid), R(own))
    vectoring = gate("Add", R(vec_fly), R(direct_f))
    return surfaces, vectoring, pid


# Pitch: the rate the stick asks for, no more than the g limit allows, as on
# the Dart; in normal mode eased off past AOA_LIMIT degrees of angle of attack.
g_lim = blend(PITCH_G)
g_lim_k = gate("Multiply", R(g_lim), value=9.81 * 57.2958)
g_rate = gate("Divide", R(g_lim_k), R(v_floor))
r_lim = blend(PITCH_RATE)
# In hyper mode, slow, the g limit no longer holds the nose: below about
# 140 m/s it pitches as fast as the stick asks (past the stall the path
# hardly turns, so the g stays low), blending back to the limit by 180.
slow = gate("Multiply", (SPEED, "speed"), value=-1.0 / 40.0)
slow = gate("Add", R(slow), value=180.0 / 40.0)
slow = gate("Clamp", R(slow), value=1.0)
slow_rate = gate("Multiply", R(slow), O(hb))
slow_rate = gate("Multiply", R(slow_rate), value=PITCH_RATE[1])
pitch_rate = gate("Max", R(g_rate), R(slow_rate))
pitch_rate = gate("Min", R(pitch_rate), R(r_lim))
pitch_rate = dc_blend(pitch_rate, DC_RATE["pitch"])
# And whatever the speed, past G_PULL on the accelerometer the stick's ask is
# cut back, to nothing G_BAND further on. Decoupled, the jet may be flung
# broadside to the air as a brake, as the F-35 is, up to DC_G_PULL.
g_meas = gate("Subtract", (ACCEL, "acceleration"), R(boost(G_PULL, DC_G_PULL)))
g_meas = gate("Multiply", R(g_meas), value=1.0 / G_BAND)
g_meas = gate("Clamp", R(g_meas), value=1.0)
g_keep = gate("Subtract", R(one), R(g_meas))
pitch_rate = gate("Multiply", R(pitch_rate), R(g_keep))
bank = gate("Multiply", (ATT, "roll"), value=1.0 / 57.2958)
bank_sq = gate("Multiply", R(bank), R(bank))
bank_f = gate("Multiply", R(bank_sq), value=1.0 / 3.0)
bank_f1 = gate("Add", R(bank_f), value=1.0)
bank_tan = gate("Multiply", R(bank), R(bank_f1))
bank_tan = sym_clamp(bank_tan, 1.73)
turn_pitch = gate("Multiply", R(bank_tan), (ATT, "yaw_rate"))
normal_share = gate("Subtract", R(one), O(hb))
aoa_over = gate("Subtract", R(aoa), value=AOA_LIMIT)
aoa_over = gate("Max", R(aoa_over), value=0.0)
aoa_under = gate("Add", R(aoa), value=15.0)
aoa_under = gate("Min", R(aoa_under), value=0.0)
aoa_push = gate("Add", R(aoa_over), R(aoa_under))
aoa_guard = gate("Multiply", R(aoa_push), value=-6.0)
aoa_guard = gate("Multiply", R(aoa_guard), R(normal_share))
aoa_guard = gate("Multiply", R(aoa_guard), R(fade))
pitch_extra = gate("Add", R(turn_pitch), R(aoa_guard))
pitch_extra = gate("Multiply", R(pitch_extra), R(not_db))   # decoupled: no turn help, no AoA guard
P_raw, PV_raw, P_PID = stability_axis(pitch_in, pitch_rate, (ATT, "pitch_rate"),
                                      {"kp": 2.5, "ki": 1.5, "kd": 0.0, "output_min": -150.0, "output_max": 150.0},
                                      30.0, extra=pitch_extra)
# On the runway, past 11 degrees nose up the stick is eased off: the tail
# would touch the runway at about 14.
over_nine = gate("Subtract", (ATT, "pitch"), value=11.0)
over_pos = gate("Max", R(over_nine), value=0.0)
guard_full = gate("Multiply", R(over_pos), value=15.0)
guard = gate("Multiply", R(guard_full), R(unfade))
P_ = gate("Subtract", R(P_raw), R(guard))
PV_ = gate("Subtract", R(PV_raw), R(guard))
# Roll: fast, less so when fast.
roll_cap = gate("Constant", value=90000.0)
roll_fast = gate("Divide", R(roll_cap), R(v_floor))
roll_lim = blend(ROLL_RATE)
roll_rate = gate("Min", R(roll_fast), R(roll_lim))
roll_rate = dc_blend(roll_rate, DC_RATE["roll"])
R_, RV_, R_PID = stability_axis(roll_in, roll_rate, (ATT, "roll_rate"),
                                {"kp": 1.0, "ki": 0.6, "kd": 0.0, "output_min": -200.0, "output_max": 200.0}, 30.0)
# Yaw: the D-pad asks for a turn; the sideslip asks for a turn into the
# airflow, as fins would.
yaw_g_k = gate("Multiply", R(blend(YAW_G)), value=9.81 * 57.2958)
side_rate = gate("Divide", R(yaw_g_k), R(v_floor))
yaw_rate = gate("Min", R(side_rate), R(blend(YAW_RATE)))
yaw_rate = dc_blend(yaw_rate, DC_RATE["yaw"])
slip = gate("Divide", (SPEED, "sideways"), R(fwd_floor))
slip_deg = gate("Multiply", R(slip), value=57.2958 * 2.0)
slip_lim = sym_clamp(slip_deg, 12.0)
slip_cmd = gate("Multiply", R(slip_lim), R(h_fade))
slip_cmd = gate("Multiply", R(slip_cmd), R(normal_share))
slip_cmd = gate("Multiply", R(slip_cmd), R(not_db))       # decoupled: no turning into the airflow
v_unfade = gate("Subtract", R(one), R(v_fade))
Y_, YV_, Y_PID = stability_axis(yaw_in, yaw_rate, (ATT, "yaw_rate"),
                                {"kp": 4.0, "ki": 1.0, "kd": 0.0, "output_min": -160.0, "output_max": 160.0}, 30.0,
                                extra=slip_cmd, share=(v_fade, v_unfade))

# ---------------------------------------------------------------------------
# The engines. The afterburners: held to ALPHA_TW times the weight far past the
# stall, easing off in the last few m/s short of the game's top speed, and
# lighting up and dying away over a second or so. As on the J-27, it pushes
# the jet along its path no harder than A_MAX: past the game's 20 g crash
# limit the tail surfaces would wear out. There is no limit on how hard it
# turns.
top_k = gate("Constant", value=TOP_SPEED + 2.0)
top_room = gate("Subtract", R(top_k), (SPEED, "speed"))
top_share = gate("Multiply", R(top_room), value=1.0 / 6.0)
top_cap = gate("Clamp", R(top_share), value=1.0)
ALPHA_SHARE = max(0.0, (ALPHA_TW * WEIGHT - 2 * DRY) / (2 * BURN))
off_k = gate("Constant", value=0.1)
off_lo = gate("Constant", value=-0.1)
alpha_map = gate("Map range", R(off_flow), R(off_lo), R(off_k))
alpha_map = gate("Clamp", R(alpha_map), value=1.0)
alpha_cut = gate("Multiply", R(alpha_map), value=1.0 - ALPHA_SHARE)
alpha_cap = gate("Subtract", R(one), R(alpha_cut))
burn_target = gate("Min", R(burn_wanted), R(top_cap))
burn_target = gate("Min", R(burn_target), R(alpha_cap))
# Acceleration along the path (the speed's rate), smoothed, as on the J-27.
dvdt = logic("pid_controller", {"kp": 0.0, "ki": 0.0, "kd": -1.0, "output_min": -5000.0, "output_max": 5000.0},
             {"measurement": (SPEED, "speed")})
dv_s = lag(O(dvdt), 20.0, -5000.0, 5000.0)
a_over = gate("Subtract", O(dv_s), value=A_MAX)
a_over = gate("Max", R(a_over), value=0.0)
a_cut = gate("Multiply", R(a_over), value=0.5)
burn_target = gate("Subtract", R(burn_target), R(a_cut))
burn_lag = lag(R(burn_target), 0.8)
burn = gate("Min", O(burn_lag), R(alpha_cap))
burning = gate("Compare", R(burn), value=0.002)
# And the dry throttle near the top speed too.
dry_thr = gate("Min", R(throttle), R(top_cap))

# Reverse thrust on the ground: D-pad down (or Q) pushes it back.
rev_low = bgate("NOT", T(gate("Compare", (DIST, "distance"), value=GROUND_READ + 1.5)))
reversing = bgate("AND", (down_held, "result"), (rev_low, "result"))
reversing = bgate("AND", (reversing, "result"), (bgate("NOT", (vtol, "result")), "result"))
not_reversing = bgate("NOT", (reversing, "result"))
rev_part = gate("Multiply", (reversing, "result"), value=-REVERSE)

# The main wheels brake by themselves with the throttle closed, below
# PARK_SPEED on the ground, so it stays where it is parked. (No faster: wheel
# blocks take a carrier's moving deck for still ground, and a jet braked there
# slides along it.) tools/finish_shrike.py joins this to the wheel blocks.
idle = bgate("NOT", T(gate("Compare", R(throttle), value=0.02)))
slow = bgate("NOT", T(gate("Compare", (SPEED, "speed"), value=PARK_SPEED)))
parked = bgate("AND", (idle, "result"), (slow, "result"))
parked = bgate("AND", (parked, "result"), (rev_low, "result"))
parked = bgate("AND", (parked, "result"), (not_reversing, "result"))
parked = bgate("AND", (parked, "result"), (bgate("NOT", (vtol, "result")), "result"))
park = gate("Multiply", (parked, "result"), value=1.0)

# Vectoring: the pitch command pushes the tail up or down, no more than the
# engine's push turned through the nozzle's limit.
vec_deg = blend(VEC)
vec_air = gate("Multiply", R(vec_deg), R(fade))
vec_gnd = gate("Multiply", R(unfade), value=VEC_GROUND)
vec_lim = gate("Add", R(vec_air), R(vec_gnd))
vec_rad = gate("Multiply", R(vec_lim), value=1.0 / 57.2958)
vr2 = gate("Multiply", R(vec_rad), R(vec_rad))
vr2_6 = gate("Multiply", R(vr2), value=-1.0 / 6.0)
vr_f = gate("Add", R(vr2_6), value=1.0)
vec_sin = gate("Multiply", R(vec_rad), R(vr_f))
yaw_deg = blend(YAW_VEC)
yaw_rad = gate("Multiply", R(yaw_deg), value=1.0 / 57.2958)
dry_n = gate("Multiply", R(dry_thr), value=2 * DRY)
wet_n = gate("Multiply", R(burn), value=2 * BURN)
push = gate("Add", R(dry_n), R(wet_n))
fp = gate("Multiply", R(PV_), value=KV)
# Decoupled, the rate loop's whole output (150) asks for the whole of the
# hidden jet: more gain than that chatters from tick to tick.
fp = gate("Multiply", R(fp), R(gain(VERT_RATING / (150.0 * KV))))
f_cap = gate("Multiply", R(push), R(vec_sin))
f_cap = gate("Add", R(f_cap), R(gate("Multiply", R(blend(PITCH_RCS)), R(fade))))
# Decoupled and flying, the jets may use their whole boosted strength.
f_cap = gate("Max", R(f_cap), R(gate("Multiply", R(dc_fly), value=VERT_RATING)))
f_cap = gate("Min", R(f_cap), R(boost(VERT_CAP, VERT_RATING)))
f_p = sym_clamp(fp, f_cap)
f_p = gate("Multiply", R(f_p), R(not_hover))
b.link(VERT, "throttle", gate("Multiply", R(f_p), value=1.0 / VERT_RATING), "result")
# Yaw: vectored sideways in flight; in a hover the lift's nozzle turns it.
fy = gate("Multiply", R(YV_), value=KY)
fy = gate("Multiply", R(fy), R(gain(SIDE_RATING / (160.0 * KY))))
y_cap = gate("Multiply", R(push), R(yaw_rad))
y_cap = gate("Add", R(y_cap), R(gate("Multiply", R(blend(YAW_RCS)), R(fade))))
# Decoupled and flying, the jets may use their whole boosted strength.
y_cap = gate("Max", R(y_cap), R(gate("Multiply", R(dc_fly), value=SIDE_RATING)))
y_cap = gate("Min", R(y_cap), R(boost(SIDE_CAP, SIDE_RATING)))
f_y = sym_clamp(fy, y_cap)
f_y = gate("Multiply", R(f_y), R(not_hover))
hover_yaw = gate("Multiply", O(vy_pid), R(hover))
hover_yaw = gate("Multiply", R(hover_yaw), value=0.08 * WEIGHT)
f_y = gate("Add", R(f_y), R(hover_yaw))
b.link(YAW, "throttle", gate("Multiply", R(f_y), value=1.0 / SIDE_RATING), "result")
# What's turned aside is lost along: cos ~ 1 - r^2/2 - r^4/8.
safe_push = gate("Max", R(push), value=1.0)
# Decoupled, the jets are boosted; the main engine pays only for the share it
# would have turned aside in normal flight.
safe_push = gate("Multiply", R(safe_push), R(boost(1.0, VERT_RATING / VERT_CAP)))
rp = gate("Divide", R(f_p), R(safe_push))
ry = gate("Divide", R(f_y), R(safe_push))
ry = sym_clamp(ry, 0.9)
rp2 = gate("Multiply", R(rp), R(rp))
ry2 = gate("Multiply", R(ry), R(ry))
r2 = gate("Add", R(rp2), R(ry2))
r4 = gate("Multiply", R(r2), R(r2))
c1 = gate("Multiply", R(r2), value=-0.5)
c2 = gate("Multiply", R(r4), value=-0.125)
cos_ = gate("Add", R(c1), R(c2))
cos_ = gate("Add", R(cos_), value=1.0)
cos_ = gate("Max", R(cos_), value=0.3)
fwd_part_ = gate("Multiply", R(dry_thr), (not_reversing, "result"))
fwd_part_ = gate("Multiply", R(fwd_part_), R(cos_))
main_final = gate("Add", R(fwd_part_), R(rev_part))
main_run = bgate("OR", T(engines_on), (reversing, "result"))
burn_cos = gate("Multiply", R(burn), R(cos_))
# The engines push against each other a little for yaw (not at taxiing
# speeds, where the nose wheel steers). Nose right: the left one pushes more.
diff = gate("Multiply", R(Y_), value=DIFF_THRUST / 40.0)
diff = gate("Multiply", R(sym_clamp(diff, DIFF_THRUST)), R(v_fade))
diff = gate("Multiply", R(diff), R(throttle))
for s in SIDES:
    b.link(THRUST[s], "throttle", gate("Add" if s > 0 else "Subtract", R(main_final), R(diff)), "result")
    b.link(THRUST[s], "on", main_run, "result")
    b.link(BURNER[s], "throttle", burn_cos, "result")
    b.link(BURNER[s], "on", burning, "is_true")
# The ramps show the angle; in a hover they droop.
ang_f = gate("Multiply", R(rp2), value=1.0 / 6.0)
ang_f = gate("Add", R(ang_f), value=1.0)
ang = gate("Multiply", R(rp), R(ang_f))
ang = gate("Multiply", R(ang), value=57.2958)
ang = sym_clamp(ang, vec_lim)
ang = gate("Multiply", R(ang), R(not_hover))
ang_down = gate("Multiply", R(hover), value=-HOVER_RAMP)
ang = gate("Add", R(ang), R(ang_down))
for n_ in NOZZLES:
    b.link(n_, "angle", ang, "result")

# Roll posts: in hyper mode they add to the roll the surfaces make; in a
# hover they hold the bank.
post_air = gate("Multiply", R(RV_), R(blend(ROLL_POST)))
post_air = gate("Multiply", R(post_air), R(fade))
post_air = gate("Multiply", R(post_air), value=KRP)
post_air = gate("Multiply", R(post_air), R(boost(1.0, 4.0)))
post_air = gate("Multiply", R(post_air), R(not_hover))
post_hover = gate("Multiply", O(vr_pid), R(hover))
post_hover = gate("Multiply", R(post_hover), value=0.06 * WEIGHT)
post_f = gate("Add", R(post_air), R(post_hover))
post_f = sym_clamp(post_f, boost(ROLL_CAP, ROLL_RATING))
for s in SIDES:
    # Rolling right lifts the left wing: its post pushes up.
    f_s = gate("Multiply", R(post_f), value=float(s))
    b.link(ROLLS[s], "throttle", gate("Multiply", R(f_s), value=1.0 / ROLL_RATING), "result")

# Landing gear: as the J-27's. Up by itself climbing past GEAR_UP_AT m, down
# by itself sinking below GEAR_DOWN_AT; D-pad up (or G) any time off the
# ground.
pad_gear = pad("D-pad up")
key_gear = key("G")
gear_press = bgate("OR", P(pad_gear), P(key_gear))
tap = bgate("Timer", (gear_press, "result"), seconds=0.15)
airborne = gate("Compare", (DIST, "distance"), value=GROUND_READ + 1.5)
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
# The boarding ladder folds away while the engines run or the gear is up.
ladder_away = bgate("OR", T(engines_on), (gear_up, "result"))
b.link(LADDER, "stowed", ladder_away, "result")
# The main wheels' doors: open whenever the gear isn't up, and for a moment
# after it is asked up, while the wheels rise.
wheels_in = bgate("Timer", (gear_up, "result"), seconds=1.5)
gear_was_up = bgate("AND", (gear_up, "result"), (bgate("NOT", (wheels_in, "result")), "result"))
doors_down = bgate("NOT", (gear_was_up, "result"))
for d_ in MAIN_DOORS:
    b.link(d_, "go_positive", doors_down, "result")
# The lift louvres and the vent stand open in a hover.
lift_open = gate("Compare", R(hover), value=0.02)
for d_ in LOUVRES + VENTS:
    b.link(d_, "go_positive", lift_open, "is_true")
NOSE_GATES = build_kit.nose_gear_logic(b, logic, NOSE_GEAR, (gear_up, "result"))
for p_ in GEAR_PISTONS:
    b.link(p_, "extend", gear_up, "result")

# Morphing wings: the sweep, in degrees behind the built sweep (the servos
# turn the other way on each side). On Auto it follows the speed, fully
# as built up to 150 m/s and fully back from 450 m/s, and swings back to
# the built sweep in a full pull from 300 m/s up (as the F-14's eased
# forward); with the gear down or in VTOL it goes fully forward. Holding L3 (or N) about a
# second steps the mode: Auto, then held Forward, then held Back.
sw_t = gate("Subtract", (SPEED, "speed"), value=150.0)
sw_t = gate("Multiply", R(sw_t), value=1.0 / 300.0)
sw_t = gate("Clamp", R(sw_t), value=1.0)
sw_auto = gate("Multiply", R(sw_t), value=SWEEP_BACK)
sw_auto = gate("Add", R(sw_auto), value=0.0)
sw_pull = gate("Clamp", R(pitch_in), value=1.0)    # a pull only: 0 to 1
sw_mid = gate("Subtract", (SPEED, "speed"), value=150.0)
sw_mid = gate("Multiply", R(sw_mid), value=1.0 / 150.0)
sw_mid = gate("Clamp", R(sw_mid), value=1.0)
sw_ease = gate("Multiply", R(sw_pull), R(sw_mid))
sw_ease = gate("Multiply", R(sw_ease), value=SWEEP_BACK)
sw_auto = gate("Subtract", R(sw_auto), R(sw_ease))
sw_auto = gate("Max", R(sw_auto), value=0.0)
sw_low = bgate("OR", (vtol, "result"), (bgate("NOT", (gear_up, "result")), "result"))
sw_low_n = gate("Multiply", (sw_low, "result"), value=1.0)
sw_auto = gate("Select", R(sw_low_n), value=0.0, c=R(sw_auto))
wing_steps = count((l3_long_go, "result"))
wing_mode = gate("Add", O(wing_steps), value=0.5)
wing_mode = gate("Modulo", R(wing_mode), value=3.0)      # 0.5 Auto, 1.5 Forward, 2.5 Back
wing_back = gate("Compare", R(wing_mode), value=2.0)
wing_held = gate("Compare", R(wing_mode), value=1.0)
wing_auto = bgate("NOT", T(wing_held))
wing_fwd = bgate("AND", T(wing_held), (bgate("NOT", T(wing_back)), "result"))
sw_cmd = gate("Select", R(wing_held), value=0.0, c=R(sw_auto))
sw_cmd = gate("Select", R(wing_back), value=SWEEP_BACK, c=R(sw_cmd))
for s in SIDES:
    b.link(PIVOTS[s], "angle", gate("Multiply", R(sw_cmd), value=-float(s)), "result")
# Leading-edge flaps: drooped as the wing's angle of attack climbs past 25
# degrees, a degree for a degree up to 30, so the swept leading edge meets
# the air at a gentler angle in hard pulls and post-stall moves (each panel
# here lifts on its own angle to the air, so a droop at small angles would
# only cost lift).
le_droop = gate("Subtract", R(aoa), value=25.0)
le_droop = gate("Clamp", R(le_droop), value=30.0)
le_slow = gate("Subtract", (SPEED, "speed"), value=400.0)
le_slow = gate("Multiply", R(le_slow), value=-1.0 / 100.0)
le_slow = gate("Clamp", R(le_slow), value=1.0)
le_droop = gate("Multiply", R(le_droop), R(le_slow))
for le_key in LEFLAPS:
    b.link(LEFLAPS[le_key], "angle", le_droop, "result")
# The leading edge's sweep as flown, for the display: the built 42 degrees
# plus the left wing's swing.
sw_shown = gate("Multiply", (PIVOTS[1], "angle"), value=-1.0)
sw_shown = gate("Add", R(sw_shown), value=42.0)

# ---------------------------------------------------------------------------
# Surfaces.
# The tails: trailing edge up for nose up, each against the other for roll
# and, as they lean, for yaw: left up and right down pushes the tail left and
# the nose right.
stab_lim = blend(STAB)
st_p = gate("Multiply", R(P_), value=0.8)
st_r = gate("Multiply", R(R_), value=STAB_ROLL)
st_y = gate("Multiply", R(Y_), value=STAB_YAW)
st_d = gate("Subtract", R(st_y), R(st_r))
for s in SIDES:
    d = gate("Add" if s > 0 else "Subtract", R(st_p), R(st_d))
    d = sym_clamp(d, stab_lim)
    # Positive turns the leading edge down on the left, up on the right.
    b.link(TAILS[s], "angle", gate("Multiply", R(d), value=float(s)), "result")
# Air brake: D-pad down (or Q) in the air opens the outer flaperons both ways.
brake_air = bgate("AND", (down_held, "result"), (bgate("NOT", (vtol, "result")), "result"))
brake_full = gate("Multiply", (brake_air, "result"), value=55.0)
brake_v2 = gate("Max", R(v2), value=22500.0)
brake_k = gate("Constant", value=22500.0)
brake_share = gate("Divide", R(brake_k), R(brake_v2))
brake = gate("Multiply", R(brake_full), R(brake_share))
yaw_right = gate("Max", R(Y_), value=0.0)
neg_y = gate("Multiply", R(Y_), value=-1.0)
yaw_left = gate("Max", R(neg_y), value=0.0)
drag_r = gate("Multiply", R(yaw_right), value=0.5)
drag_l = gate("Multiply", R(yaw_left), value=0.5)
drag = {-1: gate("Add", R(drag_r), R(brake)), 1: gate("Add", R(drag_l), R(brake))}

flap_lim = blend(FLAP)
P_flaps = gate("Multiply", R(P_), R(fade))
v_room = gate("Multiply", (SPEED, "speed"), value=-1.0 / 40.0)
v_room = gate("Add", R(v_room), value=150.0 / 40.0)
v_room = gate("Clamp", R(v_room), value=1.0)
droop = gate("Multiply", R(v_room), (gear_down_now, "result"))
droop = gate("Multiply", R(droop), value=FLAP_DROOP)
P_flaps = gate("Subtract", R(P_flaps), R(droop))
ROLL_W = [0.5, 0.8, 1.0]
for i in range(SEGMENTS):
    r_part = gate("Multiply", R(R_), value=ROLL_W[i])
    for s in SIDES:
        d = gate("Add" if s < 0 else "Subtract", R(P_flaps), R(r_part))
        d = sym_clamp(d, flap_lim)
        neg_d = gate("Multiply", R(d), value=-1.0)
        up_only = gate("Max", R(d), value=0.0)
        down_only = gate("Max", R(neg_d), value=0.0)
        if i >= 1:
            up_only = gate("Add", R(up_only), R(drag[s]))
            down_only = gate("Add", R(down_only), R(drag[s]))
        b.link(SURFACES[(s, i, "top")], "angle", gate("Multiply", R(up_only), value=-1.0), "result")
        b.link(SURFACES[(s, i, "bottom")], "angle", gate("Multiply", R(down_only), value=-1.0), "result")

# Nose wheel: steered by the yaw input and the roll stick, fully up to
# 15 m/s and not at all by 40.
steer_in = gate("Add", R(roll_in), R(yaw_in))
v_left = gate("Subtract", (SPEED, "speed"), value=40.0)
v_left_neg = gate("Multiply", R(v_left), value=-1.0 / 25.0)
steer_share = gate("Clamp", R(v_left_neg), value=1.0)
steer_scaled = gate("Multiply", R(steer_in), R(steer_share))
# (+30: the folding nose leg's steering servo turns the other way to the old
# leg's; at -30 the stick and rudder turned the nose wheel the wrong way.)
steer = gate("Multiply", R(steer_scaled), value=30.0)
b.link(NOSE_STEER, "angle", steer, "result")

# The glow: orange with the throttle, white-blue at the core with the
# afterburner.
ring_r = gate("Multiply", R(throttle), value=255.0)
ring_g_dry = gate("Multiply", R(throttle), value=80.0)
ring_g_wet = gate("Multiply", R(burn), value=120.0)
ring_g = gate("Add", R(ring_g_dry), R(ring_g_wet))
ring_b = gate("Multiply", R(burn), value=40.0)
core_g_dry = gate("Multiply", R(throttle), value=200.0)
core_g_wet = gate("Multiply", R(burn), value=55.0)
core_g = gate("Add", R(core_g_dry), R(core_g_wet))
core_b = gate("Multiply", R(burn), value=255.0)
glow_on = bgate("OR", T(engines_on), T(hover_on))
for l in LIGHTS_RING:
    b.link(l, "on", glow_on, "result")
    b.link(l, "red", ring_r, "result")
    b.link(l, "green", ring_g, "result")
    b.link(l, "blue", ring_b, "result")
for l in LIGHTS_CORE:
    b.link(l, "on", glow_on, "result")
    b.link(l, "red", ring_r, "result")
    b.link(l, "green", core_g, "result")
    b.link(l, "blue", core_b, "result")

# ---------------------------------------------------------------------------
# Weapons, countermeasures and the HUD, through the shared kit: Circle (or R)
# fires one missile a press, Square (or T) drops one bomb a press, each after
# its own pair of doors has opened; Cross (or Y) is the flares, chaff and
# jammer; Triangle (or the left mouse button) is the guns, above. Stealth is
# off while a door is open.
fire = arms.wire(DIST, missile_floor=MISSILE_FLOOR, bomb_floor=BOMB_FLOOR, bomb_doors=BOMB_DOORS,
                 missile_doors=MISSILE_DOORS, bomb_release=0.45, missile_release=0.35, ignite=0.45, door_time=1.4,
                 modes=[("HYPER", "#ffb030", R(hyper), None), ("VTOL", "#60d8ff", (vtol, "result"), None),
                        ("DECOUPLED", "#ff70e0", (decoupled, "is_true"), None),
                        ("SWEEP AUTO", "#a0e8ff", R(wing_auto), R(sw_shown)),
                        ("SWEEP FWD", "#ffe070", R(wing_fwd), R(sw_shown)),
                        ("SWEEP BACK", "#ffe070", T(wing_back), R(sw_shown))])

# Build 50: a tailhook and a launch bar for the carrier.
HOOK, LAUNCH_BAR = b.fit_carrier_gear(hook_reach=3.0)
b.write(OUT)

names = {"tailhook": HOOK, "launch_bar": LAUNCH_BAR, "seat": SEAT, "camera": CAMERA, "att": ATT, "speed": SPEED,
         "dist": DIST, "alt": ALT, "accel": ACCEL, "steer": NOSE_STEER, "nozzle": NOZZLES[0], "nozzle_R": NOZZLES[1],
         "thrust": THRUST[1], "thrust_R": THRUST[-1], "burner": BURNER[1], "burner_R": BURNER[-1], "vert": VERT,
         "yaw": YAW, "lift_f": LIFT_F, "lift_r": LIFT_R, "roll_L": ROLLS[1], "roll_R": ROLLS[-1],
         "stab_L": TAILS[1], "stab_R": TAILS[-1], "lean_L": LEANS[1], "lean_R": LEANS[-1],
         "gun_L": GUNS[0], "gun_R": GUNS[1], "tip_L": TIPS[1], "tip_R": TIPS[-1], "canopy": CANOPY,
         "main_L": MAIN_PISTONS[0], "main_R": MAIN_PISTONS[1], "main_door_L": MAIN_DOORS[0], "louvre_L": LOUVRES[0],
         "vent_L": VENTS[0], "pivot_L": PIVOTS[1], "pivot_R": PIVOTS[-1], "le_L2": LEFLAPS[(1, 2)], "ladder": LADDER,
         "g_hyper": hyper, "g_hb": hb, "g_burn": burn, "g_accel": dv_s, "g_aoa": aoa, "g_P": P_, "g_R": R_, "g_Y": Y_,
         "g_vtol": vtol, "g_hover": hover, "g_vz": vz, "g_hold": hold_h, "g_lift": lift_total,
         "g_gearup": gear_up, "g_raise": raise_gear, "g_climbed": climbed_past, "g_goup": go_up, "g_tap": tap,
         "g_sweep_cmd": sw_cmd, "g_le_droop": le_droop, "g_wing_mode": wing_mode, "g_decoupled": decoupled,
         "g_l3_held": l3_held, "g_missile_shot": fire["missile_shot"], "g_bomb_shot": fire["bomb_shot"],
         "g_doors": fire["doors"], "g_park": park, "g_cm": fire["cm"],
         "nose_hinge": NOSE_GEAR["hinge"], "nose_brake": NOSE_GEAR["brake"], "nose_pin": NOSE_GEAR["pin"],
         "nose_door_0": NOSE_GEAR["doors"][0], "nose_door_1": NOSE_GEAR["doors"][1]}
for (s_, i, half_), idx in SURFACES.items():
    names["flap%d_%s_%s" % (i, "L" if s_ > 0 else "R", half_)] = idx
for k_, g_ in NOSE_GATES.items():
    names["g_ng_" + k_] = g_
for i, p_ in enumerate(GEAR_PISTONS):
    names["gear_%d" % i] = p_
for i, d_ in enumerate(MISSILE_DOORS + BOMB_DOORS):
    names["door_%d" % i] = d_
arms.names(names)
with open(OUT + ".names.json", "w") as f:
    json.dump(names, f)
mass, cg, lift_z, area = WEIGH
print("parts %d logic %d | ~%.1f t, centre of mass %.2f m back %.2f m up, lift %.2f m back, area %.0f m2 | "
      "laid out for %.2f t at %.2f, %.2f | T/W dry %.2f wet %.0f | missile %.0f kg, %.0f N" % (
          len(b.parts), _logic_slot[0], mass / 1000.0, to_m(cg[2]), cg[1] / M, to_m(lift_z), area,
          MASS / 1000.0, CG_M, CG_H, 2 * DRY / WEIGHT, 2 * (DRY + BURN) / WEIGHT, MISSILE_MASS, MISSILE_THRUST))
