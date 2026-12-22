// SPDX-License-Identifier: MIT
//
// The aurora forecast for Earth Live: the fetch policy for NOAA's OVATION aurora forecast, the
// parsing of its file into a complete 360 × 181 grid, the picture the globe's shader samples (the
// grid in ten blocks side by side and the ridge of the north and the south oval in one 4096 × 19
// 24-bit BMP, as a data: URL),
// the cap bound, the staleness rule, and the agent that decides every request for all views of one
// QML engine. One conditional GET per 30-minute window (If-None-Match and If-Modified-Since; the
// server answers 304 without a body when nothing changed), a random offset per process inside each
// window, failures back off from 1 to 60 minutes, no disk cache; a forecast is shown only until 30
// minutes past its Forecast Time. It reads no clock, does no I/O and uses no QML globals: the layer
// passes the scheduler's instant into every call and performs the requests the agent asks for
// through the callbacks it registered, and aurora-worker.mjs runs the request, the parsing and the
// encoding in a WorkerScript. auroraUniforms gives the globe shader's aurora uniforms for a scheduler
// update (docs/renderer.md "Auroras"). See docs/aurora-data.md.
//
// The forecast is published by NOAA's Space Weather Prediction Center (SWPC),
// https://services.swpc.noaa.gov/json/ovation_aurora_latest.json.
//
// The quantisation (round(v · 2.55) of the value clamped to 0 … 100), the ridge (computeRidge) and
// the geomagnetic poles are those of Earth Now's setOvation, computeRidge and AURORA table
// (https://github.com/Hensobo/earth-now, commit 3688d667ab5c31df7db08966ccb49c839b381006,
// web/index.html), Copyright (c) 2026 Henning Sobota, MIT License; full text in the repository's
// LICENSE file. The window, offset, due-time, conditional-header and base64 functions are the Sun
// image's (sunimage.mjs); the backoff and the GET time limit are the live clouds' (clouds.mjs).
//
// The file is an ECMAScript module that Node imports natively and QML imports with
// `import "aurora.mjs" as Aurora`. No top-level await, no `import.meta`. QML evaluates a module
// once per engine, so `sharedAgent` is shared by every view of the engine.

import { checkOffsetMs, dueTime, conditionalHeaders, dataUrl } from "./sunimage.mjs";
import { backoffMs, BACKOFF_MAX_MS, GET_TIMEOUT_MS } from "./clouds.mjs";

const freeze = Object.freeze;
const MINUTE_MS = 60 * 1000;
const DEG = Math.PI / 180;

// --- The file and the policy ------------------------------------------------------------------

/** NOAA SWPC's latest OVATION aurora forecast, a JSON file. */
export const OVATION_URL = "https://services.swpc.noaa.gov/json/ovation_aurora_latest.json";
/** The check interval, minutes: one check per window of this length, aligned to UTC. */
export const CHECK_INTERVAL_MIN = 30;
/** Real-time limit of a GET, ms: the live clouds' GET limit (clouds.mjs GET_TIMEOUT_MS). */
export const REQUEST_TIMEOUT_MS = GET_TIMEOUT_MS;
/** A forecast is shown until this long after the file's Forecast Time, ms. */
export const STALE_AFTER_FORECAST_MS = 30 * MINUTE_MS;

/** Whether a forecast whose file has the Forecast Time forecastMs may be shown at now. */
export function fresh(forecastMs, now) {
    return isFinite(forecastMs) && now <= forecastMs + STALE_AFTER_FORECAST_MS;
}

/** The last instant at which a forecast with the Forecast Time forecastMs is fresh. */
export function staleAt(forecastMs) {
    return forecastMs + STALE_AFTER_FORECAST_MS;
}

// --- The grid ------------------------------------------------------------------------------------

/** The grid's width: longitudes 0 … 359° E, one per degree. */
export const GRID_W = 360;
/** The grid's height: latitudes −90 … 90°, one per degree. */
export const GRID_H = 181;
/** The quantised grid's columns: the grid's and column 0 repeated as column 360. */
export const GRID_COLUMNS = 361;
/**
 * The picture holds the quantised grid in GRID_BLOCKS blocks side by side, each GRID_COLUMNS wide and
 * covering BLOCK_STEPS steps of latitude (BLOCK_STEPS + 1 rows: the last row of a block is the first
 * of the next one, so that linear filtering inside one block reaches every point of the grid).
 */
export const GRID_BLOCKS = 10;
export const BLOCK_STEPS = 18;
/** The picture's first ridge column: right of the grid's blocks. */
export const RIDGE_X = GRID_BLOCKS * GRID_COLUMNS;
/**
 * The picture's width. Qt Quick puts an Image into its texture atlas when both of its sides are below
 * half the atlas (docs/renderer.md "Textures"), so this width keeps the picture out of it for windows
 * up to 8192 pixels on their longer side.
 */
