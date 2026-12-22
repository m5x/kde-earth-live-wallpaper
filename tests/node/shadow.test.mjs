// SPDX-License-Identifier: MIT
// Checks of package/contents/ui/shadow.mjs: the shadow's centre against NASA's central lines,
// the rule "an eclipse is in progress" against the global penumbral contacts P1 and P4, the
// info line's minute ticks around them, that nothing is in progress outside an eclipse, that
// the shader's flag and pre-test never cut the shadow, the frame against astronomy.mjs, input
// handling and that no function reads the clock.
//
// Reference data: tests/node/fixtures/solar-eclipses.json (NASA Eclipse Web Site, "Eclipse
// Predictions by Fred Espenak, NASA's GSFC"): the central line of the total eclipses of
// 2024-04-08 and 2026-08-12 and the annular eclipse of 2023-10-14 every two minutes (UT,
// geodetic WGS 84), the greatest eclipse, and P1 and P4 derived from the published polynomial
// Besselian elements.
//
// NASA computed these with the ΔT it predicted (deltaT_s); the eclipses happened at the ΔT the IERS
// observed (tests/node/fixtures/delta-t.json, eclipses[date].deltaT_s). Every reference is
// converted to the observed ΔT before it is compared: an event at a fixed TT occurs at
// UT + (ΔT_NASA − ΔT_obs), and a ground point moves west by the Earth's sidereal rotation over
// that shift, 360.98564736629° / 86400 s per second of it; the latitude is unchanged.
//
// Bounds: each is the measured value rounded up (0.1 km, 5 s, 1e-4 Earth radii, 0.1″); the module
// and the fixtures are deterministic, so a bound fails only when the model or a fixture changes
// (docs/development.md "Shadow module").
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

import * as shadow from "../../package/contents/ui/shadow.mjs";
import * as astronomy from "../../package/contents/ui/astronomy.mjs";
import { minuteFloor, MINUTE_MS } from "../../package/contents/ui/pacing.mjs";

const FIXTURE = JSON.parse(readFileSync(new URL("fixtures/solar-eclipses.json", import.meta.url), "utf8"));
const ECLIPSES = FIXTURE.eclipses;
const OBSERVED = JSON.parse(readFileSync(new URL("fixtures/delta-t.json", import.meta.url), "utf8")).eclipses;
const DATES = ["2024-04-08", "2026-08-12", "2023-10-14"];

// Largest distance of the shadow's centre from the published central line converted to the
// observed ΔT, km, over every row.
const CENTRE_BOUND_KM = { "2024-04-08": 34.5, "2026-08-12": 46.3, "2023-10-14": 38.0 };
// Central-line rows where the axis passes beside the limb (UT as published): the first row of
// 2024-04-08, at sunrise, and the last row of 2026-08-12, at sunset, where the published point
// lies on the limb.
const MISSES = { "2024-04-08": ["16:40"], "2026-08-12": ["18:32"], "2023-10-14": [] };
// The rule's first and last instants against the derived P1 and P4 converted to the observed ΔT,
// seconds (negative: before): it turns on at most 40 s before P1 and never after it, and off never
// before P4 and at most 35 s after it.
const RULE_START_BOUND_S = [-40, 0];
const RULE_END_BOUND_S = [0, 35];
// The shadow Moon against astronomy.mjs moonPositionEarthFixed, Earth radii; the shadow Sun's
// direction against subsolarOfDate, arcseconds.
const MOON_FRAME_BOUND = 0.0224;
const SUN_FRAME_BOUND_ARCSEC = 29.6;

// The design's 7 instants per eclipse (UT): three before, the greatest eclipse, three after.
const DESIGN_INSTANTS = {
    "2024-04-08": ["16:50", "17:18", "17:48", "GE", "18:46", "19:16", "19:44"],
    "2026-08-12": ["17:06", "17:20", "17:34", "GE", "18:00", "18:14", "18:28"],
    "2023-10-14": ["16:24", "16:56", "17:28", "GE", "18:32", "19:04", "19:36"],
};

