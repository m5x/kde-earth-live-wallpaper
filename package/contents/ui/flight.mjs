// SPDX-License-Identifier: MIT
//
// Camera flights for Earth Live: when the camera's target changes (view, fine-tuning, place,
// motion), the shown camera approaches the new target exponentially instead of jumping. Every
// function is pure: no clock reads, no state. RedrawScheduler.qml is the only caller in the
// package; it reads the clock and passes the elapsed time in. See docs/camera.md.
//
// Ported from Earth Now (https://github.com/Hensobo/earth-now, commit
// 3688d667ab5c31df7db08966ccb49c839b381006): updateCamera and settling in web/index.html.
// Copyright (c) 2026 Henning Sobota, MIT License. The full licence text is in the
// repository's LICENSE file.
//
// Deliberate deviation from upstream (docs/camera.md): upstream steps the shown camera
// towards the target every frame, cam += (target − cam) · (1 − exp(−dt · 1.6)). Here the
// offset between the shown camera and the target decays in closed form,
// offset(t) = offset(0) · exp(−1.6 · t), with t the wall-clock time since the flight started.
// For a constant target both are equal at the same summed time; a flight therefore depends
// only on the clock, not on how many frames were drawn. A moving target (orbit, sun) keeps its
// own wall-clock motion while the offset decays, so there is no steady orbit lag and the
// longitude settles at the same threshold in every motion mode.
//
// The file is an ECMAScript module that Node imports natively and QML imports with
// `import "flight.mjs" as Flight`. No top-level await, no `import.meta`.

import { wrap180 } from "./pacing.mjs";

/** Rate of the exponential approach, per second (upstream's 1.6). */
export const RATE_PER_SECOND = 1.6;
/** The flown camera keys (shiftX/shiftY are upstream's x/y). */
export const KEYS = Object.freeze(["lat", "lon", "zoom", "pitch", "heading", "tilt", "fov", "shiftX", "shiftY"]);
/** Settling thresholds per key (upstream's settling): zoom 0.002, every other key 0.02. */
export const THRESHOLDS = Object.freeze({
    lat: 0.02, lon: 0.02, zoom: 0.002, pitch: 0.02, heading: 0.02, tilt: 0.02, fov: 0.02, shiftX: 0.02, shiftY: 0.02,
});

/**
 * Per-key offset of the shown camera from the target, shown − target. Longitude takes the
 * shortest way, wrap180(shown.lon − target.lon) (upstream's lonErr); every other key,
 * heading included, is linear as upstream's.
 */
export function flightOffsets(shown, target) {
    const offsets = {};
    for (const key of KEYS)
        offsets[key] = key === "lon" ? wrap180(shown.lon - target.lon) : shown[key] - target[key];
    return offsets;
}

/**
 * Seconds until every offset is within its threshold: the largest
 * ln(|offset| / threshold) / RATE_PER_SECOND over the keys whose offset exceeds its
 * threshold; 0 when none does (no flight).
 */
export function settleSeconds(offsets) {
    let seconds = 0;
    for (const key of KEYS) {
        const size = Math.abs(offsets[key]);
        if (size > THRESHOLDS[key])
            seconds = Math.max(seconds, Math.log(size / THRESHOLDS[key]) / RATE_PER_SECOND);
    }
    return seconds;
}

/**
 * The camera shown elapsedSeconds into a flight: target + offset · exp(−RATE · elapsed) per
 * key, longitude wrapped into [−180, 180); exactly the target once elapsed ≥ settleSec.
 * The result carries the KEYS only.
 */
export function flightCamera(target, offsets, elapsedSeconds, settleSec) {
    const camera = {};
    if (!(elapsedSeconds < settleSec)) {
        for (const key of KEYS)
            camera[key] = target[key];
        return camera;
    }
    const decay = Math.exp(-RATE_PER_SECOND * Math.max(0, elapsedSeconds));
    for (const key of KEYS)
        camera[key] = target[key] + offsets[key] * decay;
    camera.lon = wrap180(camera.lon);
    return camera;
}
