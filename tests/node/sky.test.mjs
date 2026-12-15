// SPDX-License-Identifier: MIT
// Behaviour of package/contents/ui/sky.mjs: precession against a published reference,
// the structure of the matrices and the per-day precession cache, the composed sky
// transform, upstream Earth Now's exposure rules, input handling and purity.
//
// Expected values come from outside the module: Meeus, Astronomical Algorithms, 2nd ed.,
// Example 21.b (precession), upstream's updateStars in reference/earth-now/web/index.html
// transcribed by line (exposure), and upstream's planets.js subsolarOfDate (the Sun).
//
// Tolerances:
// - 0.01″ for the precession matrix against Meeus: Meeus prints the result to 0.001 s of
//   right ascension (0.015″) and 0.01″ of declination, and the IAU 1976 angles reproduce
//   it to 0.0004″ and 0.0044″; a matrix transposed or with a wrong axis swap is off by
//   hundreds of arcseconds.
// - 0.1″ through precess() at the instant: the cached matrix of the instant's UTC day is
//   evaluated at 12:00 UTC, which moves a position by up to about 0.07″ (precession is
//   about 50″ per year).
// - 1e-14 for orthonormality and 1e-12 between equivalent compositions and against the
//   exposure transcription: double-precision rounding of a few operations.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

import * as astronomy from "../../package/contents/ui/astronomy.mjs";
import * as sky from "../../package/contents/ui/sky.mjs";
import { VIEWS, cameraBasis } from "../../package/contents/ui/camera.mjs";
import { FALLBACK_PLACE } from "../../package/contents/ui/place.mjs";

const upstreamSource = readFileSync(new URL("../../reference/earth-now/web/planets.js", import.meta.url));
const upstream = await import("data:text/javascript;base64," + upstreamSource.toString("base64"));

const DEG = Math.PI / 180;
const ARCSEC_PER_DEG = 3600;
const wrap180 = (a) => ((a % 360) + 540) % 360 - 180;
const JD_UNIX_EPOCH = 2440587.5;
const msOfJd = (jd) => (jd - JD_UNIX_EPOCH) * 86400000;

const GRID = [];
for (let ra = 0; ra <= 330; ra += 30)
    for (let dec = -90; dec <= 90; dec += 15)
        GRID.push({ ra, dec });

const apply = (m, v) => ({
    x: m[0] * v.x + m[1] * v.y + m[2] * v.z,
    y: m[3] * v.x + m[4] * v.y + m[5] * v.z,
    z: m[6] * v.x + m[7] * v.y + m[8] * v.z,
});
const maxDiff = (a, b) => Math.max(Math.abs(a.x - b.x), Math.abs(a.y - b.y), Math.abs(a.z - b.z));
const angleArcsec = (a, b) => {
    const cross = Math.hypot(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x);
    const dot = a.x * b.x + a.y * b.y + a.z * b.z;
    return Math.atan2(cross, dot) / DEG * ARCSEC_PER_DEG;
};

function assertRotation(m, what) {
    for (let i = 0; i < 3; i++) {
        for (let j = 0; j < 3; j++) {
            const d = m[3 * i] * m[3 * j] + m[3 * i + 1] * m[3 * j + 1] + m[3 * i + 2] * m[3 * j + 2];
            assert.ok(Math.abs(d - (i === j ? 1 : 0)) <= 1e-14, `${what}: row ${i} · row ${j} = ${d}`);
        }
    }
    const det = m[0] * (m[4] * m[8] - m[5] * m[7]) - m[1] * (m[3] * m[8] - m[5] * m[6]) + m[2] * (m[3] * m[7] - m[4] * m[6]);
    assert.ok(Math.abs(det - 1) <= 1e-14, `${what}: determinant ${det}`);
}

// --- Precession against Meeus Example 21.b -------------------------------------------

// θ Persei: J2000.0 position and annual proper motion, the epoch 2028 Nov 13.19 TD
// (JD 2462088.69) and the published result.
const THETA_PERSEI = {
    ra0: (2 + 44 / 60 + 11.986 / 3600) * 15,
    dec0: 49 + 13 / 60 + 42.48 / 3600,
    pmRaSecPerYear: 0.03425,
    pmDecArcsecPerYear: -0.0895,
    jd: 2462088.69,
    ra: (2 + 46 / 60 + 11.331 / 3600) * 15,
    dec: 49 + 20 / 60 + 54.54 / 3600,
};

