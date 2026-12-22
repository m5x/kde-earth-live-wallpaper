// SPDX-License-Identifier: MIT
// Checks of package/contents/ui/aurora.mjs: parsing NOAA's OVATION format into a complete grid (and
// the failures for a missing cell, a duplicate cell and garbage), upstream's quantisation, the
// 4096 × 19 picture layout read back by a BMP decoder written here, the ridge against an independent
// computation from the analytic oval, the cap bound against the spherical law of cosines, the
// staleness rule, the shader's uniforms (when the term is on, the cap, the phase, the poles), the
// agent's fetch policy with fake views on a simulated clock, and the requests and
// bytes per day under adversarial server behaviour. Expected values are derived here from the policy
// constants and from the synthetic files of aurora-fixtures.mjs.
import { test } from "node:test";
import assert from "node:assert/strict";

import * as aurora from "../../package/contents/ui/aurora.mjs";
import { backoffMs } from "../../package/contents/ui/clouds.mjs";
import { windowIndex } from "../../package/contents/ui/sunimage.mjs";
import * as fx from "./aurora-fixtures.mjs";

const MIN = 60 * 1000;
const HOUR = 60 * MIN;
const DAY = 24 * HOUR;
const DEG = Math.PI / 180;

// The k = 7 file, built once: upstream's strong synthetic oval.
const K7_JSON = fx.synthJson(7);
const K7_TEXT = fx.noaaText(K7_JSON);

// --- Parsing ------------------------------------------------------------------------------------

test("a complete synthetic file parses into its cell values and times", () => {
    const p = aurora.parseOvation(K7_TEXT);
    assert.equal(p.values.length, 360 * 181);
    assert.equal(p.observationMs, Date.UTC(2026, 11, 22, 1, 28, 0));
    assert.equal(p.forecastMs, Date.UTC(2026, 11, 22, 2, 45, 0));
    let max = 0;
    for (const [lon, lat, v] of K7_JSON.coordinates) {
        assert.equal(p.values[(lat + 90) * 360 + lon], v);
        max = Math.max(max, v);
    }
    assert.equal(p.max, max);
    assert.equal(max, 100, "upstream's k = 7 oval peaks at 100 %");
});

test("negative and out-of-range longitudes map as upstream maps them; values are clamped to 0 … 100", () => {
    // Longitude −180 … 179 instead of 0 … 359 is the same cell; values beyond 0 … 100 clamp.
    const json = fx.synthJson((lo, la) => (lo * 7 + la * 13) % 101);
    json.coordinates = json.coordinates.map(([lon, lat, v]) => [lon >= 180 ? lon - 360 : lon, lat, v]);
    json.coordinates[5] = [json.coordinates[5][0], json.coordinates[5][1], 250];
    json.coordinates[6] = [json.coordinates[6][0], json.coordinates[6][1], -3];
    const p = aurora.parseOvation(fx.noaaText(json));
    const cell = c => (c[1] + 90) * 360 + ((c[0] % 360) + 360) % 360;
    assert.equal(p.values[cell(json.coordinates[5])], 100);
    assert.equal(p.values[cell(json.coordinates[6])], 0);
    assert.equal(p.values[cell([-1, 10, 0])], (359 * 7 + 100 * 13) % 101);
    assert.equal(p.max, 100);
});

test("a missing cell, a duplicate cell and garbage each fail", () => {
    const fails = (text, what) => assert.throws(() => aurora.parseOvation(text), Error, what);
    fails(fx.noaaText(fx.withoutTriple(K7_JSON, 1234)), "one triple removed");
    // The cell of triple 0 again in place of triple 1: still 65160 triples, one cell missing.
    fails(fx.noaaText(fx.withDuplicateTriple(K7_JSON, 0, 1)), "a duplicate in place of another cell");
    fails(fx.noaaText(fx.withAppendedTriple(K7_JSON, 0)), "a duplicate appended (65161 triples)");
    fails(fx.truncated(K7_TEXT, 0.5), "a truncated text");
    fails("null", "null");
    fails("[]", "an array");
    fails("", "empty");
    fails("<html>404 Not Found</html>", "an error page");
    const notArray = Object.assign({}, K7_JSON, { coordinates: { length: 65160 } });
    fails(fx.noaaText(notArray), "coordinates not an array");
    fails(fx.noaaText(fx.withTriple(K7_JSON, 10, [0, -80, "5"])), "a string value");
    fails(fx.noaaText(fx.withTriple(K7_JSON, 10, [0, -80])), "a pair");
    fails(fx.noaaText(fx.withTriple(K7_JSON, 10, [0, -80, 5, 1])), "four numbers");
    fails(fx.noaaText(fx.withTriple(K7_JSON, 10, 5)), "a number in place of a triple");
    // NaN is not JSON; NOAA's text with a NaN in a triple fails at JSON.parse.
    const nanText = K7_TEXT.replace("[0, -90, 0]", "[0, -90, NaN]");
    assert.notEqual(nanText, K7_TEXT);
    fails(nanText, "NaN");
    // Latitude 91 (the cell of latitude 90 at that longitude goes missing as well).
    fails(fx.noaaText(fx.withTriple(K7_JSON, 180, [0, 91, 0])), "latitude 91");
    fails(fx.noaaText(Object.assign({}, K7_JSON, { "Forecast Time": undefined })), "no Forecast Time");
    fails(fx.noaaText(Object.assign({}, K7_JSON, { "Observation Time": undefined })), "no Observation Time");
    fails(fx.noaaText(Object.assign({}, K7_JSON, { "Forecast Time": "soon" })), "Forecast Time not a date");
    fails(fx.noaaText(Object.assign({}, K7_JSON, { "Forecast Time": 1797911980000 })), "Forecast Time a number");
    assert.throws(() => aurora.textureFromText(fx.noaaText(fx.withoutTriple(K7_JSON, 0))), Error, "textureFromText throws too");
});

test("Data Format and type are not checked", () => {
    const other = Object.assign({}, K7_JSON, { "Data Format": "[x]", type: "Other" });
    assert.equal(aurora.parseOvation(fx.noaaText(other)).max, 100);
});

// --- Quantisation and the picture -----------------------------------------------------------------

test("quantisation is upstream's round(v · 2.55) of the value clamped to 0 … 100", () => {
    for (let v = 0; v <= 100; v++) {
        const values = new Float64Array(360 * 181).fill(v);
        const g = aurora.quantise(values);
        assert.equal(g[0], Math.round(v * 2.55), "v = " + v);
    }
    const values = new Float64Array(360 * 181);
    values[0] = 0;
    values[1] = 100;
    values[2] = 250;
    values[3] = -7;
    const g = aurora.quantise(values);
    // Cell la 0 (latitude −90) is row 180 of the grid.
    const base = 180 * 361;
    assert.deepEqual([g[base], g[base + 1], g[base + 2], g[base + 3]], [0, 255, 255, 0]);
});

