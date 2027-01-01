// SPDX-License-Identifier: MIT
// Checks of package/contents/ui/pacing.mjs: the one-device-pixel redraw rule per motion
// mode, equal pacing of landscape and portrait frames, the frame-rate cap, the maximum
// interval, pitch and zoom handling, time warp, the wall-clock motion modes and the pause
// predicate. Expected values are derived here from first principles: the globe radius is
// zoom × half of the shorter side (camera.mjs) and a point on the globe moves
// radius × angular speed (radians) pixels per second.
import { test } from "node:test";
import assert from "node:assert/strict";

import * as pacing from "../../package/contents/ui/pacing.mjs";
import { VIEWS } from "../../package/contents/ui/camera.mjs";
import { subsolarOfDate } from "../../package/contents/ui/astronomy.mjs";

const DEG = Math.PI / 180;
const WHOLE = VIEWS.wholeEarth;

const RESOLUTIONS = [
    { name: "1920×1080", w: 1920, h: 1080 },
    { name: "2560×1440", w: 2560, h: 1440 },
    { name: "3840×2160", w: 3840, h: 2160 },
    { name: "2160×3840", w: 2160, h: 3840 },
];

// Degrees per second of each motion mode at the defaults, from their definitions.
const DEG_PER_SEC = {
    orbit: 0.4, // upstream's default orbit speed
    sun: 360 / 86164, // one sidereal day
    fixed: 360 / 86400, // one solar day
};

function defaults(extra) {
    return Object.assign({
        motion: "fixed",
        speed: pacing.DEFAULT_ORBIT_SPEED,
        zoom: WHOLE.zoom,
        pitch: WHOLE.pitch,
        pixelWidth: 1920,
        pixelHeight: 1080,
        maxFps: pacing.DEFAULT_MAX_FPS,
        maxIntervalMs: pacing.DEFAULT_MAX_INTERVAL_MS,
    }, extra);
}

function relClose(actual, expected, rel, message) {
    assert.ok(Math.abs(actual - expected) <= rel * Math.abs(expected),
        `${message}: ${actual} not within ${rel * 100} % of ${expected}`);
}

test("defaults: fixed motion, 30 fps, 60 s maximum interval, upstream's orbit speed and sun offset", () => {
    assert.equal(pacing.DEFAULT_MOTION, "fixed");
    assert.equal(pacing.DEFAULT_MAX_FPS, 30);
    assert.equal(pacing.DEFAULT_MAX_INTERVAL_MS, 60000);
    assert.equal(pacing.DEFAULT_ORBIT_SPEED, 0.4);
    assert.equal(pacing.DEFAULT_SUN_OFFSET, -55);
    assert.deepEqual([...pacing.MOTIONS], ["orbit", "fixed", "sun"]);
});

test("the Whole Earth view used here is upstream's (zoom 0.62, pitch 0)", () => {
    assert.equal(WHOLE.zoom, 0.62);
    assert.equal(WHOLE.pitch, 0);
});

for (const res of RESOLUTIONS) {
    for (const motion of ["orbit", "sun", "fixed"]) {
        test(`one-pixel rule: ${motion} at ${res.name} (Whole Earth)`, () => {
            const radius = WHOLE.zoom * Math.min(res.w, res.h) / 2;
            const expectedMs = 1000 / (DEG_PER_SEC[motion] * DEG * radius);
            const interval = pacing.redrawIntervalMs(defaults({ motion, pixelWidth: res.w, pixelHeight: res.h }));
            // The picture moves exactly one device pixel in one interval.
            const moved = DEG_PER_SEC[motion] * (interval / 1000) * DEG * radius;
            assert.ok(Math.abs(moved - 1) < 1e-9, `moved ${moved} px`);
            relClose(interval, expectedMs, 1e-12, "interval");
            relClose(pacing.framesPerMinute(interval), 60000 / expectedMs, 1e-3, "frames per minute");
            // Inside the bounds: neither clamp binds at the defaults.
            assert.ok(interval > 1000 / 30 && interval < 60000);
        });
    }
}

