// SPDX-License-Identifier: MIT
// Checks of the eclipse section of package/contents/ui/pacing.mjs: the term is Infinity outside
// an eclipse and with the shadow out of frame; during the total solar eclipse of 2024-04-08 its
// speed is at least the speed of NASA's published central line projected into the frame; the
// clamps, the time scale and a frozen clock; the camera's motion; input handling; no clock read.
//
// Independent data: the central line of tests/node/fixtures/solar-eclipses.json (NASA Eclipse
// Web Site, "Eclipse Predictions by Fred Espenak, NASA's GSFC"), projected with camera.mjs.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

import * as pacing from "../../package/contents/ui/pacing.mjs";
import * as shadow from "../../package/contents/ui/shadow.mjs";
import { VIEWS, latLonToScreen, projectToScreen } from "../../package/contents/ui/camera.mjs";
import { subsolarOfDate } from "../../package/contents/ui/astronomy.mjs";

const ECLIPSES = JSON.parse(readFileSync(new URL("fixtures/solar-eclipses.json", import.meta.url), "utf8")).eclipses;
const E2024 = ECLIPSES["2024-04-08"];
const GE_MS = Date.parse(E2024.greatest.ut);
const GE = { lat: E2024.greatest.lat, lon: E2024.greatest.lon };
const VIEW_IDS = Object.keys(VIEWS);
const SIZES = [{ w: 3840, h: 2160 }, { w: 2160, h: 3840 }];
const LIMITS = { maxFps: 30, maxIntervalMs: 60000 };
const wrap180 = (a) => ((a % 360) + 540) % 360 - 180;

const cameraOf = (id, place) => Object.assign({ lat: place.lat, lon: place.lon }, VIEWS[id]);

/** The shadow's axis on the unit sphere at ms, computed here from the geometry's centres. */
function axisPoint(ms) {
    const g = shadow.shadowGeometry(ms);
    const m = g.moon, s = g.sun;
    let d = { x: m.x - s.x, y: m.y - s.y, z: m.z - s.z };
    const n = Math.hypot(d.x, d.y, d.z);
    d = { x: d.x / n, y: d.y / n, z: d.z / n };
    const b = m.x * d.x + m.y * d.y + m.z * d.z, c = m.x * m.x + m.y * m.y + m.z * m.z - 1;
    const t = -b - Math.sqrt(b * b - c);
    return { x: m.x + t * d.x, y: m.y + t * d.y, z: m.z + t * d.z };
}

test("the term is Infinity at instants without an eclipse", () => {
    const instants = ["2024-03-20T12:00:00Z", "2024-05-08T03:22:00Z", "2026-03-20T14:05:00Z"].map(Date.parse)
        .concat([Date.parse(E2024.P1.ut) - 3600000, Date.parse(E2024.P4.ut) + 3600000]);
    for (const ms of instants)
        for (const id of VIEW_IDS)
            for (const size of SIZES) {
                const camera = cameraOf(id, GE);
                const args = { timeMs: ms, camera, cameraLater: camera, pixelWidth: size.w, pixelHeight: size.h };
                assert.equal(pacing.eclipsePxPerSec(args), 0);
                assert.equal(pacing.eclipseIntervalMs(Object.assign({}, args, LIMITS)), Infinity);
            }
});

test("during an eclipse the term is Infinity with the camera over the shadow's antipode", () => {
    for (const id of VIEW_IDS)
        for (const size of SIZES) {
            const camera = cameraOf(id, { lat: -GE.lat, lon: wrap180(GE.lon + 180) });
            const args = Object.assign({ timeMs: GE_MS, camera, cameraLater: camera, pixelWidth: size.w, pixelHeight: size.h }, LIMITS);
            assert.equal(pacing.eclipseIntervalMs(args), Infinity, `${id} ${size.w}×${size.h}`);
        }
});

test("at the greatest eclipse the term follows at least NASA's central line across the frame", () => {
    // The published central line at 18:16 and 18:18 UT, projected with the camera over the
    // greatest-eclipse point: its image speed in px per simulated second.
    const rows = E2024.central.filter((r) => r.ut === "2024-04-08T18:16:00Z" || r.ut === "2024-04-08T18:18:00Z");
    assert.equal(rows.length, 2);
    for (const size of SIZES) {
        const camera = cameraOf("wholeEarth", GE);
        const a = latLonToScreen(rows[0].lat, rows[0].lon, camera, size.w, size.h);
        const b = latLonToScreen(rows[1].lat, rows[1].lon, camera, size.w, size.h);
        const nasa = Math.hypot(b.x - a.x, b.y - a.y) / 120;
        const model = pacing.eclipsePxPerSec({ timeMs: GE_MS, camera, cameraLater: camera, pixelWidth: size.w, pixelHeight: size.h });
        console.log(`Whole Earth ${size.w}×${size.h}: central line ${nasa.toFixed(4)} px/s, eclipse term ${model.toFixed(4)} px/s`);
        assert.ok(model >= nasa, `${model} < ${nasa}`);
        const interval = pacing.eclipseIntervalMs({ timeMs: GE_MS, camera, cameraLater: camera, pixelWidth: size.w, pixelHeight: size.h,
            maxFps: 30, maxIntervalMs: 60000 });
        assert.ok(Math.abs(interval - 1000 / model) <= 1e-9 * interval, `interval ${interval}`);
    }
});

