// SPDX-License-Identifier: MIT
//
// The motion "As seen from the Earth" ("fromEarth", package/contents/ui/pacing.mjs and
// bodylook.mjs bodyStateForMotion): the camera over the body's sub-Earth point with the light-time,
// checked through the motion's camera (cameraLonAt, cameraLatAt) against the JPL Horizons fixtures
// (tests/node/fixtures/horizons/); its rates against independent differences and the bodies'
// rotations; and the Earth's results unchanged. The report lines ("fromEarth ...") are the table of
// docs/pacing.md "As seen from the Earth".
//
// Horizons gives ObsSub-LAT as a planetodetic latitude; it is converted to planetocentric with the
// fixture's radii (tan φc = (c / a)² tan φd), the frame of astronomy.mjs bodyState. The latitude
// bounds are the measured maxima rounded up at 0.01°; the longitude bounds are those of
// tests/node/astronomy.horizons.test.mjs (SUB_EARTH_BOUND_DEG), mirrored here.
import { test } from "node:test";
import assert from "node:assert/strict";

import * as pacing from "../../package/contents/ui/pacing.mjs";
import * as bodylook from "../../package/contents/ui/bodylook.mjs";
import { BODY_IDS, bodyRotationDegPerDay, bodyState } from "../../package/contents/ui/astronomy.mjs";
import { VIEWS } from "../../package/contents/ui/camera.mjs";
import { readHorizons } from "./horizons-fixtures.mjs";

const DEG = Math.PI / 180;
const wrap180 = (a) => ((a % 360) + 540) % 360 - 180;

const SUB_EARTH_BOUND_DEG = {
    moon: 0.10, mercury: 0.03, venus: 0.02, mars: 1.35, jupiter: 0.83, saturn: 0.75, uranus: 0.43, neptune: 0.47,
};
const SUB_EARTH_LAT_BOUND_DEG = {
    moon: 1.56, mercury: 0.01, venus: 0.01, mars: 1.57, jupiter: 0.01, saturn: 0.08, uranus: 0.03, neptune: 0.51,
};

const INSTANTS = ["2026-01-15T12:00:00Z", "2032-07-01T00:00:00Z", "2025-05-15T00:00:00Z"].map((iso) => Date.parse(iso));
const SCREENS = [{ name: "3840x2160", w: 3840, h: 2160 }, { name: "2160x3840", w: 2160, h: 3840 }];
const BUILT_IN_VIEWS = ["wholeEarth", "closeUp", "horizon", "sideView", "farOut"];
const MAX_FPS = 30, MAX_INTERVAL_MS = 60000;

function close(actual, expected, relative, message) {
    assert.ok(Math.abs(actual - expected) <= Math.abs(expected) * relative, message + ": " + actual + " vs " + expected);
}

// The motion's camera at the instant: what RedrawScheduler.qml computes in "fromEarth".
function fromEarthCamera(body, t) {
    const st = bodylook.bodyStateForMotion(body, "fromEarth", t);
    return {
        lat: pacing.cameraLatAt({ motion: "fromEarth", placeLat: 12, subEarthLat: st.earth.lat }),
        lon: pacing.cameraLonAt({ motion: "fromEarth", placeLon: 34, timeMs: t, orbitOriginMs: 0, orbitBaseLon: 0, speed: 0.4,
            subsolarLon: 0, sunOffset: -55, subEarthLon: st.earth.lon }),
    };
}

