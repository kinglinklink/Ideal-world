"""Fills in the far land beyond the lake map (Build 46): the lakes and rivers
of the Flathead Valley at their real heights, woods by elevation with a tree
line, the towns of Kalispell, Whitefish and Columbia Falls, Glacier Park
International and three mountain airstrips, and US 93 from the lake loop up
through Kalispell to Whitefish.
    pip install pillow numpy scipy
    python tools/bake_far_land.py
bake_far.py runs this at its end, so a rebuild of the far terrain keeps it.

What it reads and writes:
    map_data/terrain_far.png     heights graded (runways, the highway, river
                                 channels) and blue = surface kind + woods
    map_data/terrain_coarse.png  the same grading where the highway, rivers or
                                 airstrips cross the lake map
    map_data/trees.bin           baked trees standing on the new highway are
                                 sunk out of sight (their places in the file
                                 stay, so its tables still hold)
    map_data/highways.json       a third road, "US 93 north", joined to the loop
    map_data/minimap_far.png     the far mini map with the new water
    map_data/far_land.json       lakes, rivers, towns, airports for the game

Water: each lake is the real lake's flat surface in the elevation data,
flooded out from a point on it, so its level is the real one. The rivers find
the lowest way down their valleys between points on the real rivers, fall
steadily downstream, and get a channel cut a metre below their surface.

Map data: elevation from AWS Terrain Tiles (as fetch_terrain.py). Places are
from public coordinates; the towns' streets and buildings are generated in the
style of the lake towns, not real outlines.
"""

import json
import math
import os
import sys

import numpy as np
from PIL import Image
from scipy import ndimage
from scipy.sparse import coo_matrix
from scipy.sparse.csgraph import dijkstra

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import highways as hw   # noqa: E402  (the road geometry: corners, profiles, grading)
import map_common       # noqa: E402

Image.MAX_IMAGE_PIXELS = None
ROOT = os.path.dirname(HERE)
OUT = os.path.join(ROOT, "map_data")
PAD_REF = (-477.0, -781.0)
BASE_LEVEL = 901.0
LAKE_Y = -20.40

FAR_FILE = os.path.join(OUT, "terrain_far.png")
COARSE_FILE = os.path.join(OUT, "terrain_coarse.png")
FAR_ORIGIN = (-62592.0, -68096.0)
FAR_SP = 32.0
FAR_SCALE, FAR_OFFSET = 20.0, 300.0
COARSE_ORIGIN = (-25664.0, -34912.0)
COARSE_SP = 16.0
COARSE_SCALE, COARSE_OFFSET = 20.0, 300.0
EDGE = (-61056.0, -66560.0, 66912.0, 61408.0)

NATURAL, ASPHALT, GRAVEL, SITE, OUTSIDE, WATER = 0, 1, 2, 3, 4, 5
CELL = 1024.0

# --- The real places (longitude, latitude) ---------------------------------------

LAKES = [
    # name, the box it lies in (west, east, south, north), its level above sea
    # level in the elevation data (None: the low, flat ground in the box), the real area in km^2 (a check)
    ("Hungry Horse Reservoir", (-114.02, -113.68, 47.98, 48.35), 1086.3, 95.0),
    ("Whitefish Lake", (-114.43, -114.33, 48.405, 48.50), 914.3, 13.3),
    ("Swan Lake", (-113.91, -113.82, 47.89, 47.98), 935.7, 10.7),
    ("Tally Lake", (-114.62, -114.55, 48.395, 48.445), None, 5.4),
    ("Ashley Lake", (-114.68, -114.56, 48.19, 48.23), 1203.9, 12.0),
]

RIVERS = [
    # name, width in metres, points downstream
    ("Flathead River", 90.0, [(-114.050, 48.410), (-114.110, 48.380), (-114.175, 48.355), (-114.200, 48.300),
                              (-114.205, 48.250), (-114.230, 48.195), (-114.175, 48.140), (-114.110, 48.085),
                              (-114.120, 48.058)]),
    ("Stillwater River", 35.0, [(-114.430, 48.430), (-114.370, 48.350), (-114.330, 48.270), (-114.290, 48.210),
                                (-114.236, 48.192)]),
    ("Swan River", 40.0, [(-113.735, 47.600), (-113.760, 47.700), (-113.800, 47.820), (-113.835, 47.905)]),
    ("Swan River", 45.0, ["Swan Lake", (-113.885, 47.968), (-113.960, 48.020), (-114.030, 48.050), (-114.072, 48.062)]),
]

TOWNS = [
    # name, centre, radius in metres, sign text
    ("Kalispell", (-114.313, 48.198), 2100.0),
    ("Whitefish", (-114.338, 48.410), 1250.0),
    ("Columbia Falls", (-114.181, 48.371), 1100.0),
]

AIRPORTS = [
    # name, centre, heading (degrees clockwise from north) or None to choose, length, width, surface
    ("Glacier Park International", (-114.2560, 48.3105), 18.0, 2743.0, 45.0, "asphalt"),
    ("Spotted Bear", (-113.5289, 47.9258), None, 1000.0, 18.0, "gravel"),
    ("Meadow Creek", (-113.4140, 47.8740), None, 900.0, 15.0, "gravel"),
    ("Condon", (-113.7200, 47.5350), None, 1100.0, 18.0, "gravel"),
]

# US 93 from Whitefish south to the lake loop at Somers (the link runs toward the loop).
US93 = [(-114.338, 48.402), (-114.343, 48.360), (-114.336, 48.300), (-114.322, 48.240), (-114.314, 48.200),
        (-114.300, 48.165), (-114.270, 48.120), (-114.245, 48.093)]
US93_LANES = 2
US93_GRADE = 0.05
US93_MIN_RADIUS = 420.0
SOMERS = (-114.235, 48.080)


def to_game(lon, lat):
    x, z = map_common.to_local(lon, lat)
    return float(x) - PAD_REF[0], float(z) - PAD_REF[1]


