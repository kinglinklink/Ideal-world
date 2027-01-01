"""Writes the Stealth Drone: the little jet the F-35 Mini carries six of.

    python3 tools/make_stealth_drone.py saves/"Stealth Drone.json"

A drone bay (the Drone bay part) shows copies of this build and flies them
itself, so there is nothing in it but its shape: a flat-faceted diamond body
with swept wings, 2.1 m long and 2.2 m across. The bay folds the wings over
its back FOLD m out from the middle. The nose points along +Z.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from build_kit import Build, WIDE_X0, IDENT  # noqa: E402

OUT = sys.argv[1] if len(sys.argv) > 1 else "/tmp/Stealth Drone.json"
M = 4.0                    # cells per metre
X0, ZN, H0 = WIDE_X0, 200.0, 0.6
MAT = "rubber"             # a radar-absorbing skin: matt, so it stays dark in the sun
TOP, BELLY, EDGE = "#1d2127", "#101216", "#3a424c"
BLUE, DARK, EYE = "#2d66bd", "#0a0c0f", "#58c8ff"
UP, DOWN, FWD, AFT = (0, 1, 0), (0, -1, 0), (0, 0, 1), (0, 0, -1)
FOLD = 0.47                # m out: where the wings fold
SPAN = 1.09                # m out: the tips
MID, TAIL = 1.15, 2.10     # m back: the body's widest, and its tail
RISE, DROP = 0.11, 0.07    # m: the body's ridge over and under its edge
WING = 0.018               # m: half the wings' thickness

b = Build("Stealth Drone", pad_width=512)


def box(w0, w1, h0, h1, m0, m1):
    a = sorted((X0 + w0 * M, X0 + w1 * M))
    return (a[0], a[1], (H0 + min(h0, h1)) * M, (H0 + max(h0, h1)) * M, ZN - max(m0, m1) * M, ZN - min(m0, m1) * M)


for s in (1, -1):
    out = (s, 0, 0)
    # Eight flat facets make the body: four over, four under.
    for h, color in ((RISE, TOP), (-DROP, BELLY)):
        high = UP if h < 0 else DOWN
        for m, ahead in ((0.0, AFT), (TAIL, FWD)):
            # Each fills the corner at the body's middle.
            b.corner(box(0, s * FOLD, 0, h, m, MID), (-s, 0, 0), high, ahead, color, material=MAT)
    # Inner wing, from the body to the fold, and the wing beyond it, its
    # front edge starting where the body is widest.
    b.add("block", box(s * 0.05, s * (FOLD - 0.002), -WING, WING, MID, 1.78), IDENT, TOP, material=MAT)
    b.add("block", box(s * FOLD, s * SPAN, -WING, WING, 1.56, 1.78), IDENT, TOP, material=MAT)
    b.flat_tri(box(s * FOLD, s * SPAN, -WING, WING, MID, 1.56), (s, 0, 0), FWD, TOP, material=MAT)
    b.flat_tri(box(s * FOLD, s * SPAN, -WING, WING, 1.78, 1.90), (-s, 0, 0), AFT, EDGE, material=MAT)
    b.add("block", box(s * (SPAN - 0.07), s * SPAN, -WING - 0.004, WING + 0.004, 1.56, 1.78), IDENT, BLUE, material=MAT)
    # The intake on its back: a hood, tall at the front, sloping away behind.
    b.wedge(box(s * 0.002, s * 0.12, 0.07, 0.135, 0.92, 1.42), DOWN, FWD, TOP, material=MAT)
# Its mouth, dark.
b.add("block", box(-0.105, 0.105, 0.088, 0.126, 0.905, 0.918), IDENT, DARK, material=MAT)
# The eye under its chin.
b.add("block", box(-0.05, 0.05, -0.048, -0.02, 0.55, 0.65), IDENT, EYE, material=MAT)
b.write(OUT)
print("Stealth Drone: %d parts" % len(b.parts))
