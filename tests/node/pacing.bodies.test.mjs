// SPDX-License-Identifier: MIT
//
// Pacing with another body shown instead of the Earth (package/contents/ui/pacing.mjs, the bodies
// section, and sky.mjs exposureAt with a body): the sub-solar longitude rate, the one-pixel rule
// per body, view and motion, the sky term in "sun", and that the Earth's results are unchanged.
// Every expected value is derived here from astronomy.mjs and the rule's formula, not by calling
// the function under test with other arguments. The report lines ("bodies ...") are the table of
// docs/pacing.md "Other bodies".
import { test } from "node:test";
import assert from "node:assert/strict";

import * as pacing from "../../package/contents/ui/pacing.mjs";
import * as sky from "../../package/contents/ui/sky.mjs";
import { BODY_IDS, bodyRotationDegPerDay, bodyState, gmstDegOfDate, latLonToVec, subsolarOfDate } from "../../package/contents/ui/astronomy.mjs";
import { VIEWS } from "../../package/contents/ui/camera.mjs";
import * as bodylook from "../../package/contents/ui/bodylook.mjs";

const INSTANTS = ["2026-01-15T12:00:00Z", "2032-07-01T00:00:00Z", "2025-05-15T00:00:00Z"].map((iso) => Date.parse(iso));
const SCREENS = [{ name: "3840x2160", w: 3840, h: 2160 }, { name: "2160x3840", w: 2160, h: 3840 }];
const BUILT_IN_VIEWS = ["wholeEarth", "closeUp", "horizon", "sideView", "farOut"];
const MOTIONS = ["fixed", "sun", "orbit"];
const MAX_FPS = 30, MAX_INTERVAL_MS = 60000, ORBIT_SPEED = 0.4;

const wrap180 = (a) => ((a % 360) + 540) % 360 - 180;

// An independent central difference of the body's sub-solar longitude over ±1 minute, °/s.
function subsolarRate(body, t) {
    const h = 60000;
    return wrap180(bodyState(body, t + h).sun.lon - bodyState(body, t - h).sun.lon) / (2 * h / 1000);
}

function close(actual, expected, relative, message) {
    assert.ok(Math.abs(actual - expected) <= Math.abs(expected) * relative,
        message + ": " + actual + " vs " + expected);
}

test("the sub-solar longitude rate equals an independent difference at fixed instants", () => {
    for (const t of INSTANTS) {
        for (const body of BODY_IDS) {
            const rate = pacing.subsolarLonRateDegPerSec(body, t);
            close(rate, subsolarRate(body, t), 0.005, body + " at " + new Date(t).toISOString());
        }
    }
});

test("fast rotators: the rate follows the rotation (no daily aliasing)", () => {
    for (const t of INSTANTS) {
        for (const body of ["mars", "jupiter", "saturn", "uranus", "neptune"]) {
            const rate = pacing.subsolarLonRateDegPerSec(body, t) * 86400;
            close(Math.abs(rate), Math.abs(bodyRotationDegPerDay(body)), 0.01, body);
        }
    }
});

test("slow rotators: the solar-day rates at 2026-01-15 12:00 UTC", () => {
    // Measured once with ±30 min differences of bodyState (degrees per day); the Moon's and
    // Mercury's solar days are long, Venus turns backwards.
    const t = INSTANTS[0];
    close(pacing.subsolarLonRateDegPerSec("moon", t) * 86400, -12.184, 0.005, "moon");
    close(pacing.subsolarLonRateDegPerSec("mercury", t) * 86400, -3.245, 0.005, "mercury");
    close(pacing.subsolarLonRateDegPerSec("venus", t) * 86400, 3.063, 0.005, "venus");
});

// The one-pixel rule written out: 1000 / (°/s · π/180 · radius px · |timeScale|), clamped.
function expectedInterval(degPerSec, zoom, pitch, w, h) {
    const radius = Math.min(zoom, 12) * Math.min(w, h) / 2 * (1 + 2 * Math.sin(pitch * Math.PI / 180));
    const px = degPerSec * Math.PI / 180 * radius;
    return Math.min(MAX_INTERVAL_MS, Math.max(1000 / MAX_FPS, px > 0 ? 1000 / px : Infinity));
}