// A BMP decoder: the header fields and the RGB pixels (top-down) of a 24-bit BI_RGB BMP data: URL.
function decodeBmpUrl(url) {
    const prefix = "data:image/bmp;base64,";
    assert.ok(url.startsWith(prefix));
    const b = Buffer.from(url.slice(prefix.length), "base64");
    const u16 = o => b.readUInt16LE(o);
    const u32 = o => b.readUInt32LE(o);
    const header = {
        magic: b.toString("latin1", 0, 2),
        fileSize: u32(2),
        offset: u32(10),
        infoSize: u32(14),
        width: b.readInt32LE(18),
        height: b.readInt32LE(22),
        planes: u16(26),
        bpp: u16(28),
        compression: u32(30),
        length: b.length
    };
    const w = header.width, h = header.height;
    const stride = Math.ceil(w * 3 / 4) * 4;
    let padding = 0;
    const rgb = new Uint8Array(w * h * 3);
    for (let y = 0; y < h; y++) {
        const row = header.offset + (h - 1 - y) * stride;
        for (let x = 0; x < w; x++) {
            rgb[(y * w + x) * 3] = b[row + x * 3 + 2];
            rgb[(y * w + x) * 3 + 1] = b[row + x * 3 + 1];
            rgb[(y * w + x) * 3 + 2] = b[row + x * 3];
        }
        for (let p = w * 3; p < stride; p++)
            padding |= b[row + p];
    }
    return { header: header, stride: stride, padding: padding, rgb: rgb };
}

test("the picture: a 4096 × 19 24-bit BMP with the grid's blocks, the repeated column and the ridge", () => {
    // Distinct values per cell (a function of longitude and latitude).
    const valueAt = (lo, la) => (lo * 7 + la * 13) % 101;
    const json = fx.synthJson(valueAt);
    const text = fx.noaaText(json);
    const t = aurora.textureFromText(text);
    assert.deepEqual(Object.keys(t).sort(), ["capCos", "forecastMs", "max", "observationMs", "url"]);
    const bmpSize = 54 + 12288 * 19;
    assert.equal(bmpSize, 233526);
    assert.equal(t.url.length, "data:image/bmp;base64,".length + 4 * Math.ceil(bmpSize / 3));
    const d = decodeBmpUrl(t.url);
    assert.deepEqual(d.header, {
        magic: "BM", fileSize: bmpSize, offset: 54, infoSize: 40, width: 4096, height: 19, planes: 1, bpp: 24,
        compression: 0, length: bmpSize
    });
    assert.equal(d.stride, 12288);
    assert.equal(d.padding, 0, "padding bytes are zero");
    const texel = (x, y, c) => d.rgb[(y * 4096 + x) * 3 + c];
    // Row y of the grid lies in block floor(y / 18), 361 columns per block; row 180 ends the tenth block.
    const px = (x, y, c) => {
        const block = Math.min(9, Math.floor(y / 18));
        return texel(361 * block + x, y - 18 * block, c);
    };
    for (let y = 0; y <= 180; y++) {
        const la = 180 - y; // latitude 90 − y
        for (let x = 0; x < 360; x++) {
            const q = Math.round(valueAt(x, la) * 2.55);
            assert.ok(px(x, y, 0) === q && px(x, y, 1) === q && px(x, y, 2) === q, "pixel " + x + ", " + y);
        }
        for (let c = 0; c < 3; c++)
            assert.equal(px(360, y, c), px(0, y, c), "column 360 repeats column 0 on row " + y);
    }
    // A block's last row is the next block's first, so filtering inside one block reaches every point.
    for (let block = 0; block < 9; block++)
        for (let x = 0; x < 361; x++)
            assert.equal(texel(361 * block + x, 18, 0), texel(361 * (block + 1) + x, 0, 0), "block " + block + " column " + x);
    // The grid read back from the pixels is the quantised grid.
    const values = aurora.parseOvation(text).values;
    const pixels = aurora.combinedRgba(aurora.quantise(values), aurora.ridge(values));
    assert.deepEqual(aurora.gridOfPicture(pixels.rgba), aurora.quantise(values));
    // The ridge columns hold the encoding of ridge()'s output; the rest is black.
    const rows = aurora.ridge(values);
    for (let y = 0; y < 19; y++)
        for (let x = y < 4 ? 3868 : 3610; x < 4096; x++)
            for (let c = 0; c < 3; c++)
                assert.equal(texel(x, y, c), 0);
    for (let r = 0; r < 2; r++) {
        for (let x = 0; x < 258; x++) {
            const at = (y, c) => texel(3610 + x, y, c);
            const i = x === 0 ? 255 : x === 257 ? 0 : x - 1;
            const m = Math.round(Math.min(1, rows[r].mid[i] / (60 * DEG)) * 65535);
            assert.equal(at(r, 0) * 256 + at(r, 1), m, "mid, row " + r + " column " + x);
            assert.equal(at(r, 2), Math.round(Math.min(1, rows[r].width[i] / (12 * DEG)) * 255), "width");
            const pk = Math.round(rows[r].peak[i] * 255);
            for (let c = 0; c < 3; c++)
                assert.equal(at(2 + r, c), pk, "peak, row " + (2 + r) + " column " + x);
        }
    }
});

// --- The ridge -----------------------------------------------------------------------------------

// The ridge of upstream's synthetic oval for Kp k computed from its analytic profile alone (no grid,
// no bilinear sampling): the profile 100 · min(1, k/5) · exp(−1.8 ((c − c0)/w)²) at the colatitudes
// c = 4° … 50° in steps of 0.5°, weighted by its square.
function analyticRidge(k) {
    const amp = 100 * Math.min(1, k / 5), c0 = 20 + 1.7 * k, w = 1.8 + 0.22 * k;
    let sw = 0, sc = 0, sc2 = 0, max = 0;
    for (let i = 0; i <= 92; i++) {
        const c = 4 + i / 2;
        const f = amp * Math.exp(-1.8 * ((c - c0) / w) ** 2);
        sw += f * f;
        sc += f * f * c;
        sc2 += f * f * c * c;
        max = Math.max(max, f);
    }
    const mid = sc / sw;
    return { mid: mid, width: Math.min(10, Math.sqrt(sc2 / sw - mid * mid)), peak: Math.min(1, max / 100) };
}

