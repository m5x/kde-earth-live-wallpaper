// SPDX-License-Identifier: MIT
// The relief-and-water pictures of the package, relief-water.ktx and relief-water-coarse.ktx, at known places,
// read as a shader reads them: bilinearly from level 0, the water put through the step from 0.25 to 0.75. And
// the tools that make them, tools/water-map.mjs and the BC3 part of tools/bc1.mjs, on small invented maps.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { bc3Ktx, encodeBc1, pyramidLayout } from "../../tools/bc1.mjs";
import { encodeAlpha, fitWater, waterPyramid } from "../../tools/water-map.mjs";
import { bc3Texel, decodeAlpha, readKtxHeader } from "./sky-files.mjs";
import { BOXES, PLACES, assertWater, bilinear, boxMean, kind, step } from "./water-places.mjs";

// --- The shipped pictures -----------------------------------------------------------------------

function picture(name, width) {
    const file = readFileSync(new URL(`../../package/contents/textures/${name}`, import.meta.url));
    return { name, file, width, blocks: file.subarray(68) };
}
const fine = picture("relief-water.ktx", 4096), coarse = picture("relief-water-coarse.ktx", 1536);

/** The water of a picture's level 0 at a texel, 0 to 1. */
const waterOf = ({ blocks, width }) => (x, y) => bc3Texel(blocks, width, x, y)[3] / 255;

/** The share of water that a shader draws at a place, degrees north and east. */
const waterAt = (map, { lat, lon }) => step(bilinear(waterOf(map), map.width, map.width / 2, (lon + 180) / 360, (90 - lat) / 180));

for (const { name, file, width } of [fine, coarse]) {
    test(`${name} is a BC3 file of one packed pyramid`, () => {
        const header = readKtxHeader(file), height = width * 3 / 4;
        assert.ok(header, "not a KTX 1.1 file");
        assert.equal(header.glInternalFormat, 0x83f3);
        assert.equal(header.glBaseInternalFormat, 0x1908);
        assert.deepEqual([header.pixelWidth, header.pixelHeight], [width, height]);
        assert.equal(header.numberOfMipmapLevels, 1);
        assert.equal(header.dataOffset, 68);
        assert.equal(header.imageSize, width * height);
        assert.equal(file.length, 68 + width * height);
    });
}

const COARSE_PLACES = [
    { name: "the open Pacific", lat: 0, lon: -140, least: 0.9 },
    { name: "Lake Victoria", lat: -1, lon: 33, least: 0.9 },
    { name: "the Sahara", lat: 23, lon: 10, most: 0.1 },
    { name: "the Ross Ice Shelf", lat: -80, lon: -178, most: 0.1 },
];
for (const [map, places] of [[fine, PLACES], [coarse, COARSE_PLACES]])
    for (const place of places)
        test(`${map.name} is ${kind(place)} at ${place.name}`, () => assertWater(waterAt(map, place), place));

for (const box of BOXES)
    test(`${fine.name} is ${kind(box)} in the box of ${box.name}`, () => assertWater(boxMean(waterOf(fine), fine.width, box), box));

// The mean red and green of the relief's source, normal.jpg, over a cell of 4×4 of its texels, which is 8×8 texels of the
// fine picture and 3×3 of the coarse one: block compression and the smaller width change single texels of rough
// ground by more than the tolerance. Row and column of the cell in a grid of 256×512.
const MOUNTAINS = [
    { name: "the Himalaya's south slope", row: 88, column: 376, relief: [87.8, 163.6] },
    { name: "the Alps near Mont Blanc", row: 62, column: 265, relief: [82.1, 84.9] },
    { name: "the Andes of Peru", row: 150, column: 152, relief: [104.4, 187.4] },
];
for (const { name: file, blocks, width } of [fine, coarse]) {
    for (const { name, row, column, relief } of MOUNTAINS) {
        test(`${file} holds the relief at ${name}`, () => {
            const size = width / 512, mean = [0, 0];
            for (let y = 0; y < size; y++)
                for (let x = 0; x < size; x++)
                    bc3Texel(blocks, width, column * size + x, row * size + y).slice(0, 2).forEach((v, c) => { mean[c] += v / size ** 2; });
            relief.forEach((v, c) => assert.ok(Math.abs(mean[c] - v) <= 8, `${["red", "green"][c]} ${mean[c].toFixed(1)}, expected ${v}`));
        });
    }
}

// --- The tools ----------------------------------------------------------------------------------

test("alpha blocks of one value and of a ramp decode within 4 of 255", () => {
    const blocks = {
        "all 0": Array(16).fill(0),
        "all 255": Array(16).fill(255),
        // A block has eight values, so the ramp over the whole range has eight steps.
        "a ramp from 0 to 255": Array.from({ length: 16 }, (_, k) => Math.round((k >> 1) * 255 / 7)),
        "a ramp of 16 values": Array.from({ length: 16 }, (_, k) => 100 + 3 * k),
        "a ramp between 0 and 255 with both ends": Array.from({ length: 16 }, (_, k) => (k < 3 ? 0 : k > 12 ? 255 : 110 + 3 * k)),
    };
    for (const [name, values] of Object.entries(blocks)) {
        const decoded = decodeAlpha(encodeAlpha(Buffer.from(values), 4, 4), 4, 4, 8);
        values.forEach((v, k) => assert.ok(Math.abs(decoded[k] - v) <= 4, `${name}: texel ${k} is ${decoded[k]}, expected ${v}`));
    }
});