test("the clamps, the time scale and a frozen clock", () => {
    const camera = cameraOf("wholeEarth", GE);
    const base = { timeMs: GE_MS, camera, cameraLater: camera, pixelWidth: 3840, pixelHeight: 2160 };
    const raw = 1000 / pacing.eclipsePxPerSec(base);
    const at = (timeScale, maxFps = 30, maxIntervalMs = 60000) =>
        pacing.eclipseIntervalMs(Object.assign({ timeScale, maxFps, maxIntervalMs }, base));
    assert.ok(Math.abs(at(1) - raw) <= 1e-9 * raw);
    assert.ok(Math.abs(at(4) - raw / 4) <= 1e-9 * raw);
    assert.ok(Math.abs(at(-4) - raw / 4) <= 1e-9 * raw);
    assert.equal(at(0), Infinity);
    assert.equal(at(1e6), 1000 / 30);
    assert.equal(at(1e6, 60), 1000 / 60);
    assert.equal(at(1e-6), 60000);
    assert.equal(at(1, 30, raw / 2), raw / 2);
});

test("the camera's motion enters the term in the motions orbit and sun", () => {
    const step = pacing.ECLIPSE_PACING.stepMs;
    const fixed = cameraOf("wholeEarth", GE);
    const orbitLater = Object.assign({}, fixed, { lon: wrap180(GE.lon + pacing.DEFAULT_ORBIT_SPEED * step / 1000) });
    const sunAt = (ms) => Object.assign({}, fixed, { lon: wrap180(subsolarOfDate(ms).lon + pacing.DEFAULT_SUN_OFFSET) });
    const cases = [
        ["fixed", fixed, fixed],
        ["orbit", fixed, orbitLater],
        ["sun", sunAt(GE_MS), sunAt(GE_MS + step)],
    ];
    const speeds = {};
    for (const [name, camera, later] of cases) {
        const value = pacing.eclipsePxPerSec({ timeMs: GE_MS, camera, cameraLater: later, pixelWidth: 3840, pixelHeight: 2160 });
        // The axis point's image speed with the same two cameras: the fastest point is not slower.
        const a = projectToScreen(axisPoint(GE_MS), camera, 3840, 2160), b = projectToScreen(axisPoint(GE_MS + step), later, 3840, 2160);
        const axis = Math.hypot(b.x - a.x, b.y - a.y) / (step / 1000);
        assert.ok(value >= axis - 1e-9, `${name}: ${value} < axis ${axis}`);
        speeds[name] = value;
    }
    // The orbit turns the camera 4° in 10 s: far faster than the shadow in the fixed frame.
    assert.ok(speeds.orbit > 10 * speeds.fixed, JSON.stringify(speeds));
    assert.notEqual(speeds.sun, speeds.fixed);
    // Omitting cameraLater is a still camera.
    assert.equal(pacing.eclipsePxPerSec({ timeMs: GE_MS, camera: fixed, pixelWidth: 3840, pixelHeight: 2160 }), speeds.fixed);
});

test("invalid inputs throw", () => {
    const camera = cameraOf("wholeEarth", GE);
    const ok = { timeMs: GE_MS, camera, cameraLater: camera, pixelWidth: 3840, pixelHeight: 2160, maxFps: 30, maxIntervalMs: 60000 };
    const bad = (patch) => Object.assign({}, ok, patch);
    assert.throws(() => pacing.eclipsePxPerSec(bad({ timeMs: NaN })), TypeError);
    assert.throws(() => pacing.eclipsePxPerSec(bad({ camera: null })), TypeError);
    assert.throws(() => pacing.eclipsePxPerSec(bad({ cameraLater: { lat: 0 } })), TypeError);
    assert.throws(() => pacing.eclipsePxPerSec(bad({ pixelWidth: 0 })), RangeError);
    assert.throws(() => pacing.eclipsePxPerSec(bad({ rule: { thresholdPx: 1 } })), TypeError);
    assert.throws(() => pacing.eclipseIntervalMs(bad({ maxFps: 0 })), RangeError);
    assert.throws(() => pacing.eclipseIntervalMs(bad({ maxIntervalMs: -1 })), RangeError);
    assert.throws(() => pacing.eclipseIntervalMs(bad({ timeScale: Infinity })), TypeError);
});

test("the eclipse section reads no clock", () => {
    const camera = cameraOf("closeUp", GE);
    const args = { timeMs: GE_MS, camera, cameraLater: camera, pixelWidth: 3840, pixelHeight: 2160, maxFps: 30, maxIntervalMs: 60000 };
    const expected = [pacing.eclipsePxPerSec(args), pacing.eclipseIntervalMs(args)];
    const realNow = Date.now;
    try {
        Date.now = () => { throw new Error("the clock was read"); };
        assert.deepEqual([pacing.eclipsePxPerSec(args), pacing.eclipseIntervalMs(args)], expected);
    } finally {
        Date.now = realNow;
    }
});
