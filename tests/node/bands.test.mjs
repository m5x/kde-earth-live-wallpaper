// SPDX-License-Identifier: MIT
//
// The band animation of Jupiter and Saturn (package/contents/ui/pacing.mjs, the band term): the
// phase at fixed instants, the band term's interval against an independent computation from
// bodylook.mjs flow.maxRadPerCycle, its absence for every other body and with the switch off, its
// clamps, no clock read; and sky.mjs exposureAt with the light-time option. The report lines
// ("bands ...") are the table of docs/pacing.md "Band term".
import { test } from "node:test";
import assert from "node:assert/strict";

import * as pacing from "../../package/contents/ui/pacing.mjs";
import * as sky from "../../package/contents/ui/sky.mjs";
import * as bodylook from "../../package/contents/ui/bodylook.mjs";
import { BODY_IDS, bodyState, latLonToVec } from "../../package/contents/ui/astronomy.mjs";
import { VIEWS } from "../../package/contents/ui/camera.mjs";

const T0 = Date.UTC(2026, 0, 15, 12, 0, 0, 0);
const INSTANTS = [T0, T0 + 6000, T0 + 24000];
const SCREENS = [{ name: "3840x2160", w: 3840, h: 2160 }, { name: "2160x3840", w: 2160, h: 3840 }];
const MAX_FPS = 30, MAX_INTERVAL_MS = 60000;

test("the band phase at fixed instants", () => {
    const p0 = pacing.bandPhase(T0);
    // T0 is a whole number of 24 s cycles after the epoch plus (T0 mod 24000) ms.
    assert.equal(p0, (T0 % 24000) / 24000);
    assert.ok(Math.abs(pacing.bandPhase(T0 + 6000) - ((p0 + 0.25) % 1)) < 1e-12, "a quarter cycle later");
    assert.equal(pacing.bandPhase(T0 + 24000), p0, "one cycle later: the same phase");
    assert.equal(pacing.bandPhase(-6000), 0.75, "a negative instant");
    assert.equal(pacing.bandPhase(0), 0);
    assert.equal(pacing.bandPhase(-24000), 0);
    for (const t of [T0, -1, 1e15, -1e15]) {
        const p = pacing.bandPhase(t);
        assert.ok(p >= 0 && p < 1, String(t));
    }
    for (const bad of [NaN, Infinity, undefined, "1"])
        assert.throws(() => pacing.bandPhase(bad), TypeError, String(bad));
});

// The band term written out: one pixel at the flow's fastest point on a globe of the pacing radius.
function expectedBandInterval(body, zoom, pitch, w, h, timeScale = 1) {
    const flow = bodylook.bodyLook(body).flow;
    const radPerSec = flow.maxRadPerCycle / 24;
    const radius = Math.min(zoom, 12) * Math.min(w, h) / 2 * (1 + 2 * Math.sin(pitch * Math.PI / 180));
    return Math.min(MAX_INTERVAL_MS, Math.max(1000 / MAX_FPS, 1000 / (radPerSec * radius * Math.abs(timeScale))));
}

test("the band term for Jupiter and Saturn (report for docs/pacing.md)", () => {
    for (const body of ["jupiter", "saturn"]) {
        assert.equal(pacing.bandRadPerSec(body), bodylook.bodyLook(body).flow.maxRadPerCycle * 1000 / bodylook.BAND_CYCLE_MS);
        for (const screen of SCREENS) {
            const cells = [];
            for (const viewId of ["wholeEarth", "closeUp", "farOut"]) {
                const view = VIEWS[viewId];
                const zoom = view.zoom * bodylook.fit(body);
                for (const t of INSTANTS) {
                    // The band term does not depend on the instant.
                    const ms = pacing.bandIntervalMs({ body: body, bandAnimation: true, zoom: zoom, pitch: view.pitch,
                        pixelWidth: screen.w, pixelHeight: screen.h, maxFps: MAX_FPS, maxIntervalMs: MAX_INTERVAL_MS, timeMs: t });
                    assert.ok(Math.abs(ms - expectedBandInterval(body, zoom, view.pitch, screen.w, screen.h)) < 1e-9, body + " " + viewId);
                }
                const ms = pacing.bandIntervalMs({ body: body, bandAnimation: true, zoom: zoom, pitch: view.pitch,
                    pixelWidth: screen.w, pixelHeight: screen.h, maxFps: MAX_FPS, maxIntervalMs: MAX_INTERVAL_MS });
                const off = pacing.redrawIntervalMs({ motion: "fixed", speed: 0, zoom: zoom, pitch: view.pitch, pixelWidth: screen.w,
                    pixelHeight: screen.h, maxFps: MAX_FPS, maxIntervalMs: MAX_INTERVAL_MS, body: body, timeMs: T0 });
                cells.push(viewId + " " + pacing.framesPerMinute(Math.min(ms, off)).toFixed(1) + " (off " + pacing.framesPerMinute(off).toFixed(1) + ")");
            }
            console.log("bands " + screen.name + " " + body + " fixed, frames per minute with the bands on: " + cells.join(" | "));
        }
    }
});