export const TEX_W = 4096;
/** The picture's height: a block's rows. */
export const TEX_H = BLOCK_STEPS + 1;
/** A cell is drawn from this percentage on (upstream's "visible from ~4 %"). */
export const SPOT_MIN = 4;
/** The margin added to the cap bound, degrees: one cell diagonal, which bilinear filtering spreads. */
export const CAP_MARGIN_DEG = 1.5;
/** The geomagnetic north pole, [latitude, longitude] in degrees (upstream's AURORA.earth.n). */
export const POLE_N = freeze([80.8, -72.6]);
/** The geomagnetic south pole, [latitude, longitude] in degrees (upstream's AURORA.earth.s). */
export const POLE_S = freeze([-80.8, 107.4]);
/** The ridge's columns: magnetic longitudes (i + 0.5) / RIDGE_N · 2π. */
export const RIDGE_N = 256;
/** The ridge's mid colatitude is stored as 16 bits over 0 … this, radians. */
export const RIDGE_MID_SCALE = 60 * DEG;
/** The ridge's width is stored as 8 bits over 0 … this, radians. */
export const RIDGE_WIDTH_SCALE = 12 * DEG;
/** The MIME type of the picture, for its data: URL. */
export const IMAGE_MIME = "image/bmp";

const CELLS = GRID_W * GRID_H;

function poleVector(pole) {
    const v = latLonToVec(pole[0], pole[1]);
    return freeze({ x: v[0], y: v[1], z: v[2] });
}

/** POLE_N and POLE_S as unit Earth-fixed vectors { x, y, z }. */
export const POLE_N_VEC = poleVector(POLE_N);
export const POLE_S_VEC = poleVector(POLE_S);

function clampPercent(v) {
    return Math.max(0, Math.min(100, v));
}

/** The unit vector of a latitude and longitude in degrees, in upstream's frame (y north). */
function latLonToVec(lat, lon) {
    const la = lat * DEG, lo = lon * DEG;
    return [Math.cos(la) * Math.cos(lo), Math.sin(la), -Math.cos(la) * Math.sin(lo)];
}

function readTime(root, key) {
    const text = root[key];
    const ms = typeof text === "string" ? Date.parse(text) : NaN;
    if (!isFinite(ms))
        throw new Error("no valid " + key);
    return ms;
}

/**
 * Parses NOAA's OVATION text into { observationMs, forecastMs, values, max }: values is a
 * Float64Array(360 · 181) indexed la · 360 + lo (lo = longitude 0 … 359° E, la = latitude + 90), each
 * value clamped to 0 … 100 as upstream's setOvation does; max is the largest. A triple [lon, lat, %]
 * is mapped as upstream maps it: lo = ((round(lon) % 360) + 360) % 360, la = round(lat) + 90.
 * Throws for anything that is not a complete grid: text JSON.parse rejects, a root that is not an
 * object, coordinates that are not an array of 360 · 181 triples, a triple that is not an array of
 * three finite numbers, a latitude outside −90 … 90, a cell given twice or never, and an Observation
 * Time or Forecast Time that is missing or not a date Date.parse reads. "Data Format" and "type" are
 * not checked.
 */
export function parseOvation(text) {
    const root = JSON.parse(text);
    if (root === null || typeof root !== "object" || Array.isArray(root))
        throw new Error("not an object");
    const coordinates = root.coordinates;
    if (!Array.isArray(coordinates))
        throw new Error("no coordinates");
    if (coordinates.length !== CELLS)
        throw new Error("coordinates: " + coordinates.length + " triples, expected " + CELLS);
    const observationMs = readTime(root, "Observation Time");
    const forecastMs = readTime(root, "Forecast Time");
    const values = new Float64Array(CELLS);
    const seen = new Uint8Array(CELLS);
    let max = 0;
    for (let i = 0; i < CELLS; i++) {
        const c = coordinates[i];
        if (!Array.isArray(c) || c.length !== 3)
            throw new Error("triple " + i + " is not [lon, lat, %]");
        const lon = c[0], lat = c[1], v = c[2];
        if (typeof lon !== "number" || typeof lat !== "number" || typeof v !== "number"
                || !isFinite(lon) || !isFinite(lat) || !isFinite(v))
            throw new Error("triple " + i + " is not three finite numbers");
        const lo = ((Math.round(lon) % GRID_W) + GRID_W) % GRID_W;
        const la = Math.round(lat) + 90;
        if (!(la >= 0 && la < GRID_H))
            throw new Error("triple " + i + ": latitude " + lat);
        const cell = la * GRID_W + lo;
        if (seen[cell] !== 0)
            throw new Error("triple " + i + ": cell " + lo + ", " + (la - 90) + " given twice");
        seen[cell] = 1;
        const clamped = clampPercent(v);
        values[cell] = clamped;
        if (clamped > max)
            max = clamped;
    }
    // With CELLS triples and no cell twice, every cell is present; kept as the rule's own check.
    for (let cell = 0; cell < CELLS; cell++)
        if (seen[cell] === 0)
            throw new Error("cell " + cell + " missing");
    return { observationMs: observationMs, forecastMs: forecastMs, values: values, max: max };
}