/** θ Persei at the epoch with its proper motion applied, still in the J2000.0 equinox. */
function thetaPerseiMoved() {
    const years = (THETA_PERSEI.jd - 2451545) / 365.25;
    return {
        ra: THETA_PERSEI.ra0 + THETA_PERSEI.pmRaSecPerYear * 15 / 3600 * years,
        dec: THETA_PERSEI.dec0 + THETA_PERSEI.pmDecArcsecPerYear / 3600 * years,
    };
}

function raDecOf(v) {
    return { ra: ((Math.atan2(-v.z, v.x) / DEG) % 360 + 360) % 360, dec: Math.asin(v.y) / DEG };
}

test("precessionMatrixOfCenturies reproduces Meeus Example 21.b (θ Persei) within 0.01″", () => {
    const moved = thetaPerseiMoved();
    const T = (THETA_PERSEI.jd - 2451545) / 36525;
    const result = raDecOf(apply(sky.precessionMatrixOfCenturies(T), astronomy.latLonToVec(moved.dec, moved.ra)));
    const dRa = wrap180(result.ra - THETA_PERSEI.ra) * ARCSEC_PER_DEG, dDec = (result.dec - THETA_PERSEI.dec) * ARCSEC_PER_DEG;
    assert.ok(Math.abs(dRa) <= 0.01, `right ascension off by ${dRa}″`);
    assert.ok(Math.abs(dDec) <= 0.01, `declination off by ${dDec}″`);
});

test("precess reproduces Meeus Example 21.b at the instant within 0.1″ (cached noon-of-day matrix)", () => {
    const moved = thetaPerseiMoved();
    const result = sky.precess(moved.ra, moved.dec, msOfJd(THETA_PERSEI.jd));
    const dRa = wrap180(result.ra - THETA_PERSEI.ra) * ARCSEC_PER_DEG, dDec = (result.dec - THETA_PERSEI.dec) * ARCSEC_PER_DEG;
    assert.ok(Math.abs(dRa) <= 0.1, `right ascension off by ${dRa}″`);
    assert.ok(Math.abs(dDec) <= 0.1, `declination off by ${dDec}″`);
});

// --- Structure and cache ------------------------------------------------------------

test("precessionMatrixOfCenturies(0) is the identity", () => {
    const m = sky.precessionMatrixOfCenturies(0);
    const identity = [1, 0, 0, 0, 1, 0, 0, 0, 1];
    assert.equal(m.length, 9);
    for (let i = 0; i < 9; i++)
        assert.ok(m[i] === identity[i], `element ${i}: ${m[i]}`);
    assert.ok(Object.isFrozen(m));
});

test("precession matrices are rotations (orthonormal, determinant 1)", () => {
    for (const T of [-2, 0.27, 0.5])
        assertRotation(sky.precessionMatrixOfCenturies(T), "T = " + T);
});

test("the precession cache holds one matrix per UTC day, evaluated at 12:00 UTC", () => {
    const start = Date.UTC(2026, 2, 20, 0, 0, 0, 0);
    const end = Date.UTC(2026, 2, 20, 23, 59, 59, 999);
    const next = Date.UTC(2026, 2, 21, 0, 0, 0, 0);
    const a = sky.precessionMatrix(start);
    assert.ok(sky.precessionMatrix(end) === a, "same UTC day, same object");
    assert.ok(sky.precessionMatrix(new Date(end)) === a, "a Date of the same day, same object");
    assert.ok(Object.isFrozen(a));
    const b = sky.precessionMatrix(next);
    assert.ok(b !== a, "the next day has its own matrix");
    assert.deepEqual(b, sky.precessionMatrixOfCenturies(astronomy.julianCenturiesSinceJ2000(Date.UTC(2026, 2, 21, 12))));
    assert.deepEqual(sky.precessionMatrix(start),
        sky.precessionMatrixOfCenturies(astronomy.julianCenturiesSinceJ2000(Date.UTC(2026, 2, 20, 12))));
});

test("the cached matrix differs from the instant's matrix by less than 0.1″ at the ends of the day", () => {
    for (const ms of [Date.UTC(2026, 2, 20, 0, 0, 0), Date.UTC(2026, 2, 20, 23, 59, 59), Date.UTC(2049, 6, 1, 0, 0, 0)]) {
        const cached = sky.precessionMatrix(ms);
        const exact = sky.precessionMatrixOfCenturies(astronomy.julianCenturiesSinceJ2000(ms));
        for (const { ra, dec } of GRID) {
            const v = astronomy.latLonToVec(dec, ra);
            const offset = angleArcsec(apply(cached, v), apply(exact, v));
            assert.ok(offset < 0.1, `RA ${ra}, Dec ${dec} at ${new Date(ms).toISOString()}: ${offset}″`);
        }
    }
});

