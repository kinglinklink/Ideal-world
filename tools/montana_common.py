"""Shared helpers for the Montana map (Build 97): where things go in the game,
and the elevation tiles.

Placement. The game's map is flat. Round Flathead Lake it is map_common's
flat map: metres east and south of a point near Wild Horse Island, with east
and west distances measured at the lake's latitude. Over the whole state that
squeezes east-west distances a little in the south (2.4 % at Helena, 6 % at
the Wyoming line) while north-south distances stay true.

Round Helena the game should be true to the metre, so there the placement
bends: within HELENA_TRUE of Helena it is a flat map measured at Helena itself
(true in every direction to a few parts in ten thousand), and from there out to
HELENA_BLEND it eases back into the lake's flat map. The easing spreads the
2.4 % over 27 km of open country, where nothing can see it; everything else
(the lake, the highways, the towns round it) stays exactly where it was.

game_point(lon, lat) gives the game's map position (x east, z south, metres
from the corner of the build pad); lonlat(x, z) is the way back.

Elevation: the same Terrain Tiles on AWS Open Data as fetch_terrain.py
(Terrarium, from USGS 3DEP 1/3 arc-second over Montana, public domain),
downloaded into tools/terrain_cache/.
"""

import io
import math
import os
import sys
import time
import urllib.request

import numpy as np
from PIL import Image
from scipy import ndimage

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import map_common   # noqa: E402

Image.MAX_IMAGE_PIXELS = None
ROOT = os.path.dirname(HERE)
CACHE = os.path.join(HERE, "terrain_cache")
TILE_URL = "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png"
R = map_common.EARTH_RADIUS
PAD_REF = np.array([-477.0, -781.0])

# Montana's bounding box, degrees (the state line, with the 49th parallel).
MT_WEST, MT_EAST, MT_SOUTH, MT_NORTH = -116.0500, -104.0396, 44.3582, 49.0011

# The middle of the true-to-scale area: between downtown Helena and East Helena.
HELENA_LON, HELENA_LAT = -111.975, 46.600
HELENA_TRUE = 20000.0     # metres: true to scale within this of the middle
HELENA_BLEND = 47000.0    # metres: back on the lake's flat map from here out


def _base(lon, lat):
    x, z = map_common.to_local(lon, lat)
    return np.asarray(x, dtype=np.float64), np.asarray(z, dtype=np.float64)


_HX, _HZ = [float(v) for v in _base(HELENA_LON, HELENA_LAT)]


