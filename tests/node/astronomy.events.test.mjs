// SPDX-License-Identifier: MIT
// Checks of package/contents/ui/astronomy.mjs against known astronomical events and
// conventions, independent of upstream Earth Now. Each expected value names its source.
import { test } from "node:test";
import assert from "node:assert/strict";

import * as astronomy from "../../package/contents/ui/astronomy.mjs";

const wrap180 = (a) => ((a % 360) + 540) % 360 - 180;
const at = (iso) => new Date(iso);

// The Sun formulas are good to about 0.01° (Astronomical Almanac low-precision formulas,
// as upstream states). Event times are rounded to the minute, which changes the Sun's
// declination by less than 0.0003° (it changes by at most about 0.4° per day).
const EVENT_TOLERANCE_DEG = 0.02;

test("GMST at J2000.0 is 280.46° (18h 41m 50.5s, Astronomical Almanac)", () => {
    const gmst = astronomy.gmstDegOfDate(at("2000-01-01T12:00:00Z"));
    assert.ok(Math.abs(wrap180(gmst - 280.46)) <= 0.01, `GMST ${gmst}`);
});

test("the sub-solar latitude is near 0° at the equinoxes", () => {
    // Equinox times published by the US Naval Observatory.
    for (const iso of ["2024-03-20T03:06:00Z", "2024-09-22T12:44:00Z", "2026-03-20T14:46:00Z"]) {
        const { lat } = astronomy.subsolarOfDate(at(iso));
        assert.ok(Math.abs(lat) <= EVENT_TOLERANCE_DEG, `${iso}: latitude ${lat}`);
    }
});

test("the sub-solar latitude equals the obliquity at the solstices", () => {
    // Solstice times published by the US Naval Observatory; sign: north in June, south in December.
    const solstices = [
        ["2024-06-20T20:51:00Z", 1],
        ["2024-12-21T09:21:00Z", -1],
        ["2026-06-21T08:24:00Z", 1],
        ["2026-12-21T20:50:00Z", -1],
    ];
    for (const [iso, sign] of solstices) {
        // IAU mean obliquity of the ecliptic: ε = 23.439291° − 0.0130042°·T.
        const T = astronomy.julianCenturiesSinceJ2000(at(iso));
        const obliquity = 23.439291 - 0.0130042 * T;
        const { lat } = astronomy.subsolarOfDate(at(iso));
        assert.equal(Math.sign(lat), sign, `${iso}: latitude ${lat} has the wrong sign`);
        assert.ok(Math.abs(Math.abs(lat) - obliquity) <= EVENT_TOLERANCE_DEG,
            `${iso}: latitude ${lat}, obliquity ${obliquity}`);
    }
});

test("the sub-solar longitude at 12:00 UTC follows the equation of time, east-positive", () => {
    // Equation of time EoT (apparent − mean solar time) from published tables. With a
    // positive EoT the Sun is ahead of mean time: at 12:00 UTC it has already crossed the
    // Greenwich meridian and stands west of it, so lon = −EoT · 0.25° per minute.
    const cases = [
        ["2025-11-03T12:00:00Z", 16 + 25 / 60], // EoT ≈ +16 min 25 s → lon ≈ −4.10°
        ["2025-02-11T12:00:00Z", -(14 + 15 / 60)], // EoT ≈ −14 min 15 s → lon ≈ +3.56°
    ];
    for (const [iso, eotMinutes] of cases) {
        const expected = -eotMinutes * 0.25;
        const { lon } = astronomy.subsolarOfDate(at(iso));
        assert.ok(Math.abs(lon - expected) <= 0.1, `${iso}: longitude ${lon}, expected ${expected}`);
    }
    // Near a zero of the equation of time the Sun stands over Greenwich at noon UTC.
    const { lon } = astronomy.subsolarOfDate(at("2025-06-13T12:00:00Z"));
    assert.ok(Math.abs(lon) <= 0.25, `2025-06-13 noon: longitude ${lon}`);
});

