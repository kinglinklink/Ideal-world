#!/usr/bin/env python3
"""Builds every native plant of the Flathead from tools/plants/catalog.json
(overhaul package 4b, Build 64): low-poly meshes and one painted atlas.

    python3 tools/make_plants.py            # writes the atlas, plants/species.json and plants/geometry.json
    godot --headless --path . -s tools/save_plants.gd   # turns geometry.json into plants/meshes/*.res

make_plants.py runs the second step itself when it finds `godot` on the
PATH. Everything is drawn here from scratch (no photo or field-guide
drawing), so it can be redone and every species looks like it belongs with
the rest.

Each species gets three variants (young, full-grown and a second shape) in
one mesh, told apart by UV2.y; the plant shader keeps the one an instance
asks for and collapses the others. A second, far mesh is a pair of crossed
cards (plus a flat one for mats) painted with the plant's outline.

Vertex colours carry what each part is, the way tree_crown.gdshader does:
RGB is the part's own colour, A its kind (stem, leaf, flower, fruit, seed
head, far card), so one shader (shaders/plant.gdshader) handles the seasons
for every species. UV2.x is the species' index in the catalog.

The atlas (textures/plants/atlas.png, 8 x 8 cells) holds shapes only: red
is shading inside the shape, green marks flowers (1) and their centres
(0.4) and, on the far cards, where flowers or berries sit, alpha cuts the
shape out.
"""

import json
import math
import os
import random
import shutil
import subprocess
import sys

from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CATALOG = os.path.join(ROOT, "tools", "plants", "catalog.json")
ATLAS = os.path.join(ROOT, "textures", "plants", "atlas.png")
SPECIES_OUT = os.path.join(ROOT, "plants", "species.json")
GEOMETRY_OUT = os.path.join(ROOT, "plants", "geometry.json")

GRID = 8                  # cells across the atlas
CELL = 128                # pixels a cell, in the saved atlas
SUPER = 4                 # drawn this many times larger, then shrunk (smooth edges)

# Part kinds, in the vertex colour's alpha.
STEM, LEAF, FLOWER, FRUIT, SEED, CARD = 0.1, 0.3, 0.5, 0.7, 0.85, 1.0

CELLS = [
    "blade", "blade_wide", "leaf_oval", "leaf_round", "leaf_lance", "leaf_maple", "leaf_arrow", "leaf_feather",
    "leaf_palm", "leaf_holly", "leaf_small", "needle_sprig", "fern_frond", "cluster_oval", "cluster_maple", "cluster_lance",
    "cluster_round", "cluster_small", "flower_daisy", "flower_flat5", "flower_cup", "flower_bell", "flower_spike", "flower_umbel",
    "flower_drooping", "flower_lily", "flower_iris", "flower_brush", "plume", "seed_panicle", "seed_spike", "seed_awn",
    "cattail_head", "berries", "rush_balls", "beargrass_club", "stem", "ground_star", "cluster_holly", "cluster_needle",
    "far_tussock", "far_forb", "far_shrub", "far_fern", "far_reed", "far_mat", "far_spike", "far_beargrass",
]


# --- The atlas ------------------------------------------------------------------

