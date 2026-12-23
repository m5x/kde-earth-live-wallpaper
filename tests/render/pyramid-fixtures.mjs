// SPDX-License-Identifier: MIT
// Writes the fixture maps of the packed-pyramid render tests (tests/render/tst_pyramid.qml and
// test_pole of tests/render/tst_earthview.qml), packed and encoded with the shipped maps' own tool
// (tools/bc1.mjs):
// - levels.ktx: a day pyramid of a 1024×512 map with the levels 0 to 6, each level one colour (LEVELS;
//   tests/render/tst_pyramid.qml holds the same list), all of which 5:6:5 holds exactly;
// - seam.ktx: a grey day pyramid of a 256×128 map whose brightness is continuous across the ±180°
//   meridian and rises steeply there, by SLOPE per texel eastwards from 8 texels west to 8 texels east of
//   it, and falls slowly round the rest of the globe;
// - polar.ktx: the content of polar.png (tools/render-test.sh) as a day pyramid: the top 8 of 128 rows,
//   north of 78.75°, red, the rest blue;
// - night-level0.png: level 0 of the shipped night map as it decodes from BC1, an ordinary 8192×4096
//   picture in linear light, for which Qt builds a full mip chain.
// Deterministic: every run writes the same bytes.
//
// Usage: node tests/render/pyramid-fixtures.mjs <night-linear.ktx> <out-dir>
import { execFileSync } from "node:child_process";
import { readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { GL_COMPRESSED_SRGB_S3TC_DXT1_EXT, GL_RGB, encodeBc1, packPyramid, pyramidLayout } from "../../tools/bc1.mjs";
import { ktx1 } from "../../tools/sky/milkyway.mjs";
import { decodeBc1, readKtxHeader } from "../node/sky-files.mjs";

const LEVELS = [[255, 0, 0], [0, 255, 0], [0, 0, 255], [255, 255, 0], [255, 0, 255], [0, 255, 255], [255, 255, 255]];
const SLOPE = 11;
const RAMP = 8;

const [nightMap, outDir] = process.argv.slice(2);
if (!nightMap || !outDir) {
    console.error("usage: node tests/render/pyramid-fixtures.mjs <night-linear.ktx> <out-dir>");
    process.exit(2);
}

function write(name, map) {
    writeFileSync(join(outDir, name), ktx1(map.w, map.h, GL_COMPRESSED_SRGB_S3TC_DXT1_EXT, GL_RGB, encodeBc1(map.px, map.w, map.h)));
}

// A w × w/2 map from colour(x, y), packed with its averaged levels down to 16 texels.
function pyramid(w, colour) {
    const px = Buffer.alloc(w * w / 2 * 3);
    for (let y = 0; y < w / 2; y++)
        for (let x = 0; x < w; x++)
            px.set(colour(x, y), (y * w + x) * 3);
    return packPyramid(px, w, Math.log2(w) - 4, true);
}

const levels = pyramidLayout(1024, LEVELS.length - 1), px = Buffer.alloc(levels.w * levels.h * 3);
levels.rects.forEach((r, l) => {
    for (let y = r.y; y < r.y + r.h; y++)
        for (let x = r.x; x < r.x + r.w; x++)
            px.set(LEVELS[l], (y * levels.w + x) * 3);
});
write("levels.ktx", { px, w: levels.w, h: levels.h });

const low = 128 - SLOPE * RAMP, high = 128 + SLOPE * RAMP;
write("seam.ktx", pyramid(256, (x) => {
    const east = (x + 0.5 + 128) % 256 - 128;   // texels east of the meridian, -128..128
    const beyond = Math.abs(east) - RAMP;
    const value = beyond <= 0 ? 128 + SLOPE * east
        : east > 0 ? high + (128 - high) * beyond / (128 - RAMP) : low + (128 - low) * beyond / (128 - RAMP);
    return Array(3).fill(Math.round(value));
}));

write("polar.ktx", pyramid(256, (x, y) => (y < 8 ? [255, 0, 0] : [0, 0, 255])));

const file = readFileSync(nightMap), header = readKtxHeader(file), width = header.pixelWidth, height = width / 2;
const night = Buffer.alloc(width * height * 3), rows = 512;
for (let y = 0; y < height; y += rows) {
    const first = header.dataOffset + y / 4 * (width / 4) * 8;
    const texels = decodeBc1(file.subarray(first, first + rows / 4 * (width / 4) * 8), width, rows);
    for (let i = 0, o = y * width * 3; i < texels.length; i++)
        night[o + i] = Math.round(texels[i]);
}
execFileSync("magick", ["-size", `${width}x${height}`, "-depth", "8", "rgb:-", "-define", "png:exclude-chunks=all",
    "-define", "png:compression-level=1", "PNG24:" + join(outDir, "night-level0.png")], { input: night });