def _weight(x, z):
    r = np.hypot(x - _HX, z - _HZ)
    t = np.clip((HELENA_BLEND - r) / (HELENA_BLEND - HELENA_TRUE), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def ref_point(lon, lat):
    """map_common's reference frame (before the pad shift), with Helena's bend."""
    lon = np.asarray(lon, dtype=np.float64)
    lat = np.asarray(lat, dtype=np.float64)
    bx, bz = _base(lon, lat)
    # Helena's own flat map: true along every parallel and along its meridian.
    tx = _HX + R * np.cos(np.radians(lat)) * np.radians(lon - HELENA_LON)
    tz = bz
    w = _weight(bx, bz)
    return bx + w * (tx - bx), bz + w * (tz - bz)


def game_point(lon, lat):
    x, z = ref_point(lon, lat)
    return x - PAD_REF[0], z - PAD_REF[1]


def lonlat(x, z):
    """The way back from game map positions to degrees (a few steps of
    Newton's method on the bend, exact to well under a millimetre)."""
    gx = np.asarray(x, dtype=np.float64) + PAD_REF[0]
    gz = np.asarray(z, dtype=np.float64) + PAD_REF[1]
    lon, lat = map_common.to_lonlat(gx, gz)
    lon = np.array(lon, dtype=np.float64)
    lat = np.array(lat, dtype=np.float64)
    kx = R * math.cos(math.radians(map_common.REF_LAT)) * math.pi / 180.0
    kz = R * math.pi / 180.0
    for _ in range(6):
        px, pz = ref_point(lon, lat)
        # The bend only changes x, and mostly by how far east: scale the
        # correction by the local east-west stretch.
        e = 1e-4
        px2, _ = ref_point(lon + e, lat)
        dxdlon = (px2 - px) / e
        lon = lon - (px - gx) / np.where(np.abs(dxdlon) > 1.0, dxdlon, kx)
        lat = lat + (pz - gz) / kz
    return lon, lat


# --- Elevation tiles ----------------------------------------------------------

def _tile_xy(lon, lat, zoom):
    n = 2.0 ** zoom
    tx = (lon + 180.0) / 360.0 * n
    lat_r = math.radians(lat)
    ty = (1.0 - math.log(math.tan(lat_r) + 1.0 / math.cos(lat_r)) / math.pi) / 2.0 * n
    return tx, ty


def fetch_tile(z, x, y):
    path = os.path.join(CACHE, str(z), str(x), "%d.png" % y)
    if not os.path.exists(path):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        url = TILE_URL.format(z=z, x=x, y=y)
        for attempt in range(5):
            try:
                with urllib.request.urlopen(url, timeout=60) as reply:
                    data = reply.read()
                break
            except Exception:
                if attempt == 4:
                    raise
                time.sleep(2 + attempt * 3)
        with open(path + ".part", "wb") as out:
            out.write(data)
        os.replace(path + ".part", path)
    rgb = np.asarray(Image.open(path).convert("RGB")).astype(np.float64)
    return rgb[:, :, 0] * 256.0 + rgb[:, :, 1] + rgb[:, :, 2] / 256.0 - 32768.0


class Mosaic:
    """Elevation tiles stitched over an area: heights in metres above sea
    level, sampled bilinearly at any longitude and latitude."""

    def __init__(self, west, east, south, north, zoom):
        from concurrent.futures import ThreadPoolExecutor
        self.zoom = zoom
        x0, y0 = _tile_xy(west, north, zoom)
        x1, y1 = _tile_xy(east, south, zoom)
        self.tx0, self.ty0 = int(math.floor(x0)), int(math.floor(y0))
        self.tx1, self.ty1 = int(math.floor(x1)), int(math.floor(y1))
        cols = self.tx1 - self.tx0 + 1
        rows = self.ty1 - self.ty0 + 1
        self.h = np.zeros((rows * 256, cols * 256), dtype=np.float32)
        jobs = [(tx, ty) for ty in range(self.ty0, self.ty1 + 1) for tx in range(self.tx0, self.tx1 + 1)]

        def one(job):
            tx, ty = job
            return job, fetch_tile(zoom, tx, ty)

        with ThreadPoolExecutor(12) as pool:
            for (tx, ty), tile in pool.map(one, jobs):
                r = (ty - self.ty0) * 256
                c = (tx - self.tx0) * 256
                self.h[r:r + 256, c:c + 256] = tile
        print("  elevation z%d: %d tiles, %d x %d pixels" % (zoom, len(jobs), self.h.shape[1], self.h.shape[0]))

    def pixels(self, lon, lat):
        n = 2.0 ** self.zoom
        tx = (np.asarray(lon) + 180.0) / 360.0 * n
        lat_r = np.radians(np.asarray(lat))
        ty = (1.0 - np.log(np.tan(lat_r) + 1.0 / np.cos(lat_r)) / math.pi) / 2.0 * n
        return (tx - self.tx0) * 256.0 - 0.5, (ty - self.ty0) * 256.0 - 0.5

    def sample(self, lon, lat, order=1):
        col, row = self.pixels(lon, lat)
        shape = np.shape(col)
        out = ndimage.map_coordinates(self.h, [np.ravel(row), np.ravel(col)], order=order, mode="nearest")
        return out.reshape(shape)


def grid_lonlat(x0, z0, spacing, cols, rows):
    xs = x0 + np.arange(cols) * spacing
    zs = z0 + np.arange(rows) * spacing
    gx, gz = np.meshgrid(xs, zs)
    return lonlat(gx, gz)
