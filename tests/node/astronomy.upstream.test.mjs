// SPDX-License-Identifier: MIT
// Agreement of package/contents/ui/astronomy.mjs with upstream Earth Now's
// reference/earth-now/web/planets.js at fixed instants across 1800–2050, the range
// upstream's header documents as valid.
//
// Tolerance for the Sun and the sidereal time: 1e-6° for latitude, longitude and
// sidereal time. 1e-6° (about 0.0036″, about
// 0.1 m on the Earth's surface) is far below one pixel in any view, and well above the
// double-precision rounding of the largest intermediate value: the GMST hour term
// reaches about 1.8e6 hours in 1800, where one rounding step is about 3.5e-9°. Any
// difference in the formulas exceeds it by orders of magnitude:
// dropping the obliquity rate term moves the result by up to about 0.03° in 1800,
// dropping the 0.020·sin 2g term by up to 0.02°.
//
// The Moon and the planets (section "Other bodies") are compared with upstream's
// moonFromEarth, bodyState, heliocentricLongitude and rotationDegPerDay for every body of
// BODY_IDS at the same instants. Tolerance: 1e-9° for latitudes and longitudes, 1e-9
// relative for distances and positions. The port keeps upstream's constants, tables and
// order of arithmetic, so 1e-9° leaves room only for double-precision rounding: the
// largest intermediate value is a Moon argument, 4·D ≈ 3.6e6° in 1800, where one rounding
// step is about 5e-10°. A displacement of the Moon by 1e-9° is about 7e-6 km. A change to
// any coefficient or term exceeds it by orders of magnitude: the smallest Moon term
// (115e-6°) is about 1e5 times larger. planetGeocentricJ2000 and bodyToIcrf, which
// upstream does not have, are tied to upstream by the sub-Earth point and the distance
// they reproduce at every instant.
//
// The Moon's body frame differs from upstream's on purpose: it adds the IAU periodic terms
// of the lunar rotation model, up to about 4° in the pole's right ascension. For the Moon,
// these tests compare only what the frame does not change: the distances, and the angle
// between the sub-solar and the sub-Earth points, which is the same in any frame; bodyToIcrf
// is tied to bodyState's own sub-Earth point. The Moon's frame itself is checked against an
// independent transcription of the IAU model in astronomy.events.test.mjs and against
// JPL Horizons in astronomy.horizons.test.mjs. The planets keep upstream's frames.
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

// --- Other bodies -------------------------------------------------------------------

const NEW_TOLERANCE_DEG = 1e-9;
const NEW_TOLERANCE_REL = 1e-9;
const DEG = Math.PI / 180;

const PLANET_NAMES = Object.keys(upstream.BODIES).filter((name) => name !== "sun" && name !== "earth");

// The largest differences found, reported by the last test.
const largest = {};
function record(what, diff) {
    if (!(largest[what] >= diff))
        largest[what] = diff;
}

function assertAngle(actual, expected, what, ms) {
    const diff = Math.abs(wrap180(actual - expected));
    record(what, diff);
    assert.ok(diff <= NEW_TOLERANCE_DEG,
        `${what} at ${new Date(ms).toISOString()}: ${actual} vs upstream ${expected} (|Δ| = ${diff}°)`);
}

function assertRelative(actual, expected, what, ms) {
    const diff = Math.abs(actual - expected) / Math.abs(expected);
    record(what, diff);
    assert.ok(diff <= NEW_TOLERANCE_REL,
        `${what} at ${new Date(ms).toISOString()}: ${actual} vs upstream ${expected} (relative |Δ| = ${diff})`);
}

// The lat/lon of a vector in the latLonToVec layout (y = north, lon 0 → +x, east → −z).
function latLonOf(v) {
    const r = Math.hypot(v.x, v.y, v.z);
    return { lat: Math.asin(v.y / r) / DEG, lon: Math.atan2(-v.z, v.x) / DEG };
}

function transposeApply(m, v) {
    return {
        x: m[0] * v.x + m[3] * v.y + m[6] * v.z,
        y: m[1] * v.x + m[4] * v.y + m[7] * v.z,
        z: m[2] * v.x + m[5] * v.y + m[8] * v.z,
    };
}

test("BODY_IDS are upstream's bodies without the Sun and the Earth, in upstream's order", () => {
    assert.deepEqual([...astronomy.BODY_IDS], PLANET_NAMES);
    assert.ok(Object.isFrozen(astronomy.BODY_IDS));
    for (const name of ["sun", "earth", ...PLANET_NAMES])
        assert.ok(astronomy.BODY_RADII_KM[name] > 0, `radius of ${name}`);
});

test("moonFromEarth and moonPositionEarthFixed agree with upstream moonFromEarth", () => {
    for (const ms of INSTANTS) {
        const ours = astronomy.moonFromEarth(ms);
        const theirs = upstream.moonFromEarth(new Date(ms));
        const latDiff = Math.abs(ours.lat - theirs.lat);
        record("moonFromEarth lat", latDiff);
        assert.ok(latDiff <= NEW_TOLERANCE_DEG, `Moon latitude at ${new Date(ms).toISOString()}: |Δ| = ${latDiff}°`);
        assertAngle(ours.lon, theirs.lon, "moonFromEarth lon", ms);
        assertRelative(ours.distance, theirs.distance, "moonFromEarth distance", ms);
        assert.ok(ours.lon >= -180 && ours.lon < 180, `longitude ${ours.lon} outside [-180, 180)`);

        const position = astronomy.moonPositionEarthFixed(ms);
        const unit = astronomy.latLonToVec(theirs.lat, theirs.lon);
        const diff = Math.hypot(position.x - unit.x * theirs.distance, position.y - unit.y * theirs.distance,
            position.z - unit.z * theirs.distance) / theirs.distance;
        record("moonPositionEarthFixed", diff);
        assert.ok(diff <= NEW_TOLERANCE_REL, `Moon position at ${new Date(ms).toISOString()}: relative |Δ| = ${diff}`);
    }
});

