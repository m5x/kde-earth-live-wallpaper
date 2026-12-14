// SPDX-License-Identifier: MIT
// The Moon and the planets of the night sky (package/contents/ui/skybodies.mjs): directions,
// magnitudes, apparent sizes, phase and the Moon's orientation against JPL Horizons
// (tests/node/fixtures/horizons/, written with their queries by tools/horizons-reference.mjs:
// the observer tables from the Earth's centre, and "moon-prague", the Moon from Prague Castle,
// for the parallax); the parallax from the camera of every built-in view at fixed instants; the
// Earth's occlusion; the star image of the planets against shaders/stars.vert's formulas; the
// Moon's image speed; input checks; no clock read.
//
// Bounds: each Horizons bound is the measured maximum rounded up at the precision of its
// quantity (0.1″ for the Moon's directions, 0.01′ for the planets' directions, 0.01 mag, 0.01 %
// for sizes and the illuminated fraction, 0.01° for angles). Fixtures and code are
// deterministic, so a bound fails only when the code or the fixtures change; after a fixture
// refresh the bounds are reset from this test's report lines (docs/development.md "Sky bodies
// module").
import { test } from "node:test";
import assert from "node:assert/strict";

import * as S from "../../package/contents/ui/skybodies.mjs";
import * as astronomy from "../../package/contents/ui/astronomy.mjs";
import { skyMatrix } from "../../package/contents/ui/sky.mjs";
import { VIEWS, cameraBasis, projectToScreen } from "../../package/contents/ui/camera.mjs";
import { readHorizons } from "./horizons-fixtures.mjs";
import { earthMoonParams } from "../../package/contents/ui/earthmoon.mjs";
import { DANJON_ENLARGEMENT, lunarShadowGeometry } from "../../package/contents/ui/shadow.mjs";

const DEG = Math.PI / 180;
const PLANETS = S.PLANET_IDS;
const wrap180 = astronomy.wrap180;

// --- Bounds (measured maxima rounded up) ----------------------------------------------

const MOON_DIRECTION_BOUND_ARCSEC = 62.0;
const PLANET_DIRECTION_BOUND_ARCMIN = {
    mercury: 0.65, venus: 0.54, mars: 2.17, jupiter: 7.24, saturn: 10.22, uranus: 1.74, neptune: 0.93,
};
const MAGNITUDE_BOUND = {
    moon: 0.01, mercury: 0.17, venus: 0.07, mars: 0.10, jupiter: 0.03, saturn: 0.18, uranus: 0.08, neptune: 0.14,
};
const SIZE_BOUND_PERCENT = {
    moon: 0.02, mercury: 0.02, venus: 0.02, mars: 0.06, jupiter: 0.08, saturn: 0.18, uranus: 0.04, neptune: 0.03,
};
const PHASE_BOUND_DEG = {
    moon: 0.03, mercury: 0.04, venus: 0.02, mars: 0.04, jupiter: 0.03, saturn: 0.03, uranus: 0.01, neptune: 0.01,
};
const ILLUMINATED_BOUND_PERCENT = {
    moon: 0.02, mercury: 0.04, venus: 0.02, mars: 0.01, jupiter: 0.01, saturn: 0.01, uranus: 0.01, neptune: 0.01,
};
// The latitude errors come from astronomy.mjs's Moon pole (IAU mean elements without the periodic
// terms), which tilts the libration in latitude by up to about 1.5°.
const MOON_SUB_EARTH_BOUND_DEG = { lat: 1.56, lon: 0.10 };
const MOON_SUB_SOLAR_BOUND_DEG = { lat: 1.56, lon: 0.19 };
const PRAGUE_DIRECTION_BOUND_ARCSEC = 59.4;
const PRAGUE_POLE_ANGLE_BOUND_DEG = 1.55;

// --- Helpers ------------------------------------------------------------------------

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

function apply(m, v) {
    return {
        x: m[0] * v.x + m[1] * v.y + m[2] * v.z,
        y: m[3] * v.x + m[4] * v.y + m[5] * v.z,
        z: m[6] * v.x + m[7] * v.y + m[8] * v.z,
    };
}

