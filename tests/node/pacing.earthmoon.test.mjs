// SPDX-License-Identifier: MIT
// Checks of the Earth & Moon section of package/contents/ui/pacing.mjs: the view's image speed
// and redraw interval at a gibbous Moon and at a total lunar eclipse at 3840×2160 and 2160×3840,
// recomputed here from earthmoon.mjs earthMoonCamera (its basis and focal length, a separate path
// from the camera parameters the module projects with); the fastest image speed over a month; the
// stars' term while dark; the sky speed between two cameras against the sky section; frozen clock,
// time scale, clamps, input checks and no clock read.
//
// Bounds: each is the measured worst case of this file's report lines rounded up at the printed
// precision. Tolerances: 1e-6 relative between the two paths (the image displacement is the
// difference of two positions about 2000 px apart, so rounding is about 1e-10 relative).
import { test } from "node:test";
import assert from "node:assert/strict";

import * as pacing from "../../package/contents/ui/pacing.mjs";
import * as EM from "../../package/contents/ui/earthmoon.mjs";
import { exposureAt } from "../../package/contents/ui/sky.mjs";
import { moonPositionEarthFixed } from "../../package/contents/ui/astronomy.mjs";
import { VIEWS } from "../../package/contents/ui/camera.mjs";

const DEG = Math.PI / 180;
const HOUR = 3600000, DAY = 86400000;
const STEP = pacing.EARTH_MOON_PACING.stepMs;
const relDiff = (a, b) => Math.abs(a - b) / Math.abs(b);

// --- Bounds (measured, rounded up) ------------------------------------------------------------

/** Fastest image speed of the view without the stars over the month, device pixels per second. */
const MONTH_MAX_PX_PER_SEC = { landscape: 0.02312, portrait: 0.01301 };

// --- Instants ----------------------------------------------------------------------------------

const GIBBOUS = Date.UTC(2026, 0, 29, 18);
const ECLIPSE = Date.UTC(2025, 2, 14, 6, 58, 41, 700);
// A crescent whose camera is in deep night.
const CRESCENT = Date.UTC(2026, 0, 21, 18);
const ORIENTATIONS = [["landscape", 3840, 2160], ["portrait", 2160, 3840]];
// The design's figures (KELW-028), printed next to the measured ones.
const DESIGN_FPM = { gibbous: { landscape: 1.22, portrait: 1.0 }, eclipse: { landscape: 1.29, portrait: 1.0 } };

// --- The independent path -----------------------------------------------------------------------

/** Pixel of an Earth-fixed point for an earthMoonCamera result (its basis and focal length). */
function project(cam, p, width, height) {
    const v = { x: p.x - cam.position.x, y: p.y - cam.position.y, z: p.z - cam.position.z };
    const depth = v.x * cam.forward.x + v.y * cam.forward.y + v.z * cam.forward.z;
    const a = (v.x * cam.right.x + v.y * cam.right.y + v.z * cam.right.z) / depth;
    const b = (v.x * cam.up.x + v.y * cam.up.y + v.z * cam.up.z) / depth;
    return { x: width / 2 + a * cam.focal, y: height / 2 - b * cam.focal };
}

/** The view's image speed without the stars, from earthMoonCamera: device pixels per simulated second. */
function speedFromCamera(t, width, height) {
    const a = EM.earthMoonCamera(t, width, height), b = EM.earthMoonCamera(t + STEP, width, height);
    const r = Math.hypot(a.position.x, a.position.y, a.position.z);
    const surface = { x: a.position.x / r, y: a.position.y / r, z: a.position.z / r };
    const dist = (p, q) => Math.hypot(q.x - p.x, q.y - p.y);
    const earth = dist(project(a, surface, width, height), project(b, surface, width, height));
    const moon = dist(project(a, moonPositionEarthFixed(t), width, height), project(b, moonPositionEarthFixed(t + STEP), width, height));
    return Math.max(earth, moon) / (STEP / 1000);
}

