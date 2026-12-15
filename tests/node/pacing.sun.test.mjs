// SPDX-License-Identifier: MIT
//
// Pacing with the Sun shown instead of the Earth (package/contents/ui/pacing.mjs, the Sun section):
// the still camera has no motion term, the granulation's image speed enters the one-pixel rule
// (redrawIntervalMs featurePxPerSec, sunGranulationPxPerSec), orbit paces as for every body, there
// is no floor, and the Earth's and the other bodies' results are unchanged. Every expected value is
// derived here from upstream's granulation constants (shaders/sun.frag: noise(q + phase · 0.02) with
// q = vP · 60 at the disc's centre) and the view parameters of camera.mjs VIEWS, not by calling the
// function under test with other arguments. The report lines ("sun ...") are the table of
// docs/pacing.md "The Sun".
import { test } from "node:test";
import assert from "node:assert/strict";

import * as pacing from "../../package/contents/ui/pacing.mjs";
import { VIEWS } from "../../package/contents/ui/camera.mjs";

const SCREENS = [
    { name: "3840x2160", w: 3840, h: 2160 },
    { name: "2160x3840", w: 2160, h: 3840 },
    { name: "1920x1080", w: 1920, h: 1080 },
    { name: "2560x1440", w: 2560, h: 1440 },
];
const BUILT_IN_VIEWS = ["wholeEarth", "closeUp", "horizon", "sideView", "farOut"];
const MAX_FPS = 30, MAX_INTERVAL_MS = 60000, ORBIT_SPEED = 0.4;
const T = Date.parse("2026-03-20T12:00:00Z");

// The disc's radius in device pixels as the pacing rule assumes it (zoom capped at 12, half the
// shorter side, the pitch factor 1 + 2 sin(pitch)); the Sun's fit is 1.
function discRadiusPx(view, w, h) {
    return Math.min(view.zoom, 12) * Math.min(w, h) / 2 * (1 + 2 * Math.sin(view.pitch * Math.PI / 180));
}

// Upstream's first granulation layer: 0.02 noise cells per second at 60 cells per solar radius.
function granulationPxPerSec(view, w, h) {
    return 0.02 / 60 * discRadiusPx(view, w, h);
}

function clampInterval(raw, maxFps = MAX_FPS, maxIntervalMs = MAX_INTERVAL_MS) {
    return Math.min(maxIntervalMs, Math.max(1000 / maxFps, raw));
}

function close(actual, expected, relative, message) {
    assert.ok(Math.abs(actual - expected) <= Math.abs(expected) * relative, message + ": " + actual + " vs " + expected);
}

function sunInterval(viewId, screen, extra) {
    const view = VIEWS[viewId];
    const size = { zoom: view.zoom, pitch: view.pitch, pixelWidth: screen.w, pixelHeight: screen.h };
    return pacing.redrawIntervalMs(Object.assign({
        motion: "fixed", speed: ORBIT_SPEED, maxFps: MAX_FPS, maxIntervalMs: MAX_INTERVAL_MS, body: "sun", timeMs: T,
        featurePxPerSec: pacing.sunGranulationPxPerSec(size),
    }, size, extra || {}));
}

test("the Sun's motions: fixed and orbit; fixed turns nothing, orbit at the orbit speed", () => {
    assert.deepEqual([...pacing.SUN_MOTIONS], ["orbit", "fixed"]);
    assert.deepEqual(pacing.motionsFor("sun"), pacing.SUN_MOTIONS);
    assert.equal(pacing.motionDegPerSec({ motion: "fixed", speed: ORBIT_SPEED, body: "sun" }), 0);
    assert.equal(pacing.motionDegPerSec({ motion: "fixed", speed: ORBIT_SPEED, body: "sun", timeMs: T }), 0);
    assert.equal(pacing.motionDegPerSec({ motion: "orbit", speed: -1.5, body: "sun" }), 1.5);
    for (const motion of ["sun", "fromEarth", "Fixed", ""])
        assert.throws(() => pacing.motionDegPerSec({ motion: motion, speed: 0, body: "sun", timeMs: T }), RangeError, motion);
    // The sky keeps the Earth's orientation against the Sun's camera, as for every body.
    assert.equal(pacing.skyDegPerSec({ motion: "fixed", speed: 0, body: "sun", timeMs: T }), pacing.GMST_DEG_PER_SEC);
    assert.equal(pacing.skyDegPerSec({ motion: "orbit", speed: 0.4, body: "sun" }), Math.abs(0.4 + pacing.GMST_DEG_PER_SEC));
    // No band flow, no sub-solar point.
    assert.equal(pacing.bandRadPerSec("sun"), 0);
    assert.throws(() => pacing.subsolarLonRateDegPerSec("sun", T), RangeError);
    assert.throws(() => pacing.fromEarthRates("sun", T), RangeError);
});

