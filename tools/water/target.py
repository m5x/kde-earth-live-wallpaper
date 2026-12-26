# SPDX-License-Identifier: MIT
"""Step 3 of the exact water map: the waters that count, corrected by the picture the user sees.

The land-water mask holds waters that NASA's picture of October 2004 shows as dry ground, and leaves out some
that the picture shows as water. The picture decides:

- a texel that is bright in the picture is not water (salt, sand, ice);
- a texel that is blue in the picture is water where the mask has water close by;
- south of 60° S the picture alone decides, because the mask counts the ice shelves as water: blue is water
  north of 79° S, in patches of at least 10 km²;
- in the listed PLACES the colour of the picture removes the ground that the first rule leaves;
- last, a strip of at most SEAM_KM beside 180° with water on both sides is water.

Input:  <intermediate>/water-kept.npy of rivers_keep.py, and the detail pack's day tiles in <sources>/day-tiles/.
Output: the file named on the command line, the exact map: 21600×10800 grey values of 8 bits, each the share of
        1/60° that is water, 255 = all of it.
"""
import sys

import numpy as np
from PIL import Image
from scipy import ndimage

from lib import (AREA, HEIGHT, INTERMEDIATE, KM_PER_DEGREE, LATITUDE, LINEAR, WIDTH, box, read_picture, report_memory,
                 smoothstep)

# The brightness of the picture, linear light, over which a texel stops being water.
BRIGHT_FROM, BRIGHT_FULL = .2, .35
# "Close by": within 2 texels of a grid of 1/15°, each of which stands for 4×4 texels of the exact map.
NEAR_STEP, NEAR_SIZE = 4, 5
# The far south.
SOUTH = -60                # degrees; south of it the picture alone decides
SOUTH_END = -79            # degrees; south of it there is no water
SOUTH_KM2 = 10             # single blue texels on ice are shade
SOUTH_WATER = .4           # the share from which a texel belongs to a patch

# The sources end at 180° and have gaps in the sea just west of it: the picture a pale stripe north of 83.6° N, which
# the brightness takes for ice, the mask missing texels, most of them from 56° to 60° S. A strip of a row there of at
# most this width on the ground, in km, with water on both sides is water. The gaps are up to 1.2 km wide; the
# narrowest land that ends at 180° with water across it, on Fiji, is 5.3 km.
SEAM_KM = 2

# Places where the source is wrong or the picture shows dry ground: name, south, north, west, east in degrees,
# and what is land there. "any": every texel that does not look like water in the picture. "dry": of these only
# the ones that are not greener than red, because muddy, green or olive water lies in the same box and stays.
PLACES = [
    # The mask has the shores of a fuller lake; the picture shows dry ground inside them.
    ("Aral Sea", 43.3, 46.9, 58, 62, "dry"),
    # The picture shows the northern pool and the ground between the pools without open water. The open water of
    # the southern pool is outside the two boxes and stays.
    ("Lake Chad, northern pool", 13.55, 14.4, 13, 14.2, "any"),
    ("Lake Chad, between the pools", 13.2, 13.5, 13, 13.88, "any"),
    # Salt flats that are flooded for a part of the year; the picture shows them dry.
    ("Rann of Kutch", 23.85, 24.8, 68.2, 71.5, "dry"),
    ("Little Rann of Kutch", 23.15, 23.72, 70, 71.7, "dry"),
    # Salt lakes without permanent water, Lake Eyre among them; the picture shows their salt and clay.
    ("Salt lakes of Australia", -33.5, -20, 115.5, 141, "dry"),
    ("Lake MacLeod", -24.9, -23.5, 113.4, 114.2, "dry"),
    # Small islands of the South Sandwich Islands, which are sea in the mask.
    ("Southern Thule", -59.65, -59.35, -27.5, -26.9, "any"),
    ("Visokoi Island", -56.8, -56.6, -27.4, -27, "any"),
    ("Zavodovski Island", -56.4, -56.2, -27.7, -27.4, "any"),
]


def light(pixels):
    """Red, green and blue of sRGB bytes in linear light."""
    return (LINEAR[pixels[..., channel]] for channel in range(3))