/**
 * The 8-bit grid: a Uint8Array(361 · 181), row y = latitude 90 − y (row 0 at
 * 90° N), column x = longitude x° E, column 360 = column 0 again (so that linear filtering across
 * 0°/360° needs no wrap mode). Each byte is upstream's round(v · 2.55) of the value clamped to 0 … 100.
 */
export function quantise(values) {
    const grid = new Uint8Array(GRID_COLUMNS * GRID_H);
    for (let y = 0; y < GRID_H; y++) {
        const la = GRID_H - 1 - y;
        for (let x = 0; x < GRID_W; x++)
            grid[y * GRID_COLUMNS + x] = Math.round(clampPercent(values[la * GRID_W + x]) * 2.55);
        grid[y * GRID_COLUMNS + GRID_W] = grid[y * GRID_COLUMNS];
    }
    return grid;
}

/**
 * Upstream's computeRidge on the grid values (clamped, not quantised): for the north and the south
 * oval, around the geomagnetic pole, and for each of the RIDGE_N magnetic longitudes
 * φ = (i + 0.5) / RIDGE_N · 2π, the grid sampled bilinearly along the magnetic meridian at the
 * colatitudes 4° … 50° in steps of 0.5°, weighted by v²: the weighted mean colatitude (22° when
 * every sample is 0), the weighted standard deviation (3° when empty) and the largest sample; then
 * smoothed along the oval over ±8 columns with the weights exp(−j² / 24) · (peak + 1) (the peak with
 * exp(−j² / 24) alone). Returns [north, south], each { mid, width, peak } of Float64Array(RIDGE_N):
 * mid in radians, width in radians and at most 10°, peak in 0 … 1.
 */
export function ridge(values) {
    function at(lo, la) {
        return clampPercent(values[la * GRID_W + (lo % GRID_W)]);
    }
    function sample(qx, qy, qz) {
        const lon = ((Math.atan2(-qz, qx) / (2 * Math.PI)) % 1 + 1) % 1 * 360;
        const lat = Math.asin(Math.max(-1, Math.min(1, qy))) / DEG + 90;
        const lo0 = Math.floor(lon), la0 = Math.min(179, Math.max(0, Math.floor(lat)));
        const fx = lon - lo0, fy = Math.min(1, Math.max(0, lat - la0)), lo1 = (lo0 + 1) % GRID_W;
        return (at(lo0, la0) * (1 - fx) + at(lo1, la0) * fx) * (1 - fy)
            + (at(lo0, la0 + 1) * (1 - fx) + at(lo1, la0 + 1) * fx) * fy;
    }
    const result = [];
    const poles = [POLE_N, POLE_S];
    for (let h = 0; h < 2; h++) {
        const p = latLonToVec(poles[h][0], poles[h][1]);
        const ref = Math.abs(p[1]) < 0.99 ? [0, 1, 0] : [1, 0, 0];
        let r1 = [p[1] * ref[2] - p[2] * ref[1], p[2] * ref[0] - p[0] * ref[2], p[0] * ref[1] - p[1] * ref[0]];
        const len = Math.sqrt(r1[0] * r1[0] + r1[1] * r1[1] + r1[2] * r1[2]);
        r1 = [r1[0] / len, r1[1] / len, r1[2] / len];
        const r2 = [p[1] * r1[2] - p[2] * r1[1], p[2] * r1[0] - p[0] * r1[2], p[0] * r1[1] - p[1] * r1[0]];
        const mid = new Float64Array(RIDGE_N), wid = new Float64Array(RIDGE_N), pk = new Float64Array(RIDGE_N);
        for (let i = 0; i < RIDGE_N; i++) {
            const phi = (i + 0.5) / RIDGE_N * 2 * Math.PI, cp = Math.cos(phi), sp = Math.sin(phi);
            let sw = 0, sc = 0, sc2 = 0, peak = 0;
            for (let cd = 4; cd <= 50; cd += 0.5) {
                const c = cd * DEG, s = Math.sin(c), cc = Math.cos(c);
                const v = sample(p[0] * cc + r1[0] * s * cp + r2[0] * s * sp,
                    p[1] * cc + r1[1] * s * cp + r2[1] * s * sp,
                    p[2] * cc + r1[2] * s * cp + r2[2] * s * sp);
                const w = v * v;
                sw += w;
                sc += w * cd;
                sc2 += w * cd * cd;
                peak = Math.max(peak, v);
            }
            const m = sw > 0 ? sc / sw : 22;
            mid[i] = m;
            wid[i] = sw > 0 ? Math.sqrt(Math.max(0, sc2 / sw - m * m)) : 3;
            pk[i] = peak;
        }
        const row = { mid: new Float64Array(RIDGE_N), width: new Float64Array(RIDGE_N), peak: new Float64Array(RIDGE_N) };
        for (let i = 0; i < RIDGE_N; i++) {
            let sw = 0, sm = 0, sd = 0, spk = 0, sg = 0;
            for (let j = -8; j <= 8; j++) {
                const k = (i + j + RIDGE_N) % RIDGE_N, g = Math.exp(-(j * j) / 24), w = g * (pk[k] + 1);
                sw += w;
                sm += w * mid[k];
                sd += w * wid[k];
                spk += g * pk[k];
                sg += g;
            }
            row.mid[i] = sm / sw * DEG;
            row.width[i] = Math.min(10, sd / sw) * DEG;
            row.peak[i] = Math.min(1, spk / sg / 100);
        }
        result.push(row);
    }
    return result;
}