test("skyDirection equals siderealDirection of the precessed position and skyMatrix · sky vector", () => {
    const instants = [Date.UTC(2024, 5, 20, 12), Date.UTC(2026, 2, 20, 14, 5, 30), Date.UTC(1800, 0, 1), Date.UTC(2050, 11, 31, 23, 59, 59)];
    for (const ms of instants) {
        const m = sky.skyMatrix(ms);
        assertRotation(m, "skyMatrix at " + new Date(ms).toISOString());
        assert.ok(Object.isFrozen(m));
        for (const { ra, dec } of GRID.concat([{ ra: 101.287155, dec: -16.716117 }])) {
            const direction = sky.skyDirection(ra, dec, ms);
            const p = sky.precess(ra, dec, ms);
            const what = `RA ${ra}, Dec ${dec} at ${new Date(ms).toISOString()}`;
            assert.ok(maxDiff(direction, sky.siderealDirection(p.ra, p.dec, ms)) <= 1e-12, what + " (precess)");
            assert.ok(maxDiff(direction, apply(m, astronomy.latLonToVec(dec, ra))) <= 1e-12, what + " (skyMatrix)");
            assert.ok(p.ra >= 0 && p.ra < 360, what + ": RA of date " + p.ra);
        }
    }
});

test("at J2000.0 skyDirection equals siderealDirection (no precession)", () => {
    const ms = Date.UTC(2000, 0, 1, 12, 0, 0);
    for (const { ra, dec } of GRID) {
        const diff = maxDiff(sky.skyDirection(ra, dec, ms), sky.siderealDirection(ra, dec, ms));
        assert.ok(diff <= 1e-15, `RA ${ra}, Dec ${dec}: ${diff}`);
    }
});

// --- Exposure against upstream's updateStars ------------------------------------------

// three.js MathUtils.smoothstep(x, min, max).
function threeSmoothstep(x, min, max) {
    if (x <= min) return 0;
    if (x >= max) return 1;
    x = (x - min) / (max - min);
    return x * x * (3 - 2 * x);
}

// index.html 1817–1822 for the Earth: cd from the normalised camera position, dark, deep,
// the star exposure and the Milky Way strength.
function upstreamExposure(cameraPosition, sunDir) {
    const l = Math.hypot(cameraPosition.x, cameraPosition.y, cameraPosition.z);
    const n = { x: cameraPosition.x / l, y: cameraPosition.y / l, z: cameraPosition.z / l };
    const cd = n.x * sunDir.x + n.y * sunDir.y + n.z * sunDir.z;
    const dark = threeSmoothstep(-cd, 0.08, 0.5);
    const deep = threeSmoothstep(-cd, 0.3, 0.7);
    return { cd, dark, deep, starExposure: 2.2 + 58 * dark, milkyWayStrength: 0.085 * deep };
}

// Upstream's latLonToVec (index.html 95–98).
function upstreamLatLonToVec(lat, lon) {
    const la = lat * DEG, lo = lon * DEG;
    return { x: Math.cos(la) * Math.cos(lo), y: Math.sin(la), z: -Math.cos(la) * Math.sin(lo) };
}

function assertExposureClose(actual, expected, what) {
    for (const key of ["cd", "dark", "deep", "starExposure", "milkyWayStrength"])
        assert.ok(Math.abs(actual[key] - expected[key]) <= 1e-12, `${what}: ${key} ${actual[key]} vs ${expected[key]}`);
}

const SUN = upstreamLatLonToVec(10, 30);
// A unit vector perpendicular to SUN: on its meridian, 90° further south.
const PERPENDICULAR = upstreamLatLonToVec(-80, 30);

/** A camera position at distance r whose direction makes cosine cd with SUN. */
function cameraAt(cd, r) {
    const s = Math.sqrt(1 - cd * cd);
    return {
        x: r * (cd * SUN.x + s * PERPENDICULAR.x),
        y: r * (cd * SUN.y + s * PERPENDICULAR.y),
        z: r * (cd * SUN.z + s * PERPENDICULAR.z),
    };
}

const CDS = [1, 0.5, 0, -0.05, -0.08, -0.2, -0.29, -0.3, -0.4, -0.5, -0.6, -0.7, -0.9, -1];