const DEG = Math.PI / 180;
const F = 1 / 298.257223563;
// The Earth's sidereal rotation, degrees per second.
const SIDEREAL_DEG_PER_S = 360.98564736629 / 86400;

/**
 * A NASA reference of the eclipse on date converted to the observed ΔT: { ms, lat, lon } with ms
 * the UT instant shifted by ΔT_NASA − ΔT_obs and lon (when the reference has a point) moved west by
 * the Earth's rotation over that shift.
 */
function observed(date, ref) {
    const shift = ECLIPSES[date].deltaT_s - OBSERVED[date].deltaT_s;
    const out = { ms: Date.parse(ref.ut) + shift * 1000 };
    if (ref.lon !== undefined) {
        out.lat = ref.lat;
        out.lon = (((ref.lon - SIDEREAL_DEG_PER_S * shift) % 360) + 540) % 360 - 180;
    }
    return out;
}

// --- Geometry written for the test (independent of shadowContour) --------------------

const v = (o) => [o.x, o.y, o.z];
const sub = (a, b) => [a[0] - b[0], a[1] - b[1], a[2] - b[2]];
const dot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
const norm = (a) => Math.hypot(a[0], a[1], a[2]);
const mul = (a, s) => [a[0] * s, a[1] * s, a[2] * s];
const unit = (a) => mul(a, 1 / norm(a));
const cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];

/**
 * The first point where the line p + t·u (u unit, towards the Earth) meets the WGS 84
 * ellipsoid in the latLonToVec frame (y = polar axis, equatorial radius 1), or null.
 */
function hitEllipsoid(p, u) {
    const k = 1 / (1 - F);
    const P = [p[0], p[1] * k, p[2]], U = [u[0], u[1] * k, u[2]];
    const a = dot(U, U), b = dot(P, U), c = dot(P, P) - 1, disc = b * b - a * c;
    if (disc < 0)
        return null;
    const t = (-b - Math.sqrt(disc)) / a;
    return [p[0] + t * u[0], p[1] + t * u[1], p[2] + t * u[2]];
}

/** Geodetic latitude and east-positive longitude (degrees) of a point on the ellipsoid. */
function geodetic(q) {
    const rho = Math.hypot(q[0], q[2]);
    return { lat: Math.atan2(q[1], rho * (1 - F) * (1 - F)) / DEG, lon: Math.atan2(-q[2], q[0]) / DEG };
}

/** Great-circle distance in km on a sphere of 6371.0 km. */
function surfaceKm(a, b) {
    const p1 = a.lat * DEG, p2 = b.lat * DEG, dl = (b.lon - a.lon) * DEG;
    const h = Math.sin((p2 - p1) / 2) ** 2 + Math.cos(p1) * Math.cos(p2) * Math.sin(dl / 2) ** 2;
    return 2 * 6371.0 * Math.asin(Math.min(1, Math.sqrt(h)));
}

/**
 * The shadow's centre: where the axis from the Sun's centre through the Moon's meets the
 * ellipsoid; null where the axis passes beside the limb (the central line's end at sunset).
 */
function shadowCentre(ms) {
    const g = shadow.shadowGeometry(ms);
    const m = v(g.moon);
    const q = hitEllipsoid(m, unit(sub(m, v(g.sun))));
    return q === null ? null : geodetic(q);
}

/** Upstream's occult(): the fraction of the Sun's disc a sphere covers (double precision). */
function occult(ab, as, sep) {
    if (sep >= ab + as)
        return 0;
    const total = Math.min(1, (ab * ab) / (as * as));
    const t = Math.min(1, Math.max(0, (ab + as - sep) / Math.max(ab + as - Math.abs(ab - as), 1e-6)));
    return total * t * t * (3 - 2 * t);
}

