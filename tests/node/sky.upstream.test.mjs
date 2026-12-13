// SPDX-License-Identifier: MIT
// Agreement of the sidereal orientation of package/contents/ui/sky.mjs with upstream Earth
// Now's sky transform: sidereal time from reference/earth-now/web/planets.js and the star
// group of reference/earth-now/web/index.html (stars at latLonToVec(Dec, RA), the group
// turned by three.js rotation.y = −gmstDegOfDate(date) · DEG), at fixed instants across
// 1800–2050.
//
// Tolerances: 1e-9° for sidereal time and for the latitude and longitude of the
// independent hour-angle check, 1e-9 per component of a unit direction (1e-9 rad is
// about 0.0002″). Both formulas use the same double-precision operations, so they agree
// to rounding (the GMST hour term reaches about 1.8e6 hours in 1800, one rounding step
// about 3.5e-9° of the hour term before the modulo, which both sides share); a wrong sign
// of the rotation or a swapped axis is off by degrees.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

import * as astronomy from "../../package/contents/ui/astronomy.mjs";
import * as sky from "../../package/contents/ui/sky.mjs";

// The snapshot is read-only and stays where it is: its source is imported through a
// data: URL, which Node always treats as an ECMAScript module.
const upstreamSource = readFileSync(new URL("../../reference/earth-now/web/planets.js", import.meta.url));
const upstream = await import("data:text/javascript;base64," + upstreamSource.toString("base64"));

const DEG = Math.PI / 180;
const wrap180 = (a) => ((a % 360) + 540) % 360 - 180;

const INSTANTS = [
    Date.UTC(2000, 0, 1, 12, 0, 0), // J2000.0
    Date.UTC(2024, 5, 20, 12, 0, 0),
    Date.UTC(2024, 11, 21, 0, 0, 0),
    Date.UTC(2026, 2, 20, 14, 5, 30),
    Date.UTC(2049, 6, 1, 3, 33, 0),
    Date.UTC(1800, 0, 1, 0, 0, 0),
    Date.UTC(2050, 11, 31, 23, 59, 59),
];

const POSITIONS = [];
for (let ra = 0; ra <= 330; ra += 30)
    for (let dec = -90; dec <= 90; dec += 15)
        POSITIONS.push({ ra, dec });
// Sirius, J2000.0.
const SIRIUS = { ra: 101.287155, dec: -16.716117 };
POSITIONS.push(SIRIUS);

// Upstream's latLonToVec (index.html 95–98).
function upstreamLatLonToVec(lat, lon) {
    const la = lat * DEG, lo = lon * DEG;
    return [Math.cos(la) * Math.cos(lo), Math.sin(la), -Math.cos(la) * Math.sin(lo)];
}

// A star of the sky group: latLonToVec(Dec, RA) · 400 (index.html 1660), turned with the
// group by three.js Object3D.rotation.y = θ, θ = −gmstDegOfDate(date) · DEG (index.html
// 1816): Ry(θ) = [[cos θ, 0, sin θ], [0, 1, 0], [−sin θ, 0, cos θ]]. Normalised, as a
// direction from the Earth's centre.
function upstreamStarDirection(ra, dec, ms) {
    const p = upstreamLatLonToVec(dec, ra).map((c) => c * 400);
    const theta = -upstream.gmstDegOfDate(new Date(ms)) * DEG, c = Math.cos(theta), s = Math.sin(theta);
    const r = [c * p[0] + s * p[2], p[1], -s * p[0] + c * p[2]];
    const length = Math.hypot(r[0], r[1], r[2]);
    return r.map((x) => x / length);
}

test("sidereal time equals upstream planets.js gmstDegOfDate at the fixed instants", () => {
    for (const ms of INSTANTS) {
        const ours = astronomy.gmstDegOfDate(ms), theirs = upstream.gmstDegOfDate(new Date(ms));
        const diff = Math.abs(wrap180(ours - theirs));
        assert.ok(diff <= 1e-9, `${new Date(ms).toISOString()}: ${ours} vs upstream ${theirs} (|Δ| = ${diff}°)`);
    }
});

test("siderealDirection equals upstream's turned star group for every instant and position", () => {
    for (const ms of INSTANTS) {
        for (const { ra, dec } of POSITIONS) {
            const ours = sky.siderealDirection(ra, dec, ms), theirs = upstreamStarDirection(ra, dec, ms);
            const diff = Math.max(Math.abs(ours.x - theirs[0]), Math.abs(ours.y - theirs[1]), Math.abs(ours.z - theirs[2]));
            assert.ok(diff <= 1e-9, `RA ${ra}, Dec ${dec} at ${new Date(ms).toISOString()}: |Δ| = ${diff}`);
        }
    }
});

test("Sirius stands over longitude RA − GMST (−Greenwich hour angle) and latitude Dec", () => {
    const ms = Date.UTC(2024, 11, 21, 0, 0, 0);
    // Independent hour-angle form: GHA = GMST − RA, the star stands over longitude −GHA.
    const gha = upstream.gmstDegOfDate(new Date(ms)) - SIRIUS.ra;
    const v = sky.siderealDirection(SIRIUS.ra, SIRIUS.dec, ms);
    const lon = Math.atan2(-v.z, v.x) / DEG, lat = Math.asin(v.y) / DEG;
    assert.ok(Math.abs(wrap180(lon + gha)) <= 1e-9, `longitude ${lon}, expected ${wrap180(-gha)}`);
    assert.ok(Math.abs(lat - SIRIUS.dec) <= 1e-9, `latitude ${lat}, expected ${SIRIUS.dec}`);
});