test("the fromEarth camera stands over Horizons' sub-Earth point; the geometric state does not", () => {
    const report = [];
    for (const body of BODY_IDS) {
        const { rows, westLongitude, radiiKm } = readHorizons(body);
        const k = (radiiKm[2] / radiiKm[0]) ** 2;
        let lonMax = 0, latMax = 0, geometricMax = 0;
        for (const row of rows) {
            const truthLon = westLongitude ? -row["ObsSub-LON"] : row["ObsSub-LON"];
            const truthLat = Math.atan(k * Math.tan(row["ObsSub-LAT"] * DEG)) / DEG;
            const camera = fromEarthCamera(body, row.ms);
            lonMax = Math.max(lonMax, Math.abs(wrap180(camera.lon - truthLon)));
            latMax = Math.max(latMax, Math.abs(camera.lat - truthLat));
            const fixed = bodylook.bodyStateForMotion(body, "fixed", row.ms);
            geometricMax = Math.max(geometricMax, Math.abs(wrap180(fixed.earth.lon - truthLon)));
        }
        report.push(body + " lon " + lonMax.toFixed(3) + "° lat " + latMax.toFixed(3) + "° (geometric lon " + geometricMax.toFixed(2) + "°)");
        assert.ok(lonMax <= SUB_EARTH_BOUND_DEG[body], body + " longitude " + lonMax);
        assert.ok(latMax <= SUB_EARTH_LAT_BOUND_DEG[body], body + " latitude " + latMax);
        if (["jupiter", "saturn", "uranus", "neptune"].indexOf(body) >= 0)
            assert.ok(geometricMax > SUB_EARTH_BOUND_DEG[body], body + ": the geometric state misses Horizons by " + geometricMax);
    }
    console.log("fromEarth vs Horizons, max: " + report.join("; "));
});

test("cameraLatAt and cameraLonAt: fromEarth uses the sub-Earth point, every other motion the place", () => {
    for (const motion of ["fixed", "orbit", "sun"])
        assert.equal(pacing.cameraLatAt({ motion: motion, placeLat: 12, subEarthLat: 3 }), 12, motion);
    assert.equal(pacing.cameraLatAt({ motion: "fromEarth", placeLat: 12, subEarthLat: 3 }), 3);
    assert.equal(pacing.cameraLonAt({ motion: "fromEarth", placeLon: 12, subEarthLon: 190 }), -170);
    assert.throws(() => pacing.cameraLonAt({ motion: "fromEarth", placeLon: 12 }), TypeError);
    assert.throws(() => pacing.cameraLatAt({ motion: "fromEarth", placeLat: 12 }), TypeError);
    assert.throws(() => pacing.cameraLatAt({ motion: "fixed", subEarthLat: 3 }), TypeError);
    assert.throws(() => pacing.cameraLatAt({ motion: "earth", placeLat: 12 }), RangeError);
});

// Independent ±1 min differences of the light-time state, °/s.
function lightRates(body, t) {
    const h = 60000;
    const a = bodyState(body, t - h, { lightTime: true }), b = bodyState(body, t + h, { lightTime: true });
    return {
        subEarth: wrap180(b.earth.lon - a.earth.lon) / (2 * h / 1000),
        terminator: wrap180((b.sun.lon - b.earth.lon) - (a.sun.lon - a.earth.lon)) / (2 * h / 1000),
    };
}

test("the fromEarth rates: independent differences, the rotation, the max rule", () => {
    for (const t of INSTANTS) {
        for (const body of BODY_IDS) {
            const expected = lightRates(body, t);
            const rate = pacing.subEarthLonRateDegPerSec(body, t);
            close(rate, expected.subEarth, 0.005, body + " sub-Earth rate at " + new Date(t).toISOString());
            const both = pacing.fromEarthRates(body, t);
            assert.equal(both.subEarth, rate);
            close(both.terminator, expected.terminator, 0.005, body + " terminator rate");
            assert.equal(pacing.motionDegPerSec({ motion: "fromEarth", speed: 0, body: body, timeMs: t }),
                Math.max(Math.abs(both.subEarth), Math.abs(both.terminator)), body);
            if (["mars", "jupiter", "saturn", "uranus", "neptune"].indexOf(body) >= 0)
                close(Math.abs(rate), Math.abs(bodyRotationDegPerDay(body)) / 86400, 0.02, body + " follows the rotation");
        }
        // The Moon shows the Earth nearly the same face: its phase changes faster than its face turns.
        const moon = pacing.fromEarthRates("moon", t);
        assert.ok(Math.abs(moon.terminator) > Math.abs(moon.subEarth), "the Moon's terminator term dominates");
    }
});

// The one-pixel rule written out: 1000 / (°/s · π/180 · radius px), clamped.
function expectedInterval(degPerSec, zoom, pitch, w, h) {
    const radius = Math.min(zoom, 12) * Math.min(w, h) / 2 * (1 + 2 * Math.sin(pitch * DEG));
    const px = degPerSec * DEG * radius;
    return Math.min(MAX_INTERVAL_MS, Math.max(1000 / MAX_FPS, px > 0 ? 1000 / px : Infinity));
}

