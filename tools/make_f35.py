"""Writes the F-35 Lightning II build: a single-engine stealth fighter at
3.5 times the real size, in cobalt-titanium alloy, blue with white trim.

    python3 tools/make_f35.py <out.json>

The nose points along +Z, up is +Y, and the pilot's left is +X. One metre of
the real aeroplane is 14 cells here (3.5x scale, 0.25 m cells), so the build
is about 55 m long and 37.5 m across the wings. Ground is y 0. It is laid
out on the 512-block pad of Build 42 on, centred on x 256.

The shape follows the real one: a faceted body with sharp chines from the
nose back along its sides, a wide blended body over the engine, the caret
inlets under the chines beside the cockpit, a gold-tinted bubble canopy,
trapezoid wings, all-moving tailplanes, twin fins canted outward and one
round nozzle that swivels up and down.
"""
import json
import math
import os
import re
import sys

sys.path.insert(0, os.path.dirname(__file__))
from build_kit import Build, WIDE_X0, holes_cut, IDENT, cross  # noqa: E402
import build_kit  # noqa: E402

X0 = WIDE_X0
ARGS = [a for a in sys.argv[1:] if not a.startswith("--")]
OUT = ARGS[0] if len(ARGS) > 0 else "/tmp/f35.json"
MAT = "cobalt_titanium"
SHAPE_ONLY = "--shape" in sys.argv


def material_density(name):
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "scripts", "material_library.gd")
    text = open(path).read()
    m = re.search(r'"%s":\s*\{[^}]*?"density":\s*([0-9.]+)' % name, text)
    return float(m.group(1))


DENSITY_ALLOY = material_density(MAT)

# Colours: a deep blue body, a darker blue for the panels that break it up,
# white trim, a gold-tinted canopy.
# Colour scheme (kept): "Lightning blue", royal blue panels on navy.
BLUE = "#1d4f9c"
NAVY = "#163b78"
LIGHT = "#2d66bd"
WHITE = "#eef1f4"
DARK = "#14171c"
GREY = "#3a3e46"
METAL = "#5a5e66"
GLASS = "#3a2f14"
ENGINE = "#0b0b0d"
INLET = "#0c0f14"
RED = "#a1111b"

b = Build("F-35 Lightning II", pad_width=512)
SIDES = (1, -1)          # +1 the pilot's left (+X), -1 the right (-X)
UP, DOWN, FWD, AFT = (0, 1, 0), (0, -1, 0), (0, 0, 1), (0, 0, -1)

# ---------------------------------------------------------------------------
# Real metres to cells. m: metres back from the nose; h: metres above the
# ground; w: metres out from the centreline.
M = 14.0                 # cells per real metre
ZN = 250.0               # the nose's tip


def Z(m):
    return ZN - m * M


def snap(v):
    """To a hundredth of a cell, so neighbouring pieces meet exactly."""
    return round(v * 100.0) / 100.0


def sbox(s, w0, w1, h0, h1, m0, m1):
    """A box from w0 to w1 metres out on side s, h0 to h1 up, m0 to m1 back."""
    a, c = X0 + s * w0 * M, X0 + s * w1 * M
    return (snap(min(a, c)), snap(max(a, c)), snap(h0 * M), snap(h1 * M), snap(Z(max(m0, m1))), snap(Z(min(m0, m1))))


def cbox(w, h0, h1, m0, m1):
    """A box across the centreline, w metres either side."""
    return (snap(X0 - w * M), snap(X0 + w * M), snap(h0 * M), snap(h1 * M), snap(Z(max(m0, m1))), snap(Z(min(m0, m1))))


def lerp_table(table, m):
    if m <= table[0][0]:
        return table[0][1]
    for (m0, v0), (m1, v1) in zip(table, table[1:]):
        if m <= m1:
            return v0 + (v1 - v0) * (m - m0) / (m1 - m0)
    return table[-1][1]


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


def corner(box, a, b_, c, color, **kw):
    kw.setdefault("material", MAT)
    return b.corner(box, a, b_, c, color, **kw)


def flat_tri(box, u, v, color, **kw):
    kw.setdefault("material", MAT)
    return b.flat_tri(box, u, v, color, **kw)


# Living skin (Phase 5): the wing, tailplane and fin panels are living skin
# panels, which look the same as plain ones but keep their lift far past the
# stall. --plain writes them as plain panels, to compare.
LIVING_SKIN = "--plain" not in sys.argv
SKIN_SQ = "aero_panel_skin" if LIVING_SKIN else "aero_panel"
SKIN_TRI = "aero_panel_triangle_skin" if LIVING_SKIN else "aero_panel_triangle"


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


# ---------------------------------------------------------------------------
# The body's profile, in real metres back from the nose.
YC = 2.0                                    # the chines' height
YT = [(4.9, 2.72), (6.6, 2.84), (11.2, 2.84), (12.4, 2.74), (13.6, 2.6), (14.4, 2.5)]     # the top
YB = [(4.9, 1.12), (5.6, 1.04), (6.6, 1.0), (11.2, 1.0), (12.4, 1.1), (13.6, 1.22), (14.4, 1.32)]   # the belly
WC = [(4.9, 1.75), (11.2, 1.75), (12.4, 1.5), (13.6, 1.15), (14.4, 0.95)]      # the chines, out
WT = [(4.9, 0.6), (5.6, 0.85), (6.6, 1.15), (11.2, 1.15), (12.4, 0.98), (13.6, 0.78), (14.4, 0.66)]   # the flat top
WB = [(4.9, 0.6), (5.6, 0.9), (6.6, 1.15), (11.2, 1.15), (12.4, 0.98), (13.6, 0.78), (14.4, 0.66)]   # the flat belly
SKIN = 0.04                                 # m: the skins' thickness

# The body is built in pieces between these stations. Within a piece that
# narrows, the narrow end's section runs the whole length and corner wedges
# and plan triangles fill out to the wide end, so the body tapers smoothly
# instead of in steps. The long middle is one piece.
STATIONS = [4.9, 5.6, 6.6, 11.2, 12.4, 13.6, 14.4]
INLET_FACE = 5.6                            # the duct's dark face, back from the inlet's lip
INLET_LIP = 4.9
INLET_IN = 1.0                              # the inlet's inner side, out from the centreline
INLET_LOW = 1.18                            # its lower lip

# The weapon bay under the middle of the body, and the main wheel wells
# beside it: holes in the belly skin.
BAY_M = (6.8, 9.2)
BAY_W = 0.55
MAIN_M = 9.6                                # the main wheels' axles, back from the nose
MW_D = 1.0                                  # the main wheels' diameter, m
MW_W = 0.3
WHEEL_W = (0.68, 0.98)                      # out from the centreline
# ---------------------------------------------------------------------------
# The nose: a radome (a cone, then a tapered round), the cockpit section
# behind it, each an upper and a lower half meeting at the chines, with thin
# chine strakes along the join.
NOSE_M = 2.8
COCKPIT_M = (2.8, 4.9)
NOSE_W = 0.8          # half width at 2.8 m
NOSE_TOP = 0.6        # upper half's height at 2.8 m
NOSE_LOW = 0.6        # lower half's depth at 2.8 m
half("half_cone", cbox(NOSE_W / 2, YC, YC + NOSE_TOP / 2, 0.0, 1.4), FWD, UP, LIGHT)
half("half_frustum", cbox(NOSE_W, YC, YC + NOSE_TOP, 1.4, NOSE_M), FWD, UP, BLUE)
half("half_cone", cbox(NOSE_W / 2, YC - NOSE_LOW / 2, YC, 0.0, 1.4), FWD, DOWN, LIGHT)
half("half_frustum", cbox(NOSE_W, YC - NOSE_LOW, YC, 1.4, NOSE_M), FWD, DOWN, BLUE)
# The nose gear's well cuts the cockpit section's lower half: the leg
# folds back into it, under the cockpit floor (build_kit.nose_gear), so the
# well runs from just ahead of the leg back past the seat into the first
# body piece. The lower half is deep enough back there to meet the belly.
NOSE_GEAR_M = 3.75
NG_HINGE_H = 1.56                 # m up: the hinge, with the folded wheels between the doors and the roof
NG_ROOF_H = 1.9                   # the well's roof, under the cockpit (YC)
NG_BELLY_H = 1.12                 # the doors, level with the body's belly
NG_W = 0.42                       # the well's half width
NG_HS = 0.19                      # the hinge servo's size
NW_D, NW_W, NW_DX = 0.55, 0.15, 0.17       # nose wheels: diameter, width, centre out from the middle, m
NG_WALL = 0.02
NOSE_WELL = (NOSE_GEAR_M - (NG_HS / 2 + 0.1 / M + NG_WALL),
             NOSE_GEAR_M + (NG_HINGE_H - NW_D / 2) + NW_D / 2 + 0.4 / M + NG_WALL)
CK_W = 0.9            # the cockpit section's half width
CK_LOW = [(2.8, 0.62), (3.5, 0.86), (4.9, 0.88)]
d = lerp_table(CK_LOW, (2.8 + NOSE_WELL[0]) / 2)
half("half_cylinder", cbox(CK_W, YC - d, YC, 2.8, NOSE_WELL[0]), FWD, DOWN, BLUE)
for (m0, m1) in [(NOSE_WELL[0], 4.1), (4.1, 4.9)]:
    d_w = lerp_table(CK_LOW, (m0 + m1) / 2)
    for s in SIDES:
        quarter(sbox(s, NG_W, CK_W, YC - d_w, YC, m0, m1), (s, 0, 0), DOWN, BLUE)
# The well's floor plate under the cockpit, the roof's backing.
box_(cbox(NG_W, NG_ROOF_H + NG_WALL, YC, NOSE_WELL[0], 4.9), DARK)
# The upper half, widening a little to the canopy. Under the canopy it is
# a tub the seat sits in: a floor, and either side a wall rounded like the
# rest out to the chines.
TUB_M = (3.95, 4.45)
TUB_FLOOR = YC + 0.42
half("half_cylinder", cbox(CK_W, YC, YC + 0.68, 2.8, TUB_M[0]), FWD, UP, BLUE)
half("half_cylinder", cbox(CK_W, YC, YC + 0.68, TUB_M[1], 4.9), FWD, UP, BLUE)
box_(cbox(0.46, YC, TUB_FLOOR, TUB_M[0], TUB_M[1]), GREY)
for s in SIDES:
    quarter(sbox(s, 0.46, CK_W, YC, YC + 0.585, TUB_M[0], TUB_M[1]), (s, 0, 0), UP, BLUE)
# Thin chine strakes from the nose back to the inlets: sharp edges along the
# join, widening as they go.
for s in SIDES:
    flat_tri(sbox(s, 0.05, 0.45, YC - 0.02, YC + 0.02, 0.35, 1.4), (s, 0, 0), FWD, BLUE)
    box_(sbox(s, 0.4, 0.92, YC - 0.02, YC + 0.02, 1.4, 2.8), BLUE)
    flat_tri(sbox(s, 0.8, 0.92, YC - 0.02, YC + 0.02, 1.4, 2.8), (s, 0, 0), FWD, BLUE)
    box_(sbox(s, 0.85, 1.0, YC - 0.02, YC + 0.02, 2.8, 4.9), BLUE)

