// SPDX-License-Identifier: MIT
// The correction of the ocean mask, the blue channel of package/contents/textures/normal-specular.png
// (tools/build-textures.sh). The mask of the pinned source calls the Antarctic ice shelves and some
// islands sea, so the Sun's glint would shine on them. In the regions below the shipped day map, the
// picture the user sees, decides instead: what does not look like water there is land. Pure Node.js
// without dependencies and deterministic: the same files give the same bytes.
//
// Only listed regions are corrected, because the day map cannot decide everywhere: muddy and shallow
// water off river mouths and in lakes looks like land in it and would lose its glint.
//
// Run directly, it corrects raw RGB bytes and prints how many texels changed in each region:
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
 * touches (regionTexels). Besides Antarctica they hold the island groups of at least two mask texels
 * that the source's mask lacks completely.
 */
export const REGIONS = [
    { name: "Antarctica", south: -90, north: -60, west: -180, east: 180 },
    { name: "Hawaii", south: 18.5, north: 22.6, west: -160.6, east: -154.5 },
    { name: "Kerguelen", south: -50.2, north: -48.3, west: 68.2, east: 71 },
    { name: "Samoa", south: -14.6, north: -13.2, west: -173.1, east: -169.2 },
    { name: "Society Islands", south: -18.2, north: -16.2, west: -152.2, east: -148.8 },
    { name: "Chatham Islands", south: -44.6, north: -43.4, west: -177.3, east: -175.8 },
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

/**
 * Whether a colour of the day map (sRGB, 0..255) is water: a blue hue, blue against red, that is not
 * bright (docs/renderer.md "The ocean mask"). A rule of this tool alone: shaders/earth.frag judges the
 * detail tiles' colours with waterOfColour(), which also weighs the mask that this tool writes.
 */
function isWater(colour) {
    const [r, g, b] = colour.map((c) => LINEAR_OF_SRGB[Math.round(c)]);
    const hue = (b - r + 0.006) / (b + r + 0.006);
    return smoothstep(0.4, 0.7, hue) * (1 - smoothstep(0.3, 0.5, 0.3 * r + 0.5 * g + 0.2 * b)) > 0.5;
}

/** How many of the 16 texels of the BC1 block at byte offset o are water. */
function waterTexels(blocks, o) {
    const c0 = blocks.readUInt16LE(o), c1 = blocks.readUInt16LE(o + 2), indices = blocks.readUInt32LE(o + 4);
    const [first, second] = [c0, c1].map((c) => [(c >> 11) * 255 / 31, ((c >> 5) & 63) * 255 / 63, (c & 31) * 255 / 31]);
    const mix = (share) => first.map((v, i) => v * share + second[i] * (1 - share));
    const water = [first, second, ...(c0 > c1 ? [mix(2 / 3), mix(1 / 3)] : [mix(1 / 2), [0, 0, 0]])].map(isWater);
    let count = 0;
    for (let i = 0; i < 16; i++)
        count += water[(indices >>> (2 * i)) & 3] ? 1 : 0;
    return count;
}

// --- The correction -----------------------------------------------------------------------------

/**
 * The RGB bytes of the relief and ocean map (MASK_WIDTH × MASK_HEIGHT) with the ocean mask, their blue
 * channel, corrected from the bytes of day.ktx: in REGIONS a texel takes the share of water among its
 * 4×4 texels of the day map, and none south of ALL_LAND_SOUTH_OF, where that is smaller than its value.
 * So sea can become land, never land sea. Red, green and everything outside the regions are unchanged.
 */
export function correctOceanMask(rgb, dayKtx) {
    if (rgb.length !== MASK_WIDTH * MASK_HEIGHT * 3)
        throw new Error(`the relief and ocean map has ${rgb.length} bytes, expected ${MASK_WIDTH * MASK_HEIGHT * 3} (${MASK_WIDTH}×${MASK_HEIGHT} RGB)`);
    const blocks = dayBlocks(dayKtx);
    const out = Buffer.from(rgb);
    for (const region of REGIONS) {
        const { x0, x1, y0, y1 } = regionTexels(region);
        for (let y = y0; y < y1; y++) {
            const allLand = 90 - (y + 0.5) * 180 / MASK_HEIGHT < ALL_LAND_SOUTH_OF;
            for (let x = x0; x < x1; x++) {
                const water = allLand ? 0 : waterTexels(blocks, (y * MASK_WIDTH + x) * 8);
                const i = 3 * (y * MASK_WIDTH + x) + 2;
                out[i] = Math.min(out[i], Math.round(255 * water / DAY_TEXELS ** 2));
            }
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
        for (const region of REGIONS) {
            const { x0, x1, y0, y1 } = regionTexels(region);
            let changed = 0;
            for (let y = y0; y < y1; y++)
                for (let x = x0; x < x1; x++)
                    changed += corrected[3 * (y * MASK_WIDTH + x) + 2] !== rgb[3 * (y * MASK_WIDTH + x) + 2] ? 1 : 0;
            console.log(`ocean-mask: ${region.name.padEnd(16)} ${String(changed).padStart(6)} texels changed`);
        }
        writeFileSync(outFile, corrected);
    } catch (error) {
        console.error(`ocean-mask: FAIL: ${error.message}`);
        process.exit(1);
    }
}