test("the ridge of each oval matches the analytic oval; an empty grid gives 22°, 3° and 0", () => {
    // North: k = 7 around the north pole; south: k = 3 around the south pole (c0 31.9° and 25.1°).
    const json = fx.synthJson((lo, la) => la >= 90 ? fx.synthValue(7, lo, la, fx.POLE_N) : fx.synthValue(3, lo, la, fx.POLE_S));
    const rows = aurora.ridge(aurora.parseOvation(fx.noaaText(json)).values);
    // Tolerances: the largest deviations measured over all 256 columns of both rows, from the
    // integer rounding of the grid and its bilinear sampling, were 0.0036° (mid), 0.048° (width) and
    // 0.031 (peak). The bounds below allow about twice that and stay far below what separates the
    // two ovals (6.8° in mid, 0.33° in width, 0.4 in peak).
    const TOL = { mid: 0.02, width: 0.1, peak: 0.05 };
    const expected = [analyticRidge(7), analyticRidge(3)];
    assert.ok(Math.abs(expected[0].mid - expected[1].mid) > 100 * TOL.mid);
    assert.ok(Math.abs(expected[0].width - expected[1].width) > 3 * TOL.width);
    assert.ok(Math.abs(expected[0].peak - expected[1].peak) > 8 * TOL.peak);
    for (let r = 0; r < 2; r++) {
        assert.equal(rows[r].mid.length, 256);
        for (let i = 0; i < 256; i++) {
            const what = (r === 0 ? "north" : "south") + " column " + i;
            assert.ok(Math.abs(rows[r].mid[i] / DEG - expected[r].mid) <= TOL.mid, what + " mid " + rows[r].mid[i] / DEG);
            assert.ok(Math.abs(rows[r].width[i] / DEG - expected[r].width) <= TOL.width, what + " width " + rows[r].width[i] / DEG);
            assert.ok(Math.abs(rows[r].peak[i] - expected[r].peak) <= TOL.peak, what + " peak " + rows[r].peak[i]);
        }
    }
    const empty = aurora.ridge(new Float64Array(360 * 181));
    for (let r = 0; r < 2; r++)
        for (let i = 0; i < 256; i++) {
            assert.equal(empty[r].mid[i], 22 * DEG);
            assert.equal(empty[r].width[i], 3 * DEG);
            assert.equal(empty[r].peak[i], 0);
        }
});

// --- The cap bound -------------------------------------------------------------------------------

// The angular distance of a cell (latitude, longitude in degrees) from the nearer geomagnetic pole,
// degrees, by the spherical law of cosines.
function poleDistanceDeg(lat, lon) {
    const dist = (pole) => Math.acos(Math.min(1, Math.sin(lat * DEG) * Math.sin(pole[0] * DEG)
        + Math.cos(lat * DEG) * Math.cos(pole[0] * DEG) * Math.cos((lon - pole[1]) * DEG))) / DEG;
    return Math.min(dist(fx.POLE_N), dist(fx.POLE_S));
}

test("the cap bound: the farthest cell of at least 4 % from its nearer pole, plus 1.5°", () => {
    const grid = cells => {
        const values = new Float64Array(360 * 181);
        for (const [lon, lat, v] of cells)
            values[(lat + 90) * 360 + lon] = v;
        return values;
    };
    const near = (actual, expectedDeg, what) =>
        assert.ok(Math.abs(Math.acos(actual) / DEG - expectedDeg) < 1e-9, what + ": " + Math.acos(actual) / DEG + "°, expected " + expectedDeg);
    near(aurora.capCos(grid([[20, 65, 30]])), poleDistanceDeg(65, 20) + 1.5, "one northern cell");
    // A southern cell farther from its pole becomes the maximum.
    assert.ok(poleDistanceDeg(-45, 300) > poleDistanceDeg(65, 20));
    near(aurora.capCos(grid([[20, 65, 30], [300, -45, 10]])), poleDistanceDeg(-45, 300) + 1.5, "the southern cell");
    // Exactly 4 % counts; 3 % is ignored.
    near(aurora.capCos(grid([[20, 65, 30], [300, -45, 4]])), poleDistanceDeg(-45, 300) + 1.5, "4 % counts");
    near(aurora.capCos(grid([[20, 65, 30], [300, -45, 3]])), poleDistanceDeg(65, 20) + 1.5, "3 % is ignored");
    assert.equal(aurora.capCos(grid([])), -2, "nothing to draw");
    assert.equal(aurora.capCos(grid([[0, 0, 3.99]])), -2);
    // The k = 7 grid: the bound over every cell of at least 4 %, computed here independently.
    const values = aurora.parseOvation(K7_TEXT).values;
    let farthest = -1;
    for (const [lon, lat, v] of K7_JSON.coordinates)
        if (v >= 4)
            farthest = Math.max(farthest, poleDistanceDeg(lat, lon));
    const k7 = aurora.capCos(values);
    near(k7, farthest + 1.5, "k = 7");
    console.log("cap bound of the k = 7 grid: " + (farthest + 1.5).toFixed(3) + "° from the nearer pole, capCos " + k7);
});

test("the cap bound of a quantised grid, as read back from a picture, equals the percentage grid's", () => {
    assert.equal(aurora.SPOT_MIN_BYTE, 10);
    const sameBound = (values, what) => {
        const grid = aurora.quantise(values);
        assert.equal(aurora.capCosOfGrid(grid), aurora.capCos(values), what);
    };
    sameBound(aurora.parseOvation(K7_TEXT).values, "k = 7");
    sameBound(aurora.parseOvation(fx.noaaText(fx.synthJson(2))).values, "k = 2");
    sameBound(new Float64Array(360 * 181), "empty");
    assert.equal(aurora.capCosOfGrid(aurora.quantise(new Float64Array(360 * 181))), -2);
    // Integer percentages on either side of the threshold: 3 % (byte 8) is ignored, 4 % (byte 10) counts.
    for (const [far, v] of [[3, "3 %"], [4, "4 %"], [5, "5 %"], [100, "100 %"]]) {
        const values = new Float64Array(360 * 181);
        values[(65 + 90) * 360 + 20] = 30;
        values[(-45 + 90) * 360 + 300] = far;
        sameBound(values, v);
    }
    // Column 360 (the repeated column 0) is not read: a spot there alone is no spot.
    const grid = new Uint8Array(361 * 181);
    grid[100 * 361 + 360] = 255;
    assert.equal(aurora.capCosOfGrid(grid), -2);
});

// --- Staleness -----------------------------------------------------------------------------------

test("a forecast is fresh until its Forecast Time plus 30 minutes", () => {
    const F = Date.UTC(2026, 11, 22, 2, 45);
    assert.equal(aurora.STALE_AFTER_FORECAST_MS, 30 * MIN);
    assert.equal(aurora.fresh(F, F - HOUR), true);
    assert.equal(aurora.fresh(F, F + 30 * MIN), true);
    assert.equal(aurora.fresh(F, F + 30 * MIN + 1), false);
    assert.equal(aurora.fresh(NaN, F), false);
    assert.equal(aurora.fresh(undefined, F), false);
    assert.equal(aurora.staleAt(F), F + 30 * MIN);
});