# The shoulders: from the cockpit's sides out over the inlets, a flat
# triangle at the chines' height that widens to the full body (the real
# one's leading-edge root extension), and a sloping deck over it.
for s in SIDES:
    flat_tri(sbox(s, 1.0, 1.75, YC - 0.03, YC + 0.03, 3.6, INLET_LIP), (s, 0, 0), FWD, BLUE)
    # The deck slopes up from the chine to the cockpit's sides.
    wedge(sbox(s, 0.62, 1.0, YC, YC + 0.45, 3.9, INLET_LIP), (-s, 0, 0), DOWN, BLUE)

# ---------------------------------------------------------------------------
# The canopy: a gold-tinted bubble, the frame across it, and a fairing behind
# running back into the spine.
CAN_W, CAN_BASE, CAN_TOP = 0.46, YC + 0.6, 3.08
rounded(cbox(CAN_W, CAN_BASE, CAN_TOP, 2.95, 3.75), FWD, UP, GLASS)
half("half_cylinder", cbox(CAN_W, CAN_BASE, CAN_TOP, 3.75, 4.95), FWD, UP, GLASS)
half("half_cylinder", cbox(CAN_W + 0.01, CAN_BASE, CAN_TOP + 0.01, 3.73, 3.77), FWD, UP, DARK)
rounded(cbox(CAN_W, CAN_BASE, CAN_TOP, 4.95, 6.6), AFT, UP, BLUE)
SEAT = part("ejection_seat", cbox(0.11, TUB_FLOOR, TUB_FLOOR + 0.22, 4.1, 4.32), ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), GREY,
            settings={"key": "O", "clear": 20.0, "g_proof": True})   # no G limit: hard flying wears nothing, knocks still do
CAMERA = b.add("camera", cbox(0.018, 2.9, 2.936, 4.18, 4.216), ([-1, 0, 0], [0, 1, 0], [0, 0, -1]),
               DARK, material="plastic", settings={"fov": 80.0})
b.link(CAMERA, "seat", SEAT, "occupied")

# Boarding, on the left: a ladder up the side ahead of the shoulder, from
# the ground to the canopy's sill, and a walkway along the sill back beside
# the seat (a ladder laid flat: something to stand on that folds away). Both
# fold away while the engines run or the gear is up.
SILL = YC + 0.585
LADDER_M = (3.22, 3.52)
LADDER = part("ladder", sbox(1, 1.0, 1.02, 0.05, SILL + 0.05, LADDER_M[0], LADDER_M[1]),
              ([0, 0, -1], [0, 1, 0], [1, 0, 0]), GREY)
WALKWAY = part("ladder", sbox(1, 0.47, 1.0, SILL, SILL + 0.03, LADDER_M[0], 4.42),
               ([0, 0, 1], [1, 0, 0], [0, 1, 0]), GREY)

# ---------------------------------------------------------------------------
# The body from the inlets back: a hollow faceted shell. In each piece a
# flat top skin, sloping upper facets out to the chines, sloping lower
# facets in to a flat belly skin.
def body_piece(m0, m1):
    ends = {m: (lerp_table(YT, m), lerp_table(YB, m), lerp_table(WC, m), lerp_table(WT, m), lerp_table(WB, m))
            for m in (m0, m1)}
    # The wide end, and the direction from it toward the narrow end.
    wide = m0 if ends[m0][2] + ends[m0][3] >= ends[m1][2] + ends[m1][3] else m1
    narrow = m1 if wide == m0 else m0
    to_narrow = AFT if wide == m0 else FWD
    to_wide = FWD if wide == m0 else AFT
    yt_w, yb_w, wc_w, wt_w, wb_w = ends[wide]
    yt_n, yb_n, wc_n, wt_n, wb_n = ends[narrow]
    tapers = abs(wc_w - wc_n) > 0.005 or abs(wt_w - wt_n) > 0.005
    inlet = not (m0 >= INLET_FACE - 0.01 or m1 <= INLET_LIP)
    box_(cbox(wt_n, yt_n - SKIN, yt_n, m0, m1), BLUE)
    if yt_w - yt_n > 0.005:
        wedge(cbox(wt_n, yt_n, yt_w, m0, m1), to_wide, DOWN, BLUE)
    for sd in SIDES:
        wedge(sbox(sd, wt_n, wc_n, YC, yt_n, m0, m1), (-sd, 0, 0), DOWN, BLUE)
        if not inlet:
            wedge(sbox(sd, wb_n, wc_n, yb_n, YC, m0, m1), (-sd, 0, 0), UP, NAVY)
        else:
            wedge(sbox(sd, wb_n, INLET_IN, yb_n, YC, m0, m1), (-sd, 0, 0), UP, NAVY)
        if tapers:
            # The upper facet flares out to the wide end's chine and up to its
            # top; the top skin widens over it.
            corner(sbox(sd, wt_n, wc_w, YC, yt_w, m0, m1), (-sd, 0, 0), DOWN, to_wide, BLUE)
            if wt_w - wt_n > 0.005:
                flat_tri(sbox(sd, wt_n, wt_w, yt_w - SKIN, yt_w, m0, m1), (sd, 0, 0), to_narrow, BLUE)
            if not inlet:
                corner(sbox(sd, wb_n, wc_w, yb_w, YC, m0, m1), (-sd, 0, 0), UP, to_wide, NAVY)
    return yt_n, yb_n, wc_n, wt_n, wb_n


SECTIONS = {}
for (m0, m1) in zip(STATIONS, STATIONS[1:]):
    SECTIONS[(m0, m1)] = body_piece(m0, m1)

# The belly skin, with the weapon bay and the main wheel wells cut out.
MAIN_LEG = None   # set with the gear


def belly_skin(holes_m):
    """holes_m: (w0, w1, m0, m1) cut out of the belly, in metres across the
    centreline (w0 < w1) and back. Holes go only in the long middle piece."""
    for (m0, m1) in zip(STATIONS, STATIONS[1:]):
        yb0, yb1 = lerp_table(YB, m0), lerp_table(YB, m1)
        wb = min(lerp_table(WB, m0), lerp_table(WB, m1))
        yb_n, yb_w = max(yb0, yb1), min(yb0, yb1)
        hs = []
        for (w0, w1, h0, h1) in holes_m:
            if h1 <= m0 or h0 >= m1:
                continue
            hs.append((w0, w1, max(h0, m0), min(h1, m1)))
        for (w0, w1, a0, a1) in holes_cut((-wb, wb, m0, m1), hs):
            box_((snap(X0 + w0 * M), snap(X0 + w1 * M), snap(yb_n * M), snap((yb_n + SKIN) * M),
                  snap(Z(a1)), snap(Z(a0))), NAVY)
        if yb_n - yb_w > 0.005:
            # The belly's slope, under the skin; a hole over it (the nose
            # gear's well) leaves it open under the doors, the slope going on
            # behind the hole.
            down = FWD if yb0 < yb1 else AFT
            over = [h for h in hs if h[2] <= m0 + 0.001]
            if not over:
                wedge(cbox(wb, yb_w, yb_n, m0, m1), down, UP, NAVY)
            else:
                w0, w1, _, a1 = over[0]
                for (x0_, x1_) in [(-wb, w0), (w1, wb)]:
                    if x1_ - x0_ > 0.005:
                        wedge((snap(X0 + x0_ * M), snap(X0 + x1_ * M), snap(yb_w * M), snap(yb_n * M),
                               snap(Z(m1)), snap(Z(m0))), down, UP, NAVY)
                if m1 - a1 > 0.005:
                    y_at = lerp_table(YB, a1)
                    wedge((snap(X0 + w0 * M), snap(X0 + w1 * M), snap(yb_w * M), snap(y_at * M),
                           snap(Z(m1)), snap(Z(a1))), down, UP, NAVY)
        for sd in SIDES:
            wb_w = max(lerp_table(WB, m0), lerp_table(WB, m1))
            if wb_w - wb > 0.005 and not (m0 < INLET_FACE - 0.01 and m1 > INLET_LIP):
                flat_tri(sbox(sd, wb, wb_w, yb_w, yb_w + SKIN, m0, m1), (sd, 0, 0),
                         AFT if lerp_table(WB, m0) > lerp_table(WB, m1) else FWD, NAVY)


# The inlets: a dark duct face back from the lip, the lower lip, the outer
# wall, and a fairing behind that runs the wall into the lower facet.
for s in SIDES:
    yb_in = lerp_table(YB, (INLET_LIP + INLET_FACE) / 2)
    box_(sbox(s, INLET_IN, 1.75, INLET_LOW, YC, INLET_FACE, INLET_FACE + 0.06), INLET)
    # The lower lip, swept back from the outer corner to the body's side,
    # and the outer wall, swept back from its top to its foot: the caret
    # shape of the real one.
    SW = 0.45
    flat_tri(sbox(s, INLET_IN, 1.75, INLET_LOW - 0.06, INLET_LOW, INLET_LIP - 0.15, INLET_LIP - 0.15 + SW),
             (-s, 0, 0), FWD, BLUE)
    box_(sbox(s, INLET_IN, 1.75, INLET_LOW - 0.06, INLET_LOW, INLET_LIP - 0.15 + SW, INLET_FACE + 0.06), BLUE)
    flat_tri(sbox(s, 1.69, 1.75, INLET_LOW, YC, INLET_LIP - 0.15, INLET_LIP - 0.15 + SW), FWD, DOWN, BLUE)
    box_(sbox(s, 1.69, 1.75, INLET_LOW, YC, INLET_LIP - 0.15 + SW, INLET_FACE + 0.06), BLUE)
    # Behind, the space between the wall and the lower facet, faired back.
    wc_f = lerp_table(WC, INLET_FACE + 0.6)
    yb_f = lerp_table(YB, INLET_FACE + 0.6)
    wb_f = lerp_table(WB, INLET_FACE + 0.6)
    x_low = wb_f + (INLET_LOW - 0.06 - yb_f) / (YC - yb_f) * (wc_f - wb_f)
    corner(sbox(s, x_low, 1.75, INLET_LOW - 0.06, YC, INLET_FACE + 0.06, INLET_FACE + 1.6), FWD, (s, 0, 0), DOWN, BLUE)
    # The bump inside the inlet that turns the slow air away.
    half("half_cone", sbox(s, INLET_IN, INLET_IN + 0.25, INLET_LOW + 0.1, YC - 0.08, INLET_LIP - 0.1, INLET_FACE),
         FWD, (s, 0, 0), BLUE)

# ---------------------------------------------------------------------------
# The tail of the body: the engine's round shroud and the swivelling nozzle.
# The nozzle is for show and on a servo: the engine's push is on hidden
# thrusters in the body, with hidden ones turning it up and down as the
# nozzle shows.
END_M = STATIONS[-1]                       # 14.4
NOZ_H = (lerp_table(YT, END_M) + lerp_table(YB, END_M)) / 2     # the nozzle's axis height
NOZ_R = 0.62
SHROUD_M = (END_M, 14.95)
NZ0 = SHROUD_M[1] + 0.02                 # the nozzle starts just behind its servo
NOZ_M = (NZ0, 15.69)
along("cylinder", cbox(0.68, NOZ_H - 0.68, NOZ_H + 0.68, SHROUD_M[0] - 0.05, SHROUD_M[1] - 0.12), FWD, NAVY)
# The back of the body around the shroud.
box_(cbox(lerp_table(WT, END_M), NOZ_H - 0.3, lerp_table(YT, END_M), END_M - 0.02, END_M + 0.25), BLUE)
NOZZLE = part("servo", cbox(0.18, NOZ_H - 0.18, NOZ_H + 0.18, SHROUD_M[1] - 0.12, SHROUD_M[1]),
              ([0, 0, 1], [1, 0, 0], [0, 1, 0]), DARK,
              settings={"default_angle": 0.0, "positive_angle": 95.0, "negative_angle": -95.0,
                        "speed": 120.0, "easing": 1200.0, "max_torque": 8000000.0,
                        "when_idle": "Return to default angle"})