// The angle in degrees between two points given as { lat, lon } (degrees).
function angleBetween(a, b) {
    const u = astronomy.latLonToVec(a.lat, a.lon), v = astronomy.latLonToVec(b.lat, b.lon);
    const cross = Math.hypot(u.y * v.z - u.z * v.y, u.z * v.x - u.x * v.z, u.x * v.y - u.y * v.x);
    return Math.atan2(cross, u.x * v.x + u.y * v.y + u.z * v.z) / DEG;
}

test("bodyState without the light-time agrees with upstream bodyState for every body", () => {
    for (const name of astronomy.BODY_IDS) {
        for (const ms of INSTANTS) {
            const theirs = upstream.bodyState(name, new Date(ms));
            for (const ours of [astronomy.bodyState(name, ms), astronomy.bodyState(name, ms, {}),
                astronomy.bodyState(name, ms, { lightTime: false })]) {
                if (name === "moon") {
                    // The Moon's frame adds the IAU periodic terms; its positions are upstream's.
                    assertAngle(angleBetween(ours.sun, ours.earth), angleBetween(theirs.sun, theirs.earth),
                        "Moon bodyState angle sun–earth", ms);
                } else {
                    for (const point of ["sun", "earth"]) {
                        assertAngle(ours[point].lat, theirs[point].lat, `bodyState ${point}.lat`, ms);
                        assertAngle(ours[point].lon, theirs[point].lon, `bodyState ${point}.lon`, ms);
                    }
                }
                assertRelative(ours.sunDistance, theirs.sunDistance, "bodyState sunDistance", ms);
                assertRelative(ours.earthDistance, theirs.earthDistance, "bodyState earthDistance", ms);
            }
        }
    }
});

test("heliocentricLongitude and bodyRotationDegPerDay agree with upstream", () => {
    for (const name of ["earth", ...astronomy.BODY_IDS]) {
        for (const ms of INSTANTS) {
            const ours = astronomy.heliocentricLongitude(name, ms);
            assertAngle(ours, upstream.heliocentricLongitude(name, new Date(ms)), "heliocentricLongitude", ms);
            assert.ok(ours >= 0 && ours < 360, `${name}: ${ours} outside [0, 360)`);
        }
    }
    for (const name of ["earth", "sun", ...astronomy.BODY_IDS])
        assert.equal(astronomy.bodyRotationDegPerDay(name), upstream.rotationDegPerDay(name), name);
});

test("planetGeocentricJ2000 and bodyToIcrf give upstream's sub-Earth point (the Moon: bodyState's) and distance", () => {
    for (const name of astronomy.BODY_IDS) {
        for (const ms of INSTANTS) {
            const theirs = upstream.bodyState(name, new Date(ms));
            const p = astronomy.planetGeocentricJ2000(name, ms);
            assertRelative(Math.hypot(p.x, p.y, p.z), theirs.earthDistance, "|planetGeocentricJ2000|", ms);
            const m = astronomy.bodyToIcrf(name, ms);
            const subEarth = latLonOf(transposeApply(m, { x: -p.x, y: -p.y, z: -p.z }));
            // The Moon's frame adds the IAU periodic terms: its sub-Earth point is bodyState's.
            const expected = name === "moon" ? astronomy.bodyState("moon", ms).earth : theirs.earth;
            const what = name === "moon" ? "Moon bodyToIcrfᵀ · −planetGeocentricJ2000 vs bodyState" : "bodyToIcrfᵀ · −planetGeocentricJ2000";
            assertAngle(subEarth.lat, expected.lat, `${what} lat`, ms);
            assertAngle(subEarth.lon, expected.lon, `${what} lon`, ms);
        }
    }
});

test("bodyToIcrf is a frozen rotation: orthonormal with determinant +1", () => {
    for (const name of astronomy.BODY_IDS) {
        for (const ms of INSTANTS) {
            const m = astronomy.bodyToIcrf(name, ms);
            assert.ok(Object.isFrozen(m) && m.length === 9);
            for (let i = 0; i < 3; i++) {
                for (let j = 0; j < 3; j++) {
                    const dot = m[i * 3] * m[j * 3] + m[i * 3 + 1] * m[j * 3 + 1] + m[i * 3 + 2] * m[j * 3 + 2];
                    assert.ok(Math.abs(dot - (i === j ? 1 : 0)) <= 1e-12, `${name}: rows ${i}·${j} = ${dot}`);
                }
            }
            const det = m[0] * (m[4] * m[8] - m[5] * m[7]) - m[1] * (m[3] * m[8] - m[5] * m[6]) + m[2] * (m[3] * m[7] - m[4] * m[6]);
            assert.ok(Math.abs(det - 1) <= 1e-12, `${name}: determinant ${det}`);
        }
    }
});

test("report: the largest differences from upstream", () => {
    console.log("largest differences from upstream (degrees, or relative for distances): "
        + Object.entries(largest).map(([what, diff]) => `${what} ${diff.toExponential(2)}`).join("; "));
});