def brightness(red, green, blue):
    return .3 * red + .5 * green + .2 * blue


def blueness(pixels, sea):
    """How much sRGB bytes look like water, 0 to 1, by their colour and their darkness. sea = 1 is the test for
    the open sea, which also takes a paler blue; it must be a float32, or the arithmetic changes to float64."""
    red, blue = LINEAR[pixels[..., 0]], LINEAR[pixels[..., 2]]
    lifted = blue * (1 + .5 * sea)
    blue_share = (lifted - red + .006 * np.minimum(1, 2 * sea)) / (lifted + red + .006)
    return smoothstep(.4, .7, blue_share) * (1 - smoothstep(.06, .1, red))


def water_colour(pixels):
    """Which sRGB bytes look like water, in the listed places."""
    red, green, blue = light(pixels)
    blue_share = (blue - red + .006) / (blue + red + .006)
    return smoothstep(.4, .7, blue_share) * (1 - smoothstep(.3, .5, brightness(red, green, blue))) > .5


def km2(water, rows):
    return float((water * AREA[rows][:, None]).sum())


picture = read_picture()
kept = np.load(f"{INTERMEDIATE}/water-kept.npy", mmap_mode="r")

near = ndimage.maximum_filter(kept[::NEAR_STEP, ::NEAR_STEP], size=NEAR_SIZE, mode=("nearest", "wrap"))
near = np.repeat(np.repeat(near, NEAR_STEP, 0), NEAR_STEP, 1) > 0

# In bands of rows, which only saves memory.
water = np.zeros((HEIGHT, WIDTH), np.float32)
BAND = 600
for y in range(0, HEIGHT, BAND):
    rows = slice(y, y + BAND)
    pixels = picture[rows]
    dark = 1 - smoothstep(BRIGHT_FROM, BRIGHT_FULL, brightness(*light(pixels)))
    band = np.maximum(kept[rows].astype(np.float32) / 255 * dark, blueness(pixels, np.float32(0)) * near[rows])
    south = LATITUDE[rows] < SOUTH
    band[south] = (blueness(pixels, np.float32(1)) * (LATITUDE[rows][:, None] > SOUTH_END))[south]
    water[rows] = band

# The far south: only patches of at least SOUTH_KM2, with the texels around them.
first = (90 - SOUTH) * 60
patches, count = ndimage.label(water[first:] > SOUTH_WATER, np.ones((3, 3)))
areas = ndimage.sum_labels(np.repeat(AREA[first:, None], WIDTH, 1), patches, np.arange(count + 1))
areas[0] = 0   # label 0 is what belongs to no patch
water[first:] *= ndimage.maximum_filter((areas >= SOUTH_KM2)[patches], size=3)

for name, south, north, west, east, land_test in PLACES:
    place = box(south, north, west, east)
    pixels = picture[place]
    land = ~water_colour(pixels)
    if land_test == "dry":
        land &= pixels[..., 0] >= pixels[..., 1]
    before = km2(water[place], place[0])
    water[place] = np.where(land, 0, water[place])
    print(f"target: {name:30s} {before:7.0f} km² of water in the box before, {km2(water[place], place[0]):7.0f} after")

grey = np.rint(water * 255).astype(np.uint8)

# The seam at 180°. The strip of a row is its run of texels below 255 that ends at the last column. The texel before
# the run and the row's first column, which follows the last one on the globe, must be all water.
texel_km = KM_PER_DEGREE / 60 * np.cos(np.radians(LATITUDE))
rows = closed = 0
for y in np.flatnonzero((grey[:, 0] == 255) & (grey[:, -1] < 255)):
    strip = int(np.argmax(grey[y, ::-1] == 255))   # never 0: the first column is 255 and the last one is not
    if strip * texel_km[y] <= SEAM_KM:
        grey[y, WIDTH - strip:] = 255
        closed += strip
        rows += 1
print(f"target: {closed} texels beside 180° in {rows} rows made water")

Image.fromarray(grey).save(sys.argv[1], optimize=True)
report_memory("target")