# An arm on the servo's turning side reaches back to the nozzle, so the
# nozzle hangs on the servo's top alone and turns with it.
box_((snap(X0 + 0.18 * M), snap(X0 + 0.3 * M), snap((NOZ_H - 0.15) * M), snap((NOZ_H + 0.15) * M),
      snap(Z(NZ0)), snap(Z(SHROUD_M[1] - 0.1))), DARK)
along("cylinder", cbox(0.5, NOZ_H - 0.5, NOZ_H + 0.5, NZ0, NZ0 + 0.08), FWD, "#1a1110")
along("pipe", cbox(NOZ_R, NOZ_H - NOZ_R, NOZ_H + NOZ_R, NOZ_M[0], NOZ_M[1]), FWD, GREY)
along("pipe", cbox(NOZ_R + 0.02, NOZ_H - NOZ_R - 0.02, NOZ_H + NOZ_R + 0.02, NOZ_M[1] - 0.18, NOZ_M[1]), FWD, METAL)
along("cylinder", cbox(0.52, NOZ_H - 0.52, NOZ_H + 0.52, NOZ_M[0] + 0.12, NOZ_M[0] + 0.14), FWD, ENGINE)
LIGHTS_RING, LIGHTS_CORE = [], []
LM0, LM1 = NOZ_M[0] + 0.105, NOZ_M[0] + 0.12
LIGHTS_CORE.append(part("light_panel", cbox(0.14, NOZ_H - 0.14, NOZ_H + 0.14, LM0, LM1),
                        ([1, 0, 0], [0, 0, -1], [0, 1, 0]), ENGINE, settings={"color": "#ffd36a", "brightness": 5.0}))
for (qx0, qx1, qy0, qy1) in [(-0.4, -0.14, -0.14, 0.14), (0.14, 0.4, -0.14, 0.14),
                             (-0.14, 0.14, 0.14, 0.4), (-0.14, 0.14, -0.4, -0.14)]:
    LIGHTS_RING.append(part("light_panel", (snap(X0 + qx0 * M), snap(X0 + qx1 * M), snap((NOZ_H + qy0) * M),
                                            snap((NOZ_H + qy1) * M), snap(Z(LM1)), snap(Z(LM0))),
                            ([1, 0, 0], [0, 0, -1], [0, 1, 0]), ENGINE, settings={"color": "#ff5a14", "brightness": 3.0}))

# ---------------------------------------------------------------------------
# Wings: a trapezoid, swept back at the front and a little forward at the
# back, at the chines' height. Flat panels, the trailing edge in three split
# flaperons on door hinge servos (they open both ways as air brakes and
# drag rudders too), a white stripe along the leading edge.
WTH = 0.04                     # m: half the wings' thickness
WING_ROOT = 1.6                # inside the body's side, for a deep joint
WING_SIDE = 1.75               # the body's side
TIP = 5.35
LE_ROOT, LE_TIP = 6.4, 8.96
TE_ROOT, TE_TIP = 12.0, 11.09
SEGMENTS = 3
FLAP_CHORD = 0.55              # m: the flaperons' chord
TOP_AXES = ([-1, 0, 0], [0, 0, -1], [0, -1, 0])
BOTTOM_AXES = ([1, 0, 0], [0, 0, -1], [0, 1, 0])
SURFACES = {}                  # (side, segment, "top"/"bottom") -> servo index
TIPS = {}


def le_at(w):
    return LE_ROOT + (w - WING_SIDE) * (LE_TIP - LE_ROOT) / (TIP - WING_SIDE)


def te_at(w):
    return TE_ROOT + (w - WING_SIDE) * (TE_TIP - TE_ROOT) / (TIP - WING_SIDE)


def wbox(s, w0, w1, h0, h1, m0, m1):
    return sbox(s, w0, w1, h0, h1, m0, m1)


def flaperon(s, i, a, c, hinge, dy=0.0):
    """A split flaperon from a to c metres out: the door hinge servos at
    `hinge` metres back, the panels behind them back to the trailing edge,
    `dy` m below where the glove's are."""
    settings = {"default_angle": 0.0, "positive_angle": 70.0, "negative_angle": -70.0,
                "speed": 220.0, "easing": 2000.0, "max_torque": 40000000.0,
                "when_idle": "Return to default angle"}
    a_, c_ = a + 0.004, c - 0.004
    hm = 0.07                                 # the hinge servos' depth, m
    y = YC + dy
    top = part("door_hinge_servo", wbox(s, a_, c_, y, y + WTH, hinge, hinge + hm), TOP_AXES, DARK,
               settings=dict(settings))
    bottom = part("door_hinge_servo", wbox(s, a_, c_, y - WTH, y, hinge, hinge + hm), BOTTOM_AXES, DARK,
                  settings=dict(settings))
    t = 0.014
    te_a, te_c = te_at(a_), te_at(c)
    for (h0, h1) in [(y + WTH - t, y + WTH), (y - WTH, y - WTH + t)]:
        box_(wbox(s, a_, c_, h0, h1, hinge + hm, te_c), BLUE, ptype=SKIN_SQ)
        tri_panel(wbox(s, a_, c_, h0, h1, te_c, te_a), (s, 0, 0), AFT, BLUE, ptype=SKIN_TRI)
    SURFACES[(s, i, "top")] = top
    SURFACES[(s, i, "bottom")] = bottom


# Morphing wings (Phase 5): each wing is a fixed glove out to GLOVE_W and an
# outer wing that swings on a sweep actuator under the glove's edge, from 15
# degrees ahead of the built sweep to 35 behind it (the leading edge from
# about 20 to 70 degrees). The outer wing sits just under the glove's plane,
# so it slides beneath it, as the B-1B's and the F-14's do. The glove keeps
# the first flaperon; the outer wing carries the other two, the roll post,
# the outer missile and the tip.
GLOVE_W = 3.3                  # m out: the glove's edge
PIVOT_W, PIVOT_M = 3.15, 9.6   # the pivot: under the glove, near the middle of the chord there
OUT_DY = -(2 * WTH + 0.005)    # the outer wing's drop below the glove, a hair clear of it
SWEEP_FWD, SWEEP_BACK = -15.0, 35.0    # degrees from the built sweep
AUTO_FWD = 0.0                 # Auto in flight goes no further forward than built: forward of
                               # that the lift sits nearer the mass centre and the jet departed
                               # in the high-maneuverability turn test
edges = [WING_SIDE, GLOVE_W, (GLOVE_W + TIP) / 2, TIP]
HINGES = [te_at(edges[i]) - FLAP_CHORD for i in range(SEGMENTS)]
PIVOTS = {}
LEFLAPS = {}                   # (side, segment) -> leading-edge flap servo
LE_HM = 0.07                   # m: their hinge servos' depth
LE_MAT = MAT
LE_AXES = ([1, 0, 0], [0, 0, 1], [0, -1, 0])   # leaf on top, plate aft; positive droops
for s in SIDES:
    for i in range(SEGMENTS):
        a, c = edges[i], edges[i + 1]
        hinge = HINGES[i]
        dy = 0.0 if i == 0 else OUT_DY
        le_a, le_c = le_at(a), le_at(c)
        if i < SEGMENTS - 1:
            # The glove's and the middle segment's leading edges stay fixed:
            # hinged flaps there were flung up past 90 degrees for a moment
            # in the 55 g flip at 600 m/s in testing, whatever they were
            # told (the outermost flap held), so only the outer third droops.
            box_(wbox(s, a, c, YC - WTH + dy, YC + WTH + dy, le_c, hinge), BLUE, ptype=SKIN_SQ)
            tri_panel(wbox(s, a, c, YC - WTH + dy, YC + WTH + dy, le_a, le_c), (s, 0, 0), FWD, BLUE, ptype=SKIN_TRI)
        else:
            # The outer leading-edge flap: the swept triangle ahead of
            # a crosswise hinge (a door hinge servo, its leaf on top and its
            # plate welded to the wing behind), drooping at high angles of
            # attack; a hair in from each end, held by the hinge alone.
            c_le = c if i < SEGMENTS - 1 else TIP - 0.12      # clear of the white tip
            le_h = le_at(c_le)                                 # the flap's hinge line
            LEFLAPS[(s, i)] = part("door_hinge_servo", wbox(s, a + 0.004, c_le - 0.004, YC - WTH + dy, YC + WTH + dy,
                                                             le_h, le_h + LE_HM),
                                   LE_AXES, DARK, settings={"default_angle": 0.0, "positive_angle": 35.0,
                                                            "negative_angle": 0.0, "speed": 60.0, "easing": 600.0,
                                                            "max_torque": 1000000.0,
                                                            "when_idle": "Return to default angle"})
            box_(wbox(s, a, c, YC - WTH + dy, YC + WTH + dy, le_h + LE_HM, hinge), BLUE, ptype=SKIN_SQ)
            tri_panel(wbox(s, a + 0.004, c_le - 0.004, YC - WTH + dy, YC + WTH + dy, le_at(a + 0.004), le_h),
                      (s, 0, 0), FWD, BLUE, ptype=SKIN_TRI, material=LE_MAT)
        flaperon(s, i, a, c if i < SEGMENTS - 1 else TIP - 0.12, hinge, dy)
    # Into the body.
    box_(wbox(s, WING_ROOT, WING_SIDE, YC - WTH, YC + WTH, LE_ROOT, TE_ROOT), BLUE, ptype=SKIN_SQ)
    # The outer wing's root plate, reaching in under the glove round the
    # pivot (plain metal: it adds no lift where it hides under the glove),
    # and the sweep actuator between it and the glove, its turntable down.
    box_(wbox(s, PIVOT_W - 0.15, GLOVE_W, YC - WTH + OUT_DY, YC + WTH + OUT_DY, PIVOT_M - 0.4, PIVOT_M + 0.4), DARK)
    PIVOTS[s] = part("sweep_actuator", wbox(s, PIVOT_W - 0.1, PIVOT_W + 0.1, YC + WTH + OUT_DY, YC,
                                            PIVOT_M - 0.1, PIVOT_M + 0.1),
                     ([1, 0, 0], [0, -1, 0], [0, 0, -1]), DARK,
                     settings={"default_angle": 0.0, "positive_angle": 0.0, "negative_angle": 0.0,
                               "speed": 20.0, "easing": 60.0, "max_torque": 60000000.0,
                               "when_idle": "Hold position"})
    # White wingtips.
    box_(wbox(s, TIP - 0.12, TIP, YC - WTH - 0.004 + OUT_DY, YC + WTH + 0.004 + OUT_DY, LE_TIP, TE_TIP), WHITE)
    TIPS[s] = part("light_panel", wbox(s, TIP, TIP + 0.01, YC - 0.02 + OUT_DY, YC + 0.02 + OUT_DY,
                                       LE_TIP + 0.3, LE_TIP + 0.45),
                   ([0, 0, 1], [s, 0, 0], [0, s, 0]), "#ff2222" if s > 0 else "#22ff44",
                   settings={"color": "#ff2222" if s > 0 else "#22ff44", "brightness": 2.0})