// --- The shader's uniforms ----------------------------------------------------------------------

const OBSERVATION_MS = Date.UTC(2026, 11, 22, 1, 28);
const FORECAST_MS = Date.UTC(2026, 11, 22, 2, 45);
const K7_CAP = aurora.capCos(aurora.parseOvation(K7_TEXT).values);

// A state in which the term is on: the k = 7 grid committed, fresh at an instant before its Forecast Time.
function onState(changes) {
    return Object.assign({
        auroras: true, body: "earth", gridShown: true, capBound: K7_CAP,
        observationMs: OBSERVATION_MS, forecastMs: FORECAST_MS, timeMs: Date.UTC(2026, 11, 22, 1, 30)
    }, changes);
}

function unitAt(v, lat, lon) {
    const la = lat * DEG, lo = lon * DEG;
    assert.ok(Math.abs(Math.hypot(v.x, v.y, v.z) - 1) < 1e-12, "unit length");
    assert.ok(Math.abs(v.x - Math.cos(la) * Math.cos(lo)) < 1e-12);
    assert.ok(Math.abs(v.y - Math.sin(la)) < 1e-12);
    assert.ok(Math.abs(v.z + Math.cos(la) * Math.sin(lo)) < 1e-12);
}

test("uniforms: a fresh grid with a real cap bound switches the term on with its bound", () => {
    assert.ok(K7_CAP > -2 && K7_CAP < 1, "the k = 7 grid has a cap bound");
    const u = aurora.auroraUniforms(onState({}));
    assert.equal(u.auroraOn, 1);
    assert.equal(u.auroraCapCos, K7_CAP);
    assert.deepEqual(Object.keys(u).sort(), ["auroraCapCos", "auroraOn", "auroraTime", "poleN", "poleS"]);
});

test("uniforms: each single condition flipped switches the term off", () => {
    const off = [
        { auroras: false },
        { body: "mars" },
        { body: "moon" },
        { body: "sun" },
        { gridShown: false },
        { capBound: -2 },
        { capBound: NaN },
        { timeMs: FORECAST_MS + 30 * MIN + 1 }
    ];
    for (const change of off) {
        const u = aurora.auroraUniforms(onState(change));
        assert.equal(u.auroraOn, 0, JSON.stringify(change));
        assert.equal(u.auroraCapCos, -2, JSON.stringify(change));
    }
    // At exactly the freshness limit the term is still on, as fresh() is.
    assert.equal(aurora.auroraUniforms(onState({ timeMs: FORECAST_MS + 30 * MIN })).auroraOn, 1);
    assert.equal(aurora.fresh(FORECAST_MS, FORECAST_MS + 30 * MIN), true);
});

test("uniforms: the phase is the Observation Time modulo 3600 s and nothing else", () => {
    assert.equal(aurora.PHASE_PERIOD_S, 3600);
    const a = aurora.auroraUniforms(onState({ timeMs: Date.UTC(2026, 11, 22, 1, 30) }));
    const b = aurora.auroraUniforms(onState({ timeMs: Date.UTC(2026, 11, 22, 2, 30) }));
    assert.equal(a.auroraTime, 1680);
    assert.equal(b.auroraTime, 1680);
    assert.equal(b.auroraOn, 1);
    assert.equal(aurora.auroraUniforms(onState({ observationMs: Date.UTC(2026, 11, 22, 1, 58, 30) })).auroraTime, 3510);
    // Off, the phase still follows the file alone.
    assert.equal(aurora.auroraUniforms(onState({ auroras: false })).auroraTime, 1680);
});

test("uniforms: a local picture (no Observation or Forecast Time) has phase 0 and is never stale", () => {
    const u = aurora.auroraUniforms(onState({ observationMs: NaN, forecastMs: NaN, timeMs: Date.UTC(2030, 0, 1) }));
    assert.equal(u.auroraTime, 0);
    assert.equal(u.auroraOn, 1);
    assert.equal(aurora.auroraUniforms(onState({ observationMs: NaN, forecastMs: NaN, capBound: -2 })).auroraOn, 0);
});

test("uniforms: the poles are unit vectors at 80.8° N 72.6° W and 80.8° S 107.4° E", () => {
    const u = aurora.auroraUniforms(onState({ auroras: false }));
    unitAt(u.poleN, 80.8, -72.6);
    unitAt(u.poleS, -80.8, 107.4);
    assert.equal(u.poleN, aurora.POLE_N_VEC);
    assert.equal(u.poleS, aurora.POLE_S_VEC);
});

test("the constants", () => {
    assert.equal(aurora.OVATION_URL, "https://services.swpc.noaa.gov/json/ovation_aurora_latest.json");
    assert.equal(aurora.CHECK_INTERVAL_MIN, 30);
    assert.equal(aurora.REQUEST_TIMEOUT_MS, 120 * 1000);
    assert.equal(aurora.IMAGE_MIME, "image/bmp");
    assert.deepEqual([aurora.GRID_W, aurora.GRID_H, aurora.TEX_W, aurora.TEX_H], [360, 181, 4096, 19]);
    assert.deepEqual(Array.from(aurora.POLE_N), [80.8, -72.6]);
    assert.deepEqual(Array.from(aurora.POLE_S), [-80.8, 107.4]);
});

// --- The agent --------------------------------------------------------------------------------

// A 30-minute window boundary: 2026-12-22 00:00 UTC.
const T0 = Date.UTC(2026, 11, 22, 0, 0, 0);
const OFFSET = 7 * MIN;
const URL = "http://127.0.0.1:1/agent/json/ovation_aurora_latest.json";
const ETAG = "W/\"e089e-6632efcbfd897\"";
const LAST_MODIFIED = "Tue, 22 Dec 2026 01:35:20 GMT";
// NOAA's Forecast Time lies about 69 minutes after a fetch (the design's measurement); the tests'
// default forecast does too.
const LEAD = 69 * MIN;

// A texture as the worker sends it, for a forecast at forecastMs.
function texture(forecastMs, tag) {
    return {
        url: "data:image/bmp;base64,Qk0" + (tag || ""),
        observationMs: forecastMs - 77 * MIN,
        forecastMs: forecastMs,
        capCos: 0.79,
        max: 19
    };
}

// A fake view: records what the agent asks of it.
function makeView(agent, name) {
    const view = {
        name: name,
        id: 0,
        get: null,          // { seq, url, headers } of the GET in progress
        requestTimer: null, // { seq, ms }
        deadline: NaN,
        aborts: 0,
        shows: [],          // every version passed to show()
        shown: null,
        changes: 0
    };
    view.id = agent.register({
        startGet(seq, url, headers) { view.get = { seq: seq, url: url, headers: headers }; },
        abortGet() { view.get = null; view.aborts++; },
        show(version) { view.shows.push(version); view.shown = version; },
        armRequestTimer(seq, ms) { view.requestTimer = { seq: seq, ms: ms }; },
        stopRequestTimer() { view.requestTimer = null; },
        armCheckTimer(deadline) { view.deadline = deadline; },
        changed() { view.changes++; }
    });
    return view;
}

