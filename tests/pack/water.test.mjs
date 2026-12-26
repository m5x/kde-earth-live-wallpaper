// SPDX-License-Identifier: MIT
// The water of the detail pack's night tiles at known places, read as a shader reads it: the alpha bilinearly
// inside one tile, its gutter included, then the step from 0.25 to 0.75.
//
// It reads the tiles of a built pack, so it is not part of the gate. tools/check-detail-pack.sh runs it:
//
//     EARTHLIVE_DETAIL_TILES=<tiles-dir> node --test tests/pack/water.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { COLUMNS, NIGHT_GUTTER, ROWS, TILE_DEG, tileFile } from "../../package/contents/ui/detail.mjs";
import { decodeAlpha, readKtxHeader } from "../node/sky-files.mjs";
import { BOXES, PLACES, assertWater, bilinear, boxMean, kind, step } from "../node/water-places.mjs";

const dir = process.env.EARTHLIVE_DETAIL_TILES;
assert.ok(dir, "EARTHLIVE_DETAIL_TILES does not name the folder of a built pack's tiles; tools/check-detail-pack.sh sets it");

/** The water of each night tile, { side, core, water }, by "column-row", decoded when it is first read. */
const decoded = new Map();
function nightTile(col, row) {
    const key = `${col}-${row}`;
    if (!decoded.has(key)) {
        const file = readFileSync(join(dir, tileFile("night", col, row))), { pixelWidth: side, dataOffset } = readKtxHeader(file);
        decoded.set(key, { side, core: side - 2 * NIGHT_GUTTER, water: decodeAlpha(file.subarray(dataOffset), side, side, 16) });
    }
    return decoded.get(key);
}

/** The share of water that a shader draws from one tile at a place in it or in its gutter, degrees north and east. */
function waterIn(col, row, lat, lon) {
    const { side, core, water } = nightTile(col, row);
    const x = (lon + 180 - TILE_DEG * col) / TILE_DEG * core + NIGHT_GUTTER, y = (90 - lat - TILE_DEG * row) / TILE_DEG * core + NIGHT_GUTTER;
    return step(bilinear((i, j) => water[j * side + i] / 255, side, side, x / side, y / side));
}

const columnOf = (lon) => Math.floor((lon + 180) / TILE_DEG), rowOf = (lat) => Math.floor((90 - lat) / TILE_DEG);

for (const place of PLACES) {
    test(`the night tiles are ${kind(place)} at ${place.name}`, () => {
        assertWater(waterIn(columnOf(place.lon), rowOf(place.lat), place.lat, place.lon), place);
    });
}

/** The water of all tiles as one map of the Earth, 0 to 1, without the gutters. */
function texel(x, y) {
    const { side, core, water } = nightTile(Math.floor(x / (width / COLUMNS)), Math.floor(y / (width / 2 / ROWS)));
    return water[(y % core + NIGHT_GUTTER) * side + x % core + NIGHT_GUTTER] / 255;
}
const width = COLUMNS * nightTile(0, 0).core;

for (const box of BOXES)
    test(`the night tiles are ${kind(box)} in the box of ${box.name}`, () => assertWater(boxMean(texel, width, box), box));

// Places 0.03° to both sides of a tile's edge, which both tiles hold: one in its core, one in its gutter.
const BESIDE = 0.03;
for (const { name, lat, lon, ...bound } of [
    { name: "the Bering Sea at 180°", lat: 60, lon: 180, least: 0.98 },
    { name: "Chukotka at 180°", lat: 68.3, lon: 180, most: 0.02 },
    { name: "the Bohai Sea at 120° E", lat: 38.7, lon: 120, least: 0.98 },
    { name: "Manchuria at 120° E", lat: 50, lon: 120, most: 0.02 },
    { name: "the Gulf of Mexico at 30° N", lat: 30, lon: -87, least: 0.98 },
    { name: "the Sahara at 30° N", lat: 30, lon: 10, most: 0.02 },
]) {
    test(`the night tiles on both sides of the edge are ${kind(bound)} at ${name}`, () => {
        const betweenRows = lat === 30, col = columnOf(lon - BESIDE), row = rowOf(lat + BESIDE);
        for (const side of [-BESIDE, BESIDE]) {
            const at = betweenRows ? [lat + side, lon] : [lat, lon + side];
            assertWater(waterIn(col, row, ...at), bound);
            if (betweenRows)
                assertWater(waterIn(col, row + 1, ...at), bound);
            else
                assertWater(waterIn((col + 1) % COLUMNS, row, at[0], at[1] - (col + 1 === COLUMNS ? 360 : 0)), bound);
        }
    });
}