# ---------------------------------------------------------------------------
# All-moving tailplanes: each on a servo in a short boom on the body's side,
# turning about a crosswise axis. A swept leading edge, a white tip.
STAB_ROOT, STAB_TIP = 1.52, 3.45
STAB_LE = (12.75, 14.3)        # root, tip
STAB_TE = (15.35, 15.5)
STAB_AXIS_M = 14.25               # ahead of the plate's middle (14.42), so the air holds it level
STABS = {}
for s in SIDES:
    servo = part("servo", sbox(s, 1.2, STAB_ROOT, YC - 0.08, YC + 0.08, STAB_AXIS_M - 0.08, STAB_AXIS_M + 0.08),
                 ([0, 0, 1], [s, 0, 0], [0, s, 0]), DARK,
                 settings={"default_angle": 0.0, "positive_angle": 65.0, "negative_angle": -65.0,
                           "speed": 200.0, "easing": 2000.0, "max_torque": 40000000.0,
                           "when_idle": "Return to default angle"})
    STABS[s] = servo
    # The boom the servo sits in, from the body.
    box_(sbox(s, 0.9, 1.2, YC - 0.12, YC + 0.12, 13.6, 15.0), NAVY)
    # The plate: a rectangle behind the swept edge, the swept edge, and the
    # trailing edge's slight sweep.
    box_(sbox(s, STAB_ROOT, STAB_TIP, YC - 0.035, YC + 0.035, STAB_LE[1], STAB_TE[0]), BLUE, ptype=SKIN_SQ)
    tri_panel(sbox(s, STAB_ROOT, STAB_TIP, YC - 0.035, YC + 0.035, STAB_LE[0], STAB_LE[1]), (s, 0, 0), FWD, BLUE,
              ptype=SKIN_TRI)
    tri_panel(sbox(s, STAB_ROOT, STAB_TIP, YC - 0.035, YC + 0.035, STAB_TE[0], STAB_TE[1]), (-s, 0, 0), AFT, BLUE,
              ptype=SKIN_TRI)
    box_(sbox(s, STAB_TIP - 0.1, STAB_TIP, YC - 0.04, YC + 0.04, STAB_LE[1], STAB_TE[1]), WHITE)

# ---------------------------------------------------------------------------
# Twin fins canted 25 degrees outward on top of the body at the back, each
# turning as a whole on an upright servo, a rudder. Built in strips up its
# height, each strip a parallelogram in section (two thin wedges) with a
# swept leading edge ahead of it; inside each a thin level and a thin
# upright panel, as only flat panels lift.
FINS = {}
FIN_CANT = 25.0
FIN_ROOT_W = 1.02                 # out from the centreline at the root
FIN_ROOT_M = (11.35, 14.35)       # leading edge, trailing edge at the root
FIN_TIP_M = (13.05, 14.6)
FIN_HEIGHT = 2.05                 # m, upright
FIN_STRIPS = 16
FIN_AXIS_M = 13.05                # ahead of the fin's middle (13.29), so the air holds it straight
fh = FIN_HEIGHT / FIN_STRIPS
fdx = fh * math.tan(math.radians(FIN_CANT))


def fin_le(t):
    return FIN_ROOT_M[0] + t * (FIN_TIP_M[0] - FIN_ROOT_M[0])


def fin_te(t):
    return FIN_ROOT_M[1] + t * (FIN_TIP_M[1] - FIN_ROOT_M[1])


for s in SIDES:
    base = lerp_table(YT, FIN_AXIS_M)
    servo = part("servo", sbox(s, FIN_ROOT_W - 0.06, FIN_ROOT_W + 0.06, base - 0.02, base + 0.16,
                               FIN_AXIS_M - 0.06, FIN_AXIS_M + 0.06), IDENT, DARK,
                 settings={"default_angle": 0.0, "positive_angle": 35.0, "negative_angle": -35.0,
                           "speed": 150.0, "easing": 1500.0, "max_torque": 200000000.0,
                           "when_idle": "Return to default angle"})
    FINS[s] = servo
    # A bracket inside the body ties the servo's base to the deck, since the
    # sloped skin around it doesn't weld to it.
    box_(sbox(s, FIN_ROOT_W - 0.3, FIN_ROOT_W - 0.06, base - 0.06, base + 0.02,
              FIN_AXIS_M - 0.06, FIN_AXIS_M + 0.06), DARK)
    y0 = base + 0.16                 # clear of the body's skin, so the fin hangs on the servo alone
    box_(sbox(s, FIN_ROOT_W - 0.1, FIN_ROOT_W + 0.1, y0, y0 + 0.06, FIN_AXIS_M - 0.5, FIN_AXIS_M + 0.5), NAVY)
    y0 += 0.06
    for k in range(FIN_STRIPS):
        hb_, ht_ = y0 + k * fh, y0 + (k + 1) * fh
        t_mid = (k + 0.5) / FIN_STRIPS
        mid = FIN_ROOT_W + (k + 0.5) * fdx         # the plate's middle at this strip's half height
        w_in, w_mid, w_out = mid - fdx, mid, mid + fdx
        le_top, le_bot = fin_le((k + 1) / FIN_STRIPS), fin_le(k / FIN_STRIPS)
        te = fin_te(t_mid)
        color = WHITE if k == FIN_STRIPS - 1 else BLUE
        # Inner half: right angle at the bottom, legs in and up.
        flat_tri(sbox(s, w_in, w_mid, hb_, ht_, le_top, te), (-s, 0, 0), UP, color)
        # Outer half: right angle at the top, legs out and down.
        flat_tri(sbox(s, w_mid, w_out, hb_, ht_, le_top, te), (s, 0, 0), DOWN, color)
        # The swept leading edge.
        flat_tri(sbox(s, w_mid - 0.5 * fdx, w_mid + 0.5 * fdx, hb_, ht_, le_bot, le_top), FWD, UP, color)
        ym = (hb_ + ht_) / 2
        box_(sbox(s, w_mid - 0.4 * fdx, w_mid + 0.4 * fdx, ym - 0.004, ym + 0.004, le_top, te), color,
             ptype=SKIN_SQ)
        part(SKIN_SQ, sbox(s, w_mid - 0.004, w_mid + 0.004, hb_ + 0.25 * fh, ht_ - 0.25 * fh, le_top, te),
             ([0, 1, 0], [1, 0, 0], [0, 0, -1]), color)

# ---------------------------------------------------------------------------
# Inside the long middle piece: the weapon bay down the centre between two
# keels, the main wheels' slots beside it, and a deck across the top of the
# bay that ties the keels to the body.
BAY_W = 0.5                                 # the bay's half width (the keels' inner faces)
KEEL = 0.055
# The main wheels go straight up into their wells on pistons. Swinging legs
# folded under the jet's own weight on the takeoff roll: a servo holds at
# most 1,000,000 N m, and on a leg this long a jet this heavy needs more as
# soon as a bump tips it a few degrees. A piston takes the weight along its
# length, where it can push with up to 100,000,000 N.
MAIN_TOP = lerp_table(YB, MAIN_M) + 0.65    # the main pistons' tops, m up
MAIN_TRAVEL = MW_D + 0.1                    # how far the wheels rise, m
SLOT = (BAY_W + KEEL, WHEEL_W[1] + 0.02, MAIN_M - MW_D / 2 - 0.12, MAIN_M + MW_D / 2 + 0.12)
YB_MID, YT_MID = lerp_table(YB, 9.0), lerp_table(YT, 9.0)
for s in SIDES:
    box_(sbox(s, BAY_W, BAY_W + KEEL, YB_MID + SKIN, YT_MID - SKIN, BAY_M[0] - 0.1, SLOT[3] + 0.1), DARK)
    # Front and back walls of the bay and the slots.
    box_(sbox(s, 0.0, BAY_W, YB_MID + SKIN, YT_MID - SKIN, BAY_M[0] - 0.1, BAY_M[0]), DARK)
    box_(sbox(s, 0.0, BAY_W, YB_MID + SKIN, YT_MID - SKIN, BAY_M[1], BAY_M[1] + 0.1), DARK)
    box_(sbox(s, BAY_W + KEEL, lerp_table(WB, 9.0), YB_MID + SKIN, YT_MID - SKIN, SLOT[2] - 0.1, SLOT[2]), DARK)
    box_(sbox(s, BAY_W + KEEL, lerp_table(WB, 9.0), YB_MID + SKIN, YT_MID - SKIN, SLOT[3], SLOT[3] + 0.1), DARK)
# The bay's roof.
box_(cbox(BAY_W + KEEL, YT_MID - SKIN - 0.06, YT_MID - SKIN, BAY_M[0] - 0.1, SLOT[3] + 0.1), DARK)

# Lift: the wide flat body is a wing too, and so are the chines and the
# leading-edge extensions ahead of the wings (hidden inside the body).
box_(cbox(1.15, YC + 0.06, YC + 0.1, 6.6, 11.2), BLUE, ptype="aero_panel_dragless")
box_(cbox(1.6, YC + 0.06, YC + 0.1, 4.9, 6.6), BLUE, ptype="aero_panel_dragless")

holes = [(-BAY_W, BAY_W, BAY_M[0], BAY_M[1])]
for s in SIDES:
    a, c = sorted((s * SLOT[0], s * SLOT[1]))
    holes.append((a, c, SLOT[2], SLOT[3]))
holes.append((-NG_W, NG_W, NOSE_WELL[0], NOSE_WELL[1]))
belly_skin(holes)

# ---------------------------------------------------------------------------
# Landing gear. Every leg slides straight up into its well on a piston.
GEAR_MAT = "titanium"     # the legs: heavy enough not to shake on so heavy a jet, far stronger than steel
GEAR_PISTONS, MAIN_PISTONS = [], []
# The nose leg swings back into its well on a hinge servo (build_kit.nose_gear).
NOSE_GEAR = build_kit.nose_gear(
    b, x0=X0, z_hinge=snap(Z(NOSE_GEAR_M)), y_hinge=snap(NG_HINGE_H * M), wheel_d=snap(NW_D * M),
    wheel_w=snap(NW_W * M), wheel_dx=snap(NW_DX * M), belly=snap(NG_BELLY_H * M), roof=snap(NG_ROOF_H * M),
    well_w=snap(NG_W * M), fold=1, hinge_size=snap(NG_HS * M), steer_size=snap(0.12 * M), skin=snap(SKIN * M),
    wall=snap(NG_WALL * M), material=GEAR_MAT, hinge_material=MAT, leg_color=METAL, servo_color=GREY, door_color=NAVY,
    wheel_material=MAT, steer_torque=1500000.0, well_material=MAT)
NOSE_STEER = NOSE_GEAR["steer"]

for s in SIDES:
    # Clear of the keel by a gap, so that the moving rod and leg are not
    # fastened to it: only the mount above the piston touches the keel.
    sx0, sx1 = BAY_W + KEEL + 0.02, BAY_W + KEEL + 0.09
    piston = part("piston", sbox(s, sx0, sx1, MAIN_TOP - 0.1, MAIN_TOP, MAIN_M - 0.07, MAIN_M + 0.07),
                  ([1, 0, 0], [0, -1, 0], [0, 0, -1]), GREY, material=GEAR_MAT,
                  settings={"current_length": MAIN_TRAVEL * M, "target_length": 0.0, "max_length": MAIN_TRAVEL * M,
                            "speed": 1.2, "easing": 2.0, "max_force": 40000000.0,
                            "when_idle": "Return to starting length"})
    GEAR_PISTONS.append(piston)
    MAIN_PISTONS.append(piston)
    # The piston's mount, on the keel beside the weapon bay.
    box_(sbox(s, BAY_W + KEEL, sx1, MAIN_TOP, MAIN_TOP + 0.1, MAIN_M - 0.1, MAIN_M + 0.1), METAL, material=GEAR_MAT)
    axle_h = MW_D / 2
    box_(sbox(s, sx0, sx1, axle_h - 0.08, MAIN_TOP - 0.1, MAIN_M - 0.1, MAIN_M + 0.1), METAL,
         material=GEAR_MAT)
    box_(sbox(s, sx1, WHEEL_W[0], axle_h - 0.07, axle_h + 0.07, MAIN_M - 0.07, MAIN_M + 0.07), METAL,
         material=GEAR_MAT)
    part("wheel", sbox(s, WHEEL_W[0], WHEEL_W[1], 0.0, MW_D, MAIN_M - MW_D / 2, MAIN_M + MW_D / 2),
         IDENT, "#151515", material=MAT, settings={"free_spinning": True, "friction": 20.0})