test("no band term for other bodies, with the switch off or with a frozen clock", () => {
    const args = { zoom: 0.62, pitch: 0, pixelWidth: 3840, pixelHeight: 2160, maxFps: MAX_FPS, maxIntervalMs: MAX_INTERVAL_MS };
    for (const body of ["earth"].concat(BODY_IDS)) {
        const on = body === "jupiter" || body === "saturn";
        assert.equal(pacing.bandRadPerSec(body) > 0, on, body);
        const ms = pacing.bandIntervalMs(Object.assign({ body: body, bandAnimation: true }, args));
        assert.equal(Number.isFinite(ms), on, body);
        assert.equal(pacing.bandIntervalMs(Object.assign({ body: body, bandAnimation: false }, args)), Infinity, body + " off");
    }
    assert.equal(pacing.bandIntervalMs(Object.assign({ body: "jupiter", bandAnimation: true, timeScale: 0 }, args)), Infinity);
    assert.throws(() => pacing.bandIntervalMs(Object.assign({ body: "pluto", bandAnimation: true }, args)), RangeError);
    assert.throws(() => pacing.bandIntervalMs(Object.assign({ body: "jupiter", bandAnimation: "true" }, args)), TypeError);
    assert.equal(pacing.BAND_THRESHOLD_PX, 1);
});

test("the band term's clamps and time scale", () => {
    const base = { body: "jupiter", bandAnimation: true, zoom: 0.62, pitch: 0, pixelWidth: 3840, pixelHeight: 2160, maxIntervalMs: MAX_INTERVAL_MS };
    // Fast clock: the frame-rate cap.
    assert.equal(pacing.bandIntervalMs(Object.assign({ maxFps: 30, timeScale: 1000 }, base)), 1000 / 30);
    assert.equal(pacing.bandIntervalMs(Object.assign({ maxFps: 60, timeScale: -1000 }, base)), 1000 / 60);
    // Slow clock: the longest interval.
    assert.equal(pacing.bandIntervalMs(Object.assign({ maxFps: 30, timeScale: 1e-6 }, base)), MAX_INTERVAL_MS);
    // Between them: inversely proportional to |timeScale|.
    const one = pacing.bandIntervalMs(Object.assign({ maxFps: 30 }, base));
    assert.ok(Math.abs(pacing.bandIntervalMs(Object.assign({ maxFps: 30, timeScale: -2 }, base)) - one / 2) < 1e-9);
    assert.ok(Math.abs(one - expectedBandInterval("jupiter", 0.62, 0, 3840, 2160)) < 1e-9);
});

test("exposureAt with the light-time option uses the light-time Sun", () => {
    for (const t of INSTANTS) {
        for (const body of BODY_IDS) {
            const light = bodyState(body, t, { lightTime: true }).sun;
            assert.deepEqual(sky.exposureAt(-20, -47, t, body, true), sky.exposure(latLonToVec(-20, -47), latLonToVec(light.lat, light.lon)), body);
            const geometric = bodyState(body, t).sun;
            assert.deepEqual(sky.exposureAt(-20, -47, t, body, false), sky.exposure(latLonToVec(-20, -47), latLonToVec(geometric.lat, geometric.lon)));
            assert.deepEqual(sky.exposureAt(-20, -47, t, body), sky.exposureAt(-20, -47, t, body, false));
        }
        assert.deepEqual(sky.exposureAt(28, 10, t, "earth", true), sky.exposureAt(28, 10, t), "the Earth ignores the option");
    }
    assert.throws(() => sky.exposureAt(0, 0, T0, "mars", "yes"), TypeError);
});

test("no clock read", () => {
    const run = () => [
        pacing.bandPhase(T0),
        pacing.bandRadPerSec("saturn"),
        pacing.bandIntervalMs({ body: "jupiter", bandAnimation: true, zoom: 1, pitch: 0, pixelWidth: 3840, pixelHeight: 2160,
            maxFps: 30, maxIntervalMs: 60000 }),
        pacing.subEarthLonRateDegPerSec("saturn", T0),
        pacing.motionDegPerSec({ motion: "fromEarth", speed: 0, body: "jupiter", timeMs: T0 }),
        sky.exposureAt(10, 20, T0, "saturn", true),
        bodylook.bodyStateForMotion("jupiter", "fromEarth", T0),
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
