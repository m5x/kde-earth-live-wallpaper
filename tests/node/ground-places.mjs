// SPDX-License-Identifier: MIT
// Places in the Arctic Ocean just west of 180° where NASA's ground picture has a pale stripe and the maps made from it
// have the colour of the sea (tools/day-picture.mjs). For the package's day map (earthmaps.test.mjs) and for the day
// tiles of the detail pack (tests/pack/ground.test.mjs).
import assert from "node:assert/strict";
import { bilinear } from "./water-places.mjs";

/** An sRGB value, 0 to 1, in linear light, and back. */
export const decode = (c) => (c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4));
export const encode = (l) => (l <= 0.0031308 ? 12.92 * l : 1.055 * Math.pow(l, 1 / 2.4) - 0.055);

/**
 * The colour, [r, g, b] in 0..255, of an sRGB map of w × h texels at u, v in 0..1, read as the GPU does: bilinearly in
 * linear light. texel(x, y) gives a texel's three sRGB values, 0..255.
 */
export function colourAt(texel, w, h, u, v) {
    return [0, 1, 2].map((c) => 255 * encode(bilinear((x, y) => decode(texel(x, y)[c] / 255), w, h, u, v)));
}

/**
 * The most that a channel may differ, of 255. Elsewhere on these two parallels the sea half a degree apart differs by
 * 10.9 in the day map and 11.7 in the tiles at the 95th percentile; the stripe differs from the sea by 79 and more.
 */
const MOST = 12;

/** Each place, degrees north and east, with the longitude of the sea it is compared with. */
export const GROUND = [
    { name: "85.3° N across 180°", lat: 85.3, lon: 179.95, sea: -179.95 },
    { name: "85.3° N and half a degree to the west", lat: 85.3, lon: 179.95, sea: 179.45 },
    { name: "89.95° N across 180°", lat: 89.95, lon: 179.95, sea: -179.95 },
    { name: "89.95° N and half a degree to the west", lat: 89.95, lon: 179.95, sea: 179.45 },
    // Near the Pole the picture's stripe is wider than half a degree; this sea is outside it.
    { name: "89.95° N and 30° to the west", lat: 89.95, lon: 179.95, sea: 149.95 },
];

/** Fails unless the colour of a place is that of the sea it is compared with. */
export function assertSameSea(colour, sea) {
    const difference = Math.max(...colour.map((v, c) => Math.abs(v - sea[c]))), text = (rgb) => rgb.map((v) => v.toFixed(1)).join(", ");
    assert.ok(difference <= MOST, `${text(colour)} beside sea of ${text(sea)}: ${difference.toFixed(1)}, expected at most ${MOST}`);
}