# The bay doors: one on each side, hinged on the keel, swinging down. Each a
# door hinge servo along the bay's outer edge and a panel on its leaf.
DOOR_SERVOS = []
for s in SIDES:
    across = (-s, 0, 0)
    x_axis = cross(list(across), [0, 1, 0])
    servo = part("door_hinge_servo", sbox(s, BAY_W - 0.07, BAY_W, YB_MID, YB_MID + 0.07,
                                          BAY_M[0] + 0.01, BAY_M[1] - 0.01),
                 (x_axis, list(across), [0, 1, 0]), NAVY,
                 settings={"default_angle": 0.0, "positive_angle": -100.0, "negative_angle": 0.0,
                           "speed": 300.0, "easing": 3000.0, "max_torque": 15000000.0,
                           "when_idle": "Return to default angle"})
    DOOR_SERVOS.append(servo)
    box_(sbox(s, 0.004, BAY_W - 0.07, YB_MID, YB_MID + SKIN, BAY_M[0] + 0.01, BAY_M[1] - 0.01), NAVY)

# ---------------------------------------------------------------------------
# Weapons, all in the alloy. Each missile and bomb hangs on a reload gate,
# built like the J-27's (tools/make_j27.py): a seeker, a contact fuse and a
# gate that sets the warhead off on a hit or as it passes its target, the
# warhead, and fins. The seekers look ahead in a cone and, closer in, all
# round (see the seeker's settings in scripts/part_settings.gd).
MISSILE_D = 0.18           # m across
MISSILE_L = 3.0            # m long
MISSILE_BLAST = 100.0      # m
MISSILE_G = 25.0           # the motor's push, in g of the missile's own weight
MISSILE_RELOAD = 4.0       # s before the rail hangs a fresh one
MISSILE_SAFE = 1.5         # s after leaving the rail before its warhead is armed
# The seeker locks as the missile drops; the motor lights once it has fallen
# clear of the wing, and it turns onto its target once the motor has carried
# it out ahead of the jet. Turning before that (tried first) pulled it back
# up into the wing when the target was higher than the jet.
MISSILE_SEEK = {"looks_for": "Air, then ground", "range": 6500.0, "cone": 30.0, "all_round": 2000.0,
                "steer": "When let go", "turn_g": 60.0, "delay": 1.2, "fuse": 40.0, "spread": True}
MISSILE_IGNITE = 0.5       # s after the drop
MISSILE_PUSH = 12.0        # m/s off the rail
DETECT_G = 150.0           # the contact fuse: well past what turning and the motor put on it
MISSILE_FLOOR = 20.0       # m above the ground, at least, to fire
RAIL_H = YC - WTH          # the wing's underside
BOMB_D = 0.3
BOMB_BLAST = 500.0
BOMB_RELOAD = 4.0
BOMB_SAFE = 2.0
BOMB_SEEK = {"looks_for": "Ground targets", "range": 6500.0, "cone": 75.0, "all_round": 2000.0,
             "steer": "When let go", "turn_g": 25.0, "delay": 0.6, "fuse": 25.0, "spread": True}
BOMB_FLOOR = 550.0         # m above the ground, at least, to drop: the jet clear of its own 500 m blast
BOMB_RELEASE = 0.4         # s after the press: the doors are open
MISSILES = []              # (gate, rocket, fuse gate, warhead, seeker)
BOMBS = []                 # (gate, fuse gate, warhead, seeker)
PAYLOAD_PARTS = []         # every weapon part
MISSILE_PART_SETS = []     # each missile's parts, to weigh one for its motor


def fins(s_axes, cx_w, side, h, m0, chord, span, color):
    """Small triangular fins round a round body centred `cx_w` out on `side`,
    `h` up, from m0 back: one each way in s_axes, each `span` long."""
    for (ux, uy) in s_axes:
        if ux:
            w_a = cx_w + ux * WEAPON_R
            w_b = w_a + ux * span
            fb = sbox(side, min(w_a, w_b), max(w_a, w_b), h - 0.005, h + 0.005, m0, m0 + chord)
            u = (ux * side, 0, 0)
        else:
            y_a = h + uy * WEAPON_R
            fb = sbox(side, cx_w - 0.005, cx_w + 0.005, min(y_a, y_a + uy * span), max(y_a, y_a + uy * span),
                      m0, m0 + chord)
            u = (0, uy, 0)
        PAYLOAD_PARTS.append(tri_panel(fb, u, FWD, color))


def round_body(ptype, side, w, h, r, m0, m1, color, direction=FWD, **kw):
    idx = along(ptype, sbox(side, w - r, w + r, h - r, h + r, m0, m1), direction, color, **kw)
    PAYLOAD_PARTS.append(idx)
    return idx


def guts(side, w, h, m0, seek_settings, inner):
    """The seeker, contact fuse and the gate between them, inside a body
    from m0 back, `inner` m across."""
    q = inner / 2
    seek = part("seeker", sbox(side, w - q, w + q, h - q, h + q, m0, m0 + 0.1), ([-1, 0, 0], [0, 1, 0], [0, 0, -1]),
                DARK, settings=dict(seek_settings))
    det = part("impact_detector", sbox(side, w - q, w + q, h - q, h + q, m0 + 0.1, m0 + 0.2), IDENT, RED,
               settings={"threshold": DETECT_G, "pulse": 0.2})
    fuse = part("boolean_gate", sbox(side, w - q, w + q, h - q / 2, h + q / 2, m0 + 0.2, m0 + 0.3), IDENT, DARK,
                settings={"operation": "OR", "seconds": 1.0, "visible_after_spawn": True},
                links={"a": {"part": det, "output": "triggered"}, "b": {"part": seek, "output": "near"}})
    PAYLOAD_PARTS.extend([seek, det, fuse])
    return seek, fuse


def missile(side, w, nose_m, dy=0.0):
    """An air-to-air missile under the wing, `w` m out, its nose `nose_m`
    back: white, with a red band behind the warhead."""
    global WEAPON_R
    WEAPON_R = MISSILE_D / 2
    first = len(PAYLOAD_PARTS)
    rail = RAIL_H + dy
    r, h, t = MISSILE_D / 2, rail - 0.12 - MISSILE_D / 2, nose_m
    round_body("cone", side, w, h, r, t, t + 0.4, WHITE)
    exp = part("explosive_block", sbox(side, w - r, w + r, h - r, h + r, t + 0.4, t + 0.7), IDENT, WHITE,
               settings={"blast_radius": MISSILE_BLAST})
    PAYLOAD_PARTS.append(exp)
    round_body("cylinder", side, w, h, r, t + 0.7, t + 0.8, RED)
    round_body("cylinder", side, w, h, r, t + 0.8, t + 1.6, WHITE)
    seek, fuse = guts(side, w, h, t + 0.85, MISSILE_SEEK, MISSILE_D * 0.66)
    rocket = part("solid_rocket", sbox(side, w - r, w + r, h - r, h + r, t + 1.6, t + MISSILE_L),
                  ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), WHITE, settings={"thrust": 0.0, "burn_time": 10.0, "ideal": False})
    PAYLOAD_PARTS.append(rocket)
    fins([(1, 0), (-1, 0), (0, -1)], w, side, h, t + 0.9, 0.3, 0.1, WHITE)
    fins([(1, 0), (-1, 0), (0, -1)], w, side, h, t + 2.5, 0.45, 0.16, WHITE)
    rack = part("reload_gate", sbox(side, w - 0.05, w + 0.05, h + r, rail, t + 1.0, t + 2.4),
                ([1, 0, 0], [0, -1, 0], [0, 0, -1]), GREY,
                settings={"reload_time": MISSILE_RELOAD, "reloads": 0.0, "safe_time": MISSILE_SAFE, "push_speed": MISSILE_PUSH})
    MISSILES.append((rack, rocket, fuse, exp, seek))
    MISSILE_PART_SETS.append(PAYLOAD_PARTS[first:])


BOMB_ROOF = YT_MID - SKIN - 0.06       # the bay roof's underside


def bomb(side, w):
    """A guided bomb in the bay, `w` m off the centreline: a long round
    body, a red band behind the warhead, a tapered tail with four fins."""
    global WEAPON_R
    WEAPON_R = BOMB_D / 2
    r, h = BOMB_D / 2, YB_MID + SKIN + 0.13 + BOMB_D / 2
    t0, t1 = BAY_M[0] + 0.15, BAY_M[1] - 0.15
    round_body("cone", side, w, h, r, t0, t0 + 0.3, WHITE)
    exp = part("explosive_block", sbox(side, w - r, w + r, h - r, h + r, t0 + 0.3, t0 + 0.7), IDENT, WHITE,
               settings={"blast_radius": BOMB_BLAST})
    PAYLOAD_PARTS.append(exp)
    round_body("cylinder", side, w, h, r, t0 + 0.7, t0 + 0.8, RED)
    round_body("cylinder", side, w, h, r, t0 + 0.8, t1 - 0.3, WHITE)
    seek, fuse = guts(side, w, h, t0 + 0.85, BOMB_SEEK, BOMB_D * 0.6)
    round_body("cone", side, w, h, r, t1 - 0.3, t1, WHITE, direction=AFT)
    fins([(1, 0), (-1, 0), (0, -1), (0, 1)], w, side, h, t1 - 0.5, 0.45, 0.06, WHITE)
    rack = part("reload_gate", sbox(side, w - 0.05, w + 0.05, h + r, BOMB_ROOF, t0 + 0.5, t0 + 1.4),
                ([1, 0, 0], [0, -1, 0], [0, 0, -1]), GREY,
                settings={"reload_time": BOMB_RELOAD, "reloads": 0.0, "safe_time": BOMB_SAFE, "push_speed": 4.0})
    BOMBS.append((rack, fuse, exp, seek))


WEAPON_R = 0.0
# Fired outer pair first, a side at a time, so the jet stays balanced.
for s in SIDES:
    missile(s, 3.5, 7.75, OUT_DY)    # on the outer wing: it swings with it
for s in SIDES:
    missile(s, 2.4, 7.1)
for s in SIDES:
    bomb(s, 0.25)

# ---------------------------------------------------------------------------
# The gun: a cannon in each shoulder above the inlets, firing straight ahead
# over the leading-edge extensions.
GUN_RATE = 25.0
GUN_RANGE = 1500.0
GUNS = []
for s in SIDES:
    GUNS.append(part("machine_gun", sbox(s, 1.22, 1.32, YC + 0.12, YC + 0.22, 4.75, 5.35),
                     ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), DARK,
                     settings={"fire_rate": GUN_RATE, "range": GUN_RANGE, "unlimited_ammo": True}))

