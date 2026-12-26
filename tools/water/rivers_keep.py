# SPDX-License-Identifier: MIT
"""Step 2 of the exact water map: which waters count, and their share of every texel of the exact map.

Kept are the connected waters of at least WATER_KM2, and pieces of at least RIVER_PIECE_KM2 that come within
RIVER_REACH_KM of a river line of Natural Earth: at 250 m a braided river falls apart into pieces that are too
small to count alone.

Input:  <intermediate>/water-fine.npy of mod.py, and <sources>/ne_10m_rivers_lake_centerlines.geojson.
Output: <intermediate>/water-kept.npy, 21600×10800 bytes, the share of a texel that is kept water, 255 = all.

The labels of the waters take 15 GB of memory, the mask beside them 3.7 GB.
"""
import numpy as np
from numba import njit, prange
from osgeo import gdal, ogr
from scipy import ndimage

from lib import FINE, FINE_HEIGHT, HEIGHT, INTERMEDIATE, KM_PER_DEGREE, LATITUDE, SOURCES, WIDTH, report_memory

WATER_KM2 = 50
RIVER_PIECE_KM2 = 3
RIVER_REACH_KM = 4

TEXEL_KM = 1.853           # the height of a texel of the exact map
REACH_ROWS = 2             # RIVER_REACH_KM in texels to the north and to the south
BAND = 300                 # rows that share one width of the reach in longitude
WIDEST_REACH = 31          # texels; the reach widens towards the poles up to here
SMALLEST_COSINE = .15      # of the latitude, for the same reason

gdal.UseExceptions()


@njit
def label_areas(labels, row_area, count):
    """The km² of every label."""
    areas = np.zeros(count + 1)
    for y in range(labels.shape[0]):
        for x in range(labels.shape[1]):
            if labels[y, x]:
                areas[labels[y, x]] += row_area[y]
    return areas


@njit
def labels_near(labels, near, count):
    """1 for every label with a texel where near, on the grid of the exact map, is set."""
    touched = np.zeros(count + 1, np.uint8)
    for y in range(labels.shape[0]):
        for x in range(labels.shape[1]):
            if near[y >> 2, x >> 2] and labels[y, x]:
                touched[labels[y, x]] = 1
    return touched


@njit(parallel=True)
def kept_share(labels, keep, share):
    """The share of every texel of the exact map whose 4×4 texels of the source belong to a kept label."""
    for y in prange(share.shape[0]):
        for x in range(share.shape[1]):
            kept = 0
            for j in range(FINE):
                for i in range(FINE):
                    kept += keep[labels[FINE * y + j, FINE * x + i]]
            share[y, x] = int(round(kept * 255 / 16))


def river_lines():
    """1 in every texel of the exact map that a river line of Natural Earth touches."""
    lines = ogr.Open(f"{SOURCES}/ne_10m_rivers_lake_centerlines.geojson")
    raster = gdal.GetDriverByName("MEM").Create("", WIDTH, HEIGHT, 1, gdal.GDT_Byte)
    raster.SetGeoTransform((-180, 1 / 60, 0, 90, 0, -1 / 60))
    gdal.RasterizeLayer(raster, [1], lines.GetLayer(0), burn_values=[1], options=["ALL_TOUCHED=TRUE"])
    return raster.ReadAsArray()


def widen(lines):
    """The river lines widened by RIVER_REACH_KM, in longitude by more texels towards the poles."""
    near = np.zeros_like(lines)
    for y in range(0, HEIGHT, BAND):
        rows = slice(max(0, y - 4), min(HEIGHT, y + BAND + 4))
        cosine = max(SMALLEST_COSINE, np.cos(np.radians(LATITUDE[min(HEIGHT - 1, y + BAND // 2)])))
        columns = 2 * int(np.ceil(RIVER_REACH_KM / TEXEL_KM / cosine)) + 1
        size = (2 * REACH_ROWS + 1, min(columns, WIDEST_REACH))
        band = ndimage.maximum_filter(lines[rows], size=size, mode=("nearest", "wrap"))
        near[y:y + BAND] = band[y - rows.start:y - rows.start + BAND]
    return near


# The connected waters; texels that touch at a corner belong together.
fine = np.array(np.load(f"{INTERMEDIATE}/water-fine.npy", mmap_mode="r"))
labels = np.empty(fine.shape, np.int32)
count = ndimage.label(fine, np.ones((3, 3)), output=labels)
del fine

fine_latitude = 90 - (np.arange(FINE_HEIGHT) + .5) / (60 * FINE)
fine_area = (KM_PER_DEGREE / (60 * FINE)) ** 2 * np.cos(np.radians(fine_latitude))
areas = label_areas(labels, fine_area, count)

# A water that crosses 180° has two labels, one at each edge of the map, so its area is not known: it stays.
west, east = labels[:, 0], labels[:, -1]
crossing = (west > 0) & (east > 0)
for label in set(west[crossing].tolist()) | set(east[crossing].tolist()):
    areas[label] = 1e6

at_river = labels_near(labels, widen(river_lines()), count)
keep = (areas >= WATER_KM2) | ((at_river == 1) & (areas >= RIVER_PIECE_KM2))
keep[0] = False   # label 0 is land
pieces = keep & (areas < WATER_KM2)
print(f"rivers_keep: {int(keep.sum())} waters kept, {int(pieces.sum())} of them pieces of rivers below "
      f"{WATER_KM2} km² with {areas[pieces].sum():.0f} km² together")

share = np.empty((HEIGHT, WIDTH), np.uint8)
kept_share(labels, keep, share)
np.save(f"{INTERMEDIATE}/water-kept.npy", share)
report_memory("rivers_keep")
