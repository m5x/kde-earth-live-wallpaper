// SPDX-License-Identifier: MIT
// The correction of the ocean mask, the blue channel of package/contents/textures/normal-specular.png
// (tools/build-textures.sh). The mask of the pinned source calls the Antarctic ice shelves, some other
// ice, dry lake beds and many islands sea, so the Sun's glint would shine on them. In the regions and
// at the islands below the shipped day map, the picture the user sees, decides instead: what does not
// look like water there is land. Pure Node.js without dependencies and deterministic: the same files
// give the same bytes.
//
// Only listed places are corrected, because the day map cannot decide everywhere: muddy and shallow
// water off river mouths and in lakes looks like land in it and would lose its glint.
//
// Run directly, it corrects raw RGB bytes and prints how many texels changed in each region and at
// each island:
//
//     node tools/ocean-mask.mjs <rgb file> <day.ktx> <corrected rgb file>
//
// See docs/renderer.md "Textures" and docs/development.md "Textures".
import { readFileSync, writeFileSync } from "node:fs";
import { resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { GL_COMPRESSED_SRGB_S3TC_DXT1_EXT } from "./bc1.mjs";

/** The size of the mask in texels. */
export const MASK_WIDTH = 2048, MASK_HEIGHT = 1024;

/**
 * The corrected regions, degrees (north and east positive). A region covers every mask texel that it
 * touches (regionTexels). In a region without `land` every day texel that isWater() does not call water
 * is land. Where a region also holds green, brown or olive water, which isWater() does not know, `land`
 * names a stricter test (LAND) that leaves this water its glint.
 *
 * The southern pool of Lake Chad is missing: the day map draws its open water and its marsh in nearly
 * the same green, so no test on the colour tells them apart reliably.
 */
export const REGIONS = [
    { name: "Antarctica", south: -90, north: -60, west: -180, east: 180 },
    { name: "Hawaii", south: 18.5, north: 22.6, west: -160.6, east: -154.5 },
    { name: "Kerguelen", south: -50.2, north: -48.3, west: 68.2, east: 71 },
    { name: "Samoa", south: -14.6, north: -13.2, west: -173.1, east: -169.2 },
    { name: "Society Islands", south: -18.2, north: -16.2, west: -152.2, east: -148.8 },
    { name: "Chatham Islands", south: -44.6, north: -43.4, west: -177.3, east: -175.8 },
    { name: "Heard Island", south: -53.2, north: -52.95, west: 73.2, east: 73.8 },
    { name: "Heiberg Islands", south: 77.55, north: 77.65, west: 101.1, east: 101.7 },
    { name: "Abeløya", south: 78.95, north: 79.05, west: 30.1, east: 30.4 },
    { name: "Aral Sea", south: 43.3, north: 46.9, west: 58, east: 62, land: "dry" },
    { name: "Lake Chad, northern pool", south: 13.55, north: 14.4, west: 13, east: 14.2 },
    { name: "Lake Chad, between the pools", south: 13.2, north: 13.5, west: 13, east: 13.88 },
    { name: "Rann of Kutch", south: 23.85, north: 24.8, west: 68.2, east: 71.5, land: "dry" },
    { name: "Little Rann of Kutch", south: 23.15, north: 23.72, west: 70, east: 71.7, land: "dry" },
    { name: "North Greenland", south: 81.6, north: 83.8, west: -54, east: -36, land: "ice" },
    { name: "Lena delta", south: 71.7, north: 74, west: 122.5, east: 130.5, land: "ice" },
];

/**
 * The corrected small islands: a name and a place, degrees. A row covers the 3×3 mask texels around the
 * one that holds the place (islandTexels), with the same test as a region without `land`.
 *
 * They are rows and not a rule. A search for small spots of land in open sea (docs/renderer.md "The
 * ocean mask") finds them, but it also finds muddy patches of the Arctic shelf seas, floes and reefs,
 * which would lose the glint of real water. An island wider than three texels, or one beside such a
 * patch, is a region.
 */
export const ISLANDS = [
    { name: "Southern Thule", lat: -59.5, lon: -27.2 },
    { name: "Visokoi Island", lat: -56.7, lon: -27.2 },
    { name: "Zavodovski Island", lat: -56.3, lon: -27.5 },
    { name: "Bouvet Island", lat: -54.4, lon: 3.4 },
    { name: "Marion Island", lat: -46.8, lon: 37.9 },
    { name: "East Island (Crozet)", lat: -46.5, lon: 52.3 },
    { name: "Possession Island (Crozet)", lat: -46.5, lon: 51.8 },
    { name: "Pig Island (Crozet)", lat: -46.1, lon: 50.2 },
    { name: "Amsterdam Island", lat: -37.9, lon: 77.6 },
    { name: "Flinders Island (South Australia)", lat: -33.7, lon: 134.6 },
    { name: "Easter Island", lat: -27.2, lon: -109.4 },
    { name: "Bernier and Dorre Islands", lat: -25, lon: 113.1 },
    { name: "Tongatapu", lat: -21.2, lon: -175.2 },
    { name: "Aneityum", lat: -20.1, lon: 169.9 },
    { name: "Rodrigues", lat: -19.8, lon: 63.4 },
    { name: "Niue", lat: -19.1, lon: -169.9 },
    { name: "Great Palm Island", lat: -18.7, lon: 146.7 },
    { name: "Vava'u", lat: -18.5, lon: -173.9 },
    { name: "Moala", lat: -18.5, lon: 179.9 },
    { name: "Lakeba", lat: -18.2, lon: -178.9 },
    { name: "Naviti", lat: -17.1, lon: 177.3 },
    { name: "Saint Helena", lat: -15.9, lon: -5.7 },
    { name: "Niuafo'ou", lat: -15.6, lon: -175.7 },
    { name: "Wallis", lat: -13.3, lon: -176.2 },
    { name: "Fatu Hiva", lat: -10.5, lon: -138.6 },
    { name: "Hiva Oa", lat: -9.8, lon: -139.1 },
    { name: "Nuku Hiva", lat: -8.9, lon: -140.2 },
    { name: "Ua Huka", lat: -8.9, lon: -139.5 },
    { name: "Ascension", lat: -8, lon: -14.3 },
    { name: "Kalaotoa", lat: -7.5, lon: 121.7 },
    { name: "Molu", lat: -6.8, lon: 131.6 },
    { name: "Tayando Islands", lat: -5.5, lon: 132.3 },
    { name: "Masalembu", lat: -5.5, lon: 114.3 },
    { name: "Kur", lat: -5.4, lon: 131.9 },
    { name: "Beru", lat: -1.3, lon: 176 },
    { name: "Española (Galápagos)", lat: -1.3, lon: -89.7 },
    { name: "Una-Una", lat: -0.1, lon: 121.6 },
    { name: "Aranuka", lat: 0.3, lon: 173.6 },
    { name: "Tambelan Islands", lat: 1, lon: 107.5 },
    { name: "Kiritimati", lat: 1.8, lon: -157.4 },
    { name: "Weh", lat: 5.9, lon: 95.4 },
    { name: "Mapun", lat: 6.9, lon: 118.4 },
    { name: "Teressa", lat: 8.3, lon: 93.1 },
    { name: "Yap", lat: 9.6, lon: 138.1 },
    { name: "Cuyo Islands", lat: 10.8, lon: 121 },
    { name: "La Blanquilla", lat: 11.9, lon: -64.6 },
    { name: "La Orchila", lat: 11.9, lon: -66.2 },
    { name: "Samhah", lat: 12.2, lon: 53 },
    { name: "Dahlak Islands", lat: 15.6, lon: 40.9 },
    { name: "Utila", lat: 16.1, lon: -86.9 },
    { name: "Anegada", lat: 18.7, lon: -64.4 },
    { name: "Grand Cayman", lat: 19.2, lon: -81.3 },
    { name: "Itbayat", lat: 20.8, lon: 121.9 },
    { name: "Penghu", lat: 23.6, lon: 119.6 },
    { name: "Dalma", lat: 24.5, lon: 52.3 },
    { name: "Sirri", lat: 25.9, lon: 54.6 },
    { name: "Abu Musa", lat: 25.9, lon: 55.1 },
    { name: "Kikaijima", lat: 28.4, lon: 130 },
    { name: "Guadalupe Island", lat: 29.1, lon: -118.2 },
    { name: "Koshikijima Islands", lat: 31.9, lon: 129.8 },
    { name: "Porto Santo", lat: 33.1, lon: -16.4 },
    { name: "Gavdos", lat: 34.9, lon: 24.2 },
    { name: "Anafi", lat: 36.3, lon: 25.8 },
    { name: "Ogurja Ada", lat: 38.9, lon: 53 },
    { name: "Matua", lat: 48.1, lon: 153.2 },
    { name: "Makanrushi", lat: 49.8, lon: 154.4 },
    { name: "Amatignak and Ulak", lat: 51.4, lon: -179 },
    { name: "Ushagat Island", lat: 59, lon: -152.3 },
    { name: "Kökar", lat: 59.9, lon: 20.8 },
    { name: "Peschany Island", lat: 74.3, lon: 116.1 },
    { name: "Hopen", lat: 76.6, lon: 25.2 },
    { name: "Carey Islands", lat: 76.7, lon: -73.2 },
    { name: "Jeannette Island", lat: 76.7, lon: 157.9 },
    { name: "Henrietta Island", lat: 77.1, lon: 156.7 },
    { name: "Severny Island (Kirov Islands)", lat: 77.3, lon: 90.8 },
    { name: "Uyedineniya Island", lat: 77.4, lon: 82.4 },
    { name: "Kirov Island (Kara Sea)", lat: 77.6, lon: 92 },
    { name: "Voronina Island", lat: 78.1, lon: 93.8 },
    { name: "Island south of the Fay Islands", lat: 79.5, lon: -97.6 },
    { name: "Fay Islands", lat: 79.7, lon: -97.3 },
    { name: "Victoria Island (Russia)", lat: 80.1, lon: 36.3 },
];

/**
 * South of this latitude every texel is land: the day map shows no open sea there, only ice, a few
 * texels of which are shaded so blue that they pass for water.
 */
const ALL_LAND_SOUTH_OF = -79;

/** The mask texels of a region: columns x0 to x1 and rows y0 to y1, the ends excluded. */
export function regionTexels({ south, north, west, east }) {
    return {
        x0: Math.floor((west + 180) / 360 * MASK_WIDTH),
        x1: Math.ceil((east + 180) / 360 * MASK_WIDTH),
        y0: Math.floor((90 - north) / 180 * MASK_HEIGHT),
        y1: Math.ceil((90 - south) / 180 * MASK_HEIGHT),
    };
}

/** The mask texels of an island, like regionTexels(); a column may lie beyond the ±180° meridian. */
export function islandTexels({ lat, lon }) {
    const x = Math.floor((lon + 180) / 360 * MASK_WIDTH), y = Math.floor((90 - lat) / 180 * MASK_HEIGHT);
    return { x0: x - 1, x1: x + 2, y0: y - 1, y1: y + 2 };
}

// --- The day map --------------------------------------------------------------------------------

const DAY_WIDTH = 8192, DAY_HEIGHT = 6144;   // level 0, 8192×4096, on top of the packed smaller levels
/** The day map's texels along one side of a mask texel; a BC1 block has the same size. */
const DAY_TEXELS = DAY_WIDTH / MASK_WIDTH;
const KTX_IDENTIFIER = Buffer.from([0xab, 0x4b, 0x54, 0x58, 0x20, 0x31, 0x31, 0xbb, 0x0d, 0x0a, 0x1a, 0x0a]);
const KTX_LITTLE_ENDIAN = 0x04030201;

/** The BC1 blocks of the day map's KTX 1.1 file; throws where it is not the map this module reads. */
function dayBlocks(ktx) {
    if (ktx.length < 68 || !KTX_IDENTIFIER.equals(ktx.subarray(0, 12)) || ktx.readUInt32LE(12) !== KTX_LITTLE_ENDIAN)
        throw new Error("the day map is not a little-endian KTX 1.1 file");
    const format = ktx.readUInt32LE(28), width = ktx.readUInt32LE(36), height = ktx.readUInt32LE(40);
    if (format !== GL_COMPRESSED_SRGB_S3TC_DXT1_EXT)
        throw new Error(`the day map's format is 0x${format.toString(16)}, expected sRGB BC1 (0x${GL_COMPRESSED_SRGB_S3TC_DXT1_EXT.toString(16)})`);
    if (width !== DAY_WIDTH || height !== DAY_HEIGHT)
        throw new Error(`the day map has ${width}×${height} texels, expected ${DAY_WIDTH}×${DAY_HEIGHT}`);
    const blocks = ktx.subarray(68 + ktx.readUInt32LE(60));
    if (blocks.length !== DAY_WIDTH * DAY_HEIGHT / 2)
        throw new Error(`the day map holds ${blocks.length} bytes of blocks, expected ${DAY_WIDTH * DAY_HEIGHT / 2}`);
    return blocks;
}

/** The linear light of an sRGB byte. */
const LINEAR_OF_SRGB = Float64Array.from({ length: 256 }, (_, i) => {
    const c = i / 255;
    return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
});

function smoothstep(from, to, x) {
    const t = Math.max(0, Math.min(1, (x - from) / (to - from)));
    return t * t * (3 - 2 * t);
}

/** The brightness of a colour (sRGB, 0..255) in linear light, and the step of it that ends water. */
const brightness = (colour) => colour.reduce((sum, c, i) => sum + LINEAR_OF_SRGB[Math.round(c)] * [0.3, 0.5, 0.2][i], 0);
const BRIGHT = [0.3, 0.5];

/**
 * Whether a colour of the day map (sRGB, 0..255) is water: a blue hue, blue against red, that is not
 * bright (docs/renderer.md "The ocean mask"). A rule of this tool alone: shaders/earth.frag judges the
 * detail tiles' colours with waterOfColour(), which also weighs the mask that this tool writes.
 */
function isWater(colour) {
    const [r, , b] = colour.map((c) => LINEAR_OF_SRGB[Math.round(c)]);
    const hue = (b - r + 0.006) / (b + r + 0.006);
    return smoothstep(0.4, 0.7, hue) * (1 - smoothstep(...BRIGHT, brightness(colour))) > 0.5;
}

/** The tests for land that a region can name; `any` holds where it names none. */
const LAND = {
    any: (colour) => !isWater(colour),
    // Sand, clay and salt are at least as red as green; the green water beside them is not.
    dry: (colour) => !isWater(colour) && colour[0] >= colour[1],
    // Brighter than the middle of the step above: snow and ice, but neither muddy water nor bare ground.
    ice: (colour) => brightness(colour) > (BRIGHT[0] + BRIGHT[1]) / 2,
};

/** How many of the 16 texels of the BC1 block at byte offset o are not land by a test of LAND. */
function waterTexels(blocks, o, isLand) {
    const c0 = blocks.readUInt16LE(o), c1 = blocks.readUInt16LE(o + 2), indices = blocks.readUInt32LE(o + 4);
    const [first, second] = [c0, c1].map((c) => [(c >> 11) * 255 / 31, ((c >> 5) & 63) * 255 / 63, (c & 31) * 255 / 31]);
    const mix = (share) => first.map((v, i) => v * share + second[i] * (1 - share));
    const water = [first, second, ...(c0 > c1 ? [mix(2 / 3), mix(1 / 3)] : [mix(1 / 2), [0, 0, 0]])].map((colour) => !isLand(colour));
    let count = 0;
    for (let i = 0; i < 16; i++)
        count += water[(indices >>> (2 * i)) & 3] ? 1 : 0;
    return count;
}

/** The columns x and rows y of a range of texels, the columns wrapped at the ±180° meridian. */
function texelList({ x0, x1, y0, y1 }) {
    const texels = [];
    for (let y = y0; y < y1; y++)
        for (let x = x0; x < x1; x++)
            texels.push({ x: (x + MASK_WIDTH) % MASK_WIDTH, y });
    return texels;
}

/** Every corrected place with its texels and its test for land. */
const PLACES = [
    ...REGIONS.map((region) => ({ name: region.name, texels: texelList(regionTexels(region)), isLand: LAND[region.land ?? "any"] })),
    ...ISLANDS.map((island) => ({ name: island.name, texels: texelList(islandTexels(island)), isLand: LAND.any })),
];

// --- The correction -----------------------------------------------------------------------------

/**
 * The RGB bytes of the relief and ocean map (MASK_WIDTH × MASK_HEIGHT) with the ocean mask, their blue
 * channel, corrected from the bytes of day.ktx: in REGIONS and at ISLANDS a texel takes the share of its
 * 4×4 texels of the day map that are not land, and none south of ALL_LAND_SOUTH_OF, where that is smaller
 * than its value. So sea can become land, never land sea. Red, green and everything else are unchanged.
 */
export function correctOceanMask(rgb, dayKtx) {
    if (rgb.length !== MASK_WIDTH * MASK_HEIGHT * 3)
        throw new Error(`the relief and ocean map has ${rgb.length} bytes, expected ${MASK_WIDTH * MASK_HEIGHT * 3} (${MASK_WIDTH}×${MASK_HEIGHT} RGB)`);
    const blocks = dayBlocks(dayKtx);
    const out = Buffer.from(rgb);
    for (const { texels, isLand } of PLACES) {
        for (const { x, y } of texels) {
            const allLand = 90 - (y + 0.5) * 180 / MASK_HEIGHT < ALL_LAND_SOUTH_OF;
            const water = allLand ? 0 : waterTexels(blocks, (y * MASK_WIDTH + x) * 8, isLand);
            const i = 3 * (y * MASK_WIDTH + x) + 2;
            out[i] = Math.min(out[i], Math.round(255 * water / DAY_TEXELS ** 2));
        }
    }
    return out;
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
    const [rgbFile, dayFile, outFile] = process.argv.slice(2);
    if (!outFile) {
        console.error("usage: node tools/ocean-mask.mjs <rgb file> <day.ktx> <corrected rgb file>");
        process.exit(2);
    }
    try {
        const rgb = readFileSync(rgbFile), corrected = correctOceanMask(rgb, readFileSync(dayFile));
        const changed = (i) => corrected[i] !== rgb[i];
        for (const { name, texels } of PLACES) {
            const count = texels.filter(({ x, y }) => changed(3 * (y * MASK_WIDTH + x) + 2)).length;
            console.log(`ocean-mask: ${name.padEnd(32)} ${String(count).padStart(6)} texels changed`);
        }
        console.log(`ocean-mask: ${"all together".padEnd(32)} ${String(corrected.filter((_, i) => changed(i)).length).padStart(6)} texels changed`);
        writeFileSync(outFile, corrected);
    } catch (error) {
        console.error(`ocean-mask: FAIL: ${error.message}`);
        process.exit(1);
    }
}