function join(agent, view, now, extra) {
    agent.update(view.id, Object.assign({ url: URL, joined: true, active: true, offsetMs: OFFSET }, extra || {}), now);
}

// The server answers the view's GET. For 200: opts.texture (default a forecast LEAD after now; null
// for a body that did not parse), opts.etag and opts.lastModified (default NOAA-like validators).
function answer(agent, view, status, now, opts) {
    assert.ok(view.get, view.name + " has no GET in progress");
    const seq = view.get.seq;
    view.get = null;
    const o = opts || {};
    agent.getDone(seq, status, {
        texture: status === 200 ? (o.texture === undefined ? texture(now + LEAD) : o.texture) : null,
        etag: status === 200 ? (o.etag === undefined ? ETAG : o.etag) : (o.etag || ""),
        lastModified: status === 200 ? (o.lastModified === undefined ? LAST_MODIFIED : o.lastModified) : ""
    }, now);
}

function gets(agent) {
    return agent.requestLog.filter(e => e.method === "GET").length;
}

test("start-up: one unconditional GET at once; the forecast is shown; then one conditional GET per window at the offset", () => {
    const agent = aurora.createAgent({ random: () => 0.37 });
    const a = makeView(agent, "a");
    let now = T0 + 3 * MIN;
    join(agent, a, now);
    assert.ok(a.get, "a GET at once");
    assert.equal(a.get.url, URL);
    assert.deepEqual(a.get.headers, {});
    assert.equal(a.requestTimer.ms, aurora.REQUEST_TIMEOUT_MS);
    assert.equal(agent.inFlight().url, URL);
    answer(agent, a, 200, now);
    assert.equal(a.requestTimer, null);
    assert.equal(agent.inFlight(), null);
    assert.equal(a.shows.length, 1);
    assert.deepEqual(Object.assign({}, a.shown), texture(now + LEAD));
    assert.ok(Object.isFrozen(a.shown));
    assert.equal(agent.lastSuccessMs(URL), now);
    assert.ok(a.changes > 0);
    // The window of the start-up check is checked: the next check is at the next window's offset.
    assert.equal(a.deadline, T0 + 30 * MIN + OFFSET);
    agent.evaluate(T0 + 29 * MIN);
    assert.equal(a.get, null);
    now = a.deadline;
    agent.evaluate(now);
    assert.deepEqual(a.get.headers, { "If-None-Match": ETAG, "If-Modified-Since": LAST_MODIFIED });
    // 304: a success that shows nothing new.
    answer(agent, a, 304, now);
    assert.equal(a.shows.length, 1);
    assert.equal(agent.lastSuccessMs(URL), now);
    assert.equal(a.deadline, T0 + 60 * MIN + OFFSET);
    // A second evaluation in the same window sends nothing.
    agent.evaluate(now + 5 * MIN);
    assert.equal(a.get, null);
    // A new forecast without an ETag: only If-Modified-Since next; without Last-Modified: only If-None-Match.
    now = T0 + 60 * MIN + OFFSET;
    agent.evaluate(now);
    answer(agent, a, 200, now, { etag: "", lastModified: "Tue, 22 Dec 2026 01:05:00 GMT", texture: texture(now + LEAD, "b") });
    assert.equal(a.shows.length, 2);
    assert.equal(a.shown.url, texture(0, "b").url);
    now = T0 + 90 * MIN + OFFSET;
    agent.evaluate(now);
    assert.deepEqual(a.get.headers, { "If-Modified-Since": "Tue, 22 Dec 2026 01:05:00 GMT" });
    answer(agent, a, 200, now, { etag: "W/\"x\"", lastModified: "" });
    now = T0 + 120 * MIN + OFFSET;
    agent.evaluate(now);
    assert.deepEqual(a.get.headers, { "If-None-Match": "W/\"x\"" });
    assert.equal(gets(agent), 5);
    assert.ok(agent.requestLog.every(e => e.method === "GET" && e.url === URL), "every request a GET, never a HEAD");
});

test("a 304 with nothing held is a failure", () => {
    const agent = aurora.createAgent({ random: () => 0.37 });
    const a = makeView(agent, "a");
    join(agent, a, T0);
    answer(agent, a, 304, T0);
    assert.equal(a.shown, null);
    assert.equal(a.shows.length, 0);
    assert.equal(agent.state(URL).failures, 1);
    assert.equal(a.deadline, T0 + MIN);
    agent.evaluate(T0 + MIN);
    assert.deepEqual(a.get.headers, {}, "still unconditional");
});

test("failures back off 1, 2, 4 … 60 minutes and keep the forecast shown; recovery resets the count", () => {
    const agent = aurora.createAgent({ random: () => 0.37 });
    const a = makeView(agent, "a");
    let now = T0;
    join(agent, a, now);
    // A forecast far ahead, so that it stays fresh through the whole sequence.
    answer(agent, a, 200, now, { texture: texture(T0 + 12 * HOUR) });
    const version = a.shown;
    now = T0 + 30 * MIN + OFFSET;
    agent.evaluate(now);
    const kinds = [
        () => answer(agent, a, 0, now),
        () => answer(agent, a, 503, now),
        () => answer(agent, a, 200, now, { texture: null })
    ];
    for (let n = 1; n <= 8; n++) {
        assert.ok(a.get, "attempt " + n);
        assert.deepEqual(a.get.headers, { "If-None-Match": ETAG, "If-Modified-Since": LAST_MODIFIED }, "the validators are kept");
        kinds[(n - 1) % kinds.length]();
        assert.equal(agent.state(URL).failures, n);
        assert.equal(a.deadline, now + backoffMs(n));
        assert.equal(a.shown, version, "the forecast stays shown");
        agent.evaluate(a.deadline - 1);
        assert.equal(a.get, null, "nothing before the retry time");
        now = a.deadline;
        agent.evaluate(now);
    }
    assert.deepEqual([1, 2, 3, 4, 5, 6, 7, 8].map(n => backoffMs(n) / MIN), [1, 2, 4, 8, 16, 32, 60, 60]);
    answer(agent, a, 304, now);
    assert.equal(agent.state(URL).failures, 0);
    assert.equal(a.shows.length, 1, "no show call through failures and recovery");
    const window = windowIndex(now, 30);
    assert.equal(a.deadline, (window + 1) * 30 * MIN + OFFSET);
    // The count starts again at one.
    now = a.deadline;
    agent.evaluate(now);
    answer(agent, a, 503, now);
    assert.equal(a.deadline, now + MIN);
});