/**
 * The cap bound for the shader's early exit: the cosine of the largest angular distance from the
 * nearer geomagnetic pole (POLE_N or POLE_S) of any cell of at least SPOT_MIN %, plus CAP_MARGIN_DEG,
 * the angle capped at π. A point farther from both poles than the bound has nothing to draw. −2 when
 * no cell reaches SPOT_MIN: nothing to draw anywhere (every cosine exceeds it).
 */
export function capCos(values) {
    return capBound(function (la, lo) { return values[la * GRID_W + lo] >= SPOT_MIN; });
}

/** The smallest byte of the quantised grid whose cell is drawn: round(SPOT_MIN · 2.55) = 10. */
export const SPOT_MIN_BYTE = Math.round(SPOT_MIN * 2.55);

/**
 * capCos of a quantised grid in quantise's layout (361 · 181 bytes, row 0 at 90° N, column 360
 * ignored), as gridOfPicture reads it back from a grid picture: a cell counts from SPOT_MIN_BYTE on.
 * For a grid quantised from integer percentages, as NOAA sends them, this is the percentage grid's
 * own bound: 3 % quantises to 8 and 4 % to 10.
 */
export function capCosOfGrid(grid) {
    return capBound(function (la, lo) { return grid[(GRID_H - 1 - la) * GRID_COLUMNS + lo] >= SPOT_MIN_BYTE; });
}

// The cap bound over the cells for which spot(la, lo) holds (la = latitude + 90, lo = longitude).
function capBound(spot) {
    const pn = latLonToVec(POLE_N[0], POLE_N[1]), ps = latLonToVec(POLE_S[0], POLE_S[1]);
    let maxColat = -1;
    for (let la = 0; la < GRID_H; la++)
        for (let lo = 0; lo < GRID_W; lo++) {
            if (!spot(la, lo))
                continue;
            const q = latLonToVec(la - 90, lo);
            const near = Math.max(q[0] * pn[0] + q[1] * pn[1] + q[2] * pn[2], q[0] * ps[0] + q[1] * ps[1] + q[2] * ps[2]);
            const c = Math.acos(Math.min(1, Math.max(-1, near)));
            if (c > maxColat)
                maxColat = c;
        }
    return maxColat < 0 ? -2 : Math.cos(Math.min(Math.PI, maxColat + CAP_MARGIN_DEG * DEG));
}

/**
 * The place [x, y] in the picture of column x (0 … 360) of row y (0 … 180) of the quantised grid, in
 * the block that holds the row's step towards the south (row 180: the last block's last row).
 */
export function gridTexel(x, y) {
    const block = Math.min(GRID_BLOCKS - 1, Math.floor(y / BLOCK_STEPS));
    return [block * GRID_COLUMNS + x, y - block * BLOCK_STEPS];
}

