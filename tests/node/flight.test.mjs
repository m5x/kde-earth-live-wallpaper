// SPDX-License-Identifier: MIT
// Checks of package/contents/ui/flight.mjs: the closed form equals upstream's per-frame
// smoothing for a constant target, flights settle at the computed instant, longitude takes the
// shortest way, the flight duration (antipodal place change and the longest flight over the
// validated ranges of config.mjs), retargeting without a jump and a moving target.
import { test } from "node:test";
import assert from "node:assert/strict";

import * as flight from "../../package/contents/ui/flight.mjs";
import { RANGES } from "../../package/contents/ui/config.mjs";
import { wrap180 } from "../../package/contents/ui/pacing.mjs";

const KEYS = flight.KEYS;
const START = { lat: -30, lon: 170, zoom: 0.62, pitch: 0, heading: 0, tilt: 18, fov: 30, shiftX: 0, shiftY: 0 };
const TARGET = { lat: 50, lon: -100, zoom: 4.2, pitch: 66, heading: 20, tilt: 0, fov: 50, shiftX: 0.55, shiftY: -0.35 };

function camera(overrides) {
    return Object.assign({}, START, overrides);
}

test("constants are upstream's", () => {
    assert.equal(flight.RATE_PER_SECOND, 1.6);
    assert.deepEqual(flight.KEYS, ["lat", "lon", "zoom", "pitch", "heading", "tilt", "fov", "shiftX", "shiftY"]);
    for (const key of KEYS) assert.equal(flight.THRESHOLDS[key], key === "zoom" ? 0.002 : 0.02);
});

test("the closed form equals upstream's per-frame iteration for a constant target", () => {
    for (const dt of [1 / 30, 1 / 60]) {
        // Upstream (web/index.html updateCamera): cam += (target − cam) · k with
        // k = 1 − exp(−dt · 1.6); longitude by its wrapped error.
        const cam = Object.assign({}, START);
        const k = 1 - Math.exp(-dt * 1.6);
        const offsets = flight.flightOffsets(START, TARGET);
        const settle = flight.settleSeconds(offsets);
        for (let n = 1; n <= 240; n++) {
            for (const key of KEYS.filter((key) => key !== "lon")) cam[key] += (TARGET[key] - cam[key]) * k;
            cam.lon += wrap180(TARGET.lon - cam.lon) * k;
            const t = n * dt;
            if (t >= settle) break;
            const closed = flight.flightCamera(TARGET, offsets, t, settle);
            for (const key of KEYS) {
                const diff = key === "lon" ? wrap180(closed.lon - cam.lon) : closed[key] - cam[key];
                assert.ok(Math.abs(diff) < 1e-9, `dt ${dt} frame ${n} ${key}: ${closed[key]} vs ${cam[key]}`);
            }
        }
    }
});

test("a flight settles at settleSeconds: every key within its threshold then, not just before", () => {
    const offsets = flight.flightOffsets(START, TARGET);
    const settle = flight.settleSeconds(offsets);
    const decayed = (t) => KEYS.map((key) => ({ key, size: Math.abs(offsets[key] * Math.exp(-1.6 * t)) }));
    for (const { key, size } of decayed(settle)) assert.ok(size <= flight.THRESHOLDS[key] * (1 + 1e-12), `${key}: ${size}`);
    assert.ok(decayed(settle - 0.001).some(({ key, size }) => size > flight.THRESHOLDS[key]));
    // After the settle instant the camera is exactly the target.
    assert.deepEqual(flight.flightCamera(TARGET, offsets, settle, settle), TARGET);
    assert.deepEqual(flight.flightCamera(TARGET, offsets, settle + 10, settle), TARGET);
    // Offsets within their thresholds: no flight.
    const tiny = flight.flightOffsets(camera({ lat: 0.01, zoom: 0.621 }), camera({ lat: 0 }));
    assert.equal(flight.settleSeconds(tiny), 0);
    assert.equal(flight.settleSeconds(flight.flightOffsets(START, START)), 0);
});