# ---------------------------------------------------------------------------
# Sensors, on the bay's roof.
SENS_H = YT_MID - SKIN - 0.06
ATT = part("attitude_sensor", cbox(0.035, SENS_H - 0.07, SENS_H, 10.0, 10.07), ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), DARK)
SPEED = part("speed_sensor", cbox(0.035, SENS_H - 0.07, SENS_H, 10.1, 10.17), ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), DARK)
ACCEL = part("impact_detector", cbox(0.035, SENS_H - 0.07, SENS_H, 10.2, 10.27), IDENT, DARK,
             settings={"threshold": 100000.0, "pulse": 0.1})
ALT = part("altitude_sensor", cbox(0.035, SENS_H - 0.07, SENS_H, 9.9, 9.97), IDENT, DARK)
# The height finder looks down through the belly, aft of the slots.
DIST = part("distance_sensor", cbox(0.035, YB_MID - 0.005, YB_MID + 0.03, 10.6, 10.67),
            ([1, 0, 0], [0, 0, -1], [0, 1, 0]), DARK, settings={"range": 3000.0})

# ---------------------------------------------------------------------------
# Sensors and defences. The omnidirectional radar is a low white dome on the
# spine behind the canopy fairing, looking every way out to RADAR_RANGE.
# Under the tail, flare and chaff dispensers with their tubes facing down;
# inside the body, an ECM pod and the stealth system.
RADAR_RANGE = 6000.0
RADAR = part("radar", cbox(0.34, YT_MID - 0.02, YT_MID + 0.16, 6.75, 7.43), IDENT, WHITE,
             settings={"range": RADAR_RANGE})
CM_M = 12.55
DISPENSERS = []
for s_ in SIDES:
    yb = lerp_table(YB, CM_M + 0.3)
    for k_, (m0, m1) in (("Flares", (CM_M, CM_M + 0.24)), ("Chaff", (CM_M + 0.3, CM_M + 0.54))):
        DISPENSERS.append(part("countermeasures", sbox(s_, 0.3, 0.54, yb - 0.08, yb + 0.16, m0, m1), IDENT, DARK,
                               settings={"kind": k_, "salvo": 4.0, "gap": 0.12, "load": 30.0}))
ECM = part("ecm_pod", cbox(0.12, 1.2, 1.44, 10.75, 11.35), IDENT, DARK, settings={"burst": 8.0, "cooldown": 20.0})
STEALTH = part("stealth_system", cbox(0.12, 1.2, 1.44, 11.42, 11.66), IDENT, DARK, settings={"share": 0.35})
# A targeting pod: a ground seeker that only looks, ahead and down. Seated,
# it draws the lock box round the ground target the bombs will go for,
# before they drop.
POD = part("seeker", cbox(0.12, 1.2, 1.44, 11.66, 11.9), ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), DARK,
           settings={"looks_for": "Ground targets", "range": 6500.0, "cone": 60.0, "all_round": 0.0,
                     "steer": "Never", "turn_g": 0.0, "delay": 0.0, "fuse": 0.0, "spread": False})

# ---------------------------------------------------------------------------
# The engine's core inside the back of the body: its weight, where a real
# engine's is. The push itself is on hidden thrusters set into it.
CORE_M = (10.6, 14.3)
along("cylinder", cbox(0.5, NOZ_H - 0.5, NOZ_H + 0.5, CORE_M[0], CORE_M[1]), FWD, ENGINE)

# ---------------------------------------------------------------------------
# A weigh-in (overlaps counted twice): the weight, where its centre is, and
# where the lift centres. As the J-27's.
FILL = {"wedge": 0.5, "corner_wedge": 1 / 6, "cylinder": 0.785, "cone": 0.262, "pipe": 0.283,
        "half_cylinder": 0.785, "half_cone": 0.262, "half_frustum": 0.458, "rounded_wedge": 0.524,
        "curved_wedge": 0.667, "convex_curve": 0.785, "aero_panel_triangle": 0.5,
        "aero_panel_triangle_dragless": 0.5, "aero_panel_triangle_skin": 0.5, "servo": 0.5, "sweep_actuator": 0.5, "door_hinge_servo": 0.5, "piston": 0.5,
        "wheel": 0.5, "light_panel": 0.5, "impact_detector": 0.4, "explosive_block": 0.8, "reload_gate": 0.8,
        "ladder": 0.3, "seat": 0.4, "ejection_seat": 0.4, "attitude_sensor": 0.3, "speed_sensor": 0.3, "distance_sensor": 0.3,
        "seeker": 0.4, "thruster": 0.4, "solid_rocket": 0.5, "radar": 0.45, "countermeasures": 0.6,
        "ecm_pod": 0.5, "stealth_system": 0.5}
LOGIC = {"gamepad_input", "input_block", "number_gate", "boolean_gate", "pid_controller", "pwm_generator",
         "camera", "hud_indicator"}
DENSITY = {MAT: DENSITY_ALLOY, "aluminum": 2700.0, "steel": 7850.0, "plastic": 1050.0}


def weigh(parts, payload=True):
    mass = mx = my = mz = 0.0
    area = az = 0.0
    for p_ in parts:
        if p_["type"] in LOGIC:
            continue
        if not payload and p_["material"] == "aluminum" and p_["type"] != "wheel":
            continue
        sx, sy, sz = p_["size"]
        m = sx * sy * sz / 64.0 * FILL.get(p_["type"], 1.0) * DENSITY.get(p_["material"], 1000.0)
        mass += m
        mx += m * p_["pos"][0]
        my += m * p_["pos"][1]
        mz += m * p_["pos"][2]
        if p_["type"].startswith("aero_panel") and abs(p_["y_axis"][1]) > 0.5:
            a = sx * sz / 16.0 * (0.5 if "triangle" in p_["type"] else 1.0)
            z = p_["pos"][2]
            if "triangle" in p_["type"]:
                z += p_["z_axis"][2] * sz / 6.0 * -1.0
            area += a
            az += a * z
    return mass, (mx / mass, my / mass, mz / mass), (az / area if area else 0.0), area


def to_m(z):
    """A z in cells to metres back from the nose."""
    return (ZN - z) / M


if SHAPE_ONLY:
    mass, cg, lz, area = weigh(b.parts)
    print("~%.1f t, centre of mass %.2f m back, %.2f m up (y %.1f cells); lift centre %.2f m back; panels %.0f m2"
          % (mass / 1000.0, to_m(cg[2]), cg[1] / M, cg[1], to_m(lz), area))
    b.write(OUT)
    print("shape: %d parts" % len(b.parts))
    sys.exit(0)

# ===========================================================================
# Engines, hidden thrusters and the flight controls. The control laws are the
# J-27's (tools/make_j27.py), carried over and changed where the F-35
# differs: one engine, all-moving tailplanes in place of canards, no g
# limits, roll posts for hyper mode, and a vertical take-off and landing mode.
AIR_MASS, AIR_CG, LIFT_Z, AREA = weigh(b.parts)
# One missile's mass, for its motor.
MISSILE_MASS = weigh([b.parts[i] for i in MISSILE_PART_SETS[0]])[0]
MISSILE_THRUST = round(MISSILE_G * 9.81 * MISSILE_MASS, -1)
for m_ in MISSILES:
    b.parts[m_[1]]["settings"]["thrust"] = MISSILE_THRUST
# The gear, fins, nozzle and tailplanes are bodies of their own in the game, so
# the main body's centre of mass sits 0.07 game m (0.02 m here) above the whole
# jet's (measured in Godot); with the afterburner's push that much off-line
# pitches the nose up at high speed.
TY_TRIM = 0.02
TY_M = AIR_CG[1] / M + TY_TRIM            # the thrust line's height, m: through the centre of mass
WEIGHT = AIR_MASS * 9.81
DRY = 3600000.0            # N, the right trigger
BURN = 120000000.0         # N, the left trigger on top: enough to pass the J-27's top speed down low
A_MAX = 64.0               # m/s^2: the afterburner pushes it along its path no harder than 6.5 g (the J-27: 6)
TOP_SPEED = 1995.0         # m/s, just short of the game's limit (2000)
ALPHA_TW = 4.0             # thrust to weight allowed far past the stall
REVERSE = 0.15
GEAR_UP_AT = 40.0
GEAR_DOWN_AT = 30.0

VEC = (20.0, 60.0)         # degrees the nozzle swivels for pitch (normal, hyper)
VEC_GROUND = 15.0
YAW_VEC = (8.0, 35.0)      # degrees of sideways push for yaw (hidden)
STAB = (20.0, 60.0)        # the tailplanes' limit
STAB_ROLL = 0.5            # share of the roll command the tailplanes take (each against the other)
RUDDER = (20.0, 35.0)
FLAP = (25.0, 50.0)
PITCH_RATE = (45.0, 200.0)     # deg/s the stick asks for, at most: a rate limit only, no g limit
ROLL_RATE = (220.0, 360.0)
YAW_RATE = (20.0, 80.0)
AOA_LIMIT = 30.0           # normal mode: past this the stick is eased off
FLAP_DROOP = 15.0
KV = 200000.0              # N of vectored push per unit of pitch command
KY = 200000.0              # per unit of yaw command
KRP = 20000.0              # each roll post, per unit of roll command
# Game-style reaction control: hidden jets that add to the surfaces and the
# vectoring, so a jet this big turns like a fighter. Caps in N (normal, hyper).
PITCH_RCS = (6.0e6, 14.0e6)
YAW_RCS = (3.0e6, 8.0e6)
ROLL_POST = (1.0, 3.0)      # the roll posts' share in normal and hyper mode
# The hidden jets' caps in normal flight (N); decoupled flight lets them push
# DC_BOOST times harder, so their ratings carry that much.
VERT_CAP = 15000000.0
SIDE_CAP = 10000000.0
ROLL_CAP = 6000000.0
DC_BOOST = 4.0
VERT_RATING = VERT_CAP * DC_BOOST
SIDE_RATING = SIDE_CAP * DC_BOOST
ROLL_RATING = ROLL_CAP * DC_BOOST
# Decoupled flight (Phase 5): the stick turns the jet freely about its own
# axes at these rates (deg/s) while the air forces stay on.
DC_RATE = {"pitch": 150.0, "roll": 360.0, "yaw": 150.0}
# VTOL.
VTOL_CLIMB = 12.0          # m/s climbing while RB is held
VTOL_SINK = 20.0           # m/s down while D-pad down is held (slowing to a touch near the ground)
VTOL_DRIFT = 1.5           # degrees of tilt per m/s of drift that a hover leans against with the stick centred
VTOL_DRIFT_MAX = 10.0      # degrees at most
VTOL_EXIT = 110.0          # m/s forward: hovering gives way to flying
VTOL_ENTER = 80.0          # m/s forward or less to start hovering
VTOL_TILT = 15.0           # degrees of pitch and bank the stick asks for in a hover
LIFT_RATING = 2.5 * WEIGHT
ASSIST_G = (1.5, 4.0)      # g of straight lift the fan and nozzle add at full stick in flight (normal, hyper)
LIFT_F_M, LIFT_R_M = 5.9, 14.2
ROLL_W_POS = 4.0           # m out: the roll posts

# One thrust line for the engine, at the centre of mass's height.
THRUST = part("thruster", cbox(0.3, TY_M - 0.3, TY_M + 0.3, 12.6, 12.75),
              ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), ENGINE, settings={"thrust": DRY, "ideal": True})
