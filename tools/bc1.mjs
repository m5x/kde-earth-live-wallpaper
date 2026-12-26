// SPDX-License-Identifier: MIT
// BC1 (DXT1) encoding of colour maps and the packed mip pyramid of the Earth's day and night maps
// (tools/build-earth-maps.sh), and the BC3 (DXT5) file that joins such colour blocks with alpha blocks
// (tools/water-map.mjs, tools/detail-tiles.mjs). Pure Node.js without dependencies and deterministic: the same pixels
// give the same bytes. The files are written with the KTX 1.1 writer of tools/sky/milkyway.mjs.
//
// Qt Quick uploads only level 0 of a compressed texture, so the maps carry their smaller levels
// inside level 0: a packed pyramid (pyramidLayout), from which shaders/earth.frag picks the levels
// itself. See docs/renderer.md "Filtering" and "Textures".

import { ktx1 } from "./sky/milkyway.mjs";

export { GL_COMPRESSED_RGB_S3TC_DXT1_EXT, GL_RGB } from "./sky/milkyway.mjs";
/** The KTX internal format of BC1 blocks that hold sRGB-encoded colour, which the GPU decodes. */
export const GL_COMPRESSED_SRGB_S3TC_DXT1_EXT = 0x8c4c;
/** The KTX internal format and base format of BC3 blocks: linear colour with an alpha channel. */
export const GL_COMPRESSED_RGBA_S3TC_DXT5_EXT = 0x83f3, GL_RGBA = 0x1908;

// --- BC1 blocks ---------------------------------------------------------------------------------

/** Least-squares refinements of a block's two endpoints after the first guess. */
const REFINEMENTS = 3;
/** Power iterations for a block's principal axis. */
const POWER_ITERATIONS = 6;

/** The 8-bit values the GPU expands 5-bit and 6-bit channels to. */
const EXPAND5 = Float64Array.from({ length: 32 }, (_, i) => (i << 3) | (i >> 2));
const EXPAND6 = Float64Array.from({ length: 64 }, (_, i) => (i << 2) | (i >> 4));
/** The share of the first endpoint in palette step 0..3, the palette in order along the line. */
const SHARE = [1, 2 / 3, 1 / 3, 0];
/** The BC1 index of palette step 0..3: the endpoints are 0 and 1, the steps between them 2 and 3. */
const INDEX_OF_STEP = [0, 2, 3, 1];

const quantise = (v, steps) => Math.max(0, Math.min(steps, Math.round(v * steps / 255)));

/** The 5:6:5 value of an RGB colour of 0..255 floats, out of range values clamped. */
function to565(colour) {
    return (quantise(colour[0], 31) << 11) | (quantise(colour[1], 63) << 5) | quantise(colour[2], 31);
}

/**
 * The first guess of a block's endpoints: the block's extremes along its principal axis, the
 * direction in which its 16 colours spread most. block holds 16 RGB triples; the endpoints are
 * written to first and second.
 */
function principalEndpoints(block, first, second) {
    let meanR = 0, meanG = 0, meanB = 0;
    for (let k = 0; k < 48; k += 3) {
        meanR += block[k];
        meanG += block[k + 1];
        meanB += block[k + 2];
    }
    meanR /= 16;
    meanG /= 16;
    meanB /= 16;

    let rr = 0, rg = 0, rb = 0, gg = 0, gb = 0, bb = 0;   // the covariance matrix, unscaled
    for (let k = 0; k < 48; k += 3) {
        const r = block[k] - meanR, g = block[k + 1] - meanG, b = block[k + 2] - meanB;
        rr += r * r;
        rg += r * g;
        rb += r * b;
        gg += g * g;
        gb += g * b;
        bb += b * b;
    }

    // Power iteration from the grey axis, or, where the colours do not spread along it at all, from the
    // channel that varies most.
    let axisR = 1, axisG = 1, axisB = 1;
    if (rr + gg + bb > 0) {
        if (rr + rg + rb === 0 && rg + gg + gb === 0 && rb + gb + bb === 0) {
            axisR = rr >= gg && rr >= bb ? 1 : 0;
            axisG = axisR === 0 && gg >= bb ? 1 : 0;
            axisB = axisR === 0 && axisG === 0 ? 1 : 0;
        }
        for (let i = 0; i < POWER_ITERATIONS; i++) {
            const r = rr * axisR + rg * axisG + rb * axisB;
            const g = rg * axisR + gg * axisG + gb * axisB;
            const b = rb * axisR + gb * axisG + bb * axisB;
            const largest = Math.max(Math.abs(r), Math.abs(g), Math.abs(b));
            if (!(largest > 0))
                break;
            axisR = r / largest;
            axisG = g / largest;
            axisB = b / largest;
        }
    }

    const axisSquared = axisR * axisR + axisG * axisG + axisB * axisB;
    let lowest = Infinity, highest = -Infinity;
    for (let k = 0; k < 48; k += 3) {
        const along = ((block[k] - meanR) * axisR + (block[k + 1] - meanG) * axisG + (block[k + 2] - meanB) * axisB) / axisSquared;
        lowest = Math.min(lowest, along);
        highest = Math.max(highest, along);
    }
    first[0] = meanR + highest * axisR;
    first[1] = meanG + highest * axisG;
    first[2] = meanB + highest * axisB;
    second[0] = meanR + lowest * axisR;
    second[1] = meanG + lowest * axisG;
    second[2] = meanB + lowest * axisB;
}