function dot(a, b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

/** The angle between two vectors in radians, atan2(|a × b|, a · b). */
function angle(a, b) {
    const cx = a.y * b.z - a.z * b.y, cy = a.z * b.x - a.x * b.z, cz = a.x * b.y - a.y * b.x;
    return Math.atan2(Math.hypot(cx, cy, cz), dot(a, b));
}

/** { lat, lon } in degrees of a vector in the latLonToVec layout. */
function latLonOf(v) {
    const r = Math.hypot(v.x, v.y, v.z);
    return { lat: Math.asin(v.y / r) / DEG, lon: Math.atan2(-v.z, v.x) / DEG };
}

function maxAbs(values) {
    return Math.max(...values.map(Math.abs));
}

/** The astrometric ICRF direction of a row in the sky-vector layout. */
function truthDirection(row) {
    return astronomy.latLonToVec(row["DEC____(ICRF)"], row["R.A.___(ICRF)"]);
}

/** A WGS 84 geodetic point (degrees, km) in the Earth-fixed frame, Earth radii of 6378.137 km. */
function geodetic(lat, lon, heightKm) {
    const a = 6378.137, f = 1 / 298.257223563, e2 = f * (2 - f);
    const phi = lat * DEG, lambda = lon * DEG;
    const N = a / Math.sqrt(1 - e2 * Math.sin(phi) ** 2);
    const X = (N + heightKm) * Math.cos(phi) * Math.cos(lambda);
    const Y = (N + heightKm) * Math.cos(phi) * Math.sin(lambda);
    const Z = (N * (1 - e2) + heightKm) * Math.sin(phi);
    // Standard (x = lon 0, y = lon 90° E, z = north) → latLonToVec layout (x, z, −y).
    return { x: X / a, y: Z / a, z: -Y / a };
}

function sunDirectionAt(t) {
    const s = astronomy.subsolarOfDate(t);
    return astronomy.latLonToVec(s.lat, s.lon);
}

// The fixed instants: the design's four scenes and the pacing tests' day instant over Prague.
const PRAGUE = { lat: 50.09, lon: 14.40 };
const SCENES = [
    { name: "limb", place: { lat: 0, lon: 0 }, t: Date.parse("2026-01-23T02:45:00Z") },
    { name: "day", place: { lat: 0, lon: 0 }, t: Date.parse("2026-01-06T14:20:00Z") },
    { name: "sydney", place: { lat: -33.87, lon: 151.21 }, t: Date.parse("2026-05-19T17:00:00Z") },
    { name: "prague-night", place: PRAGUE, t: Date.parse("2026-09-06T20:30:00Z") },
    { name: "prague-day", place: PRAGUE, t: Date.parse("2024-06-20T11:00:00Z") },
];
const SIZES = [{ w: 3840, h: 2160 }, { w: 2160, h: 3840 }];

// --- Horizons -----------------------------------------------------------------------

test("geocentric directions agree with Horizons", () => {
    const report = [];
    for (const name of S.SKY_BODY_IDS) {
        const { rows } = readHorizons(name);
        const errors = rows.map((row) => angle(transposeApply(skyMatrix(row.ms), S.bodyEarthFixed(name, row.ms)), truthDirection(row)) / DEG);
        if (name === "moon") {
            const arcsec = maxAbs(errors) * 3600;
            report.push(`moon ${arcsec.toFixed(3)}″`);
            assert.ok(arcsec <= MOON_DIRECTION_BOUND_ARCSEC, `moon: ${arcsec}″ > ${MOON_DIRECTION_BOUND_ARCSEC}″`);
        } else {
            const arcmin = maxAbs(errors) * 60;
            report.push(`${name} ${arcmin.toFixed(4)}′`);
            assert.ok(arcmin <= PLANET_DIRECTION_BOUND_ARCMIN[name], `${name}: ${arcmin}′ > ${PLANET_DIRECTION_BOUND_ARCMIN[name]}′`);
        }
    }
    console.log("skybodies: geocentric directions vs Horizons, max: " + report.join("; "));
});

// The 26 general instants of tools/horizons-reference.mjs: from 2000-01-01 00:00 UTC in steps of
// 737.3 days and 5.3 hours (the tables list every instant in time order).
const GENERAL_MS = Array.from({ length: 26 }, (_, k) => Date.UTC(2000, 0, 1) + k * (737.3 * 86400000 + 5.3 * 3600000));

/** The rows of a body's table at the 26 general instants. */
function generalRows(name) {
    const rows = readHorizons(name).rows.filter((row) => GENERAL_MS.some((ms) => Math.abs(row.ms - ms) < 1000));
    assert.equal(rows.length, 26, name);
    return rows;
}

test("magnitudes agree with Horizons APmag", () => {
    const report = [];
    for (const name of S.SKY_BODY_IDS) {
        // The Moon's rows near new Moon (S-T-O ≥ 150°) are not compared: the phase law ends there.
        const rows = generalRows(name).filter((row) => name !== "moon" || row["S-T-O"] < 150);
        assert.ok(rows.length >= 20, name + ": " + rows.length + " rows");
        const err = maxAbs(rows.map((row) => S.magnitude(name, row.ms) - row.APmag));
        report.push(`${name} ${err.toFixed(4)} mag (${rows.length} rows)`);
        assert.ok(err <= MAGNITUDE_BOUND[name], `${name}: ${err} mag > ${MAGNITUDE_BOUND[name]} mag`);
    }
    console.log("skybodies: magnitudes vs Horizons APmag, max: " + report.join("; "));
});

test("apparent sizes, phase angles and illuminated fractions agree with Horizons", () => {
    const sizes = [], phases = [], lit = [];
    for (const name of S.SKY_BODY_IDS) {
        const rows = generalRows(name);
        const size = maxAbs(rows.map((row) => {
            const p = S.bodyEarthFixed(name, row.ms);
            const diameterArcsec = 2 * S.apparentRadiusDeg(name, Math.hypot(p.x, p.y, p.z)) * 3600;
            return (diameterArcsec / row["Ang-diam"] - 1) * 100;
        }));
        const phase = maxAbs(rows.map((row) => S.phaseAngleDeg(name, row.ms) - row["S-T-O"]));
        const fraction = maxAbs(rows.map((row) => S.illuminatedFraction(S.phaseAngleDeg(name, row.ms)) * 100 - row["Illu%"]));
        sizes.push(`${name} ${size.toFixed(4)} %`);
        phases.push(`${name} ${phase.toFixed(4)}°`);
        lit.push(`${name} ${fraction.toFixed(4)} %`);
        assert.ok(size <= SIZE_BOUND_PERCENT[name], `${name} size: ${size} % > ${SIZE_BOUND_PERCENT[name]} %`);
        assert.ok(phase <= PHASE_BOUND_DEG[name], `${name} phase: ${phase}° > ${PHASE_BOUND_DEG[name]}°`);
        assert.ok(fraction <= ILLUMINATED_BOUND_PERCENT[name], `${name} illuminated: ${fraction} % > ${ILLUMINATED_BOUND_PERCENT[name]} %`);
    }
    console.log("skybodies: apparent diameter vs Ang-diam, max: " + sizes.join("; "));
    console.log("skybodies: phase angle vs S-T-O, max: " + phases.join("; "));
    console.log("skybodies: illuminated fraction vs Illu%, max: " + lit.join("; "));
});

test("the Moon disc's frame shows the Horizons sub-Earth and sub-solar points", () => {
    assert.equal(readHorizons("moon").westLongitude, false);
    const earthLat = [], earthLon = [], sunLat = [], sunLon = [];
    for (const row of generalRows("moon")) {
        const R = S.moonToEarthFixed(row.ms);
        const M = S.bodyEarthFixed("moon", row.ms);
        const centre = latLonOf(transposeApply(R, scale(M, -1)));
        earthLat.push(centre.lat - row["ObsSub-LAT"]);
        earthLon.push(wrap180(centre.lon - row["ObsSub-LON"]));
        // The shader's sunDir: the renderer's Sun direction in the Moon's frame (skyMoon uniforms).
        const camera = Object.assign({ lat: 0, lon: 0 }, VIEWS.farOut);
        const moon = S.skyMoon({ camera: camera, width: 3840, height: 2160, timeMs: row.ms, sunDirection: sunDirectionAt(row.ms) });
        const sunDir = transposeApply(R, sunDirectionAt(row.ms));
        if (moon.uniforms)
            assert.ok(angle(moon.uniforms.sunDir, sunDir) < 1e-12);
        const sun = latLonOf(sunDir);
        sunLat.push(sun.lat - row["SunSub-LAT"]);
        sunLon.push(wrap180(sun.lon - row["SunSub-LON"]));
    }
    const r = [maxAbs(earthLat), maxAbs(earthLon), maxAbs(sunLat), maxAbs(sunLon)];
    console.log(`skybodies: the Moon's sub-Earth point vs ObsSub, max ${r[0].toFixed(4)}° in latitude, ${r[1].toFixed(4)}° in longitude; `
        + `sub-solar point vs SunSub, max ${r[2].toFixed(4)}° in latitude, ${r[3].toFixed(4)}° in longitude`);
    assert.ok(r[0] <= MOON_SUB_EARTH_BOUND_DEG.lat, `sub-Earth latitude: ${r[0]}°`);
    assert.ok(r[1] <= MOON_SUB_EARTH_BOUND_DEG.lon, `sub-Earth longitude: ${r[1]}°`);
    assert.ok(r[2] <= MOON_SUB_SOLAR_BOUND_DEG.lat, `sub-solar latitude: ${r[2]}°`);
    assert.ok(r[3] <= MOON_SUB_SOLAR_BOUND_DEG.lon, `sub-solar longitude: ${r[3]}°`);
});

test("the Moon from Prague agrees with Horizons: topocentric direction and pole position angle", () => {
    const { rows } = readHorizons("moon-prague");
    assert.equal(rows.length, 26);
    const observer = geodetic(PRAGUE.lat, PRAGUE.lon, 0.25);
    const direction = [], pole = [], parallax = [];
    for (const row of rows) {
        const seen = S.bodyFromObserver("moon", row.ms, observer);
        direction.push(angle(transposeApply(skyMatrix(row.ms), seen.direction), truthDirection(row)) / DEG * 3600);
        parallax.push(seen.parallaxDeg);
        // The position angle of the Moon's north pole from the celestial north of date (the
        // Earth-fixed y axis), counted towards the east, at the Moon's place.
        const d = seen.direction;
        const lon = Math.atan2(-d.z, d.x), lat = Math.asin(d.y);
        const east = { x: -Math.sin(lon), y: 0, z: -Math.cos(lon) };
        const north = { x: -Math.sin(lat) * Math.cos(lon), y: Math.cos(lat), z: Math.sin(lat) * Math.sin(lon) };
        const np = apply(S.moonToEarthFixed(row.ms), { x: 0, y: 1, z: 0 });
        const pa = Math.atan2(dot(np, east), dot(np, north)) / DEG;
        pole.push(wrap180(pa - row["NP.ang"]));
    }
    const dmax = maxAbs(direction), pmax = maxAbs(pole), par = Math.max(...parallax);
    console.log(`skybodies: the Moon from Prague vs Horizons, direction max ${dmax.toFixed(3)}″, pole angle max ${pmax.toFixed(4)}°; parallax up to ${par.toFixed(3)}°`);
    assert.ok(dmax <= PRAGUE_DIRECTION_BOUND_ARCSEC, `direction: ${dmax}″ > ${PRAGUE_DIRECTION_BOUND_ARCSEC}″`);
    assert.ok(pmax <= PRAGUE_POLE_ANGLE_BOUND_DEG, `pole angle: ${pmax}° > ${PRAGUE_POLE_ANGLE_BOUND_DEG}°`);
    // The topocentric correction is real: the geocentric direction misses by the parallax.
    assert.ok(par > 0.5 && par < 1.1, "parallax " + par);
});

// --- Parallax from the camera --------------------------------------------------------

test("the Moon is placed at its direction from the camera in every view", () => {
    const report = [];
    for (const view of Object.keys(VIEWS)) {
        let largest = 0, largestPx = 0;
        for (const scene of SCENES) {
            for (const size of SIZES) {
                const camera = Object.assign({}, scene.place, VIEWS[view]);
                const moon = S.skyMoon({ camera: camera, width: size.w, height: size.h, devicePixelRatio: 1,
                    timeMs: scene.t, sunDirection: sunDirectionAt(scene.t) });
                const M = astronomy.moonPositionEarthFixed(scene.t);
                const p = projectToScreen(M, camera, size.w, size.h);
                const P = cameraBasis(camera).position;
                // Independent: the angle at the Moon between the Earth's centre and the camera
                // is the parallax; law of cosines on the triangle Earth–camera–Moon.
                const a = Math.hypot(M.x, M.y, M.z), b = Math.hypot(M.x - P.x, M.y - P.y, M.z - P.z);
                const c = Math.hypot(P.x, P.y, P.z);
                const expected = Math.acos(Math.max(-1, Math.min(1, (a * a + b * b - c * c) / (2 * a * b)))) / DEG;
                assert.ok(Math.abs(moon.parallaxDeg - expected) < 1e-6, `${view} ${scene.name}: ${moon.parallaxDeg} vs ${expected}`);
                if (p.inFront && moon.inFrame) {
                    assert.ok(Math.abs(moon.centre.x - p.x) < 1e-6 && Math.abs(moon.centre.y - p.y) < 1e-6,
                        `${view} ${scene.name} ${size.w}x${size.h}: centre ${JSON.stringify(moon.centre)} vs ${p.x}, ${p.y}`);
                }
                // The geocentric direction's pixel, for the parallax in pixels.
                const far = projectToScreen(scale(M, 1e6), camera, size.w, size.h);
                if (moon.inFrame && far.inFront)
                    largestPx = Math.max(largestPx, Math.hypot(far.x - p.x, far.y - p.y));
                largest = Math.max(largest, moon.parallaxDeg);
            }
        }
        report.push(`${view} ${largest.toFixed(2)}°` + (largestPx > 0 ? ` (${largestPx.toFixed(0)} px in frame)` : ""));
    }
    console.log("skybodies: the Moon's parallax from the camera at the fixed instants, largest: " + report.join("; "));
});

// --- Occlusion --------------------------------------------------------------------------

test("the Earth hides a body only when the whole disc is behind it", () => {
    const observer = { x: 0, y: 0, z: 5 };
    const behind = { x: 0, y: 0, z: -1 };
    assert.equal(S.hiddenByEarth(observer, behind, 60, 0.25), true, "exactly behind the centre");
    // A disc whose centre lies on the limb's direction, so the limb cuts it.
    const limb = Math.asin(1 / 5);
    const graze = { x: Math.sin(limb), y: 0, z: -Math.cos(limb) };
    assert.equal(S.hiddenByEarth(observer, graze, 60, 0.25), false, "the limb cuts the disc");
    // Just inside the limb by more than the radius: hidden.
    const inside = { x: Math.sin(limb - 0.3 * DEG), y: 0, z: -Math.cos(limb - 0.3 * DEG) };
    assert.equal(S.hiddenByEarth(observer, inside, 60, 0.25), true, "inside the Earth's disc");
    // In front of the Earth (closer than its tangent points): not hidden.
    assert.equal(S.hiddenByEarth(observer, behind, 2, 0.25), false, "in front of the Earth");

    // A planet behind the Earth's centre, seen from the camera over its antipode.
    const t = Date.parse("2026-05-19T17:00:00Z");
    for (const name of PLANETS) {
        const p = S.bodyEarthFixed(name, t);
        const where = latLonOf(scale(p, -1));
        const camera = Object.assign({ lat: where.lat, lon: where.lon }, VIEWS.wholeEarth, { tilt: 0 });
        const point = S.planetPoints({ camera: camera, width: 960, height: 540, timeMs: t, exposure: 60.2 })
            .find((q) => q.name === name);
        assert.equal(point.drawn, false, name + " behind the Earth is not drawn");
        assert.equal(point.inFrame, true, name + " lies in the frame");
    }
});

// --- Star image -----------------------------------------------------------------------

test("starImage follows the formulas of shaders/stars.vert", () => {
    // An independent transcription of stars.vert's look.
    const stars = (mag, exposure, sizeScale, minSigma) => {
        const lum = exposure * 10 ** (-0.4 * mag);
        const peak = Math.min(lum ** 0.7, 1.0);
        const size = sizeScale * (1.7 + Math.log2(1.0 + Math.max(lum - 0.6, 0.0)));
        const flux = peak * 1.4977488 * 0.25 * size * size;
        const sigma = Math.max(0.675 * size / 2.35482, minSigma);
        const radius = sigma * Math.sqrt(2.0 * Math.log(Math.max(flux / (2.0 * Math.PI * sigma * sigma) * 1024.0, 1.0))) + 1.0;
        return { lum, peak, size, flux, sigma, radius };
    };
    for (const exposure of [2.2, 60.2]) {
        for (const sizeScale of [1, 2]) {
            for (const mag of [-4.5, -2.7, 0, 1.15, 5.7, 7.9]) {
                const ours = S.starImage(mag, exposure, sizeScale);
                const theirs = stars(mag, exposure, sizeScale, 0.7 * sizeScale);
                for (const key of Object.keys(theirs))
                    assert.ok(Math.abs(ours[key] - theirs[key]) <= 1e-12 * Math.max(1, Math.abs(theirs[key])), `${key} at ${mag}, ${exposure}, ${sizeScale}`);
            }
        }
        for (const mag of [-4.5, 1.15, 5.7]) {
            const one = S.starImage(mag, exposure, 1), two = S.starImage(mag, exposure, 2);
            assert.ok(Math.abs(two.flux / one.flux - 4) < 1e-12, "sizeScale 2 gives 4× the flux");
        }
    }
    assert.equal(S.MIN_FLUX, 1e-4);
});

// --- Image speed ----------------------------------------------------------------------

test("moonImageSpeed is the Moon's image speed in device pixels per simulated second", () => {
    let checked = 0;
    for (const scene of SCENES) {
        for (const view of Object.keys(VIEWS)) {
            for (const size of SIZES) {
                const camera = Object.assign({}, scene.place, VIEWS[view]);
                const speed = S.moonImageSpeed({ camera: camera, timeMs: scene.t, stepMs: 60000, pixelWidth: size.w, pixelHeight: size.h });
                const moon = S.skyMoon({ camera: camera, width: size.w, height: size.h, timeMs: scene.t, sunDirection: sunDirectionAt(scene.t) });
                assert.equal(speed.inFrame, moon.inFrame);
                assert.equal(speed.visible, moon.visible);
                if (!moon.inFrame) {
                    assert.equal(speed.pxPerSec, 0, "0 out of frame");
                    continue;
                }
                if (!moon.visible)
                    continue;
                const a = projectToScreen(astronomy.moonPositionEarthFixed(scene.t - 5000), camera, size.w, size.h);
                const b = projectToScreen(astronomy.moonPositionEarthFixed(scene.t + 5000), camera, size.w, size.h);
                const central = Math.hypot(b.x - a.x, b.y - a.y) / 10;
                assert.ok(Math.abs(speed.pxPerSec / central - 1) < 0.01, `${scene.name} ${view}: ${speed.pxPerSec} vs ${central}`);
                checked++;
            }
        }
    }
    assert.ok(checked >= 10, "cases with the Moon in frame: " + checked);
    // A later camera (the orbit) counts: the camera's motion adds to the Moon's.
    const t = SCENES[1].t, camera = Object.assign({ lat: 0, lon: 0 }, VIEWS.wholeEarth);
    const still = S.moonImageSpeed({ camera: camera, timeMs: t, stepMs: 60000, pixelWidth: 3840, pixelHeight: 2160 });
    const orbit = S.moonImageSpeed({ camera: camera, cameraLater: Object.assign({}, camera, { lon: 0.4 * 60 }), timeMs: t,
        stepMs: 60000, pixelWidth: 3840, pixelHeight: 2160 });
    assert.ok(still.inFrame && orbit.pxPerSec > 10 * still.pxPerSec, `${still.pxPerSec} vs ${orbit.pxPerSec}`);
});

// --- Names --------------------------------------------------------------------------

test("the name anchors map back to the bodies' pixels", () => {
    const scene = SCENES[2], camera = Object.assign({}, scene.place, VIEWS.wholeEarth);
    const moon = S.skyMoon({ camera: camera, width: 960, height: 540, timeMs: scene.t, sunDirection: sunDirectionAt(scene.t) });
    const planets = S.planetPoints({ camera: camera, width: 960, height: 540, timeMs: scene.t, exposure: 60.2 });
    const anchors = S.bodyLabelAnchors({ timeMs: scene.t, moon: moon, planets: planets });
    assert.deepEqual(anchors.map((a) => a.id), S.SKY_BODY_IDS.slice());
    assert.equal(anchors[0].shown, moon.visible);
    assert.ok(Math.abs(anchors[0].offsetPx - moon.radiusPx) < 1e-12);
    const m = skyMatrix(scene.t);
    for (const a of anchors) {
        const d = apply(m, astronomy.latLonToVec(a.dec, a.ra));
        const P = cameraBasis(camera).position;
        const p = projectToScreen({ x: P.x + d.x * 1e3, y: P.y + d.y * 1e3, z: P.z + d.z * 1e3 }, camera, 960, 540);
        if (a.id === "moon") {
            assert.ok(Math.hypot(p.x - moon.centre.x, p.y - moon.centre.y) < 1e-6, "the Moon's anchor");
        } else {
            const q = planets.find((x) => x.name === a.id);
            assert.equal(a.shown, q.drawn && q.inFrame);
            assert.equal(a.offsetPx, 0);
            if (q.inFrame)
                assert.ok(Math.hypot(p.x - q.x, p.y - q.y) < 1e-6, a.id + "'s anchor");
        }
    }
    const none = S.bodyLabelAnchors({ timeMs: scene.t, moon: null, planets: [] });
    assert.ok(none.every((a) => a.shown === false));
});

// --- Lunar eclipse uniforms ------------------------------------------------------------

test("the Moon's lunar-eclipse uniforms: neutral outside an eclipse, the shadow's geometry in the body frame during one", () => {
    const sun = (t) => { const s = astronomy.subsolarOfDate(t); return astronomy.latLonToVec(s.lat, s.lon); };
    const moonOf = (t, lunarShadow) => S.skyMoon({ camera: earthMoonParams(t, 960, 540), width: 960, height: 540, timeMs: t,
        sunDirection: sun(t), lunarShadow: lunarShadow });
    // Outside an eclipse (a full Moon without one): the flag off, with and without a geometry.
    const full = Date.UTC(2025, 3, 13, 0, 22);
    for (const geometry of [undefined, null, lunarShadowGeometry(full)]) {
        const u = moonOf(full, geometry).uniforms;
        assert.equal(u.lunarEclipseOn, 0);
        for (const key of ["shadowPos", "shadowSunDir"])
            assert.ok(["x", "y", "z"].every((c) => Number.isFinite(u[key][c])), key);
        assert.ok(Number.isFinite(u.shadowRadius) && Number.isFinite(u.shadowSunRadius));
    }
    const neutral = S.moonEclipseUniforms(null, S.moonToEarthFixed(full)), withNull = moonOf(full, null).uniforms;
    for (const key of Object.keys(neutral))
        assert.deepEqual(withNull[key], neutral[key], key);
    // At the greatest eclipse of 2025-03-14: the flag on, the Earth's centre from the shadow Moon.
    const t = Date.UTC(2025, 2, 14, 6, 58, 41, 700);
    const g = lunarShadowGeometry(t);
    const u = moonOf(t, g).uniforms;
    assert.equal(u.lunarEclipseOn, 1);
    const R = S.moonToEarthFixed(t);
    const back = { x: R[0] * u.shadowPos.x + R[1] * u.shadowPos.y + R[2] * u.shadowPos.z,
        y: R[3] * u.shadowPos.x + R[4] * u.shadowPos.y + R[5] * u.shadowPos.z,
        z: R[6] * u.shadowPos.x + R[7] * u.shadowPos.y + R[8] * u.shadowPos.z };
    const moonDistance = Math.hypot(g.moon.x, g.moon.y, g.moon.z);
    assert.ok(Math.abs(Math.hypot(u.shadowPos.x, u.shadowPos.y, u.shadowPos.z) * S.MOON_K / moonDistance - 1) < 1e-9);
    for (const c of ["x", "y", "z"])
        assert.ok(Math.abs(back[c] * S.MOON_K + g.moon[c]) < 1e-9 * moonDistance, "shadowPos." + c);
    assert.ok(Math.abs(Math.hypot(u.shadowSunDir.x, u.shadowSunDir.y, u.shadowSunDir.z) - 1) < 1e-12);
    assert.ok(Math.abs(u.shadowRadius - DANJON_ENLARGEMENT / S.MOON_K) < 1e-12);
    assert.equal(u.shadowSunRadius, g.sunRadiusAtMoon);
    assert.throws(() => S.moonEclipseUniforms({ moon: null }, R), TypeError);
});

// --- Input checks and the clock -------------------------------------------------------

test("invalid inputs throw", () => {
    const camera = Object.assign({ lat: 0, lon: 0 }, VIEWS.wholeEarth);
    const t = SCENES[0].t;
    assert.throws(() => S.bodyEarthFixed("moon", NaN), TypeError);
    assert.throws(() => S.bodyEarthFixed("moon", "2026"), TypeError);
    assert.throws(() => S.magnitude("pluto", t), RangeError);
    assert.throws(() => S.bodyEarthFixed("sun", t), RangeError);
    assert.throws(() => S.phaseAngleDeg("earth", t), RangeError);
    assert.throws(() => S.skyMoon({ width: 10, height: 10, timeMs: t, sunDirection: { x: 1, y: 0, z: 0 } }), TypeError);
    assert.throws(() => S.planetPoints({ camera: null, width: 10, height: 10, timeMs: t, exposure: 2.2 }), TypeError);
    assert.throws(() => S.moonImageSpeed({ camera: camera, timeMs: undefined, stepMs: 60000, pixelWidth: 10, pixelHeight: 10 }), TypeError);
    assert.throws(() => S.moonImageSpeed({ timeMs: t, stepMs: 60000, pixelWidth: 10, pixelHeight: 10 }), TypeError);
    assert.throws(() => S.starImage(NaN, 2.2), TypeError);
});

test("no function reads the clock", () => {
    const ms = SCENES[3].t;
    const camera = Object.assign({}, PRAGUE, VIEWS.horizon);
    const run = (time) => {
        const sun = sunDirectionAt(ms);
        const moon = S.skyMoon({ camera: camera, width: 960, height: 540, devicePixelRatio: 1, timeMs: time, sunDirection: sun });
        const planets = S.planetPoints({ camera: camera, width: 960, height: 540, devicePixelRatio: 1, timeMs: time, exposure: 60.2, sizeScale: 1 });
        return [
            S.SKY_BODY_IDS.map((name) => [S.bodyEarthFixed(name, time), S.magnitude(name, time), S.phaseAngleDeg(name, time),
                S.bodyFromObserver(name, time, { x: 0, y: 0, z: 3 })]),
            S.apparentRadiusDeg("moon", 60), S.illuminatedFraction(90), S.starImage(-2, 2.2, 1),
            S.hiddenByEarth({ x: 0, y: 0, z: 5 }, { x: 0, y: 0, z: -1 }, 60, 0.25), S.moonToEarthFixed(time),
            moon, planets,
            S.moonImageSpeed({ camera: camera, timeMs: time, stepMs: 60000, pixelWidth: 960, pixelHeight: 540 }),
            S.bodyLabelAnchors({ timeMs: time, moon: moon, planets: planets }),
        ];
    };
    const expected = run(ms);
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