def _cell_box(index):
    size = CELL * SUPER
    return (index % GRID) * size, (index // GRID) * size, size


class Painter:
    """Draws one cell: alpha (the shape), red (shading) and green (flower mask)."""

    def __init__(self, layers, index, seed):
        self.layers = layers
        self.x0, self.y0, self.size = _cell_box(index)
        self.rng = random.Random(seed)

    def _p(self, points):
        s = self.size
        return [(self.x0 + x * s, self.y0 + (1.0 - y) * s) for x, y in points]

    def poly(self, points, shade=1.0, mask=0.0):
        pts = self._p(points)
        self.layers["a"].polygon(pts, fill=255)
        self.layers["r"].polygon(pts, fill=int(255 * max(0.0, min(1.0, shade))))
        self.layers["g"].polygon(pts, fill=int(255 * mask))

    def ellipse(self, cx, cy, rx, ry, shade=1.0, mask=0.0):
        s = self.size
        box = [self.x0 + (cx - rx) * s, self.y0 + (1.0 - cy - ry) * s, self.x0 + (cx + rx) * s, self.y0 + (1.0 - cy + ry) * s]
        self.layers["a"].ellipse(box, fill=255)
        self.layers["r"].ellipse(box, fill=int(255 * max(0.0, min(1.0, shade))))
        self.layers["g"].ellipse(box, fill=int(255 * mask))

    def line(self, points, width, shade=1.0, mask=0.0):
        pts = self._p(points)
        w = max(1, int(width * self.size))
        self.layers["a"].line(pts, fill=255, width=w)
        self.layers["r"].line(pts, fill=int(255 * shade), width=w)
        self.layers["g"].line(pts, fill=int(255 * mask), width=w)

    # Shapes ---------------------------------------------------------------------

    def leaf(self, cx, cy, length, width, angle, shade=1.0, lobes=0, tip=1.0, mask=0.0):
        """A leaf from its stalk at (cx, cy), `angle` radians from straight up."""
        points = []
        steps = 18
        for i in range(steps + 1):
            t = i / steps
            w = width * math.sin(math.pi * t) ** (0.8 if tip >= 1.0 else 0.6) * (1.0 - 0.3 * t * (1.0 - tip))
            if lobes:
                w *= 0.75 + 0.25 * abs(math.cos(t * math.pi * lobes))
            points.append((t * length, w * 0.5))
        side = points + [(x, -y) for x, y in reversed(points)]
        ca, sa = math.cos(angle), math.sin(angle)
        rotated = [(cx + y * ca + x * sa, cy + x * ca - y * sa) for x, y in side]
        self.poly(rotated, shade, mask)
        # The midrib, a little darker.
        self.line([(cx, cy), (cx + length * sa * 0.9, cy + length * ca * 0.9)], 0.006, shade * 0.75, mask)

    def petals(self, cx, cy, radius, count, width, shade=1.0, mask=1.0, turn=0.0):
        for i in range(count):
            a = turn + i * 2.0 * math.pi / count
            self.leaf(cx, cy, radius, width, a, shade, mask=mask)


def paint_atlas():
    size = GRID * CELL * SUPER
    images = {k: Image.new("L", (size, size), 0) for k in "arg"}
    layers = {k: ImageDraw.Draw(images[k]) for k in "arg"}
    for index, name in enumerate(CELLS):
        p = Painter(layers, index, index * 7 + 1)
        r = p.rng
        if name == "blade":
            p.poly([(0.35, 0.0), (0.65, 0.0), (0.55, 0.7), (0.5, 1.0), (0.45, 0.7)], 0.9)
            p.line([(0.5, 0.0), (0.5, 0.9)], 0.02, 0.7)
        elif name == "blade_wide":
            p.poly([(0.15, 0.0), (0.85, 0.0), (0.8, 0.75), (0.5, 1.0), (0.2, 0.75)], 0.9)
            p.line([(0.5, 0.0), (0.5, 0.95)], 0.02, 0.7)
        elif name in ("leaf_oval", "leaf_round", "leaf_lance", "leaf_arrow", "leaf_holly"):
            width = {"leaf_oval": 0.5, "leaf_round": 0.8, "leaf_lance": 0.25, "leaf_arrow": 0.6, "leaf_holly": 0.45}[name]
            lobes = 4 if name == "leaf_holly" else 0
            p.leaf(0.5, 0.02, 0.95, width, 0.0, 0.95, lobes=lobes)
            if name == "leaf_arrow":
                p.poly([(0.5, 0.25), (0.18, 0.0), (0.3, 0.22)], 0.85)
                p.poly([(0.5, 0.25), (0.82, 0.0), (0.7, 0.22)], 0.85)
        elif name == "leaf_maple":
            for a in (-1.2, -0.6, 0.0, 0.6, 1.2):
                p.leaf(0.5, 0.15, 0.5 if a else 0.8, 0.3, a, 0.95)
        elif name in ("leaf_feather", "fern_frond"):
            p.line([(0.5, 0.0), (0.5, 1.0)], 0.015, 0.7)
            pairs = 9 if name == "leaf_feather" else 13
            for i in range(pairs):
                t = 0.08 + 0.88 * i / pairs
                length = (0.35 if name == "leaf_feather" else 0.42) * (1.0 - 0.75 * t) + 0.05
                for side in (-1, 1):
                    p.leaf(0.5, t, length, 0.07 if name == "leaf_feather" else 0.09, side * (1.0 + 0.2 * t), 0.9 - 0.1 * r.random())
        elif name == "leaf_palm":
            for a in [-1.1, -0.65, -0.22, 0.22, 0.65, 1.1]:
                p.leaf(0.5, 0.25, 0.55, 0.12, a, 0.95)
            p.line([(0.5, 0.0), (0.5, 0.25)], 0.02, 0.7)
        elif name in ("leaf_small", "cluster_small"):
            count = 14 if name == "leaf_small" else 44
            for i in range(count):
                cx, cy = 0.2 + 0.6 * r.random(), 0.15 + 0.7 * r.random()
                p.leaf(cx, cy, 0.16, 0.1, r.uniform(-math.pi, math.pi), 0.75 + 0.25 * r.random())
        elif name == "needle_sprig" or name == "cluster_needle":
            for i in range(40 if name == "cluster_needle" else 18):
                cx, cy = 0.2 + 0.6 * r.random(), 0.1 + 0.8 * r.random()
                p.leaf(cx, cy, 0.1, 0.035, r.uniform(-1.4, 1.4), 0.7 + 0.3 * r.random())
            if name == "cluster_needle":
                for i in range(6):
                    p.ellipse(0.25 + 0.5 * r.random(), 0.55 + 0.35 * r.random(), 0.03, 0.04, 1.0, 1.0)
        elif name.startswith("cluster_"):
            shape = {"cluster_oval": (0.16, 0.09), "cluster_maple": (0.2, 0.2), "cluster_lance": (0.2, 0.05),
                     "cluster_round": (0.13, 0.11), "cluster_holly": (0.17, 0.08)}[name]
            count = {"cluster_oval": 22, "cluster_maple": 12, "cluster_lance": 30, "cluster_round": 22, "cluster_holly": 18}[name]
            for i in range(count):
                a = r.random() * 2.0 * math.pi
                d = 0.38 * math.sqrt(r.random())
                cx, cy = 0.5 + d * math.cos(a), 0.5 + d * math.sin(a)
                if name == "cluster_maple":
                    for b in (-1.0, 0.0, 1.0):
                        p.leaf(cx, cy, shape[0] * (0.7 if b else 1.0), shape[1] * 0.45, a + b * 0.6, 0.75 + 0.25 * r.random())
                else:
                    p.leaf(cx, cy, shape[0], shape[1], a + r.uniform(-0.5, 0.5), 0.7 + 0.3 * r.random(),
                           lobes=4 if name == "cluster_holly" else 0)
        elif name == "flower_daisy":
            p.petals(0.5, 0.5, 0.46, 14, 0.12, 0.95, 1.0)
            p.ellipse(0.5, 0.5, 0.15, 0.15, 0.8, 0.4)
        elif name == "flower_flat5":
            p.petals(0.5, 0.5, 0.45, 5, 0.38, 0.95, 1.0, turn=0.3)
            p.ellipse(0.5, 0.5, 0.08, 0.08, 0.7, 0.4)
        elif name == "ground_star":
            p.petals(0.5, 0.5, 0.45, 12, 0.14, 0.95, 1.0)
            p.ellipse(0.5, 0.5, 0.1, 0.1, 0.8, 0.4)
        elif name == "flower_cup":
            for a in (-0.5, 0.0, 0.5):
                p.leaf(0.5, 0.1, 0.8, 0.45, a, 0.9 - abs(a) * 0.2, mask=1.0)
            p.line([(0.5, 0.0), (0.5, 0.12)], 0.03, 0.6, 0.0)
        elif name == "flower_bell":
            p.poly([(0.42, 1.0), (0.58, 1.0), (0.66, 0.6), (0.82, 0.18), (0.68, 0.22), (0.5, 0.15),
                    (0.32, 0.22), (0.18, 0.18), (0.34, 0.6)], 0.9, 1.0)
        elif name == "flower_lily":
            for a in (-2.4, -2.9, 2.9, 2.4):
                p.leaf(0.5, 0.55, 0.42, 0.16, a, 0.9, mask=1.0)
            for a in (-0.9, 0.9):
                p.leaf(0.5, 0.45, 0.32, 0.14, a + math.pi, 0.85, mask=1.0)
            p.line([(0.5, 0.55), (0.5, 1.0)], 0.02, 0.6, 0.0)
        elif name == "flower_iris":
            for a in (-0.4, 0.4):
                p.leaf(0.5, 0.45, 0.5, 0.25, a, 0.95, mask=1.0)
            for a in (-2.4, 2.4):
                p.leaf(0.5, 0.45, 0.45, 0.3, a, 0.85, mask=1.0)
            p.line([(0.5, 0.0), (0.5, 0.45)], 0.03, 0.6, 0.0)
        elif name in ("flower_spike", "flower_brush"):
            p.line([(0.5, 0.0), (0.5, 1.0)], 0.03, 0.6, 0.0)
            rows = 14
            for i in range(rows):
                t = 0.05 + 0.9 * i / rows
                w = 0.36 * (1.0 - 0.7 * t)
                for side in (-1, 1):
                    if name == "flower_spike":
                        p.ellipse(0.5 + side * w * 0.6, t, w * 0.45, 0.045, 0.85 + 0.15 * r.random(), 1.0)
                    else:
                        p.leaf(0.5, t, w * 1.2, 0.09, side * 0.9, 0.9, mask=1.0)
        elif name == "flower_umbel":
            for i in range(40):
                a = r.random() * 2.0 * math.pi
                d = 0.4 * math.sqrt(r.random())
                p.ellipse(0.5 + d * math.cos(a), 0.5 + d * math.sin(a), 0.045, 0.045, 0.8 + 0.2 * r.random(), 1.0)
        elif name == "flower_drooping":
            for i in range(9):
                a = -1.2 + 2.4 * i / 8
                ex, ey = 0.5 + 0.35 * math.sin(a), 0.75 - 0.45 * math.cos(a) * 0.9
                p.line([(0.5, 0.85), (ex, ey)], 0.012, 0.6, 0.0)
                p.ellipse(ex, ey - 0.03, 0.05, 0.07, 0.9, 1.0)
            p.line([(0.5, 0.85), (0.5, 1.0)], 0.02, 0.6, 0.0)
        elif name == "plume":
            for i in range(24):
                a = r.uniform(-1.2, 1.2)
                p.line([(0.5, 0.2), (0.5 + 0.45 * math.sin(a), 0.2 + 0.75 * math.cos(a) * r.uniform(0.7, 1.0))], 0.012, 0.9, 1.0)
        elif name == "seed_panicle":
            p.line([(0.5, 0.0), (0.5, 1.0)], 0.015, 0.6)
            for i in range(14):
                t = 0.1 + 0.85 * i / 14
                side = -1 if i % 2 else 1
                end = (0.5 + side * 0.28 * (1.0 - t), t + 0.12)
                p.line([(0.5, t), end], 0.01, 0.7)
                p.ellipse(end[0], end[1], 0.025, 0.04, 0.9, 1.0)
        elif name == "seed_spike":
            p.line([(0.5, 0.0), (0.5, 1.0)], 0.015, 0.6)
            for i in range(10):
                t = 0.35 + 0.6 * i / 10
                p.ellipse(0.5 + (0.03 if i % 2 else -0.03), t, 0.035, 0.04, 0.9, 1.0)
        elif name == "seed_awn":
            for i in range(9):
                x0 = 0.4 + 0.2 * r.random()
                pts = [(x0, 0.0)]
                for k in range(1, 9):
                    t = k / 8
                    pts.append((x0 + 0.25 * math.sin(t * 3.0 + i) * t, t))
                p.line(pts, 0.008, 0.95, 1.0)
        elif name == "cattail_head":
            p.line([(0.5, 0.0), (0.5, 1.0)], 0.03, 0.6, 0.0)
            p.ellipse(0.5, 0.55, 0.11, 0.32, 0.8, 1.0)
        elif name == "berries":
            for i in range(10):
                p.ellipse(0.3 + 0.4 * r.random(), 0.3 + 0.4 * r.random(), 0.07, 0.07, 0.85 + 0.15 * r.random(), 1.0)
        elif name == "rush_balls":
            for i in range(5):
                p.line([(0.5, 0.2), (0.3 + 0.4 * r.random(), 0.55 + 0.4 * r.random())], 0.015, 0.6, 0.0)
            for i in range(6):
                p.ellipse(0.3 + 0.4 * r.random(), 0.6 + 0.3 * r.random(), 0.06, 0.06, 0.8, 1.0)
        elif name == "beargrass_club":
            p.line([(0.5, 0.0), (0.5, 0.5)], 0.03, 0.6, 0.0)
            for i in range(70):
                a = r.random() * 2.0 * math.pi
                d = math.sqrt(r.random())
                p.ellipse(0.5 + 0.22 * d * math.cos(a), 0.68 + 0.3 * d * math.sin(a), 0.03, 0.03, 0.85 + 0.15 * r.random(), 1.0)
        elif name == "stem":
            p.poly([(0.4, 0.0), (0.6, 0.0), (0.58, 1.0), (0.42, 1.0)], 0.8)
        elif name.startswith("far_"):
            _paint_far(p, name)
    # Shrink, and keep cut-outs from going grey at the edges.
    out = Image.merge("RGBA", (images["r"], images["g"], Image.new("L", (size, size), 0), images["a"]))
    out = out.resize((GRID * CELL, GRID * CELL), Image.LANCZOS)
    os.makedirs(os.path.dirname(ATLAS), exist_ok=True)
    out.save(ATLAS)
    print("atlas:", ATLAS)


def _paint_far(p, name):
    """The far cards: a plant's outline as seen from the side, green marking flowers or berries."""
    r = p.rng
    if name in ("far_tussock", "far_reed", "far_beargrass"):
        blades = 40 if name == "far_tussock" else 22
        for i in range(blades):
            a = r.uniform(-0.7, 0.7) if name != "far_reed" else r.uniform(-0.25, 0.25)
            length = r.uniform(0.6, 1.0) if name != "far_beargrass" else r.uniform(0.3, 0.5)
            x0 = 0.5 + r.uniform(-0.08, 0.08)
            pts = [(x0, 0.0)]
            for k in range(1, 6):
                t = k / 5
                pts.append((x0 + math.sin(a) * length * t * (0.7 + 0.5 * t), math.cos(a) * length * t * (1.0 - 0.2 * t * abs(a))))
            p.line(pts, 0.02 if name != "far_reed" else 0.035, 0.7 + 0.3 * r.random())
        if name == "far_tussock":
            for i in range(10):
                x = 0.5 + r.uniform(-0.3, 0.3)
                p.line([(x, 0.5), (x + r.uniform(-0.1, 0.1), 1.0)], 0.01, 0.9, 1.0)
        if name == "far_beargrass":
            p.line([(0.5, 0.3), (0.5, 0.8)], 0.02, 0.7)
            p.ellipse(0.5, 0.88, 0.07, 0.11, 0.9, 1.0)
        if name == "far_reed":
            for i in range(3):
                x = 0.5 + r.uniform(-0.15, 0.15)
                p.ellipse(x, 0.75 + r.uniform(0.0, 0.1), 0.03, 0.08, 0.8, 1.0)
    elif name in ("far_forb", "far_spike"):
        for i in range(16):
            p.leaf(0.5 + r.uniform(-0.15, 0.15), 0.02, r.uniform(0.25, 0.45), 0.12, r.uniform(-1.2, 1.2), 0.8 + 0.2 * r.random())
        heads = 6 if name == "far_forb" else 4
        for i in range(heads):
            x = 0.5 + r.uniform(-0.3, 0.3)
            top = r.uniform(0.7, 0.95)
            p.line([(0.5, 0.1), (x, top)], 0.012, 0.7)
            if name == "far_forb":
                p.ellipse(x, top, 0.07, 0.05, 0.95, 1.0)
            else:
                p.ellipse(x, top - 0.1, 0.045, 0.14, 0.9, 1.0)
    elif name == "far_shrub":
        for i in range(60):
            a = r.random() * math.pi
            d = math.sqrt(r.random())
            cx, cy = 0.5 + 0.42 * d * math.cos(a), 0.08 + 0.85 * d * math.sin(a)
            p.leaf(cx, cy, 0.12, 0.08, r.uniform(-math.pi, math.pi), 0.6 + 0.4 * r.random())
        for i in range(5):
            p.line([(0.5, 0.0), (0.5 + r.uniform(-0.3, 0.3), r.uniform(0.4, 0.8))], 0.015, 0.5)
        for i in range(14):
            a = r.random() * math.pi
            d = 0.3 + 0.6 * r.random()
            p.ellipse(0.5 + 0.4 * d * math.cos(a), 0.1 + 0.8 * d * math.sin(a), 0.03, 0.03, 0.95, 1.0)
    elif name == "far_fern":
        for i in range(9):
            a = r.uniform(-1.0, 1.0)
            x1, y1 = 0.5 + 0.45 * math.sin(a), 0.85 * math.cos(a * 0.8)
            p.leaf(0.5, 0.0, math.hypot(x1 - 0.5, y1), 0.16, a, 0.75 + 0.25 * r.random())
    elif name == "far_mat":
        for i in range(70):
            p.leaf(0.08 + 0.84 * r.random(), 0.02 + 0.3 * r.random(), 0.08, 0.05, r.uniform(-math.pi, math.pi), 0.6 + 0.4 * r.random())
        for i in range(10):
            p.ellipse(0.1 + 0.8 * r.random(), 0.1 + 0.2 * r.random(), 0.025, 0.025, 0.95, 1.0)


def cell_uv(name):
    index = CELLS.index(name)
    u0 = (index % GRID) / GRID
    v0 = (index // GRID) / GRID
    pad = 0.5 / (GRID * CELL)
    return u0 + pad, v0 + pad, u0 + 1.0 / GRID - pad, v0 + 1.0 / GRID - pad


# --- Geometry -------------------------------------------------------------------

def hexcol(text):
    text = text.lstrip("#")
    return [int(text[i:i + 2], 16) / 255.0 for i in (0, 2, 4)]


def norm(v):
    length = math.sqrt(sum(c * c for c in v)) or 1.0
    return [c / length for c in v]


def cross(a, b):
    return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]


def sub(a, b):
    return [a[i] - b[i] for i in range(3)]


def add(a, b):
    return [a[i] + b[i] for i in range(3)]


def mul(a, s):
    return [c * s for c in a]


class Mesh:
    def __init__(self):
        self.pos, self.nrm, self.uv, self.col, self.uv2 = [], [], [], [], []

    def quad(self, corners, cell, colour, kind, species, variant, uv_box=None):
        """Two triangles from four corners: bottom-left, bottom-right, top-right, top-left."""
        u0, v0, u1, v1 = cell_uv(cell)
        if uv_box:
            a, b, c, d = uv_box
            u0, u1 = u0 + (u1 - u0) * a, u0 + (u1 - u0) * c
            v0, v1 = v0 + (v1 - v0) * (1.0 - d), v0 + (v1 - v0) * (1.0 - b)
        uvs = [(u0, v1), (u1, v1), (u1, v0), (u0, v0)]
        n = norm(cross(sub(corners[1], corners[0]), sub(corners[3], corners[0])))
        for i in (0, 1, 2, 0, 2, 3):
            self.pos.extend(corners[i])
            self.nrm.extend(n)
            self.uv.extend(uvs[i])
            self.col.extend(list(colour) + [kind])
            self.uv2.extend([float(species), float(variant)])

    def card(self, base, up, right, width, height, cell, colour, kind, species, variant):
        """A flat card standing on `base`, `height` along `up` and `width` across `right`."""
        half = mul(right, width * 0.5)
        top = add(base, mul(up, height))
        self.quad([sub(base, half), add(base, half), add(top, half), sub(top, half)], cell, colour, kind, species, variant)

    def crossed(self, base, up, width, height, cell, colour, kind, species, variant, turn=0.0):
        for a in (turn, turn + math.pi * 0.5):
            right = [math.cos(a), 0.0, math.sin(a)]
            # Keep `right` square to `up`.
            right = norm(sub(right, mul(up, sum(right[i] * up[i] for i in range(3)))))
            self.card(base, up, right, width, height, cell, colour, kind, species, variant)

    def strip(self, points, widths, cell, colour, kind, species, variant, side=None):
        """A tapered ribbon through `points` (a blade, a frond, a stem)."""
        u0, v0, u1, v1 = cell_uv(cell)
        count = len(points)
        for i in range(count - 1):
            a, b = points[i], points[i + 1]
            along = norm(sub(b, a))
            s = side or norm(cross(along, [0.0, 1.0, 0.0] if abs(along[1]) < 0.95 else [1.0, 0.0, 0.0]))
            wa, wb = widths[i] * 0.5, widths[i + 1] * 0.5
            ta, tb = i / (count - 1), (i + 1) / (count - 1)
            corners = [sub(a, mul(s, wa)), add(a, mul(s, wa)), add(b, mul(s, wb)), sub(b, mul(s, wb))]
            uvs = [(u0, v1 - (v1 - v0) * ta), (u1, v1 - (v1 - v0) * ta), (u1, v1 - (v1 - v0) * tb), (u0, v1 - (v1 - v0) * tb)]
            n = norm(cross(sub(corners[1], corners[0]), sub(corners[3], corners[0])))
            for k in (0, 1, 2, 0, 2, 3):
                self.pos.extend(corners[k])
                self.nrm.extend(n)
                self.uv.extend(uvs[k])
                self.col.extend(list(colour) + [kind])
                self.uv2.extend([float(species), float(variant)])

    def data(self):
        return {"pos": [round(x, 4) for x in self.pos], "nrm": [round(x, 3) for x in self.nrm],
                "uv": [round(x, 5) for x in self.uv], "col": [round(x, 3) for x in self.col], "uv2": self.uv2}


def shade(colour, rng, amount=0.12):
    k = 1.0 + rng.uniform(-amount, amount)
    return [min(1.0, c * k) for c in colour]


def curve(base, direction, length, droop, segments=4):
    """Points along a blade leaving `base` along `direction` (unit), sagging by `droop`."""
    points = []
    for i in range(segments + 1):
        t = i / segments
        p = add(base, mul(direction, length * t))
        p[1] -= droop * length * t * t
        points.append(p)
    return points


def build_tussock(m, s, v, h, rng):
    leaf = hexcol(s["leaf"])
    blades = int(s.get("blades", 24) * 1.4 * (0.55 if v == 0 else (1.0 if v == 1 else 0.8)))
    radius = 0.03 + 0.06 * h
    upright = s.get("upright", False)
    low = s.get("low", False)
    width = 0.011 if s.get("fine") else (0.02 if not low else 0.016)
    for i in range(blades):
        a = rng.random() * 2.0 * math.pi
        d = radius * math.sqrt(rng.random())
        base = [d * math.cos(a), 0.0, d * math.sin(a)]
        lean = rng.uniform(0.05, 0.35) if upright else rng.uniform(0.2, 0.9 if v != 2 else 1.1)
        if low:
            lean += 0.4
        direction = norm([math.cos(a) * math.sin(lean), math.cos(lean), math.sin(a) * math.sin(lean)])
        length = h * rng.uniform(0.55, 1.0) * (0.85 if low else 1.0)
        points = curve(base, direction, length, 0.15 + lean * 0.35)
        m.strip(points, [width * 2.2, width * 2.0, width * 1.6, width, width * 0.2], "blade", shade(leaf, rng), LEAF, s["index"], v)
    # A dense core of blades as two crossed cards, so a clump reads as one tussock.
    m.crossed([0.0, 0.0, 0.0], [0.0, 1.0, 0.0], h * 0.7, h * 0.75, "far_tussock", shade(leaf, rng, 0.05), LEAF, s["index"], v)
    head = s.get("head", "none")
    if head != "none":
        cell = {"panicle": "seed_panicle", "spike": "seed_spike", "silver_spike": "seed_spike", "awn": "seed_awn"}[head]
        heads = {0: 2, 1: 7, 2: 5}[v]
        colour = hexcol(s["flower"])
        for i in range(heads):
            a = rng.random() * 2.0 * math.pi
            lean = rng.uniform(0.0, 0.25)
            up = norm([math.cos(a) * math.sin(lean), math.cos(lean), math.sin(a) * math.sin(lean)])
            top_h = h * rng.uniform(1.0, 1.3)
            stem_top = mul(up, top_h * 0.7)
            m.strip([[0, 0, 0], mul(up, top_h * 0.35), stem_top], [0.006, 0.005, 0.004], "stem", hexcol(s["leaf"]), STEM, s["index"], v)
            head_len = top_h * (0.3 if head != "awn" else 0.45)
            m.crossed(stem_top, up, 0.05 if head != "spike" else 0.025, head_len, cell, colour, SEED, s["index"], v, turn=a)


LEAF_CELLS = {"arrow": "leaf_arrow", "palmate": "leaf_maple", "feather": "leaf_feather", "palm": "leaf_palm",
              "lance": "leaf_lance", "lance_stem": "leaf_lance", "thin": "blade", "sword": "blade_wide",
              "broad_pair": "leaf_oval"}
HEAD_CELLS = {"daisy": "flower_daisy", "flat5": "flower_flat5", "nodding": "flower_bell", "spike": "flower_spike",
              "umbel": "flower_umbel", "ground_star": "ground_star", "cup": "flower_cup", "bell": "flower_bell",
              "iris": "flower_iris", "drooping_umbel": "flower_drooping", "brush": "flower_brush", "lily": "flower_lily"}


def build_forb(m, s, v, h, rng):
    leaf = hexcol(s["leaf"])
    flower = hexcol(s["flower"])
    kind_leaves = s.get("leaves", "lance")
    scale = {0: 0.65, 1: 1.0, 2: 0.85}[v]
    # Basal leaves.
    if kind_leaves in ("arrow", "palmate", "feather", "palm", "lance", "broad_pair"):
        count = {"arrow": 7, "palmate": 8, "feather": 9, "palm": 8, "lance": 9, "broad_pair": 2}[kind_leaves]
        count = max(2, int(count * (0.6 if v == 0 else 1.0)))
        size = {"arrow": 0.5, "palmate": 0.25, "feather": 0.3, "palm": 0.28, "lance": 0.35, "broad_pair": 0.9}[kind_leaves]
        for i in range(count):
            a = i * 2.0 * math.pi / count + rng.uniform(-0.3, 0.3)
            lean = rng.uniform(0.6, 1.2) if kind_leaves != "broad_pair" else 1.35
            up = norm([math.cos(a) * math.sin(lean), math.cos(lean), math.sin(a) * math.sin(lean)])
            right = [-math.sin(a), 0.0, math.cos(a)]
            length = min(h * size, 0.45) * scale * rng.uniform(0.8, 1.1)
            if kind_leaves == "broad_pair":
                length = max(0.12, h * 0.9) * scale
            width = length * (0.6 if kind_leaves in ("palmate", "palm", "broad_pair") else 0.5)
            m.card([0, 0.005, 0], up, right, width, length, LEAF_CELLS[kind_leaves], shade(leaf, rng), LEAF, s["index"], v)
    elif kind_leaves in ("sword", "thin"):
        count = int((8 if kind_leaves == "sword" else 6) * (0.7 if v == 0 else 1.0))
        for i in range(count):
            a = rng.random() * 2.0 * math.pi
            lean = rng.uniform(0.1, 0.5)
            direction = norm([math.cos(a) * math.sin(lean), math.cos(lean), math.sin(a) * math.sin(lean)])
            w = 0.018 if kind_leaves == "sword" else 0.006
            points = curve([0, 0, 0], direction, h * rng.uniform(0.6, 0.95) * scale, 0.2)
            m.strip(points, [w * 1.5, w * 1.4, w * 1.1, w * 0.7, w * 0.2], "blade_wide" if kind_leaves == "sword" else "blade",
                    shade(leaf, rng), LEAF, s["index"], v)
    # Flowering stems.
    heads = max(1, int(s.get("heads", 3) * (0.5 if v == 0 else (1.0 if v == 1 else 0.75))))
    head = s.get("head", "daisy")
    size = s.get("head_size", 0.04) * (0.85 if v == 0 else 1.0)
    for i in range(heads):
        a = rng.random() * 2.0 * math.pi
        if head == "ground_star":
            d = 0.03 + 0.06 * rng.random()
            centre = [d * math.cos(a), 0.01, d * math.sin(a)]
            m.card(centre, [0.0, 0.0, 1.0], [1.0, 0.0, 0.0], size * 2.0, size * 2.0, "ground_star", flower, FLOWER, s["index"], v)
            continue
        lean = rng.uniform(0.05, 0.4)
        up = norm([math.cos(a) * math.sin(lean), math.cos(lean), math.sin(a) * math.sin(lean)])
        top_h = h * scale * rng.uniform(0.75, 1.0)
        top = mul(up, top_h)
        points = [[0, 0, 0], mul(up, top_h * 0.5), top]
        if head in ("nodding", "bell", "lily", "drooping_umbel"):
            # The stem bends over at the top.
            over = add(top, [math.cos(a) * size * 1.2, -size * 0.3, math.sin(a) * size * 1.2])
            points.append(over)
            top = over
        m.strip(points, [0.008, 0.006, 0.005] + ([0.004] if len(points) > 3 else []), "stem", shade(leaf, rng, 0.05), STEM,
                s["index"], v)
        if kind_leaves == "lance_stem":
            for k in range(4):
                t = 0.2 + 0.18 * k
                b = a + k * 2.1
                at = mul(up, top_h * t)
                m.card(at, norm([math.cos(b), 0.6, math.sin(b)]), [-math.sin(b), 0.0, math.cos(b)], 0.03, min(0.12, h * 0.25),
                       "leaf_lance", shade(leaf, rng), LEAF, s["index"], v)
        cell = HEAD_CELLS[head]
        colour = flower
        if s.get("mixed_colours"):
            colour = hexcol(rng.choice(s["mixed_colours"]))
        if head in ("daisy", "flat5", "umbel"):
            # Facing up and a little toward the stem's lean.
            face_up = norm([math.cos(a) * 0.5, 1.0, math.sin(a) * 0.5])
            right = norm(cross(face_up, [math.sin(a), 0.0, -math.cos(a)]))
            fwd = norm(cross(right, face_up))
            centre = top
            corners = [add(add(centre, mul(right, -size)), mul(fwd, -size)), add(add(centre, mul(right, size)), mul(fwd, -size)),
                       add(add(centre, mul(right, size)), mul(fwd, size)), add(add(centre, mul(right, -size)), mul(fwd, size))]
            m.quad(corners, cell, colour, FLOWER, s["index"], v)
        elif head in ("nodding", "bell", "lily", "drooping_umbel"):
            m.crossed(add(top, [0.0, -size * 1.6, 0.0]), [0.0, 1.0, 0.0], size * 1.6, size * 1.8, cell, colour, FLOWER, s["index"], v, a)
        else:
            m.crossed(add(top, mul(up, -size * (0.9 if head == "spike" else 0.4))), up,
                      size * (0.36 if head in ("spike", "brush") else 1.5), size * (1.6 if head in ("spike", "brush") else 1.4),
                      cell, colour, FLOWER, s["index"], v, a)
        if s.get("plume"):
            m.crossed(add(top, [0.0, -size * 0.3, 0.0]), up, size * 2.0, size * 2.6, "plume", hexcol(s["plume"]), FRUIT, s["index"], v, a)
        if s.get("berry"):
            m.crossed(add(top, [0.0, -0.01, 0.0]), up, 0.03, 0.03, "berries", hexcol(s["berry"]), FRUIT, s["index"], v, a)


def build_fern(m, s, v, h, rng):
    leaf = hexcol(s["leaf"])
    fronds = int(s.get("fronds", 9) * (0.6 if v == 0 else (1.0 if v == 1 else 0.8)))
    for i in range(fronds):
        a = i * 2.0 * math.pi / fronds + rng.uniform(-0.3, 0.3)
        rise = rng.uniform(0.35, 0.65) if v != 2 else rng.uniform(0.6, 0.9)
        length = h * rng.uniform(0.9, 1.3)
        points = []
        for k in range(6):
            t = k / 5
            r = length * t * math.cos(rise)
            y = length * t * math.sin(rise) - length * 0.35 * t * t
            points.append([r * math.cos(a), max(0.0, y), r * math.sin(a)])
        side = [-math.sin(a), 0.0, math.cos(a)]
        w = length * 0.32
        m.strip(points, [w * 0.2, w * 0.8, w, w * 0.85, w * 0.5, w * 0.1], "fern_frond", shade(leaf, rng), LEAF, s["index"], v,
                side=side)


def build_mat(m, s, v, h, rng):
    leaf = hexcol(s["leaf"])
    spread = s.get("spread", 0.6) * (0.6 if v == 0 else (1.0 if v == 1 else 0.8))
    cell = {"small": "cluster_small", "holly": "cluster_holly", "needle": "cluster_needle"}[s.get("leaf_shape", "small")]
    patches = int(8 + 30 * spread)
    for i in range(patches):
        a = rng.random() * 2.0 * math.pi
        d = spread * math.sqrt(rng.random())
        centre = [d * math.cos(a), h * rng.uniform(0.2, 0.8), d * math.sin(a)]
        tilt = rng.uniform(0.0, 0.6)
        normal = norm([math.cos(a) * math.sin(tilt), math.cos(tilt), math.sin(a) * math.sin(tilt)])
        right = norm(cross(normal, [math.sin(a), 0.0, -math.cos(a)]))
        fwd = norm(cross(right, normal))
        size = rng.uniform(0.12, 0.22)
        corners = [add(add(centre, mul(right, -size)), mul(fwd, -size)), add(add(centre, mul(right, size)), mul(fwd, -size)),
                   add(add(centre, mul(right, size)), mul(fwd, size)), add(add(centre, mul(right, -size)), mul(fwd, size))]
        m.quad(corners, cell, shade(leaf, rng), LEAF, s["index"], v)
        if i % 3 == 0:
            top = add(centre, [0.0, 0.015, 0.0])
            m.crossed(top, [0.0, 1.0, 0.0], 0.05, 0.04, "flower_bell" if s.get("leaf_shape") == "needle" else "berries",
                      hexcol(s["flower"]), FLOWER, s["index"], v, a)
            if s.get("berry"):
                m.crossed(top, [0.0, 1.0, 0.0], 0.05, 0.04, "berries", hexcol(s["berry"]), FRUIT, s["index"], v, a + 0.7)


SHRUB_CELLS = {"oval": "cluster_oval", "round": "cluster_round", "lance": "cluster_lance", "maple": "cluster_maple",
               "small": "cluster_small"}


def build_shrub(m, s, v, h, rng):
    leaf = hexcol(s["leaf"])
    stem_colour = hexcol(s.get("stem", "#6e5a48"))
    cell = SHRUB_CELLS.get(s.get("leaf_shape", "oval"), "cluster_oval")
    stems = int((12 if s.get("thicket") else 6) * (0.6 if v == 0 else (1.0 if v == 1 else 0.85)))
    width = h * (0.55 if not s.get("thicket") else 0.4) * (0.8 if v == 2 else 1.0)
    cluster = max(0.18, min(0.6, h * 0.3)) * (1.1 if s.get("big_leaves") else 1.0)
    for i in range(stems):
        a = rng.random() * 2.0 * math.pi
        base = [0.08 * math.cos(a) * rng.random(), 0.0, 0.08 * math.sin(a) * rng.random()]
        lean = rng.uniform(0.15, 0.6)
        if s.get("bent"):
            lean = rng.uniform(0.7, 1.1)
        top_h = h * rng.uniform(0.7, 1.0)
        out = width * rng.uniform(0.5, 1.0)
        points = []
        for k in range(5):
            t = k / 4
            bend = t if not s.get("bent") else math.sqrt(t)
            points.append([base[0] + math.cos(a) * out * bend * math.sin(lean) * 1.5, top_h * (t if not s.get("bent") else t * t * 0.6 + t * 0.4),
                           base[2] + math.sin(a) * out * bend * math.sin(lean) * 1.5])
        thick = 0.02 + 0.015 * h
        m.strip(points, [thick, thick * 0.8, thick * 0.6, thick * 0.4, thick * 0.25], "stem", stem_colour, STEM, s["index"], v)
        # Leaf clusters along the upper part of each stem.
        for k in (2, 3, 4):
            if rng.random() < 0.2 and k != 4:
                continue
            at = points[k]
            size = cluster * rng.uniform(0.75, 1.15)
            if s.get("tiered"):
                corners = [add(at, [-size, 0.0, -size]), add(at, [size, 0.0, -size]), add(at, [size, 0.0, size]), add(at, [-size, 0.0, size])]
                m.quad(corners, cell, shade(leaf, rng), LEAF, s["index"], v)
            m.crossed(add(at, [0.0, -size * 0.45, 0.0]), [0.0, 1.0, 0.0], size * 1.6, size * 1.3, cell, shade(leaf, rng), LEAF,
                      s["index"], v, rng.random() * math.pi)
            if rng.random() < 0.7:
                fcell = "flower_spike" if s.get("chains") else ("flower_flat5" if s["id"] in ("woods_rose", "shrubby_cinquefoil", "thimbleberry")
                                                                 else "flower_umbel")
                m.crossed(add(at, [0.0, size * 0.1, 0.0]), [0.0, 1.0, 0.0], size * 0.5, size * 0.5, fcell, hexcol(s["flower"]), FLOWER,
                          s["index"], v, rng.random() * math.pi)
            if s.get("berry") and rng.random() < 0.8:
                m.crossed(add(at, [0.0, -size * 0.15, 0.0]), [0.0, 1.0, 0.0], size * 0.45, size * 0.45, "berries", hexcol(s["berry"]),
                          FRUIT, s["index"], v, rng.random() * math.pi)


def build_beargrass(m, s, v, h, rng):
    leaf = hexcol(s["leaf"])
    tuft = 0.5 * (0.6 if v == 0 else 1.0)
    for i in range(40 if v else 24):
        a = rng.random() * 2.0 * math.pi
        lean = rng.uniform(0.4, 1.2)
        direction = norm([math.cos(a) * math.sin(lean), math.cos(lean), math.sin(a) * math.sin(lean)])
        points = curve([0, 0, 0], direction, tuft * rng.uniform(0.7, 1.1), 0.5)
        m.strip(points, [0.012, 0.01, 0.008, 0.005, 0.001], "blade", shade(leaf, rng), LEAF, s["index"], v)
    if v != 0:
        top = h * (1.0 if v == 1 else 0.8)
        m.strip([[0, 0, 0], [0, top * 0.5, 0], [0.02, top * 0.8, 0]], [0.02, 0.016, 0.012], "stem", leaf, FLOWER, s["index"], v)
        m.crossed([0.02, top * 0.72, 0.0], [0.0, 1.0, 0.0], 0.16, 0.36, "beargrass_club", hexcol(s["flower"]), FLOWER, s["index"], v)


def build_cattail(m, s, v, h, rng):
    leaf = hexcol(s["leaf"])
    scale = {0: 0.6, 1: 1.0, 2: 0.85}[v]
    for i in range(14 if v else 8):
        a = rng.random() * 2.0 * math.pi
        lean = rng.uniform(0.02, 0.3)
        direction = norm([math.cos(a) * math.sin(lean), math.cos(lean), math.sin(a) * math.sin(lean)])
        points = curve([0.05 * math.cos(a), 0, 0.05 * math.sin(a)], direction, h * scale * rng.uniform(0.75, 1.05), 0.12)
        m.strip(points, [0.03, 0.028, 0.024, 0.016, 0.003], "blade_wide", shade(leaf, rng), LEAF, s["index"], v)
    for i in range(3 if v else 1):
        a = rng.random() * 2.0 * math.pi
        top = h * scale * rng.uniform(0.8, 1.0)
        base = [0.03 * math.cos(a), 0.0, 0.03 * math.sin(a)]
        m.strip([base, add(base, [0, top * 0.5, 0]), add(base, [0, top, 0])], [0.012, 0.01, 0.008], "stem", leaf, STEM, s["index"], v)
        m.crossed(add(base, [0, top * 0.62, 0]), [0.0, 1.0, 0.0], 0.09, 0.4, "cattail_head", hexcol(s["flower"]), SEED, s["index"], v, a)


def build_rush(m, s, v, h, rng):
    leaf = hexcol(s["leaf"])
    fans = 3 if v else 2
    for f in range(fans):
        a = rng.random() * 2.0 * math.pi
        side = [math.cos(a), 0.0, math.sin(a)]
        base = mul(side, 0.04 * f)
        for i in range(5):
            t = (i - 2) / 2.0
            direction = norm(add([0.0, 1.0, 0.0], mul(side, t * 0.35)))
            points = curve(base, direction, h * rng.uniform(0.7, 1.0), 0.05)
            m.strip(points, [0.016, 0.015, 0.012, 0.008, 0.002], "blade_wide", shade(leaf, rng), LEAF, s["index"], v, side=side)
        m.crossed(add(base, [0.0, h * 0.75, 0.0]), [0.0, 1.0, 0.0], 0.08, 0.1, "rush_balls", hexcol(s["flower"]), SEED, s["index"], v, a)


BUILDERS = {"tussock": build_tussock, "forb": build_forb, "fern": build_fern, "mat": build_mat, "shrub": build_shrub,
            "beargrass": build_beargrass, "cattail": build_cattail, "rush": build_rush}
FAR_CELLS = {"tussock": "far_tussock", "forb": "far_forb", "fern": "far_fern", "mat": "far_mat", "shrub": "far_shrub",
             "beargrass": "far_beargrass", "cattail": "far_reed", "rush": "far_reed"}


def heights(s):
    low, high = s["height"]
    return {0: low + (high - low) * 0.15, 1: high, 2: (low + high) * 0.5}


def build_far(s):
    m = Mesh()
    h = s["height"][1]
    cell = FAR_CELLS[s["form"]]
    if s.get("head") == "spike" and s["form"] == "forb":
        cell = "far_spike"
    leaf = hexcol(s["leaf"])
    width = {"tussock": h * 1.1, "forb": h * 0.9, "fern": h * 1.6, "mat": s.get("spread", 0.6) * 2.0, "shrub": h * 1.1,
             "beargrass": 1.0, "cattail": h * 0.5, "rush": h * 0.8}[s["form"]]
    if s["form"] == "mat":
        corners = [[-width / 2, h * 0.5, -width / 2], [width / 2, h * 0.5, -width / 2], [width / 2, h * 0.5, width / 2],
                   [-width / 2, h * 0.5, width / 2]]
        m.quad(corners, "cluster_small", leaf, CARD, s["index"], -1)
        m.crossed([0, 0, 0], [0, 1, 0], width, max(h, 0.15), cell, leaf, CARD, s["index"], -1)
    else:
        m.crossed([0, 0, 0], [0, 1, 0], width, h * (1.15 if s["form"] in ("tussock", "forb") else 1.0), cell, leaf, CARD, s["index"], -1)
    return m


def month_to_year(month):
    """Catalog months (1.0 = 1 January) to the game's year (0 start of spring, 20 March)."""
    return (month - 3.65) / 12.0


def main():
    catalog = json.load(open(CATALOG))
    paint_atlas()
    geometry = {}
    species_out = []
    for s in catalog["species"]:
        rng = random.Random(s["id"])
        m = Mesh()
        for v, h in heights(s).items():
            BUILDERS[s["form"]](m, s, v, h, rng)
        far = build_far(s)
        geometry[s["id"]] = {"full": m.data(), "far": far.data()}
        bloom = [month_to_year(x) for x in s["bloom"]] if s["bloom"][1] > 0 else [-1.0, -1.0]
        fruit = [month_to_year(x) for x in s["fruit"]] if s.get("fruit") else [-1.0, -1.0]
        species_out.append({
            "id": s["id"], "name": s["name"], "index": s["index"], "kind": s["kind"], "form": s["form"],
            "height": s["height"], "communities": s["communities"], "bloom": bloom, "fruit": fruit,
            "flower": s["flower"], "centre": s.get("dark_centre", s["flower"]), "berry": s.get("berry") or s["flower"],
            "plume": s.get("plume") or s["flower"], "autumn": s["autumn"], "winter_colour": s.get("winter_colour", s["autumn"]),
            "winter": s["winter"], "cures": bool(s.get("cures")), "green_again": bool(s.get("green_again")),
            "follows_snow": bool(s.get("follows_snow")), "mass_bloom": bool(s.get("mass_bloom")), "red_stems": bool(s.get("red_stems")),
            "solid": bool(s.get("solid")), "gravel": bool(s.get("gravel")), "over_cap": bool(s.get("over_cap")),
            "small": s["kind"] in ("wildflower", "groundcover", "fern", "sedge", "rush", "dwarf_shrub") or s["form"] == "mat",
            "grass": s["kind"] in ("bunchgrass", "sedge", "rush", "marsh"),
            "width": {"shrub": s["height"][1] * 1.1, "mat": s.get("spread", 0.6) * 2.0}.get(s["form"], s["height"][1] * 0.6),
            "triangles": len(m.pos) // 9 // 3,
        })
        print("%-24s %5d triangles (3 shapes), far %d" % (s["id"], len(m.pos) // 9, len(far.pos) // 9))
    os.makedirs(os.path.dirname(SPECIES_OUT), exist_ok=True)
    json.dump({"communities": catalog["communities"], "species": species_out}, open(SPECIES_OUT, "w"), indent=1)
    json.dump(geometry, open(GEOMETRY_OUT, "w"), separators=(",", ":"))
    print("species:", SPECIES_OUT, " geometry:", GEOMETRY_OUT)
    godot = shutil.which("godot")
    if godot and "--no-godot" not in sys.argv:
        subprocess.run([godot, "--headless", "--path", ROOT, "-s", "tools/save_plants.gd"], check=False)


if __name__ == "__main__":
    main()