test("the one-pixel rule per body, view and motion (report for docs/pacing.md)", () => {
    const t = INSTANTS[0];
    for (const screen of SCREENS) {
        for (const body of BODY_IDS) {
            const degPerSec = {
                fixed: Math.abs(subsolarRate(body, t)),
                sun: Math.abs(bodyRotationDegPerDay(body)) / 86400,
                orbit: ORBIT_SPEED,
            };
            for (const viewId of BUILT_IN_VIEWS) {
                const view = VIEWS[viewId];
                const zoom = view.zoom * bodylook.fit(body);
                const cells = [];
                for (const motion of MOTIONS) {
                    const ms = pacing.redrawIntervalMs({
                        motion: motion, speed: ORBIT_SPEED, zoom: zoom, pitch: view.pitch, pixelWidth: screen.w, pixelHeight: screen.h,
                        maxFps: MAX_FPS, maxIntervalMs: MAX_INTERVAL_MS, body: body, timeMs: t,
                    });
                    close(ms, expectedInterval(degPerSec[motion], zoom, view.pitch, screen.w, screen.h), 0.005,
                        body + " " + viewId + " " + motion + " " + screen.name);
                    cells.push(motion + " " + ms.toFixed(1) + " ms");
                }
                console.log("bodies " + screen.name + " " + body + " " + viewId + ": " + cells.join(" | "));
            }
        }
    }
});

test("the Earth: every function as without body", () => {
    const base = { speed: ORBIT_SPEED, zoom: 0.62, pitch: 0, pixelWidth: 3840, pixelHeight: 2160, maxFps: MAX_FPS, maxIntervalMs: MAX_INTERVAL_MS };
    for (const motion of MOTIONS) {
        const expected = { orbit: ORBIT_SPEED, sun: pacing.SIDEREAL_DEG_PER_SEC, fixed: pacing.SOLAR_DEG_PER_SEC }[motion];
        assert.equal(pacing.motionDegPerSec({ motion: motion, speed: ORBIT_SPEED }), expected);
        assert.equal(pacing.motionDegPerSec({ motion: motion, speed: ORBIT_SPEED, body: "earth" }), expected);
        assert.equal(pacing.motionDegPerSec({ motion: motion, speed: ORBIT_SPEED, body: "earth", timeMs: INSTANTS[0] }), expected);
        const without = pacing.redrawIntervalMs(Object.assign({ motion: motion }, base));
        assert.equal(without, expectedInterval(expected, 0.62, 0, 3840, 2160));
        assert.equal(pacing.redrawIntervalMs(Object.assign({ motion: motion, body: "earth" }, base)), without);
        const skyExpected = { orbit: Math.abs(ORBIT_SPEED + pacing.GMST_DEG_PER_SEC), sun: pacing.SUN_RA_MAX_DEG_PER_SEC,
            fixed: pacing.GMST_DEG_PER_SEC }[motion];
        assert.equal(pacing.skyDegPerSec({ motion: motion, speed: ORBIT_SPEED }), skyExpected);
        assert.equal(pacing.skyDegPerSec({ motion: motion, speed: ORBIT_SPEED, body: "earth", timeMs: INSTANTS[0] }), skyExpected);
        const camera = Object.assign({ lat: 28, lon: 10 }, VIEWS.wholeEarth);
        const withSky = { motion: motion, speed: ORBIT_SPEED, camera: camera, pixelWidth: 3840, pixelHeight: 2160,
            maxFps: MAX_FPS, maxIntervalMs: MAX_INTERVAL_MS, dark: 1 };
        assert.equal(pacing.redrawIntervalWithSkyMs(Object.assign({ body: "earth" }, withSky)), pacing.redrawIntervalWithSkyMs(withSky));
    }
    for (const t of INSTANTS) {
        const a = sky.exposureAt(28, 10, t), b = sky.exposureAt(28, 10, t, "earth");
        assert.deepEqual(b, a);
        const s = subsolarOfDate(t);
        assert.deepEqual(a, sky.exposure(latLonToVec(28, 10), latLonToVec(s.lat, s.lon)));
    }
});

test("another body in orbit and sun: the orbit speed and the body's rotation", () => {
    for (const body of BODY_IDS) {
        assert.equal(pacing.motionDegPerSec({ motion: "orbit", speed: -1.5, body: body }), 1.5);
        assert.equal(pacing.motionDegPerSec({ motion: "sun", speed: 0, body: body }), Math.abs(bodyRotationDegPerDay(body)) / 86400);
        // Neither needs an instant.
        assert.doesNotThrow(() => pacing.redrawIntervalMs({ motion: "sun", speed: 0, zoom: 1, pitch: 0, pixelWidth: 100, pixelHeight: 100,
            maxFps: 30, maxIntervalMs: 60000, body: body }));
    }
});