/** The shader's hidden fraction at the surface point with unit normal N (WGS 84 lift). */
function hiddenAt(N, g) {
    const e2 = F * (2 - F);
    const Pe = mul([N[0], (1 - e2) * N[1], N[2]], 1 / Math.sqrt(1 - e2 * N[1] * N[1]));
    const toM = sub(v(g.moon), Pe), dm = norm(toM);
    const u = mul(toM, 1 / dm), s = unit(sub(v(g.sun), Pe));
    const sep = Math.atan2(norm(cross(u, s)), dot(u, s));
    return { hidden: occult(Math.asin(Math.min(shadow.MOON_RADIUS / dm, 1)), g.sunRadius, sep), cos: dot(u, s) };
}

const stats = (xs) => ({ max: Math.max(...xs), mean: xs.reduce((a, b) => a + b, 0) / xs.length });

// --- Shadow centre against NASA -----------------------------------------------------

for (const date of DATES) {
    test(`the shadow's centre lies on NASA's central line of ${date}`, () => {
        const e = ECLIPSES[date];
        const errors = [], misses = [];
        for (const row of e.central) {
            const ref = observed(date, row);
            const c = shadowCentre(ref.ms);
            if (c === null)
                misses.push(row.ut.slice(11, 16));
            else
                errors.push(surfaceKm(c, ref));
        }
        const all = stats(errors);
        const design = DESIGN_INSTANTS[date].map((hm) => {
            const ref = observed(date, hm === "GE" ? e.greatest : e.central.find((row) => row.ut === `${date}T${hm}:00Z`));
            return surfaceKm(shadowCentre(ref.ms), ref);
        });
        const seven = stats(design);
        console.log(`${date}: shadow centre vs NASA at the observed ΔT, ${errors.length} rows: max ${all.max.toFixed(3)} km, mean ${all.mean.toFixed(2)} km; `
            + `7 instants: max ${seven.max.toFixed(2)} km, mean ${seven.mean.toFixed(2)} km; axis beside the limb at [${misses.join(", ")}]`);
        assert.ok(all.max <= CENTRE_BOUND_KM[date], `max ${all.max} km > ${CENTRE_BOUND_KM[date]} km`);
        assert.deepEqual(misses, MISSES[date]);
    });
}

// --- The rule against P1 and P4 -----------------------------------------------------

test("the rule turns on at P1 and off at P4, and the minute ticks follow within a minute", () => {
    const report = [];
    for (const date of DATES) {
        const p1 = observed(date, ECLIPSES[date].P1).ms, p4 = observed(date, ECLIPSES[date].P4).ms;
        let first = null, last = null;
        for (let ms = p1 - 3600000; ms <= p4 + 3600000; ms += 5000) {
            if (shadow.solarEclipseInProgress(ms)) {
                if (first === null)
                    first = ms;
                last = ms;
            }
        }
        assert.ok(first !== null, `${date}: never in progress`);
        const start = (first - p1) / 1000, end = (last - p4) / 1000;
        assert.ok(start >= RULE_START_BOUND_S[0] && start <= RULE_START_BOUND_S[1], `${date}: start − P1 = ${start} s`);
        assert.ok(end >= RULE_END_BOUND_S[0] && end <= RULE_END_BOUND_S[1], `${date}: end − P4 = ${end} s`);
        // The info line evaluates the rule at its minute ticks.
        let shownFirst = null, shownLast = null;
        for (let minute = minuteFloor(p1 - 3600000); minute <= p4 + 3600000; minute += MINUTE_MS) {
            if (shadow.solarEclipseInProgress(minute)) {
                if (shownFirst === null)
                    shownFirst = minute;
                shownLast = minute;
            }
        }
        assert.ok(Math.abs(shownFirst - p1) <= MINUTE_MS, `${date}: notice from ${new Date(shownFirst).toISOString()}`);
        assert.ok(Math.abs(shownLast - p4) <= MINUTE_MS, `${date}: notice last shown ${new Date(shownLast).toISOString()}`);
        report.push(`${date} start − P1 ${start} s, end − P4 ${end} s; notice first ${new Date(shownFirst).toISOString().slice(11, 16)}, last ${new Date(shownLast).toISOString().slice(11, 16)}`);
    }
    console.log("rule vs derived P1/P4 at the observed ΔT: " + report.join("; "));
});

