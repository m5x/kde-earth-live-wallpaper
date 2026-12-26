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

const step = (value) => {
    const t = Math.max(0, Math.min(1, (value - 0.25) / 0.5));
    return t * t * (3 - 2 * t);
};

/** A map of w × h texels at u, v in 0..1, bilinearly; texel(x, y) gives a number. u wraps, v clamps. */
function bilinear(texel, w, h, u, v) {
    const x = u * w - 0.5, y = v * h - 0.5, x0 = Math.floor(x), y0 = Math.floor(y), fx = x - x0, fy = y - y0;
    const at = (i, j) => texel((i + w) % w, Math.max(0, Math.min(h - 1, j)));
    return (at(x0, y0) * (1 - fx) + at(x0 + 1, y0) * fx) * (1 - fy) + (at(x0, y0 + 1) * (1 - fx) + at(x0 + 1, y0 + 1) * fx) * fy;
}

// --- The shipped pictures -----------------------------------------------------------------------

function picture(name, width) {
    const file = readFileSync(new URL(`../../package/contents/textures/${name}`, import.meta.url));
    return { name, file, width, blocks: file.subarray(68) };
}
const fine = picture("relief-water.ktx", 4096), coarse = picture("relief-water-coarse.ktx", 1536);

/** The share of water that a shader draws at a place, degrees north and east. */
function waterAt({ blocks, width }, lat, lon) {
    return step(bilinear((x, y) => bc3Texel(blocks, width, x, y)[3] / 255, width, width / 2, (lon + 180) / 360, (90 - lat) / 180));
}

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

const WATER = [
    [fine, "the Amazon's mouth", 0.6, -49.4],
    [fine, "Lake Khanka", 45, 132.4],
    [fine, "Lake Victoria", -1, 33],
    [fine, "the Congo", -2.49, 16.2],
    [fine, "the salt ponds beside the Yellow River's delta", 37.225, 119.108],
    [fine, "Lake Chad's open pool", 13.058, 14.542],
    [fine, "Bahía Anegada's bay", -40.292, -62.175],
    [fine, "the wetlands of Bangladesh", 25.108, 91.108],
    [coarse, "the open Pacific", 0, -140],
    [coarse, "Lake Victoria", -1, 33],
];
const DARK = [
    [fine, "the dry Aral Sea", 44.9, 60.8],
    [fine, "the Salar de Uyuni", -20.25, -67.5],
    [fine, "the Ross Ice Shelf", -80, -178],
    [fine, "the Rann of Kutch", 24, 70.5],
    [fine, "Lake Chad's northern pool", 14, 13.6],
    [fine, "Lake Eyre", -28.4, 137.3],
    [coarse, "the Sahara", 23, 10],
    [coarse, "the Ross Ice Shelf", -80, -178],
];
for (const [map, place, lat, lon] of WATER) {
    test(`${map.name} is water at ${place}`, () => {
        const water = waterAt(map, lat, lon);
        assert.ok(water > 0.9, `${water.toFixed(3)} at ${lat}, ${lon}`);
    });
}
for (const [map, place, lat, lon] of DARK) {
    test(`${map.name} is dark at ${place}`, () => {
        const water = waterAt(map, lat, lon);
        assert.ok(water < 0.1, `${water.toFixed(3)} at ${lat}, ${lon}`);
    });
}

// The mean red and green of normal-specular.png over a cell of 4×4 of its texels, which is 8×8 texels of the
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