BURNER = part("thruster", cbox(0.3, TY_M - 0.3, TY_M + 0.3, 12.75, 12.9),
              ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), ENGINE, settings={"thrust": BURN, "ideal": True})
# Positive throttle pushes the tail down (the nose up).
VERT = part("thruster", cbox(0.08, TY_M - 0.04, TY_M + 0.04, 14.0, 14.15),
            ([-1, 0, 0], [0, 0, 1], [0, 1, 0]), ENGINE, settings={"thrust": VERT_RATING, "ideal": True})
# Positive throttle pushes the tail to the left (+X): the nose right.
YAW = part("thruster", cbox(0.04, TY_M - 0.08, TY_M + 0.08, 13.8, 13.95),
           ([0, 0, 1], [0, 1, 0], [-1, 0, 0]), ENGINE, settings={"thrust": SIDE_RATING, "ideal": True})
# Lift: a fan behind the cockpit and the nozzle turned down, as the real
# F-35B's; positive throttle pushes up.
UPWARD = ([1, 0, 0], [0, 0, 1], [0, -1, 0])
LIFT_F = part("thruster", cbox(0.25, YC - 0.3, YC + 0.1, LIFT_F_M - 0.2, LIFT_F_M + 0.2), UPWARD, ENGINE,
              settings={"thrust": LIFT_RATING, "ideal": True})
LIFT_R = part("thruster", cbox(0.2, NOZ_H - 0.2, NOZ_H + 0.2, LIFT_R_M - 0.1, LIFT_R_M + 0.1), UPWARD, ENGINE,
              settings={"thrust": LIFT_RATING, "ideal": True})
# Roll posts in the wings: positive pushes that wing up.
ROLLS = {}
for s in SIDES:
    m_mid = (le_at(ROLL_W_POS) + te_at(ROLL_W_POS)) / 2
    ROLLS[s] = part("thruster", sbox(s, ROLL_W_POS - 0.05, ROLL_W_POS + 0.05, YC - 0.035 + OUT_DY, YC + 0.035 + OUT_DY,
                                     m_mid - 0.05, m_mid + 0.05), UPWARD, BLUE,
                    settings={"thrust": ROLL_RATING, "ideal": True})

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

# Counts a signal's switch-ons. The first PID's rate term gives a one-tick
# spike of 1/step as the signal goes from 0 to 1 (a negative one, held at 0,
# as it goes back); the second adds that up over the step, so each switch-on
# adds exactly 1 at any physics rate. (Up to Build 91 a single integrator
# with ki 240 counted how many ticks the signal was on: 1 a tap at 240 steps
# a second, but 2 at 120, so the count was always even there.)
def count(signal):
    step = logic("pid_controller", {"kp": 0.0, "ki": 0.0, "kd": -1.0, "output_min": 0.0, "output_max": 1.0e6},
                 {"measurement": signal})
    return logic("pid_controller", {"kp": 0.0, "ki": 1.0, "kd": 0.0, "output_min": 0.0, "output_max": 1.0e6},
                 {"setpoint": O(step)})


# L3 (or N): a tap turns decoupled flight on and off; held for a second, it
# steps the wings' sweep mode instead (morphing wings). A tap is a press let
# go within 0.8 s. The taps are counted (count()); an odd count is on.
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

k_const = gate("Constant", value=120.0)
sched_slow = gate("Divide", R(k_const), R(v_floor))
sched_slow = gate("Min", R(sched_slow), value=1.3)
k2_const = gate("Constant", value=50000.0)
sched_fast = gate("Divide", R(k2_const), R(q_floor))
sched = gate("Min", R(sched_slow), R(sched_fast))
# The belly's height finder reads 3.5 m on the ground.
GROUND_READ = lerp_table(YB, 10.6) * M * 0.25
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


def boost(cap):
    """A hidden jet's cap: as it was, DC_BOOST times it decoupled."""
    return gate("Add", R(gate("Multiply", R(dc_fly), value=cap * (DC_BOOST - 1.0))), value=cap)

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
CG_M = to_m(AIR_CG[2])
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


# Pitch: the rate the stick asks for. No g limit: only the mode's rate
# limit, and in normal mode an angle of attack guard.
pitch_rate = dc_blend(blend(PITCH_RATE), DC_RATE["pitch"])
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
                                      {"kp": 2.5, "ki": 1.5, "kd": 0.0, "output_min": -30.0, "output_max": 30.0},
                                      30.0, extra=pitch_extra)
# On the runway, past 9 degrees nose up the stick is eased off: the nozzle
# would touch the runway at about 12.
over_nine = gate("Subtract", (ATT, "pitch"), value=9.0)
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
                                {"kp": 1.0, "ki": 0.6, "kd": 0.0, "output_min": -45.0, "output_max": 45.0}, 30.0)
# Yaw: the D-pad asks for a turn; the sideslip asks for a turn into the
# airflow, as fins would.
yaw_rate = dc_blend(blend(YAW_RATE), DC_RATE["yaw"])
slip = gate("Divide", (SPEED, "sideways"), R(fwd_floor))
slip_deg = gate("Multiply", R(slip), value=57.2958 * 2.0)
slip_lim = sym_clamp(slip_deg, 12.0)
slip_cmd = gate("Multiply", R(slip_lim), R(h_fade))
slip_cmd = gate("Multiply", R(slip_cmd), R(normal_share))
slip_cmd = gate("Multiply", R(slip_cmd), R(not_db))       # decoupled: no turning into the airflow
v_unfade = gate("Subtract", R(one), R(v_fade))
Y_, YV_, Y_PID = stability_axis(yaw_in, yaw_rate, (ATT, "yaw_rate"),
                                {"kp": 4.0, "ki": 1.0, "kd": 0.0, "output_min": -40.0, "output_max": 40.0}, 30.0,
                                extra=slip_cmd, share=(v_fade, v_unfade))

# ---------------------------------------------------------------------------
# The engine. The afterburner: held to ALPHA_TW times the weight far past the
# stall, easing off in the last few m/s short of the game's top speed, and
# lighting up and dying away over a second or so. As on the J-27, it pushes
# the jet along its path no harder than A_MAX: past the game's 20 g crash
# limit the tail surfaces would wear out. There is no limit on how hard it
# turns.
top_k = gate("Constant", value=TOP_SPEED + 2.0)
top_room = gate("Subtract", R(top_k), (SPEED, "speed"))
top_share = gate("Multiply", R(top_room), value=1.0 / 6.0)
top_cap = gate("Clamp", R(top_share), value=1.0)
ALPHA_SHARE = max(0.0, (ALPHA_TW * WEIGHT - DRY) / BURN)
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
dry_n = gate("Multiply", R(dry_thr), value=DRY)
wet_n = gate("Multiply", R(burn), value=BURN)
push = gate("Add", R(dry_n), R(wet_n))
fp = gate("Multiply", R(PV_), value=KV)
# Decoupled, a full rate error asks for the whole boosted jet (the rate
# loop's output stops at 30, which is 6 MN in normal flight).
fp = gate("Multiply", R(fp), R(gain(VERT_CAP * DC_BOOST / (30.0 * KV))))
f_cap = gate("Multiply", R(push), R(vec_sin))
f_cap = gate("Add", R(f_cap), R(gate("Multiply", R(blend(PITCH_RCS)), R(fade))))
f_cap = gate("Multiply", R(f_cap), R(boost(1.0)))
# Decoupled and flying, the jets may use their whole boosted strength.
f_cap = gate("Max", R(f_cap), R(gate("Multiply", R(dc_fly), value=VERT_CAP * DC_BOOST)))
f_cap = gate("Min", R(f_cap), R(boost(VERT_CAP)))
f_p = sym_clamp(fp, f_cap)
f_p = gate("Multiply", R(f_p), R(not_hover))
b.link(VERT, "throttle", gate("Multiply", R(f_p), value=1.0 / VERT_RATING), "result")
# Yaw: vectored sideways in flight; in a hover the lift's nozzle turns it.
fy = gate("Multiply", R(YV_), value=KY)
fy = gate("Multiply", R(fy), R(gain(SIDE_CAP * DC_BOOST / (45.0 * KY))))
y_cap = gate("Multiply", R(push), R(yaw_rad))
y_cap = gate("Add", R(y_cap), R(gate("Multiply", R(blend(YAW_RCS)), R(fade))))
y_cap = gate("Multiply", R(y_cap), R(boost(1.0)))
# Decoupled and flying, the jets may use their whole boosted strength.
y_cap = gate("Max", R(y_cap), R(gate("Multiply", R(dc_fly), value=SIDE_CAP * DC_BOOST)))
y_cap = gate("Min", R(y_cap), R(boost(SIDE_CAP)))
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
safe_push = gate("Multiply", R(safe_push), R(boost(1.0)))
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
b.link(THRUST, "throttle", main_final, "result")
b.link(THRUST, "on", main_run, "result")
burn_cos = gate("Multiply", R(burn), R(cos_))
b.link(BURNER, "throttle", burn_cos, "result")
b.link(BURNER, "on", burning, "is_true")
# The nozzle shows the angle; in a hover it turns straight down.
ang_f = gate("Multiply", R(rp2), value=1.0 / 6.0)
ang_f = gate("Add", R(ang_f), value=1.0)
ang = gate("Multiply", R(rp), R(ang_f))
ang = gate("Multiply", R(ang), value=57.2958)
ang = sym_clamp(ang, vec_lim)
ang = gate("Multiply", R(ang), R(not_hover))
ang_down = gate("Multiply", R(hover), value=-90.0)
ang = gate("Add", R(ang), R(ang_down))
b.link(NOZZLE, "angle", ang, "result")

# Roll posts: in hyper mode they add to the roll the surfaces make; in a
# hover they hold the bank.
post_air = gate("Multiply", R(RV_), R(blend(ROLL_POST)))
post_air = gate("Multiply", R(post_air), R(fade))
post_air = gate("Multiply", R(post_air), value=KRP)
post_air = gate("Multiply", R(post_air), R(boost(1.0)))
post_air = gate("Multiply", R(post_air), R(not_hover))
post_hover = gate("Multiply", O(vr_pid), R(hover))
post_hover = gate("Multiply", R(post_hover), value=0.06 * WEIGHT)
post_f = gate("Add", R(post_air), R(post_hover))
post_f = sym_clamp(post_f, boost(ROLL_CAP))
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
# The boarding ladder and walkway fold away while the engines run or the gear is up.
ladder_away = bgate("OR", T(engines_on), (gear_up, "result"))
b.link(LADDER, "stowed", ladder_away, "result")
b.link(WALKWAY, "stowed", ladder_away, "result")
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
sw_auto = gate("Multiply", R(sw_t), value=SWEEP_BACK - AUTO_FWD)
sw_auto = gate("Add", R(sw_auto), value=AUTO_FWD)
sw_pull = gate("Clamp", R(pitch_in), value=1.0)    # a pull only: 0 to 1
sw_mid = gate("Subtract", (SPEED, "speed"), value=150.0)
sw_mid = gate("Multiply", R(sw_mid), value=1.0 / 150.0)
sw_mid = gate("Clamp", R(sw_mid), value=1.0)
sw_ease = gate("Multiply", R(sw_pull), R(sw_mid))
sw_ease = gate("Multiply", R(sw_ease), value=SWEEP_BACK)
sw_auto = gate("Subtract", R(sw_auto), R(sw_ease))
sw_auto = gate("Max", R(sw_auto), value=AUTO_FWD)
sw_low = bgate("OR", (vtol, "result"), (bgate("NOT", (gear_up, "result")), "result"))
sw_low_n = gate("Multiply", (sw_low, "result"), value=1.0)
sw_auto = gate("Select", R(sw_low_n), value=SWEEP_FWD, c=R(sw_auto))
wing_steps = count((l3_long_go, "result"))
wing_mode = gate("Add", O(wing_steps), value=0.5)
wing_mode = gate("Modulo", R(wing_mode), value=3.0)      # 0.5 Auto, 1.5 Forward, 2.5 Back
wing_back = gate("Compare", R(wing_mode), value=2.0)
wing_held = gate("Compare", R(wing_mode), value=1.0)
wing_auto = bgate("NOT", T(wing_held))
wing_fwd = bgate("AND", T(wing_held), (bgate("NOT", T(wing_back)), "result"))
sw_cmd = gate("Select", R(wing_held), value=SWEEP_FWD, c=R(sw_auto))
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
# The leading edge's sweep as flown, for the display: the built 35 degrees
# plus the left wing's swing.
sw_shown = gate("Multiply", (PIVOTS[1], "angle"), value=-1.0)
sw_shown = gate("Add", R(sw_shown), value=35.0)

