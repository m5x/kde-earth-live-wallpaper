// SPDX-License-Identifier: MIT
// The shipped day and night maps package/contents/textures/day.ktx and night-linear.ktx
// (tools/build-earth-maps.sh): KTX 1.1 files of one 8192×6144 BC1 image, a packed pyramid
// (tools/bc1.mjs pyramidLayout) of an 8192×4096 map with its levels 1 to 9 below it. The day map is
// sRGB BC1, which the GPU decodes; the night map holds linear light (docs/renderer.md "Colour").
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { pyramidLayout } from "../../tools/bc1.mjs";
import { GROUND, assertSameSea, colourAt, decode, encode } from "./ground-places.mjs";
import { bc1Texel, readKtxHeader } from "./sky-files.mjs";

const GL_COMPRESSED_RGB_S3TC_DXT1_EXT = 0x83f0, GL_COMPRESSED_SRGB_S3TC_DXT1_EXT = 0x8c4c, GL_RGB = 0x1907;
const WIDTH = 8192, HEIGHT = 6144;
const { rects } = pyramidLayout(WIDTH, 9);

// Places as the 2×2 texels of level 0 from (x, y) on, and their mean in the 8192×4096 map before
// compression (.scratch/earth-maps/day-8k.png and night-8k-linear.png, averaged in linear light). nl of
// the night places is the weighted linear brightness cityLights() thresholds at 0.12..0.45.
// tolerance: over the whole map 99 % of such means come out of BC1 within 6.2 (day) and 3.5 (night) of
// their value. levelError: the root-mean-square difference between a level and the 2×2 average of the
// level above over the blocks sampled below, for levels 1 to 9; both levels carry their own BC1 error,
// which grows with the contrast inside a block. The bounds are the measured values and a fifth.
const maps = [
    {
        file: "day.ktx", format: GL_COMPRESSED_SRGB_S3TC_DXT1_EXT, srgb: true, tolerance: 7,
        places: [
            { name: "Sahara, bright sand", x: 4368, y: 1524, mean: [209, 171, 118] },
            { name: "open Pacific on the equator", x: 682, y: 2048, mean: [6, 13, 39] },
            { name: "Greenland's ice", x: 3184, y: 408, mean: [250, 254, 255] },
        ],
        // Beside 180° in the Arctic, where NASA's picture has a pale stripe.
        ground: GROUND,
        levelError: [2.57, 2.79, 3.30, 4.97, 5.22, 6.47, 9.50, 10.93, 15.79],
    },
    {
        file: "night-linear.ktx", format: GL_COMPRESSED_RGB_S3TC_DXT1_EXT, srgb: false, tolerance: 5,
        places: [
            { name: "Cairo, bright light (nl 0.99)", x: 4806, y: 1362, mean: [254, 253, 251] },
            { name: "Nile delta, near the lights threshold (nl 0.117)", x: 4772, y: 1344, mean: [36, 26, 28] },
            { name: "Sahara, faint terrain (nl 0.023)", x: 4368, y: 1524, mean: [5, 4, 12] },
            { name: "Atlantic, ocean (nl 0.003)", x: 3412, y: 2048, mean: [1, 1, 1] },
        ],
        levelError: [0.90, 0.92, 1.11, 1.29, 1.20, 1.15, 1.20, 1.30, 1.61],
    },
];

for (const map of maps) {
    const file = readFileSync(fileURLToPath(new URL("../../package/contents/textures/" + map.file, import.meta.url)));
    const header = readKtxHeader(file), blocks = file.subarray(68);

    // The mean of the 2×2 texels from (x, y) on, averaged in linear light, 0..255.
    function mean2x2(x, y) {
        const texels = [bc1Texel(blocks, WIDTH, x, y), bc1Texel(blocks, WIDTH, x + 1, y),
            bc1Texel(blocks, WIDTH, x, y + 1), bc1Texel(blocks, WIDTH, x + 1, y + 1)];
        return [0, 1, 2].map((c) => {
            if (!map.srgb)
                return texels.reduce((sum, t) => sum + t[c], 0) / 4;
            return 255 * encode(texels.reduce((sum, t) => sum + decode(t[c] / 255), 0) / 4);
        });
    }

    test(`${map.file} is an 8192×6144 BC1 image in a KTX 1.1 file`, () => {
        assert.ok(header, "KTX 1.1 identifier");
        assert.equal(header.glInternalFormat, map.format);
        assert.equal(header.glBaseInternalFormat, GL_RGB);
        assert.deepEqual([header.pixelWidth, header.pixelHeight, header.pixelDepth], [WIDTH, HEIGHT, 0]);
        assert.deepEqual([header.numberOfArrayElements, header.numberOfFaces, header.numberOfMipmapLevels], [0, 1, 1]);
        assert.equal(header.dataOffset, 68);
        assert.equal(header.imageSize, WIDTH * HEIGHT / 2);
        assert.equal(file.length, 25165892);
    });

    for (const place of map.places) {
        test(`${map.file} holds ${place.name}`, () => {
            const shipped = mean2x2(place.x, place.y);
            for (let c = 0; c < 3; c++)
                assert.ok(Math.abs(shipped[c] - place.mean[c]) <= map.tolerance, `channel ${c}: shipped ${shipped}, expected ${place.mean}`);
        });
    }

    for (const { name, lat, lon, sea } of map.ground ?? []) {
        test(`${map.file} has one colour of sea at ${name}`, () => {
            const at = (east) => colourAt((x, y) => bc1Texel(blocks, WIDTH, x, y), WIDTH, WIDTH / 2, (east + 180) / 360, (90 - lat) / 180);
            assertSameSea(at(lon), at(sea));
        });
    }

    for (let l = 1; l <= 9; l++) {
        test(`${map.file}: level ${l} is the average of level ${l - 1}`, () => {
            const level = rects[l], above = rects[l - 1];
            // Up to 16 × 8 blocks spread evenly over the level.
            const stepX = Math.max(1, Math.floor(level.w / 64)), stepY = Math.max(1, Math.floor(level.h / 32));
            let sum = 0, count = 0;
            for (let by = stepY >> 1; by < level.h / 4; by += stepY) {
                for (let bx = stepX >> 1; bx < level.w / 4; bx += stepX) {
                    for (let k = 0; k < 16; k++) {
                        const x = 4 * bx + (k & 3), y = 4 * by + (k >> 2);
                        const texel = bc1Texel(blocks, WIDTH, level.x + x, level.y + y);
                        const average = mean2x2(above.x + 2 * x, above.y + 2 * y);
                        for (let c = 0; c < 3; c++)
                            sum += (texel[c] - average[c]) ** 2;
                        count += 3;
                    }
                }
            }
            const error = Math.sqrt(sum / count);
            assert.ok(error <= 1.2 * map.levelError[l - 1], `root-mean-square difference ${error.toFixed(2)}`);
        });
    }
}