test("staleness: a forecast is removed by one show(null) just after Forecast Time + 30 minutes", () => {
    const agent = aurora.createAgent({ random: () => 0.37 });
    const a = makeView(agent, "a");
    const commit = T0 + 3 * MIN;
    const F = commit + LEAD;
    join(agent, a, commit);
    answer(agent, a, 200, commit, { texture: texture(F) });
    const version = a.shown;
    assert.ok(version);
    // Every later check fails; follow the view's deadlines.
    const deadlines = [];
    let removedAt = NaN;
    let now = commit;
    while (now < F + 2 * HOUR) {
        now = a.deadline;
        deadlines.push(now);
        agent.evaluate(now);
        if (a.shows.length === 2 && isNaN(removedAt))
            removedAt = now;
        if (a.shows.length === 1)
            assert.equal(a.shown, version, "shown until the staleness instant, at " + (now - F) / MIN + " min");
        if (a.get)
            answer(agent, a, 503, now);
    }
    const removal = F + 30 * MIN + 1;
    assert.ok(deadlines.includes(removal), "the view's deadline includes Forecast Time + 30 min + 1 ms");
    assert.deepEqual(a.shows, [version, null], "exactly one removal");
    assert.equal(removedAt, removal, "removed at that evaluation");
    // The stale forecast stays held, but a 304 does not show it again.
    const s = agent.state(URL);
    assert.equal(s.version, version);
    assert.equal(s.held, true);
    while (!a.get) {
        now = a.deadline;
        agent.evaluate(now);
    }
    assert.deepEqual(a.get.headers, { "If-None-Match": ETAG, "If-Modified-Since": LAST_MODIFIED });
    answer(agent, a, 304, now);
    assert.equal(agent.state(URL).failures, 0);
    assert.deepEqual(a.shows, [version, null]);
    assert.equal(a.deadline, (windowIndex(now, 30) + 1) * 30 * MIN + OFFSET, "no staleness deadline for nothing shown");
    // A new, fresh forecast is shown.
    now = a.deadline;
    agent.evaluate(now);
    answer(agent, a, 200, now, { texture: texture(now + LEAD, "new") });
    assert.equal(a.shows.length, 3);
    assert.equal(a.shown.url, texture(0, "new").url);
});

test("a forecast that is already stale is held and never shown", () => {
    const agent = aurora.createAgent({ random: () => 0.37 });
    const a = makeView(agent, "a");
    join(agent, a, T0);
    answer(agent, a, 200, T0, { texture: texture(T0 - 31 * MIN) });
    assert.equal(a.shows.length, 0);
    assert.equal(agent.state(URL).held, true);
    assert.equal(agent.state(URL).failures, 0);
    assert.equal(a.deadline, T0 + 30 * MIN + OFFSET);
});

test("pause aborts the GET in flight; nothing is sent while paused; on resume a check happens only when due", () => {
    const agent = aurora.createAgent({ random: () => 0.37 });
    const a = makeView(agent, "a");
    let now = T0;
    join(agent, a, now);
    answer(agent, a, 200, now);
    now = T0 + 30 * MIN + OFFSET;
    agent.evaluate(now);
    const seq = a.get.seq;
    agent.update(a.id, { active: false }, now + 1000);
    assert.equal(a.aborts, 1);
    assert.equal(a.get, null);
    assert.equal(a.requestTimer, null);
    assert.equal(agent.inFlight(), null);
    assert.equal(agent.state(URL).failures, 0, "an aborted attempt is not a failure");
    // A late answer of the aborted request is ignored.
    agent.getDone(seq, 200, { texture: texture(now + LEAD, "late"), etag: "", lastModified: "" }, now + 2000);
    assert.equal(a.shows.length, 1);
    assert.equal(agent.state(URL).validators.etag, ETAG);
    agent.timedOut(seq, now + 3000);
    assert.equal(agent.state(URL).failures, 0);
    // Nothing goes out while paused, and no timer runs.
    const before = gets(agent);
    for (let t = now; t < now + 3 * HOUR; t += 7 * MIN)
        agent.evaluate(t);
    assert.equal(gets(agent), before);
    assert.ok(isNaN(a.deadline));
    // Resume within the window whose check was aborted: it is due, one GET at once.
    agent.update(a.id, { active: true }, now + 5 * MIN);
    assert.ok(a.get);
    answer(agent, a, 304, now + 5 * MIN);
    // Pause and resume within the same window after its check: nothing is due.
    agent.update(a.id, { active: false }, now + 6 * MIN);
    agent.update(a.id, { active: true }, now + 8 * MIN);
    assert.equal(a.get, null);
    assert.equal(a.deadline, T0 + 60 * MIN + OFFSET);
});

test("the owner pauses while a second active view wants the forecast: the GET is aborted and resent for it", () => {
    const agent = aurora.createAgent({ random: () => 0.37 });
    const a = makeView(agent, "a");
    const b = makeView(agent, "b");
    join(agent, a, T0);
    join(agent, b, T0);
    assert.ok(a.get);
    assert.equal(b.get, null);
    agent.update(a.id, { active: false }, T0 + 1000);
    assert.equal(a.aborts, 1);
    assert.ok(b.get, "resent for b");
    assert.equal(agent.inFlight().owner, b.id);
    assert.equal(gets(agent), 2);
    answer(agent, b, 200, T0 + 2000);
    assert.equal(a.shown, b.shown, "the paused view is shown the forecast too");
    assert.ok(a.shown);
});

test("release and return: the last view leaving releases the forecast; a return costs one unconditional GET, none during a backoff", () => {
    const agent = aurora.createAgent({ random: () => 0.37 });
    const a = makeView(agent, "a");
    let now = T0;
    join(agent, a, now);
    answer(agent, a, 200, now);
    agent.update(a.id, { joined: false, active: false }, now + MIN);
    assert.equal(a.shown, null);
    assert.equal(a.shows.length, 2);
    const s = agent.state(URL);
    assert.equal(s.held, false);
    assert.equal(s.version, null);
    assert.deepEqual(s.validators, { etag: "", lastModified: "" });
    assert.equal(s.lastCheckMs, now, "the last check stays");
    assert.ok(isNaN(a.deadline));
    join(agent, a, now + 2 * MIN);
    assert.deepEqual(a.get.headers, {});
    answer(agent, a, 200, now + 2 * MIN);
    assert.ok(a.shown);
    // A return during a backoff: nothing before the retry time.
    now = T0 + 30 * MIN + OFFSET;
    agent.evaluate(now);
    answer(agent, a, 503, now);
    agent.update(a.id, { joined: false, active: false }, now + 10 * 1000);
    join(agent, a, now + 20 * 1000);
    assert.equal(a.get, null);
    assert.equal(a.deadline, now + MIN);
    agent.evaluate(now + MIN);
    assert.deepEqual(a.get.headers, {}, "released: the retry is unconditional");
    answer(agent, a, 200, now + MIN);
    // Unregistering the last view releases too.
    agent.unregister(a.id, now + 2 * MIN);
    assert.equal(agent.state(URL).held, false);
});