test("exposure equals upstream's updateStars at fixed Sun angles and camera distances", () => {
    for (const cd of CDS) {
        for (const r of [1.004, 6.102]) {
            const position = cameraAt(cd, r);
            const ours = sky.exposure(position, SUN);
            assertExposureClose(ours, upstreamExposure(position, SUN), `cd ${cd}, r ${r}`);
            assert.ok(Math.abs(ours.cd - cd) <= 1e-12, `cd ${cd}: ${ours.cd}`);
            assert.ok(Object.isFrozen(ours));
        }
    }
});

test("exposure reaches upstream's day and night values at the smoothstep edges", () => {
    for (const cd of CDS) {
        const e = sky.exposure(cameraAt(cd, 2), SUN);
        if (cd >= -0.08) {
            assert.ok(e.dark <= 1e-12 && Math.abs(e.starExposure - 2.2) <= 1e-12, `cd ${cd}: dark ${e.dark}`);
        }
        if (cd <= -0.5) {
            assert.ok(Math.abs(e.dark - 1) <= 1e-12 && Math.abs(e.starExposure - 60.2) <= 1e-12, `cd ${cd}: dark ${e.dark}`);
        }
        if (cd >= -0.3) {
            assert.ok(e.deep <= 1e-12 && e.milkyWayStrength <= 1e-12, `cd ${cd}: deep ${e.deep}`);
        }
        if (cd <= -0.7) {
            assert.ok(Math.abs(e.deep - 1) <= 1e-12 && Math.abs(e.milkyWayStrength - 0.085) <= 1e-12, `cd ${cd}: deep ${e.deep}`);
        }
    }
    // Strictly inside the ranges the values are exact.
    const day = sky.exposure(cameraAt(1, 1), SUN), night = sky.exposure(cameraAt(-1, 1), SUN);
    assert.equal(day.dark, 0);
    assert.equal(day.starExposure, 2.2);
    assert.equal(day.milkyWayStrength, 0);
    assert.equal(night.dark, 1);
    assert.equal(night.deep, 1);
    assert.equal(night.milkyWayStrength, 0.085);
});

test("exposureAt at the fallback place equals upstream with upstream's Sun", () => {
    for (const ms of [Date.UTC(2026, 2, 20, 0, 0, 0), Date.UTC(2026, 2, 20, 12, 0, 0)]) {
        const s = upstream.subsolarOfDate(new Date(ms));
        const expected = upstreamExposure(upstreamLatLonToVec(FALLBACK_PLACE.lat, FALLBACK_PLACE.lon), upstreamLatLonToVec(s.lat, s.lon));
        assertExposureClose(sky.exposureAt(FALLBACK_PLACE.lat, FALLBACK_PLACE.lon, ms), expected, new Date(ms).toISOString());
    }
});

test("exposureAt equals exposure at the camera position of every view (view independence)", () => {
    const ms = Date.UTC(2026, 11, 21, 18, 30, 0);
    const s = astronomy.subsolarOfDate(ms), sun = astronomy.latLonToVec(s.lat, s.lon);
    for (const lat of [FALLBACK_PLACE.lat, 0, -33.87, 90, -90]) {
        const ours = sky.exposureAt(lat, FALLBACK_PLACE.lon, ms);
        for (const [id, view] of Object.entries(VIEWS)) {
            const params = Object.assign({ lat, lon: FALLBACK_PLACE.lon }, view);
            assertExposureClose(ours, sky.exposure(cameraBasis(params).position, sun), `${id} at lat ${lat}`);
        }
    }
});

// --- Input handling and purity ------------------------------------------------------