# ---------------------------------------------------------------------------
# Surfaces.
# Tailplanes: trailing edge up for nose up, each against the other for roll.
stab_lim = blend(STAB)
st_p = gate("Multiply", R(P_), value=0.8)
st_r = gate("Multiply", R(R_), value=STAB_ROLL)
for s in SIDES:
    # Positive turns the leading edge down on the left, up on the right.
    d = gate("Subtract", R(st_p), R(st_r)) if s > 0 else gate("Add", R(st_p), R(st_r))
    d = sym_clamp(d, stab_lim)
    b.link(STABS[s], "angle", gate("Multiply", R(d), value=float(s)), "result")
# Fins: positive swings the trailing edge right, for nose right.
fin_lim = blend(RUDDER)
fin_cmd = sym_clamp(Y_, fin_lim)
for s in SIDES:
    b.link(FINS[s], "angle", fin_cmd, "result")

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
# Weapons. Circle (or R) fires one missile a press, Square (or T) drops one
# bomb a press; Triangle (or the left mouse button) is the guns, above.
# Each press lets go the first gate in line that is loaded, so the rest stay
# on their rails for the next press.


def one_at_a_time(racks, shot):
    """Links each rack's release to `shot` (a one-tick pulse) when it is the
    first rack in the list still loaded. Returns the release gates."""
    out = []
    none_before = None
    for rack in racks:
        go = bgate("AND", R(shot), (rack, "loaded"))
        if none_before is not None:
            go = bgate("AND", R(go), R(none_before))
        b.link(rack, "release", go, "result")
        out.append(go)
        empty = bgate("NOT", (rack, "loaded"))
        none_before = empty if none_before is None else bgate("AND", R(none_before), R(empty))
    return out


def pulse_after(src, seconds):
    """On for a moment, `seconds` after `src` switches on."""
    longer = bgate("Timer", R(src), seconds=seconds + 0.05)
    shorter = bgate("Timer", R(src), seconds=seconds)
    return bgate("AND", R(longer), (bgate("NOT", R(shorter)), "result"))


# Missiles: dropped off the rail, they fall clear, the seeker picks its
# target and turns the missile toward it, and the motor lights.
missile_press = bgate("OR", P(pad("B / Circle", mode="Pulse")), P(key("R", mode="Pulse")))
missile_high = gate("Compare", (DIST, "distance"), value=MISSILE_FLOOR)
missile_shot = bgate("AND", R(missile_press), T(missile_high))
for go, (rack, rocket, fuse, exp, seek) in zip(one_at_a_time([m_[0] for m_ in MISSILES], missile_shot), MISSILES):
    b.link(rocket, "ignite", pulse_after(go, MISSILE_IGNITE), "result")
    b.link(exp, "detonate", fuse, "result")

# Bombs: the bay doors swing open, a bomb drops a moment later, and the
# doors close behind it. Only high enough to be clear of its blast.
bomb_press = bgate("OR", P(pad("X / Square", mode="Pulse")), P(key("T", mode="Pulse")))
bomb_high = gate("Compare", (DIST, "distance"), value=BOMB_FLOOR)
bomb_shot = bgate("AND", R(bomb_press), T(bomb_high))
doors_open = bgate("Timer", R(bomb_shot), seconds=1.6)
for sv in DOOR_SERVOS:
    b.link(sv, "go_positive", doors_open, "result")
waiting = bgate("Timer", R(bomb_shot), seconds=BOMB_RELEASE)
waited = bgate("NOT", R(waiting))
waited_edge = bgate("Timer", R(waited), seconds=EDGE)
bomb_go = bgate("AND", R(waited_edge), R(doors_open))
one_at_a_time([b_[0] for b_ in BOMBS], bomb_go)
for (rack, fuse, exp, seek) in BOMBS:
    b.link(exp, "detonate", fuse, "result")

# Countermeasures: Cross (or Y) lets go a salvo of flares and chaff from
# each dispenser and starts the ECM pod jamming, if it is ready. Stealth is
# on except while the bay doors are open.
cm_press = bgate("OR", P(pad("A / Cross", mode="Pulse")), P(key("Y", mode="Pulse")))
for d_ in DISPENSERS:
    b.link(d_, "fire", cm_press, "result")
b.link(ECM, "jam", cm_press, "result")
doors_shut = bgate("NOT", R(doors_open))
b.link(STEALTH, "on", doors_shut, "result")


# The HUD: modes, weapons left and what just happened.
def indicator(label, color, on=None, value=None):
    links = {}
    if on is not None:
        links["on"] = on
    if value is not None:
        links["value"] = value
    return logic("hud_indicator", {"label": label, "color": color, "show_value": value is not None}, links)


def total(sources):
    run = gate("Add", sources[0], sources[1])
    for src in sources[2:]:
        run = gate("Add", R(run), src)
    return run


missiles_left = total([(m_[0], "loaded") for m_ in MISSILES])
bombs_left = total([(b_[0], "loaded") for b_ in BOMBS])
indicator("HYPER", "#ffb030", on=R(hyper))
indicator("VTOL", "#60d8ff", on=(vtol, "result"))
indicator("DECOUPLED", "#ff70e0", on=(decoupled, "is_true"))
indicator("SWEEP AUTO", "#a0e8ff", on=R(wing_auto), value=R(sw_shown))
indicator("SWEEP FWD", "#ffe070", on=R(wing_fwd), value=R(sw_shown))
indicator("SWEEP BACK", "#ffe070", on=T(wing_back), value=R(sw_shown))
indicator("BAY OPEN", "#ffb030", on=R(doors_open))
indicator("MSL", "#8cff9a", value=R(missiles_left))
indicator("BOMB", "#8cff9a", value=R(bombs_left))
indicator("MISSILE AWAY", "#ffd040", on=R(bgate("Timer", R(missile_shot), seconds=1.5)))
indicator("BOMB AWAY", "#ffd040", on=R(bgate("Timer", R(bomb_go), seconds=1.5)))
indicator("COUNTERMEASURES", "#ffd040", on=R(bgate("Timer", R(cm_press), seconds=1.2)))

# Build 50: a tailhook and a launch bar for the carrier.
HOOK, LAUNCH_BAR = b.fit_carrier_gear(hook_reach=5.0)
b.write(OUT)

names = {"tailhook": HOOK, "launch_bar": LAUNCH_BAR, "seat": SEAT, "camera": CAMERA, "att": ATT, "speed": SPEED, "dist": DIST, "alt": ALT, "accel": ACCEL,
         "steer": NOSE_STEER, "nozzle": NOZZLE, "thrust": THRUST, "burner": BURNER, "vert": VERT, "yaw": YAW,
         "lift_f": LIFT_F, "lift_r": LIFT_R, "roll_L": ROLLS[1], "roll_R": ROLLS[-1],
         "stab_L": STABS[1], "stab_R": STABS[-1], "fin_L": FINS[1], "fin_R": FINS[-1],
         "gun_L": GUNS[0], "gun_R": GUNS[1], "tip_L": TIPS[1], "tip_R": TIPS[-1],
         "main_L": MAIN_PISTONS[0], "main_R": MAIN_PISTONS[1],
         "g_hyper": hyper, "g_hb": hb, "g_burn": burn, "g_accel": dv_s, "g_aoa": aoa, "g_P": P_, "g_R": R_, "g_Y": Y_,
         "g_vtol": vtol, "g_hover": hover, "g_vz": vz, "g_hold": hold_h, "g_lift": lift_total,
         "g_gearup": gear_up, "g_raise": raise_gear, "g_climbed": climbed_past, "g_goup": go_up, "g_tap": tap}
for (s_, i, half_), idx in SURFACES.items():
    names["flap%d_%s_%s" % (i, "L" if s_ > 0 else "R", half_)] = idx
names["nose_hinge"] = NOSE_GEAR["hinge"]
names["nose_brake"] = NOSE_GEAR["brake"]
names["nose_pin"] = NOSE_GEAR["pin"]
names["nose_door_0"] = NOSE_GEAR["doors"][0]
names["nose_door_1"] = NOSE_GEAR["doors"][1]
for k_, g_ in NOSE_GATES.items():
    names["g_ng_" + k_] = g_
for i, p_ in enumerate(GEAR_PISTONS):
    names["gear_%d" % i] = p_
for i, d_ in enumerate(DOOR_SERVOS):
    names["door_%d" % i] = d_
for i, (rack, rocket, fuse, exp, seek) in enumerate(MISSILES):
    names["missile_%d" % i] = rocket
    names["mseeker_%d" % i] = seek
    names["mrack_%d" % i] = rack
    names["mwarhead_%d" % i] = exp
for i, (rack, fuse, exp, seek) in enumerate(BOMBS):
    names["bseeker_%d" % i] = seek
    names["brack_%d" % i] = rack
    names["bwarhead_%d" % i] = exp
names["g_missile_shot"] = missile_shot
names["g_bomb_shot"] = bomb_shot
names["g_doors"] = doors_open
names["radar"] = RADAR
names["pod"] = POD
names["ecm"] = ECM
names["stealth"] = STEALTH
names["pivot_L"] = PIVOTS[1]
names["pivot_R"] = PIVOTS[-1]
names["g_sweep_cmd"] = sw_cmd
names["le_L2"] = LEFLAPS[(1, 2)]
names["g_le_droop"] = le_droop
names["g_wing_mode"] = wing_mode
names["ladder"] = LADDER
names["walkway"] = WALKWAY
names["g_decoupled"] = decoupled
names["g_l3_held"] = l3_held
names["g_cm"] = cm_press
for i, d_ in enumerate(DISPENSERS):
    names["dispenser_%d" % i] = d_
with open(OUT + ".names.json", "w") as f:
    json.dump(names, f)

mass, cg, lift_z, area = weigh(b.parts)
print("parts %d logic %d | ~%.1f t, centre of mass %.2f m back %.2f m up, lift %.2f m back, area %.0f m2 | "
      "thrust line %.2f m up | T/W dry %.2f wet %.1f | missile %.0f kg, %.0f N" % (
          len(b.parts), _logic_slot[0], mass / 1000.0, to_m(cg[2]), cg[1] / M, to_m(lift_z), area, TY_M,
          DRY / (mass * 9.81), (DRY + BURN) / (mass * 9.81), MISSILE_MASS, MISSILE_THRUST))
