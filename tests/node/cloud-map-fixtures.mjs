// SPDX-License-Identifier: MIT
// Generated cloud maps in the form of the live cloud server's, for the tests of
// package/contents/ui/cloudpack.mjs (tests/node/cloudpack.test.mjs) and of the globe shader's sampling
// (tests/render/clouds-fixtures.mjs): grey, twice as wide as high, the rows beyond 67.5° of latitude the
// mirror image of the rows below, faded to grey 232 between 76.5° and 87°. ImageMagick writes the JPEGs.
import { execFileSync } from "node:child_process";

/** The grey of the server's map at the poles. */
export const POLE_GREY = 232;

/** The share of POLE_GREY at a latitude in degrees. */
export function poleShare(lat) {
    const t = Math.min(1, Math.max(0, (Math.abs(lat) - 76.5) / 10.5));
    return t * t * (3 - 2 * t);
}

/** Waves of several lengths along both axes; w and h: the map's size. */
export function waves(x, y, w, h) {
    const u = 2 * Math.PI * x / w, v = 2 * Math.PI * y / h;
    return 128 + 52 * Math.sin(18 * u + 11 * v) + 45 * Math.sin(5 * u - 6 * v) + 20 * Math.sin(97 * u) * Math.cos(53 * v);
}

/** Hard-edged squares in five greys, 256 × 128 over the map. */
export function blocks(x, y, w, h) {
    const cx = Math.floor(x * 256 / w), cy = Math.floor(y * 128 / h);
    return [0, 255, 40, 190, 110][(cx * 7 + cy * 3 + (cx * cy) % 11) % 5];
}

/**
 * A map of w × w / 2 texels as bytes, row by row: value(x, y, w, h) in the rows within 67.5°, mirrored
 * beyond, and faded to POLE_GREY.
 */
export function greyMap(value, w) {
    const h = w / 2, top = h / 8, out = Buffer.alloc(w * h);
    for (let y = 0; y < h; y++) {
        const row = y < top ? 2 * top - 1 - y : y >= h - top ? 2 * (h - top) - 1 - y : y;
        const share = poleShare(90 - 180 * (y + 0.5) / h);
        for (let x = 0; x < w; x++)
            out[y * w + x] = Math.max(0, Math.min(255, Math.round(value(x, row, w, h) * (1 - share) + POLE_GREY * share)));
    }
    return out;
}

/** The arguments of ImageMagick that make each form of the file, baseline and of quality 100. */
export const FORMS = {
    // Three components of which two are empty, with the standard's code tables, as the server's files.
    colour: ["-type", "TrueColor", "-sampling-factor", "1x1", "-define", "jpeg:optimize-coding=false"],
    grey: ["-type", "Grayscale", "-define", "jpeg:optimize-coding=false"],
    ownTables: ["-type", "TrueColor", "-sampling-factor", "1x1", "-define", "jpeg:optimize-coding=true"]
};

/** A JPEG file (a Uint8Array) of the pixels, one byte each or three with channels 3. */
export function jpeg(pixels, w, h, args, channels) {
    const input = channels === 3 ? "rgb:-" : "gray:-";
    const out = execFileSync("magick", ["-size", w + "x" + h, "-depth", "8", input, "-strip", "-interlace", "none",
        ...(channels === 3 ? [] : ["-colorspace", "sRGB"]), "-quality", "100", ...args, "jpg:-"], { input: pixels, maxBuffer: 1 << 30 });
    return new Uint8Array(out);
}

/** The red, green and blue bytes of a picture file. */
export function decoded(bytes) {
    return execFileSync("magick", ["-", "-depth", "8", "rgb:-"], { input: bytes, maxBuffer: 1 << 30 });
}
