// SPDX-License-Identifier: MIT
// Agreement of package/contents/ui/astronomy.mjs with upstream Earth Now's
// reference/earth-now/web/planets.js at fixed instants across 1800–2050, the range
// upstream's header documents as valid.
//
// Tolerance: 1e-6° for latitude, longitude and sidereal time. 1e-6° (about 0.0036″, about
// 0.1 m on the Earth's surface) is far below one pixel in any view, and well above the
// double-precision rounding of the largest intermediate value: the GMST hour term
// reaches about 1.8e6 hours in 1800, where one rounding step is about 3.5e-9°. Any
// difference in the formulas exceeds it by orders of magnitude:
// dropping the obliquity rate term moves the result by up to about 0.03° in 1800,
// dropping the 0.020·sin 2g term by up to 0.02°.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

import * as astronomy from "../../package/contents/ui/astronomy.mjs";

// The snapshot is read-only and stays where it is: its source is imported through a
// data: URL, which Node always treats as an ECMAScript module (planets.js has no
// imports of its own).
const upstreamSource = readFileSync(new URL("../../reference/earth-now/web/planets.js", import.meta.url));
const upstream = await import("data:text/javascript;base64," + upstreamSource.toString("base64"));

const TOLERANCE_DEG = 1e-6;

const wrap180 = (a) => ((a % 360) + 540) % 360 - 180;

function instants() {
    const years = [1800, 1850, 1900, 1950, 1970, 1999, 2000, 2024, 2026, 2049, 2050];
    // [month (0-based), day]: Feb 11, Mar 20, Jun 21, Sep 23, Nov 3, Dec 21
    const dates = [[1, 11], [2, 20], [5, 21], [8, 23], [10, 3], [11, 21]];
    const times = [[0, 0, 0], [6, 30, 0], [12, 0, 0], [18, 45, 0], [23, 59, 59]];
    const result = [];
    for (const year of years)
        for (const [month, day] of dates)
            for (const [h, m, s] of times)
                result.push(Date.UTC(year, month, day, h, m, s));
    result.push(Date.UTC(2000, 0, 1, 12, 0, 0)); // J2000.0
    result.push(0); // Unix epoch
    result.push(Date.UTC(1800, 0, 1, 0, 0, 0));
    result.push(Date.UTC(2050, 11, 31, 23, 59, 59));
    return result;
}

const INSTANTS = instants();

function assertClose(actual, expected, what, ms) {
    const diff = Math.abs(wrap180(actual - expected));
    assert.ok(diff <= TOLERANCE_DEG,
        `${what} at ${new Date(ms).toISOString()}: ${actual} vs upstream ${expected} (|Δ| = ${diff}°)`);
}

test("sub-solar latitude agrees with upstream subsolarOfDate", () => {
    for (const ms of INSTANTS) {
        const ours = astronomy.subsolarOfDate(new Date(ms));
        const theirs = upstream.subsolarOfDate(new Date(ms));
        const diff = Math.abs(ours.lat - theirs.lat);
        assert.ok(diff <= TOLERANCE_DEG,
            `latitude at ${new Date(ms).toISOString()}: ${ours.lat} vs upstream ${theirs.lat} (|Δ| = ${diff}°)`);
    }
});

test("sub-solar longitude agrees with upstream subsolarOfDate", () => {
    for (const ms of INSTANTS) {
        const ours = astronomy.subsolarOfDate(new Date(ms));
        const theirs = upstream.subsolarOfDate(new Date(ms));
        assertClose(ours.lon, theirs.lon, "longitude", ms);
        assert.ok(ours.lon >= -180 && ours.lon < 180, `longitude ${ours.lon} outside [-180, 180)`);
    }
});

test("Greenwich mean sidereal time agrees with upstream gmstDegOfDate", () => {
    for (const ms of INSTANTS) {
        const ours = astronomy.gmstDegOfDate(new Date(ms));
        const theirs = upstream.gmstDegOfDate(new Date(ms));
        assertClose(ours, theirs, "GMST", ms);
        assert.ok(ours >= 0 && ours < 360, `GMST ${ours} outside [0, 360)`);
    }
});

test("a millisecond count gives the same results as the equivalent Date", () => {
    for (const ms of INSTANTS) {
        assert.deepEqual(astronomy.subsolarOfDate(ms), astronomy.subsolarOfDate(new Date(ms)));
        assert.equal(astronomy.gmstDegOfDate(ms), astronomy.gmstDegOfDate(new Date(ms)));
    }
});