/**
 * The endpoints that minimise the squared error of a block for the given palette steps (a least
 * squares fit per channel), written to first and second. False where the steps do not determine
 * them (all 16 texels on one step); the endpoints are then unchanged.
 */
function fitEndpoints(block, steps, first, second) {
    let aa = 0, ab = 0, bb = 0;
    const sumA = [0, 0, 0], sumB = [0, 0, 0];
    for (let i = 0; i < 16; i++) {
        const a = SHARE[steps[i]], b = 1 - a;
        aa += a * a;
        ab += a * b;
        bb += b * b;
        for (let c = 0; c < 3; c++) {
            sumA[c] += a * block[3 * i + c];
            sumB[c] += b * block[3 * i + c];
        }
    }
    const determinant = aa * bb - ab * ab;
    if (Math.abs(determinant) < 1e-9)
        return false;
    for (let c = 0; c < 3; c++) {
        first[c] = (sumA[c] * bb - sumB[c] * ab) / determinant;
        second[c] = (sumB[c] * aa - sumA[c] * ab) / determinant;
    }
    return true;
}

/**
 * Assigns every texel of a block its nearest colour on the line between the 5:6:5 endpoints c0 and
 * c1, written to steps (0 at c0 to 3 at c1). Returns the block's squared error.
 */
function assignSteps(block, c0, c1, palette, steps) {
    const r0 = EXPAND5[c0 >> 11], g0 = EXPAND6[(c0 >> 5) & 63], b0 = EXPAND5[c0 & 31];
    const r1 = EXPAND5[c1 >> 11], g1 = EXPAND6[(c1 >> 5) & 63], b1 = EXPAND5[c1 & 31];
    for (let j = 0; j < 4; j++) {
        palette[3 * j] = r0 * SHARE[j] + r1 * (1 - SHARE[j]);
        palette[3 * j + 1] = g0 * SHARE[j] + g1 * (1 - SHARE[j]);
        palette[3 * j + 2] = b0 * SHARE[j] + b1 * (1 - SHARE[j]);
    }
    let error = 0;
    for (let i = 0; i < 16; i++) {
        let nearest = 0, distance = Infinity;
        for (let j = 0; j < 4; j++) {
            const r = block[3 * i] - palette[3 * j];
            const g = block[3 * i + 1] - palette[3 * j + 1];
            const b = block[3 * i + 2] - palette[3 * j + 2];
            const d = r * r + g * g + b * b;
            if (d < distance) {
                distance = d;
                nearest = j;
            }
        }
        steps[i] = nearest;
        error += distance;
    }
    return error;
}

/**
 * BC1 blocks (8 bytes per 4×4 block, rows of blocks from the top) of an RGB image px (w·h·3 bytes),
 * w and h multiples of 4. Per block: the endpoints along the principal axis, then REFINEMENTS times
 * the least-squares endpoints for the steps just chosen; the attempt with the smallest squared error
 * after rounding to 5:6:5 is kept. Every block is in four-colour mode (c0 > c1), or has two equal
 * endpoints and only index 0, so that no texel takes the three-colour mode's black.
 */
export function encodeBc1(px, w, h) {
    const out = Buffer.alloc((w / 4) * (h / 4) * 8);
    const block = new Float64Array(48), palette = new Float64Array(12);
    const steps = new Uint8Array(16), bestSteps = new Uint8Array(16);
    const first = [0, 0, 0], second = [0, 0, 0];
    let o = 0;
    for (let by = 0; by < h; by += 4) {
        for (let bx = 0; bx < w; bx += 4, o += 8) {
            for (let y = 0; y < 4; y++) {
                const row = ((by + y) * w + bx) * 3;
                for (let k = 0; k < 12; k++)
                    block[12 * y + k] = px[row + k];
            }

            principalEndpoints(block, first, second);
            let bestError = Infinity, c0 = 0, c1 = 0;
            for (let attempt = 0; attempt <= REFINEMENTS; attempt++) {
                const a = to565(first), b = to565(second);
                const error = assignSteps(block, a, b, palette, steps);
                if (error < bestError) {
                    bestError = error;
                    c0 = a;
                    c1 = b;
                    bestSteps.set(steps);
                }
                if (bestError === 0 || !fitEndpoints(block, steps, first, second))
                    break;
            }

            const swapped = c0 < c1;
            let indices = 0;
            if (c0 !== c1)
                for (let i = 0; i < 16; i++)
                    indices |= INDEX_OF_STEP[swapped ? 3 - bestSteps[i] : bestSteps[i]] << (2 * i);
            out.writeUInt16LE(swapped ? c1 : c0, o);
            out.writeUInt16LE(swapped ? c0 : c1, o + 2);
            out.writeUInt32LE(indices >>> 0, o + 4);
        }
    }
    return out;
}

