// SPDX-License-Identifier: MIT
// Writes the fixture folders of the detail-window tests (tests/render/tst_detailtiles.qml and
// tests/pacing/tst_detailtiles.qml): generated colours, no NASA data. Each folder is laid out as a real
// one (package/contents/ui/detail.mjs; docs/renderer.md "The detail window"): 18 day tiles in sRGB BC1 and 18
// night tiles in BC3, all of 264×264 texels, gutters of 4 and 3 texels included, encoded with the
// tools of the shipped maps (tools/bc1.mjs, tools/water-map.mjs). The night tiles hold the city lights in linear light
// and in alpha the water, which is 0 everywhere, no water:
// - colours/: one colour a tile. Day: red 255 or 132 and green 0, 130 or 255 by the column, blue 0, 66 or 132
//   by the row; night (linear light): red 99 or 132, green 65, 97 or 130, blue 0, 66 or 132, all of which pass the
//   city lights' threshold;
// - grey/: day tiles of 132,130,132, night black; with base-grey.png, a base map of the same grey;
// - pattern/: one smooth pattern of longitude and latitude over all tiles, the gutters holding the
//   neighbours' texels, wrapped at ±180° and repeating the edge row at the poles; with pattern-day.png and
//   pattern-night.png, base maps of the same pattern;
// - water/, land/, deep/, dark/, forest/, snow/, ice/, white/, shallow/, lake/, blueice/, brown/ and redland/: day tiles of one
//   colour, night black, each with a base map of the same colour, base-<name>.png: clear blue water, bright land, deep ocean
//   (almost black, but blue), almost black without blue, dark land, bluish snow in shade, ice, dark enough that the
//   Sun's glint on it does not clip, snow in the Sun, and colours that are frequent in NASA's day map: shallow sea (the
//   Bahamas), a lake whose picture is dark green (Great Slave Lake), blue ice (Antarctica, 86° S), brown river water
//   (off the Amazon and in the Río de la Plata) and reddish desert;
// - half.png and little.png: relief and water maps (ordinary pictures, whose water is their blue) without relief that
//   hold one half and 0.19 of water everywhere, as along a coast;
// - coast/: in every day tile the western half in the colour of deep/ and the eastern half in that of forest/,
//   the border between two BC1 blocks, night black; with coast-mask.png, a relief and water map without relief
//   whose water ends in the same place in the column that begins at 0°, at 30° E, with texels of 2.5°;
// - tilted.png: a relief and water map with one steep slope everywhere and no water;
// - incomplete/: colours/ without night-0-2.ktx;
// - damaged/: colours/ with day-4-0.ktx cut off after 1000 bytes;
// - sizes/: colours/ with a night-4-0.ktx of 260×260 texels;
// - bc1night/: colours/ with night tiles in linear BC1, without water, which is no format of a pack
//   (tools/detail-pack-test.sh).
// BC1 holds every one of the single colours exactly. Deterministic: every run writes the same bytes.
//
// Usage: node tests/render/detail-fixtures.mjs <out-dir>
import { execFileSync } from "node:child_process";
import { copyFileSync, mkdirSync, rmSync, truncateSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { COLUMNS, DAY_GUTTER, NIGHT_GUTTER, ROWS, TILE_DEG, folderFiles, tileFile } from "../../package/contents/ui/detail.mjs";
import { GL_COMPRESSED_RGB_S3TC_DXT1_EXT, GL_COMPRESSED_SRGB_S3TC_DXT1_EXT, GL_RGB, bc3Ktx, encodeBc1 } from "../../tools/bc1.mjs";
import { ktx1 } from "../../tools/sky/milkyway.mjs";
import { encodeAlpha } from "../../tools/water-map.mjs";

const SIDE = 264;
const GUTTER = { day: DAY_GUTTER, night: NIGHT_GUTTER };

const outDir = process.argv[2];
if (!outDir) {
    console.error("usage: node tests/render/detail-fixtures.mjs <out-dir>");
    process.exit(2);
}

// The file of a tile's BC1 colour blocks.
function tileOf(map, blocks, side = SIDE) {
    return map === "day" ? ktx1(side, side, GL_COMPRESSED_SRGB_S3TC_DXT1_EXT, GL_RGB, blocks)
        : bc3Ktx(side, side, blocks, encodeAlpha(Buffer.alloc(side * side), side, side));
}

// The blocks of one colour: one encoded block, repeated.
function flatBlocks(colour, side = SIDE) {
    const block = encodeBc1(Buffer.concat(Array(16).fill(Buffer.from(colour))), 4, 4);
    return Buffer.alloc(side * side / 2, block);
}

const flatTile = (map, colour, side = SIDE) => tileOf(map, flatBlocks(colour, side), side);

function writeFolder(name, tile) {
    mkdirSync(join(outDir, name), { recursive: true });
    for (const map of ["day", "night"])
        for (let row = 0; row < ROWS; row++)
            for (let col = 0; col < COLUMNS; col++)
                writeFileSync(join(outDir, name, tileFile(map, col, row)), tile(map, col, row));
}

function writePicture(name, width, height, colour) {
    const px = Buffer.alloc(width * height * 3);
    for (let y = 0; y < height; y++)
        for (let x = 0; x < width; x++)
            px.set(colour(x, y), (y * width + x) * 3);
    execFileSync("magick", ["-size", `${width}x${height}`, "-depth", "8", "rgb:-", "-define", "png:exclude-chunks=all",
        "PNG24:" + join(outDir, name)], { input: px });
}

mkdirSync(outDir, { recursive: true });

// The normal leans to the east as far as the map can say, no water.
writePicture("tilted.png", 64, 32, () => [255, 128, 0]);
// No relief and one half or a little of water.
writePicture("half.png", 64, 32, () => [128, 128, 128]);
writePicture("little.png", 64, 32, () => [128, 128, 48]);

const flat = (day, night) => (map) => flatTile(map, map === "day" ? day : night);
const BLACK = [0, 0, 0], GREY = [132, 130, 132], WATER = [0, 65, 132], LAND = [132, 130, 66];
const DEEP = [0, 4, 16], FOREST = [24, 40, 8];
const BLUES = [0, 66, 132];

const colours = (map, col, row) => (map === "day"
    ? [[255, 132][col % 2], [0, 130, 255][col >> 1], BLUES[row]]
    : [[99, 132][col % 2], [65, 97, 130][col >> 1], BLUES[row]]);
writeFolder("colours", (map, col, row) => flatTile(map, colours(map, col, row)));
writeFolder("bc1night", (map, col, row) => (map === "day" ? flatTile(map, colours(map, col, row))
    : ktx1(SIDE, SIDE, GL_COMPRESSED_RGB_S3TC_DXT1_EXT, GL_RGB, flatBlocks(colours(map, col, row)))));

writeFolder("grey", flat(GREY, BLACK));
writePicture("base-grey.png", 64, 32, () => GREY);
for (const [name, colour] of Object.entries({ water: WATER, land: LAND, deep: DEEP, dark: [0, 8, 0], forest: FOREST,
    snow: [90, 105, 123], ice: [189, 190, 189], white: [255, 255, 255], shallow: [25, 73, 132], lake: [8, 28, 16], blueice: [99, 150, 197],
    brown: [115, 89, 49], redland: [165, 113, 66] })) {
    writeFolder(name, flat(colour, BLACK));
    writePicture(`base-${name}.png`, 64, 32, () => colour);
}

const halves = Buffer.alloc(SIDE * SIDE * 3);
for (let i = 0; i < SIDE * SIDE; i++)
    halves.set(i % SIDE < SIDE / 2 ? DEEP : FOREST, i * 3);
const coast = { day: tileOf("day", encodeBc1(halves, SIDE, SIDE)), night: flatTile("night", BLACK) };
writeFolder("coast", (map) => coast[map]);
writePicture("coast-mask.png", 144, 72, (x) => [128, 128, x < 84 ? 255 : 0]);

// The pattern at a longitude and latitude in degrees: 18 waves round a circle of latitude and, over them, as
// many from pole to pole and on. Its colours lie on one line, so that BC1 can follow it. The night map's values
// keep every city light above the shader's threshold and below full brightness.
function pattern(map, lon, lat) {
    const wave = (Math.sin(lon * 18 * Math.PI / 180) + Math.sin(lat * 18 * Math.PI / 180)) / 2;
    return (map === "day" ? [140 + 100 * wave, 140 + 100 * wave, 40] : [78 + 46 * wave, 78 + 46 * wave, 58]).map(Math.round);
}

writeFolder("pattern", (map, col, row) => {
    const gutter = GUTTER[map], core = SIDE - 2 * gutter, step = TILE_DEG / core;
    const px = Buffer.alloc(SIDE * SIDE * 3);
    for (let y = 0; y < SIDE; y++) {
        const south = Math.max(0, Math.min(ROWS * core - 1, row * core + y - gutter));
        for (let x = 0; x < SIDE; x++) {
            const east = (col * core + x - gutter + COLUMNS * core) % (COLUMNS * core);
            px.set(pattern(map, (east + 0.5) * step - 180, 90 - (south + 0.5) * step), (y * SIDE + x) * 3);
        }
    }
    return tileOf(map, encodeBc1(px, SIDE, SIDE));
});
for (const map of ["day", "night"]) {
    const width = COLUMNS * (SIDE - 2 * GUTTER.day);
    writePicture(`pattern-${map}.png`, width, width / 2, (x, y) => pattern(map, (x + 0.5) * 360 / width - 180, 90 - (y + 0.5) * 360 / width));
}

for (const name of ["incomplete", "damaged", "sizes"]) {
    mkdirSync(join(outDir, name), { recursive: true });
    for (const file of folderFiles())
        copyFileSync(join(outDir, "colours", file), join(outDir, name, file));
}
rmSync(join(outDir, "incomplete", tileFile("night", 0, 2)));
truncateSync(join(outDir, "damaged", tileFile("day", 4, 0)), 1000);
writeFileSync(join(outDir, "sizes", tileFile("night", 4, 0)), flatTile("night", [99, 130, 0], 260));