/**
 * The picture's pixels, { rgba (Uint8Array, 4 bytes per pixel, alpha 255), width 4096, height 19 },
 * from the quantised grid (quantise) and the ridge rows ([north, south] of ridge):
 * - columns 0 … 3609: the grid, R = G = B, in GRID_BLOCKS blocks of GRID_COLUMNS columns; row j of
 *   block b is the grid's row b · BLOCK_STEPS + j;
 * - columns 3610 … 3867 (RIDGE_X on), rows 0 / 1: the ridge of the north / south oval. The columns
 *   RIDGE_X + 1 … RIDGE_X + 256 hold the magnetic longitudes 0 … 255, RIDGE_X holds 255 and
 *   RIDGE_X + 257 holds 0 (their wrapped neighbours); the mid colatitude as 16 bits over
 *   RIDGE_MID_SCALE in R (high byte) and G (low byte), the width as 8 bits over RIDGE_WIDTH_SCALE in B;
 * - the same columns, rows 2 / 3: the smoothed peak of the north / south oval, round(peak · 255) in
 *   R = G = B.
 * Every other pixel is black.
 */
export function combinedRgba(grid, rows) {
    const out = new Uint8Array(TEX_W * TEX_H * 4);
    for (let i = 0; i < TEX_W * TEX_H; i++)
        out[i * 4 + 3] = 255;
    for (let b = 0; b < GRID_BLOCKS; b++)
        for (let j = 0; j < TEX_H; j++)
            for (let x = 0; x < GRID_COLUMNS; x++) {
                const g = grid[(b * BLOCK_STEPS + j) * GRID_COLUMNS + x], o = (j * TEX_W + b * GRID_COLUMNS + x) * 4;
                out[o] = g;
                out[o + 1] = g;
                out[o + 2] = g;
            }
    for (let r = 0; r < 2; r++) {
        const row = rows[r];
        for (let x = 0; x < RIDGE_N + 2; x++) {
            const i = (x - 1 + RIDGE_N) % RIDGE_N;
            const m = Math.round(Math.max(0, Math.min(1, row.mid[i] / RIDGE_MID_SCALE)) * 65535);
            let o = (r * TEX_W + RIDGE_X + x) * 4;
            out[o] = m >> 8;
            out[o + 1] = m & 255;
            out[o + 2] = Math.round(Math.max(0, Math.min(1, row.width[i] / RIDGE_WIDTH_SCALE)) * 255);
            o = ((2 + r) * TEX_W + RIDGE_X + x) * 4;
            const pk = Math.round(Math.max(0, Math.min(1, row.peak[i])) * 255);
            out[o] = pk;
            out[o + 1] = pk;
            out[o + 2] = pk;
        }
    }
    return { rgba: out, width: TEX_W, height: TEX_H };
}

/** The quantised grid (quantise's layout) read back from the RGBA pixels of a grid picture (TEX_W × TEX_H). */
export function gridOfPicture(rgba) {
    const grid = new Uint8Array(GRID_COLUMNS * GRID_H);
    for (let y = 0; y < GRID_H; y++) {
        const at = gridTexel(0, y);
        for (let x = 0; x < GRID_COLUMNS; x++)
            grid[y * GRID_COLUMNS + x] = rgba[(at[1] * TEX_W + at[0] + x) * 4];
    }
    return grid;
}

/**
 * A 24-bit BMP (BITMAPINFOHEADER, BI_RGB, bottom-up rows of BGR padded to 4 bytes) of RGBA pixels
 * w × h; the alpha is dropped, the picture is opaque, so Qt uploads its bytes unchanged.
 */
export function bmp24(rgba, w, h) {
    const stride = (w * 3 + 3) & ~3, off = 54, size = off + stride * h;
    const b = new Uint8Array(size);
    function u16(o, v) {
        b[o] = v & 255;
        b[o + 1] = (v >> 8) & 255;
    }
    function u32(o, v) {
        u16(o, v & 0xffff);
        u16(o + 2, (v >>> 16) & 0xffff);
    }
    b[0] = 66; // "B"
    b[1] = 77; // "M"
    u32(2, size);
    u32(10, off);
    u32(14, 40);
    u32(18, w);
    u32(22, h);
    u16(26, 1);
    u16(28, 24);
    u32(30, 0);
    u32(34, stride * h);
    for (let y = 0; y < h; y++)
        for (let x = 0; x < w; x++) {
            const s = (y * w + x) * 4, d = off + (h - 1 - y) * stride + x * 3;
            b[d] = rgba[s + 2];
            b[d + 1] = rgba[s + 1];
            b[d + 2] = rgba[s];
        }
    return b;
}

/**
 * The whole path from NOAA's text to what a view needs: { url (the picture as a BMP data: URL),
 * observationMs, forecastMs, capCos, max }, a small plain object a WorkerScript message carries.
 * Throws where parseOvation throws.
 */