test("landscape and portrait frames of the same size pace identically", () => {
    const pairs = [[3840, 2160], [1920, 1080]];
    for (const [w, h] of pairs) {
        for (const pitch of [0, 25]) {
            const a = { zoom: WHOLE.zoom, pitch, pixelWidth: w, pixelHeight: h };
            const b = { zoom: WHOLE.zoom, pitch, pixelWidth: h, pixelHeight: w };
            assert.equal(pacing.pixelRadius(a), pacing.pixelRadius(b));
            for (const motion of pacing.MOTIONS)
                assert.equal(pacing.redrawIntervalMs(defaults(Object.assign({ motion }, a))),
                    pacing.redrawIntervalMs(defaults(Object.assign({ motion }, b))), `${motion} ${w}×${h} pitch ${pitch}`);
        }
    }
});

test("the radius follows the shorter side, not the height", () => {
    assert.equal(pacing.pixelRadius({ zoom: 1, pitch: 0, pixelWidth: 1000, pixelHeight: 3000 }), 500);
    assert.equal(pacing.pixelRadius({ zoom: 1, pitch: 0, pixelWidth: 3000, pixelHeight: 1000 }), 500);
});

test("upper bound: the interval never drops below 1000 / maxFps", () => {
    // 3 °/s at 3840×2160: 3 · π/180 · 669.6 ≈ 35 px/s, above 30 fps; 6 °/s ≈ 70 px/s, above 60 fps.
    const fast = defaults({ motion: "orbit", speed: 3, pixelWidth: 3840, pixelHeight: 2160 });
    assert.equal(pacing.redrawIntervalMs(fast), 1000 / 30);
    assert.ok(pacing.redrawIntervalMs(Object.assign({}, fast, { maxFps: 60 })) > 1000 / 60, "3 °/s stays below 60 fps");
    const faster = Object.assign({}, fast, { speed: 6 });
    assert.equal(pacing.redrawIntervalMs(faster), 1000 / 30);
    assert.equal(pacing.redrawIntervalMs(Object.assign({}, faster, { maxFps: 60 })), 1000 / 60);
    const horizon = defaults({ motion: "orbit", zoom: VIEWS.horizon.zoom, pitch: VIEWS.horizon.pitch });
    assert.equal(VIEWS.horizon.zoom, 4.2);
    assert.equal(VIEWS.horizon.pitch, 66);
    // Horizon at 1920×1080: 4.2 · 540 · (1 + 2 sin 66°) ≈ 6412 px radius, 0.4 °/s ≈ 45 px/s.
    assert.equal(pacing.redrawIntervalMs(horizon), 1000 / 30);
});

test("maximum interval: a slow or frozen picture waits at most maxIntervalMs", () => {
    const farOut = defaults({ motion: "fixed", zoom: VIEWS.farOut.zoom });
    assert.equal(VIEWS.farOut.zoom, 0.3);
    // Unclamped it would be 1000 / (360/86400 · π/180 · 0.3 · 540) ms, longer than 60 s.
    assert.ok(1000 / (360 / 86400 * DEG * 0.3 * 540) > 60000);
    assert.equal(pacing.redrawIntervalMs(farOut), 60000);
    assert.equal(pacing.redrawIntervalMs(Object.assign({}, farOut, { maxIntervalMs: 45000 })), 45000);
    assert.equal(pacing.redrawIntervalMs(defaults({ motion: "orbit", timeScale: 0 })), 60000);
    assert.equal(pacing.redrawIntervalMs(defaults({ motion: "orbit", timeScale: 0, maxIntervalMs: 300 })), 300);
    assert.equal(pacing.redrawIntervalMs(defaults({ motion: "orbit", speed: 0 })), 60000);
});

