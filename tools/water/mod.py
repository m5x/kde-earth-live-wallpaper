# SPDX-License-Identifier: MIT
"""Step 1 of the exact water map: the 32 pieces of NASA's land-water mask MOD44W of 2004 become one map.

Input:  <sources>/gibs/mod44w-2004-<column>-<row>.png, 45°×45° each, opaque where the mask is water.
Output: <intermediate>/water-fine.npy, 86400×43200 bytes of 1/240°, 1 where the mask is water.
"""
import numpy as np
from PIL import Image

from lib import FINE_HEIGHT, FINE_WIDTH, INTERMEDIATE, SOURCES, report_memory

COLUMNS, ROWS, PIECE = 8, 4, 10800

Image.MAX_IMAGE_PIXELS = None   # Pillow takes a picture of this size for an attack

fine = np.lib.format.open_memmap(f"{INTERMEDIATE}/water-fine.npy", "w+", np.uint8, (FINE_HEIGHT, FINE_WIDTH))
for row in range(ROWS):
    for column in range(COLUMNS):
        piece = Image.open(f"{SOURCES}/gibs/mod44w-2004-{column}-{row}.png")
        alpha = np.asarray(piece.convert("RGBA"))[:, :, 3]
        if not set(np.unique(alpha).tolist()) <= {0, 255}:
            raise SystemExit(f"piece {column}-{row} has half transparent pixels")
        fine[row * PIECE:(row + 1) * PIECE, column * PIECE:(column + 1) * PIECE] = alpha > 127
fine.flush()
report_memory("mod")
