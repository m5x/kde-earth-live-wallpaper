// SPDX-License-Identifier: MIT
// The pictures relief-water.ktx and relief-water-coarse.ktx of the package (tools/build-textures.sh): red and
// green hold the relief, alpha the water of the exact water map tools/water/water-2004.png
// (tools/build-water-map.sh). Pure Node.js; ImageMagick (magick) only decodes the exact map. Deterministic:
// the same files give the same bytes.
//
// The water is stored so that a shader draws sharp shores from few texels: read bilinearly and put through the
// smooth step from WATER_FROM to WATER_FULL, the values come as close as possible to the exact map (fitWater).
// Water much smaller than a texel is spread over a few texels instead (spreadScraps), so that it does not show as a
// bright line or star narrower than the map's texels.
// In the smaller levels the step of a value is the share of water below it (waterPyramid). tools/detail-tiles.mjs
// fits and encodes the water of the detail pack's night tiles with the same functions.
//
// Run directly, it writes both pictures:
//
//     node tools/water-map.mjs <rgb file of the relief> <relief-water.ktx> <relief-water-coarse.ktx>
//
// The rgb file holds 2048×1024 raw RGB texels, red and green the normal map's x and y. A run takes about one and
// a half minutes and 1 GB of memory. See docs/renderer.md "Textures" and docs/development.md "Textures".
import { execFileSync } from "node:child_process";
import { readFileSync, writeFileSync } from "node:fs";
import { resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { bc3Ktx, encodeBc1, pyramidLayout } from "./bc1.mjs";

/** The size of the exact water map: texels of 1/60°, the first at 90° N 180° W. */
export const EXACT_WIDTH = 21600, EXACT_HEIGHT = 10800;
/** The value where the step begins to call a place water, and the value from which it is all water. */
export const WATER_FROM = 0.25, WATER_FULL = 0.75;
/** The rounds of fitWater. */
export const FIT_ROUNDS = 25;
/**
 * A scrap of water, which spreadScraps softens: its highest value stays below SCRAP_VALUE, and it holds less water than
 * SCRAP_WATER texels. A single texel of 0.65 among dry ones shows half of its light or more over half a texel, one of a
 * lower value over less. Larger limits blur short rivers, smaller ones leave stars and dashes of light on the land.
 */
const SCRAP_VALUE = 0.65, SCRAP_WATER = 0.5;

/** The size of the relief's source in texels. */
const RELIEF_WIDTH = 2048, RELIEF_HEIGHT = 1024;
/** Both pictures: the width of level 0 and the last level, whose blocks are still whole. */
const FINE = { width: 4096, last: 8 }, COARSE = { width: 1536, last: 6 };

/** The bytes of the exact water map, one per texel, 255 = all water. */
export function readExactWater(file = fileURLToPath(new URL("water/water-2004.png", import.meta.url))) {
    const px = execFileSync("magick", [file, "-depth", "8", "gray:-"], { maxBuffer: 2 ** 29 });
    if (px.length !== EXACT_WIDTH * EXACT_HEIGHT)
        throw new Error(`${file} has ${px.length} texels, expected ${EXACT_WIDTH}×${EXACT_HEIGHT}`);
    return px;
}

// --- The step -----------------------------------------------------------------------------------

/** The share of water that a value stands for, both 0 to 1. */
export function waterStep(value) {
    const t = Math.max(0, Math.min(1, (value - WATER_FROM) / (WATER_FULL - WATER_FROM)));
    return t * t * (3 - 2 * t);
}

/** The value whose step is a share of water above 0: the inverse of waterStep. */
export function waterValue(share) {
    const t = 0.5 - Math.sin(Math.asin(1 - 2 * Math.min(1, share)) / 3);
    return WATER_FROM + (WATER_FULL - WATER_FROM) * t;
}

// --- Other sizes of a map -----------------------------------------------------------------------

/**
 * A map of W × H values reduced to w × h: every texel is the average of the area it covers, texels at its
 * edge by the part inside. Any ratio of 1 and above.
 */
function areaAverage(map, W, H, w, h) {
    // Which texels k of N an area average over n texels takes, for which texel i, and with which part.
    const shares = (N, n) => {
        const list = [], size = N / n;
        for (let i = 0; i < n; i++) {
            const from = i * size, to = (i + 1) * size;
            for (let k = Math.floor(from); k < Math.min(N, Math.ceil(to)); k++)
                list.push({ i, k, part: (Math.min(k + 1, to) - Math.max(k, from)) / size });
        }
        return list;
    };
    const columns = shares(W, w), rows = new Float32Array(w * H), out = new Float32Array(w * h);
    for (let y = 0; y < H; y++)
        for (const { i, k, part } of columns)
            rows[y * w + i] += part * map[y * W + k];
    for (const { i, k, part } of shares(H, h))
        for (let x = 0; x < w; x++)
            out[i * w + x] += part * rows[k * w + x];
    return out;
}

/**
 * Where the centres of N texels lie between those of n texels along the same side of a map: texel i reads
 * first[i] with 1 − part[i] and second[i] with part[i]. With wrap the side is a circle of latitude, without it
 * the outermost texels reach to the poles.
 */
function bilinearAxis(n, N, wrap) {
    const first = new Int32Array(N), second = new Int32Array(N), part = new Float32Array(N);
    const inside = (k) => (wrap ? (k + n) % n : Math.max(0, Math.min(n - 1, k)));
    for (let i = 0; i < N; i++) {
        const at = (i + 0.5) * n / N - 0.5, before = Math.floor(at);
        first[i] = inside(before);
        second[i] = inside(before + 1);
        part[i] = at - before;
    }
    return { first, second, part };
}

/** A map of w × h values read bilinearly at the centres of W × H texels. */
export function readBilinear(map, w, h, W, H) {
    const X = bilinearAxis(w, W, true), Y = bilinearAxis(h, H, false), out = new Float32Array(W * H);
    for (let y = 0; y < H; y++) {
        const upper = Y.first[y] * w, lower = Y.second[y] * w, fy = Y.part[y];
        for (let x = 0; x < W; x++) {
            const i = X.first[x], j = X.second[x], fx = X.part[x];
            out[y * W + x] = (map[upper + i] * (1 - fx) + map[upper + j] * fx) * (1 - fy)
                + (map[lower + i] * (1 - fx) + map[lower + j] * fx) * fy;
        }
    }
    return out;
}

/** The nearest whole number; a half goes to the even one, so that averages of whole numbers do not grow. */
function roundToEven(v) {
    const down = Math.floor(v), rest = v - down;
    return rest > 0.5 || (rest === 0.5 && down % 2 === 1) ? down + 1 : down;
}

/** The next smaller level of a map of w × h values: every texel the average of 2×2. */
function halveValues(map, w, h) {
    const out = new Float32Array(w * h / 4);
    for (let y = 0; y < h / 2; y++) {
        for (let x = 0; x < w / 2; x++) {
            const i = 2 * y * w + 2 * x;
            out[y * w / 2 + x] = (map[i] + map[i + 1] + map[i + w] + map[i + w + 1]) / 4;
        }
    }
    return out;
}

// --- The water ----------------------------------------------------------------------------------

/**
 * Fits a map of w × w/2 values, 0 to 1, to the exact map (W × H bytes, 255 = all water): read bilinearly at the
 * texels of the exact map and put through the step, they have the smallest squared error against it. A gradient
 * descent with momentum over `rounds` rounds, the first of which is the start, the average of the area. Scraps of water
 * are spread at the end (spreadScraps).
 */
export function fitWater(exact, W, H, w, rounds = FIT_ROUNDS) {
    const h = w / 2, X = bilinearAxis(w, W, true), Y = bilinearAxis(h, H, false);
    const values = areaAverage(exact, W, H, w, h).map((v) => v / 255);
    const change = new Float32Array(w * h), gradient = new Float32Array(w * h), rowGradient = new Float32Array(w);
    const width = WATER_FULL - WATER_FROM;
    const MOMENTUM = 0.7;
    // The curvature of the squared error at a typical texel, which sets the length of a step of the descent.
    const curvature = (W / w) * (H / h) * 0.44 * (1.5 / width) ** 2;
    // Beside the step its slope is 0 and a wrong value would never move, so there and at the step's ends the
    // slope counts as at least this much, for errors above the tolerance.
    const LEAST_SLOPE = 0.5, TOLERANCE = 0.02;

    for (let round = 1; round < rounds; round++) {
        gradient.fill(0);
        for (let y = 0; y < H; y++) {
            const upper = Y.first[y] * w, lower = Y.second[y] * w, fy = Y.part[y];
            rowGradient.fill(0);
            for (let x = 0; x < W; x++) {
                const i = X.first[x], j = X.second[x], fx = X.part[x];
                const value = (values[upper + i] * (1 - fx) + values[upper + j] * fx) * (1 - fy)
                    + (values[lower + i] * (1 - fx) + values[lower + j] * fx) * fy;
                const t = (value - WATER_FROM) / width;
                const share = t <= 0 ? 0 : t >= 1 ? 1 : t * t * (3 - 2 * t);
                const error = share - exact[y * W + x] / 255;
                let slope = 0;
                if (t > 0 && t < 1)
                    slope = Math.max(LEAST_SLOPE, 6 * t * (1 - t) / width);
                else if ((t <= 0 && error < -TOLERANCE) || (t >= 1 && error > TOLERANCE))
                    slope = LEAST_SLOPE;
                if (slope !== 0 && error !== 0) {
                    rowGradient[i] += error * slope * (1 - fx);
                    rowGradient[j] += error * slope * fx;
                }
            }
            for (let x = 0; x < w; x++) {
                gradient[upper + x] += rowGradient[x] * (1 - fy);
                gradient[lower + x] += rowGradient[x] * fy;
            }
        }
        for (let i = 0; i < values.length; i++) {
            change[i] = MOMENTUM * change[i] - gradient[i] / curvature;
            values[i] = Math.max(0, Math.min(1, values[i] + change[i]));
        }
    }
    return spreadScraps(values, w);
}

/** Where cellWater reads the square between four texels, along each side. */
const CELL_POINTS = Array.from({ length: 8 }, (_, i) => (i + 0.5) / 8);

/** The water between the centres of four texels, in texels: the step of the bilinear mix of their values. */
function cellWater(a, b, c, d) {
    if (Math.max(a, b, c, d) <= WATER_FROM)
        return 0;
    let sum = 0;
    for (const fy of CELL_POINTS)
        for (const fx of CELL_POINTS)
            sum += waterStep((a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy);
    return sum / CELL_POINTS.length ** 2;
}

/**
 * Fitted values of w × w/2 texels in which every scrap of water keeps its light but shows wider. A scrap is a group of
 * touching texels above WATER_FROM with less water than a texel can hold: of its values only the tips reach over
 * WATER_FROM, and read bilinearly a tip is a line or a star far narrower than a texel. The dry texels around a scrap are
 * raised to WATER_FROM, so that its light falls off over a whole texel, and its own values are lowered until it holds as
 * much water as before. Texels that also touch other water stay, so that no bank moves.
 */
export function spreadScraps(values, w) {
    const h = values.length / w;
    // The texels at most `reach` away from texel i in x and y; the map is a circle in x.
    const around = (i, reach) => {
        const list = [], x = i % w, y = (i - x) / w;
        for (let v = Math.max(0, y - reach); v <= Math.min(h - 1, y + reach); v++)
            for (let u = x - reach; u <= x + reach; u++)
                list.push(v * w + (u + w) % w);
        return list;
    };
    // The water that the values at(i) hold in the squares beside the texels given.
    const waterBeside = (texels, at) => {
        let sum = 0;
        for (const i of new Set(texels.flatMap((k) => around(k, 1)))) {
            const east = i - i % w + (i + 1) % w;
            if (i + w < values.length)
                sum += cellWater(at(i), at(east), at(i + w), at(east + w));
        }
        return sum;
    };

    const seen = new Uint8Array(values.length), scraps = [];
    for (let start = 0; start < values.length; start++) {
        if (seen[start] || values[start] <= WATER_FROM)
            continue;
        const group = [start];
        let highest = 0;
        seen[start] = 1;
        for (let k = 0; k < group.length; k++) {
            highest = Math.max(highest, values[group[k]]);
            for (const i of around(group[k], 1)) {
                if (!seen[i] && values[i] > WATER_FROM) {
                    seen[i] = 1;
                    group.push(i);
                }
            }
        }
        if (highest < SCRAP_VALUE) {
            const own = new Set(group);
            if (waterBeside(group, (i) => (own.has(i) || values[i] <= WATER_FROM ? values[i] : 0)) < SCRAP_WATER)
                scraps.push(own);
        }
    }

    const inScrap = new Uint8Array(values.length), out = Float32Array.from(values);
    for (const scrap of scraps)
        for (const i of scrap)
            inScrap[i] = 1;
    for (const scrap of scraps) {
        const rim = new Set([...scrap].flatMap((i) => around(i, 1))
            .filter((i) => values[i] <= WATER_FROM && around(i, 1).every((k) => values[k] <= WATER_FROM || inScrap[k])));
        const spread = [...scrap, ...rim];
        const lowered = (part) => (i) => (scrap.has(i) ? WATER_FROM + part * (values[i] - WATER_FROM) : rim.has(i) ? WATER_FROM : out[i]);
        const water = waterBeside(spread, (i) => out[i]);
        let least = 0, most = 1;
        for (let round = 0; round < 20; round++) {
            const part = (least + most) / 2;
            if (waterBeside(spread, lowered(part)) < water)
                least = part;
            else
                most = part;
        }
        const at = lowered(most);
        for (const i of spread)
            out[i] = at(i);
    }
    return out;
}

/**
 * The packed pyramid (pyramidLayout) of fitted values of w × w/2 as bytes, 0 where it is unused: { px, w, h,
 * rects }. Level 0 holds the values; the smaller levels hold the value whose step is the average of the step
 * over the texels of level 0 below, and 0 where that is no water. The averages are rounded once, at the end.
 */
export function waterPyramid(values, w, last) {
    const { h, rects } = pyramidLayout(w, last), px = Buffer.alloc(w * h);
    let shares = values.map(waterStep);
    rects.forEach((r, l) => {
        if (l > 0)
            shares = halveValues(shares, 2 * r.w, 2 * r.h);
        for (let y = 0; y < r.h; y++) {
            for (let x = 0; x < r.w; x++) {
                const i = y * r.w + x;
                const value = l === 0 ? values[i] : shares[i] > 0 ? waterValue(shares[i]) : 0;
                px[(r.y + y) * w + r.x + x] = roundToEven(255 * value);
            }
        }
    });
    return { px, w, h, rects };
}

/** The offsets of the lower and of the upper end from the block's extremes that encodeAlpha tries. */
const END_TRIALS = 5;

/**
 * Alpha blocks of BC3 (8 bytes per 4×4 block, rows of blocks from the top) of w × h bytes, w and h multiples of
 * 4. A block has two ends and, for each texel, one of eight values: either both ends and six values between
 * them, or both ends, four values between them, 0 and 255. Of both kinds, with the ends at the block's extremes
 * and a few values inside them, the one with the smallest squared error is kept.
 */
export function encodeAlpha(px, w, h) {
    const out = Buffer.alloc(w * h / 2);
    const block = new Float64Array(16), palette = new Float64Array(8), best = new Float64Array(8);
    let o = 0;
    for (let by = 0; by < h; by += 4) {
        for (let bx = 0; bx < w; bx += 4, o += 8) {
            // The extremes of the block, and those of its values other than 0 and 255.
            let lowest = 255, highest = 0, innerLowest = 255, innerHighest = 0;
            for (let k = 0; k < 16; k++) {
                const v = px[(by + (k >> 2)) * w + bx + (k & 3)];
                block[k] = v;
                lowest = Math.min(lowest, v);
                highest = Math.max(highest, v);
                if (v > 0 && v < 255) {
                    innerLowest = Math.min(innerLowest, v);
                    innerHighest = Math.max(innerHighest, v);
                }
            }
            if (lowest === highest) {
                out[o] = out[o + 1] = lowest;   // index 0 for every texel
                continue;
            }
            if (innerHighest < innerLowest) {
                innerLowest = lowest;
                innerHighest = highest;
            }

            let least = Infinity;
            for (const withExtremes of [false, true]) {
                const from = withExtremes ? innerLowest : lowest, to = withExtremes ? innerHighest : highest;
                const step = Math.max(1, (to - from) >> 5);
                for (let i = 0; i < END_TRIALS; i++) {
                    for (let j = 0; j < END_TRIALS; j++) {
                        const low = from + i * step, high = to - j * step;
                        // The order of the ends tells the kinds apart: higher end first, no extremes.
                        if (high < low || (!withExtremes && high === low))
                            continue;
                        if (withExtremes) {
                            palette[0] = low;
                            palette[1] = high;
                            for (let k = 1; k < 5; k++)
                                palette[k + 1] = ((5 - k) * low + k * high) / 5;
                            palette[6] = 0;
                            palette[7] = 255;
                        } else {
                            palette[0] = high;
                            palette[1] = low;
                            for (let k = 1; k < 7; k++)
                                palette[k + 1] = ((7 - k) * high + k * low) / 7;
                        }
                        let error = 0;
                        for (let k = 0; k < 16 && error < least; k++)
                            error += (block[k] - palette[nearest(palette, block[k])]) ** 2;
                        if (error < least) {
                            least = error;
                            best.set(palette);
                        }
                    }
                }
            }

            out[o] = best[0];
            out[o + 1] = best[1];
            // 3 bits per texel, the first texel lowest: 8 texels fill 3 bytes.
            for (let half = 0; half < 2; half++) {
                let bits = 0;
                for (let k = 0; k < 8; k++)
                    bits |= nearest(best, block[8 * half + k]) << (3 * k);
                out.writeUIntLE(bits, o + 2 + 3 * half, 3);
            }
        }
    }
    return out;
}

/** The index of the first of eight values that is closest to v. */
function nearest(palette, v) {
    let index = 0, distance = Infinity;
    for (let c = 0; c < 8; c++) {
        const d = Math.abs(v - palette[c]);
        if (d < distance) {
            distance = d;
            index = c;
        }
    }
    return index;
}

// --- The relief ---------------------------------------------------------------------------------

/**
 * The packed pyramid of the relief as RGB bytes, black where it is unused: { px, w, h, rects }. source is the
 * normal map, 2048×1024 RGB bytes with x in red and y in green. Level 0 is read bilinearly for a wider picture
 * and averaged by area for a narrower one, each smaller level averages 2×2 texels of the one above, and the
 * averages are rounded once, at the end. Blue carries no data. It is the mean of red and green, because colours
 * close to one line leave the block encoder less error.
 */
export function reliefPyramid(source, w, last) {
    if (source.length !== RELIEF_WIDTH * RELIEF_HEIGHT * 3)
        throw new Error(`the relief has ${source.length} bytes, expected ${RELIEF_WIDTH}×${RELIEF_HEIGHT} RGB texels`);
    const { h, rects } = pyramidLayout(w, last), px = Buffer.alloc(w * h * 3);
    let levels = [0, 1].map((channel) => {
        const map = Float32Array.from({ length: RELIEF_WIDTH * RELIEF_HEIGHT }, (_, i) => source[3 * i + channel]);
        return w > RELIEF_WIDTH
            ? readBilinear(map, RELIEF_WIDTH, RELIEF_HEIGHT, w, w / 2)
            : areaAverage(map, RELIEF_WIDTH, RELIEF_HEIGHT, w, w / 2);
    });
    rects.forEach((r, l) => {
        if (l > 0)
            levels = levels.map((map) => halveValues(map, 2 * r.w, 2 * r.h));
        const [red, green] = levels;
        for (let y = 0; y < r.h; y++) {
            for (let x = 0; x < r.w; x++) {
                const i = y * r.w + x, o = ((r.y + y) * w + r.x + x) * 3;
                px[o] = roundToEven(red[i]);
                px[o + 1] = roundToEven(green[i]);
                px[o + 2] = roundToEven((red[i] + green[i]) / 2);
            }
        }
    });
    return { px, w, h, rects };
}

// --- The pictures -------------------------------------------------------------------------------

/** The bytes of a KTX file of relief and water, level 0 of `width` × width/2 texels and levels down to `last`. */
export function reliefWaterKtx(relief, exact, { width, last }) {
    const colour = reliefPyramid(relief, width, last);
    const water = waterPyramid(fitWater(exact, EXACT_WIDTH, EXACT_HEIGHT, width), width, last);
    return bc3Ktx(water.w, water.h, encodeBc1(colour.px, colour.w, colour.h), encodeAlpha(water.px, water.w, water.h));
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
    const [reliefFile, fineFile, coarseFile] = process.argv.slice(2);
    if (!coarseFile) {
        console.error("usage: node tools/water-map.mjs <rgb file of the relief> <relief-water.ktx> <relief-water-coarse.ktx>");
        process.exit(2);
    }
    try {
        const relief = readFileSync(reliefFile), exact = readExactWater();
        for (const [file, picture] of [[fineFile, FINE], [coarseFile, COARSE]]) {
            const start = Date.now();
            writeFileSync(file, reliefWaterKtx(relief, exact, picture));
            console.log(`water-map: ${picture.width} texels wide, made in ${((Date.now() - start) / 1000).toFixed(0)} s`);
        }
    } catch (error) {
        console.error(`water-map: FAIL: ${error.message}`);
        process.exit(1);
    }
}