// --- Nothing outside an eclipse -----------------------------------------------------

// Instants pinned by the existing render, pacing, README, live-cloud and translation tests
// (Date.UTC months are 0-based there).
const PINNED = [
    "2024-03-20T12:00:00Z", "2024-03-20T22:00:00Z", "2024-06-20T12:00:00Z", "2024-12-21T00:00:00Z",
    "2024-06-20T10:00:00Z", "2024-03-20T00:00:00Z", "2024-06-20T20:51:00Z", "2024-12-21T09:21:00Z",
    "2024-03-20T11:00:00Z", "2024-03-20T10:00:00Z", "2024-03-20T13:00:00Z", "2024-03-21T00:00:00Z",
    "2024-03-21T01:00:00Z", "2024-12-21T23:00:00Z", "2024-06-20T11:00:00Z", "2024-03-20T17:30:00Z",
    "2024-06-20T19:00:00Z", "2024-06-20T18:00:00Z", "2024-12-21T00:20:00Z", "2024-02-08T19:25:00Z",
    "2024-03-03T18:20:00Z", "2024-01-01T23:30:00Z", "2024-01-01T12:00:00Z", "2024-06-20T00:00:00Z",
    "2026-03-20T14:05:00Z", "2026-03-20T14:05:30Z", "2026-03-20T14:06:00Z", "2000-01-01T12:00:00Z",
    "1800-12-21T00:00:00Z",
];

test("no eclipse is in progress at the pinned test instants, within two days of each", () => {
    for (const iso of PINNED) {
        const t0 = Date.parse(iso);
        for (let ms = t0 - 2 * 86400000; ms <= t0 + 2 * 86400000; ms += 600000) {
            const g = shadow.shadowGeometry(ms);
            assert.equal(g.inProgress, false, `${new Date(ms).toISOString()} (near ${iso})`);
            assert.equal(shadow.eclipseUniforms(g).eclipseOn, 0);
        }
    }
});

test("no eclipse is in progress at a new Moon without a solar eclipse nor at a full Moon", () => {
    // New Moon 2024-05-08 03:22 UT and full Moon 2024-04-23 23:49 UT (NASA, "Phases of the
    // Moon: 2001 to 2100"); NASA's catalogue lists no solar eclipse in May 2024.
    for (const iso of ["2024-05-08T03:22:00Z", "2024-04-23T23:49:00Z"]) {
        const t0 = Date.parse(iso);
        let closest = Infinity;
        for (let ms = t0 - 86400000; ms <= t0 + 86400000; ms += 300000) {
            const g = shadow.shadowGeometry(ms);
            assert.equal(g.inProgress, false, new Date(ms).toISOString());
            assert.equal(shadow.eclipseUniforms(g).eclipseOn, 0);
            if (g.moon.x * g.sun.x + g.moon.y * g.sun.y + g.moon.z * g.sun.z > 0)
                closest = Math.min(closest, g.offAxis);
        }
        if (iso.startsWith("2024-05-08"))
            assert.ok(closest > 1.6, `new Moon: closest ${closest} Earth radii from the axis`);
    }
});

// --- Flag and pre-test --------------------------------------------------------------

