// SPDX-License-Identifier: MIT
// The ground of the detail pack's day tiles beside 180° in the Arctic, where NASA's picture has a pale stripe: the
// colour of the sea, read as a shader reads it, bilinearly inside one tile, its gutter included.
//
// It reads the tiles of a built pack, so it is not part of the gate. tools/check-detail-pack.sh runs it:
//
//     EARTHLIVE_DETAIL_TILES=<tiles-dir> node --test tests/pack/ground.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { COLUMNS, DAY_GUTTER, TILE_DEG, tileFile } from "../../package/contents/ui/detail.mjs";
import { GROUND, assertSameSea, colourAt } from "../node/ground-places.mjs";
import { bc1Texel, readKtxHeader } from "../node/sky-files.mjs";

const dir = process.env.EARTHLIVE_DETAIL_TILES;
assert.ok(dir, "EARTHLIVE_DETAIL_TILES does not name the folder of a built pack's tiles; tools/check-detail-pack.sh sets it");

/** The first and the last day tile of the northern row, { side, blocks }: they meet at 180°. */
const tiles = new Map([0, COLUMNS - 1].map((col) => {
    const file = readFileSync(join(dir, tileFile("day", col, 0))), { pixelWidth: side, dataOffset } = readKtxHeader(file);
    return [col, { side, blocks: file.subarray(dataOffset) }];
}));

/** The colour of the ground from one tile at a place in it or in its gutter, degrees north and east. */
function groundIn(col, lat, lon) {
    const { side, blocks } = tiles.get(col), core = side - 2 * DAY_GUTTER;
    const x = (lon + 180 - TILE_DEG * col) / TILE_DEG * core + DAY_GUTTER, y = (90 - lat) / TILE_DEG * core + DAY_GUTTER;
    return colourAt((i, j) => bc1Texel(blocks, side, i, j), side, side, x / side, y / side);
}

const last = COLUMNS - 1;
for (const { name, lat, lon, sea } of GROUND) {
    test(`the day tiles have one colour of sea at ${name}`, () => {
        assertSameSea(groundIn(last, lat, lon), groundIn(sea < 0 ? 0 : last, lat, sea));
    });
    if (sea < 0)
        test(`the last day tile and its gutter have one colour of sea at ${name}`, () => {
            assertSameSea(groundIn(last, lat, lon), groundIn(last, lat, sea + 360));
        });
}
