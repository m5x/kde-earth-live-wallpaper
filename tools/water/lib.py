# SPDX-License-Identifier: MIT
"""What the three steps of the exact water map share: the folders, the grid, the colours of NASA's picture.

Used by mod.py, rivers_keep.py and target.py, which tools/build-water-map.sh runs in this order in the flake's
shell `.#water-map`, from the root of the repository.

The bytes of the map depend on the order and on the data types of the arithmetic, here and in the three steps:
a float32 that becomes a float64, or two terms added in another order, can move a value to the next grey level.
"""
import resource

import numpy as np
from numba import njit, prange

SOURCES = ".scratch/water-map/sources"            # the verified sources, tools/water/sources.sha256
INTERMEDIATE = ".scratch/water-map/intermediate"  # what one step leaves for the next

# The grid of the exact map: texels of 1/60°, row 0 at 90° N, column 0 at 180° W.
WIDTH, HEIGHT = 21600, 10800
LATITUDE = 90 - (np.arange(HEIGHT) + .5) / 60    # of the centre of each row, degrees
KM_PER_DEGREE = 111.195
AREA = ((KM_PER_DEGREE / 60) ** 2 * np.cos(np.radians(LATITUDE))).astype(np.float64)  # km² of a texel, by row

# The grid of the source: texels of 1/240°, 4×4 of them in one of the exact map.
FINE = 4
FINE_WIDTH, FINE_HEIGHT = FINE * WIDTH, FINE * HEIGHT

# NASA's picture as tiles: 6×3 of 3600×3600 texels, each with 4 texels of its neighbours around it.
TILE_COLUMNS, TILE_ROWS, TILE, TILE_BORDER = 6, 3, 3600, 4

# The linear light of an sRGB byte.
LINEAR = np.array(
    [c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in np.arange(256) / 255], dtype=np.float32
)


def smoothstep(start, end, x):
    t = np.clip((x - start) / (end - start), 0, 1)
    return t * t * (3 - 2 * t)


def box(south, north, west, east):
    """The rows and columns of the exact map whose centres lie in a box, degrees north and east."""

    def first(degrees):
        return int(np.ceil(degrees * 60 - .5 - 1e-6))

    rows = slice(max(0, first(90 - north)), min(HEIGHT, first(90 - south)))
    columns = slice(max(0, first(west + 180)), min(WIDTH, first(east + 180)))
    return rows, columns


@njit(parallel=True, cache=True)
def decode_bc1(blocks, width, height):
    """The RGB bytes of BC1 blocks, with the rounding of the colours between the two ends that the map rests on."""
    pixels = np.empty((height, width, 3), np.uint8)
    blocks_wide = width // 4
    for block_y in prange(height // 4):
        palette = np.empty((4, 3), np.int32)
        for block_x in range(blocks_wide):
            o = (block_y * blocks_wide + block_x) * 8
            c0 = int(blocks[o]) | int(blocks[o + 1]) << 8
            c1 = int(blocks[o + 2]) | int(blocks[o + 3]) << 8
            for i, c in ((0, c0), (1, c1)):
                red, green, blue = c >> 11, (c >> 5) & 63, c & 31
                palette[i, 0] = (red << 3) | (red >> 2)
                palette[i, 1] = (green << 2) | (green >> 4)
                palette[i, 2] = (blue << 3) | (blue >> 2)
            for j in range(3):
                if c0 > c1:
                    palette[2, j] = (2 * palette[0, j] + palette[1, j] + 1) // 3
                    palette[3, j] = (palette[0, j] + 2 * palette[1, j] + 1) // 3
                else:
                    palette[2, j] = (palette[0, j] + palette[1, j]) >> 1
                    palette[3, j] = 0
            for y in range(4):
                bits = blocks[o + 4 + y]
                for x in range(4):
                    step = (bits >> (2 * x)) & 3
                    for j in range(3):
                        pixels[block_y * 4 + y, block_x * 4 + x, j] = palette[step, j]
    return pixels


def read_ktx(path):
    """The RGB bytes of a KTX 1.1 file with one BC1 image."""
    data = np.fromfile(path, np.uint8)

    def field(offset):
        return int(np.frombuffer(data[offset:offset + 4].tobytes(), "<u4")[0])

    width, height, key_value_bytes = field(36), field(40), field(60)
    return decode_bc1(data[68 + key_value_bytes:], width, height)


def read_picture():
    """NASA's picture of October 2004 on the grid of the exact map, sRGB bytes, from the detail pack's day tiles."""
    picture = np.empty((HEIGHT, WIDTH, 3), np.uint8)
    inner = slice(TILE_BORDER, -TILE_BORDER)
    for row in range(TILE_ROWS):
        for column in range(TILE_COLUMNS):
            tile = read_ktx(f"{SOURCES}/day-tiles/day-{column}-{row}.ktx")
            picture[row * TILE:(row + 1) * TILE, column * TILE:(column + 1) * TILE] = tile[inner, inner]
    return picture


def report_memory(step):
    """Prints the largest amount of memory the running step has held."""
    peak = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss * 1024 / 1e9
    print(f"{step}: at most {peak:.1f} GB of memory", flush=True)
