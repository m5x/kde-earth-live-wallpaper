// SPDX-License-Identifier: MIT
// Accuracy of the Moon and the planets of package/contents/ui/astronomy.mjs against JPL
// Horizons (tests/node/fixtures/horizons/, written by tools/horizons-reference.mjs): 26
// instants over 2000–2050 for every body, and 21 more for the Moon at three solar
// eclipses. Times come from the fixture rows (UT).
//
// Quantities:
// - the Moon's position: skyMatrix(t)ᵀ · moonPositionEarthFixed(t), in km, against the
//   astrometric ICRF position (RA, Dec, delta); error in km and in arcseconds from the
//   Earth's centre;
// - each planet's direction: planetGeocentricJ2000 against the astrometric ICRF direction,
//   in arcminutes;
// - each body's sub-Earth longitude with the light-time, bodyState(name, t,
//   { lightTime: true }).earth.lon, against the observer sub-longitude (ObsSub-LON,
//   converted to east-positive where the body's frame is west-positive), in degrees;
// - the Moon's sub-Earth latitude with the light-time against the observer sub-latitude
//   (ObsSub-LAT; the Moon is a sphere, so planetocentric and planetodetic agree), in degrees;
// - the Earth–Sun distance, earthSunDistanceAu, against the Sun table's delta, in AU;
// - the radii of BODY_RADII_KM against the "Target radii" of the fixture headers.
//
// Bounds: each is the measured maximum rounded up at the precision of its table (0.1 km
// for the Moon, 0.01′ for directions, 0.01° for longitudes and latitudes, 0.00001 AU for the Earth–Sun
// distance, which must stay below 0.005 AU so that the info line's two decimals are right). Fixtures and code are
// deterministic, so a bound fails only when the model or the fixtures change; after a
// fixture refresh the bounds are reset from this test's report (docs/development.md
// "Astronomy module").
import { test } from "node:test";
import assert from "node:assert/strict";

import * as astronomy from "../../package/contents/ui/astronomy.mjs";
import { skyMatrix } from "../../package/contents/ui/sky.mjs";
import { readHorizons } from "./horizons-fixtures.mjs";

const DEG = Math.PI / 180;
const PLANETS = astronomy.BODY_IDS.filter((name) => name !== "moon");

const MOON_BOUND_KM = 123.3;
const DIRECTION_BOUND_ARCMIN = {
    mercury: 0.65, venus: 0.54, mars: 2.17, jupiter: 7.24, saturn: 10.22, uranus: 1.74, neptune: 0.93,
};
const EARTH_SUN_BOUND_AU = 0.00008;
const SUB_EARTH_BOUND_DEG = {
    moon: 0.01, mercury: 0.03, venus: 0.02, mars: 1.35, jupiter: 0.83, saturn: 0.75, uranus: 0.43, neptune: 0.47,
};
const MOON_SUB_EARTH_LAT_BOUND_DEG = 0.01;

const wrap180 = astronomy.wrap180;

function scale(v, k) {
    return { x: v.x * k, y: v.y * k, z: v.z * k };
}

function transposeApply(m, v) {
    return {
        x: m[0] * v.x + m[3] * v.y + m[6] * v.z,
        y: m[1] * v.x + m[4] * v.y + m[7] * v.z,
        z: m[2] * v.x + m[5] * v.y + m[8] * v.z,
    };
}

/** The angle between two vectors in radians, atan2(|a × b|, a · b). */
function angle(a, b) {
    const cx = a.y * b.z - a.z * b.y, cy = a.z * b.x - a.x * b.z, cz = a.x * b.y - a.y * b.x;
    return Math.atan2(Math.hypot(cx, cy, cz), a.x * b.x + a.y * b.y + a.z * b.z);
}

function stats(values) {
    const abs = values.map(Math.abs);
    return {
        max: Math.max(...abs),
        rms: Math.sqrt(abs.reduce((s, x) => s + x * x, 0) / abs.length),
    };
}

/** The astrometric ICRF direction of a row in the sky-vector layout, times k. */
function truthVector(row, k) {
    return scale(astronomy.latLonToVec(row["DEC____(ICRF)"], row["R.A.___(ICRF)"]), k);
}