/** Surface normals: a 3° grid over the Earth and a 0.2° grid within 6° of the Earth's point nearest the axis. */
function surfaceGrid(g) {
    const points = [];
    for (let lat = -88.5; lat <= 88.5; lat += 3)
        for (let lon = -180; lon < 180; lon += 3)
            points.push(v(astronomy.latLonToVec(lat, lon)));
    // The Earth's point nearest the shadow axis: the Earth's centre's foot on the axis, normalised.
    const m = v(g.moon), axis = unit(sub(m, v(g.sun)));
    const foot = sub(m, mul(axis, dot(m, axis)));
    const n = norm(foot) > 1e-9 ? unit(foot) : mul(axis, -1);
    const e1 = unit(cross(n, Math.abs(n[1]) < 0.9 ? [0, 1, 0] : [1, 0, 0])), e2 = cross(n, e1);
    for (let a = -6; a <= 6; a += 0.2)
        for (let b = -6; b <= 6; b += 0.2)
            points.push(unit([n[0] + Math.tan(a * DEG) * e1[0] + Math.tan(b * DEG) * e2[0],
                n[1] + Math.tan(a * DEG) * e1[1] + Math.tan(b * DEG) * e2[1],
                n[2] + Math.tan(a * DEG) * e1[2] + Math.tan(b * DEG) * e2[2]]));
    return points;
}

test("wherever the shader's formula hides sunlight, the flag is on and the pre-test passes", () => {
    let hiddenPoints = 0;
    for (const date of DATES) {
        const e = ECLIPSES[date];
        const instants = [Date.parse(e.greatest.ut)];
        for (const contact of [Date.parse(e.P1.ut), Date.parse(e.P4.ut)])
            for (let ms = contact - 600000; ms <= contact + 600000; ms += 10000)
                instants.push(ms);
        for (const ms of instants) {
            const g = shadow.shadowGeometry(ms), uniforms = shadow.eclipseUniforms(g);
            const sunDir = unit(v(g.sun));
            for (const N of surfaceGrid(g)) {
                if (dot(N, sunDir) <= -0.12)
                    continue;
                const h = hiddenAt(N, g);
                if (h.hidden > 0) {
                    hiddenPoints++;
                    assert.equal(uniforms.eclipseOn, 1, `${new Date(ms).toISOString()}: hidden ${h.hidden} with the flag off`);
                    assert.ok(h.cos >= uniforms.eclipseCos, `${new Date(ms).toISOString()}: cos ${h.cos} < eclipseCos ${uniforms.eclipseCos}`);
                }
            }
        }
    }
    assert.ok(hiddenPoints > 0);
});

// --- Frame consistency --------------------------------------------------------------

test("the shadow's Moon and Sun agree with astronomy.mjs in frame and units", () => {
    let moonMax = 0, sunMax = 0;
    for (let ms = Date.UTC(2000, 0, 1); ms <= Date.UTC(2050, 0, 1); ms += 86400000 * 36.53 + 3600000 * 5.3) {
        const a = v(shadow.shadowMoonCentre(ms)), b = v(astronomy.moonPositionEarthFixed(ms));
        moonMax = Math.max(moonMax, norm(sub(a, b)));
        const s = unit(v(shadow.shadowSunCentre(ms))), ss = astronomy.subsolarOfDate(ms);
        const u = v(astronomy.latLonToVec(ss.lat, ss.lon));
        sunMax = Math.max(sunMax, Math.atan2(norm(cross(s, u)), dot(s, u)) / DEG * 3600);
    }
    console.log(`frame: shadow Moon vs moonPositionEarthFixed max ${moonMax.toFixed(5)} Earth radii; shadow Sun vs subsolarOfDate max ${sunMax.toFixed(2)}″`);
    assert.ok(moonMax <= MOON_FRAME_BOUND, `Moon ${moonMax}`);
    assert.ok(sunMax <= SUN_FRAME_BOUND_ARCSEC, `Sun ${sunMax}″`);
});

// --- Uniforms and contour -----------------------------------------------------------