test("pitch speeds up the apparent motion by 1 + 2 sin(pitch); zoom is clamped at 12", () => {
    const base = defaults({ motion: "fixed", pixelWidth: 3840, pixelHeight: 2160 });
    const flat = pacing.redrawIntervalMs(base);
    relClose(pacing.redrawIntervalMs(Object.assign({}, base, { pitch: 30 })), flat / 2, 1e-12, "pitch 30°");
    relClose(pacing.redrawIntervalMs(Object.assign({}, base, { pitch: 90 })), flat / 3, 1e-12, "pitch 90°");
    assert.equal(pacing.pixelRadius({ zoom: 40, pitch: 0, pixelWidth: 100, pixelHeight: 100 }), 12 * 50);
    assert.equal(pacing.redrawIntervalMs(defaults({ zoom: 40 })), pacing.redrawIntervalMs(defaults({ zoom: 12 })));
});

test("time warp divides an unclamped interval by the warp factor", () => {
    const base = defaults({ motion: "fixed" });
    const real = pacing.redrawIntervalMs(base);
    for (const k of [2, 10, 400])
        relClose(pacing.redrawIntervalMs(Object.assign({}, base, { timeScale: k })), real / k, 1e-12, `timeScale ${k}`);
});

test("orbit longitude is a function of the instant, not of the steps taken", () => {
    const o = { motion: "orbit", placeLon: 10, orbitOriginMs: 1_700_000_000_000, orbitBaseLon: 10, speed: 0.4, subsolarLon: 0, sunOffset: -55 };
    const at = (t) => pacing.cameraLonAt(Object.assign({}, o, { timeMs: t }));
    assert.equal(at(o.orbitOriginMs), 10);
    // Evaluating at t1 first has no effect on t2.
    const t1 = o.orbitOriginMs + 12_345, t2 = o.orbitOriginMs + 3_600_000;
    at(t1);
    const direct = at(t2);
    // After one hour (for example a pause) the camera is base + speed × 3600 s, wrapped.
    const expected = ((10 + 0.4 * 3600) % 360 + 540) % 360 - 180;
    assert.ok(Math.abs(direct - expected) < 1e-9, `${direct} vs ${expected}`);
    assert.ok(Math.abs(at(o.orbitOriginMs + 10_000) - 14) < 1e-9, "east-positive");
    assert.ok(Math.abs(pacing.cameraLonAt(Object.assign({}, o, { speed: -0.4, timeMs: o.orbitOriginMs + 10_000 })) - 6) < 1e-9, "negative speed moves west");
    // Wrap at ±180°.
    const wrapped = pacing.cameraLonAt(Object.assign({}, o, { orbitBaseLon: 179, timeMs: o.orbitOriginMs + 5000 }));
    assert.ok(Math.abs(wrapped - -179) < 1e-9, `${wrapped}`);
    assert.ok(wrapped >= -180 && wrapped < 180);
});

test("fixed stays above the place; sun follows the sub-solar point with the offset", () => {
    const t = Date.UTC(2024, 2, 20, 12, 0, 0);
    const sun = subsolarOfDate(t);
    const common = { placeLon: 10, timeMs: t, orbitOriginMs: 0, orbitBaseLon: 0, speed: 0.4, subsolarLon: sun.lon, sunOffset: -55 };
    assert.equal(pacing.cameraLonAt(Object.assign({ motion: "fixed" }, common)), 10);
    assert.equal(pacing.cameraLonAt(Object.assign({ motion: "fixed" }, common, { placeLon: 190 })), -170);
    const lon = pacing.cameraLonAt(Object.assign({ motion: "sun" }, common));
    const expected = ((sun.lon - 55) % 360 + 540) % 360 - 180;
    assert.ok(Math.abs(lon - expected) < 1e-9);
    assert.ok(Math.abs(pacing.cameraLonAt(Object.assign({ motion: "sun" }, common, { subsolarLon: -150 })) - 155) < 1e-9);
});

