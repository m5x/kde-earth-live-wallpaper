// SPDX-License-Identifier: MIT
// The BC1 encoder and the packed mip pyramid of the Earth's maps (tools/bc1.mjs), read back with the
// tests' own BC1 decoder (sky-files.mjs).
import { test } from "node:test";
import assert from "node:assert/strict";
import { encodeBc1, halve, packPyramid, pyramidLayout } from "../../tools/bc1.mjs";
import { encodeBc1 as encodeBoundingBox } from "../../tools/sky/milkyway.mjs";
import { decodeBc1 } from "./sky-files.mjs";

/** An RGB image of w × h from colour(x, y) → [r, g, b]. */
function image(w, h, colour) {
    const px = Buffer.alloc(w * h * 3);
    for (let y = 0; y < h; y++)
        for (let x = 0; x < w; x++)
            px.set(colour(x, y).map((v) => Math.max(0, Math.min(255, Math.round(v)))), (y * w + x) * 3);
    return px;
}

function squaredError(px, blocks, w, h) {
    const back = decodeBc1(blocks, w, h);
    return px.reduce((sum, v, i) => sum + (v - back[i]) ** 2, 0);
}

/** A reproducible sequence of numbers in [0, 1). */
function generator(seed) {
    let state = seed;
    return () => {
        state = (Math.imul(state, 1664525) + 1013904223) >>> 0;
        return state / 2 ** 32;
    };
}

// The largest distance of a byte from its nearest 5-bit and 6-bit value.
const STEP = [255 / 31, 255 / 63, 255 / 31];

test("a one-colour block decodes to the colour's nearest 5:6:5 value", () => {
    for (const colour of [[0, 0, 0], [255, 255, 255], [200, 100, 40], [3, 250, 129]]) {
        const decoded = decodeBc1(encodeBc1(image(4, 4, () => colour), 4, 4), 4, 4);
        const expected = colour.map((v, c) => Math.round(v / STEP[c]) * STEP[c]);
        for (let i = 0; i < 48; i++)
            assert.ok(Math.abs(decoded[i] - expected[i % 3]) < 0.01, `${colour}: texel value ${decoded[i]}, expected ${expected[i % 3]}`);
    }
});

test("a two-colour block decodes within one 5:6:5 step of every texel", () => {
    // The first pair's channels change by amounts that add up to 0.
    const pairs = [[[250, 20, 30], [10, 200, 90]], [[0, 0, 0], [255, 255, 255]], [[120, 64, 200], [130, 90, 180]]];
    for (const [a, b] of pairs) {
        const px = image(4, 4, (x, y) => ((x + 2 * y) % 3 === 0 ? a : b));
        const decoded = decodeBc1(encodeBc1(px, 4, 4), 4, 4);
        for (let i = 0; i < 48; i++)
            assert.ok(Math.abs(decoded[i] - px[i]) <= STEP[i % 3], `${a} / ${b}: ${decoded[i]} for ${px[i]}`);
    }
});

test("gradient blocks have no larger error than with the Milky Way's bounding-box encoder", () => {
    // 200 linear gradients of random direction and colour; the errors are compared over all of them,
    // because rounding to 5:6:5 can favour either encoder in a single block.
    const random = generator(1);
    let error = 0, boundingBox = 0;
    for (let n = 0; n < 200; n++) {
        const [start, alongX, alongY] = [[60, 130], [-8, 16], [-8, 16]].map(([low, range]) => [0, 1, 2].map(() => low + range * random()));
        const px = image(4, 4, (x, y) => start.map((v, c) => v + alongX[c] * x + alongY[c] * y));
        error += squaredError(px, encodeBc1(px, 4, 4), 4, 4);
        boundingBox += squaredError(px, encodeBoundingBox(px, 4, 4), 4, 4);
    }
    assert.ok(error <= boundingBox, `squared error ${error}, bounding box ${boundingBox}`);
});

test("every block is in four-colour mode or one colour, so no texel turns black", () => {
    const random = generator(1);
    const px = image(256, 64, (x) => (x < 128 ? [255 * random(), 255 * random(), 255 * random()] : [6 * random(), 6 * random(), 250 + 5 * random()]));
    const blocks = encodeBc1(px, 256, 64);
    for (let o = 0; o < blocks.length; o += 8) {
        const c0 = blocks.readUInt16LE(o), c1 = blocks.readUInt16LE(o + 2);
        assert.ok(c0 > c1 || (c0 === c1 && blocks.readUInt32LE(o + 4) === 0), `block ${o / 8}: endpoints ${c0}, ${c1}`);
    }
});

test("the pyramid of an 8192-texel map is 8192×6144 with the levels side by side below level 0", () => {
    const { w, h, rects } = pyramidLayout(8192, 9);
    assert.deepEqual([w, h, rects.length], [8192, 6144, 10]);
    assert.deepEqual(rects[0], { x: 0, y: 0, w: 8192, h: 4096 });
    assert.deepEqual(rects[1], { x: 0, y: 4096, w: 4096, h: 2048 });
    assert.deepEqual(rects[2], { x: 4096, y: 4096, w: 2048, h: 1024 });
    assert.deepEqual(rects[9], { x: 8160, y: 4096, w: 16, h: 8 });
    rects.forEach((r, l) => {
        if (l > 0)
            assert.equal(r.x, 8192 * (1 - 2 ** (1 - l)), `level ${l}`);
        for (const v of [r.x, r.y, r.w, r.h])
            assert.equal(v % 4, 0, `level ${l} starts and ends on a block`);
        assert.ok(r.x + r.w <= w && r.y + r.h <= h, `level ${l} lies in the picture`);
        for (const s of rects.slice(0, l))
            assert.ok(r.x >= s.x + s.w || r.y >= s.y + s.h, `level ${l} overlaps no larger level`);
    });
});

test("a level is the 2×2 average in linear light", () => {
    const px = image(4, 2, (x, y) => (x === y ? [255, 255, 255] : [0, 0, 0]));
    // Half the light: linear bytes 128, sRGB bytes 188. The right half is black.
    assert.deepEqual([...halve(px, 4, 2, false)], [128, 128, 128, 0, 0, 0]);
    assert.deepEqual([...halve(px, 4, 2, true)], [188, 188, 188, 0, 0, 0]);
});

test("the packed pyramid holds every level at its place and black elsewhere", () => {
    const random = generator(2), px = image(64, 32, () => [1 + 254 * random(), 1 + 254 * random(), 1 + 254 * random()]);
    const map = packPyramid(px, 64, 2, true);
    const levels = [px, halve(px, 64, 32, true)];
    levels.push(halve(levels[1], 32, 16, true));
    const expected = Buffer.alloc(map.w * map.h * 3);
    map.rects.forEach((r, l) => {
        for (let y = 0; y < r.h; y++)
            levels[l].copy(expected, ((r.y + y) * map.w + r.x) * 3, y * r.w * 3, (y + 1) * r.w * 3);
    });
    assert.ok(map.px.equals(expected));
});
