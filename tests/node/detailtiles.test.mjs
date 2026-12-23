// SPDX-License-Identifier: MIT
// The cutting and encoding of the detail pack's tiles (tools/detail-tiles.mjs), on a generated map of 240×120
// pixels, cut into cores of 40 pixels, whose pixels say where they are: red the column, green the row.
import { test } from "node:test";
import assert from "node:assert/strict";
import { COLUMNS, ROWS, MAPS, cutTile, encodeTile, rowsOf, tileNames } from "../../tools/detail-tiles.mjs";
import { DAY_GUTTER, NIGHT_GUTTER, folderFiles } from "../../package/contents/ui/detail.mjs";
import { decodeBc1, readKtxHeader } from "./sky-files.mjs";

const WIDTH = 240, HEIGHT = 120, CORE = 40, GUTTER = 4, SIDE = CORE + 2 * GUTTER;

const map = Buffer.alloc(WIDTH * HEIGHT * 3);
for (let y = 0; y < HEIGHT; y++)
    for (let x = 0; x < WIDTH; x++)
        map.set([x, y, 77], (y * WIDTH + x) * 3);

// The tile as the build cuts it, from the rows that rowsOf() names alone.
function tileOf(col, row, gutter = GUTTER) {
    const { first, end } = rowsOf(row, HEIGHT, gutter);
    return cutTile(map.subarray(first * WIDTH * 3, end * WIDTH * 3), first, WIDTH, HEIGHT, gutter, col, row);
}

// The map's column and row that the tile's pixel at x, y shows.
const at = (tile, x, y) => [...tile.subarray((y * SIDE + x) * 3, (y * SIDE + x) * 3 + 2)];

const tiles = Array.from({ length: ROWS * COLUMNS }, (_, i) => ({ col: i % COLUMNS, row: Math.floor(i / COLUMNS) }));

test("every core pixel is the map's pixel at its longitude and latitude", () => {
    const degrees = 360 / WIDTH;
    for (const { col, row } of tiles) {
        const tile = tileOf(col, row);
        assert.equal(tile.length, SIDE * SIDE * 3);
        for (let y = 0; y < CORE; y++) {
            for (let x = 0; x < CORE; x++) {
                const lon = -180 + 60 * col + (x + 0.5) * degrees, lat = 90 - 60 * row - (y + 0.5) * degrees;
                const expected = [Math.floor((lon + 180) / degrees), Math.floor((90 - lat) / degrees)];
                assert.deepEqual(at(tile, GUTTER + x, GUTTER + y), expected, `tile ${col}-${row}, pixel ${x}, ${y}`);
            }
        }
    }
});

test("the gutter wraps at ±180°", () => {
    for (let row = 0; row < ROWS; row++) {
        const west = tileOf(0, row), east = tileOf(COLUMNS - 1, row);
        for (let x = 0; x < GUTTER; x++) {
            assert.deepEqual(at(west, x, GUTTER), [WIDTH - GUTTER + x, row * CORE]);
            assert.deepEqual(at(east, GUTTER + CORE + x, GUTTER), [x, row * CORE]);
        }
    }
});

test("the gutter repeats the edge row at the poles", () => {
    for (let col = 0; col < COLUMNS; col++) {
        const north = tileOf(col, 0), south = tileOf(col, ROWS - 1);
        for (let y = 0; y < GUTTER; y++) {
            assert.deepEqual(at(north, GUTTER, y), [col * CORE, 0]);
            assert.deepEqual(at(south, GUTTER, GUTTER + CORE + y), [col * CORE, HEIGHT - 1]);
        }
    }
});

test("an inner gutter holds the neighbours' pixels, corners included", () => {
    const tile = tileOf(2, 1);
    for (let y = 0; y < SIDE; y++)
        for (let x = 0; x < SIDE; x++)
            assert.deepEqual(at(tile, x, y), [2 * CORE - GUTTER + x, CORE - GUTTER + y]);
});

test("the files have the names and the gutters that the renderer reads", () => {
    assert.deepEqual(tileNames().toSorted(), folderFiles().toSorted());
    assert.equal(MAPS.day.gutter, DAY_GUTTER);
    assert.equal(MAPS.night.gutter, NIGHT_GUTTER);
});

for (const [name, format] of [["day", 0x8c4c], ["night", 0x83f0]]) {
    test(`an encoded ${name} tile is a BC1 picture of the pixels cut`, () => {
        const tile = tileOf(3, 1), file = encodeTile(name, tile, SIDE), header = readKtxHeader(file);
        assert.equal(header.glInternalFormat, format);
        assert.equal(header.glBaseInternalFormat, 0x1907);
        assert.deepEqual([header.pixelWidth, header.pixelHeight, header.numberOfMipmapLevels], [SIDE, SIDE, 1]);
        assert.equal(header.imageSize, SIDE * SIDE / 2);
        assert.equal(file.length, 68 + SIDE * SIDE / 2);
        // A block of this map spans 3 steps of red and of green; its four colours lie on one line.
        const decoded = decodeBc1(file.subarray(68), SIDE, SIDE);
        tile.forEach((v, i) => assert.ok(Math.abs(decoded[i] - v) <= 6, `byte ${i}: ${decoded[i]} for ${v}`));
    });
}