function intervalAt(t, width, height, extra) {
    return pacing.earthMoonIntervalMs(Object.assign({
        timeMs: t, camera: EM.earthMoonParams(t, width, height), cameraLater: EM.earthMoonParams(t + STEP, width, height),
        pixelWidth: width, pixelHeight: height, maxFps: 30, maxIntervalMs: 600000,
    }, extra || {}));
}

// --- Rates ---------------------------------------------------------------------------------------

test("the interval at a gibbous Moon and at a total lunar eclipse follows the view's image speed", () => {
    for (const [label, t] of [["gibbous", GIBBOUS], ["eclipse", ECLIPSE]]) {
        for (const [name, width, height] of ORIENTATIONS) {
            const speed = speedFromCamera(t, width, height);
            const module = pacing.earthMoonPxPerSec({
                timeMs: t, camera: EM.earthMoonParams(t, width, height), cameraLater: EM.earthMoonParams(t + STEP, width, height),
                pixelWidth: width, pixelHeight: height,
            });
            assert.ok(relDiff(module, speed) < 1e-6, `${label} ${name}: ${module} vs ${speed}`);
            const ms = intervalAt(t, width, height);
            assert.ok(relDiff(ms, 1000 / speed) < 1e-6, `${label} ${name}: interval ${ms}`);
            const capped = intervalAt(t, width, height, { maxIntervalMs: pacing.DEFAULT_MAX_INTERVAL_MS });
            console.log(`# ${label} ${name} ${width}×${height}: ${speed.toFixed(4)} px/s, interval ${(ms / 1000).toFixed(1)} s, `
                + `${pacing.framesPerMinute(ms).toFixed(2)} fpm; with the default 60 s cap ${pacing.framesPerMinute(capped).toFixed(2)} fpm `
                + `(design ${DESIGN_FPM[label][name].toFixed(2)})`);
        }
    }
});

test("the fastest image speed over a month stays within the measured bound", () => {
    const g = Date.UTC(2025, 2, 14, 6, 58, 42);
    for (const [name, width, height] of ORIENTATIONS) {
        let fastest = 0;
        for (let t = g - 14.8 * DAY; t <= g + 14.8 * DAY; t += HOUR) {
            fastest = Math.max(fastest, pacing.earthMoonPxPerSec({
                timeMs: t, camera: EM.earthMoonParams(t, width, height), cameraLater: EM.earthMoonParams(t + STEP, width, height),
                pixelWidth: width, pixelHeight: height,
            }));
        }
        console.log(`# month ${name}: fastest ${fastest.toFixed(5)} px/s, ${(fastest * 60).toFixed(2)} fpm (design ≤ 0.023 px/s at 3840×2160)`);
        assert.ok(fastest <= MONTH_MAX_PX_PER_SEC[name], `${name}: ${fastest}`);
    }
});

test("the stars' term raises the rate while dark; the scheduler's rule leaves it off by day", () => {
    for (const [name, width, height] of ORIENTATIONS) {
        const camera = EM.earthMoonParams(CRESCENT, width, height);
        assert.ok(pacing.skyEntersPacing(exposureAt(camera.lat, camera.lon, CRESCENT).dark), "the crescent's camera is dark");
        const without = intervalAt(CRESCENT, width, height);
        const withStars = intervalAt(CRESCENT, width, height, { skyTerm: true });
        assert.ok(withStars < without, `${name}: ${withStars} ≥ ${without}`);
        const stars = pacing.skyPxPerSecBetween({
            camera: camera, cameraLater: EM.earthMoonParams(CRESCENT + STEP, width, height), stepMs: STEP, pixelWidth: width, pixelHeight: height,
        });
        assert.ok(relDiff(withStars, 1000 / stars) < 1e-12);
        console.log(`# crescent ${name}: stars ${stars.toFixed(3)} px/s, ${pacing.framesPerMinute(withStars).toFixed(2)} fpm with the stars, `
            + `${pacing.framesPerMinute(without).toFixed(2)} fpm without (design: stars 0.075–0.352 px/s, up to 21.11 fpm)`);
        const day = EM.earthMoonParams(GIBBOUS, width, height);
        assert.equal(pacing.skyEntersPacing(exposureAt(day.lat, day.lon, GIBBOUS).dark), false, "the gibbous camera is by day");
    }
});

