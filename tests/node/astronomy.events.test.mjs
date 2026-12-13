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
    ];
    for (const fn of timeFunctions) {
        for (const bad of [new Date(NaN), NaN, Infinity, -Infinity, "2024-01-01", undefined, null, {}]) {
            assert.throws(() => fn(bad), TypeError, `${fn.name}(${String(bad)})`);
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