test("the granulation's image speed: rate / scale solar radii per second at the disc's centre", () => {
    for (const screen of SCREENS) {
        for (const viewId of BUILT_IN_VIEWS) {
            const view = VIEWS[viewId];
            close(pacing.sunGranulationPxPerSec({ zoom: view.zoom, pitch: view.pitch, pixelWidth: screen.w, pixelHeight: screen.h }),
                granulationPxPerSec(view, screen.w, screen.h), 1e-12, viewId + " " + screen.name);
        }
    }
});

test("the granulation's rates per view and screen in fixed (report for docs/pacing.md)", () => {
    for (const screen of SCREENS) {
        for (const viewId of BUILT_IN_VIEWS) {
            const view = VIEWS[viewId];
            const expected = clampInterval(1000 / granulationPxPerSec(view, screen.w, screen.h));
            const ms = sunInterval(viewId, screen);
            close(ms, expected, 1e-12, viewId + " " + screen.name);
            console.log("sun " + screen.name + " " + viewId + " fixed: " + ms.toFixed(1) + " ms, "
                + pacing.framesPerMinute(ms).toFixed(2) + " fpm (with the info line "
                + pacing.framesPerMinuteWithMinuteTicks(ms) + ")");
        }
    }
    // The design's measurement for Whole Globe on 3840x2160 was 13.39 fpm and for Close-up 80.03;
    // the derived values are asserted above, these only locate them.
    const whole = pacing.framesPerMinute(sunInterval("wholeEarth", SCREENS[0]));
    const closeUp = pacing.framesPerMinute(sunInterval("closeUp", SCREENS[0]));
    assert.ok(Math.abs(whole - 13.39) < 0.05, "Whole Earth " + whole);
    assert.ok(Math.abs(closeUp - 80.03) < 0.05, "Close-up " + closeUp);
});

test("orbit: the faster of the orbit and the granulation, the orbit at the default speed", () => {
    for (const screen of SCREENS) {
        for (const viewId of BUILT_IN_VIEWS) {
            const view = VIEWS[viewId];
            const orbitPx = ORBIT_SPEED * Math.PI / 180 * discRadiusPx(view, screen.w, screen.h);
            const granPx = granulationPxPerSec(view, screen.w, screen.h);
            assert.ok(orbitPx > granPx, viewId + " " + screen.name + ": the orbit term dominates");
            const ms = sunInterval(viewId, screen, { motion: "orbit" });
            close(ms, clampInterval(1000 / Math.max(orbitPx, granPx)), 1e-12, viewId + " " + screen.name);
            // Equal to the Earth's orbit interval for the same view and screen.
            assert.equal(ms, pacing.redrawIntervalMs({ motion: "orbit", speed: ORBIT_SPEED, zoom: view.zoom, pitch: view.pitch,
                pixelWidth: screen.w, pixelHeight: screen.h, maxFps: MAX_FPS, maxIntervalMs: MAX_INTERVAL_MS }));
            if (viewId === "wholeEarth")
                console.log("sun " + screen.name + " wholeEarth orbit: " + ms.toFixed(1) + " ms, " + pacing.framesPerMinute(ms).toFixed(2) + " fpm");
        }
    }
});

test("no floor: a frozen clock waits maxIntervalMs; maxFps caps the fastest", () => {
    for (const viewId of BUILT_IN_VIEWS) {
        assert.equal(sunInterval(viewId, SCREENS[0], { timeScale: 0 }), MAX_INTERVAL_MS, viewId);
        assert.equal(sunInterval(viewId, SCREENS[0], { timeScale: 0, maxIntervalMs: 300 }), 300, viewId);
    }
    // A fast clock: at timeScale 100 every view reaches maxFps (30) or the 60 fps limit.
    const horizon = VIEWS.horizon;
    const px = granulationPxPerSec(horizon, 3840, 2160) * 100;
    assert.ok(1000 / px < 1000 / 30);
    assert.equal(sunInterval("horizon", SCREENS[0], { timeScale: 100 }), 1000 / 30);
    assert.equal(sunInterval("horizon", SCREENS[0], { timeScale: 100, maxFps: 60 }), Math.max(1000 / 60, 1000 / px));
    // The sign of timeScale does not matter.
    assert.equal(sunInterval("closeUp", SCREENS[0], { timeScale: -3 }), sunInterval("closeUp", SCREENS[0], { timeScale: 3 }));
});