test("the fit gives back the water of a line one texel wide", () => {
    // 5 texels of the exact map, 320×160, are one of the fitted map, 64×32.
    const W = 320, H = 160, w = 64, h = 32, LINE = 5;
    for (const left of [150, 152, 154]) {
        const exact = Buffer.alloc(W * H);
        for (let y = 0; y < H; y++)
            exact.fill(255, y * W + left, y * W + left + LINE);
        const values = fitWater(exact, W, H, w);
        let water = 0;
        for (let y = 0; y < H; y++)
            for (let x = 0; x < W; x++)
                water += step(bilinear((i, j) => values[j * w + i], w, h, (x + 0.5) / W, (y + 0.5) / H));
        const share = water / (LINE * H);
        assert.ok(Math.abs(share - 1) <= 0.05, `line at ${left}: ${(100 * share).toFixed(1)} % of its water`);
    }
});

test("a scrap of water smaller than a texel shows wider than half a texel and keeps its light", () => {
    // As above 5 texels of the exact map are one of the fitted map. A scrap is one texel of the exact map and half of the next.
    const W = 320, H = 160, w = 64, h = 32, size = W / w, SCRAP = [255, 128], FINER = 10;
    const cases = { "a scrap": [152], "a row of scraps": [142, 147, 152, 157] };
    for (const [name, places] of Object.entries(cases)) {
        const exact = Buffer.alloc(W * H);
        for (const x of places)
            exact.set(SCRAP, 82 * W + x);
        const values = fitWater(exact, W, H, w);
        const at = (x, y) => step(bilinear((i, j) => values[j * w + i], w, h, x / W, y / H));
        let peak = { share: 0 }, water = 0;
        for (let y = 60; y < 105; y += 1 / FINER) {
            for (let x = 125; x < 175; x += 1 / FINER) {
                const share = at(x, y);
                water += share / FINER ** 2;
                if (share > peak.share)
                    peak = { share, x, y };
            }
        }
        assert.ok(peak.share > 0.05, `${name}: ${peak.share.toFixed(3)} at its peak`);
        // How far the peak shows along x and along y: as far as it has half of its share, in texels of the fitted map.
        const width = (dx, dy) => [1, -1].map((side) => {
            let far = 0;
            while (far < 4 * size && at(peak.x + side * far * dx, peak.y + side * far * dy) >= peak.share / 2)
                far += 1 / FINER;
            return far / size;
        }).reduce((a, b) => a + b);
        for (const [along, wide] of [["x", width(1, 0)], ["y", width(0, 1)]])
            assert.ok(wide >= 0.5, `${name} shows over ${wide.toFixed(2)} texels in ${along}`);
        const expected = places.length * (SCRAP[0] + SCRAP[1]) / 255;
        assert.ok(Math.abs(water / expected - 1) <= 0.25, `${name}: ${(100 * water / expected).toFixed(1)} % of its water`);
    }
});

test("a smaller level of the water holds the value whose step is the share of water below", () => {
    const w = 16, h = 8;
    // In every group of 2×2 texels `count` are all water, the others none.
    for (const count of [0, 1, 2, 4]) {
        const values = Float32Array.from({ length: w * h }, (_, i) => ((i % w % 2) + 2 * (Math.floor(i / w) % 2) < count ? 1 : 0));
        const { px, rects } = waterPyramid(values, w, 2);
        for (const { x, y, w: width, h: height } of rects.slice(1)) {
            for (let j = 0; j < height; j++) {
                for (let i = 0; i < width; i++) {
                    const value = px[(y + j) * w + x + i] / 255;
                    assert.ok(Math.abs(step(value) - count / 4) <= 0.02, `${count} of 4: step ${step(value)} at ${width} texels wide`);
                    if (count === 0)
                        assert.equal(value, 0);
                }
            }
        }
    }
});

test("a BC3 file holds colour and water at the places of the packed pyramid", () => {
    const w = 32, { h, rects } = pyramidLayout(w, 1);
    const LEVELS = [{ rgb: [255, 0, 0], alpha: 40 }, { rgb: [0, 255, 0], alpha: 200 }];
    const colour = Buffer.alloc(w * h * 3), alpha = Buffer.alloc(w * h);
    rects.forEach((r, l) => {
        for (let y = r.y; y < r.y + r.h; y++) {
            for (let x = r.x; x < r.x + r.w; x++) {
                colour.set(LEVELS[l].rgb, (y * w + x) * 3);
                alpha[y * w + x] = LEVELS[l].alpha;
            }
        }
    });
    const file = bc3Ktx(w, h, encodeBc1(colour, w, h), encodeAlpha(alpha, w, h)), header = readKtxHeader(file);
    assert.deepEqual([header.glInternalFormat, header.glBaseInternalFormat], [0x83f3, 0x1908]);
    assert.deepEqual([header.pixelWidth, header.pixelHeight, header.numberOfMipmapLevels], [w, h, 1]);
    assert.equal(header.imageSize, w * h);
    assert.equal(file.length, 68 + w * h);
    rects.forEach((r, l) => {
        for (const [x, y] of [[r.x, r.y], [r.x + r.w - 1, r.y + r.h - 1]])
            assert.deepEqual(bc3Texel(file.subarray(68), w, x, y), [...LEVELS[l].rgb, LEVELS[l].alpha], `level ${l} at ${x}, ${y}`);
    });
});