test("two views share one GET per window and the same version; a view joining later is shown it without a request", () => {
    const agent = aurora.createAgent({ random: () => 0.37 });
    const a = makeView(agent, "a");
    const b = makeView(agent, "b");
    let now = T0;
    join(agent, a, now);
    join(agent, b, now);
    answer(agent, a, 200, now);
    assert.ok(a.shown);
    assert.equal(a.shown, b.shown);
    for (let w = 1; w <= 4; w++) {
        now = T0 + w * 30 * MIN + OFFSET;
        agent.evaluate(now);
        assert.ok(a.get || b.get);
        assert.ok(!(a.get && b.get));
        answer(agent, a.get ? a : b, 200, now, { texture: texture(now + LEAD, String(w)) });
        assert.equal(a.shown, b.shown);
    }
    assert.equal(gets(agent), 5);
    const c = makeView(agent, "c");
    join(agent, c, now + MIN);
    assert.equal(c.get, null);
    assert.equal(c.shown, a.shown);
    assert.equal(gets(agent), 5);
});

test("the time limit: 120 s by default; a time-out is a failure, a stale one is ignored", () => {
    const agent = aurora.createAgent({ random: () => 0.37 });
    const a = makeView(agent, "a");
    join(agent, a, T0);
    assert.equal(a.requestTimer.ms, 120000);
    const seq = a.get.seq;
    agent.timedOut(seq + 1, T0 + 1000);
    assert.ok(a.get, "a stale seq is ignored");
    agent.timedOut(seq, T0 + 120000);
    assert.equal(a.aborts, 1);
    assert.equal(agent.inFlight(), null);
    assert.equal(agent.state(URL).failures, 1);
    assert.equal(a.deadline, T0 + 120000 + MIN);
    // A view's own time limit.
    const other = aurora.createAgent({ random: () => 0.37 });
    const b = makeView(other, "b");
    join(other, b, T0, { timeoutMs: 5000 });
    assert.equal(b.requestTimer.ms, 5000);
});

test("a clock moved back reopens its window; a far retry time is clamped", () => {
    const agent = aurora.createAgent({ random: () => 0.37 });
    const a = makeView(agent, "a");
    join(agent, a, T0 + 5 * HOUR);
    answer(agent, a, 200, T0 + 5 * HOUR);
    // Back to an earlier window: that window is unchecked, due at its offset.
    agent.evaluate(T0 + MIN);
    assert.equal(a.deadline, T0 + OFFSET);
    agent.evaluate(T0 + OFFSET);
    assert.ok(a.get);
    answer(agent, a, 503, T0 + OFFSET);
    assert.equal(a.deadline, T0 + OFFSET + MIN);
    // Back by a day during the backoff: the retry is clamped to now plus the backoff.
    agent.evaluate(T0 - DAY);
    assert.equal(a.deadline, T0 - DAY + MIN);
});

test("inactive and unjoined views: no request and no deadline; the random offset is drawn once", () => {
    let draws = 0;
    const agent = aurora.createAgent({ random: () => { draws++; return 0.5; } });
    const a = makeView(agent, "a");
    agent.update(a.id, { url: URL, joined: false, active: false }, T0);
    agent.update(a.id, { joined: true, active: false }, T0);
    for (let t = T0; t < T0 + 3 * HOUR; t += 7 * MIN)
        agent.evaluate(t);
    assert.equal(gets(agent), 0);
    assert.ok(isNaN(a.deadline));
    agent.update(a.id, { active: true }, T0 + 3 * HOUR);
    answer(agent, a, 200, T0 + 3 * HOUR);
    // Without an explicit offset, the process's fraction: half the window.
    assert.equal(a.deadline, T0 + 3 * HOUR + 30 * MIN + 15 * MIN);
    agent.evaluate(a.deadline);
    answer(agent, a, 304, a.deadline);
    assert.equal(draws, 1);
});

test("no clock is read: Date.now and argument-less Date throw while the agent and the data path run", () => {
    const RealDate = globalThis.Date;
    const realNow = RealDate.now;
    class ClocklessDate extends RealDate {
        constructor(...args) {
            if (args.length === 0)
                throw new Error("the clock was read (new Date())");
            super(...args);
        }
        static now() {
            throw new Error("the clock was read (Date.now())");
        }
    }
    try {
        globalThis.Date = ClocklessDate;
        RealDate.now = ClocklessDate.now;
        const t = aurora.textureFromText(K7_TEXT);
        aurora.auroraUniforms(onState({}));
        const agent = aurora.createAgent({ random: () => 0.37 });
        const a = makeView(agent, "a");
        join(agent, a, T0);
        answer(agent, a, 200, T0, { texture: t });
        agent.evaluate(a.deadline);
        answer(agent, a, 503, a.deadline);
        agent.evaluate(a.deadline);
        agent.timedOut(a.get.seq, a.deadline + 1000);
        agent.evaluate(t.forecastMs + 31 * MIN);
        agent.update(a.id, { joined: false, active: false }, t.forecastMs + 32 * MIN);
    } finally {
        globalThis.Date = RealDate;
        RealDate.now = realNow;
    }
});

// --- Requests and bytes per day ------------------------------------------------------------------

// Sizes of NOAA's answers, bytes: test inputs named as the measurements of the milestone's design
// (one real 200 and one real 304; docs/aurora-data.md states them), which cannot be re-measured
// without contacting NOAA.
const NOAA_BODY_BYTES = 152857;          // the gzip body of a 200 on the wire
const NOAA_HEADERS_200_BYTES = 761;      // response headers of a 200
const NOAA_HEADERS_304_BYTES = 641;      // response headers of a 304
// Request header bytes as Qt 6.12's XMLHttpRequest sends them over HTTP/1.1 (measured against a
// loopback server, with NOAA's host name in Host): unconditional, and with NOAA-length validators.
const REQUEST_BYTES = 193;
const CONDITIONAL_REQUEST_BYTES = 283;

// The most attempts one URL can make within one window of intervalMin minutes: attempts follow each
// other at the backoff delays 1, 2, 4 … 60 minutes until one succeeds; after a success the next
// waits for the next window. So the attempts within a window are at most the backoff offsets
// 0, b(1), b(1) + b(2), … that fit into it.
function attemptsPerWindow(intervalMin) {
    let n = 0;
    for (let t = 0; t < intervalMin * MIN; t += backoffMs(n))
        n++;
    return n;
}

