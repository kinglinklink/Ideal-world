"""Writes the B-1B Lancer: a swing-wing bomber filling the build grid.

    python3 tools/make_b1.py "saves/B-1B Lancer.json"

The nose points along +Z, up is +Y, and the pilot's left is +X. Cells are
0.25 m. The pad is 256 x 128 x 256 cells (64 x 32 x 64 m); the jet is as
long and as wide as that pad allows while keeping a B-1's proportions.

Wings hang on the same kind of sweep servo as the F-14. Built straight out
(the forward position; the grid only turns parts by quarter turns, so the
real 15 degree forward sweep is the unswept pose). Airspeed sweeps them
back, and LB or V forces them fully aft the way the F-14's sweep switch
does. Panels ride on the wing, so lift and drag turn with the sweep.

Everything structural is cobalt-titanium alloy. The gear is steel, the
missiles aluminium, the bombs plastic with steel noses, the canopy acrylic.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(__file__))
from build_kit import Build, X0, side_box, holes_cut, IDENT, cross  # noqa: E402

ARGS = [a for a in sys.argv[1:] if not a.startswith("--")]
OUT = ARGS[0] if len(ARGS) > 0 else "/tmp/b1.json"

MAT = "cobalt_titanium"
# Filled in after the airframe is weighed. Four engines.
DRY = 400000.0
BURN = 900000.0
TOP_SPEED = 450.0          # m/s: afterburners ease off here (a bit above a real B-1B dash)
SWEEP_MAX = 58.0           # degrees from fully forward; the real jet travels about 52
GEAR_UP_AT = 50.0
GEAR_DOWN_AT = 35.0
GEAR_TRAVEL = 6.8          # cells the legs rise
REVERSE = 0.04             # share of dry thrust, backwards, on the ground
BOMB_FLOOR = 180.0         # m above the ground: a 100 m blast must not reach the jet
BOMB_BLAST = 100.0
MISSILE_BLAST = 50.0
MISSILE_SAFE = 1.5
BOMB_SAFE = 1.2

BODY = "#2a2e33"
DARK = "#171a1e"
BELLYC = "#454b53"
GLASS = "#163044"
ENGINE = "#0c0d10"
RED = "#9a1c22"
WHITE = "#e4e4e0"
OLIVE = "#4a5230"
NOSE_C = "#3c4148"
METAL = "#5c6168"

b = Build("B-1B Lancer")
SIDES = (1, -1)
ROLES = []          # part index -> role, for the weld check at the end


def add(ptype, box, axes=IDENT, color=BODY, material=MAT, settings=None, links=None, role="body"):
    i = b.add(ptype, box, axes, color, material=material, settings=settings, links=links)
    ROLES.append(role)
    assert ROLES[i] == role
    return i


def box(rect, color=BODY, ptype="block", role="body", **kw):
    kw.setdefault("material", MAT)
    i = b.box(rect, color, ptype, **kw)
    ROLES.append(role)
    return i


def wedge(rect, full_a, full_b, color=BODY, ptype="wedge", role="body", **kw):
    kw.setdefault("material", MAT)
    i = b.wedge(rect, full_a, full_b, color, ptype=ptype, **kw)
    ROLES.append(role)
    return i


def along(ptype, rect, direction, color=BODY, role="body", **kw):
    kw.setdefault("material", MAT)
    i = b.along(ptype, rect, direction, color, **kw)
    ROLES.append(role)
    return i


def tri(rect, u, v, color=BODY, ptype="aero_panel_triangle", role="body", **kw):
    kw.setdefault("material", MAT)
    i = b.tri_panel(rect, u, v, color, ptype=ptype, **kw)
    ROLES.append(role)
    return i


def vert_panel(rect, color=BODY, role="body", ptype="aero_panel"):
    """A slab thin in X, tall in Y, long in Z, lifting sideways (fin, rudder)."""
    return add(ptype, rect, ([0.0, 0.0, 1.0], [1.0, 0.0, 0.0], [0.0, 1.0, 0.0]), color, role=role)


# ---------------------------------------------------------------------------
# Stations. The tail is at low Z, the nose at high Z, filling the pad.
SKIN = 0.5
SPINE_HW = 4.0
SPINE_Y0, SPINE_Y1 = 13.2, 19.6
SPINE_Z0, SPINE_Z1 = 16.0, 232.0
BELLY = 9.0
BODY_TOP = 20.0
BODY_HW = 14.0
BODY_Z0, BODY_Z1 = 92.0, 188.0
FWD_Z0, FWD_Z1 = 188.0, 228.0
NOSE_Z0, NOSE_Z1 = 228.0, 250.0

WING_Y0, WING_Y1 = 15.35, 16.4
GLOVE_Y0, GLOVE_Y1 = 17.45, 18.85
SERVO_Y0, SERVO_Y1 = 16.4, 18.35          # bottom face is the sweep-servo output
PIVOT_DX = 27.0
PIVOT_Z = 134.0
WING_IN = 23.0                            # wing root, clear of the fuselage
TIP_DX = 115.0
HINGE_Z = 126.0
TE_Z = 116.0
LE_ROOT = 166.0
LE_TIP = 146.0

NAC_IN, NAC_OUT = 2.2, 16.2
NAC_Y0, NAC_Y1 = 3.5, 9.2
NAC_Z0, NAC_Z1 = 74.0, 150.0
ENG_Y = 6.25

FIN_X0, FIN_X1 = X0 - 0.55, X0 + 0.55
FIN_Y0, FIN_Y1 = 19.6, 56.0
FIN_Z0, FIN_Z1 = 34.0, 72.0

STAB_Y0, STAB_Y1 = 13.7, 14.9
STAB_Z0, STAB_Z1 = 20.0, 52.0
STAB_DX0, STAB_DX1 = 8.4, 38.0


def tube(x0, x1, y0, y1, z0, z1, skin=SKIN, color=BODY, role="body", top=True, bottom=True):
    """Four walls of a box, open at the ends. Neighbouring tubes that share
    a face weld. Returns nothing; the walls are body structure."""
    if bottom:
        box((x0, x1, y0, y0 + skin, z0, z1), color, role=role)
    if top:
        box((x0, x1, y1 - skin, y1, z0, z1), color, role=role)
    box((x0, x0 + skin, y0, y1, z0, z1), color, role=role)
    box((x1 - skin, x1, y0, y1, z0, z1), color, role=role)


# Spine: the backbone from the tail to the nose. The top is open over the
# cockpit so the seat can see out.
tube(X0 - SPINE_HW, X0 + SPINE_HW, SPINE_Y0, SPINE_Y1, SPINE_Z0, 198.0, color=DARK)
tube(X0 - SPINE_HW, X0 + SPINE_HW, SPINE_Y0, SPINE_Y1, 220.0, SPINE_Z1, color=DARK)
# Cockpit bay: sides and floor only, z 198 to 220.
box((X0 - SPINE_HW, X0 + SPINE_HW, SPINE_Y0, SPINE_Y0 + SKIN, 198.0, 220.0), DARK)
box((X0 - SPINE_HW, X0 - SPINE_HW + SKIN, SPINE_Y0, SPINE_Y1, 198.0, 220.0), DARK)
box((X0 + SPINE_HW - SKIN, X0 + SPINE_HW, SPINE_Y0, SPINE_Y1, 198.0, 220.0), DARK)
# Deck ahead of the windscreen, lower than the canopy so the pilot can see over it.
box((X0 - SPINE_HW, X0 + SPINE_HW, 15.6, 16.2, 218.0, 228.0), BODY)

# Centre body: a wide blended shell. A deck ties it to the spine.
tube(X0 - BODY_HW, X0 + BODY_HW, BELLY, BODY_TOP, BODY_Z0, BODY_Z1, color=BODY, bottom=False)
# Belly in pieces, leaving the bomb bay and the main-gear wells open.
BAY = (X0 - 7.2, X0 + 7.2, 150.0, 198.0)
GEAR_HOLES = []
MAIN_Z = 116.0
MAIN_DX = 20.0
for s in SIDES:
    cx = X0 + s * MAIN_DX
    GEAR_HOLES.append((cx - 2.2, cx + 2.2, MAIN_Z - 3.2, MAIN_Z + 3.2))
for (x0, x1, z0, z1) in holes_cut((X0 - BODY_HW, X0 + BODY_HW, BODY_Z0, BODY_Z1), [BAY] + GEAR_HOLES):
    box((x0, x1, BELLY, BELLY + SKIN, z0, z1), BELLYC)
# Deck at the spine's floor, out to the side walls.
box((X0 - BODY_HW, X0 + BODY_HW, SPINE_Y0, SPINE_Y0 + SKIN, BODY_Z0, BODY_Z1), DARK)
# Upper skin of the blend, an aero panel, from the spine out over the glove root.
box((X0 - BODY_HW, X0 + BODY_HW, BODY_TOP - SKIN, BODY_TOP, BODY_Z0, BODY_Z1), BODY, ptype="aero_panel")

# Gloves: the fixed inner wing the sweep pivots hang under. They overlap the
# spine's side so the pivot's load has a path into the backbone.
for s in SIDES:
    box(side_box(s, SPINE_HW - 0.2, 33.0, GLOVE_Y0, GLOVE_Y1, 108.0, 158.0), BODY, ptype="aero_panel")
    # Leading edge of the glove, sweeping out from the forward body.
    tri(side_box(s, BODY_HW - 0.2, 30.0, GLOVE_Y0, GLOVE_Y1, 158.0, 186.0), (s, 0, 0), (0, 0, 1), BODY)
    # Trailing fillet back toward the nacelle.
    tri(side_box(s, BODY_HW - 0.2, 28.0, GLOVE_Y0, GLOVE_Y1, 96.0, 108.0), (s, 0, 0), (0, 0, -1), BODY)

# Forward fuselage, overlapping the spine, and the nose.
tube(X0 - 5.6, X0 + 5.6, 12.0, 19.6, FWD_Z0, FWD_Z1, color=BODY)
box((X0 - 5.6, X0 + 5.6, 12.0, 12.0 + SKIN, FWD_Z0 - 0.2, FWD_Z0 + 2.0), BODY)  # lap onto the centre belly
along("frustum", (X0 - 5.2, X0 + 5.2, 12.4, 19.2, NOSE_Z0, 244.0), (0, 0, 1), NOSE_C, role="body")
along("cone", (X0 - 2.2, X0 + 2.2, 14.2, 17.6, 244.0, NOSE_Z1), (0, 0, 1), NOSE_C, role="body")
# Chin under the nose, so the guns have a cheek to sit in.
wedge((X0 - 4.5, X0 + 4.5, 10.5, 12.6, 228.0, 242.0), (0, 0, -1), (0, 1, 0), BELLYC)

# Canopy over the open bay: windscreen, bubble, fairing. Acrylic, sitting on
# the deck rather than inside the alloy.
box((X0 - 2.6, X0 + 2.6, 19.55, 20.05, 206.0, 218.5), DARK)   # sill the glass sits on
wedge((X0 - 2.4, X0 + 2.4, 20.05, 23.4, 214.5, 222.5), (0, 0, -1), (0, -1, 0), GLASS,
      ptype="rounded_wedge", role="body", material="acrylic")
add("half_cylinder", (X0 - 2.4, X0 + 2.4, 20.05, 23.4, 206.5, 214.5), IDENT, GLASS,
    material="acrylic", role="body")
wedge((X0 - 2.4, X0 + 2.4, 20.05, 23.4, 200.5, 206.5), (0, 0, 1), (0, -1, 0), BODY,
      ptype="rounded_wedge")

# Seat and the pilot's eye. The camera weighs nothing and may sit in the glass.
SEAT = add("seat", (X0 - 1.6, X0 + 1.6, SPINE_Y0 + SKIN, SPINE_Y0 + 3.2, 207.5, 211.2),
           ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), METAL, material="plastic", role="seat")
CAMERA = add("camera", (X0 - 0.3, X0 + 0.3, 18.2, 18.7, 210.6, 211.1),
             ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), DARK, material="plastic", role="camera",
             settings={"fov": 75.0})
b.link(CAMERA, "seat", SEAT, "occupied")

# Instruments in the cockpit, and a graph that also draws on the screen.
# Airspeed and altitude read the jet themselves; the horizon uses the part's nose.
INST_AX = ([-1, 0, 0], [0, 1, 0], [0, 0, -1])
for (i, kind, label, top) in ((0, "Airspeed", "AIRSPEED", 500.0),
                              (1, "Artificial horizon", "HORIZON", 1.0),
                              (2, "Altitude", "ALTITUDE", 8000.0)):
    add("instrument", (X0 - 2.3 + i * 1.55, X0 - 2.3 + (i + 1) * 1.55 - 0.08, 16.2, 17.75, 218.05, 218.4),
        INST_AX, DARK, material="plastic", role="panel",
        settings={"kind": kind, "label": label, "top": top})

# Boarding ladder on the left, from near the ground up to the cockpit sill.
LADDER = add("ladder", side_box(1, 6.3, 6.6, 1.2, 19.4, 204.0, 206.2),
             ([0, 0, -1], [0, 1, 0], [1, 0, 0]), METAL, material="steel", role="ladder")
box(side_box(1, 5.6, 6.3, 15.8, 16.6, 204.6, 205.6), DARK)
box(side_box(1, 5.6, 6.3, 12.2, 13.0, 204.6, 205.6), DARK)

# ---------------------------------------------------------------------------
# Sweep pivots. Local +Y points down, so the output face is the bottom and
# the glove overlaps only the upper (base) part. Same sign as the F-14:
# positive_angle -58*s sweeps the tip aft.
PIVOTS = {}
for s in SIDES:
    PIVOTS[s] = add("servo", side_box(s, PIVOT_DX - 2.1, PIVOT_DX + 2.1, SERVO_Y0, SERVO_Y1,
                                      PIVOT_Z - 2.6, PIVOT_Z + 2.6),
                    ([1, 0, 0], [0, -1, 0], [0, 0, -1]), DARK, role="pivot",
                    settings={"default_angle": 0.0, "positive_angle": -SWEEP_MAX * s,
                              "negative_angle": 0.0, "speed": 10.0, "easing": 18.0,
                              "max_torque": 20000000.0, "when_idle": "Hold position"})

# Wings. Each is one body hanging on its pivot: aero panels, so the lift
# turns as the wing sweeps. Nothing here may touch the fuselage.
SURFACES = {}
TOP_AXES = ([-1, 0, 0], [0, 0, -1], [0, -1, 0])
BOTTOM_AXES = ([1, 0, 0], [0, 0, -1], [0, 1, 0])
WING_SEGS = [(52.0, 80.0), (82.0, 110.0)]


def split_surface(s, dx0, dx1, y0, y1, hinge_z, chord, name):
    """Split trailing edge, copied from the F-14: two door-hinge leaves."""
    mid = (y0 + y1) / 2.0
    settings = {"default_angle": 0.0, "positive_angle": 50.0, "negative_angle": -50.0,
                "speed": 70.0, "easing": 500.0, "max_torque": 4000000.0,
                "when_idle": "Return to default angle"}
    top = add("door_hinge_servo", side_box(s, dx0, dx1, mid, y1, hinge_z - 1.0, hinge_z),
              TOP_AXES, DARK, role="wing", settings=dict(settings))
    bottom = add("door_hinge_servo", side_box(s, dx0, dx1, y0, mid, hinge_z - 1.0, hinge_z),
                 BOTTOM_AXES, DARK, role="wing", settings=dict(settings))
    t = min(0.22, (y1 - y0) / 3.0)
    box(side_box(s, dx0, dx1, y1 - t, y1, hinge_z - 1.0 - chord, hinge_z - 1.0), BODY,
        ptype="aero_panel", role="wing")
    box(side_box(s, dx0, dx1, y0, y0 + t, hinge_z - 1.0 - chord, hinge_z - 1.0), BODY,
        ptype="aero_panel", role="wing")
    SURFACES[(s, name, "top")] = top
    SURFACES[(s, name, "bottom")] = bottom


for s in SIDES:
    # Root box covers the pivot's bottom face and runs inboard of the flaperons.
    box(side_box(s, WING_IN, 50.0, WING_Y0, WING_Y1, TE_Z, LE_ROOT), BODY, ptype="aero_panel", role="wing")
    # Outer panel back to the tip's leading edge; a triangle fills the sweep of the LE.
    box(side_box(s, 50.0, TIP_DX, WING_Y0, WING_Y1, HINGE_Z, LE_TIP), BODY, ptype="aero_panel", role="wing")
    tri(side_box(s, 50.0, TIP_DX, WING_Y0, WING_Y1, LE_TIP, LE_ROOT), (s, 0, 0), (0, 0, 1), BODY,
        role="wing")
    box(side_box(s, TIP_DX, TIP_DX + 0.7, WING_Y0, WING_Y1, HINGE_Z + 2.0, LE_TIP - 1.0), RED, role="wing")
    split_surface(s, WING_SEGS[0][0], WING_SEGS[0][1], WING_Y0, WING_Y1, HINGE_Z, HINGE_Z - TE_Z - 1.0, "in")
    split_surface(s, WING_SEGS[1][0], WING_SEGS[1][1], WING_Y0, WING_Y1, HINGE_Z, HINGE_Z - TE_Z - 1.0, "out")
    # Tip light: red left, green right.
    add("light_panel", side_box(s, TIP_DX + 0.7, TIP_DX + 0.95, 15.55, 16.15, 128.0, 131.0),
        ([0, 0, 1], [s, 0, 0], [0, s, 0]), "#ff2222" if s > 0 else "#22dd55", role="wing",
        settings={"color": "#ff2222" if s > 0 else "#22dd55", "brightness": 2.0})

# ---------------------------------------------------------------------------
# Tail: a tall fin and all-moving stabilators. The fin is a real vertical
# panel (side force in a slip). Each stab hangs on a servo whose output
# faces outboard; the boom touches only the inboard, base, face.
vert_panel((FIN_X0, FIN_X1, FIN_Y0, FIN_Y1, FIN_Z0 + 6.0, FIN_Z1), BODY, role="body")
# Swept leading edge above the spine.
tri((FIN_X0, FIN_X1, FIN_Y0 + 8.0, FIN_Y1, FIN_Z1, FIN_Z1 + 16.0), (0, 1, 0), (0, 0, 1), BODY,
    ptype="aero_panel_triangle")
RUDDER = add("door_hinge_servo", (FIN_X0, FIN_X1, 26.0, 50.0, FIN_Z0 + 5.0, FIN_Z0 + 6.0),
             ([0, 1, 0], [0, 0, -1], [-1, 0, 0]), DARK, role="rudder_servo",
             settings={"default_angle": 0.0, "positive_angle": 25.0, "negative_angle": -25.0,
                       "speed": 50.0, "easing": 300.0, "max_torque": 6000000.0,
                       "when_idle": "Return to default angle"})
# Leaf of that hinge is the +X skin. The panel is a vertical aero surface
# aft of the fin, touching the leaf and not the fin.
RUDDER_PANEL = vert_panel((FIN_X1 - 0.28, FIN_X1, 26.4, 49.4, FIN_Z0, FIN_Z0 + 5.0), BODY, role="rudder")

STABS = {}
for s in SIDES:
    if s > 0:
        axes = ([0, 0, 1], [1, 0, 0], [0, 1, 0])          # output toward +X
        sx0, sx1 = X0 + SPINE_HW, X0 + STAB_DX0
    else:
        axes = ([0, 0, 1], [-1, 0, 0], [0, -1, 0])        # output toward -X
        sx0, sx1 = X0 - STAB_DX0, X0 - SPINE_HW
    servo = add("servo", (min(sx0, sx1), max(sx0, sx1), 13.15, 15.35, 30.0, 46.0), axes, DARK,
                role="stab_servo",
                settings={"default_angle": 0.0, "positive_angle": 22.0, "negative_angle": -22.0,
                          "speed": 35.0, "easing": 180.0, "max_torque": 8000000.0,
                          "when_idle": "Hold position"})
    STABS[s] = servo
    box(side_box(s, STAB_DX0, STAB_DX1, STAB_Y0, STAB_Y1, STAB_Z0, STAB_Z1), BODY,
        ptype="aero_panel", role="stab")
    # A small root rib so the stab's face fully covers the servo output.
    box(side_box(s, STAB_DX0 - 0.05, STAB_DX0 + 1.2, 13.5, 15.1, 32.0, 44.0), DARK, role="stab")

# Beacon on the spine, just aft of the cockpit.
BEACON = add("light_panel", (X0 - 0.45, X0 + 0.45, SPINE_Y1, SPINE_Y1 + 0.18, 190.0, 191.2),
             IDENT, "#ff1010", role="body", settings={"color": "#ff1010", "brightness": 3.0})

# ---------------------------------------------------------------------------
# Nacelles: two shells under the body, each with two engines. The shell welds
# to the belly. Each nozzle turns on a servo for pitch, thrust along with it.
for s in SIDES:
    tube_x0, tube_x1 = sorted((X0 + s * NAC_IN, X0 + s * NAC_OUT))
    tube(tube_x0, tube_x1, NAC_Y0, NAC_Y1, NAC_Z0, NAC_Z1, skin=0.45, color=DARK)
    # Lap the top skin up into the belly so the shell cannot fall off.
    box((tube_x0, tube_x1, BELLY - 0.15, BELLY + SKIN, NAC_Z0, min(NAC_Z1, BODY_Z1)), DARK)
    # Aft bulkhead the engine mounts share.
    box((tube_x0, tube_x1, ENG_Y - 1.6, ENG_Y + 1.6, NAC_Z0, NAC_Z0 + 1.3), DARK)
    # Inlet lip.
    box((tube_x0, tube_x1, NAC_Y0, NAC_Y1, NAC_Z1, NAC_Z1 + 1.2), ENGINE)

NOZZLES, THRUSTERS, BURNERS, GLOWS = [], [], [], []
R_NOZ, WALL = 2.55, 0.48
for s in SIDES:
    for frac in (0.36, 0.74):
        cx = X0 + s * (NAC_IN + (NAC_OUT - NAC_IN) * frac)
        # Servo: output is the +X face. The mount stays on the base side of
        # that split (the inboard 75 percent of +X) and only on the forward face.
        servo = add("servo", (cx - 1.2, cx + 1.2, ENG_Y - 1.2, ENG_Y + 1.2, 70.6, 72.8),
                    ([0, 0, 1], [1, 0, 0], [0, 1, 0]), DARK, role="noz_servo",
                    settings={"default_angle": 0.0, "positive_angle": 14.0, "negative_angle": -14.0,
                              "speed": 45.0, "easing": 250.0, "max_torque": 4000000.0,
                              "when_idle": "Hold position"})
        NOZZLES.append(servo)
        # Base contact: forward face, x only across the base portion (to cx+0.5; the
        # output starts at cx+0.6 for a servo spanning cx-1.2 to cx+1.2).
        box((cx - 1.2, cx + 0.45, ENG_Y - 1.2, ENG_Y + 1.2, 72.8, NAC_Z0 + 1.3), DARK, role="body")
        # Hub on the output face, reaching aft into the plug.
        box((cx + 1.2, cx + 1.85, ENG_Y - 1.15, ENG_Y + 1.15, 68.35, 72.8), DARK, role="nozzle")
        inner = R_NOZ - WALL
        # Steel plug the thrust bears on. Its forward face meets the hub; it
        # does not enter the hub (different materials).
        box((cx - inner, cx + inner, ENG_Y - inner, ENG_Y + inner, 67.6, 68.35), "#1a1c20",
            material="steel", role="nozzle")
        # Four walls. Inner face meets the plug.
        box((cx - R_NOZ, cx + R_NOZ, ENG_Y + inner, ENG_Y + R_NOZ, 64.2, 70.2), ENGINE, role="nozzle")
        box((cx - R_NOZ, cx + R_NOZ, ENG_Y - R_NOZ, ENG_Y - inner, 64.2, 70.2), ENGINE, role="nozzle")
        box((cx - R_NOZ, cx - inner, ENG_Y - inner, ENG_Y + inner, 64.2, 70.2), ENGINE, role="nozzle")
        box((cx + inner, cx + R_NOZ, ENG_Y - inner, ENG_Y + inner, 64.2, 70.2), ENGINE, role="nozzle")
        THRUSTERS.append(add("thruster", (cx - 0.7, cx + 0.7, ENG_Y - 0.7, ENG_Y + 0.7, 68.3, 69.5),
                             ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), ENGINE, material="steel", role="nozzle",
                             settings={"thrust": DRY, "ideal": True}))
        BURNERS.append(add("thruster", (cx - 0.7, cx + 0.7, ENG_Y - 0.7, ENG_Y + 0.7, 67.7, 68.3),
                           ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), ENGINE, material="steel", role="nozzle",
                           settings={"thrust": BURN, "ideal": True}))
        GLOWS.append(add("light_panel", (cx - 0.8, cx + 0.8, ENG_Y - 0.8, ENG_Y + 0.8, 67.45, 67.7),
                         ([1, 0, 0], [0, 0, -1], [0, 1, 0]), "#ffd36a", material="steel", role="nozzle",
                         settings={"color": "#ffd36a", "brightness": 4.0}))

# Which nozzle index is on which side. Engines were added left-then-right, two each.
SIDE_OF = []
for s in SIDES:
    SIDE_OF.append(s)
    SIDE_OF.append(s)

# ---------------------------------------------------------------------------
# Gear. Steel legs in holes in the belly; alloy shoes tie the piston base to
# the skin without the steel overlapping the alloy. No doors (they are only
# covers). Wheels are on the ground as built; Extend pulls the leg up.
GEAR_PISTONS = []
NOSE_STEER = None


def gear_leg(cx, cz, wheel_d, wheel_w, wheels, steer=False):
    global NOSE_STEER
    p = add("piston", (cx - 1.0, cx + 1.0, BELLY + 0.55, BELLY + 2.15, cz - 1.0, cz + 1.0),
            ([1, 0, 0], [0, -1, 0], [0, 0, -1]), METAL, material="steel", role="gear",
            settings={"current_length": GEAR_TRAVEL, "target_length": 0.0, "max_length": GEAR_TRAVEL,
                      "speed": 1.1, "easing": 2.0, "max_force": 8000000.0,
                      "when_idle": "Return to starting length"})
    GEAR_PISTONS.append(p)
    # Alloy shoes on the hole edges, lapping the belly skin and only the
    # piston's upper (base) face. The piston spans y BELLY+0.55 to +2.15;
    # its base is the upper 75 percent, above about BELLY+0.95.
    for dx0, dx1 in ((1.0, 2.4), (-2.4, -1.0)):
        box((cx + dx0, cx + dx1, BELLY, BELLY + 2.55, cz - 1.0, cz + 1.0), DARK, role="body")
    # Mast up to the glove. Outboard of the fuselage shell, so the belly
    # cannot carry it. Starts above the piston and laps the shoes.
    box((cx - 1.3, cx + 1.3, BELLY + 2.25, GLOVE_Y0 + 0.15, cz - 1.3, cz + 1.3), DARK, role="body")
    top = BELLY + 0.55
    if steer:
        NOSE_STEER = add("servo", (cx - 0.9, cx + 0.9, top - 1.5, top, cz - 0.9, cz + 0.9),
                         ([1, 0, 0], [0, -1, 0], [0, 0, -1]), METAL, material="steel", role="gear",
                         settings={"default_angle": 0.0, "positive_angle": 25.0, "negative_angle": -25.0,
                                   "speed": 50.0, "easing": 300.0, "max_torque": 300000.0,
                                   "when_idle": "Return to default angle"})
        top -= 1.5
    axle_y = wheel_d / 2.0
    box((cx - 0.45, cx + 0.45, axle_y + 0.7, top, cz - 0.45, cz + 0.45), METAL, material="steel", role="gear")
    xs = [cx + o for o in wheels]
    lo = min(xs) - wheel_w / 2.0 - 0.4
    hi = max(xs) + wheel_w / 2.0 + 0.4
    # Axle beam stops short of each tyre so it meets the hub face, not the tread.
    box((min(xs) + wheel_w / 2.0, max(xs) - wheel_w / 2.0, axle_y - 0.45, axle_y + 0.45, cz - 0.4, cz + 0.4)
        if len(xs) > 1 else (cx - 0.45, cx + 0.45, axle_y - 0.45, axle_y + 0.45, cz - 0.4, cz + 0.4),
        METAL, material="steel", role="gear")
    for x in xs:
        add("wheel", (x - wheel_w / 2.0, x + wheel_w / 2.0, 0.0, wheel_d, cz - wheel_d / 2.0, cz + wheel_d / 2.0),
            IDENT, "#141414", material="aluminum", role="gear",
            settings={"free_spinning": True, "friction": 25.0})
    return p


# The forward tube's bottom skin is y 12.0 to 12.5. The nose piston sits
# below that skin; alloy shoes lap the skin and only face the steel.
NOSE_Z = 206.0


def nose_gear():
    global NOSE_STEER
    cx, cz = X0, NOSE_Z
    # Piston below the forward belly skin (y 12.0), not inside it.
    p = add("piston", (cx - 0.9, cx + 0.9, 10.2, 11.95, cz - 0.9, cz + 0.9),
            ([1, 0, 0], [0, -1, 0], [0, 0, -1]), METAL, material="steel", role="gear",
            settings={"current_length": 8.5, "target_length": 0.0, "max_length": 8.5,
                      "speed": 1.1, "easing": 2.0, "max_force": 5000000.0,
                      "when_idle": "Return to starting length"})
    GEAR_PISTONS.append(p)
    for dx0, dx1 in ((0.9, 2.2), (-2.2, -0.9)):
        box((cx + dx0, cx + dx1, 10.2, 12.5, cz - 0.9, cz + 0.9), DARK, role="body")
    top = 10.2
    NOSE_STEER = add("servo", (cx - 0.85, cx + 0.85, top - 1.4, top, cz - 0.85, cz + 0.85),
                     ([1, 0, 0], [0, -1, 0], [0, 0, -1]), METAL, material="steel", role="gear",
                     settings={"default_angle": 0.0, "positive_angle": 22.0, "negative_angle": -22.0,
                               "speed": 45.0, "easing": 280.0, "max_torque": 250000.0,
                               "when_idle": "Return to default angle"})
    top -= 1.4
    wheel_d, wheel_w = 3.4, 1.05
    axle_y = wheel_d / 2.0
    box((cx - 0.4, cx + 0.4, axle_y + 0.55, top, cz - 0.4, cz + 0.4), METAL, material="steel", role="gear")
    for o in (-1.15, 1.15):
        box((cx + (0.4 if o > 0 else o + wheel_w / 2.0), cx + (o - wheel_w / 2.0 if o > 0 else -0.4),
             axle_y - 0.35, axle_y + 0.35, cz - 0.35, cz + 0.35), METAL, material="steel", role="gear")
        add("wheel", (cx + o - wheel_w / 2.0, cx + o + wheel_w / 2.0, 0.05, wheel_d + 0.05,
                      cz - wheel_d / 2.0, cz + wheel_d / 2.0),
            IDENT, "#141414", material="aluminum", role="gear",
            settings={"free_spinning": True, "friction": 20.0})


nose_gear()
for s in SIDES:
    gear_leg(X0 + s * MAIN_DX, MAIN_Z, 5.0, 1.35, [-1.25, 1.25])

# ---------------------------------------------------------------------------
# Weapons. Bombs in the open centre bay (no animated doors). Missiles under
# the gloves, clear of the swinging wing. Guns in the cheeks, muzzles proud
# of the nose so the shot does not hit the jet.
BOMBS = []


def bomb(cx, z0):
    """A heavy bomb, about two tonnes, hanging under the bay ceiling."""
    ceiling = 13.15
    dia = 3.3
    top = ceiling - 0.2
    r = dia / 2.0
    y0, y1 = top - dia, top
    yc = (y0 + y1) / 2.0
    tail, body_l, nose = 1.6, 6.6, 2.0
    zb0, zb1 = z0 + tail, z0 + tail + body_l
    q = dia * 0.32
    exp = add("explosive_block", (cx - q, cx + q, yc - q, yc + q, zb0 + 0.8, zb1 - 1.2), IDENT, OLIVE,
              material="plastic", role="bomb", settings={"blast_radius": BOMB_BLAST})
    det = add("impact_detector", (cx - 0.45, cx + 0.45, yc - 0.45, yc + 0.45, zb1 - 1.15, zb1 - 0.3),
              IDENT, OLIVE, material="plastic", role="bomb", settings={"threshold": 25.0, "pulse": 0.2})
    along("cylinder", (cx - r, cx + r, y0, y1, zb0, zb1), (0, 0, 1), OLIVE, material="plastic", role="bomb")
    along("cone", (cx - r, cx + r, y0, y1, zb1, zb1 + nose), (0, 0, 1), "#3c3f2a", material="steel", role="bomb")
    along("cone", (cx - r * 0.7, cx + r * 0.7, y0 + r * 0.3, y1 - r * 0.3, z0, zb0), (0, 0, -1), OLIVE,
          material="plastic", role="bomb")
    rack = add("reload_gate", (cx - 0.55, cx + 0.55, top, ceiling, (zb0 + zb1) / 2.0 - 2.2, (zb0 + zb1) / 2.0 + 2.2),
               ([1, 0, 0], [0, -1, 0], [0, 0, -1]), METAL, material="aluminum", role="bomb",
               settings={"reload_time": 3.0, "reloads": 0.0, "safe_time": BOMB_SAFE, "push_speed": 4.0})
    # Shoe up to the bay ceiling structure (the spine floor is y 13.2).
    box((cx - 0.7, cx + 0.7, ceiling, SPINE_Y0 + SKIN, (zb0 + zb1) / 2.0 - 2.0, (zb0 + zb1) / 2.0 + 2.0),
        DARK, role="body")
    return rack, exp, det


# Three big bombs in tandem, the aft one first so it drops clear.
for z0 in (151.0, 162.5, 174.0):
    BOMBS.append(bomb(X0, z0))

MISSILES = []


def missile(cx, z):
    d = 1.15
    # The gate's top face meets the glove; the missile hangs on the rail below it.
    rail = GLOVE_Y0 - 0.35
    y0, y1 = rail - d, rail
    yc = (y0 + y1) / 2.0
    rocket = add("solid_rocket", (cx - d / 2.0, cx + d / 2.0, y0, y1, z, z + 6.5),
                 ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), WHITE, material="aluminum", role="missile",
                 settings={"thrust": 60000.0, "burn_time": 6.0, "ideal": False})
    along("cylinder", (cx - d / 2.0, cx + d / 2.0, y0, y1, z + 6.5, z + 11.0), (0, 0, 1), WHITE,
          material="aluminum", role="missile")
    det = add("impact_detector", (cx - 0.4, cx + 0.4, yc - 0.4, yc + 0.4, z + 11.0, z + 11.8),
              IDENT, RED, material="aluminum", role="missile", settings={"threshold": 30.0, "pulse": 0.2})
    along("cylinder", (cx - d / 2.0, cx + d / 2.0, y0, y1, z + 11.0, z + 12.2), (0, 0, 1), RED,
          material="aluminum", role="missile")
    exp = add("explosive_block", (cx - d / 2.0, cx + d / 2.0, y0, y1, z + 12.2, z + 14.6), IDENT, WHITE,
              material="aluminum", role="missile", settings={"blast_radius": MISSILE_BLAST})
    along("cone", (cx - d / 2.0, cx + d / 2.0, y0, y1, z + 14.6, z + 17.2), (0, 0, 1), WHITE,
          material="aluminum", role="missile")
    for (zf, span, chord) in ((z + 0.2, 0.7, 2.0), (z + 12.4, 0.45, 1.3)):
        for (ux, uy) in ((1, 0), (-1, 0), (0, -1)):
            if ux:
                xa = cx + ux * d / 2.0
                fb = (min(xa, xa + ux * span), max(xa, xa + ux * span), yc - 0.06, yc + 0.06, zf, zf + chord)
            else:
                ya = yc + uy * d / 2.0
                fb = (cx - 0.06, cx + 0.06, min(ya, ya + uy * span), max(ya, ya + uy * span), zf, zf + chord)
            tri(fb, (ux, uy, 0), (0, 0, 1), WHITE, ptype="aero_panel_triangle", role="missile", material="aluminum")
    rack = add("reload_gate", (cx - 0.35, cx + 0.35, rail, GLOVE_Y0, z + 5.0, z + 12.0),
               ([1, 0, 0], [0, -1, 0], [0, 0, -1]), METAL, material="aluminum", role="missile",
               settings={"reload_time": 3.0, "reloads": 0.0, "safe_time": MISSILE_SAFE, "push_speed": 8.0})
    MISSILES.append((rack, rocket, det, exp))


for s in SIDES:
    missile(X0 + s * 18.5, 118.0)
    missile(X0 + s * 21.2, 124.0)

# Cheek guns and cannons. Nothing of the jet is ahead of the muzzles.
GUN_AX = ([-1, 0, 0], [0, 1, 0], [0, 0, -1])
GUNS, CANNONS = [], []
for s in SIDES:
    GUNS.append(add("machine_gun", side_box(s, 1.3, 2.5, 10.7, 11.7, 236.0, 243.5), GUN_AX, METAL,
                    role="body", settings={"fire_rate": 20.0, "range": 1800.0, "unlimited_ammo": True}))
    CANNONS.append(add("large_cannon", side_box(s, 2.7, 4.0, 11.5, 12.8, 230.0, 240.0), GUN_AX, METAL,
                       role="body", settings={"unlimited_ammo": True}))

# Sensors inside the spine, alloy so they may sit in the structure.
ATT = add("attitude_sensor", (X0 - 0.5, X0 + 0.5, SPINE_Y0, SPINE_Y0 + 1.3, 160.0, 161.0),
          ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), DARK, role="sensor")
SPEED = add("speed_sensor", (X0 - 0.5, X0 + 0.5, SPINE_Y0, SPINE_Y0 + 1.3, 162.0, 163.0),
            ([-1, 0, 0], [0, 1, 0], [0, 0, -1]), DARK, role="sensor")
ALT = add("altitude_sensor", (X0 - 0.5, X0 + 0.5, SPINE_Y0, SPINE_Y0 + 1.3, 164.0, 165.0), IDENT, DARK, role="sensor")
# Height finder in the left nacelle belly, pointing down, clear of the bay.
DIST = add("distance_sensor", side_box(1, 10.5, 11.5, NAC_Y0, NAC_Y0 + 0.45, 100.0, 101.2),
           ([1, 0, 0], [0, 0, -1], [0, 1, 0]), DARK, role="sensor", settings={"range": 4000.0})

# ---------------------------------------------------------------------------
# Weigh the airframe (logic is not placed yet) and size the engines to it.
DENSITY = {"cobalt_titanium": 220.0, "steel": 7850.0, "aluminum": 2700.0, "plastic": 1050.0,
           "acrylic": 1180.0, "glass": 2500.0, "balsa": 150.0}
FILL = {"wedge": 0.5, "corner_wedge": 1.0 / 6.0, "rounded_wedge": 0.524, "curved_wedge": 0.667,
        "cylinder": 0.785, "cone": 0.262, "frustum": 0.458, "half_cylinder": 0.785,
        "aero_panel_triangle": 0.5, "aero_panel_triangle_dragless": 0.5,
        "servo": 0.5, "door_hinge_servo": 0.5, "piston": 0.5, "wheel": 0.5,
        "light_panel": 0.5, "impact_detector": 0.4, "explosive_block": 0.8,
        "reload_gate": 0.8, "ladder": 0.3, "seat": 0.4, "instrument": 0.6,
        "machine_gun": 0.3, "large_cannon": 0.3, "thruster": 0.4, "solid_rocket": 0.5,
        "camera": 0.0}


def part_mass(p):
    if p["type"] in ("gamepad_input", "input_block", "number_gate", "boolean_gate", "pid_controller",
                     "pwm_generator", "mouse_click", "camera"):
        return 0.0
    sx, sy, sz = p["size"]
    return sx * sy * sz / 64.0 * FILL.get(p["type"], 1.0) * DENSITY.get(p["material"], 1000.0)


def weigh(parts):
    mass = mx = my = mz = 0.0
    area = 0.0
    for p in parts:
        m = part_mass(p)
        mass += m
        mx += m * p["pos"][0]
        my += m * p["pos"][1]
        mz += m * p["pos"][2]
        if p["type"].startswith("aero_panel") and abs(p["y_axis"][1]) > 0.5:
            sx, sy, sz = p["size"]
            area += sx * sz / 16.0 * (0.5 if "triangle" in p["type"] else 1.0)
    cg = (mx / mass, my / mass, mz / mass) if mass else (0, 0, 0)
    return mass, cg, area


MASS, CG, WING_AREA = weigh(b.parts)
WEIGHT = MASS * 9.81
# Dry thrust near 0.8 of the weight altogether, so it rolls and climbs.
# Afterburners add about the same again. Both are per engine.
DRY = round(0.80 * WEIGHT / 4.0, -2)
BURN = round(0.90 * WEIGHT / 4.0, -2)
for t in THRUSTERS:
    b.parts[t]["settings"]["thrust"] = DRY
for t in BURNERS:
    b.parts[t]["settings"]["thrust"] = BURN
# Missiles: enough thrust to pull away at about 12 g.
m_one = weigh([p for p in b.parts if ROLES[b.parts.index(p)] == "missile" and p["type"] != "reload_gate"])[0] / 4.0
M_THRUST = round(max(12.0 * 9.81 * m_one, 20000.0), -2)
for (rack, rocket, det, exp) in MISSILES:
    b.parts[rocket]["settings"]["thrust"] = M_THRUST

# ---------------------------------------------------------------------------
# Logic. Hidden and weightless once spawned. Kept in the low corner, under
# nothing of the jet (the belly is at y 9, the logic at y 0).
_logic_slot = [0]


def logic(ptype, settings, links=None):
    n = _logic_slot[0]
    _logic_slot[0] += 1
    col, row = n % 16, n // 16
    x, z = 1.2 + col * 1.35, 1.2 + row * 1.35
    d = {}
    if links:
        d = {port: {"part": src, "output": out} for port, (src, out) in links.items()}
    return add(ptype, (x, x + 1.0, 0.05, 0.55, z, z + 1.0), IDENT, "#2a2c33", material="plastic",
               role="logic", settings=settings, links=d)


def pad(control, scale=1.0, mode="Hold", curve=1.0, deadzone=0.12, second=None):
    s = {"control": control, "mode": mode, "curve": curve, "deadzone": deadzone, "scale": scale,
         "output": "Number from two controls" if second else "One control"}
    if second:
        s["second_control"] = second
    return logic("gamepad_input", s)


def key(k, mode="Hold", second=None):
    return logic("input_block", {"key": k, "mode": mode,
                                 "output": "Number from two keys" if second else "Boolean",
                                 "second_key": second or ""})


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
    """Hold src between -limit and limit. limit is a gate index or a float."""
    if isinstance(limit, float) or isinstance(limit, int):
        neg = gate("Constant", value=-float(limit))
        pos = gate("Constant", value=float(limit))
        return gate("Clamp", R(src), R(neg), R(pos))
    neg = gate("Multiply", R(limit), value=-1.0)
    return gate("Clamp", R(src), R(neg), R(limit))


# Sticks, the same way round as the other jets.
pad_pitch = pad("Left stick Y (up +)", curve=1.5, deadzone=0.1)
key_pitch = key("W", second="S")
pitch_in = gate("Add", V(pad_pitch), V(key_pitch))
pad_roll = pad("Left stick X (right +)", curve=1.5, deadzone=0.1)
key_roll = key("D", second="A")
roll_in = gate("Add", V(pad_roll), V(key_roll))
pad_yaw = pad("D-pad right", second="D-pad left")
key_yaw = key("X", second="Z")
yaw_in = gate("Add", V(pad_yaw), V(key_yaw))

# Throttle: right trigger, M for cruise, K for full. Left trigger (or Shift)
# adds the afterburners on top, and only once the right trigger is full in,
# the same rule as the F-14, the SR-71 and the J-27. The trigger is analog.
pad_rt = pad("RT / R2 trigger", deadzone=0.04)
key_k = key("K")
key_m = key("M", mode="Toggle")
cruise = gate("Multiply", V(key_m), value=0.5)
t1 = gate("Max", V(pad_rt), R(cruise))
throttle = gate("Max", R(t1), V(key_k))
engines_on = gate("Compare", R(throttle), value=0.02)
full_power = gate("Compare", R(throttle), value=0.97)
pad_lt = pad("LT / L2 trigger", deadzone=0.04)
key_shift = key("Shift")
burn_ask = gate("Max", V(pad_lt), V(key_shift))
burn_wanted = gate("Multiply", R(burn_ask), T(full_power))

# Afterburners spool over a couple of seconds, ease off at TOP_SPEED, and
# are cut back if the jet is already accelerating hard (a heavy airframe,
# but the pilot still only wants a few g).
top_k = gate("Constant", value=TOP_SPEED + 2.0)
top_room = gate("Subtract", R(top_k), (SPEED, "speed"))
top_share = gate("Multiply", R(top_room), value=1.0 / 8.0)
top_cap = gate("Clamp", R(top_share), value=1.0)
dvdt = logic("pid_controller", {"kp": 0.0, "ki": 0.0, "kd": -1.0, "output_min": -4000.0, "output_max": 4000.0},
             {"measurement": (SPEED, "speed")})
dv_s = logic("pid_controller", {"kp": 0.0, "ki": 12.0, "kd": 0.0, "output_min": -4000.0, "output_max": 4000.0},
             {"setpoint": O(dvdt)})
b.link(dv_s, "measurement", dv_s, "output")
A_MAX = 18.0
a_over = gate("Subtract", O(dv_s), value=A_MAX)
a_over = gate("Max", R(a_over), value=0.0)
a_cut = gate("Multiply", R(a_over), value=0.15)
burn_set = gate("Subtract", R(burn_wanted), R(a_cut))
burn_set = gate("Min", R(burn_set), R(top_cap))
burn_set = gate("Max", R(burn_set), value=0.0)
burn = logic("pid_controller", {"kp": 0.0, "ki": 0.45, "kd": 0.0, "output_min": 0.0, "output_max": 1.0},
             {"setpoint": R(burn_set)})
b.link(burn, "measurement", burn, "output")
burning = gate("Compare", O(burn), value=0.01)

# Gain schedule. A large jet needs less surface as it goes faster; past a
# point the schedule falls with speed squared so the moment stays in bounds.
# The low-speed end is higher than the F-14's because the inertia is higher.
v_floor = gate("Max", (SPEED, "speed"), value=70.0)
v2 = gate("Multiply", (SPEED, "speed"), (SPEED, "speed"))
k_const = gate("Constant", value=160.0)
sched_slow = gate("Divide", R(k_const), R(v_floor))
sched_slow = gate("Min", R(sched_slow), value=1.4)
v2_floor = gate("Max", R(v2), value=1.0)
k2 = gate("Constant", value=70000.0)
sched_fast = gate("Divide", R(k2), R(v2_floor))
sched = gate("Min", R(sched_slow), R(sched_fast))
# Direct stick below about 40 m/s or near the ground; the PIDs have it by
# 85 m/s and 15 m up. On the ground their setpoints follow the measurement,
# so the integrals do not wind up before takeoff.
v_over = gate("Subtract", (SPEED, "speed"), value=40.0)
v_share = gate("Multiply", R(v_over), value=1.0 / 45.0)
v_fade = gate("Clamp", R(v_share), value=1.0)
h_over = gate("Subtract", (DIST, "distance"), value=5.0)
h_share = gate("Multiply", R(h_over), value=1.0 / 10.0)
h_fade = gate("Clamp", R(h_share), value=1.0)
fade = gate("Min", R(v_fade), R(h_fade))
one = gate("Constant", value=1.0)
unfade = gate("Subtract", R(one), R(fade))


def stability_axis(stick, rate_limit, measured, pid_settings, direct_gain, extra=None):
    """Rate command, attitude hold. Outputs are clamped by the PID, and the
    integral stops growing at the clamp (the PID part does that itself).
    rate_limit is a gate. extra, if any, adds to the rate asked for."""
    cmd = gate("Multiply", R(stick), R(rate_limit))
    if extra is not None:
        cmd = gate("Add", R(cmd), R(extra))
    err = gate("Subtract", R(cmd), measured)
    err_f = gate("Multiply", R(err), R(fade))
    setpoint = gate("Add", measured, R(err_f))
    pid = logic("pid_controller", pid_settings, {"setpoint": R(setpoint), "measurement": measured})
    flying = gate("Multiply", O(pid), R(sched))
    direct = gate("Multiply", R(stick), value=direct_gain)
    direct_f = gate("Multiply", R(direct), R(unfade))
    return gate("Add", R(flying), R(direct_f))


# Pitch: a bomber, not a fighter. Full stick asks up to 10 deg/s and no more
# than about 2.5 g. Roll is deliberately slower than the F-14's. Yaw damps,
# and a little sideslip command weathercocks the nose like the B-2's.
g_cap = gate("Constant", value=2.5 * 9.81 * 57.2958)
g_rate = gate("Divide", R(g_cap), R(v_floor))
pitch_rate = gate("Min", R(g_rate), value=10.0)
P_ = stability_axis(pitch_in, pitch_rate, (ATT, "pitch_rate"),
                    {"kp": 2.2, "ki": 0.7, "kd": 0.12, "output_min": -20.0, "output_max": 20.0}, 16.0)
roll_cap = gate("Constant", value=16000.0)
roll_fast = gate("Divide", R(roll_cap), R(v_floor))
roll_rate = gate("Min", R(roll_fast), value=40.0)
R_ = stability_axis(roll_in, roll_rate, (ATT, "roll_rate"),
                    {"kp": 0.85, "ki": 0.28, "kd": 0.08, "output_min": -28.0, "output_max": 28.0}, 22.0)
side_cap = gate("Constant", value=1.2 * 9.81 * 57.2958)
side_rate = gate("Divide", R(side_cap), R(v_floor))
yaw_rate = gate("Min", R(side_rate), value=8.0)
fwd_floor = gate("Max", (SPEED, "forward"), value=40.0)
slip = gate("Divide", (SPEED, "sideways"), R(fwd_floor))
slip_deg = gate("Multiply", R(slip), value=57.3)
slip_cmd = sym_clamp(slip_deg, 6.0)
slip_cmd = gate("Multiply", R(slip_cmd), R(h_fade))
Y_ = stability_axis(yaw_in, yaw_rate, (ATT, "yaw_rate"),
                    {"kp": 2.0, "ki": 0.35, "kd": 0.1, "output_min": -22.0, "output_max": 22.0}, 18.0,
                    extra=slip_cmd)

# Wing sweep. Automatic: forward below 100 m/s, fully aft by 280 m/s.
# LB or V, the F-14's sweep switch, forces them fully aft on top of that.
sp_lo = gate("Constant", value=100.0)
sp_hi = gate("Constant", value=280.0)
frac = gate("Map range", (SPEED, "speed"), R(sp_lo), R(sp_hi))
frac = gate("Clamp", R(frac), value=1.0)
sweep = gate("Multiply", R(frac), value=SWEEP_MAX)
key_v = key("V", mode="Toggle")
pad_lb = pad("LB / L1", mode="Toggle")
sweep_manual = bgate("XOR", P(key_v), P(pad_lb))
for s in SIDES:
    ang = gate("Multiply", R(sweep), value=-float(s))
    b.link(PIVOTS[s], "angle", ang, "result")
    b.link(PIVOTS[s], "go_positive", sweep_manual, "result")

# Gear, before the flaps, so the flaps can droop while it is down.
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
for p in GEAR_PISTONS:
    b.link(p, "extend", gear_up, "result")

# Air brake, and takeoff flap droop while the gear is down and it is slow.
pad_brake = pad("D-pad down")
key_brake = key("Q")
brake_on = bgate("OR", P(pad_brake), P(key_brake))
brake_full = gate("Multiply", (brake_on, "result"), value=40.0)
brake_v2 = gate("Max", R(v2), value=22500.0)
brake_k = gate("Constant", value=22500.0)
brake_share = gate("Divide", R(brake_k), R(brake_v2))
brake = gate("Multiply", R(brake_full), R(brake_share))
v_room = gate("Multiply", (SPEED, "speed"), value=-1.0 / 50.0)
v_room = gate("Add", R(v_room), value=140.0 / 50.0)
v_room = gate("Clamp", R(v_room), value=1.0)
droop = gate("Multiply", R(v_room), (gear_down_now, "result"))
droop = gate("Multiply", R(droop), value=12.0)     # degrees TE down
P_flaps = gate("Subtract", R(P_), R(droop))

# Flaperons. Positive lifts the trailing edge, as on the F-14, and both
# leaves are flipped because positive swing closes them inward.
SIGN = -1.0
half_r = gate("Multiply", R(R_), value=0.55)
deflection = {
    (-1, "in"): gate("Add", R(P_flaps), R(half_r)),
    (1, "in"): gate("Subtract", R(P_flaps), R(half_r)),
    (-1, "out"): gate("Add", R(P_flaps), R(R_)),
    (1, "out"): gate("Subtract", R(P_flaps), R(R_)),
}
opened = {}
for key_, dsrc in list(deflection.items()):
    if dsrc in opened:
        top_g, bottom_g = opened[dsrc]
    else:
        neg_d = gate("Multiply", R(dsrc), value=-1.0)
        up_only = gate("Max", R(dsrc), value=0.0)
        down_only = gate("Max", R(neg_d), value=0.0)
        top_g = gate("Add", R(up_only), R(brake))
        bottom_g = gate("Add", R(down_only), R(brake))
        top_g = gate("Multiply", R(top_g), value=SIGN)
        bottom_g = gate("Multiply", R(bottom_g), value=SIGN)
        top_g = sym_clamp(top_g, 48.0)
        bottom_g = sym_clamp(bottom_g, 48.0)
        opened[dsrc] = (top_g, bottom_g)
    s, name = key_
    b.link(SURFACES[(s, name, "top")], "angle", top_g, "result")
    b.link(SURFACES[(s, name, "bottom")], "angle", bottom_g, "result")

# All-moving tails: pitch together, roll apart. Signs match a servo whose
# positive angle raises the left trailing edge and lowers the right one.
for s in SIDES:
    # Left (s>0): P - R raises its trailing edge. Right: -(P + R), because
    # that servo's positive angle lowers the trailing edge.
    if s > 0:
        cmd = gate("Subtract", R(P_), R(R_))
    else:
        cmd = gate("Add", R(P_), R(R_))
        cmd = gate("Multiply", R(cmd), value=-1.0)
    cmd = sym_clamp(cmd, 18.0)
    b.link(STABS[s], "angle", cmd, "result")
b.link(RUDDER, "angle", Y_, "result")

# Pitch thrust vectoring. All four nozzles follow the pitch command, less
# when the afterburners are lit (the same thrust then turns through a
# smaller angle). On the runway, past 7 degrees nose-up, the nozzles ease
# off so they don't dig in.
burn_ratio = gate("Multiply", O(burn), value=BURN / max(DRY, 1.0))
thrust_ratio = gate("Add", R(burn_ratio), value=1.0)
vector_raw = gate("Multiply", R(P_), value=0.55)
vector = gate("Divide", R(vector_raw), R(thrust_ratio))
over = gate("Subtract", (ATT, "pitch"), value=7.0)
over = gate("Max", R(over), value=0.0)
guard = gate("Multiply", R(over), value=3.0)
guard = gate("Multiply", R(guard), R(unfade))
vector = gate("Subtract", R(vector), R(guard))
vector = sym_clamp(vector, 12.0)
for n in NOZZLES:
    b.link(n, "angle", vector, "result")

# Nose wheel.
if NOSE_STEER is not None:
    steer = gate("Multiply", R(yaw_in), value=18.0)
    b.link(NOSE_STEER, "angle", steer, "result")

# Reverse thrust on the ground: RB or N.
pad_rb = pad("RB / R1")
key_n = key("N")
rev_ask = bgate("OR", P(pad_rb), P(key_n))
rev_high = gate("Compare", (DIST, "distance"), value=6.0)
rev_low = bgate("NOT", T(rev_high))
reversing = bgate("AND", (rev_ask, "result"), (rev_low, "result"))
not_reversing = bgate("NOT", (reversing, "result"))
rev_part = gate("Multiply", (reversing, "result"), value=-REVERSE)

# Differential thrust for yaw, only once flying. Left side (s>0) gets more
# thrust when the yaw command is positive, which yaws the nose right.
diff = gate("Multiply", R(Y_), value=0.004)
diff = gate("Multiply", R(diff), R(v_fade))
diff = sym_clamp(diff, 0.12)

SIDE_THR = {}
for s in (1, -1):
    side = gate("Add" if s > 0 else "Subtract", R(throttle), R(diff))
    side = gate("Clamp", R(side), value=1.0)
    fwd = gate("Multiply", R(side), (not_reversing, "result"))
    side_final = gate("Add", R(fwd), R(rev_part))
    SIDE_THR[s] = side_final

for i, s in enumerate(SIDE_OF):
    side_on = gate("Compare", R(SIDE_THR[s]), value=0.02)
    side_run = bgate("OR", T(side_on), (reversing, "result"))
    b.link(THRUSTERS[i], "throttle", SIDE_THR[s], "result")
    b.link(THRUSTERS[i], "on", side_run, "result")
    b.link(BURNERS[i], "throttle", burn, "output")
    b.link(BURNERS[i], "on", burning, "is_true")

# Glow.
ring = gate("Multiply", R(throttle), value=255.0)
for g in GLOWS:
    b.link(g, "on", engines_on, "is_true")
    b.link(g, "red", ring, "result")
    b.link(g, "green", gate("Multiply", R(throttle), value=140.0), "result")
    b.link(g, "blue", gate("Multiply", O(burn), value=180.0), "result")
beacon = logic("pwm_generator", {"frequency": 1.0, "duty": 10.0})
b.link(BEACON, "on", beacon, "output")

# The screen graph: airspeed, altitude, pitch, sweep. This is the avionics
# display the other builds use (a graph part with "on screen" set).
GRAPH = add("graph_display", (X0 - 1.6, X0 + 1.6, 16.2, 17.6, 218.4, 218.75), INST_AX, DARK,
            material="plastic", role="panel",
            settings={"window": 20.0, "low": 0.0, "high": 0.0, "on_screen": True,
                      "label_a": "Speed", "label_b": "Alt", "label_c": "Pitch", "label_d": "Sweep"})
b.link(GRAPH, "a", SPEED, "speed")
b.link(GRAPH, "b", ALT, "altitude")
b.link(GRAPH, "c", ATT, "pitch")
b.link(GRAPH, "d", sweep, "result")

# Ladder stows once the engines run or the gear is up.
ladder_away = bgate("OR", T(engines_on), (gear_up, "result"))
b.link(LADDER, "stowed", ladder_away, "result")


def ripple(control, k, per_second, ok=None):
    held = bgate("OR", P(pad(control)), P(key(k)))
    if ok is not None:
        held = bgate("AND", (held, "result"), ok)
    clock = logic("pwm_generator", {"frequency": per_second, "duty": 40.0}, {"enable": (held, "result")})
    return bgate("Timer", (clock, "output"), seconds=0.004)


def first_loaded(shot, racks):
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


# Missiles: Y or R, one at a time, holding keeps firing as they reload.
shot = ripple("Y / Triangle", "R", 2.0)
for (rack, rocket, det, exp), fire in zip(MISSILES, first_loaded(shot, [m[0] for m in MISSILES])):
    b.link(rack, "release", fire, "result")
    b.link(rocket, "ignite", fire, "result")
    b.link(exp, "detonate", det, "triggered")

# Bombs: X or B on the keyboard. Only above BOMB_FLOOR.
high_enough = gate("Compare", (DIST, "distance"), value=BOMB_FLOOR)
drop = ripple("X / Square", "B", 0.5, ok=T(high_enough))
for (rack, exp, det), fire in zip(BOMBS, first_loaded(drop, [g for (g, e, d_) in BOMBS])):
    b.link(rack, "release", fire, "result")
    b.link(exp, "detonate", det, "triggered")

# Guns and cannons.
pad_b = pad("B / Circle")
mouse_l = logic("mouse_click", {"button": "Left", "mode": "Hold"})
guns = bgate("OR", P(pad_b), P(mouse_l))
for g in GUNS:
    b.link(g, "fire", guns, "result")
pad_a = pad("A / Cross")
key_f = key("F")
cannons = bgate("OR", P(pad_a), P(key_f))
for c in CANNONS:
    b.link(c, "fire", cannons, "result")

b.write(OUT)

# ---------------------------------------------------------------------------
# Checks. These mirror the game's rules: inside the pad, different materials
# may touch but not overlap, and a swinging part must not touch the fuselage
# or the joint locks.

def aabb(p):
    pos, size = p["pos"], p["size"]
    axes = (p["x_axis"], p["y_axis"], p["z_axis"])
    half = [0.0, 0.0, 0.0]
    for i in range(3):
        for k in range(3):
            half[k] += abs(axes[i][k]) * size[i] * 0.5
    lo = [pos[k] - half[k] for k in range(3)]
    hi = [pos[k] + half[k] for k in range(3)]
    return lo, hi


def clearance(a, c):
    """Positive if separated. The largest per-axis separation; negative if
    they overlap (how far the shallowest axis penetrates)."""
    seps = [max(a[0][k] - c[1][k], c[0][k] - a[1][k]) for k in range(3)]
    return max(seps)


boxes = [aabb(p) for p in b.parts]
problems = []
GRID = (256.0, 128.0, 256.0)
for i, p in enumerate(b.parts):
    lo, hi = boxes[i]
    if p["type"] == "camera":
        continue
    for k in range(3):
        if lo[k] < -0.02 or hi[k] > GRID[k] + 0.02:
            problems.append("outside grid: %d %s %s" % (i, p["type"], ROLES[i]))
            break
    links = p.get("links", {})
    for port, link in links.items():
        src = link["part"]
        if src < 0 or src >= len(b.parts):
            problems.append("bad link from %d to %s" % (i, src))

for i in range(len(b.parts)):
    if b.parts[i]["type"] == "camera":
        continue
    for j in range(i + 1, len(b.parts)):
        if b.parts[j]["type"] == "camera":
            continue
        if clearance(boxes[i], boxes[j]) < -0.001 and b.parts[i]["material"] != b.parts[j]["material"]:
            problems.append("material overlap %d %s/%s %s and %d %s/%s %s" % (
                i, b.parts[i]["type"], b.parts[i]["material"], [round(v, 1) for v in boxes[i][0] + boxes[i][1]],
                j, b.parts[j]["type"], b.parts[j]["material"], [round(v, 1) for v in boxes[j][0] + boxes[j][1]]))

def closest(role_a, role_b):
    best = 1e9
    pair = None
    for i, ra in enumerate(ROLES):
        if ra != role_a:
            continue
        for j, rb in enumerate(ROLES):
            if rb != role_b:
                continue
            g = clearance(boxes[i], boxes[j])
            if g < best:
                best = g
                pair = (i, j)
    return best, pair

for wing_role, body_role, need in (("wing", "body", 0.08), ("stab", "body", 0.08),
                                   ("rudder", "body", 0.08), ("nozzle", "body", 0.05)):
    g, pair = closest(wing_role, body_role)
    if g < need:
        problems.append("TOO CLOSE %s vs %s: %.3f cells at %s" % (wing_role, body_role, g, pair))

for mover, anchor, limit in (("wing", "pivot", 0.02), ("stab", "stab_servo", 0.02),
                             ("nozzle", "noz_servo", 0.02), ("pivot", "body", 0.02),
                             ("stab_servo", "body", 0.02), ("noz_servo", "body", 0.02),
                             ("rudder", "rudder_servo", 0.02)):
    g, pair = closest(mover, anchor)
    if g > limit:
        problems.append("NOT TOUCHING %s vs %s: gap %.3f at %s" % (mover, anchor, g, pair))

# Body should be one piece. Logic, weapons and gear are separate roles.
parent = list(range(len(b.parts)))


def find(i):
    while parent[i] != i:
        parent[i] = parent[parent[i]]
        i = parent[i]
    return i


def union(i, j):
    pi, pj = find(i), find(j)
    if pi != pj:
        parent[pi] = pj


BODY_ROLES = {"body", "sensor", "panel", "seat", "ladder"}
for i in range(len(b.parts)):
    if ROLES[i] not in BODY_ROLES:
        continue
    for j in range(i + 1, len(b.parts)):
        if ROLES[j] in BODY_ROLES and clearance(boxes[i], boxes[j]) <= 0.015:
            union(i, j)
comps = {}
for i, role in enumerate(ROLES):
    if role in BODY_ROLES:
        comps.setdefault(find(i), 0)
        comps[find(i)] += 1
if len(comps) != 1:
    problems.append("body has %d pieces, sizes %s" % (len(comps), sorted(comps.values(), reverse=True)[:8]))
    big = max(comps, key=comps.get)
    for i, role in enumerate(ROLES):
        if role in BODY_ROLES and find(i) != big:
            problems.append("  loose %d %s %s" % (i, b.parts[i]["type"], [round(v, 1) for v in b.parts[i]["pos"]]))


def piece_count(role):
    """How many separate welded groups a moving role breaks into."""
    ids = [i for i, r in enumerate(ROLES) if r == role]
    parent = {i: i for i in ids}

    def find2(i):
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i

    for a in range(len(ids)):
        for c in range(a + 1, len(ids)):
            i, j = ids[a], ids[c]
            if clearance(boxes[i], boxes[j]) <= 0.015:
                pi, pj = find2(i), find2(j)
                if pi != pj:
                    parent[pi] = pj
    groups = {}
    for i in ids:
        groups.setdefault(find2(i), 0)
        groups[find2(i)] += 1
    return sorted(groups.values(), reverse=True)


for role, expect in (("wing", 2), ("stab", 2), ("nozzle", 4), ("rudder", 1)):
    got = piece_count(role)
    if len(got) != expect:
        problems.append("%s is %d pieces %s, expected %d" % (role, len(got), got[:8], expect))

print("parts %d  logic %d  mass %.1f t  cg z %.1f (main gear %.1f, nose gear %.1f)" % (
    len(b.parts), _logic_slot[0], MASS / 1000.0, CG[2], MAIN_Z, NOSE_Z))
print("wing+body lift area %.0f m2   dry %.0f kN x4   AB %.0f kN x4   missile %.0f kN" % (
    WING_AREA, DRY / 1000.0, BURN / 1000.0, M_THRUST / 1000.0))
print("T/W dry %.2f   with AB %.2f" % (4 * DRY / WEIGHT, 4 * (DRY + BURN) / WEIGHT))
if problems:
    print("PROBLEMS %d" % len(problems))
    for line in problems[:40]:
        print(" -", line)
    sys.exit(1)
print("checks ok")
