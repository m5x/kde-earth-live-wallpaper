// SPDX-License-Identifier: MIT
// Writes the relief and water maps of the glint's render tests:
// - no-ocean.ktx and all-ocean.ktx (tests/render/tst_earthview.qml): the shipped map relief-water.ktx with no water
//   and with water everywhere. Only the alpha blocks differ from the shipped file, so relief and sampling stay the
//   same to the bit;
// - maps without relief, made from invented exact maps with the shipped maps' own tools (tools/water-map.mjs,
//   tools/bc1.mjs), so that the fit, the smaller levels and the shader are tested together:
//   - dry.ktx and sea.ktx: no water, and water everywhere;
//   - river.ktx, 1024 texels wide (tests/render/tst_pyramid.qml): a river one texel wide through 0° N 0° E, falling
//     by RIVER_SLOPE southwards;
//   - island.ktx, 512 texels wide, with island-day.png, 1024 (tests/render/tst_pyramid.qml): in a blue sea an island of
//     dark forest as large as one texel of the water map, 0.703°, with its centre where four of them meet, at
//     0.703° S 0.703° E;
//   - third.png, an ordinary picture whose water is its blue, with 0.33 of water everywhere, and green-column-day.png, 1024
//     texels wide (tests/render/tst_pyramid.qml): forest with one column of dark green texels without any red, at
//     0.176° E;
//   - snowy-shore.ktx, 512 texels wide, with snowy-brown-day.ktx and snowy-blue-day.ktx, day maps 1024 texels wide, and
//     snow.png, snowy-brown-water.png and snowy-blue-water.png, pictures of the snow and of the water alone (tests/render/tst_pyramid.qml): water south of a wavy shore, 4° · sin(9 · longitude),
//     brown as the Ob or blue, and snow north of it. A texel of a day map that holds both is their average in linear light;
//   - banks.ktx, 512 texels wide (tests/render/detail-fixtures.mjs): the same picture in every 60° of longitude: sea
//     south of a wavy coast between 1.5° N and 4.5° N, and a river two texels wide north of it, both oblique at
//     every multiple of 60°.
// - small-level-0.png, small-level-1.png, small-level-2.png and small-level-6.png (tests/render/tst_detailtiles.qml): these
//   levels of the shipped small map relief-water-coarse.ktx as ordinary pictures, 1536, 768, 384 and 24 texels wide,
//   with the water in blue.
// Deterministic: every run writes the same bytes.
//
// Usage: node tests/render/water-fixtures.mjs <relief-water.ktx> <relief-water-coarse.ktx> <out-dir>
import { execFileSync } from "node:child_process";
import { readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { GL_COMPRESSED_SRGB_S3TC_DXT1_EXT, GL_RGB, bc3Ktx, encodeBc1, packPyramid, pyramidLayout } from "../../tools/bc1.mjs";
import { ktx1 } from "../../tools/sky/milkyway.mjs";
import { encodeAlpha, fitWater, waterPyramid } from "../../tools/water-map.mjs";
import { bc3Texel, readKtxHeader } from "../node/sky-files.mjs";

const RIVER_SLOPE = 0.37;
/** The texels of an invented exact map along the side of one texel of the map made from it. */
const FINE = 5;

const [shippedMap, smallMap, outDir] = process.argv.slice(2);
if (!shippedMap || !smallMap || !outDir) {
    console.error("usage: node tests/render/water-fixtures.mjs <relief-water.ktx> <relief-water-coarse.ktx> <out-dir>");
    process.exit(2);
}

const shipped = readFileSync(shippedMap), { dataOffset } = readKtxHeader(shipped);
for (const [name, water] of [["no-ocean", 0], ["all-ocean", 255]]) {
    const file = Buffer.from(shipped);
    // A BC3 block is 16 bytes: the alpha block's two ends, six bytes of indices (0 names the first end), then colour.
    for (let block = dataOffset; block < file.length; block += 16)
        file.fill(water, block, block + 2).fill(0, block + 2, block + 8);
    writeFileSync(join(outDir, name + ".ktx"), file);
}

/** Writes an ordinary picture of w × h texels, colour(x, y) = [r, g, b]. */
function writePicture(name, w, h, colour) {
    const px = Buffer.alloc(w * h * 3);
    for (let y = 0; y < h; y++)
        for (let x = 0; x < w; x++)
            px.set(colour(x, y), (y * w + x) * 3);
    execFileSync("magick", ["-size", `${w}x${h}`, "-depth", "8", "rgb:-", "-define", "png:exclude-chunks=all",
        "PNG24:" + join(outDir, name)], { input: px });
}

const small = readFileSync(smallMap), smallHeader = readKtxHeader(small), smallBlocks = small.subarray(smallHeader.dataOffset);
for (const level of [0, 1, 2, 6]) {
    const rect = pyramidLayout(smallHeader.pixelWidth, level).rects[level];
    writePicture(`small-level-${level}.png`, rect.w, rect.h, (x, y) => {
        const [red, green, , water] = bc3Texel(smallBlocks, smallHeader.pixelWidth, rect.x + x, rect.y + y);
        return [red, green, water].map(Math.round);
    });
}

const FLAT = encodeBc1(Buffer.alloc(16 * 3, 128), 4, 4);

/** Writes a map w texels wide whose exact water is water(x, y), true or false, x and y in its texels from 180° W 90° N. */
function writeWater(name, w, water) {
    const W = w * FINE, H = W / 2, exact = Buffer.alloc(W * H);
    for (let y = 0; y < H; y++)
        for (let x = 0; x < W; x++)
            exact[y * W + x] = water((x + 0.5) / FINE, (y + 0.5) / FINE) ? 255 : 0;
    const map = waterPyramid(fitWater(exact, W, H, w), w, Math.log2(w) - 4);
    writeFileSync(join(outDir, name), bc3Ktx(map.w, map.h, Buffer.alloc(map.w * map.h / 2, FLAT), encodeAlpha(map.px, map.w, map.h)));
}

writeWater("dry.ktx", 64, () => false);
writeWater("sea.ktx", 64, () => true);

const across = Math.hypot(1, RIVER_SLOPE);
writeWater("river.ktx", 1024, (x, y) => Math.abs(y - 256 - RIVER_SLOPE * (x - 512)) / across < 0.5);

writeWater("island.ktx", 512, (x, y) => Math.abs(x - 257) >= 0.5 || Math.abs(y - 129) >= 0.5);
writePicture("island-day.png", 1024, 512, (x, y) => (x >= 513 && x < 515 && y >= 257 && y < 259 ? [24, 40, 8] : [0, 65, 132]));

writePicture("third.png", 64, 32, () => [128, 128, 84]);
writePicture("green-column-day.png", 1024, 512, (x) => (x === 512 ? [0, 32, 24] : [51, 59, 34]));

const SNOW = [222, 231, 231], SHORE_POINTS = 8;
const shoreOf = (lon) => 4 * Math.sin(9 * lon * Math.PI / 180);
writeWater("snowy-shore.ktx", 512, (x, y) => 90 - y * 360 / 512 < shoreOf(x * 360 / 512 - 180));
writePicture("snow.png", 64, 32, () => SNOW);
const linear = (byte) => (byte <= 10 ? byte / 255 / 12.92 : ((byte / 255 + 0.055) / 1.055) ** 2.4);
const encoded = (light) => Math.round(255 * (light <= 0.0031308 ? 12.92 * light : 1.055 * light ** (1 / 2.4) - 0.055));
for (const [name, water] of [["snowy-brown", [33, 32, 16]], ["snowy-blue", [0, 65, 132]]]) {
    writePicture(name + "-water.png", 64, 32, () => water);
    const w = 1024, px = Buffer.alloc(w * w / 2 * 3);
    for (let y = 0; y < w / 2; y++) {
        for (let x = 0; x < w; x++) {
            let wet = 0;
            for (let j = 0; j < SHORE_POINTS; j++)
                for (let i = 0; i < SHORE_POINTS; i++)
                    wet += 90 - (y + (j + 0.5) / SHORE_POINTS) * 360 / w < shoreOf((x + (i + 0.5) / SHORE_POINTS) * 360 / w - 180);
            const share = wet / SHORE_POINTS ** 2;
            px.set(SNOW.map((v, c) => encoded(share * linear(water[c]) + (1 - share) * linear(v))), (y * w + x) * 3);
        }
    }
    const map = packPyramid(px, w, Math.log2(w) - 4, true);
    writeFileSync(join(outDir, name + "-day.ktx"), ktx1(map.w, map.h, GL_COMPRESSED_SRGB_S3TC_DXT1_EXT, GL_RGB, encodeBc1(map.px, map.w, map.h)));
}

const degrees = 360 / 512;
writeWater("banks.ktx", 512, (x, y) => {
    const lat = 90 - y * degrees, wave = Math.sin((x * degrees - 180) * 6 * Math.PI / 180);
    return lat < 3 + 1.5 * wave || Math.abs(lat - 9 - 3 * wave) < degrees;
});