// Simulates one process for 24 hours with viewCount views against a server whose answers come from
// behaviour(attempt, t, conditional) → { status, texture } (texture: what the worker parsed for a 200,
// null when the body did not parse). Requests are answered after latencyMs. returns, when given, are
// the times (offsets from the start) every view leaves and returns at once (Earth → another body →
// Earth). The process's offset fraction is random's.
function simulateDay(behaviour, startOffset, latencyMs, returns, viewCount) {
    const agent = aurora.createAgent({ random: () => 0.37 });
    const views = [];
    for (let i = 0; i < (viewCount || 1); i++)
        views.push(makeView(agent, "v" + i));
    const start = T0 + startOffset;
    const end = start + DAY;
    let now = start;
    let attempt = 0;
    const switches = (returns || []).map(t => start + t).filter(t => t < end);
    let downloads = 0, notModified = 0, bytes = 0, switchesDone = 0;
    const joinAll = () => { for (const v of views) join(agent, v, now, { offsetMs: NaN }); };
    joinAll();
    for (let guard = 0; guard < 1000000; ++guard) {
        const owner = views.find(v => v.get);
        if (owner) {
            now += latencyMs;
            if (now >= end)
                break;
            const conditional = Object.keys(owner.get.headers).length > 0;
            bytes += conditional ? CONDITIONAL_REQUEST_BYTES : REQUEST_BYTES;
            const r = behaviour(attempt++, now, conditional);
            if (r.status === 200) {
                downloads++;
                bytes += NOAA_HEADERS_200_BYTES + NOAA_BODY_BYTES;
            } else if (r.status === 304) {
                notModified++;
                bytes += NOAA_HEADERS_304_BYTES;
            }
            answer(agent, owner, r.status, now, { texture: r.texture, etag: "W/\"e" + attempt + "\"" });
            continue;
        }
        const nextSwitch = switches.length > 0 ? switches[0] : Infinity;
        let nextCheck = Infinity;
        for (const v of views)
            if (!isNaN(v.deadline))
                nextCheck = Math.min(nextCheck, v.deadline);
        const next = Math.min(nextSwitch, nextCheck);
        if (!(next < end))
            break;
        now = Math.max(now, next);
        if (nextSwitch <= nextCheck) {
            switches.shift();
            switchesDone++;
            for (const v of views)
                agent.update(v.id, { joined: false, active: false }, now);
            joinAll();
        } else {
            agent.evaluate(now);
        }
    }
    return { gets: gets(agent), downloads: downloads, notModified: notModified, bytes: bytes, switches: switchesDone };
}

test("requests and bytes per day stay within the bound derived from the constants", () => {
    const I = aurora.CHECK_INTERVAL_MIN;
    const perWindow = attemptsPerWindow(I);
    assert.equal(perWindow, 5);
    const windows = Math.ceil(DAY / (I * MIN)) + 1;
    assert.equal(windows, 49);
    // Per window at most one chain that is not started by a return plus one per return.
    const bound = S => perWindow * (windows + S);
    const fresh200 = t => ({ status: 200, texture: texture(t + LEAD) });
    const behaviours = {
        "a new file at every check": (n, t) => fresh200(t),
        "always 304 after the first": (n, t, conditional) => conditional ? { status: 304 } : fresh200(t),
        "always failing (status 0)": () => ({ status: 0 }),
        "always failing (503)": () => ({ status: 503 }),
        "always unparsable": () => ({ status: 200, texture: null })
    };
    for (let k = 0; k <= perWindow; ++k) {
        behaviours["fail " + k + " times per window"] = (() => {
            const seen = {};
            return (n, t) => {
                const key = windowIndex(t, I);
                seen[key] = (seen[key] || 0) + 1;
                return seen[key] <= k ? { status: 503 } : fresh200(t);
            };
        })();
    }
    const every13 = [];
    for (let t = 13 * MIN; t < DAY; t += 13 * MIN)
        every13.push(t);
    const schedules = { "no returns": null, "a return every 13 minutes": every13 };
    let worst = { gets: 0, bytes: 0 };
    let worstReturns = { gets: 0, switches: 0 };
    for (const [scheduleName, returns] of Object.entries(schedules)) {
        for (const [name, behaviour] of Object.entries(behaviours)) {
            for (const startOffset of [0, 7 * MIN, 29 * MIN]) {
                for (const latency of [200, 20 * 1000]) {
                    for (const viewCount of [1, 2]) {
                        const r = simulateDay(behaviour, startOffset, latency, returns, viewCount);
                        const label = name + ", " + scheduleName + ", start +" + startOffset / MIN + " min, latency " + latency
                            + ", " + viewCount + " view(s)";
                        assert.ok(r.gets <= bound(r.switches), label + ": " + r.gets + " GETs with " + r.switches + " returns");
                        assert.ok(r.downloads <= r.gets, label);
                        if (!returns) {
                            worst = { gets: Math.max(worst.gets, r.gets), bytes: Math.max(worst.bytes, r.bytes) };
                            if (name === "a new file at every check" || name === "always 304 after the first")
                                assert.ok(r.gets <= windows, label + ": at most one check per window");
                        } else if (r.gets > worstReturns.gets) {
                            worstReturns = { gets: r.gets, switches: r.switches };
                        }
                    }
                }
            }
        }
    }
    // The typical case: NOAA publishes a new file every few minutes, so each check downloads one.
    const typical = simulateDay(behaviours["a new file at every check"], 7 * MIN, 200, null, 1);
    assert.equal(typical.gets, DAY / (I * MIN), "one check per window, the start-up GET being its window's");
    assert.equal(typical.downloads, typical.gets);
    assert.equal(typical.bytes, typical.gets * (NOAA_BODY_BYTES + NOAA_HEADERS_200_BYTES) + REQUEST_BYTES
        + (typical.gets - 1) * CONDITIONAL_REQUEST_BYTES);
    const two = simulateDay(behaviours["a new file at every check"], 7 * MIN, 200, null, 2);
    assert.equal(two.gets, typical.gets, "two views share one request per window");
    const returning = simulateDay(behaviours["a new file at every check"], 7 * MIN, 200, every13, 1);
    console.log("aurora forecast, " + I + "-min windows: typical " + typical.gets + " GETs and " + typical.downloads
        + " downloads a day, " + typical.bytes + " bytes; worst simulated without returns " + worst.gets + " GETs, "
        + worst.bytes + " bytes; bound " + bound(0) + " GETs plus " + perWindow + " per return; a return every 13 minutes: "
        + returning.gets + " GETs (" + returning.switches + " returns), worst " + worstReturns.gets + " GETs ("
        + worstReturns.switches + " returns)");
});