test("with the Sun shown the exposure is upstream's day at every camera (cd = 1)", () => {
    // upstream's updateStars with the Sun shown: cd = 1, so the day values of upstreamExposure.
    const day = upstreamExposure(cameraAt(1, 2), SUN);
    for (const ms of [Date.UTC(2026, 2, 20, 0, 0, 0), Date.UTC(2026, 8, 1, 18, 30, 0)]) {
        for (const [lat, lon] of [[0, 0], [0, 180], [89, 0], [-60, 120]]) {
            const e = sky.exposureAt(lat, lon, ms, "sun");
            assert.equal(e.dark, 0, `${lat}, ${lon}`);
            assert.equal(e.deep, 0, `${lat}, ${lon}`);
            assert.equal(e.starExposure, sky.DAY_STAR_EXPOSURE, `${lat}, ${lon}`);
            assert.equal(e.milkyWayStrength, 0, `${lat}, ${lon}`);
            assertExposureClose(e, day, `${lat}, ${lon}`);
            // The night side of the Earth at the same instant stays dark for the Earth.
            assert.equal(e, sky.SUN_EXPOSURE);
        }
        const sub = astronomy.subsolarOfDate(ms);
        assert.equal(sky.exposureAt(-sub.lat, sub.lon + 180, ms).dark, 1);
    }
    assert.ok(Object.isFrozen(sky.SUN_EXPOSURE));
    assert.deepEqual(Object.keys(sky.SUN_EXPOSURE).sort(), Object.keys(sky.exposure(cameraAt(1, 2), SUN)).sort());
    for (const bad of [new Date(NaN), NaN, "2026-03-20", undefined])
        assert.throws(() => sky.exposureAt(0, 0, bad, "sun"), TypeError);
    assert.throws(() => sky.exposureAt(NaN, 0, Date.UTC(2026, 2, 20), "sun"), TypeError);
});

test("invalid inputs throw the documented errors", () => {
    const ms = Date.UTC(2026, 2, 20);
    const badNumbers = [NaN, Infinity, -Infinity, "10", undefined, null, {}];
    for (const bad of badNumbers) {
        assert.throws(() => sky.siderealDirection(bad, 0, ms), TypeError);
        assert.throws(() => sky.siderealDirection(0, bad, ms), TypeError);
        assert.throws(() => sky.precess(bad, 0, ms), TypeError);
        assert.throws(() => sky.precess(0, bad, ms), TypeError);
        assert.throws(() => sky.skyDirection(bad, 0, ms), TypeError);
        assert.throws(() => sky.skyDirection(0, bad, ms), TypeError);
        assert.throws(() => sky.precessionMatrixOfCenturies(bad), TypeError);
        assert.throws(() => sky.exposureAt(bad, 0, ms), TypeError);
        assert.throws(() => sky.exposureAt(0, bad, ms), TypeError);
        assert.throws(() => sky.exposure({ x: bad, y: 0, z: 1 }, SUN), TypeError);
        assert.throws(() => sky.exposure({ x: 1, y: 0, z: 0 }, { x: 1, y: bad, z: 0 }), TypeError);
    }
    assert.throws(() => sky.exposure(null, SUN), TypeError);
    assert.throws(() => sky.exposure({ x: 1, y: 0, z: 0 }, undefined), TypeError);
    assert.throws(() => sky.exposure({ x: 0, y: 0, z: 0 }, SUN), RangeError);

    const badTimes = [new Date(NaN), NaN, Infinity, "2026-03-20", undefined, null, {}];
    for (const bad of badTimes) {
        assert.throws(() => sky.siderealDirection(0, 0, bad), TypeError);
        assert.throws(() => sky.precessionMatrix(bad), TypeError);
        assert.throws(() => sky.precess(0, 0, bad), TypeError);
        assert.throws(() => sky.skyMatrix(bad), TypeError);
        assert.throws(() => sky.skyDirection(0, 0, bad), TypeError);
        assert.throws(() => sky.exposureAt(0, 0, bad), TypeError);
    }
});

test("no function reads the clock", () => {
    const ms = Date.UTC(2031, 4, 17, 8, 9, 10);
    const run = (time) => [
        sky.siderealDirection(101.287155, -16.716117, time),
        sky.precessionMatrixOfCenturies(0.31),
        sky.precessionMatrix(time),
        sky.precess(101.287155, -16.716117, time),
        sky.skyMatrix(time),
        sky.skyDirection(101.287155, -16.716117, time),
        sky.exposure({ x: 0.2, y: 0.5, z: -0.8 }, SUN),
        sky.exposureAt(FALLBACK_PLACE.lat, FALLBACK_PLACE.lon, time),
    ];
    const expectedFromMs = run(ms);

    const RealDate = globalThis.Date;
    const realNow = RealDate.now;
    // A Date whose clock-reading forms throw: argument-less construction and Date.now().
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
    let fromMs;
    let fromDate;
    try {
        globalThis.Date = ClocklessDate;
        RealDate.now = ClocklessDate.now;
        fromMs = run(ms);
        fromDate = run(new ClocklessDate(ms));
    } finally {
        globalThis.Date = RealDate;
        RealDate.now = realNow;
    }
    assert.deepEqual(fromMs, expectedFromMs);
    assert.deepEqual(fromDate, expectedFromMs);
});
