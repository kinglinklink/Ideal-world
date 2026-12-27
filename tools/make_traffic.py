"""Writes the highway traffic's cars as real builds: a sedan, a hatchback, an
SUV, a pickup and a box truck, each a car you could have built on the pad.

    python3 tools/make_traffic.py            (writes traffic/*.json)
    python3 tools/make_traffic.py --jointed  (the same cars as built, joints and all)

Since Build 82 each wheel unit (wheel, hub motor, spring, steering servo and
the steel between them) is then swapped for a wheel block by the game's own
converter (tools/convert_blocks.gd), which needs Godot: the GODOT
environment variable, or godot on the PATH.

Near you, traffic.gd spawns these as working vehicles (traffic_driver.gd
drives them); far off it draws the same parts as one mesh sliding along its
lane. Each one has:

- a body of cobalt-titanium alloy (light and all but unbreakable), so a car
  weighs about what a real one does and holds together;
- what breaks off it in a crash or a hard knock: glass side windows
  (shatter first), plastic bumpers, mirrors and lamps, an aluminium hood
  and trunk lid;
- a coil spring over each wheel, the front springs hung from steering
  servos in the fenders, a hub motor (with a brake) in each wheel: the
  Dodge Viper's running gear, scaled. Knocked hard enough, the steel
  uprights and springs fail and the wheels come off;
- control gates (number gates set as constants) that the driver writes:
  each motor's drive, the brakes front and rear, the steering angle. No
  other logic: the driver does the thinking.

The paint is PAINT on every painted part; traffic.gd repaints those with
the car's own colour as it spawns it.

Car coordinates in metres: a back from the front bumper, w out to the left
(+) or right (-), h up from the ground. In the build the nose points along
+X and the left is -Z, as the Dodge Viper.
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(__file__))
from build_kit import Build, IDENT, cross  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
OUT_DIR = os.path.join(HERE, "..", "traffic")

PAINT = "#a01818"      # repainted per car
TRIM = "#1d1e22"
GLASS_TINT = "#2b3540"
INSIDE = "#15181c"
TYRE = "#141414"
STEEL = "#8a8f97"
LAMP = "#f4f1e6"
TAIL = "#b3121b"
AMBER = "#e8a317"
CHROME = "#c9ccd1"
BODY = "cobalt_titanium"

M = 4.0                  # cells per metre
SIDES = (1, -1)          # +1 the left side (-Z), -1 the right (+Z)
FWD, AFT = [1, 0, 0], [-1, 0, 0]
LEFT, RIGHT = [0, 0, -1], [0, 0, 1]
UP, DOWN = [0, 1, 0], [0, -1, 0]
CELL = 0.25


def snap(v):
    return round(v * 200.0) / 200.0


def side(s):
    return LEFT if s > 0 else RIGHT


def axes_from(x, y):
    return (list(x), list(y), cross(x, y))


class Car:
    """One car: its build, and the names of the parts its driver needs."""

    XN = 40.0            # the nose's grid x, in cells
    ZC = 40.0            # the centreline's grid z

    def __init__(self, name, spec):
        self.name = name
        self.spec = spec
        self.b = Build("traffic " + name, pad_width=512)
        self.names = {}
        self._slot = 0

    # --- placing ---------------------------------------------------------------
    def box(self, a0, a1, w0, w1, h0, h1):
        xs = sorted((self.XN - a0 * M, self.XN - a1 * M))
        zs = sorted((self.ZC - w0 * M, self.ZC - w1 * M))
        return (snap(xs[0]), snap(xs[1]), snap(h0 * M), snap(h1 * M), snap(zs[0]), snap(zs[1]))

    def sbox(self, s, w0, w1, a0, a1, h0, h1):
        return self.box(a0, a1, s * w0, s * w1, h0, h1)

    def part(self, ptype, bx, axes, color, material=BODY, **kw):
        return self.b.add(ptype, bx, axes, color, material=material, **kw)

    def blk(self, bx, color, material=BODY, **kw):
        return self.part("block", bx, IDENT, color, material=material, **kw)

    def wedge(self, bx, full_a, full_b, color, material=BODY, **kw):
        return self.b.wedge(bx, full_a, full_b, color, material=material, **kw)

    def gate(self, name, value=0.0):
        """A number gate set as a constant: the driver writes its result."""
        n = self._slot
        self._slot += 1
        x, z = 4 + (n % 8) * 1.5, 4 + (n // 8) * 1.5
        index = self.b.add("number_gate", (x, x + 1, 0, 0.5, z, z + 1), IDENT, "#2a2c33", material="plastic",
                           settings={"operation": "Constant", "value": value})
        self.names[name] = index
        return index

    # --- the running gear --------------------------------------------------------
    def running_gear(self):
        sp = self.spec
        af, ar = sp["af"], sp["ar"]
        d, tw, out = sp["tyre_d"], sp["tyre_w"], sp["track_out"]
        mid = out - tw / 2                       # the tyre's middle, out from the centreline
        top = d                                  # the tyre's top
        lift = sp.get("lift", 0.0)               # a taller car's stack starts higher
        arm0 = top + 0.02
        rpm = round(sp["top_speed"] / (d / 2.0) * 60.0 / 6.2832)
        self.drive = {}
        for s in SIDES:
            for axle, a in (("F", af), ("R", ar)):
                key = ("L" if s > 0 else "R")
                self.names["wheel_" + axle + key] = self.part(
                    "wheel", self.sbox(s, out - tw, out, a - d / 2, a + d / 2, 0.0, d), axes_from(side(s), UP),
                    TYRE, material="rubber", settings={"free_spinning": False})
                # The motor's max torque is what it brakes with; the driver drives
                # with a share of it (torque_front/rear: the car's engine).
                torque = sp["brake_front"] if axle == "F" else sp["brake_rear"]
                motor = self.part(
                    "motor", self.sbox(s, out - tw - 0.13, out - tw, a - 0.1, a + 0.1, d / 2 - 0.1, d / 2 + 0.1),
                    axes_from(UP, side(s)), STEEL, material="steel",
                    settings={"max_torque": torque, "max_speed": rpm, "acceleration": 100000.0,
                              "when_idle": "Spin freely", "speed_input": "Torque (a throttle)"})
                self.names["motor_" + axle + key] = motor
                inner = out - tw - 0.13              # the motor's inner face
                # The upright beside the motor and the arm over the tyre: steel.
                self.blk(self.sbox(s, inner - 0.07, inner, a - 0.09, a + 0.09, d / 2 - 0.12, arm0 + 0.04 + lift),
                         STEEL, material="steel")
                self.blk(self.sbox(s, inner - 0.07, mid + 0.06, a - 0.09, a + 0.09, arm0 + lift, arm0 + 0.04 + lift),
                         STEEL, material="steel")
                h = arm0 + 0.04 + lift               # the arm's top
                spec = sp["spring_front"] if axle == "F" else sp["spring_rear"]
                if axle == "F":
                    # spring, heavy plate, steering servo, mount (under the fender top)
                    self.names["spring_F" + key] = self.spring(s, mid, a, h, h + 0.04, spec)
                    self.blk(self.sbox(s, mid - 0.10, mid + 0.10, a - 0.10, a + 0.10, h + 0.04, h + 0.08), STEEL,
                             material="tungsten")
                    self.names["servo_" + key] = self.part(
                        "servo", self.sbox(s, mid - 0.07, mid + 0.07, a - 0.07, a + 0.07, h + 0.08, h + 0.17),
                        axes_from(FWD, DOWN), STEEL, material="steel",
                        settings={"default_angle": 0.0, "positive_angle": 35.0, "negative_angle": -35.0,
                                  "speed": 200.0, "easing": 2000.0, "max_torque": 30000.0,
                                  "when_idle": "Return to default angle"})
                    assert sp["fender_f"] > h + 0.17 + 0.01, (self.name, h + 0.17)
                    self.blk(self.sbox(s, mid - 0.10, mid + 0.10, a - 0.10, a + 0.10, h + 0.17, sp["fender_f"]), TRIM)
                else:
                    assert sp["fender_r"] > h + 0.05, (self.name, h)
                    self.names["spring_R" + key] = self.spring(s, mid, a, h, sp["fender_r"], spec)

    def spring(self, s, mid, a, h0, h1, spec):
        built = h1 - h0
        rest = built + spec["load"] / spec["k"]
        return self.part("spring", self.sbox(s, mid - 0.06, mid + 0.06, a - 0.06, a + 0.06, h0, h1),
                         axes_from(FWD, UP), STEEL, material="steel",
                         settings={"rest_length": round(rest / CELL, 3), "stiffness": spec["k"],
                                   "damping": spec["c"]})

    # --- the body ------------------------------------------------------------------
    def body(self):
        sp = self.spec
        L, W = sp["length"], sp["half_width"]
        af, ar = sp["af"], sp["ar"]
        arch = sp["tyre_d"] / 2 + 0.12              # the arches, either side of each axle
        fa0, fa1, ra0, ra1 = af - arch, af + arch, ar - arch, ar + arch
        bay = sp["bay"]                              # the half width clear of the uprights
        floor = sp["floor"]                          # the underside
        belt = sp["belt"]                            # the beltline: hood and trunk height
        ff, fr = sp["fender_f"], sp["fender_r"]      # the fenders' undersides over the wheels
        bump = 0.14
        # The middle, between the arches: the doors, sills and floor.
        self.blk(self.box(fa1, ra0, -W, W, floor, belt - 0.04), PAINT)
        # Between the wheels, front and rear: a narrow core clear of the uprights.
        for a0, a1 in ((fa0, fa1), (ra0, ra1)):
            self.blk(self.box(a0, a1, -bay, bay, floor, belt - 0.04), PAINT)
        # Over each arch: the fender, from the stack's mount up to the beltline.
        assert belt - 0.04 > ff + 0.015, self.name
        for s in SIDES:
            self.blk(self.sbox(s, bay, W, fa0, fa1, ff, belt - 0.04), PAINT)
            self.blk(self.sbox(s, bay, W, ra0, ra1, fr, belt - 0.04), PAINT)
            # the lip on the outside of each arch, down over the tyre's top
            self.blk(self.sbox(s, W - 0.03, W, fa0, fa1, sp["tyre_d"] + 0.12, ff), PAINT)
            self.blk(self.sbox(s, W - 0.03, W, ra0, ra1, sp["tyre_d"] + 0.12, fr), PAINT)
        # The nose ahead of the front arches and the tail behind the rear ones.
        nose_top = belt - sp["hood_drop"]
        self.blk(self.box(bump, fa0, -W, W, floor + 0.04, nose_top), PAINT)
        self.blk(self.box(ra1, L - bump, -W, W, floor + 0.04, belt - 0.04), PAINT)
        # The hood: aluminium, over the front, sloping down to the nose.
        hood_back = sp["screen"][0]
        if nose_top < belt - 0.05:
            self.wedge(self.box(bump, fa0, -W + 0.02, W - 0.02, nose_top, belt - 0.04), DOWN, AFT, PAINT)
        if hood_back > fa0 + 0.05:
            self.blk(self.box(fa0, hood_back, -W + 0.02, W - 0.02, belt - 0.04, belt), PAINT, material="aluminum")

        # The bumpers and the grille, plastic, and the lamps.
        self.blk(self.box(0.0, bump, -W + 0.04, W - 0.04, floor + 0.06, floor + 0.36), TRIM, material="plastic")
        self.blk(self.box(L - bump, L, -W + 0.04, W - 0.04, floor + 0.06, floor + 0.36), TRIM, material="plastic")
        self.blk(self.box(bump - 0.03, bump, -0.40, 0.40, floor + 0.38, nose_top - 0.06), TRIM, material="plastic")
        for s in SIDES:
            self.blk(self.sbox(s, 0.46, W - 0.06, bump - 0.03, bump, nose_top - 0.16, nose_top - 0.05), LAMP,
                     material="glass")
            self.blk(self.sbox(s, W - 0.30, W - 0.04, L - bump, L - bump + 0.03, belt - 0.22, belt - 0.08), TAIL,
                     material="glass")
            # mirrors, on the doors' tops ahead of the side windows
            sx = sp["screen"][1]
            self.blk(self.sbox(s, W, W + 0.12, sx - 0.10, sx, belt - 0.12, belt - 0.02), TRIM, material="plastic")
        self.cabin()
        self.style()

    def cabin(self):
        """The glasshouse: windscreen, roof, side windows, back."""
        sp = self.spec
        W, belt = sp["half_width"], sp["belt"]
        roof = sp["roof"]
        s0, s1 = sp["screen"]                   # the windscreen's foot and top, back from the nose
        r1 = sp["roof_back"]                     # the roof's back edge
        b1 = sp["back"]                          # the back window's foot (= r1 for a box)
        cw = W - sp["tumble"]                    # the cabin's half width (narrower than the body)
        # the windscreen: dark glass look (part of the body: it doesn't shatter)
        # the deck under the glasshouse, from the hood back
        self.blk(self.box(s0, b1, -cw, cw, belt - 0.04, belt), PAINT)
        self.wedge(self.box(s0, s1, -cw, cw, belt, roof - 0.05), DOWN, AFT, GLASS_TINT)  # its slope looks forward-up
        # the cabin's inside, dark, with glass panes over its sides
        self.blk(self.box(s1, r1, -cw + 0.02, cw - 0.02, belt, roof - 0.05), INSIDE)
        self.blk(self.box(s1, r1, -cw, cw, roof - 0.05, roof), PAINT)                    # the roof
        for s in SIDES:
            self.blk(self.sbox(s, cw - 0.02, cw, s1 + 0.04, r1 - 0.04, belt + 0.03, roof - 0.08), GLASS_TINT,
                     material="glass")
            # pillars at the corners of the glass
            self.blk(self.sbox(s, cw - 0.02, cw, s1, s1 + 0.04, belt, roof - 0.05), PAINT)
            self.blk(self.sbox(s, cw - 0.02, cw, r1 - 0.04, r1, belt, roof - 0.05), PAINT)
            self.blk(self.sbox(s, cw - 0.02, cw, s1 + 0.04, r1 - 0.04, roof - 0.08, roof - 0.05), PAINT)
            self.blk(self.sbox(s, cw - 0.02, cw, s1 + 0.04, r1 - 0.04, belt, belt + 0.03), PAINT)
            # the shoulder beside the glasshouse, from the beltline out to the body's side
            self.blk(self.sbox(s, cw, W, s0, b1, belt - 0.04, belt), PAINT)
        if b1 > r1 + 0.01:
            # a sloping back window down to the trunk
            self.wedge(self.box(r1, b1, -cw, cw, belt, roof - 0.05), DOWN, FWD, GLASS_TINT)

    def style(self):
        sp = self.spec
        L, W, belt = sp["length"], sp["half_width"], sp["belt"]
        kind = sp["kind"]
        cw = W - sp["tumble"]
        if kind in ("sedan",):
            # the trunk lid, aluminium
            self.blk(self.box(sp["back"], L - 0.16, -W + 0.02, W - 0.02, belt - 0.04, belt), PAINT,
                     material="aluminum")
        elif kind in ("hatch", "suv"):
            # the tailgate's top over the short deck behind the glass
            if L - 0.16 > sp["back"] + 0.02:
                self.blk(self.box(sp["back"], L - 0.16, -W + 0.02, W - 0.02, belt - 0.04, belt), PAINT,
                         material="aluminum")
        elif kind == "pickup":
            # the bed: a floor and three walls behind the cab
            bed0 = sp["back"]
            self.blk(self.box(bed0, L - 0.16, -W + 0.02, W - 0.02, belt - 0.04, belt), TRIM)        # its floor
            for s in SIDES:
                self.blk(self.sbox(s, W - 0.06, W, bed0, L - 0.16, belt, belt + 0.42), PAINT)
            self.blk(self.box(L - 0.22, L - 0.16, -W + 0.06, W - 0.06, belt, belt + 0.42), PAINT,
                     material="aluminum")
        elif kind == "box":
            # the box: a tall load space behind the cab, on the frame
            box0 = sp["back"] + 0.08
            top = sp["box_top"]
            # its floor on the frame (so the box is welded to the rest), then the
            # box: hollow, five walls (an empty box truck, not a solid one)
            box = "#e9e9e4"
            t = 0.05
            self.blk(self.box(box0, L - 0.16, -W + 0.02, W - 0.02, belt - 0.04, belt), TRIM)
            self.blk(self.box(box0, L - 0.16, -W - 0.06, W + 0.06, belt, belt + t), box)            # floor
            self.blk(self.box(box0, L - 0.16, -W - 0.06, W + 0.06, top - t, top), box)              # roof
            self.blk(self.box(box0, box0 + t, -W - 0.06, W + 0.06, belt + t, top - t), box)         # front
            for s in SIDES:
                self.blk(self.sbox(s, W + 0.06 - t, W + 0.06, box0 + t, L - 0.16, belt + t, top - t), box)
            # a post at the back either side of the door
            for s in SIDES:
                self.blk(self.sbox(s, W, W + 0.06 - t, L - 0.22, L - 0.16, belt + t, top - t), box)
            self.blk(self.box(L - 0.16, L - 0.14, -W - 0.06, W + 0.06, belt + t, top - t), "#b9bbb6", material="aluminum")
            for s in SIDES:
                self.blk(self.sbox(s, W + 0.06, W + 0.08, box0 + 0.5, L - 0.6, belt + 0.7, top - 0.5), PAINT)

    # --- the controls ------------------------------------------------------------------
    def controls(self):
        for name in ("drive_FL", "drive_FR", "drive_RL", "drive_RR", "brake_F", "brake_R", "steer"):
            self.gate(name)
        sp = self.spec
        b = self.b
        n = self.names
        for key in ("FL", "FR", "RL", "RR"):
            b.link(n["motor_" + key], "speed", n["drive_" + key], "result")
            b.link(n["motor_" + key], "brake", n["brake_" + key[0]], "result")
        for key in ("L", "R"):
            b.link(n["servo_" + key], "angle", n["steer"], "result")

    def make(self):
        self.running_gear()
        self.body()
        self.controls()
        sp = self.spec
        # The point the car is placed by: between the axles, on the ground, in
        # the build's own metres.
        ref = [(self.XN - (sp["af"] + sp["ar"]) / 2 * M) * CELL, 0.0, self.ZC * CELL]
        return {"file": self.name + ".json", "ref": ref, "length": sp["length"], "width": sp["half_width"] * 2,
                "wheelbase": sp["ar"] - sp["af"], "nose": (sp["af"] + sp["ar"]) / 2,
                "tyre_d": sp["tyre_d"], "top_speed": sp["top_speed"], "power": sp["power"],
                "torque_front": sp["torque_front"], "torque_rear": sp["torque_rear"],
                "brake_front": sp["brake_front"], "brake_rear": sp["brake_rear"],
                "lorry": sp["kind"] == "box", "lock": 35.0, "height": sp.get("box_top", sp["roof"]),
                "names": self.names}


def spring_spec(k, c, load):
    return {"k": k, "c": c, "load": load}


BASE = {
    "lift": 0.0, "tumble": 0.10, "hood_drop": 0.16, "bay": 0.38, "floor": 0.20,
}

MODELS = {
    "sedan": dict(BASE, kind="sedan", length=4.70, half_width=0.90, af=0.95, ar=3.75, tyre_d=0.64, tyre_w=0.22,
                  track_out=0.86, belt=0.96, fender_f=0.90, fender_r=0.80, roof=1.44, screen=(1.80, 2.40),
                  roof_back=3.30, back=3.85, top_speed=60.0, power=150000.0, brake_front=1900.0, brake_rear=1260.0, torque_front=450.0,
                  torque_rear=650.0, spring_front=spring_spec(45000.0, 2400.0, 4700.0),
                  spring_rear=spring_spec(45000.0, 2600.0, 4800.0)),
    "hatch": dict(BASE, kind="hatch", length=4.20, half_width=0.88, af=0.90, ar=3.45, tyre_d=0.62, tyre_w=0.20,
                  track_out=0.84, belt=0.96, fender_f=0.88, fender_r=0.78, roof=1.48, screen=(1.65, 2.25),
                  roof_back=3.70, back=3.95, top_speed=55.0, power=110000.0, brake_front=1680.0, brake_rear=1120.0, torque_front=400.0,
                  torque_rear=500.0, spring_front=spring_spec(40000.0, 2200.0, 4450.0),
                  spring_rear=spring_spec(40000.0, 2300.0, 4200.0)),
    "suv": dict(BASE, kind="suv", length=4.85, half_width=0.95, af=1.00, ar=3.85, tyre_d=0.76, tyre_w=0.25,
                track_out=0.92, belt=1.18, fender_f=1.08, fender_r=0.96, roof=1.80, screen=(1.85, 2.45),
                roof_back=4.45, back=4.60, top_speed=55.0, power=190000.0, brake_front=2900.0, brake_rear=1950.0, torque_front=700.0,
                torque_rear=900.0, spring_front=spring_spec(55000.0, 2500.0, 5700.0),
                spring_rear=spring_spec(55000.0, 2800.0, 6650.0), lift=0.06, floor=0.30, bay=0.42),
    "pickup": dict(BASE, kind="pickup", length=5.60, half_width=0.98, af=1.05, ar=4.40, tyre_d=0.78, tyre_w=0.26,
                   track_out=0.95, belt=1.20, fender_f=1.10, fender_r=0.98, roof=1.90, screen=(1.95, 2.55),
                   roof_back=3.40, back=3.48, top_speed=52.0, power=220000.0, brake_front=3200.0, brake_rear=2150.0, torque_front=750.0,
                   torque_rear=1000.0, spring_front=spring_spec(60000.0, 2500.0, 6450.0),
                   spring_rear=spring_spec(60000.0, 2800.0, 6850.0), lift=0.06, floor=0.32, bay=0.44),
    "box": dict(BASE, kind="box", length=7.40, half_width=1.12, af=1.20, ar=5.40, tyre_d=0.92, tyre_w=0.30,
                track_out=1.10, belt=1.40, fender_f=1.28, fender_r=1.16, roof=2.60, screen=(0.60, 1.05),
                roof_back=1.95, back=1.95, box_top=3.30, top_speed=34.0, power=260000.0, brake_front=4800.0, brake_rear=3200.0, torque_front=900.0,
                torque_rear=1500.0, spring_front=spring_spec(110000.0, 3500.0, 10100.0),
                spring_rear=spring_spec(110000.0, 4500.0, 13500.0), lift=0.10, floor=0.40, bay=0.52,
                hood_drop=0.10, tumble=0.04),
}


def convert(index):
    """Swaps each car's wheel units for wheel blocks with tools/convert_blocks.gd,
    and renumbers the parts the driver names to match."""
    godot = os.environ.get("GODOT") or shutil.which("godot")
    if not godot:
        sys.exit("make_traffic: no Godot to convert the wheels with (set GODOT, or run with --jointed)")
    project = os.path.join(HERE, "..")
    args = [godot, "--headless", "--path", project, "-s", "tools/convert_blocks.gd", "--"]
    temp = tempfile.mkdtemp()
    for name, meta in index.items():
        names = os.path.join(temp, name + ".names.json")
        with open(names, "w") as f:
            json.dump(meta["names"], f)
        args += [os.path.abspath(os.path.join(OUT_DIR, meta["file"])), "--names", names]
    run = subprocess.run(args, capture_output=True, text=True)
    lines = [line for line in run.stdout.splitlines() if line.startswith("CONVERT")]
    print("\n".join(lines))
    if run.returncode != 0 or not any("done, 0 failed" in line for line in lines):
        sys.exit("make_traffic: the converter failed\n" + run.stdout[-2000:] + run.stderr[-2000:])
    for name, meta in index.items():
        with open(os.path.join(temp, name + ".names.json")) as f:
            meta["names"] = json.load(f)
    shutil.rmtree(temp)


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    index = {}
    for name, spec in MODELS.items():
        car = Car(name, spec)
        meta = car.make()
        car.b.write(os.path.join(OUT_DIR, meta["file"]))
        index[name] = meta
        print("%-7s %3d parts" % (name, len(car.b.parts)))
    if "--jointed" not in sys.argv:
        convert(index)
    with open(os.path.join(OUT_DIR, "models.json"), "w") as f:
        json.dump(index, f, indent=1)


if __name__ == "__main__":
    main()
