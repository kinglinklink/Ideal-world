"""Builds the far terrain: the wide country round Ideal World's lake map, out
to the edge of the world.

    pip install pillow numpy
    python tools/fetch_terrain.py region    (once, if map/terrain_region.png is missing)
    python tools/bake_far.py

bake_map.py runs this at its end, so a full rebuild of the map keeps it.

The lake map (map_data/terrain_coarse.png, every 16 m) stays exactly where it
was, so the islands, towns, highways, base and everything else still line up.
This adds a much wider, coarser picture underneath it:

    map_data/terrain_far.png      a 131 km square round the lake, one sample every 32 m
    map_data/minimap_far.png      the picture behind the mini map out there
    scripts/map_info.gd           its FAR_ numbers, and the world's EDGE (the wall)

and joins the two so no seam shows: the outer kilometre of the lake map is
blended into the far terrain, so at its very edge it is the far terrain. The
lake map's ground that used to lie beyond the old wall is marked as ordinary
ground again, since the wall is now out at EDGE.

The far picture is encoded like the lake map's: red is the high byte and green
the low byte of a 16-bit height, height = number / FAR_SCALE - FAR_OFFSET
metres above the build pad; blue is the surface kind (0 ground, 4 beyond the
wall). Only heights so far: no water, woods or roads out there yet.

Game coordinates as in bake_map.py: the origin is the build pad's corner, east
is +X, north is -Z.
"""

import json
import math
import os
import re

import numpy as np
from PIL import Image

Image.MAX_IMAGE_PIXELS = None

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
MAP = os.path.join(ROOT, "map")
OUT = os.path.join(ROOT, "map_data")
INFO_SCRIPT = os.path.join(ROOT, "scripts", "map_info.gd")

# The same flat map as map_common.py and bake_map.py.
EARTH_RADIUS = 6371000.0
REF_LON = -114.215
REF_LAT = 47.845
PAD_REF = (-477.0, -781.0)
BASE_LEVEL = 901.0

FAR = 32.0                          # metres between samples: twice the lake map's
FAR_SIZE = 4096                     # samples each way: 131 km, the same memory as the lake map
FAR_ORIGIN = (-62592.0, -68096.0)   # centred on the old walled area; on the lake map's 32 m lattice
FAR_OFFSET, FAR_SCALE = 300.0, 20.0
EDGE_MARGIN = 1536.0                # metres of drawn land beyond the wall
RAMP = 64                           # lake-map samples (1 km) blended into the far terrain at its edge

COARSE_FILE = os.path.join(OUT, "terrain_coarse.png")
NATURAL, OUTSIDE, WATER = 0, 4, 5
MARK_START = "## --- The far terrain and the world's edge (written by tools/bake_far.py) ---"