export function textureFromText(text) {
    const parsed = parseOvation(text);
    const pixels = combinedRgba(quantise(parsed.values), ridge(parsed.values));
    return {
        url: dataUrl(bmp24(pixels.rgba, pixels.width, pixels.height), IMAGE_MIME),
        observationMs: parsed.observationMs,
        forecastMs: parsed.forecastMs,
        capCos: capCos(parsed.values),
        max: parsed.max
    };
}

// --- The shader's uniforms ------------------------------------------------------------------------

/** The pattern's phase is the file's Observation Time modulo this, seconds. */
export const PHASE_PERIOD_S = 3600;

/**
 * The globe shader's aurora uniforms (shaders/earth.frag, docs/renderer.md "Auroras") for the state
 * of one scheduler update: { auroras, body, gridShown, capBound, observationMs, forecastMs, timeMs },
 * the auroras input and the body as latched by the update, the committed grid's facts (AuroraLayer:
 * gridShown, capBound as capCos, Observation and Forecast Time in ms) and the update's instant.
 * Returns { auroraOn, poleN, poleS, auroraCapCos, auroraTime }:
 * - auroraOn 1 only with the auroras on, the Earth shown, a grid committed whose cap bound is not −2
 *   (a cell of at least SPOT_MIN %) and which is fresh at timeMs (fresh; a non-finite Forecast Time,
 *   a local picture, counts as fresh); otherwise 0;
 * - poleN, poleS the geomagnetic poles POLE_N and POLE_S as unit Earth-fixed vectors { x, y, z }
 *   (astronomy.mjs latLonToVec's layout), the poles the ridge is computed around;
 * - auroraCapCos the cap bound while on, −2 (no point passes the cap) while off;
 * - auroraTime the pattern's phase, seconds: the Observation Time modulo PHASE_PERIOD_S, 0 for a
 *   non-finite Observation Time. It depends on the file alone, so the pattern does not move between
 *   two files.
 */
export function auroraUniforms(state) {
    const on = state.auroras === true && state.body === "earth" && state.gridShown === true
        && isFinite(state.capBound) && state.capBound > -2
        && (!isFinite(state.forecastMs) || fresh(state.forecastMs, state.timeMs));
    const obs = state.observationMs;
    const phase = isFinite(obs) ? ((obs / 1000) % PHASE_PERIOD_S + PHASE_PERIOD_S) % PHASE_PERIOD_S : 0;
    return {
        auroraOn: on ? 1 : 0,
        poleN: POLE_N_VEC,
        poleS: POLE_S_VEC,
        auroraCapCos: on ? state.capBound : -2,
        auroraTime: phase
    };
}

// --- Agent -----------------------------------------------------------------------------------

/**
 * The aurora forecast's state machine for all views of one engine. Each view registers callbacks and
 * keeps the agent informed of what it wants; the agent decides every request:
 *
 *   startGet(seq, url, headers)  send a GET of url with the headers (the worker parses and encodes
 *                                the answer); report getDone(seq, …)
 *   abortGet()                   abort the view's GET
 *   show(version)                show version { url, observationMs, forecastMs, capCos, max }, or no
 *                                auroras for null
 *   armRequestTimer(seq, ms)     real-time limit of the request seq; report timedOut(seq, …)
 *   stopRequestTimer()
 *   armCheckTimer(deadline)      evaluate(…) again at the scheduler instant deadline; NaN stops
 *   changed()                    the agent's state for the view changed (lastSuccessMs, shown)
 *
 * A view reports { url, joined, active, offsetMs, timeoutMs }: joined while the Earth is shown with
 * the auroras on (it wants the forecast and shows it), active while joined and not paused (only then
 * is a request sent for it). Per URL the agent holds the forecast (version), its validators, the
 * failures and the last check; the check interval is always CHECK_INTERVAL_MIN. A joined view is
 * shown the version only while it is fresh (fresh(forecastMs, now)); the evaluation after its
 * staleness instant removes it, and a stale version stays held but is never shown again. At most one
 * request is in flight; every dispatch carries a sequence id and reports with a stale id are ignored.
 * A request nobody active wants any more is aborted; an aborted attempt is neither a check nor a
 * failure. A failure keeps the version and its validators; when the last joined view of a URL
 * leaves, they are released. options.random replaces Math.random for the process's offset fraction.
 */