# --- The two height pictures -------------------------------------------------------

class Grid:
    """A height picture in game metres: h (rows, cols), kind = the blue byte."""

    def __init__(self, path, x0, z0, sp, scale, offset):
        self.path, self.x0, self.z0, self.sp, self.scale, self.offset = path, x0, z0, sp, scale, offset
        rgb = np.asarray(Image.open(path).convert("RGB"))
        self.raw = rgb[:, :, 0].astype(np.int64) * 256 + rgb[:, :, 1]
        self.h = self.raw / scale - offset
        self.kind = rgb[:, :, 2].copy()
        self.rows, self.cols = self.h.shape

    def save(self):
        value = np.clip(np.round((self.h + self.offset) * self.scale), 0, 65535).astype(np.uint16)
        rgb = np.stack([(value >> 8).astype(np.uint8), (value & 255).astype(np.uint8), self.kind], axis=-1)
        Image.fromarray(rgb, "RGB").save(self.path, optimize=True)
        return int((value != self.raw).sum())

    def inside(self, xs, zs):
        gx = (np.asarray(xs) - self.x0) / self.sp
        gz = (np.asarray(zs) - self.z0) / self.sp
        return (gx >= 0) & (gz >= 0) & (gx <= self.cols - 1.001) & (gz <= self.rows - 1.001)

    def bilinear(self, xs, zs):
        gx = np.clip((np.asarray(xs, dtype=float) - self.x0) / self.sp, 0, self.cols - 1.001)
        gz = np.clip((np.asarray(zs, dtype=float) - self.z0) / self.sp, 0, self.rows - 1.001)
        c = gx.astype(int)
        r = gz.astype(int)
        fx = gx - c
        fz = gz - r
        h = self.h
        return ((h[r, c] * (1 - fx) + h[r, c + 1] * fx) * (1 - fz)
                + (h[r + 1, c] * (1 - fx) + h[r + 1, c + 1] * fx) * fz)


LAKE_MASKS = {}
FAR = Grid(FAR_FILE, FAR_ORIGIN[0], FAR_ORIGIN[1], FAR_SP, FAR_SCALE, FAR_OFFSET)
COARSE = Grid(COARSE_FILE, COARSE_ORIGIN[0], COARSE_ORIGIN[1], COARSE_SP, COARSE_SCALE, COARSE_OFFSET)


def height(xs, zs):
    """The game's ground height (terrain.gd height_at, less the pad's detail map)."""
    xs = np.asarray(xs, dtype=float)
    zs = np.asarray(zs, dtype=float)
    out = FAR.bilinear(xs, zs)
    inside = COARSE.inside(xs, zs)
    if np.any(inside):
        out = np.where(inside, COARSE.bilinear(xs, zs), out)
    return out


def coarse_lake(xs, zs):
    """True over Flathead Lake (the lake map's water)."""
    xs = np.asarray(xs, dtype=float)
    zs = np.asarray(zs, dtype=float)
    out = np.zeros(xs.shape, dtype=bool)
    inside = COARSE.inside(xs, zs)
    if inside.any():
        c = np.round((xs[inside] - COARSE.x0) / COARSE.sp).astype(int)
        r = np.round((zs[inside] - COARSE.z0) / COARSE.sp).astype(int)
        out[inside] = (COARSE.kind[r, c] & 7) == WATER
    return out


def grids_with(x, z, reach):
    """The pictures that hold any ground within `reach` of a point."""
    out = [FAR]
    if (COARSE.x0 - reach <= x <= COARSE.x0 + (COARSE.cols - 1) * COARSE.sp + reach
            and COARSE.z0 - reach <= z <= COARSE.z0 + (COARSE.rows - 1) * COARSE.sp + reach):
        out.append(COARSE)
    return out


def cells_near(grid, points, reach):
    """Rows, columns and the distance to the nearest of `points` (N x 2) of
    every sample of `grid` within `reach` of them."""
    pts = np.asarray(points, dtype=float)
    x0, z0 = pts.min(axis=0) - reach
    x1, z1 = pts.max(axis=0) + reach
    c0 = max(int(math.floor((x0 - grid.x0) / grid.sp)), 0)
    c1 = min(int(math.ceil((x1 - grid.x0) / grid.sp)), grid.cols - 1)
    r0 = max(int(math.floor((z0 - grid.z0) / grid.sp)), 0)
    r1 = min(int(math.ceil((z1 - grid.z0) / grid.sp)), grid.rows - 1)
    if c1 < c0 or r1 < r0:
        return np.zeros(0, int), np.zeros(0, int), np.zeros(0), np.zeros(0, int)
    from scipy.spatial import cKDTree
    rr, cc = np.mgrid[r0:r1 + 1, c0:c1 + 1]
    rr = rr.ravel()
    cc = cc.ravel()
    xz = np.stack([grid.x0 + cc * grid.sp, grid.z0 + rr * grid.sp], axis=1)
    distance, nearest = cKDTree(pts).query(xz, distance_upper_bound=reach)
    keep = np.isfinite(distance)
    return rr[keep], cc[keep], distance[keep], nearest[keep]