test("the sub-solar longitude is east-positive through the day", () => {
    for (const day of ["2024-01-15", "2024-04-15", "2025-07-15", "2026-10-15"]) {
        const midnight = astronomy.subsolarOfDate(at(`${day}T00:00:00Z`)).lon;
        assert.ok(Math.abs(midnight) >= 170, `${day} 00:00 UTC: longitude ${midnight}`);
        // At 18:00 UTC the Sun is over the Americas.
        const evening = astronomy.subsolarOfDate(at(`${day}T18:00:00Z`)).lon;
        assert.ok(Math.abs(evening - -90) <= 10, `${day} 18:00 UTC: longitude ${evening}`);
    }
});

test("latLonToVec follows upstream's Earth-fixed frame (y = north, lon 0 = +x, east = −z)", () => {
    const cases = [
        [0, 0, [1, 0, 0]],
        [90, 0, [0, 1, 0]],
        [90, 123, [0, 1, 0]],
        [-90, 0, [0, -1, 0]],
        [-90, -45, [0, -1, 0]],
        [0, 90, [0, 0, -1]],
        [0, -90, [0, 0, 1]],
        [0, 180, [-1, 0, 0]],
    ];
    for (const [lat, lon, [x, y, z]] of cases) {
        const v = astronomy.latLonToVec(lat, lon);
        assert.ok(Math.abs(v.x - x) <= 1e-12 && Math.abs(v.y - y) <= 1e-12 && Math.abs(v.z - z) <= 1e-12,
            `(${lat}, ${lon}) → (${v.x}, ${v.y}, ${v.z}), expected (${x}, ${y}, ${z})`);
    }
});

test("latLonToVec returns unit vectors", () => {
    for (let lat = -90; lat <= 90; lat += 15) {
        for (let lon = -180; lon <= 180; lon += 20) {
            const { x, y, z } = astronomy.latLonToVec(lat, lon);
            assert.ok(Math.abs(Math.hypot(x, y, z) - 1) <= 1e-12, `(${lat}, ${lon}) length ${Math.hypot(x, y, z)}`);
        }
    }
});

test("the sub-solar direction turns about 90° westward about the pole from 12:00 to 18:00 UTC", () => {
    for (const day of ["2024-03-01", "2025-08-20", "2026-12-05"]) {
        const direction = (iso) => {
            const { lat, lon } = astronomy.subsolarOfDate(at(iso));
            const v = astronomy.latLonToVec(lat, lon);
            return Math.atan2(-v.z, v.x) / astronomy.DEG; // longitude of the vector in the frame
        };
        const turn = wrap180(direction(`${day}T18:00:00Z`) - direction(`${day}T12:00:00Z`));
        assert.ok(Math.abs(turn - -90) <= 2, `${day}: turned ${turn}°`);
    }
});

const BAD_TIMES = [new Date(NaN), NaN, Infinity, -Infinity, "2024-01-01", undefined, null, {}];

test("time may be a Date or epoch milliseconds; anything else throws TypeError", () => {
    const date = at("2024-05-01T10:20:30Z");
    const ms = date.getTime();
    assert.deepEqual(astronomy.subsolarOfDate(ms), astronomy.subsolarOfDate(date));
    assert.equal(astronomy.gmstDegOfDate(ms), astronomy.gmstDegOfDate(date));
    assert.equal(astronomy.daysSinceJ2000(ms), astronomy.daysSinceJ2000(date));
    assert.equal(astronomy.julianCenturiesSinceJ2000(ms), astronomy.julianCenturiesSinceJ2000(date));

    const timeFunctions = [
        astronomy.subsolarOfDate,
        astronomy.gmstDegOfDate,
        astronomy.daysSinceJ2000,
        astronomy.julianCenturiesSinceJ2000,
        astronomy.moonFromEarth,
        astronomy.moonPositionEarthFixed,
    ];
    for (const fn of timeFunctions) {
        for (const bad of BAD_TIMES) {
            assert.throws(() => fn(bad), TypeError, `${fn.name}(${String(bad)})`);
        }
    }
    for (const name of astronomy.BODY_IDS) {
        for (const bad of BAD_TIMES) {
            for (const fn of [astronomy.bodyState, astronomy.heliocentricLongitude,
                astronomy.planetGeocentricJ2000, astronomy.bodyToIcrf]) {
                assert.throws(() => fn(name, bad), TypeError, `${fn.name}(${name}, ${String(bad)})`);
            }
            assert.throws(() => astronomy.bodyState(name, bad, { lightTime: true }), TypeError,
                `bodyState(${name}, ${String(bad)}, light-time)`);
        }
    }
});