test("pauseState: each signal pauses with its reason", () => {
    const none = { itemVisible: true, inWindow: true, windowHidden: false, windowMinimized: false, appSuspended: false, appHidden: false, requested: false };
    assert.deepEqual(pacing.pauseState(none), { paused: false, reasons: [] });
    const single = [
        ["itemVisible", false, "item-hidden"],
        ["inWindow", false, "no-window"],
        ["windowHidden", true, "window-hidden"],
        ["windowMinimized", true, "window-minimized"],
        ["appSuspended", true, "app-suspended"],
        ["appHidden", true, "app-hidden"],
        ["requested", true, "requested"],
    ];
    for (const [key, value, reason] of single)
        assert.deepEqual(pacing.pauseState(Object.assign({}, none, { [key]: value })), { paused: true, reasons: [reason] }, key);
    assert.deepEqual(pacing.pauseState(Object.assign({}, none, { itemVisible: false, windowMinimized: true, requested: true })),
        { paused: true, reasons: ["item-hidden", "window-minimized", "requested"] });
});

test("invalid inputs throw", () => {
    assert.throws(() => pacing.redrawIntervalMs(defaults({ motion: "spin" })), RangeError);
    assert.throws(() => pacing.redrawIntervalMs(defaults({ maxFps: 0 })), RangeError);
    assert.throws(() => pacing.redrawIntervalMs(defaults({ maxIntervalMs: -1 })), RangeError);
    assert.throws(() => pacing.redrawIntervalMs(defaults({ pixelWidth: 0 })), RangeError);
    assert.throws(() => pacing.redrawIntervalMs(defaults({ pixelHeight: -5 })), RangeError);
    assert.throws(() => pacing.redrawIntervalMs(defaults({ zoom: NaN })), TypeError);
    assert.throws(() => pacing.redrawIntervalMs(defaults({ timeScale: Infinity })), TypeError);
    assert.throws(() => pacing.redrawIntervalMs(defaults({ motion: "orbit", speed: undefined })), TypeError);
    assert.throws(() => pacing.framesPerMinute(0), RangeError);
    assert.throws(() => pacing.cameraLonAt({ motion: "orbit", timeMs: NaN, orbitOriginMs: 0, orbitBaseLon: 0, speed: 1 }), TypeError);
    assert.throws(() => pacing.cameraLonAt({ motion: "nope", placeLon: 0 }), RangeError);
});

test("computed table: interval and frames per minute per motion mode and resolution", () => {
    // Printed for docs/pacing.md; each row is checked against the one-pixel rule above.
    for (const res of RESOLUTIONS) {
        const cells = ["orbit", "fixed", "sun"].map((motion) => {
            const ms = pacing.redrawIntervalMs(defaults({ motion, pixelWidth: res.w, pixelHeight: res.h }));
            return `${motion} ${ms.toFixed(1)} ms ${pacing.framesPerMinute(ms).toFixed(3)} fpm`;
        });
        console.log(`pacing ${res.name}: ${cells.join(" | ")}`);
    }
});

// --- Minute boundaries (the info line) ------------------------------------------------

test("minuteFloor and msToNextMinute at, just before and just after a boundary, also before 1970", () => {
    const b = Date.UTC(2026, 2, 20, 14, 6, 0);
    assert.equal(pacing.MINUTE_MS, 60000);
    assert.equal(pacing.minuteFloor(b), b);
    assert.equal(pacing.minuteFloor(b - 1), b - 60000);
    assert.equal(pacing.minuteFloor(b + 1), b);
    assert.equal(pacing.minuteFloor(b + 59999), b);
    assert.equal(pacing.msToNextMinute(b), 60000, "at a boundary the next one is a full minute away");
    assert.equal(pacing.msToNextMinute(b - 1), 1);
    assert.equal(pacing.msToNextMinute(b + 1), 59999);
    assert.equal(pacing.msToNextMinute(b - 0.25), 0.25);
    // Negative epoch values: floor towards −∞, so the minute starts at or before the instant.
    assert.equal(pacing.minuteFloor(-1), -60000);
    assert.equal(pacing.minuteFloor(-60000), -60000);
    assert.equal(pacing.minuteFloor(-60001), -120000);
    assert.equal(pacing.msToNextMinute(-1), 1);
    assert.equal(pacing.msToNextMinute(-60000), 60000);
    assert.equal(pacing.msToNextMinute(-90000), 30000);
    assert.throws(() => pacing.minuteFloor(NaN), TypeError);
    assert.throws(() => pacing.msToNextMinute(Infinity), TypeError);
});