def smooth01(t):
    t = np.clip(t, 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


# --- Lakes -------------------------------------------------------------------------

def carve_coarse_bed(bed, r0, c0):
    """Lowers the lake map's own ground to a far lake's bed where the lake
    reaches into it (Swan Lake, the south end of Hungry Horse)."""
    rows, cols = bed.shape
    x_low, x_high = FAR.x0 + (c0 - 1) * FAR.sp, FAR.x0 + (c0 + cols) * FAR.sp
    z_low, z_high = FAR.z0 + (r0 - 1) * FAR.sp, FAR.z0 + (r0 + rows) * FAR.sp
    cc0 = max(int((x_low - COARSE.x0) / COARSE.sp), 0)
    cc1 = min(int((x_high - COARSE.x0) / COARSE.sp) + 1, COARSE.cols)
    cr0 = max(int((z_low - COARSE.z0) / COARSE.sp), 0)
    cr1 = min(int((z_high - COARSE.z0) / COARSE.sp) + 1, COARSE.rows)
    if cc0 >= cc1 or cr0 >= cr1:
        return
    xs = COARSE.x0 + np.arange(cc0, cc1) * COARSE.sp
    zs = COARSE.z0 + np.arange(cr0, cr1) * COARSE.sp
    fc = np.round((xs - FAR.x0) / FAR.sp).astype(int) - c0
    fr = np.round((zs - FAR.z0) / FAR.sp).astype(int) - r0
    ok_c = (fc >= 0) & (fc < cols)
    ok_r = (fr >= 0) & (fr < rows)
    sampled = np.full((len(zs), len(xs)), np.inf)
    sub = bed[np.clip(fr, 0, rows - 1)[:, None], np.clip(fc, 0, cols - 1)[None, :]]
    sampled[np.ix_(ok_r, ok_c)] = sub[np.ix_(ok_r, ok_c)]
    region = COARSE.h[cr0:cr1, cc0:cc1]
    # Only inside the coarse map's own lake mark-free ground, and never where
    # the main lake is.
    free = (COARSE.kind[cr0:cr1, cc0:cc1] & 7) != WATER
    COARSE.h[cr0:cr1, cc0:cc1] = np.where(free, np.minimum(region, sampled), region)


def bake_lakes():
    out = []
    water = np.zeros(FAR.h.shape, dtype=bool)
    xs = FAR.x0 + np.arange(FAR.cols) * FAR.sp
    zs = FAR.z0 + np.arange(FAR.rows) * FAR.sp
    walled = (((xs[None, :] > EDGE[0]) & (xs[None, :] < EDGE[2]))
              & ((zs[:, None] > EDGE[1]) & (zs[:, None] < EDGE[3])))
    for name, (west, east, south, north), real_level, real_km2 in LAKES:
        x0, z0 = to_game(west, north)
        x1, z1 = to_game(east, south)
        c0, c1 = max(int((x0 - FAR.x0) / FAR.sp), 0), min(int((x1 - FAR.x0) / FAR.sp) + 1, FAR.cols)
        r0, r1 = max(int((z0 - FAR.z0) / FAR.sp), 0), min(int((z1 - FAR.z0) / FAR.sp) + 1, FAR.rows)
        sub = FAR.h[r0:r1, c0:c1]
        level = (real_level - BASE_LEVEL) if real_level is not None else float(np.percentile(sub, 3.0)) + 0.4
        best = None
        for tolerance in (0.8, 0.5, 0.3, 0.15):
            mask = sub <= level + tolerance
            labels, count = ndimage.label(mask)
            if count == 0:
                continue
            sizes = ndimage.sum(mask, labels, range(1, count + 1))
            lake = labels == int(np.argmax(sizes)) + 1
            lake = ndimage.binary_fill_holes(lake)
            area = lake.sum() * FAR.sp * FAR.sp / 1e6
            best = (lake, area)
            if area < real_km2 * 1.6:
                break
        lake, area = best
        # The height data holds the water's surface, so give each lake a bed:
        # shelving from the shore, down to 45 m in the middle.
        inner = (FAR.h[r0:r1, c0:c1] <= level + 0.8) & lake
        shore_gap = ndimage.distance_transform_edt(inner) * FAR.sp
        bed = np.where(inner, level - (1.2 + np.minimum(shore_gap * 0.05, 45.0)), np.inf)
        bed[~walled[r0:r1, c0:c1]] = np.inf
        FAR.h[r0:r1, c0:c1] = np.minimum(FAR.h[r0:r1, c0:c1], bed)
        carve_coarse_bed(bed, r0, c0)
        # Out under the shore (never into lower ground, such as below a dam), so
        # the flat water meets the rising ground everywhere.
        grown = lake.copy()
        for _ in range(2):
            grown |= ndimage.binary_dilation(grown) & (sub >= level - 0.05)
        full = np.zeros(FAR.h.shape, dtype=bool)
        full[r0:r1, c0:c1] = grown
        full &= walled
        water |= full
        runs = []
        rows, = np.nonzero(full.any(axis=1))
        for row in rows:
            line = np.r_[False, full[row], False].astype(np.int8)
            d = np.diff(line)
            starts = np.nonzero(d == 1)[0]
            ends = np.nonzero(d == -1)[0] - 1
            for a, b in zip(starts, ends):
                runs.append([int(row), int(a), int(b)])
        rr, cc = np.nonzero(full)
        centre = (float(FAR.x0 + cc.mean() * FAR.sp), float(FAR.z0 + rr.mean() * FAR.sp))
        print("  %s: level %.1f m above sea level, %.1f km^2 (real %.1f), %d runs" % (
            name, level + BASE_LEVEL, area, real_km2, len(runs)))
        out.append({"name": name, "level": round(level, 2), "centre": [round(centre[0], 1), round(centre[1], 1)],
                    "runs": runs})
        LAKE_MASKS[name] = full
    return out, water


# --- Rivers ------------------------------------------------------------------------

def lowest_way(a, b):
    """The lowest way along the valley from a to b (game x, z), on the far grid."""
    margin = 3000.0
    x0, x1 = min(a[0], b[0]) - margin, max(a[0], b[0]) + margin
    z0, z1 = min(a[1], b[1]) - margin, max(a[1], b[1]) + margin
    c0 = max(int((x0 - FAR.x0) / FAR.sp), 0)
    c1 = min(int((x1 - FAR.x0) / FAR.sp), FAR.cols - 1)
    r0 = max(int((z0 - FAR.z0) / FAR.sp), 0)
    r1 = min(int((z1 - FAR.z0) / FAR.sp), FAR.rows - 1)
    xs = FAR.x0 + np.arange(c0, c1 + 1) * FAR.sp
    zs = FAR.z0 + np.arange(r0, r1 + 1) * FAR.sp
    gx, gz = np.meshgrid(xs, zs)
    sub = height(gx, gz)   # the lake map's heights where it has them
    rows, cols = sub.shape
    floor = min(float(height(*a)), float(height(*b)))
    cost = 1.0 + (np.maximum(sub - floor, 0.0) / 2.0) ** 2
    index = np.arange(rows * cols).reshape(rows, cols)
    src, dst, w = [], [], []
    for dr, dc in ((0, 1), (1, 0), (1, 1), (1, -1)):
        # Each sample a and its neighbour b = a + (dr, dc).
        ra = slice(0, rows - dr)
        ca = slice(max(0, -dc), cols - max(0, dc))
        rb = slice(dr, rows)
        cb = slice(max(0, dc), cols - max(0, -dc))
        ia = index[ra, ca]
        ib = index[rb, cb]
        weight = 0.5 * (cost[ra, ca] + cost[rb, cb]) * math.hypot(dr, dc)
        src.append(ia.ravel())
        dst.append(ib.ravel())
        w.append(weight.ravel())
    src = np.concatenate(src)
    dst = np.concatenate(dst)
    w = np.concatenate(w)
    graph = coo_matrix((np.r_[w, w], (np.r_[src, dst], np.r_[dst, src])), shape=(rows * cols, rows * cols)).tocsr()
    start = index[int(round((a[1] - FAR.z0) / FAR.sp)) - r0, int(round((a[0] - FAR.x0) / FAR.sp)) - c0]
    goal = index[int(round((b[1] - FAR.z0) / FAR.sp)) - r0, int(round((b[0] - FAR.x0) / FAR.sp)) - c0]
    _, before = dijkstra(graph, indices=start, return_predecessors=True)
    path = []
    k = goal
    while k != start and k >= 0:
        path.append(k)
        k = before[k]
    path.append(start)
    path = path[::-1]
    pr, pc = np.divmod(np.array(path), cols)
    return np.stack([FAR.x0 + (pc + c0) * FAR.sp, FAR.z0 + (pr + r0) * FAR.sp], axis=1)


def bake_rivers():
    out = []
    for name, width, points in RIVERS:
        start_lake = points[0] if isinstance(points[0], str) else None
        points = points[1:] if start_lake else points
        game = [to_game(lon, lat) for lon, lat in points]
        if start_lake:
            # Out of the lake's end nearest the first point.
            rr, cc = np.nonzero(LAKE_MASKS[start_lake])
            xz = np.stack([FAR.x0 + cc * FAR.sp, FAR.z0 + rr * FAR.sp], axis=1)
            k = int(np.argmin(np.hypot(*(xz - np.array(game[0])).T)))
            game[0] = (float(xz[k, 0]), float(xz[k, 1]))
        line = [lowest_way(game[k], game[k + 1]) for k in range(len(game) - 1)]
        path = np.vstack([seg if k == 0 else seg[1:] for k, seg in enumerate(line)])
        path = np.stack([ndimage.gaussian_filter1d(path[:, 0], 2.0, mode="nearest"),
                         ndimage.gaussian_filter1d(path[:, 1], 2.0, mode="nearest")], axis=1)
        path = hw._resample(path, False, 20.0)
        # Stop where it reaches Flathead Lake.
        wet = coarse_lake(path[:, 0], path[:, 1])
        if wet.any():
            path = path[:int(np.argmax(wet)) + 2]
        ground = height(path[:, 0], path[:, 1])
        tangent = hw._tangents(path, False)
        normal = np.stack([-tangent[:, 1], tangent[:, 0]], axis=1)
        for side in (-0.4, 0.4):
            ground = np.minimum(ground, height(path[:, 0] + normal[:, 0] * width * side,
                                               path[:, 1] + normal[:, 1] * width * side))
        surface = np.minimum.accumulate(ndimage.minimum_filter1d(ground, 5)) + 0.4
        surface = np.maximum(surface, LAKE_Y + 0.15)
        # Cut the channel: a metre and a half under the surface across the
        # river, easing back up to the ground over a few samples each side.
        for grid in (FAR, COARSE):
            reach = width * 0.5 + grid.sp * 2.5
            rr, cc, distance, nearest = cells_near(grid, path, reach)
            if len(rr) == 0:
                continue
            bed = surface[nearest] - 1.5 + smooth01((distance - width * 0.5) / (grid.sp * 2.0)) * 1.6
            lower = grid.h[rr, cc] > bed
            grid.h[rr[lower], cc[lower]] = bed[lower]
            if grid is FAR:
                grid.kind[rr, cc] = np.where(distance <= width * 0.5 + grid.sp, WATER, grid.kind[rr, cc] & 7)
        drop = surface[0] - surface[-1]
        print("  %s: %.1f km, falls %.0f m (%.0f to %.0f m above sea level)" % (
            name, len(path) * 20.0 / 1000.0, drop, surface[0] + BASE_LEVEL, surface[-1] + BASE_LEVEL))
        out.append({"name": name, "width": width,
                    "points": [[round(float(x), 1), round(float(y), 2), round(float(z), 1)]
                               for (x, z), y in zip(path, surface)]})
    return out


# --- Airports ------------------------------------------------------------------------

def strip_line(centre, heading, length, step):
    a = math.radians(heading)
    along = np.array([math.sin(a), -math.cos(a)])
    t = np.arange(-length * 0.5, length * 0.5 + 0.01, step)
    return np.array(centre)[None, :] + t[:, None] * along[None, :], t


def fit_strip(centre, heading, length, width, max_slope):
    pts, t = strip_line(centre, heading, length, 10.0)
    a = math.radians(heading)
    across = np.array([math.cos(a), math.sin(a)])
    ground = np.mean([height(pts[:, 0] + across[0] * s, pts[:, 1] + across[1] * s)
                      for s in (-width * 0.5, 0.0, width * 0.5)], axis=0)
    slope, mid = np.polyfit(t, ground, 1)
    slope = float(np.clip(slope, -max_slope, max_slope))
    mid = float(np.mean(ground - slope * t))
    work = float(np.mean(np.abs(ground - (mid + slope * t))))
    return mid, slope, work


def bake_airports(towns_buildings):
    runways = []
    for name, (lon, lat), heading, length, width, surface in AIRPORTS:
        x, z = to_game(lon, lat)
        max_slope = 0.012 if surface == "asphalt" else 0.04
        if heading is None:
            # The flattest line of the length near the spot.
            best = None
            for dx in np.arange(-900.0, 901.0, 150.0):
                for dz in np.arange(-900.0, 901.0, 150.0):
                    for h in range(0, 180, 6):
                        mid, slope, work = fit_strip((x + dx, z + dz), float(h), length, width, max_slope)
                        if best is None or work < best[0]:
                            best = (work, x + dx, z + dz, float(h), mid, slope)
            work, x, z, heading, mid, slope = best
        else:
            mid, slope, work = fit_strip((x, z), heading, length, width, max_slope)
        # Level the ground: the strip's straight slope, a little under it,
        # out to a cell past its edge, blended back over 80 m.
        pts, t = strip_line((x, z), heading, length + 120.0, 4.0)
        line_h = mid + slope * np.clip(t, -length * 0.5, length * 0.5)
        flat = width * 0.5 + (40.0 if surface == "asphalt" else 12.0)
        for grid in grids_with(x, z, length):
            reach = flat + grid.sp * 1.5 + 80.0
            rr, cc, distance, nearest = cells_near(grid, pts, reach)
            if len(rr) == 0:
                continue
            keep = smooth01((distance - flat - grid.sp * 1.5) / 80.0)
            grid.h[rr, cc] = (line_h[nearest] - 0.25) * (1.0 - keep) + grid.h[rr, cc] * keep
            if grid is FAR:
                paved = distance <= width * 0.5 + grid.sp * 0.5
                grid.kind[rr[paved], cc[paved]] = ASPHALT if surface == "asphalt" else GRAVEL
                site = (distance <= flat + grid.sp) & ~paved
                grid.kind[rr[site], cc[site]] = SITE
        entry = {"name": name, "surface": surface, "centre": [round(x, 1), round(z, 1)], "heading": round(heading, 2),
                 "length": length, "width": width, "far": True}
        if surface == "asphalt":
            entry["height_mid"] = round(mid, 2)
            entry["slope"] = round(slope, 5)
            a = math.radians(heading)
            across = np.array([math.cos(a), math.sin(a)])
            apron_c = np.array([x, z]) + across * (width * 0.5 + 150.0)
            entry["apron"] = {"centre": [round(float(apron_c[0]), 1), round(float(apron_c[1]), 1)], "length": 420.0,
                              "width": 200.0, "side": 1.0, "label": "GLACIER PARK INTL"}
            # Level the apron too.
            for grid in grids_with(x, z, length):
                box, _ = strip_line(tuple(apron_c), heading, 420.0, 8.0)
                rr, cc, distance, nearest = cells_near(grid, box, 100.0 + grid.sp * 1.5 + 60.0)
                keep = smooth01((distance - 100.0 - grid.sp * 1.5) / 60.0)
                grid.h[rr, cc] = (mid - 0.25) * (1.0 - keep) + grid.h[rr, cc] * keep
                if grid is FAR:
                    grid.kind[rr[distance <= 100.0], cc[distance <= 100.0]] = SITE
            # A terminal and two big hangars behind the apron (town-style buildings).
            for offset_across, offset_along, w, l, tall, kind in (
                    (330.0, -120.0, 60.0, 140.0, 12.0, "commercial"), (330.0, 90.0, 55.0, 70.0, 16.0, "warehouse"),
                    (330.0, 180.0, 55.0, 70.0, 16.0, "warehouse")):
                along = np.array([math.sin(a), -math.cos(a)])
                centre = np.array([x, z]) + across * (width * 0.5 + offset_across) + along * offset_along
                towns_buildings.append(box_building(centre, heading, w, l, mid - 0.3, mid + tall, 3, kind))
        else:
            profile_pts, pt = strip_line((x, z), heading, length, 10.0)
            prof = mid + slope * pt
            entry["profile"] = [round(float(v), 3) for v in prof]
            entry["profile_step"] = 10.0
        print("  %s: %s %.0f m, heading %03.0f, %.0f m above sea level, slope %.1f %%, mean earthwork %.1f m" % (
            name, surface, length, heading, mid + BASE_LEVEL, slope * 100.0, work))
        runways.append(entry)
    return runways


def box_building(centre, heading, w, l, base, top, shade, kind):
    a = math.radians(heading)
    along = np.array([math.sin(a), -math.cos(a)])
    across = np.array([math.cos(a), math.sin(a)])
    corners = [centre + across * sx * w * 0.5 + along * sz * l * 0.5 for sx, sz in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
    return building_entry(corners, base, top, shade, kind)


def building_entry(corners, base, top, shade, kind):
    middle = np.mean(corners, axis=0)
    sq = (int(math.floor(middle[0] / CELL)), int(math.floor(middle[1] / CELL)))
    mx, mz = (sq[0] + 0.5) * CELL, (sq[1] + 0.5) * CELL
    return [sq[0], sq[1], [[round(float(c[0] - mx), 2), round(float(c[1] - mz), 2)] for c in corners],
            round(float(base), 2), round(float(top), 2), int(shade), 1, kind]


# --- Towns -------------------------------------------------------------------------

def bake_towns(rivers, runways, highway_fine):
    from scipy.spatial import cKDTree
    rng = np.random.default_rng(46)
    buildings = []
    roads = []      # [code, [[x, y, z], ...]]
    names = []
    river_pts = np.vstack([np.array(r["points"])[:, [0, 2]] for r in rivers])
    river_half = np.concatenate([np.full(len(r["points"]), r["width"] * 0.5) for r in rivers])
    river_tree = cKDTree(river_pts)
    road_tree = cKDTree(highway_fine) if highway_fine is not None else None
    for name, (lon, lat), radius in TOWNS:
        cx, cz = to_game(lon, lat)
        names.append({"name": name, "at": [round(cx, 1), round(cz, 1)], "far": True})
        block = 120.0
        count = int(radius // block)

        def keep_out(px, pz, clear):
            d, i = river_tree.query([px, pz])
            if d < river_half[i] + clear:
                return True
            if road_tree is not None and road_tree.query([px, pz])[0] < 30.0 + clear:
                return True
            for rw in runways:
                rx, rz = rw["centre"]
                if math.hypot(px - rx, pz - rz) < rw["length"] * 0.5 + 400.0:
                    return True
            return False

        def street(points, code):
            pts = hw._resample(np.array(points), False, 10.0)
            ys = height(pts[:, 0], pts[:, 1]) + 0.08
            good = []
            for (px, pz), py in zip(pts, ys):
                if keep_out(px, pz, 2.0):
                    if len(good) >= 2:
                        roads.append([code, good])
                    good = []
                    continue
                good.append([round(float(px), 2), round(float(py), 2), round(float(pz), 2)])
            if len(good) >= 2:
                roads.append([code, good])

        # Streets every `block` metres each way, out to the town's edge.
        for k in range(-count, count + 1):
            reach = math.sqrt(max(radius * radius - (k * block) ** 2, 0.0))
            if reach < block:
                continue
            code = 2 if k == 0 else 5
            street([(cx + k * block, cz - reach), (cx + k * block, cz + reach)], code)
            street([(cx - reach, cz + k * block), (cx + reach, cz + k * block)], code)
        # Lots in each block.
        for i in range(-count, count):
            for j in range(-count, count):
                bx0 = cx + i * block
                bz0 = cz + j * block
                mid = (bx0 + block * 0.5, bz0 + block * 0.5)
                from_centre = math.hypot(mid[0] - cx, mid[1] - cz) / radius
                if from_centre > 0.98:
                    continue
                downtown = from_centre < 0.22
                # Thinner out toward the edge.
                if not downtown and rng.random() < from_centre ** 2 * 0.6:
                    continue
                if downtown:
                    lots = [(8.0, 8.0, block - 16.0, 34.0), (8.0, block - 42.0, block - 16.0, 34.0)]
                    for lx, lz, lw, ll in lots:
                        pieces = int(rng.integers(2, 4))
                        for p in range(pieces):
                            px0 = bx0 + lx + p * lw / pieces
                            corners = [np.array(v) for v in ((px0 + 1, bz0 + lz), (px0 + lw / pieces - 1, bz0 + lz),
                                                             (px0 + lw / pieces - 1, bz0 + lz + ll), (px0 + 1, bz0 + lz + ll))]
                            add_lot(buildings, corners, keep_out, rng, storeys=int(rng.integers(2, 5)),
                                    kind=str(rng.choice(["commercial", "retail", "office", "apartments"])))
                    continue
                # Houses along both sides facing the streets.
                for side in (0, 1):
                    for slot in range(5):
                        hx = bx0 + 12.0 + slot * 20.0 + rng.uniform(-1.5, 1.5)
                        hz = bz0 + (12.0 if side == 0 else block - 26.0) + rng.uniform(-1.0, 1.0)
                        w = rng.uniform(9.0, 13.0)
                        l = rng.uniform(9.0, 12.0)
                        corners = [np.array(v) for v in ((hx, hz), (hx + w, hz), (hx + w, hz + l), (hx, hz + l))]
                        kind = "house"
                        storeys = 1 if rng.random() < 0.6 else 2
                        if rng.random() < 0.03:
                            kind = str(rng.choice(["school", "church"]))
                            corners = [np.array(v) for v in ((hx, hz), (hx + 30, hz), (hx + 30, hz + 20), (hx, hz + 20))]
                            storeys = 2
                        add_lot(buildings, corners, keep_out, rng, storeys=storeys, kind=kind)
        print("  %s: town of %.1f km radius" % (name, radius / 1000.0))
    return buildings, roads, names


def add_lot(buildings, corners, keep_out, rng, storeys, kind):
    pts = np.array(corners)
    mid = pts.mean(axis=0)
    if keep_out(mid[0], mid[1], 12.0):
        return
    ground = height(pts[:, 0], pts[:, 1])
    if ground.max() - ground.min() > 4.0:
        return
    base = float(ground.min()) - 0.3
    top = float(ground.max()) + storeys * 3.0 + rng.uniform(0.0, 0.8)
    buildings.append(building_entry(corners, base, top, int(rng.integers(0, 8)), kind))


# --- US 93 north -------------------------------------------------------------------

def bake_highway(rivers):
    path = os.path.join(OUT, "highways.json")
    data = json.load(open(path))
    data["highways"] = [h for h in data["highways"] if h["name"] != "US 93 north"]
    for h in data["highways"]:
        h["junctions"] = [j for j in h.get("junctions", []) if j.get("road") != 2]
        h["signs"] = [s for s in h.get("signs", []) if "KALISPELL" not in s.get("text", "")]
        h["gaps"] = [g for g in h.get("gaps", []) if not (isinstance(g, list) and len(g) == 3)]
    loop = data["highways"][0]
    loop_pts = np.array([[p[0], p[2]] for p in loop["points"]])
    loop_y = np.array([p[1] for p in loop["points"]])
    n = len(loop_pts)
    somers = np.array(to_game(*SOMERS))
    j = int(np.argmin(np.hypot(*(loop_pts - somers).T)))
    tangent = hw._tangents(loop_pts, True)[j]
    right = np.array([-tangent[1], tangent[0]])
    first = np.array(to_game(*US93[0]))
    side = 1.0 if np.dot(right, first - loop_pts[j]) > 0.0 else -1.0
    outward = right * side
    loop_half = float(loop["half"])
    end = loop_pts[j] + outward * loop_half
    approach = end + outward * 300.0
    control = np.array([to_game(lon, lat) for lon, lat in US93] + [tuple(approach), tuple(end)])
    road = hw._round_corners(control, False, US93_MIN_RADIUS, sigma=6.0, fixed=6)
    m = len(road)
    step = float(np.mean(np.hypot(*np.diff(road, axis=0).T)))

    river_pts = np.vstack([np.array(r["points"])[:, [0, 2]] for r in rivers])
    river_y = np.concatenate([np.array(r["points"])[:, 1] for r in rivers])
    river_half = np.concatenate([np.full(len(r["points"]), r["width"] * 0.5) for r in rivers])
    from scipy.spatial import cKDTree
    river_tree = cKDTree(river_pts)

    def wet(xs, zs):
        d, i = river_tree.query(np.stack([np.ravel(xs), np.ravel(zs)], axis=1))
        return (d < river_half[i] + 8.0) | coarse_lake(np.ravel(xs), np.ravel(zs))

    floor = np.full(m, -1e9)
    d, i = river_tree.query(road)
    over = d < river_half[i] + 30.0
    floor[over] = river_y[i[over]] + 7.0
    base = BASE_LEVEL
    loop_road = loop_y[j] + base
    pins = {m - 1 - k: float(loop_road) for k in range(6)}
    hgt = lambda xs, zs: height(xs, zs) + base
    profile, under = hw._profile(road, False, hgt, wet, LAKE_Y + base, US93_GRADE, floor + base, pins=pins)
    flags = hw._bridge_flags(wet(road[:, 0], road[:, 1]), profile, under, False)
    flags[-8:] = False
    flags[:2] = False
    bridges = []
    for a, b in hw._runs(flags, False):
        dd, ii = river_tree.query(road[(a + b) // 2])
        bridges.append({"first": int(a), "last": int(b), "style": "beam", "name": "river bridge"})
    half = hw.half_width(US93_LANES)
    fine, fine_h, fine_bridge = hw._fine(road, profile - base, False, flags)
    for grid in (COARSE, FAR):
        water = np.zeros(grid.h.shape, dtype=bool)
        flat = half + grid.sp * 1.45
        hw.SKIRT = 60.0 if grid is FAR else 45.0
        hw.ASPHALT = ASPHALT
        # The loop's own levelled ground at the junction is left as it is.
        protect = None
        if grid is COARSE:
            protect = np.zeros(grid.h.shape, dtype=bool)
            rr, cc, _, _ = cells_near(grid, loop_pts[max(j - 8, 0):j + 9], loop_half + 30.0)
            protect[rr, cc] = True
        before = grid.kind.copy()
        hw._grade(grid, water, fine, fine_h, fine_bridge, flat, half, LAKE_Y, protect)
        if grid is FAR:
            changed = before != grid.kind
            grid.kind[changed] = ASPHALT
        else:
            # The lake map keeps its woods bits: only the low 3 bits change.
            changed = before != grid.kind
            grid.kind[changed] = (before[changed] & ~np.uint8(7)) | ASPHALT
    # Signs: on the loop, and on the way up.
    loop["junctions"].append({"at": j, "side": int(side), "half": half, "road": 2})
    loop["gaps"].append([(j - 5) % n, (j + 5) % n])
    turn = ("NEXT RIGHT", "NEXT LEFT") if side > 0 else ("NEXT LEFT", "NEXT RIGHT")
    loop["signs"].append({"at": (j - 60) % n, "way": 1, "text": "KALISPELL  WHITEFISH\n" + turn[0]})
    loop["signs"].append({"at": (j + 60) % n, "way": -1, "text": "KALISPELL  WHITEFISH\n" + turn[1]})
    k_kal = int(np.argmin(np.hypot(*(road - np.array(to_game(-114.313, 48.198))).T)))
    signs = [{"at": 10, "way": 1, "text": "KALISPELL\nLAKE LOOP"},
             {"at": max(k_kal - 80, 12), "way": -1, "text": "KALISPELL"},
             {"at": min(k_kal + 80, m - 30), "way": 1, "text": "KALISPELL"},
             {"at": m - 30, "way": -1, "text": "US 93 NORTH\nKALISPELL  WHITEFISH"}]
    data["highways"].append({
        "name": "US 93 north", "lanes": US93_LANES, "closed": False, "half": half, "step": round(step, 4),
        "points": [[round(float(x), 2), round(float(y - base), 2), round(float(z), 2)] for (x, z), y in zip(road, profile)],
        "bridges": bridges, "gaps": [], "junctions": [], "signs": signs,
    })
    with open(path, "w") as handle:
        json.dump(data, handle)
    grade = np.abs(np.diff(profile)) / step
    curve = hw._curvature(road, False)
    print("  US 93 north: %.1f km, steepest %.1f %%, tightest curve %.0f m, %d river bridges" % (
        (m - 1) * step / 1000.0, grade.max() * 100.0, 1.0 / max(curve.max(), 1e-9), len(bridges)))
    return fine, half


def sink_trees_on(fine, half):
    """Baked trees standing on the new road go out of sight (far under the
    ground), keeping their places in the file."""
    from scipy.spatial import cKDTree
    world = json.load(open(os.path.join(OUT, "world.json")))
    trees = np.fromfile(os.path.join(OUT, "trees.bin"), dtype="<f4").reshape(-1, 4)
    tree = cKDTree(fine)
    sunk = 0
    for cell in world["tree_cells"]:
        sx, sz, first, count = cell
        if count <= 0:
            continue
        mx, mz = (sx + 0.5) * CELL, (sz + 0.5) * CELL
        if tree.query([mx, mz])[0] > CELL:
            continue
        block = trees[first:first + count]
        d, _ = tree.query(np.stack([block[:, 0] + mx, block[:, 2] + mz], axis=1))
        on = (d < half + 8.0) & (block[:, 1] > -4000.0)
        block[on, 1] = -5000.0
        sunk += int(on.sum())
    trees.astype("<f4").tofile(os.path.join(OUT, "trees.bin"))
    print("  %d trees on US 93 taken away" % sunk)


# --- Woods ---------------------------------------------------------------------------

def bake_woods():
    """How wooded each far sample is (the high 5 bits of blue), by height
    above sea level and steepness: open farmland on the valley floor, thick
    forest up the slopes, thinning to the tree line at about 2,200 m, rock
    above it and on the steepest ground."""
    h = FAR.h + BASE_LEVEL
    gz, gx = np.gradient(FAR.h, FAR_SP)
    steep = np.hypot(gx, gz)
    rng = np.random.default_rng(1046)
    noise = ndimage.gaussian_filter(rng.random(FAR.h.shape).astype(np.float32), 6.0)
    noise = (noise - noise.mean()) / (noise.std() + 1e-6)
    fine_noise = ndimage.gaussian_filter(rng.random(FAR.h.shape).astype(np.float32), 1.5)
    fine_noise = (fine_noise - fine_noise.mean()) / (fine_noise.std() + 1e-6)
    line = 2200.0 + 90.0 * noise
    forest = smooth01((h - 960.0) / 160.0) * 0.75 + 0.2      # valley floor farmed, slopes wooded
    forest = forest + 0.12 * noise + 0.08 * fine_noise
    forest *= 1.0 - smooth01((h - (line - 250.0)) / 250.0)   # thinning to the tree line
    forest *= 1.0 - smooth01((steep - 0.75) / 0.4) * 0.8     # cliffs and scree
    forest = np.clip(forest, 0.0, 1.0)
    wooded = np.round(forest * 31.0).astype(np.uint8)
    natural = (FAR.kind & 7) == NATURAL
    FAR.kind[natural] = (wooded[natural] << 3) | NATURAL
    print("  woods: %.0f %% of the far land wooded, tree line about 2,200 m" % (
        100.0 * float((forest[natural] > 0.3).mean())))


def write_minimap(lake_water, rivers):
    sys.path.insert(0, HERE)
    import bake_far
    water = lake_water.copy()
    xs = FAR.x0 + np.arange(FAR.cols) * FAR.sp
    zs = FAR.z0 + np.arange(FAR.rows) * FAR.sp
    inside = COARSE.inside(xs[None, :] + 0 * zs[:, None], zs[:, None] + 0 * xs[None, :])
    fc = np.clip(np.round((xs - COARSE.x0) / COARSE.sp).astype(int), 0, COARSE.cols - 1)
    fr = np.clip(np.round((zs - COARSE.z0) / COARSE.sp).astype(int), 0, COARSE.rows - 1)
    water |= inside & ((COARSE.kind[fr[:, None], fc[None, :]] & 7) == WATER)
    for r in rivers:
        pts = np.array(r["points"])[:, [0, 2]]
        rr, cc, _, _ = cells_near(FAR, pts, max(r["width"] * 0.5, 40.0))
        water[rr, cc] = True
    far_in = ((xs[None, :] >= EDGE[0]) & (xs[None, :] <= EDGE[2])
              & (zs[:, None] >= EDGE[1]) & (zs[:, None] <= EDGE[3]))
    bake_far.write_minimap(FAR.h, water, far_in)


def match_seam(ramp=8):
    """Brings the lake map's outer rim back onto the far terrain where this
    bake changed one and not the other (US 93 where it leaves the lake map),
    so the two still meet with no step, over the last `ramp` samples."""
    rows, cols = COARSE.h.shape
    for i in range(ramp):
        w = (ramp - i) / ramp
        for kind, index in (("row", i), ("row", rows - 1 - i), ("col", i), ("col", cols - 1 - i)):
            if kind == "row":
                xs = COARSE.x0 + np.arange(cols) * COARSE.sp
                zs = np.full(cols, COARSE.z0 + index * COARSE.sp)
                line = COARSE.h[index, :]
            else:
                zs = COARSE.z0 + np.arange(rows) * COARSE.sp
                xs = np.full(rows, COARSE.x0 + index * COARSE.sp)
                line = COARSE.h[:, index]
            far = FAR.bilinear(xs, zs)
            gap = far - line
            moved = np.abs(gap) > 0.02
            line[moved] = line[moved] + gap[moved] * w


def main():
    print("Far land:")
    lakes, lake_water = bake_lakes()
    rivers = bake_rivers()
    buildings = []
    runways = bake_airports(buildings)
    fine, half = bake_highway(rivers)
    sink_trees_on(fine, half)
    town_buildings, roads, names = bake_towns(rivers, runways, fine)
    buildings.extend(town_buildings)
    # Lake water marks (after the grading, so nothing paves over a lake).
    FAR.kind[lake_water] = WATER
    bake_woods()
    write_minimap(lake_water, rivers)
    match_seam()
    print("  terrain_far.png: %d samples changed" % FAR.save())
    print("  terrain_coarse.png: %d samples changed" % COARSE.save())
    data = {"lakes": lakes, "rivers": rivers, "runways": runways, "buildings": buildings, "roads": roads,
            "town_names": names, "far_origin": [FAR.x0, FAR.z0], "far_spacing": FAR.sp}
    with open(os.path.join(OUT, "far_land.json"), "w") as handle:
        json.dump(data, handle, separators=(",", ":"))
    print("  far_land.json: %d lakes, %d rivers, %d airports, %d buildings, %d streets" % (
        len(lakes), len(rivers), len(runways), len(buildings), len(roads)))
    print("Done.")


if __name__ == "__main__":
    main()
