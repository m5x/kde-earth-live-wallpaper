// SPDX-License-Identifier: MIT
// The shipped night map package/contents/textures/night-linear.png (tools/build-textures.sh):
// an 8-bit RGB PNG of 4096×2048 without colour chunks (no decoder re-applies a gamma), holding
// upstream's sRGB night map converted to linear light with the exact piecewise sRGB curve, as
// earth.frag samples it raw (docs/renderer.md "Colour").
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { readPng } from "./sky-files.mjs";

const path = fileURLToPath(new URL("../../package/contents/textures/night-linear.png", import.meta.url));
const png = readPng(readFileSync(path));

const decode = (c) => (c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4));

test("night-linear.png is a 4096×2048 8-bit RGB PNG without colour chunks", () => {
    assert.equal(png.w, 4096);
    assert.equal(png.h, 2048);
    assert.equal(png.bitDepth, 8);
    assert.equal(png.colourType, 2);
    assert.equal(png.interlace, 0);
    assert.deepEqual([...new Set(png.chunks)], ["IHDR", "IDAT", "IEND"]);
});

// Texels (x, y) of upstream's web/textures/night.jpg at Earth Now commit
// 3688d667ab5c31df7db08966ccb49c839b381006 (SHA-256 32fe7e4b…c48e5, the pin in
// tools/build-textures.sh) and their sRGB bytes, decoded with ImageMagick (magick night.jpg
// -depth 8 rgb:-). nl is the weighted linear brightness cityLights() thresholds at 0.12..0.45.
const anchors = [
    { name: "Cairo, bright light (nl 0.98)", x: 2403, y: 681, srgb: [255, 254, 248] },
    { name: "Nile delta, at the lights threshold (nl 0.120)", x: 2386, y: 672, srgb: [110, 93, 86] },
    { name: "Sahara, faint terrain (nl 0.023)", x: 2184, y: 762, srgb: [38, 34, 61] },
    { name: "Atlantic, ocean (nl 0.002)", x: 1706, y: 1024, srgb: [5, 5, 15] },
];

for (const a of anchors) {
    test(`night-linear.png holds the linear value of ${a.name}`, () => {
        const o = (a.y * png.w + a.x) * 3;
        const shipped = [png.px[o], png.px[o + 1], png.px[o + 2]];
        const expected = a.srgb.map((s) => Math.round(255 * decode(s / 255)));
        for (let c = 0; c < 3; c++)
            assert.ok(Math.abs(shipped[c] - expected[c]) <= 1,
                `channel ${c}: shipped ${JSON.stringify(shipped)}, expected ${JSON.stringify(expected)}`);
    });
}
