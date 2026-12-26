// SPDX-License-Identifier: MIT
// Writes the fixture folders of the detail-window tests (tests/render/tst_detailtiles.qml and
// tests/pacing/tst_detailtiles.qml): generated colours, no NASA data. Each folder is laid out as a real
// one (package/contents/ui/detail.mjs; docs/renderer.md "The detail window"): 18 day tiles in sRGB BC1 and 18
// night tiles in BC3, all of 264×264 texels, gutters of 4 and 3 texels included, encoded with the
// tools of the shipped maps (tools/bc1.mjs, tools/water-map.mjs). The night tiles hold the city lights in linear light
// and in alpha the water. In these folders it is 0 everywhere, no water:
// - colours/: one colour a tile. Day: red 255 or 132 and green 0, 130 or 255 by the column, blue 0, 66 or 132
//   by the row; night (linear light): red 99 or 132, green 65, 97 or 130, blue 0, 66 or 132, all of which pass the
//   city lights' threshold;
// - grey/: day tiles of 132,130,132, night black; with base-grey.png, a base map of the same grey;
// - pattern/: one smooth pattern of longitude and latitude over all tiles, the gutters holding the
//   neighbours' texels, wrapped at ±180° and repeating the edge row at the poles; with pattern-day.png and
//   pattern-night.png, base maps of the same pattern.
// In these it is the water of the maps that tests/render/tst_detailtiles.qml draws beside the tiles:
// - <colour>-<water>/: day tiles of one colour, night black. The water is the same everywhere: sea 255, land 0, half
//   128, little 48. With base-<colour>.png, a base map of the colour. The colours: water, land, deep, dark, forest, snow,
//   ice, white, shallow, lake, blueice, brown, redland, sand, salt and rock: clear blue water, bright land, deep ocean
//   (almost black, but blue), almost black without blue, dark land, bluish snow in shade, ice, dark enough that the
//   Sun's glint on it does not clip, snow in the Sun, and colours that are frequent in NASA's day map: shallow sea (the
//   Bahamas), a lake whose picture is dark green (Great Slave Lake), blue ice (Antarctica, 86° S), brown river water
//   (off the Amazon and in the Río de la Plata), reddish desert, pale sand, salt (the Salar de Uyuni) and dark
//   rock;
// - coast/: in every day tile the western half in the colour of deep and the eastern half in that of forest,
//   the border between two BC1 blocks, night black; with coast-mask.png, a relief and water map without relief
//   whose water ends in the same place in the column that begins at 0°, at 30° E, with texels of 2.5°. The tiles' water
//   is that map's, read bilinearly at their texels, gutters included;
// - snowy-coast/: the same with the western half in the colour of water and the eastern half snow in the Sun, whose
//   picture alone is base-snowfield.png;
// - only with the map banks.ktx given: brown-banks/ and water-banks/, day tiles of one colour, night black, and dusk/,
//   brown by day with the lights of pattern/ by night, all with that map's water, read in the same way. banks.png is a
//   relief and water map without relief, 1548 texels wide, that holds exactly the water that the encoded tiles hold, at the
//   same places: where a blue coast begins, a step of the encoding is a visible part of the glint.
// Further files:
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
// Usage: node tests/render/detail-fixtures.mjs <out-dir> [<banks.ktx>]
//   banks.ktx is the map of tests/render/water-fixtures.mjs.
import { execFileSync } from "node:child_process";
import { copyFileSync, linkSync, mkdirSync, readFileSync, rmSync, truncateSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { COLUMNS, DAY_GUTTER, NIGHT_GUTTER, ROWS, TILE_DEG, folderFiles, tileFile } from "../../package/contents/ui/detail.mjs";
import { GL_COMPRESSED_RGB_S3TC_DXT1_EXT, GL_COMPRESSED_SRGB_S3TC_DXT1_EXT, GL_RGB, bc3Ktx, encodeBc1 } from "../../tools/bc1.mjs";
import { ktx1 } from "../../tools/sky/milkyway.mjs";
import { encodeAlpha } from "../../tools/water-map.mjs";
import { decodeAlpha, readKtxHeader } from "../node/sky-files.mjs";

const SIDE = 264;
const GUTTER = { day: DAY_GUTTER, night: NIGHT_GUTTER };

const [outDir, banksMap] = process.argv.slice(2);
if (!outDir) {
    console.error("usage: node tests/render/detail-fixtures.mjs <out-dir> [<banks.ktx>]");
    process.exit(2);
}

// The alpha blocks of the same water everywhere.
const evenWater = (value, side = SIDE) => encodeAlpha(Buffer.alloc(side * side, value), side, side);
const NO_WATER = evenWater(0);

// The file of a tile's BC1 colour blocks, a night tile's with alpha blocks.
function tileOf(map, blocks, side = SIDE, alpha = NO_WATER) {
    return map === "day" ? ktx1(side, side, GL_COMPRESSED_SRGB_S3TC_DXT1_EXT, GL_RGB, blocks) : bc3Ktx(side, side, blocks, alpha);
}

// The blocks of one colour: one encoded block, repeated.
function flatBlocks(colour, side = SIDE) {
    const block = encodeBc1(Buffer.concat(Array(16).fill(Buffer.from(colour))), 4, 4);
    return Buffer.alloc(side * side / 2, block);
}

const flatTile = (map, colour, side = SIDE) => tileOf(map, flatBlocks(colour, side), side, evenWater(0, side));

// Where a file's bytes have been written already: the next file of the same bytes is a link to that one.
const written = new Map();

function writeFolder(name, tile) {
    rmSync(join(outDir, name), { recursive: true, force: true });
    mkdirSync(join(outDir, name), { recursive: true });
    for (const map of ["day", "night"]) {
        for (let row = 0; row < ROWS; row++) {
            for (let col = 0; col < COLUMNS; col++) {
                const file = join(outDir, name, tileFile(map, col, row)), bytes = tile(map, col, row);
                if (written.has(bytes)) {
                    linkSync(written.get(bytes), file);
                } else {
                    writeFileSync(file, bytes);
                    written.set(bytes, file);
                }
            }
        }
    }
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

// The place of a tile's texel in degrees: east of 180° W, not wrapped, and north, repeated beyond the poles.
function placeOf(map, col, row, x, y) {
    const gutter = GUTTER[map], core = SIDE - 2 * gutter, step = TILE_DEG / core;
    const south = Math.max(0, Math.min(ROWS * core - 1, row * core + y - gutter));
    return [(col * core + x - gutter + 0.5) * step, 90 - (south + 0.5) * step];
}

// The alpha blocks of a night tile with the water of a map of w × w / 2 bytes, read bilinearly at every texel: wrapped
// at ±180°, the edge row repeated at the poles.
function mapWater(map, w, col, row) {
    const h = w / 2, px = Buffer.alloc(SIDE * SIDE);
    const at = (i, j) => map[Math.max(0, Math.min(h - 1, j)) * w + (i + w) % w];
    for (let y = 0; y < SIDE; y++) {
        for (let x = 0; x < SIDE; x++) {
            const [east, north] = placeOf("night", col, row, x, y);
            const u = (east / 360 * w + w) % w - 0.5, v = (90 - north) / 360 * w - 0.5;
            const i = Math.floor(u), j = Math.floor(v), fu = u - i, fv = v - j;
            px[y * SIDE + x] = Math.round((at(i, j) * (1 - fu) + at(i + 1, j) * fu) * (1 - fv) + (at(i, j + 1) * (1 - fu) + at(i + 1, j + 1) * fu) * fv);
        }
    }
    return encodeAlpha(px, SIDE, SIDE);
}

const BLACK = [0, 0, 0], GREY = [132, 130, 132], WATER = [0, 65, 132], LAND = [132, 130, 66];
const DEEP = [0, 4, 16], FOREST = [24, 40, 8];
const BLUES = [0, 66, 132];

const colours = (map, col, row) => (map === "day"
    ? [[255, 132][col % 2], [0, 130, 255][col >> 1], BLUES[row]]
    : [[99, 132][col % 2], [65, 97, 130][col >> 1], BLUES[row]]);
writeFolder("colours", (map, col, row) => flatTile(map, colours(map, col, row)));
writeFolder("bc1night", (map, col, row) => (map === "day" ? flatTile(map, colours(map, col, row))
    : ktx1(SIDE, SIDE, GL_COMPRESSED_RGB_S3TC_DXT1_EXT, GL_RGB, flatBlocks(colours(map, col, row)))));

const night = flatTile("night", BLACK), grey = flatTile("day", GREY);
writeFolder("grey", (map) => (map === "day" ? grey : night));
writePicture("base-grey.png", 64, 32, () => GREY);
// The colours of the folders of one colour, and the waters that each comes with.
const COLOURS = { water: WATER, land: LAND, deep: DEEP, dark: [0, 8, 0], forest: FOREST,
    snow: [90, 105, 123], ice: [189, 190, 189], white: [255, 255, 255], shallow: [25, 73, 132], lake: [8, 28, 16], blueice: [99, 150, 197],
    brown: [115, 89, 49], redland: [165, 113, 66], sand: [222, 186, 132], salt: [222, 219, 214], rock: [49, 49, 49], snowfield: [222, 231, 231] };
const WATERS = { sea: 255, land: 0, half: 128, little: 48 };
const evenNight = Object.fromEntries(Object.entries(WATERS).map(([name, value]) => [name,
    value === 0 ? night : tileOf("night", flatBlocks(BLACK), SIDE, evenWater(value))]));
const flatDay = Object.fromEntries(Object.entries(COLOURS).map(([name, colour]) => [name, flatTile("day", colour)]));
for (const [colour, waters] of Object.entries({ water: ["sea", "land", "little"], land: ["sea", "land"], deep: ["sea"], dark: ["sea", "land", "half"],
    forest: ["sea", "land", "half", "little"], snow: ["sea", "land"], ice: ["sea", "land", "half"], white: ["sea"], shallow: ["sea"], lake: ["sea"],
    blueice: ["sea", "land"], brown: ["sea", "land", "half", "little"], redland: ["land"],
    sand: ["sea", "land", "half"], salt: ["land"], rock: ["half"], snowfield: [] })) {
    for (const water of waters)
        writeFolder(`${colour}-${water}`, (map) => (map === "day" ? flatDay[colour] : evenNight[water]));
    writePicture(`base-${colour}.png`, 64, 32, () => COLOURS[colour]);
}

// A day tile with its western half in one colour and its eastern half in another.
function halvesTile(west, east) {
    const px = Buffer.alloc(SIDE * SIDE * 3);
    for (let i = 0; i < SIDE * SIDE; i++)
        px.set(i % SIDE < SIDE / 2 ? west : east, i * 3);
    return tileOf("day", encodeBc1(px, SIDE, SIDE));
}
const coastDay = halvesTile(DEEP, FOREST), snowyDay = halvesTile(WATER, COLOURS.snowfield);
const coastWater = Buffer.from(Array.from({ length: 144 * 72 }, (_, i) => (i % 144 < 84 ? 255 : 0)));
const coastNight = Array.from({ length: COLUMNS }, (_, col) => tileOf("night", flatBlocks(BLACK), SIDE, mapWater(coastWater, 144, col, 0)));
writeFolder("coast", (map, col) => (map === "day" ? coastDay : coastNight[col]));
writeFolder("snowy-coast", (map, col) => (map === "day" ? snowyDay : coastNight[col]));
writePicture("coast-mask.png", 144, 72, (x, y) => [128, 128, coastWater[y * 144 + x]]);

// The pattern at a longitude and latitude in degrees: 18 waves round a circle of latitude and, over them, as
// many from pole to pole and on. Its colours lie on one line, so that BC1 can follow it. The night map's values
// keep every city light above the shader's threshold and below full brightness.
function pattern(map, lon, lat) {
    const wave = (Math.sin(lon * 18 * Math.PI / 180) + Math.sin(lat * 18 * Math.PI / 180)) / 2;
    return (map === "day" ? [140 + 100 * wave, 140 + 100 * wave, 40] : [78 + 46 * wave, 78 + 46 * wave, 58]).map(Math.round);
}

function patternBlocks(map, col, row) {
    const px = Buffer.alloc(SIDE * SIDE * 3);
    for (let y = 0; y < SIDE; y++) {
        for (let x = 0; x < SIDE; x++) {
            const [east, north] = placeOf(map, col, row, x, y);
            px.set(pattern(map, (east + 360) % 360 - 180, north), (y * SIDE + x) * 3);
        }
    }
    return encodeBc1(px, SIDE, SIDE);
}

const patternNight = Array.from({ length: ROWS * COLUMNS }, (_, i) => patternBlocks("night", i % COLUMNS, Math.floor(i / COLUMNS)));
writeFolder("pattern", (map, col, row) => tileOf(map, map === "day" ? patternBlocks(map, col, row) : patternNight[row * COLUMNS + col]));
for (const map of ["day", "night"]) {
    const width = COLUMNS * (SIDE - 2 * GUTTER.day);
    writePicture(`pattern-${map}.png`, width, width / 2, (x, y) => pattern(map, (x + 0.5) * 360 / width - 180, 90 - (y + 0.5) * 360 / width));
}

if (banksMap) {
    const file = readFileSync(banksMap), { pixelWidth: w, pixelHeight: h, dataOffset } = readKtxHeader(file);
    const water = decodeAlpha(file.subarray(dataOffset), w, h, 16);   // level 0 lies on top
    const banks = Array.from({ length: ROWS * COLUMNS }, (_, i) => mapWater(water, w, i % COLUMNS, Math.floor(i / COLUMNS)));
    const banksNight = banks.map((alpha) => tileOf("night", flatBlocks(BLACK), SIDE, alpha));
    const duskNight = banks.map((alpha, i) => tileOf("night", patternNight[i], SIDE, alpha));
    const core = SIDE - 2 * NIGHT_GUTTER, held = banks.map((alpha) => decodeAlpha(alpha, SIDE, SIDE, 8));
    writePicture("banks.png", COLUMNS * core, ROWS * core, (x, y) => [128, 128, Math.round(held[Math.floor(y / core) * COLUMNS + Math.floor(x / core)][
        (y % core + NIGHT_GUTTER) * SIDE + x % core + NIGHT_GUTTER])]);
    for (const [name, day, nights] of [["brown-banks", "brown", banksNight], ["water-banks", "water", banksNight], ["dusk", "brown", duskNight]])
        writeFolder(name, (map, col, row) => (map === "day" ? flatDay[day] : nights[row * COLUMNS + col]));
}

for (const name of ["incomplete", "damaged", "sizes"]) {
    mkdirSync(join(outDir, name), { recursive: true });
    for (const file of folderFiles())
        copyFileSync(join(outDir, "colours", file), join(outDir, name, file));
}
rmSync(join(outDir, "incomplete", tileFile("night", 0, 2)));
truncateSync(join(outDir, "damaged", tileFile("day", 4, 0)), 1000);
writeFileSync(join(outDir, "sizes", tileFile("night", 4, 0)), flatTile("night", [99, 130, 0], 260));