test("the sky term in sun with another body follows the stars against the body's camera", () => {
    // Star Earth-fixed longitude (RA − GMST) minus the camera longitude (cameraLonAt with the body's
    // sub-solar longitude), differenced over ±1 minute.
    const ra = 37.5;
    for (const t of INSTANTS) {
        for (const body of ["jupiter", "moon", "venus"]) {
            const relative = (u) => wrap180(ra - gmstDegOfDate(u)) - pacing.cameraLonAt({
                motion: "sun", subsolarLon: bodyState(body, u).sun.lon, sunOffset: pacing.DEFAULT_SUN_OFFSET });
            const h = 60000;
            const expected = Math.abs(wrap180(relative(t + h) - relative(t - h))) / (2 * h / 1000);
            close(pacing.skyDegPerSec({ motion: "sun", speed: 0, body: body, timeMs: t }), expected, 0.005, body);
        }
        // fixed and orbit are the Earth's.
        assert.equal(pacing.skyDegPerSec({ motion: "fixed", speed: 0, body: "jupiter", timeMs: t }), pacing.GMST_DEG_PER_SEC);
        assert.equal(pacing.skyDegPerSec({ motion: "orbit", speed: 0.4, body: "jupiter", timeMs: t }),
            Math.abs(0.4 + pacing.GMST_DEG_PER_SEC));
    }
});

test("exposureAt with a body uses the body's Sun", () => {
    for (const t of INSTANTS) {
        for (const body of BODY_IDS) {
            const s = bodyState(body, t).sun;
            assert.deepEqual(sky.exposureAt(-20, -47, t, body), sky.exposure(latLonToVec(-20, -47), latLonToVec(s.lat, s.lon)), body);
        }
    }
    // Under the body's sub-solar point it is day, opposite it night.
    const t = INSTANTS[0];
    const s = bodyState("mars", t).sun;
    assert.equal(sky.exposureAt(s.lat, s.lon, t, "mars").dark, 0);
    assert.equal(sky.exposureAt(-s.lat, wrap180(s.lon + 180), t, "mars").dark, 1);
});

test("input checks", () => {
    const t = INSTANTS[0];
    assert.throws(() => pacing.subsolarLonRateDegPerSec("mars", NaN), TypeError);
    assert.throws(() => pacing.subsolarLonRateDegPerSec("mars", undefined), TypeError);
    for (const bad of ["earth", "Earth", "sun", "", null, 3])
        assert.throws(() => pacing.subsolarLonRateDegPerSec(bad, t), RangeError, String(bad));
    for (const bad of ["Mars", "Sun", "", null, 3]) {
        assert.throws(() => pacing.motionDegPerSec({ motion: "sun", speed: 0, body: bad }), RangeError, String(bad));
        assert.throws(() => pacing.skyDegPerSec({ motion: "fixed", speed: 0, body: bad }), RangeError, String(bad));
    }
    // The Sun is a body of its own (pacing.sun.test.mjs); "sun" is not one of its motions.
    assert.throws(() => pacing.motionDegPerSec({ motion: "sun", speed: 0, body: "sun" }), RangeError);
    assert.throws(() => pacing.skyDegPerSec({ motion: "sun", speed: 0, body: "sun" }), RangeError);
    // "fixed" with another body needs the instant.
    assert.throws(() => pacing.motionDegPerSec({ motion: "fixed", speed: 0, body: "mars" }), TypeError);
    assert.throws(() => pacing.redrawIntervalMs({ motion: "fixed", speed: 0, zoom: 1, pitch: 0, pixelWidth: 100, pixelHeight: 100,
        maxFps: 30, maxIntervalMs: 60000, body: "mars", timeMs: NaN }), TypeError);
    assert.throws(() => pacing.skyDegPerSec({ motion: "sun", speed: 0, body: "mars" }), TypeError);
});

test("no clock read", () => {
    const t = INSTANTS[1];
    const run = () => [
        pacing.subsolarLonRateDegPerSec("saturn", t),
        pacing.motionDegPerSec({ motion: "fixed", speed: 0, body: "saturn", timeMs: t }),
        pacing.skyDegPerSec({ motion: "sun", speed: 0, body: "saturn", timeMs: t }),
        pacing.redrawIntervalMs({ motion: "fixed", speed: 0, zoom: 1, pitch: 0, pixelWidth: 3840, pixelHeight: 2160,
            maxFps: 30, maxIntervalMs: 60000, body: "saturn", timeMs: t }),
        sky.exposureAt(10, 20, t, "saturn"),
    ];
    const expected = run();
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
    let got;
    try {
        globalThis.Date = ClocklessDate;
        RealDate.now = ClocklessDate.now;
        got = run();
    } finally {
        globalThis.Date = RealDate;
        RealDate.now = realNow;
    }
    assert.deepEqual(got, expected);
});
