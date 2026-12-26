// SPDX-License-Identifier: MIT
// The tiles of the detail pack: NASA's full-resolution day and night maps of the Earth cut into 6 columns ×
// 3 rows of 60° × 60°. NASA's pixels are cut out, never resampled; before that the day map's pale stripe
// beside 180° gets the colour of the sea (day-picture.mjs) and the night map is converted to linear light.
// Column 0 begins at 180° W and the columns count eastward, row 0 begins at 90° N and the rows count
// southward; north is on top. A gutter around each tile holds the neighbouring tiles' pixels; it wraps at
// ±180° and repeats the edge row at the poles. package/contents/ui/detail.mjs reads the tiles under the same
// names and with the same gutters (docs/renderer.md "The detail window").
//
// A day tile is BC1. A night tile is BC3: its colour blocks are those of BC1 and hold the city lights, its alpha
// holds the water of the exact water map tools/water/water-2004.png, fitted to the night map's 13500 × 6750
// texels (fitWater of tools/water-map.mjs), so that read bilinearly and put through the step from WATER_FROM to
// WATER_FULL it is the share of water. The water is cut like the picture, gutters included.
//
// tools/build-detail-pack.sh runs it; it needs Node.js and ImageMagick and is deterministic. The sources are
// the files named in tools/earth-map-sources.json; they and the exact map must have been verified before.
//
// Usage: node tools/detail-tiles.mjs <sources-dir> <tiles-dir>
import { execFileSync } from "node:child_process";
import { closeSync, mkdirSync, openSync, readFileSync, readSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import {
    GL_COMPRESSED_RGBA_S3TC_DXT5_EXT, GL_COMPRESSED_SRGB_S3TC_DXT1_EXT, GL_RGB, bc3Ktx, encodeBc1,
} from "./bc1.mjs";
import { decodeDayPicture } from "./day-picture.mjs";
import { ktx1 } from "./sky/milkyway.mjs";
import { EXACT_HEIGHT, EXACT_WIDTH, encodeAlpha, fitWater, readExactWater } from "./water-map.mjs";

export const COLUMNS = 6;
export const ROWS = 3;

/** Decodes NASA's sRGB picture of the night into a file of raw RGB texels in linear light. */
function decodeNightPicture(picture, out) {
    execFileSync("magick", ["-limit", "memory", "8GiB", "-limit", "map", "16GiB", picture,
        "-colorspace", "RGB", "-depth", "8", "rgb:" + out], { stdio: "inherit" });
}

/**
 * The two maps: the gutter in texels, the KTX internal format, and the function that decodes NASA's picture into
 * a file of the values stored. The tiles in BC3 hold the water in alpha.
 */
export const MAPS = {
    day: { gutter: 4, format: GL_COMPRESSED_SRGB_S3TC_DXT1_EXT, decode: decodeDayPicture },
    night: { gutter: 3, format: GL_COMPRESSED_RGBA_S3TC_DXT5_EXT, decode: decodeNightPicture },
};

const holdsWater = (map) => MAPS[map].format === GL_COMPRESSED_RGBA_S3TC_DXT5_EXT;

/** The file of a tile: map "day" or "night", its column and its row. */
export function tileName(map, col, row) {
    return `${map}-${col}-${row}.ktx`;
}

/** The names of all 36 files: the day map, then the night map, each row by row. */
export function tileNames() {
    return Object.keys(MAPS).flatMap((map) => Array.from({ length: ROWS * COLUMNS },
        (_, i) => tileName(map, i % COLUMNS, Math.floor(i / COLUMNS))));
}

/** The map's rows { first, end } that a row of tiles needs, gutters included; height is the map's. */
export function rowsOf(row, height, gutter) {
    const core = height / ROWS;
    return { first: Math.max(0, row * core - gutter), end: Math.min(height, (row + 1) * core + gutter) };
}

/**
 * The pixels of one tile with its gutter, each of `bytes` bytes: 3 of a picture, 1 of the water. px holds the
 * map's rows from firstRow on, at least those of rowsOf(); width and height are the whole map's, with
 * width / 6 = height / 3 the tile's core.
 */
export function cutTile(px, firstRow, width, height, gutter, col, row, bytes = 3) {
    const core = width / COLUMNS, side = core + 2 * gutter;
    const tile = Buffer.alloc(side * side * bytes);
    for (let y = 0; y < side; y++) {
        const south = Math.max(0, Math.min(height - 1, row * core - gutter + y)) - firstRow;
        for (let x = 0; x < side;) {
            const east = (col * core - gutter + x + width) % width;
            const run = Math.min(side - x, width - east);
            const from = (south * width + east) * bytes;
            px.copy(tile, (y * side + x) * bytes, from, from + run * bytes);
            x += run;
        }
    }
    return tile;
}

/**
 * The KTX 1.1 file of a tile's pixels, one level: a day tile in sRGB BC1, a night tile in BC3 with the water,
 * one byte a pixel, in alpha.
 */
export function encodeTile(map, px, side, water) {
    if (holdsWater(map) !== Boolean(water))
        throw new Error(`a ${map} tile ${water ? "holds no" : "needs its"} water`);
    const colour = encodeBc1(px, side, side);
    return water ? bc3Ktx(side, side, colour, encodeAlpha(water, side, side))
        : ktx1(side, side, MAPS[map].format, GL_RGB, colour);
}

/** The exact water map fitted to width × width / 2 texels, one byte each. */
function waterBytes(width) {
    const values = fitWater(readExactWater(), EXACT_WIDTH, EXACT_HEIGHT, width), px = Buffer.alloc(values.length);
    for (let i = 0; i < px.length; i++)
        px[i] = Math.round(255 * values[i]);
    return px;
}

function readRows(file, width, { first, end }) {
    const px = Buffer.alloc((end - first) * width * 3);
    for (let done = 0; done < px.length;) {
        const n = readSync(file, px, done, px.length - done, first * width * 3 + done);
        if (n === 0)
            throw new Error("the decoded map is too short");
        done += n;
    }
    return px;
}

/** Writes the tiles of one map. The source is decoded once, into a file, and read row of tiles by row of tiles. */
function writeTiles(map, source, sourcesDir, tilesDir) {
    const { gutter, decode } = MAPS[map], { width, height } = source, core = width / COLUMNS;
    if (height / ROWS !== core || !Number.isInteger(core) || (core + 2 * gutter) % 4 !== 0)
        throw new Error(`${source.name}: ${width}x${height} does not divide into tiles`);
    const decoded = join(tilesDir, map + ".rgb");
    decode(join(sourcesDir, source.name), decoded);
    const water = holdsWater(map) ? waterBytes(width) : undefined;
    const file = openSync(decoded, "r");
    try {
        for (let row = 0; row < ROWS; row++) {
            const rows = rowsOf(row, height, gutter), px = readRows(file, width, rows);
            for (let col = 0; col < COLUMNS; col++) {
                const tile = cutTile(px, rows.first, width, height, gutter, col, row);
                const waterTile = water && cutTile(water, 0, width, height, gutter, col, row, 1);
                writeFileSync(join(tilesDir, tileName(map, col, row)), encodeTile(map, tile, core + 2 * gutter, waterTile));
            }
        }
    } finally {
        closeSync(file);
        rmSync(decoded);
    }
}

if (import.meta.main) {
    const [sourcesDir, tilesDir] = process.argv.slice(2);
    if (!tilesDir) {
        console.error("usage: node tools/detail-tiles.mjs <sources-dir> <tiles-dir>");
        process.exit(2);
    }
    const sources = JSON.parse(readFileSync(new URL("earth-map-sources.json", import.meta.url), "utf8"));
    mkdirSync(tilesDir, { recursive: true });
    for (const map of Object.keys(MAPS)) {
        const start = Date.now();
        writeTiles(map, sources[map], sourcesDir, tilesDir);
        console.log(`detail-tiles: ${ROWS * COLUMNS} ${map} tiles in ${((Date.now() - start) / 1000).toFixed(1)} s`);
    }
}