// Updates in each simulated minute when every boundary forces an update and the timer is
// re-armed with min(interval, time to the next boundary), simulated arming by arming.
function simulatedUpdatesPerMinute(intervalMs, minutes, startOffsetMs) {
    const start = 1774015500000 + startOffsetMs; // an arbitrary instant, not on a boundary
    const counts = new Map();
    let t = start;
    const end = Math.floor(start / 60000) * 60000 + (minutes + 1) * 60000;
    while (t < end) {
        const minute = Math.floor(t / 60000);
        counts.set(minute, (counts.get(minute) || 0) + 1);
        const toBoundary = (minute + 1) * 60000 - t;
        t += Math.min(intervalMs, toBoundary);
    }
    // Whole minutes only: drop the partial first one.
    const first = Math.floor(start / 60000);
    counts.delete(first);
    return [...counts.values()];
}

test("framesPerMinuteWithMinuteTicks equals a simulation of the arming over 10 minutes", () => {
    for (const interval of [20540, 30800, 41070, 60000, 213.9, 90000]) {
        const expected = pacing.framesPerMinuteWithMinuteTicks(interval);
        for (const offset of [0, 1234.5, 59999]) {
            const counts = simulatedUpdatesPerMinute(interval, 10, offset);
            assert.ok(counts.length >= 10, "10 whole minutes simulated");
            for (const c of counts)
                assert.equal(c, expected, `interval ${interval} ms, offset ${offset}: ${counts.join(",")}`);
        }
    }
    assert.equal(pacing.framesPerMinuteWithMinuteTicks(20540), 3);
    assert.equal(pacing.framesPerMinuteWithMinuteTicks(60000), 1);
    assert.equal(pacing.framesPerMinuteWithMinuteTicks(90000), 1);
    assert.throws(() => pacing.framesPerMinuteWithMinuteTicks(0), RangeError);
});

test("earlyFiringWaitMs waits again only for what an early timer leaves, and updates otherwise", () => {
    const wait = (remainingMs, armedMs) => pacing.earlyFiringWaitMs({ remainingMs, armedMs });
    for (const reached of [0, -0.5, -1000, -3 * 86400000])
        assert.equal(wait(reached, 20000), 0, `${reached} ms: the boundary is reached`);
    // Rounded up, plus 1 ms so that the clock has passed the boundary.
    assert.equal(wait(0.25, 20000), 2);
    assert.equal(wait(30, 20000), 31);
    assert.equal(wait(30.5, 20000), 32);
    // The limit: 5 % of the wait, at least 50 ms and at most 1000 ms.
    for (const [armedMs, limit] of [[1, 50], [200, 50], [1000, 50], [1500, 75], [10000, 500], [20000, 1000], [60000, 1000]]) {
        assert.equal(wait(limit - 0.5, armedMs), limit + 1, `armed ${armedMs} ms, just inside`);
        assert.equal(wait(limit + 0.5, armedMs), 0, `armed ${armedMs} ms, just above`);
    }
    // A clock that was set back.
    for (const armedMs of [1500, 20000, 60000]) {
        assert.equal(wait(600000, armedMs), 0);
        assert.equal(wait(3 * 86400000, armedMs), 0);
    }
    for (const bad of [NaN, Infinity, undefined, "30"]) {
        assert.throws(() => wait(bad, 20000), TypeError);
        assert.throws(() => wait(30, bad), TypeError);
    }
    assert.throws(() => wait(30, 0), RangeError);
});

test("a timer of 20 s that fires 1 s early waits once more and ends within a few milliseconds", () => {
    const again = pacing.earlyFiringWaitMs({ remainingMs: 1000, armedMs: 20000 });
    assert.equal(again, 1001);
    assert.equal(pacing.earlyFiringWaitMs({ remainingMs: 1000 - again, armedMs: again }), 0, "on time, the update is made");
    // A wait of this length may itself end 5 % early; what is left is still waited for.
    const left = 1000 - again * 0.95;
    assert.equal(pacing.earlyFiringWaitMs({ remainingMs: left, armedMs: again }), Math.ceil(left) + 1);
});