test("eclipseUniforms: neutral for null, the flag follows inProgress, the cut-off from the geometry", () => {
    const neutral = shadow.eclipseUniforms(null);
    assert.equal(neutral.eclipseOn, 0);
    assert.equal(neutral.eclipseCos, 1);
    const g = shadow.shadowGeometry(Date.parse(ECLIPSES["2024-04-08"].greatest.ut));
    const u = shadow.eclipseUniforms(g);
    assert.equal(g.inProgress, true);
    assert.equal(u.eclipseOn, 1);
    assert.deepEqual(u.moonPos, g.moon);
    assert.deepEqual(u.sunPos, g.sun);
    assert.equal(u.sunRadius, g.sunRadius);
    const expected = Math.cos(Math.asin(shadow.MOON_RADIUS / (norm(v(g.moon)) - 1)) + g.sunRadius + shadow.ECLIPSE_CUTOFF_MARGIN);
    assert.ok(Math.abs(u.eclipseCos - expected) < 1e-15);
    assert.throws(() => shadow.eclipseUniforms(undefined), TypeError);
    assert.throws(() => shadow.eclipseUniforms({ moon: g.moon }), TypeError);
});

test("shadowContour: the axis and two rings on the ground during an eclipse, nothing outside", () => {
    const ge = ECLIPSES["2024-04-08"].greatest;
    const g = shadow.shadowGeometry(Date.parse(ge.ut));
    const points = shadow.shadowContour(g);
    assert.equal(points.length, 1 + 2 * shadow.CONTOUR_DIRECTIONS);
    for (const p of points) {
        assert.ok(p !== null);
        assert.ok(Math.abs(norm(v(p)) - 1) < 1e-12);
    }
    // The axis point lies within the umbra's half-width of the published greatest-eclipse point.
    const a = points[0], ll = { lat: Math.asin(a.y) / DEG, lon: Math.atan2(-a.z, a.x) / DEG };
    assert.ok(surfaceKm(ll, ge) < 30, `axis point ${JSON.stringify(ll)}`);
    // The half-overlap ring lies farther from the axis point than the umbra's edge.
    const dist = (p) => norm(sub(v(p), v(a)));
    for (let k = 0; k < shadow.CONTOUR_DIRECTIONS; k++)
        assert.ok(dist(points[1 + k]) > dist(points[1 + shadow.CONTOUR_DIRECTIONS + k]));
    assert.deepEqual(shadow.shadowContour(null), []);
    assert.deepEqual(shadow.shadowContour(shadow.shadowGeometry(Date.parse("2024-03-20T12:00:00Z"))), []);
    assert.throws(() => shadow.shadowContour(42), TypeError);
});

// --- Input handling and the clock ---------------------------------------------------

test("invalid times throw TypeError", () => {
    for (const bad of [NaN, Infinity, "2024-04-08", null, undefined, new Date(NaN), {}]) {
        assert.throws(() => shadow.deltaTSeconds(bad), TypeError);
        assert.throws(() => shadow.shadowMoonCentre(bad), TypeError);
        assert.throws(() => shadow.shadowSunCentre(bad), TypeError);
        assert.throws(() => shadow.shadowGeometry(bad), TypeError);
        assert.throws(() => shadow.solarEclipseInProgress(bad), TypeError);
    }
});

test("a millisecond count and the equivalent Date give the same results", () => {
    const date = new Date(ECLIPSES["2026-08-12"].greatest.ut);
    assert.deepEqual(shadow.shadowGeometry(date.getTime()), shadow.shadowGeometry(date));
});

test("no function reads the clock", () => {
    const ms = Date.parse(ECLIPSES["2024-04-08"].greatest.ut);
    const run = (time) => {
        const g = shadow.shadowGeometry(time);
        return [shadow.deltaTSeconds(time), shadow.shadowMoonCentre(time), shadow.shadowSunCentre(time), g,
            shadow.solarEclipseInProgress(time), shadow.eclipseUniforms(g), shadow.eclipseUniforms(null), shadow.shadowContour(g)];
    };
    const expected = run(ms);
    const RealDate = Date;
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
    let fromMs, fromDate;
    try {
        globalThis.Date = ClocklessDate;
        RealDate.now = ClocklessDate.now;
        fromMs = run(ms);
        fromDate = run(new ClocklessDate(ms));
    } finally {
        globalThis.Date = RealDate;
        RealDate.now = realNow;
    }
    assert.deepEqual(fromMs, expected);
    assert.deepEqual(fromDate, expected);
});