test("the sky speed between two equal cameras is the sky section's", () => {
    for (const camera of [Object.assign({ lat: 50, lon: 14 }, VIEWS.horizon), Object.assign({ lat: -30, lon: 100 }, VIEWS.wholeEarth)]) {
        for (const [width, height] of [[3840, 2160], [2160, 3840]]) {
            const between = pacing.skyPxPerSecBetween({ camera, cameraLater: camera, stepMs: 1, pixelWidth: width, pixelHeight: height });
            const analytic = pacing.skyPxPerRad({ camera, pixelWidth: width, pixelHeight: height }) * pacing.GMST_DEG_PER_SEC * DEG;
            assert.ok(relDiff(between, analytic) < 1e-6, `${between} vs ${analytic}`);
        }
    }
});

// --- Clock, clamps, inputs ----------------------------------------------------------------------

test("frozen clock, time scale, clamps and input checks", () => {
    assert.equal(intervalAt(GIBBOUS, 3840, 2160, { timeScale: 0 }), 600000);
    const base = intervalAt(GIBBOUS, 3840, 2160);
    assert.ok(relDiff(intervalAt(GIBBOUS, 3840, 2160, { timeScale: 100 }), base / 100) < 1e-12);
    assert.ok(relDiff(intervalAt(GIBBOUS, 3840, 2160, { timeScale: -100 }), base / 100) < 1e-12);
    assert.equal(intervalAt(GIBBOUS, 3840, 2160, { timeScale: 1e9 }), 1000 / 30);
    assert.equal(intervalAt(GIBBOUS, 3840, 2160, { maxIntervalMs: 10000 }), 10000);
    const ok = { timeMs: GIBBOUS, camera: EM.earthMoonParams(GIBBOUS, 1920, 1080), cameraLater: EM.earthMoonParams(GIBBOUS + STEP, 1920, 1080),
        pixelWidth: 1920, pixelHeight: 1080, maxFps: 30, maxIntervalMs: 60000 };
    const bad = (over) => () => pacing.earthMoonIntervalMs(Object.assign({}, ok, over));
    assert.doesNotThrow(bad({}));
    assert.throws(bad({ timeMs: NaN }), TypeError);
    assert.throws(bad({ camera: null }), TypeError);
    assert.throws(bad({ cameraLater: Object.assign({}, ok.camera, { zoom: NaN }) }), TypeError);
    assert.throws(bad({ pixelWidth: 0 }), RangeError);
    assert.throws(bad({ maxFps: 0 }), RangeError);
    assert.throws(bad({ skyTerm: "yes" }), TypeError);
    assert.throws(bad({ rule: { thresholdPx: 1 } }), TypeError);
    assert.throws(() => pacing.skyPxPerSecBetween({ camera: ok.camera, stepMs: 1000, pixelWidth: 10, pixelHeight: 10 }), TypeError);
    assert.deepEqual(pacing.EARTH_MOON_PACING, { thresholdPx: 1, stepMs: 60000 });
    assert.ok(Object.isFrozen(pacing.EARTH_MOON_PACING));
});

test("no function of the section reads the clock", () => {
    const run = () => [intervalAt(GIBBOUS, 3840, 2160), intervalAt(CRESCENT, 2160, 3840, { skyTerm: true })];
    const expected = run();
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
    try {
        globalThis.Date = ClocklessDate;
        RealDate.now = ClocklessDate.now;
        assert.deepEqual(run(), expected);
    } finally {
        globalThis.Date = RealDate;
        RealDate.now = realNow;
    }
});