test("longitude takes the shortest way across the antimeridian", () => {
    const onArc = (lon) => (lon >= 170 && lon < 180) || (lon >= -180 && lon <= -170);
    for (const [from, to] of [[170, -170], [-170, 170]]) {
        const offsets = flight.flightOffsets(camera({ lon: from }), camera({ lon: to }));
        assert.equal(Math.abs(offsets.lon), 20);
        const settle = flight.settleSeconds(offsets);
        for (let t = 0; t <= settle + 0.1; t += 0.01) {
            const lon = flight.flightCamera(camera({ lon: to }), offsets, t, settle).lon;
            assert.ok(onArc(lon), `${from} → ${to} at ${t}s: ${lon}`);
        }
    }
    assert.equal(Math.abs(flight.flightOffsets(camera({ lon: 10 }), camera({ lon: 190 })).lon), 180);
    // Heading is linear, as upstream's: −170 → 170 turns 340°.
    assert.equal(flight.flightOffsets(camera({ heading: -170 }), camera({ heading: 170 })).heading, -340);
});

test("flight durations: the antipodal place change and the longest flight over the ranges", () => {
    const antipodal = flight.settleSeconds(flight.flightOffsets(camera({ lat: 0, lon: 0 }), camera({ lat: 0, lon: 180 })));
    assert.ok(Math.abs(antipodal - Math.log(180 / 0.02) / 1.6) < 1e-12);

    // The largest range / threshold ratio over the validated ranges: every camera parameter's
    // range, latitude from pole to pole and the antipodal longitude.
    const spans = { lat: RANGES.lat[1] - RANGES.lat[0], lon: 180 };
    for (const key of ["zoom", "pitch", "heading", "tilt", "fov", "shiftX", "shiftY"]) spans[key] = RANGES[key][1] - RANGES[key][0];
    let longestKey = null, longest = 0;
    for (const key of KEYS) {
        const seconds = Math.log(spans[key] / flight.THRESHOLDS[key]) / 1.6;
        if (seconds > longest) { longest = seconds; longestKey = key; }
    }
    assert.equal(longestKey, "heading");
    assert.ok(Math.abs(longest - Math.log(360 / 0.02) / 1.6) < 1e-12);
    const full = flight.settleSeconds(flight.flightOffsets(camera({ heading: -180 }), camera({ heading: 180 })));
    assert.ok(Math.abs(full - longest) < 1e-12);
    // Every parameter at once at the far end of its range is no longer than the longest key.
    const lo = { lat: -90, lon: 0, zoom: 0.15, pitch: 0, heading: -180, tilt: -60, fov: 12, shiftX: -1.5, shiftY: -1.5 };
    const hi = { lat: 90, lon: 180, zoom: 8, pitch: 85, heading: 180, tilt: 60, fov: 75, shiftX: 1.5, shiftY: 1.5 };
    assert.ok(Math.abs(flight.settleSeconds(flight.flightOffsets(lo, hi)) - longest) < 1e-12);
    console.log(`flight: antipodal place change ${(antipodal * 1000).toFixed(1)} ms = ${(antipodal * 30).toFixed(1)} frames at 30 fps; `
        + `longest (heading −180° → 180°) ${(longest * 1000).toFixed(1)} ms = ${(longest * 30).toFixed(1)} frames at 30 fps`);
});

test("retargeting mid-flight starts from the shown camera without a jump", () => {
    const first = flight.flightOffsets(START, TARGET);
    const firstSettle = flight.settleSeconds(first);
    const second = camera({ lat: 10, lon: 20, zoom: 2.2, pitch: 20, shiftY: -0.35 });
    for (const t of [0, 0.3, 1.2, firstSettle / 2]) {
        const shown = flight.flightCamera(TARGET, first, t, firstSettle);
        const offsets = flight.flightOffsets(shown, second);
        const next = flight.flightCamera(second, offsets, 0, flight.settleSeconds(offsets));
        for (const key of KEYS) {
            const diff = key === "lon" ? wrap180(next.lon - shown.lon) : next[key] - shown[key];
            assert.ok(Math.abs(diff) < 1e-9, `${key} at ${t}: ${next[key]} vs ${shown[key]}`);
        }
    }
});

test("a moving target (3°/s) is reached within 0.02° at settleSeconds", () => {
    const targetAt = (t) => camera({ lon: wrap180(100 + 3 * t) });
    const offsets = flight.flightOffsets(camera({ lon: -40 }), targetAt(0));
    const settle = flight.settleSeconds(offsets);
    const shown = flight.flightCamera(targetAt(settle * 0.999999), offsets, settle * 0.999999, settle);
    assert.ok(Math.abs(wrap180(shown.lon - targetAt(settle * 0.999999).lon)) <= 0.02 * 1.0001);
    assert.equal(flight.flightCamera(targetAt(settle), offsets, settle, settle).lon, targetAt(settle).lon);
});