test("granulation off (feature term 0): the Sun's still camera waits maxIntervalMs", () => {
    for (const screen of SCREENS) {
        for (const viewId of BUILT_IN_VIEWS)
            assert.equal(sunInterval(viewId, screen, { featurePxPerSec: 0 }), MAX_INTERVAL_MS, viewId + " " + screen.name);
    }
    const camera = Object.assign({ lat: 0, lon: 0 }, VIEWS.wholeEarth);
    assert.equal(pacing.redrawIntervalWithSkyMs({ motion: "fixed", speed: ORBIT_SPEED, camera: camera, pixelWidth: 3840, pixelHeight: 2160,
        maxFps: MAX_FPS, maxIntervalMs: MAX_INTERVAL_MS, dark: 0, body: "sun", timeMs: T }), MAX_INTERVAL_MS);
    // With the feature term, redrawIntervalWithSkyMs passes it to the globe interval.
    assert.equal(pacing.redrawIntervalWithSkyMs({ motion: "fixed", speed: ORBIT_SPEED, camera: camera, pixelWidth: 3840, pixelHeight: 2160,
        maxFps: MAX_FPS, maxIntervalMs: MAX_INTERVAL_MS, dark: 0, body: "sun", timeMs: T,
        featurePxPerSec: granulationPxPerSec(VIEWS.wholeEarth, 3840, 2160) }), sunInterval("wholeEarth", SCREENS[0]));
});

test("the Earth and the other bodies: unchanged without the feature term", () => {
    const base = { speed: ORBIT_SPEED, zoom: 0.62, pitch: 0, pixelWidth: 3840, pixelHeight: 2160, maxFps: MAX_FPS, maxIntervalMs: MAX_INTERVAL_MS };
    // The Earth's fixed and sun intervals written out (pacing.test.mjs: SOLAR and SIDEREAL rates).
    const radius = 0.62 * 1080;
    assert.equal(pacing.redrawIntervalMs(Object.assign({ motion: "fixed" }, base)),
        clampInterval(1000 / (360 / 86400 * Math.PI / 180 * radius)));
    assert.equal(pacing.redrawIntervalMs(Object.assign({ motion: "sun" }, base)),
        clampInterval(1000 / (360 / 86164 * Math.PI / 180 * radius)));
    for (const body of ["earth", "moon", "mars", "jupiter"]) {
        for (const motion of ["fixed", "orbit", "sun"]) {
            const args = Object.assign({ motion: motion, body: body, timeMs: T }, base);
            assert.equal(pacing.redrawIntervalMs(Object.assign({ featurePxPerSec: 0 }, args)), pacing.redrawIntervalMs(args), body + " " + motion);
        }
    }
    // A feature term slower than the motion changes nothing.
    const fixed = Object.assign({ motion: "fixed" }, base);
    assert.equal(pacing.redrawIntervalMs(Object.assign({ featurePxPerSec: 1e-6 }, fixed)), pacing.redrawIntervalMs(fixed));
});

test("input checks", () => {
    const size = { zoom: 1, pitch: 0, pixelWidth: 100, pixelHeight: 100 };
    for (const bad of [NaN, Infinity, "1", null]) {
        assert.throws(() => pacing.redrawIntervalMs(Object.assign({ motion: "fixed", speed: 0, maxFps: 30, maxIntervalMs: 60000,
            body: "sun", featurePxPerSec: bad }, size)), TypeError, String(bad));
        assert.throws(() => pacing.sunGranulationPxPerSec(Object.assign({}, size, { zoom: bad })), TypeError, String(bad));
    }
    assert.throws(() => pacing.redrawIntervalMs(Object.assign({ motion: "fixed", speed: 0, maxFps: 30, maxIntervalMs: 60000,
        body: "sun", featurePxPerSec: -1 }, size)), RangeError);
    assert.throws(() => pacing.sunGranulationPxPerSec(Object.assign({}, size, { pixelWidth: 0 })), RangeError);
    for (const bad of ["Sun", "SUN", "pluto"])
        assert.throws(() => pacing.motionDegPerSec({ motion: "fixed", speed: 0, body: bad }), RangeError, bad);
});

test("no function reads the clock", () => {
    const run = () => [
        pacing.motionDegPerSec({ motion: "fixed", speed: 0.4, body: "sun", timeMs: T }),
        pacing.sunGranulationPxPerSec({ zoom: 0.62, pitch: 0, pixelWidth: 3840, pixelHeight: 2160 }),
        sunInterval("wholeEarth", SCREENS[0]),
        sunInterval("closeUp", SCREENS[1], { motion: "orbit" }),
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
    let result;
    try {
        globalThis.Date = ClocklessDate;
        RealDate.now = ClocklessDate.now;
        result = run();
    } finally {
        globalThis.Date = RealDate;
        RealDate.now = realNow;
    }
    assert.deepEqual(result, expected);
});