test("no function reads the clock", () => {
    const ms = Date.UTC(2031, 4, 17, 8, 9, 10);
    const run = (time) => [
        astronomy.subsolarOfDate(time),
        astronomy.gmstDegOfDate(time),
        astronomy.daysSinceJ2000(time),
        astronomy.julianCenturiesSinceJ2000(time),
        astronomy.moonFromEarth(time),
        astronomy.moonPositionEarthFixed(time),
        astronomy.heliocentricLongitude("earth", time),
        ...astronomy.BODY_IDS.map((name) => [
            astronomy.bodyState(name, time),
            astronomy.bodyState(name, time, { lightTime: true }),
            astronomy.heliocentricLongitude(name, time),
            astronomy.planetGeocentricJ2000(name, time),
            astronomy.bodyToIcrf(name, time),
        ]),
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

// --- Other bodies -------------------------------------------------------------------

test("a millisecond count and the equivalent Date give the same Moon and planet results", () => {
    const date = at("2027-02-03T04:05:06Z");
    const ms = date.getTime();
    assert.deepEqual(astronomy.moonFromEarth(ms), astronomy.moonFromEarth(date));
    assert.deepEqual(astronomy.moonPositionEarthFixed(ms), astronomy.moonPositionEarthFixed(date));
    for (const name of astronomy.BODY_IDS) {
        assert.deepEqual(astronomy.bodyState(name, ms), astronomy.bodyState(name, date));
        assert.deepEqual(astronomy.bodyState(name, ms, { lightTime: true }), astronomy.bodyState(name, date, { lightTime: true }));
        assert.equal(astronomy.heliocentricLongitude(name, ms), astronomy.heliocentricLongitude(name, date));
        assert.deepEqual(astronomy.planetGeocentricJ2000(name, ms), astronomy.planetGeocentricJ2000(name, date));
        assert.deepEqual(astronomy.bodyToIcrf(name, ms), astronomy.bodyToIcrf(name, date));
    }
});

test("unknown body names throw RangeError", () => {
    const ms = Date.UTC(2026, 0, 1);
    for (const name of ["pluto", "", undefined, null, "Moon", "earth", "sun", 3]) {
        assert.throws(() => astronomy.bodyState(name, ms), RangeError, `bodyState(${String(name)})`);
        assert.throws(() => astronomy.planetGeocentricJ2000(name, ms), RangeError, `planetGeocentricJ2000(${String(name)})`);
        assert.throws(() => astronomy.bodyToIcrf(name, ms), RangeError, `bodyToIcrf(${String(name)})`);
    }
    for (const name of ["pluto", "", undefined, null, "Moon", "sun"])
        assert.throws(() => astronomy.heliocentricLongitude(name, ms), RangeError, `heliocentricLongitude(${String(name)})`);
    for (const name of ["pluto", "", undefined, null, "Moon"])
        assert.throws(() => astronomy.bodyRotationDegPerDay(name), RangeError, `bodyRotationDegPerDay(${String(name)})`);
    // Upstream turns the Sun at 0° per day; the Earth has rotation elements and a heliocentric longitude.
    assert.equal(astronomy.bodyRotationDegPerDay("sun"), 0);
    assert.equal(astronomy.bodyRotationDegPerDay("earth"), 360.9856235);
    assert.ok(Number.isFinite(astronomy.heliocentricLongitude("earth", ms)));
});

test("bodyState options must be an object with a boolean lightTime", () => {
    const ms = Date.UTC(2026, 0, 1);
    for (const bad of [5, "yes", true, null, { lightTime: "yes" }, { lightTime: 1 }, { lightTime: null }])
        assert.throws(() => astronomy.bodyState("mars", ms, bad), TypeError, `options ${JSON.stringify(bad)}`);
    assert.deepEqual(astronomy.bodyState("mars", ms, {}), astronomy.bodyState("mars", ms));
    assert.deepEqual(astronomy.bodyState("mars", ms, { lightTime: false }), astronomy.bodyState("mars", ms));
});

test("the Moon's pole and prime meridian follow the IAU lunar model with its periodic terms", () => {
    // IAU WGCCRE 2009 report (Archinal et al. 2011), Table 2, in the report's per-day form
    // of the arguments: En = a + b·d, d in days and T in Julian centuries after J2000.0.
    const E = [
        [125.045, -0.0529921], [250.089, -0.1059842], [260.008, 13.0120009], [176.625, 13.3407154],
        [357.529, 0.9856003], [311.589, 26.4057084], [134.963, 13.0649930], [276.617, 0.3287146],
        [34.226, 1.7484877], [15.134, -0.1589763], [119.743, 0.0036096], [239.961, 0.1643573],
        [25.053, 12.9590088],
    ];
    const RA = [-3.8787, -0.1204, 0.0700, -0.0172, 0, 0.0072, 0, 0, 0, -0.0052, 0, 0, 0.0043];
    const DEC = [1.5419, 0.0239, -0.0278, 0.0068, 0, -0.0029, 0.0009, 0, 0, 0.0008, 0, 0, -0.0009];
    const PM = [3.5610, 0.1208, -0.0642, 0.0158, 0.0252, -0.0066, -0.0047, -0.0046, 0.0028, 0.0052, 0.0040, 0.0019, -0.0044];
    const D = Math.PI / 180;
    const iau = (d) => {
        const T = d / 36525;
        let ra = 269.9949 + 0.0031 * T, dec = 66.5392 + 0.0130 * T, w = 38.3213 + 13.17635815 * d - 1.4e-12 * d * d;
        for (let n = 0; n < 13; n++) {
            const e = (E[n][0] + E[n][1] * d) * D;
            ra += RA[n] * Math.sin(e);
            dec += DEC[n] * Math.cos(e);
            w += PM[n] * Math.sin(e);
        }
        return { ra, dec, w, meanRa: 269.9949 + 0.0031 * T, sinE1: Math.sin((E[0][0] + E[0][1] * d) * D) };
    };
    // Every year 2000–2019 (a full 18.6-year cycle of E1), J2000.0, the instants of
    // tests/qml/tst_astronomy.qml and both ends of 1800–2050.
    const instants = [Date.UTC(2000, 0, 1, 12), Date.UTC(2024, 5, 20, 20, 51), Date.UTC(1850, 1, 11, 6, 30),
        Date.UTC(1800, 0, 1), Date.UTC(2050, 11, 31, 23, 59, 59)];
    for (let year = 2000; year < 2020; year++)
        instants.push(Date.UTC(year, 3, 15, 6, 0, 0));
    let largest = { sinE1: 0, offset: 0 };
    for (const ms of instants) {
        const d = astronomy.daysSinceJ2000(ms);
        const expected = iau(d);
        const m = astronomy.bodyToIcrf("moon", ms);
        // The body's north pole and prime meridian on the J2000 equator, standard axes
        // (x, y, z) = layout (x, −z, y).
        const pole = [m[1], -m[7], m[4]], meridian = [m[0], -m[6], m[3]];
        const ra = Math.atan2(pole[1], pole[0]) / D, dec = Math.asin(pole[2]) / D;
        const q = [-Math.sin(ra * D), Math.cos(ra * D), 0];
        const qxm = [q[1] * meridian[2] - q[2] * meridian[1], q[2] * meridian[0] - q[0] * meridian[2], q[0] * meridian[1] - q[1] * meridian[0]];
        const w = Math.atan2(qxm[0] * pole[0] + qxm[1] * pole[1] + qxm[2] * pole[2],
            q[0] * meridian[0] + q[1] * meridian[1] + q[2] * meridian[2]) / D;
        const iso = new Date(ms).toISOString();
        for (const [what, ours, theirs] of [["α0", ra, expected.ra], ["δ0", dec, expected.dec], ["W", w, expected.w]]) {
            const diff = Math.abs(wrap180(ours - theirs));
            assert.ok(diff <= 1e-9, `${what} at ${iso}: ${ours} vs IAU ${theirs} (|Δ| = ${diff}°)`);
        }
        if (Math.abs(expected.sinE1) > largest.sinE1)
            largest = { sinE1: Math.abs(expected.sinE1), offset: Math.abs(wrap180(ra - expected.meanRa)), iso };
    }
    // The terms are present: where |sin E1| is largest, the pole stands from the mean pole in
    // right ascension by at least the E1 term, 3.8787°·|sin E1|, less the sum of the other
    // α0 amplitudes (0.2283°); the instants above reach |sin E1| > 0.99, so more than 3.6°.
    const floor = 3.8787 * largest.sinE1 - 0.2283;
    assert.ok(largest.sinE1 > 0.99 && floor > 3.6, `largest |sin E1| ${largest.sinE1}`);
    assert.ok(largest.offset >= floor, `α0 − mean α0 at ${largest.iso}: ${largest.offset}° < ${floor}°`);
});

// The speed of light in AU per day, from c = 299792.458 km/s and the IAU astronomical unit.
const LIGHT_AU_PER_DAY = 299792.458 * 86400 / 149597870.7;

test("with the light-time, Jupiter's sub-Earth point lies east by its rotation over the light-time", () => {
    // System III turns 870.536° per day (IAU WGCCRE 2015), prograde: its east longitude under
    // a fixed direction decreases with time. Taking Jupiter at t − τ, before it turned by
    // 870.536° · τ, puts the sub-Earth point that far east; Jupiter's orbital motion over τ
    // changes it by far less (about 0.003°).
    const ms = Date.UTC(2026, 6, 1, 12, 0, 0);
    const geometric = astronomy.bodyState("jupiter", ms);
    const delayed = astronomy.bodyState("jupiter", ms, { lightTime: true });
    const tau = delayed.earthDistance / LIGHT_AU_PER_DAY;
    const expected = 870.536 * tau;
    const turn = wrap180(delayed.earth.lon - geometric.earth.lon);
    assert.ok(Math.abs(turn - expected) <= 0.05, `turned ${turn}°, expected ${expected}° (τ = ${tau * 1440} min)`);
    // The Earth stays at t: the distance changes only by Jupiter's motion over τ.
    assert.ok(Math.abs(delayed.earthDistance - geometric.earthDistance) <= 1e-3,
        `distance ${delayed.earthDistance} vs ${geometric.earthDistance} AU`);
});

test("the light-time is the distance over the speed of light, converged to a millisecond", () => {
    const ms = Date.UTC(2031, 2, 4, 5, 6, 7);
    for (const name of astronomy.BODY_IDS) {
        const delayed = astronomy.bodyState(name, ms, { lightTime: true });
        const tauMs = delayed.earthDistance / LIGHT_AU_PER_DAY * 86400000;
        // Recompute the body's state at t − τ with the Earth at t: the sub-solar point
        // depends only on the body at t − τ, so it must match bodyState at t − τ.
        const atEmission = astronomy.bodyState(name, ms - tauMs);
        assert.ok(Math.abs(wrap180(delayed.sun.lon - atEmission.sun.lon)) <= 1e-4, `${name}: ${delayed.sun.lon} vs ${atEmission.sun.lon}`);
        assert.ok(Math.abs(delayed.sun.lat - atEmission.sun.lat) <= 1e-4, `${name}: ${delayed.sun.lat} vs ${atEmission.sun.lat}`);
        assert.ok(Math.abs(delayed.sunDistance - atEmission.sunDistance) <= 1e-9, `${name} sun distance`);
    }
});
