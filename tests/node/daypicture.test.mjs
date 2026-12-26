// SPDX-License-Identifier: MIT
// The correction of the pale stripe beside 180° in NASA's ground picture (tools/day-picture.mjs), on the first rows of
// an invented picture: dark blue sea, a pale stripe west of 180° that widens towards the Pole, is much shorter in
// every third row and has a soft west edge, a narrow pale edge east of 180° in some rows, and land south of the stripe.
import { test } from "node:test";
import assert from "node:assert/strict";
import { STRIPE_ROWS, WIDTH, correctStripe } from "../../tools/day-picture.mjs";

const ROWS = STRIPE_ROWS + 16, SEA = [15, 40, 85], PALE = [130, 140, 160], NOISE = 3, SOFT = 4;
const PLAIN_ROW = 200;   // a row without a stripe

const noise = (x, y, c) => (Math.imul(x * 3 + c + 1, 73856093) ^ Math.imul(y + 1, 19349663)) >>> 9;
const sea = (x, y) => SEA.map((v, c) => v + noise(x, y, c) % (2 * NOISE + 1) - NOISE);

/** The pale texels of a row west and east of 180°, soft edge included. */
function stripe(y) {
    if (y === PLAIN_ROW)
        return { west: 0, east: 0 };
    const texelKm = 111.195 / 60 * Math.sin((y + 0.5) / 60 * Math.PI / 180);
    return { west: SOFT + Math.min(6000, Math.ceil((y % 3 ? 1.2 : 0.3) / texelKm)), east: y % 5 === 2 ? 3 * SOFT : 0 };
}

const original = Buffer.alloc(ROWS * WIDTH * 3);
for (let y = 0; y < ROWS; y++) {
    const { west, east } = y < STRIPE_ROWS ? stripe(y) : { west: 0, east: 0 };
    for (let x = 0; x < WIDTH; x++) {
        const fromSeam = x < WIDTH / 2 ? x + 1 : WIDTH - x, length = x < WIDTH / 2 ? east : west;
        // 1 inside the stripe, falling to the sea over the last texels.
        const share = Math.max(0, Math.min(1, (length + 1 - fromSeam) / (SOFT + 1)));
        const land = y >= STRIPE_ROWS && fromSeam <= 5;
        original.set(land ? PALE : sea(x, y).map((v, c) => Math.round(v + (PALE[c] - v) * share)), (y * WIDTH + x) * 3);
    }
}
const corrected = Buffer.from(original), result = correctStripe(corrected);

const texel = (px, x, y) => px.subarray((y * WIDTH + x) * 3, (y * WIDTH + x) * 3 + 3);
const row = (px, y) => px.subarray(y * WIDTH * 3, (y + 1) * WIDTH * 3);

test("every texel north of 83.6° N has the colour of the sea", () => {
    for (let y = 0; y < STRIPE_ROWS; y++)
        for (let x = 0; x < WIDTH; x++)
            for (let c = 0; c < 3; c++) {
                const value = corrected[(y * WIDTH + x) * 3 + c];
                if (Math.abs(value - SEA[c]) > NOISE + 1)
                    assert.fail(`row ${y}, column ${x}: ${[...texel(corrected, x, y)]}, the sea is ${SEA}`);
            }
});

test("no step is left across 180° or at the ends of the correction", () => {
    for (let y = 0; y < STRIPE_ROWS; y++)
        for (let x = 0; x < WIDTH; x++) {
            const a = texel(corrected, x, y), b = texel(corrected, (x + 1) % WIDTH, y);
            if (a.some((v, c) => Math.abs(v - b[c]) > 2 * NOISE + 1))
                assert.fail(`row ${y}, columns ${x} and ${(x + 1) % WIDTH}: ${[...a]} beside ${[...b]}`);
        }
});

test("only the stripe and a narrow edge beside it change", () => {
    const withEdge = (length) => length + Math.max(8, Math.ceil(length / 10));
    let changed = 0;
    for (let y = 0; y < STRIPE_ROWS; y++) {
        const { west, east } = stripe(y), first = withEdge(east), end = WIDTH - withEdge(west);
        const [before, after] = [original, corrected].map((px) => row(px, y).subarray(first * 3, end * 3));
        assert.ok(before.equals(after), `row ${y} changes outside its stripe`);
        for (let x = 0; x < WIDTH; x++)
            changed += !texel(original, x, y).equals(texel(corrected, x, y));
    }
    assert.equal(result.changed, changed);
    assert.equal(result.rows, STRIPE_ROWS - 1);
});

test("a row without a stripe does not change", () => {
    assert.ok(row(original, PLAIN_ROW).equals(row(corrected, PLAIN_ROW)));
});

test("pale land at 180° south of 83.6° N does not change", () => {
    assert.ok(original.subarray(STRIPE_ROWS * WIDTH * 3).equals(corrected.subarray(STRIPE_ROWS * WIDTH * 3)));
});

test("fewer rows than the stripe has are refused", () => {
    assert.throws(() => correctStripe(Buffer.alloc((STRIPE_ROWS - 1) * WIDTH * 3)), /not all there/);
});
