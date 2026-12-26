// SPDX-License-Identifier: MIT
// The cutting and encoding of the detail pack's tiles (tools/detail-tiles.mjs), on a generated map of 240×120
// pixels, cut into cores of 40 pixels, whose pixels say where they are: red the column, green the row. The night
// tiles with their water come from maps of 252×126 pixels, cut into cores of 42.
import { test } from "node:test";
import assert from "node:assert/strict";
import { COLUMNS, ROWS, MAPS, cutTile, encodeTile, rowsOf, tileNames } from "../../tools/detail-tiles.mjs";
import { encodeBc1 } from "../../tools/bc1.mjs";
import { DAY_GUTTER, NIGHT_GUTTER, folderFiles } from "../../package/contents/ui/detail.mjs";
import { decodeAlpha, decodeBc1, readKtxHeader } from "./sky-files.mjs";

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

test("an encoded day tile is a BC1 picture of the pixels cut", () => {
    const tile = tileOf(3, 1), file = encodeTile("day", tile, SIDE), header = readKtxHeader(file);
    assert.equal(header.glInternalFormat, 0x8c4c);
    assert.equal(header.glBaseInternalFormat, 0x1907);
    assert.deepEqual([header.pixelWidth, header.pixelHeight, header.numberOfMipmapLevels], [SIDE, SIDE, 1]);
    assert.equal(header.imageSize, SIDE * SIDE / 2);
    assert.equal(file.length, 68 + SIDE * SIDE / 2);
    assert.deepEqual(file.subarray(68), encodeBc1(tile, SIDE, SIDE));
    // A block of this map spans 3 steps of red and of green; its four colours lie on one line.
    const decoded = decodeBc1(file.subarray(68), SIDE, SIDE);
    tile.forEach((v, i) => assert.ok(Math.abs(decoded[i] - v) <= 6, `byte ${i}: ${decoded[i]} for ${v}`));
});

// --- The water of the night tiles ----------------------------------------------------------------

// The gutter of the pack's night tiles. As there, the core is no multiple of 4, so two tiles divide the pixels
// that they share into different blocks.
const NIGHT = { width: 252, height: 126, core: 42, gutter: NIGHT_GUTTER, side: 42 + 2 * NIGHT_GUTTER };

/** A map of NIGHT's size, the bytes of value(x, y) at each pixel. */
const nightMap = (value) => Buffer.from(Array.from({ length: NIGHT.width * NIGHT.height },
    (_, i) => value(i % NIGHT.width, Math.floor(i / NIGHT.width))).flat());

/** One tile of such a map with one byte a pixel, or three. */
const cutNight = (map, col, row, bytes = 1) => cutTile(map, 0, NIGHT.width, NIGHT.height, NIGHT.gutter, col, row, bytes);

test("a night tile's water is that of its place, over the gutters, ±180° and the poles", () => {
    // Two maps say the column and the row, since a byte cannot hold both.
    const columns = nightMap((x) => x), rows = nightMap((x, y) => y);
    for (const { col, row } of tiles) {
        const xs = cutNight(columns, col, row), ys = cutNight(rows, col, row);
        assert.equal(xs.length, NIGHT.side ** 2);
        for (let y = 0; y < NIGHT.side; y++) {
            for (let x = 0; x < NIGHT.side; x++) {
                // West of column 0 lies the map's east edge, east of column 5 its west edge; the edge rows go on over the poles.
                const east = (col * NIGHT.core + x - NIGHT.gutter + NIGHT.width) % NIGHT.width;
                const south = Math.max(0, Math.min(NIGHT.height - 1, row * NIGHT.core + y - NIGHT.gutter));
                const i = y * NIGHT.side + x;
                assert.deepEqual([xs[i], ys[i]], [east, south], `tile ${col}-${row}, pixel ${x}, ${y}`);
            }
        }
    }
});

const lights = nightMap((x, y) => [x, y, 77]);
/** The night tile of a column and row as the build encodes it. */
const nightTile = (water, col, row) => encodeTile("night", cutNight(lights, col, row, 3), NIGHT.side, cutNight(water, col, row));
/** The water of an encoded night tile, 0 to 255. */
const waterOf = (file) => decodeAlpha(file.subarray(68), NIGHT.side, NIGHT.side, 16);
/** The colour blocks of an encoded night tile. */
function colourOf(file) {
    const blocks = file.subarray(68);
    return Buffer.concat(Array.from({ length: blocks.length / 16 }, (_, i) => blocks.subarray(16 * i + 8, 16 * i + 16)));
}

// Three waves round the Earth and one and a half from pole to pole, so that the water rises and falls across ±180°
// and across every inner edge.
const waves = nightMap((x, y) => Math.round(128 + 60 * Math.sin(2 * Math.PI * (3 * x + 10) / NIGHT.width)
    + 60 * Math.sin(3 * Math.PI * (y + 7) / NIGHT.height)));

test("encoded night tiles agree about the water that they share", () => {
    const water = new Map(tiles.map(({ col, row }) => [`${col}-${row}`, waterOf(nightTile(waves, col, row))]));
    for (const { col, row } of tiles) {
        const here = water.get(`${col}-${row}`), east = water.get(`${(col + 1) % COLUMNS}-${row}`), south = water.get(`${col}-${row + 1}`);
        for (let along = 0; along < NIGHT.side; along++) {
            // Both gutters at an edge: the last pixels of one core and the first of the next.
            for (let across = 0; across < 2 * NIGHT.gutter; across++) {
                const [a, b] = [here[along * NIGHT.side + NIGHT.core + across], east[along * NIGHT.side + across]];
                assert.ok(Math.abs(a - b) <= 4, `${col}-${row} and the tile to the east, ${across}, ${along}: ${a} and ${b}`);
                if (south) {
                    const [c, d] = [here[(NIGHT.core + across) * NIGHT.side + along], south[across * NIGHT.side + along]];
                    assert.ok(Math.abs(c - d) <= 4, `${col}-${row} and the tile to the south, ${along}, ${across}: ${c} and ${d}`);
                }
            }
        }
    }
});

test("an encoded night tile is a BC3 picture with the water in alpha", () => {
    const file = nightTile(waves, 3, 1), header = readKtxHeader(file);
    assert.equal(header.glInternalFormat, 0x83f3);
    assert.equal(header.glBaseInternalFormat, 0x1908);
    assert.deepEqual([header.pixelWidth, header.pixelHeight, header.numberOfMipmapLevels], [NIGHT.side, NIGHT.side, 1]);
    assert.equal(header.imageSize, NIGHT.side ** 2);
    assert.equal(file.length, 68 + NIGHT.side ** 2);
    const decoded = waterOf(file);
    cutNight(waves, 3, 1).forEach((v, i) => assert.ok(Math.abs(decoded[i] - v) <= 4, `pixel ${i}: ${decoded[i]} for ${v}`));
});

test("the city lights of a night tile are the BC1 blocks of its picture, whatever the water", () => {
    const blocks = encodeBc1(cutNight(lights, 3, 1, 3), NIGHT.side, NIGHT.side);
    for (const water of [waves, nightMap(() => 0), nightMap((x) => (x % 2) * 255)])
        assert.deepEqual(colourOf(nightTile(water, 3, 1)), blocks);
});

test("a night tile without water and a day tile with it are refused", () => {
    assert.throws(() => encodeTile("night", tileOf(3, 1), SIDE), /water/);
    assert.throws(() => encodeTile("day", tileOf(3, 1), SIDE, Buffer.alloc(SIDE * SIDE)), /water/);
});
