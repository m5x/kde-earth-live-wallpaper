// SPDX-License-Identifier: MIT
// NASA's ground picture of October 2004 as raw sRGB bytes, without its pale stripe beside 180°.
//
// From 83.6° N to the Pole the picture has a pale grey stripe in the dark sea along 180°: up to about 2 km wide on the
// ground west of 180°, with alternating pale and dark rows at its west edge, and a narrow soft edge east of it. It
// is a fault of the picture, not ice. In each row the stripe takes the colour of the sea on its two sides. No land
// lies in these rows near 180°, and every row south of them keeps its bytes.
//
// Both builds that read the picture take it from here: tools/build-earth-maps.sh for the shipped day map and
// tools/detail-tiles.mjs for the detail pack's day tiles. The file must have been verified against its pinned
// SHA-256 before (tools/earth-map-sources.sh). It needs Node.js and ImageMagick and is deterministic. See
// docs/development.md "Textures".
//
// Usage: node tools/day-picture.mjs <picture> <file for the 21600×10800 raw RGB texels>
import { execFileSync } from "node:child_process";
import { closeSync, fstatSync, openSync, readSync, writeSync } from "node:fs";

/** The picture's size: texels of 1/60°, the first at 90° N 180° W. */
export const WIDTH = 21600, HEIGHT = 10800;
/** The rows from the Pole to exactly 83.6° N. The stripe begins there; no row further south has it. */
export const STRIPE_ROWS = 384;

/** The height of a texel, and its width on the equator, in km. */
const TEXEL_KM = 111.195 / 60;
// The stripe is looked for on each side of 180° within this distance on the ground, which is a little more than its
// greatest width, and within this number of texels at least.
const SEARCH_KM = 2.2, SEARCH_TEXELS = 16;
// The sea beside the stripe: the median of this number of texels beyond the search.
const SEA_TEXELS = 32;
// A texel belongs to the stripe when a channel is more than this, of 255, above that sea. The sea itself varies
// by less from texel to texel; with 12 the palest rows near the Pole stay visible.
const BRIGHTER = 8;
// The soft edge beyond the last such texel: this number of texels, or this share of the stripe's length if that is
// more. With 4 texels a faint dotted line stays.
const EDGE_TEXELS = 8, EDGE_SHARE = 0.1;
// Each end of the line of colour is the mean of this number of texels.
const END_TEXELS = 8;

/**
 * Gives the pale stripe in px, the picture's first rows as RGB bytes (at least STRIPE_ROWS of them), the colour of the
 * sea beside it, in place. In each row the texels from the stripe's west end across 180° to its east end lie on a
 * straight line, per channel, between the sea west and the sea east of them; a row without a stripe stays.
 *
 * Returns the number of texels written, how many of them have another value, the number of rows, and the greatest
 * number of texels written west and east of 180° in a row.
 */
export function correctStripe(px) {
    if (px.length < STRIPE_ROWS * WIDTH * 3)
        throw new Error("the ground picture's first rows are not all there");
    const result = { written: 0, changed: 0, rows: 0, west: 0, east: 0 };
    for (let y = 0; y < STRIPE_ROWS; y++) {
        const offset = (x) => (y * WIDTH + (x + WIDTH) % WIDTH) * 3;
        // The values of a channel in `count` texels from x on, eastward (step 1) or westward (step -1).
        const values = (x, step, count, c) => Array.from({ length: count }, (_, i) => px[offset(x + step * i) + c]);
        const texelKm = TEXEL_KM * Math.cos((90 - (y + 0.5) / 60) * Math.PI / 180);
        const search = Math.ceil(Math.min(WIDTH / 3, Math.max(SEARCH_TEXELS, SEARCH_KM / texelKm)));

        // The texels to replace from 180° on in one direction, 0 without a stripe.
        const reach = (first, step) => {
            let length = 0;
            for (let c = 0; c < 3; c++) {
                const sea = values(first + step * search, step, SEA_TEXELS, c).sort((a, b) => a - b)[SEA_TEXELS / 2];
                length = Math.max(length, values(first, step, search, c).findLastIndex((v) => v - sea > BRIGHTER) + 1);
            }
            return length;
        };
        const stripeWest = reach(WIDTH - 1, -1), stripeEast = reach(0, 1);
        if (stripeWest === 0 && stripeEast === 0)
            continue;
        const withEdge = (length) => length + Math.max(EDGE_TEXELS, Math.ceil(EDGE_SHARE * length));
        const west = withEdge(stripeWest), east = withEdge(stripeEast), count = west + east;

        const line = [0, 1, 2].map((c) => {
            const mean = (x, step) => values(x, step, END_TEXELS, c).reduce((sum, v) => sum + v, 0) / END_TEXELS;
            const from = mean(WIDTH - 1 - west, -1), to = mean(east, 1);
            return (i) => Math.round(from + (to - from) * (i + 0.5) / count);
        });
        for (let i = 0; i < count; i++) {
            const at = offset(WIDTH - west + i), colour = line.map((value) => value(i));
            if (colour.some((v, c) => v !== px[at + c]))
                result.changed++;
            px.set(colour, at);
        }
        result.written += count;
        result.rows++;
        result.west = Math.max(result.west, west);
        result.east = Math.max(result.east, east);
    }
    return result;
}

/** Decodes the verified ground picture into a file of raw RGB texels, rows from the north, and corrects its stripe there. */
export function decodeDayPicture(picture, out) {
    execFileSync("magick", ["-limit", "memory", "8GiB", "-limit", "map", "16GiB", picture, "-depth", "8", "rgb:" + out],
        { stdio: "inherit" });
    const file = openSync(out, "r+");
    try {
        const { size } = fstatSync(file);
        if (size !== WIDTH * HEIGHT * 3)
            throw new Error(`${picture} gives ${size} bytes, expected ${WIDTH}x${HEIGHT} texels`);
        const px = Buffer.alloc(STRIPE_ROWS * WIDTH * 3);
        for (let done = 0; done < px.length;)
            done += readSync(file, px, done, px.length - done, done);
        const { written, changed, rows, west, east } = correctStripe(px);
        for (let done = 0; done < px.length;)
            done += writeSync(file, px, done, px.length - done, done);
        console.log(`day-picture: ${written} texels of the pale stripe beside 180° drawn in the sea's colour, ${changed} of them changed:` +
            ` ${rows} rows from the Pole to ${90 - STRIPE_ROWS / 60}° N, at most from ${(180 - west / 60).toFixed(2)}° E` +
            ` to ${(180 - east / 60).toFixed(2)}° W`);
    } finally {
        closeSync(file);
    }
}

if (import.meta.main) {
    const [picture, out] = process.argv.slice(2);
    if (!out) {
        console.error("usage: node tools/day-picture.mjs <picture> <raw RGB file>");
        process.exit(2);
    }
    decodeDayPicture(picture, out);
}