// --- The packed mip pyramid ---------------------------------------------------------------------

/**
 * The packed pyramid of a map w × w/2 with the levels 0 to last: { w, h, rects }, rects[l] = { x, y,
 * w, h } of level l in texels. Level 0 fills the top, the levels from 1 on stand side by side below
 * it, level l at x = w (1 − 2^(1 − l)); the rest of the lower part is unused.
 */
export function pyramidLayout(w, last) {
    const rects = [{ x: 0, y: 0, w, h: w / 2 }];
    for (let l = 1; l <= last; l++)
        rects.push({ x: w - w / 2 ** (l - 1), y: w / 2, w: w / 2 ** l, h: w / 2 ** (l + 1) });
    return { w, h: w * 3 / 4, rects };
}

/** The linear light of an sRGB byte. */
const LINEAR_OF_SRGB = Float64Array.from({ length: 256 }, (_, i) => {
    const c = i / 255;
    return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
});
/** The sRGB byte of linear light in steps of 1/65535. */
const SRGB_OF_LINEAR = Uint8Array.from({ length: 65536 }, (_, i) => {
    const l = i / 65535;
    return Math.round(255 * (l <= 0.0031308 ? 12.92 * l : 1.055 * l ** (1 / 2.4) - 0.055));
});

/**
 * The next smaller level of an RGB image: every texel is the average of 2×2 texels in linear light.
 * With srgb the bytes are sRGB-encoded, before and after; without it they are linear light.
 */
export function halve(px, w, h, srgb) {
    const halfW = w / 2, halfH = h / 2, out = Buffer.alloc(halfW * halfH * 3);
    for (let y = 0; y < halfH; y++) {
        for (let x = 0; x < halfW; x++) {
            for (let c = 0; c < 3; c++) {
                const i = (2 * y * w + 2 * x) * 3 + c;
                const a = px[i], b = px[i + 3], d = px[i + 3 * w], e = px[i + 3 * w + 3];
                out[(y * halfW + x) * 3 + c] = srgb
                    ? SRGB_OF_LINEAR[Math.round((LINEAR_OF_SRGB[a] + LINEAR_OF_SRGB[b] + LINEAR_OF_SRGB[d] + LINEAR_OF_SRGB[e]) / 4 * 65535)]
                    : (a + b + d + e + 2) >> 2;
            }
        }
    }
    return out;
}

/**
 * Packs an RGB map of w × w/2 texels and its levels 1 to last (each halve()d from the one above) as
 * pyramidLayout(w, last) places them, black elsewhere: { px, w, h, rects }.
 */
export function packPyramid(px, w, last, srgb) {
    const layout = pyramidLayout(w, last), out = Buffer.alloc(layout.w * layout.h * 3);
    let level = px;
    layout.rects.forEach((r, l) => {
        if (l > 0)
            level = halve(level, 2 * r.w, 2 * r.h, srgb);
        for (let y = 0; y < r.h; y++)
            level.copy(out, ((r.y + y) * layout.w + r.x) * 3, y * r.w * 3, (y + 1) * r.w * 3);
    });
    return { px: out, w: layout.w, h: layout.h, rects: layout.rects };
}

// --- BC3 files ----------------------------------------------------------------------------------

/**
 * The KTX 1.1 file of a BC3 picture of w × h texels: every block of 16 bytes is the alpha block of 8
 * bytes, then the colour block, which has the form of BC1 and is always read in four-colour mode. colour
 * holds the blocks of encodeBc1, alpha those of encodeAlpha (tools/water-map.mjs), both in the same order.
 */
export function bc3Ktx(w, h, colour, alpha) {
    const bytes = w * h / 2;
    if (colour.length !== bytes || alpha.length !== bytes)
        throw new Error(`${colour.length} bytes of colour and ${alpha.length} of alpha blocks, expected ${bytes} each for ${w}×${h}`);
    const blocks = Buffer.alloc(2 * bytes);
    for (let o = 0; o < bytes; o += 8) {
        alpha.copy(blocks, 2 * o, o, o + 8);
        colour.copy(blocks, 2 * o + 8, o, o + 8);
    }
    return ktx1(w, h, GL_COMPRESSED_RGBA_S3TC_DXT5_EXT, GL_RGBA, blocks);
}