export function createAgent(options) {
    const random = options && options.random ? options.random : Math.random;
    const urls = new Map();       // URL → per-URL state
    const views = new Map();      // view id → view record (insertion order = id order)
    const requestLog = [];        // { method, url, headers } of every request dispatched
    const queue = [];
    let busy = false;
    let nextViewId = 1;
    let nextSeq = 1;
    let fraction = NaN;
    let inflight = null;          // { seq, url, owner }

    // Callbacks may report synchronously; such reports are queued and handled after the current step.
    function run(step) {
        queue.push(step);
        if (busy)
            return;
        busy = true;
        try {
            while (queue.length > 0)
                queue.shift()();
        } finally {
            busy = false;
        }
    }

    function processFraction() {
        if (!isFinite(fraction))
            fraction = random();
        return fraction;
    }

    function stateOf(url, offsetMs) {
        let s = urls.get(url);
        if (!s) {
            s = {
                url: url,
                offsetMs: isFinite(offsetMs) ? offsetMs : NaN,
                failures: 0,
                retryAt: NaN,
                lastCheckMs: NaN,
                lastSuccessMs: NaN,
                validators: { etag: "", lastModified: "" },
                version: null
            };
            urls.set(url, s);
        }
        return s;
    }

    function held(s) {
        return s.version !== null || s.validators.etag !== "" || s.validators.lastModified !== "";
    }

    function activeWanters(url) {
        const result = [];
        for (const v of views.values())
            if (v.active && v.joined && v.url === url)
                result.push(v);
        return result;
    }

    function joinedViews(url) {
        const result = [];
        for (const v of views.values())
            if (v.joined && v.url === url)
                result.push(v);
        return result;
    }

    function due(s, now) {
        return dueTime({ failures: s.failures, retryAt: s.retryAt, lastCheckMs: s.lastCheckMs, held: held(s) }, now,
            CHECK_INTERVAL_MIN, checkOffsetMs(processFraction(), CHECK_INTERVAL_MIN, s.offsetMs));
    }

    function success(s, now) {
        s.failures = 0;
        s.retryAt = NaN;
        s.lastCheckMs = now;
        s.lastSuccessMs = now;
    }

    function release(s) {
        s.version = null;
        s.validators = { etag: "", lastModified: "" };
    }

    // A failure keeps the forecast and its validators: it stays shown until it is stale.
    function failure(s, now) {
        s.failures += 1;
        s.retryAt = now + backoffMs(s.failures);
    }

    // The version a view shows at now: its URL's, while joined and while the version is fresh.
    function shownAt(v, now) {
        const s = v.joined && v.url !== "" ? urls.get(v.url) : null;
        return s && s.version !== null && fresh(s.version.forecastMs, now) ? s.version : null;
    }

    function dispatchShown(now) {
        for (const v of views.values()) {
            const version = shownAt(v, now);
            if (v.shown !== version) {
                v.shown = version;
                v.cb.show(version);
            }
        }
    }

    function abortInflight() {
        const f = inflight;
        inflight = null;
        const owner = views.get(f.owner);
        if (!owner)
            return;
        owner.cb.stopRequestTimer();
        owner.cb.abortGet();
    }

    function startGet(url, owner) {
        const s = stateOf(url);
        const seq = nextSeq++;
        const headers = conditionalHeaders(s.validators);
        inflight = { seq: seq, url: url, owner: owner.id };
        requestLog.push({ method: "GET", url: url, headers: Object.assign({}, headers) });
        owner.cb.armRequestTimer(seq, owner.timeoutMs);
        owner.cb.startGet(seq, url, headers);
    }

    // Keeps the request in flight consistent with the views: aborted when no active view wants its
    // URL; when its owner paused or left while another active view wants it, aborted and sent again
    // for that view.
    function reconcile() {
        const f = inflight;
        const wanters = activeWanters(f.url);
        if (wanters.length === 0) {
            abortInflight();
            return;
        }
        const owner = views.get(f.owner);
        if (owner && owner.active && owner.joined && owner.url === f.url)
            return;
        abortInflight();
        startGet(f.url, wanters[0]);
    }

    // One evaluation at the instant now: reconcile the request in flight, release forecasts nobody
    // shows, show what is held and fresh, start the most overdue check, re-arm the views' timers.
    function step(now) {
        for (const s of urls.values())
            if (s.failures > 0 && s.retryAt > now + BACKOFF_MAX_MS)
                s.retryAt = now + backoffMs(s.failures);

        if (inflight)
            reconcile();

        for (const s of urls.values())
            if (joinedViews(s.url).length === 0)
                release(s);

        dispatchShown(now);

        if (!inflight) {
            let best = null, bestDue = Infinity;
            for (const s of urls.values()) {
                if (activeWanters(s.url).length === 0)
                    continue;
                const d = due(s, now);
                if (d <= now && d < bestDue) {
                    best = s;
                    bestDue = d;
                }
            }
            if (best)
                startGet(best.url, activeWanters(best.url)[0]);
        }

        for (const v of views.values()) {
            let deadline = NaN;
            if (v.active && v.joined && v.url !== "") {
                const s = stateOf(v.url, v.offsetMs);
                if (!(inflight && inflight.url === v.url)) {
                    const d = due(s, now);
                    if (d > now)
                        deadline = d;
                }
                // The evaluation just after the staleness instant removes the forecast shown.
                if (v.shown !== null) {
                    const stale = staleAt(v.shown.forecastMs) + 1;
                    deadline = isFinite(deadline) ? Math.min(deadline, stale) : stale;
                }
            }
            v.cb.armCheckTimer(deadline);
        }
        for (const v of views.values())
            v.cb.changed();
    }

    // Ends the request in flight (its owner's time limit stops); returns it, or null for a stale seq.
    function finish(seq) {
        if (!inflight || inflight.seq !== seq)
            return null;
        const f = inflight;
        inflight = null;
        const owner = views.get(f.owner);
        if (owner)
            owner.cb.stopRequestTimer();
        return f;
    }

    return {
        /** Registers a view with its callbacks; returns its id. */
        register(callbacks) {
            const id = nextViewId++;
            views.set(id, {
                id: id,
                cb: callbacks,
                url: "",
                joined: false,
                active: false,
                offsetMs: NaN,
                timeoutMs: REQUEST_TIMEOUT_MS,
                shown: null
            });
            return id;
        },

        /**
         * Updates what a view wants, then evaluates at now. fields (any subset): url, joined, active,
         * offsetMs (check offset for a URL state it creates; NaN = the process's random fraction),
         * timeoutMs.
         */
        update(id, fields, now) {
            run(() => {
                const v = views.get(id);
                if (!v)
                    return;
                Object.assign(v, fields);
                if (v.joined && v.url !== "")
                    stateOf(v.url, v.offsetMs);
                step(now);
            });
        },

        /** Removes a view (the view has stopped its own request and timers). */
        unregister(id, now) {
            run(() => {
                if (!views.delete(id))
                    return;
                step(now);
            });
        },

        /** Evaluates at now: the check timer fired, or the clock was re-based. */
        evaluate(now) {
            run(() => step(now));
        },

        /**
         * A GET finished: HTTP status (0 = network error or refused) and the worker's response
         * { texture, etag, lastModified } (texture: textureFromText's result, null when the body did
         * not parse). 304 while a forecast is held is a successful check that changes nothing shown;
         * 200 with a texture is a new forecast; anything else is a failure, which keeps the forecast.
         */
        getDone(seq, status, response, now) {
            run(() => {
                const f = finish(seq);
                if (f === null)
                    return;
                const s = stateOf(f.url);
                const texture = response && response.texture ? response.texture : null;
                if (status === 304 && held(s)) {
                    success(s, now);
                } else if (status === 200 && texture !== null) {
                    s.validators = {
                        etag: response.etag ? String(response.etag) : "",
                        lastModified: response.lastModified ? String(response.lastModified) : ""
                    };
                    s.version = freeze({
                        url: texture.url,
                        observationMs: texture.observationMs,
                        forecastMs: texture.forecastMs,
                        capCos: texture.capCos,
                        max: texture.max
                    });
                    success(s, now);
                } else {
                    failure(s, now);
                }
                step(now);
            });
        },

        /** The real-time limit of the request seq passed: aborted, a failure. */
        timedOut(seq, now) {
            run(() => {
                if (!inflight || inflight.seq !== seq)
                    return;
                const url = inflight.url;
                abortInflight();
                failure(stateOf(url), now);
                step(now);
            });
        },

        /** Scheduler time of the last successful check of url; NaN before. */
        lastSuccessMs(url) {
            const s = urls.get(url);
            return s ? s.lastSuccessMs : NaN;
        },

        /**
         * A copy of the per-URL state (tests, diagnostics), or null: { url, offsetMs, failures,
         * retryAt, lastCheckMs, lastSuccessMs, validators, version, held }.
         */
        state(url) {
            const s = urls.get(url);
            if (!s)
                return null;
            const copy = Object.assign({}, s);
            copy.validators = Object.assign({}, s.validators);
            copy.held = held(s);
            return copy;
        },

        /** The request in flight: { seq, url, owner }, or null. */
        inFlight() {
            return inflight ? { seq: inflight.seq, url: inflight.url, owner: inflight.owner } : null;
        },

        /** { method, url, headers } of every request dispatched, oldest first. */
        requestLog: requestLog
    };
}

/** The agent of this engine: QML evaluates the module once per engine. */
export const sharedAgent = createAgent();