test("the Moon's position agrees with Horizons", () => {
    const { rows } = readHorizons("moon");
    assert.equal(rows.length, 47);
    const km = [], arcsec = [];
    for (const row of rows) {
        const earthFixed = scale(astronomy.moonPositionEarthFixed(row.ms), astronomy.BODY_RADII_KM.earth);
        const ours = transposeApply(skyMatrix(row.ms), earthFixed);
        const truth = truthVector(row, row.delta * astronomy.AU_KM);
        km.push(Math.hypot(ours.x - truth.x, ours.y - truth.y, ours.z - truth.z));
        arcsec.push(angle(ours, truth) / DEG * 3600);
    }
    const k = stats(km), a = stats(arcsec);
    console.log(`Moon vs Horizons (${rows.length} instants): max ${k.max.toFixed(2)} km, rms ${k.rms.toFixed(2)} km, max ${a.max.toFixed(2)}″ (rms ${a.rms.toFixed(2)}″)`);
    assert.ok(k.max <= MOON_BOUND_KM, `Moon: ${k.max} km > ${MOON_BOUND_KM} km`);
});

test("the planets' directions agree with Horizons", () => {
    const report = [];
    for (const name of PLANETS) {
        const { rows } = readHorizons(name);
        assert.equal(rows.length, 26, name);
        const arcmin = [];
        for (const row of rows)
            arcmin.push(angle(astronomy.planetGeocentricJ2000(name, row.ms), truthVector(row, 1)) / DEG * 60);
        const s = stats(arcmin);
        report.push(`${name} ${s.max.toFixed(3)}′ (rms ${s.rms.toFixed(3)}′)`);
        assert.ok(s.max <= DIRECTION_BOUND_ARCMIN[name], `${name}: ${s.max}′ > ${DIRECTION_BOUND_ARCMIN[name]}′`);
    }
    console.log("planet directions vs Horizons, max: " + report.join("; "));
});

test("the sub-Earth longitudes with the light-time agree with Horizons", () => {
    const report = [];
    for (const name of astronomy.BODY_IDS) {
        const { rows, westLongitude } = readHorizons(name);
        const east = (lon) => (westLongitude ? -lon : lon);
        const withLight = [], geometric = [];
        for (const row of rows) {
            const truth = east(row["ObsSub-LON"]);
            withLight.push(wrap180(astronomy.bodyState(name, row.ms, { lightTime: true }).earth.lon - truth));
            geometric.push(wrap180(astronomy.bodyState(name, row.ms).earth.lon - truth));
        }
        const s = stats(withLight), g = stats(geometric);
        report.push(`${name} ${s.max.toFixed(3)}° (rms ${s.rms.toFixed(3)}°; geometric ${g.max.toFixed(2)}°)`);
        assert.ok(s.max <= SUB_EARTH_BOUND_DEG[name], `${name}: ${s.max}° > ${SUB_EARTH_BOUND_DEG[name]}°`);
    }
    console.log("sub-Earth longitudes with the light-time vs Horizons, max: " + report.join("; "));
});

test("the Moon's sub-Earth latitude with the light-time agrees with Horizons", () => {
    const { rows } = readHorizons("moon");
    const diffs = rows.map((row) => astronomy.bodyState("moon", row.ms, { lightTime: true }).earth.lat - row["ObsSub-LAT"]);
    const s = stats(diffs);
    console.log(`the Moon's sub-Earth latitude with the light-time vs Horizons (${rows.length} instants): max ${s.max.toFixed(3)}° (rms ${s.rms.toFixed(3)}°)`);
    assert.ok(s.max <= MOON_SUB_EARTH_LAT_BOUND_DEG, `Moon: ${s.max}° > ${MOON_SUB_EARTH_LAT_BOUND_DEG}°`);
});

test("the Earth–Sun distance agrees with Horizons", () => {
    const { rows } = readHorizons("sun");
    assert.equal(rows.length, 47);
    const au = rows.map((row) => astronomy.earthSunDistanceAu(row.ms) - row.delta);
    const s = stats(au);
    console.log(`Earth–Sun distance vs Horizons (${rows.length} instants): max ${s.max.toFixed(6)} AU, rms ${s.rms.toFixed(6)} AU`);
    assert.ok(s.max <= EARTH_SUN_BOUND_AU, `Earth–Sun distance: ${s.max} AU > ${EARTH_SUN_BOUND_AU} AU`);
    assert.ok(EARTH_SUN_BOUND_AU < 0.005);
    assert.throws(() => astronomy.earthSunDistanceAu(NaN), TypeError);
    assert.throws(() => astronomy.earthSunDistanceAu(new Date(NaN)), TypeError);
    assert.throws(() => astronomy.earthSunDistanceAu("2026-01-03"), TypeError);
});

test("BODY_RADII_KM are the equatorial radii of the Horizons headers", () => {
    for (const name of ["sun", ...astronomy.BODY_IDS]) {
        const { radiiKm } = readHorizons(name);
        assert.ok(radiiKm !== null, `${name}: no Target radii line`);
        assert.equal(astronomy.BODY_RADII_KM[name], radiiKm[0], name);
    }
});