test("the one-pixel rule in fromEarth per body and view (report for docs/pacing.md)", () => {
    const t = INSTANTS[0];
    for (const screen of SCREENS) {
        for (const body of BODY_IDS) {
            const r = lightRates(body, t);
            const degPerSec = Math.max(Math.abs(r.subEarth), Math.abs(r.terminator));
            const cells = [];
            for (const viewId of BUILT_IN_VIEWS) {
                const view = VIEWS[viewId];
                const zoom = view.zoom * bodylook.fit(body);
                const ms = pacing.redrawIntervalMs({ motion: "fromEarth", speed: 0, zoom: zoom, pitch: view.pitch,
                    pixelWidth: screen.w, pixelHeight: screen.h, maxFps: MAX_FPS, maxIntervalMs: MAX_INTERVAL_MS, body: body, timeMs: t });
                close(ms, expectedInterval(degPerSec, zoom, view.pitch, screen.w, screen.h), 0.005, body + " " + viewId);
                cells.push(viewId + " " + pacing.framesPerMinute(ms).toFixed(1));
            }
            console.log("fromEarth " + screen.name + " " + body + " (" + (degPerSec * 86400).toFixed(2) + "°/day) frames per minute: "
                + cells.join(" | "));
        }
    }
});

test("the sky term in fromEarth: the GMST rate plus the sub-Earth rate", () => {
    for (const t of INSTANTS) {
        for (const body of ["jupiter", "moon", "venus"]) {
            close(pacing.skyDegPerSec({ motion: "fromEarth", speed: 0, body: body, timeMs: t }),
                Math.abs(pacing.GMST_DEG_PER_SEC + lightRates(body, t).subEarth), 0.005, body);
        }
    }
});

test("the Earth: fromEarth is refused, every other motion as before", () => {
    const t = INSTANTS[0];
    const base = { speed: 0.4, zoom: 0.62, pitch: 0, pixelWidth: 3840, pixelHeight: 2160, maxFps: MAX_FPS, maxIntervalMs: MAX_INTERVAL_MS };
    assert.throws(() => pacing.motionDegPerSec({ motion: "fromEarth", speed: 0 }), RangeError);
    assert.throws(() => pacing.motionDegPerSec({ motion: "fromEarth", speed: 0, body: "earth", timeMs: t }), RangeError);
    assert.throws(() => pacing.skyDegPerSec({ motion: "fromEarth", speed: 0, body: "earth", timeMs: t }), RangeError);
    assert.throws(() => pacing.redrawIntervalMs(Object.assign({ motion: "fromEarth", body: "earth", timeMs: t }, base)), RangeError);
    assert.throws(() => pacing.subEarthLonRateDegPerSec("earth", t), RangeError);
    for (const motion of ["fixed", "orbit", "sun"]) {
        const expected = { orbit: 0.4, sun: pacing.SIDEREAL_DEG_PER_SEC, fixed: pacing.SOLAR_DEG_PER_SEC }[motion];
        assert.equal(pacing.motionDegPerSec({ motion: motion, speed: 0.4, body: "earth", timeMs: t }), expected);
        assert.equal(pacing.redrawIntervalMs(Object.assign({ motion: motion }, base)), expectedInterval(expected, 0.62, 0, 3840, 2160));
    }
    assert.equal(pacing.cameraLonAt({ motion: "fixed", placeLon: 14.4 }), wrap180(14.4));
    assert.equal(pacing.cameraLonAt({ motion: "sun", subsolarLon: 10, sunOffset: -55 }), -45);
    assert.deepEqual(pacing.MOTIONS, ["orbit", "fixed", "sun"]);
    assert.deepEqual(pacing.motionsFor("earth"), ["orbit", "fixed", "sun"]);
    for (const body of BODY_IDS)
        assert.deepEqual(pacing.motionsFor(body), ["orbit", "fixed", "sun", "fromEarth"]);
    // fromEarth with another body needs the instant.
    assert.throws(() => pacing.motionDegPerSec({ motion: "fromEarth", speed: 0, body: "mars" }), TypeError);
});