def smooth01(t):
    t = np.clip(t, 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def to_lonlat(x, z):
    """Game x, z to longitude and latitude."""
    lx = np.asarray(x) + PAD_REF[0]
    lz = np.asarray(z) + PAD_REF[1]
    lon = REF_LON + np.degrees(lx / (EARTH_RADIUS * math.cos(math.radians(REF_LAT))))
    lat = REF_LAT - np.degrees(lz / EARTH_RADIUS)
    return lon, lat


def bilinear(array, row, col):
    """Samples a 2D array at fractional rows and columns, holding the edges."""
    rows, cols = array.shape
    row = np.clip(row, 0.0, rows - 1.0001)
    col = np.clip(col, 0.0, cols - 1.0001)
    r0 = np.floor(row).astype(np.int64)
    c0 = np.floor(col).astype(np.int64)
    fr = row - r0
    fc = col - c0
    top = array[r0, c0] * (1.0 - fc) + array[r0, c0 + 1] * fc
    bottom = array[r0 + 1, c0] * (1.0 - fc) + array[r0 + 1, c0 + 1] * fc
    return top * (1.0 - fr) + bottom * fr


def region_heights(xs, zs):
    """The downloaded region's heights (metres above the pad) on a grid of game x and z."""
    info = json.load(open(os.path.join(MAP, "terrain.json")))
    if "region" not in info["layers"]:
        raise SystemExit("map/terrain_region.png is missing. Run:  python tools/fetch_terrain.py region")
    layer = info["layers"]["region"]
    raw = np.asarray(Image.open(os.path.join(MAP, layer["file"]))).astype(np.float32)
    heights = info["base_height_m"] + raw / info["pixels_per_metre_of_height"] - BASE_LEVEL
    lon, lat = to_lonlat(xs, zs)
    n = 2.0 ** layer["zoom"]
    tx = (lon + 180.0) / 360.0 * n
    lat_r = np.radians(lat)
    ty = (1.0 - np.log(np.tan(lat_r) + 1.0 / np.cos(lat_r)) / math.pi) / 2.0 * n
    col = (tx - layer["tile_x"]) * 256.0 - 0.5
    row = (ty - layer["tile_y"]) * 256.0 - 0.5
    if col.min() < 0 or row.min() < 0 or col.max() > raw.shape[1] - 1 or row.max() > raw.shape[0] - 1:
        raise SystemExit("map/terrain_region.png does not cover the far terrain. Fetch it again.")
    return bilinear(heights, row, col)


def read_info_constants():
    """The lake map's placement, from map_info.gd (written by bake_map.py)."""
    text = open(INFO_SCRIPT).read()

    def vec(name):
        m = re.search(r"const %s := Vector2i?\(([-\d.]+), ([-\d.]+)\)" % name, text)
        return float(m.group(1)), float(m.group(2))

    def num(name):
        return float(re.search(r"const %s := ([-\d.]+)" % name, text).group(1))

    return {"origin": vec("COARSE_ORIGIN"), "spacing": num("COARSE_SPACING"), "size": vec("COARSE_SIZE"),
            "scale": num("COARSE_SCALE"), "offset": num("COARSE_OFFSET")}


def main():
    coarse = read_info_constants()
    cx0, cz0 = coarse["origin"]
    csp = coarse["spacing"]
    ccols, crows = int(coarse["size"][0]), int(coarse["size"][1])
    step = int(round(FAR / csp))
    if abs(step * csp - FAR) > 1e-6 or (FAR_ORIGIN[0] - cx0) % FAR or (FAR_ORIGIN[1] - cz0) % FAR:
        raise SystemExit("The far terrain's samples must fall on the lake map's.")

    print("Far terrain: %d x %d samples, %.0f m apart (%.0f km square)" % (FAR_SIZE, FAR_SIZE, FAR, FAR_SIZE * FAR / 1000.0))
    xs = FAR_ORIGIN[0] + np.arange(FAR_SIZE) * FAR
    zs = FAR_ORIGIN[1] + np.arange(FAR_SIZE) * FAR
    gx, gz = np.meshgrid(xs, zs)
    far = region_heights(gx, gz).astype(np.float64)

    # The lake map, as it is on disk.
    picture = np.asarray(Image.open(COARSE_FILE).convert("RGB"))
    value = picture[:, :, 0].astype(np.int64) * 256 + picture[:, :, 1]
    kind = picture[:, :, 2].copy()
    if picture.shape[:2] != (crows, ccols):
        raise SystemExit("terrain_coarse.png does not match map_info.gd. Run bake_map.py.")
    coarse_h = value / coarse["scale"] - coarse["offset"]

    # Inside the lake map (less its blended rim), the far terrain is the lake
    # map itself, so the two agree wherever both are drawn.
    rr = np.minimum(np.arange(crows), np.arange(crows)[::-1])[:, None]
    cc = np.minimum(np.arange(ccols), np.arange(ccols)[::-1])[None, :]
    from_edge = np.minimum(rr, cc)          # lake-map samples from its nearest edge
    fc = np.round((gx - cx0) / csp).astype(np.int64)
    fr = np.round((gz - cz0) / csp).astype(np.int64)
    inside = (fc >= 0) & (fr >= 0) & (fc < ccols) & (fr < crows)
    deep = inside.copy()
    deep[inside] = from_edge[fr[inside], fc[inside]] > RAMP + step
    far[deep] = coarse_h[fr[deep], fc[deep]]

    # The lake map's rim blends into the far terrain, reaching it exactly at
    # the edge: so the ground is continuous where the game switches pictures.
    rim = from_edge < RAMP
    if (kind[rim] & 7 == WATER).any():
        raise SystemExit("The lake reaches the lake map's rim: widen the lake map instead.")
    rim_r, rim_c = np.nonzero(rim)
    target = bilinear(far, (cz0 + rim_r * csp - FAR_ORIGIN[1]) / FAR, (cx0 + rim_c * csp - FAR_ORIGIN[0]) / FAR)
    keep = smooth01(from_edge[rim_r, rim_c] / RAMP)
    coarse_h[rim_r, rim_c] = target * (1.0 - keep) + coarse_h[rim_r, rim_c] * keep
    moved = np.abs(coarse_h[rim_r, rim_c] - (value[rim_r, rim_c] / coarse["scale"] - coarse["offset"]))
    print("  lake map rim blended: mean change %.1f m, largest %.1f m" % (moved.mean(), moved.max()))

    # The wall now stands near the far terrain's edge.
    edge = [FAR_ORIGIN[0] + EDGE_MARGIN, FAR_ORIGIN[1] + EDGE_MARGIN,
            FAR_ORIGIN[0] + (FAR_SIZE - 1) * FAR - EDGE_MARGIN, FAR_ORIGIN[1] + (FAR_SIZE - 1) * FAR - EDGE_MARGIN]
    print("  world edge x %.0f to %.0f, z %.0f to %.0f (%.1f x %.1f km)" % (
        edge[0], edge[2], edge[1], edge[3], (edge[2] - edge[0]) / 1000.0, (edge[3] - edge[1]) / 1000.0))
    ccx = cx0 + np.arange(ccols) * csp
    ccz = cz0 + np.arange(crows) * csp
    coarse_in = ((ccx[None, :] >= edge[0]) & (ccx[None, :] <= edge[2])
                 & (ccz[:, None] >= edge[1]) & (ccz[:, None] <= edge[3]))
    was_outside = (kind & 7) == OUTSIDE
    kind[was_outside & coarse_in] = (kind[was_outside & coarse_in] & ~np.uint8(7)) | NATURAL
    kind[~coarse_in & ((kind & 7) == NATURAL)] |= OUTSIDE

    # Write the lake map back, then the far terrain.
    new_value = np.clip(np.round((coarse_h + coarse["offset"]) * coarse["scale"]), 0, 65535).astype(np.uint16)
    rgb = np.stack([(new_value >> 8).astype(np.uint8), (new_value & 255).astype(np.uint8), kind], axis=-1)
    Image.fromarray(rgb, "RGB").save(COARSE_FILE, optimize=True)
    print("  terrain_coarse.png: %d samples re-heighted, %d re-marked as inside the wall"
          % (int((new_value != value).sum()), int((was_outside & coarse_in).sum())))

    far_in = (gx >= edge[0]) & (gx <= edge[2]) & (gz >= edge[1]) & (gz <= edge[3])
    far_kind = np.where(far_in, NATURAL, OUTSIDE).astype(np.uint8)
    far_value = np.clip(np.round((far + FAR_OFFSET) * FAR_SCALE), 0, 65535).astype(np.uint16)
    rgb = np.stack([(far_value >> 8).astype(np.uint8), (far_value & 255).astype(np.uint8), far_kind], axis=-1)
    Image.fromarray(rgb, "RGB").save(os.path.join(OUT, "terrain_far.png"), optimize=True)
    print("  terrain_far.png: heights %.0f m to %.0f m above sea level" % (far.min() + BASE_LEVEL, far.max() + BASE_LEVEL))

    # The mini map's picture out there: shaded relief, the lake from the lake map.
    lake_water = np.zeros(far.shape, dtype=bool)
    lake_water[inside] = (kind[fr[inside], fc[inside]] & 7) == WATER
    write_minimap(far, lake_water, far_in)

    write_info(edge)
    print("Done.")
    # The far land's lakes, rivers, towns, airports and US 93 (Build 46).
    import bake_far_land
    bake_far_land.main()


def write_minimap(far, water, far_in):
    step = 4
    h = far[::step, ::step]
    wet = water[::step, ::step]
    inside = far_in[::step, ::step]
    gy, gx = np.gradient(h, FAR * step)
    light = np.clip(0.75 + (-gx * 0.6 - gy * 0.6) / np.sqrt(1 + gx * gx + gy * gy) * 0.8, 0.35, 1.15)
    lake_level = 880.6 - BASE_LEVEL
    high = np.clip((h - lake_level) / 900.0, 0.0, 1.0)
    rgb = np.stack([(0.30 + 0.45 * high) * light, (0.52 + 0.18 * high) * light, (0.26 + 0.30 * high) * light], -1)
    rgb[wet] = (0.15, 0.36, 0.70)
    rgb[~inside] *= 0.45
    Image.fromarray((np.clip(rgb, 0, 1) * 255).astype(np.uint8)).save(os.path.join(OUT, "minimap_far.png"))


def write_info(edge):
    block = '''%s
const FAR_FILE := "res://map_data/terrain_far.png"
const FAR_ORIGIN := Vector2(%.1f, %.1f)
const FAR_SPACING := %.1f
const FAR_SIZE := Vector2i(%d, %d)
const FAR_SCALE := %.1f
const FAR_OFFSET := %.1f
const FAR_MINIMAP_FILE := "res://map_data/minimap_far.png"
const FAR_MINIMAP_AREA := Rect2(%.1f, %.1f, %.1f, %.1f)   ## the world X and Z the far mini map covers
## The wall round the world: x0, z0, x1, z1 in map metres.
const EDGE := Vector4(%.1f, %.1f, %.1f, %.1f)
''' % (MARK_START, FAR_ORIGIN[0], FAR_ORIGIN[1], FAR, FAR_SIZE, FAR_SIZE, FAR_SCALE, FAR_OFFSET,
       FAR_ORIGIN[0], FAR_ORIGIN[1], FAR_SIZE * FAR, FAR_SIZE * FAR,
       edge[0], edge[1], edge[2], edge[3])
    text = open(INFO_SCRIPT).read()
    at = text.find(MARK_START)
    if at >= 0:
        text = text[:at].rstrip("\n") + "\n"
    text = text.rstrip("\n") + "\n\n" + block
    with open(INFO_SCRIPT, "w") as handle:
        handle.write(text)


if __name__ == "__main__":
    main()
