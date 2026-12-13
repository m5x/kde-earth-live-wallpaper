// SPDX-License-Identifier: MIT
//
// Frame pacing for Earth Live: where the camera looks in each motion mode, how long the
// picture can stand still before it moves one device pixel, and when the view is paused.
// Every function is pure: no clock reads, no state. RedrawScheduler.qml is the only
// caller in the package; it reads the clock and passes the instant in.
//
// Ported from Earth Now (https://github.com/Hensobo/earth-now, commit
// 3688d667ab5c31df7db08966ccb49c839b381006): desiredFps, targetLon and targetLat in the
// loop of web/index.html. Copyright (c) 2026 Henning Sobota, MIT License. The full
// licence text is in the repository's LICENSE file.
//
// Deliberate deviations from upstream (docs/pacing.md):
// - Motion is a function of the wall-clock instant (cameraLonAt), never a sum of
//   per-frame steps, so the picture is right after any pause.
// - No 0.2 fps floor: a still camera ("fixed") redraws when the terminator has moved one
//   pixel; maxIntervalMs bounds how stale the picture can get.
// - The globe radius in pixels is zoom times half of the SHORTER side, as camera.mjs
//   sizes the globe (frameGeometry), instead of upstream's innerHeight; a portrait and a
//   landscape frame of the same size pace alike.
// - The default motion is "fixed" (stay above the place); upstream's default is "orbit".
//
// The file is an ECMAScript module that Node imports natively and QML imports with
// `import "pacing.mjs" as Pacing`. It is self-contained: no imports, no top-level await,
// no `import.meta`.

// --- Constants ----------------------------------------------------------------------

const DEG = Math.PI / 180;

/** Default motion mode: stay above the place. */
export const DEFAULT_MOTION = "fixed";
/** Motion modes. */
export const MOTIONS = Object.freeze(["orbit", "fixed", "sun"]);
/** Default upper bound of the frame rate, frames per second (upstream's cfg.fps). */
export const DEFAULT_MAX_FPS = 30;
/** Upper bound of the frame rate with the "maximum quality" switch on, frames per second (upstream's fps 60). */
export const MAXIMUM_QUALITY_FPS = 60;
/** Default orbit speed, degrees of longitude per second; positive moves east (upstream's cfg.speed). */
export const DEFAULT_ORBIT_SPEED = 0.4;
/** Default camera offset in "sun" mode, degrees east of the sub-solar point (upstream's cfg.sunoff). */
export const DEFAULT_SUN_OFFSET = -55;
/** Default longest time between two redraws, milliseconds. */
export const DEFAULT_MAX_INTERVAL_MS = 60000;
/** Zoom above which the pacing radius no longer grows (upstream's Math.min(cam.zoom, 12)). */
export const MAX_EFFECTIVE_ZOOM = 12;
/** Earth's rotation against the stars, degrees per second (upstream's SIDEREAL_DEG_PER_SEC); "sun" mode. */
export const SIDEREAL_DEG_PER_SEC = 360 / 86164;
/** The terminator's speed over the surface, degrees per second (one solar day); "fixed" mode. */
export const SOLAR_DEG_PER_SEC = 360 / 86400;

// --- Helpers ------------------------------------------------------------------------

function finite(name, value) {
    if (typeof value !== "number" || !Number.isFinite(value))
        throw new TypeError(name + " must be a finite number, got " + value);
    return value;
}

function positive(name, value) {
    finite(name, value);
    if (!(value > 0))
        throw new RangeError(name + " must be greater than 0, got " + value);
    return value;
}

function checkMotion(motion) {
    if (MOTIONS.indexOf(motion) < 0)
        throw new RangeError("unknown motion " + JSON.stringify(motion) + "; expected one of " + MOTIONS.join(", "));
    return motion;
}

/** Wraps an angle into [−180, 180) degrees (upstream's wrap180). */
export function wrap180(a) {
    return ((a % 360) + 540) % 360 - 180;
}

// --- Pacing -------------------------------------------------------------------------

/**
 * Radius, in device pixels, that the pacing rule assumes for the globe: zoom (at most
 * MAX_EFFECTIVE_ZOOM) times half of the shorter side, times 1 + 2 · sin(pitch) because a
 * pitched camera sees the surface closer and faster (upstream). pixelWidth and
 * pixelHeight are the view's full size in device pixels.
 */
export function pixelRadius({ zoom, pitch, pixelWidth, pixelHeight }) {
    finite("zoom", zoom);
    finite("pitch", pitch);
    positive("pixelWidth", pixelWidth);
    positive("pixelHeight", pixelHeight);
    return Math.min(zoom, MAX_EFFECTIVE_ZOOM) * Math.min(pixelWidth, pixelHeight) / 2 * (1 + 2 * Math.sin(pitch * DEG));
}

/**
 * How fast the picture turns, degrees per second of simulated time: the orbit speed
 * (absolute) for "orbit", the sidereal rotation for "sun" (upstream), and the terminator
 * moving over the surface for "fixed".
 */
export function motionDegPerSec({ motion, speed }) {
    checkMotion(motion);
    if (motion === "orbit")
        return Math.abs(finite("speed", speed));
    return motion === "sun" ? SIDEREAL_DEG_PER_SEC : SOLAR_DEG_PER_SEC;
}

/**
 * Real milliseconds until the picture has moved one device pixel, clamped to
 * [1000 / maxFps, maxIntervalMs]. timeScale is simulated seconds per real second
 * (1 = real time, 0 = frozen clock); its sign does not matter. Unrounded.
 */
export function redrawIntervalMs({ motion, speed, zoom, pitch, pixelWidth, pixelHeight, maxFps, maxIntervalMs, timeScale = 1 }) {
    positive("maxFps", maxFps);
    positive("maxIntervalMs", maxIntervalMs);
    finite("timeScale", timeScale);
    const radius = pixelRadius({ zoom: zoom, pitch: pitch, pixelWidth: pixelWidth, pixelHeight: pixelHeight });
    const pxPerRealSec = motionDegPerSec({ motion: motion, speed: speed }) * DEG * radius * Math.abs(timeScale);
    const raw = pxPerRealSec > 0 ? 1000 / pxPerRealSec : Infinity;
    return Math.min(maxIntervalMs, Math.max(1000 / maxFps, raw));
}

/** Frames per minute of a redraw interval in milliseconds. */
export function framesPerMinute(intervalMs) {
    return 60000 / positive("intervalMs", intervalMs);
}

// --- Minute boundaries (the info line) ------------------------------------------------

/** One minute, milliseconds. */
export const MINUTE_MS = 60000;

/** The start of the minute that holds the instant t (ms since the Unix epoch), also for t < 0. */
export function minuteFloor(t) {
    return Math.floor(finite("t", t) / MINUTE_MS) * MINUTE_MS;
}

/** Milliseconds from the instant t to the next minute boundary, in (0, MINUTE_MS]. */
export function msToNextMinute(t) {
    return minuteFloor(t) + MINUTE_MS - t;
}

/**
 * Updates per minute when every minute boundary forces one update and the timer is re-armed
 * after each update with min(intervalMs, time to the next boundary): ceil(60000 / min(intervalMs,
 * 60000)): the updates restart at each boundary, so the regular rate 60000 / intervalMs is
 * rounded up to a whole number, and at least one update per minute is made.
 */
export function framesPerMinuteWithMinuteTicks(intervalMs) {
    return Math.ceil(MINUTE_MS / Math.min(positive("intervalMs", intervalMs), MINUTE_MS));
}

// --- Motion -------------------------------------------------------------------------

/**
 * Camera longitude (degrees, [−180, 180)) at the instant timeMs (ms since the Unix epoch):
 * - "orbit": orbitBaseLon + speed · (timeMs − orbitOriginMs) / 1000, a function of the
 *   instant only; positive speed moves the camera east;
 * - "fixed": the place, placeLon;
 * - "sun": subsolarLon + sunOffset.
 * The camera latitude is the place's latitude in every mode (upstream's targetLat).
 */
export function cameraLonAt({ motion, placeLon, timeMs, orbitOriginMs, orbitBaseLon, speed, subsolarLon, sunOffset }) {
    checkMotion(motion);
    if (motion === "orbit")
        return wrap180(finite("orbitBaseLon", orbitBaseLon)
            + finite("speed", speed) * (finite("timeMs", timeMs) - finite("orbitOriginMs", orbitOriginMs)) / 1000);
    if (motion === "sun")
        return wrap180(finite("subsolarLon", subsolarLon) + finite("sunOffset", sunOffset));
    return wrap180(finite("placeLon", placeLon));
}

// --- Pause --------------------------------------------------------------------------

/**
 * The pause predicate. Each true condition pauses the view and adds its reason:
 * - itemVisible false → "item-hidden" (the view or an ancestor is invisible);
 * - inWindow false → "no-window" (the view is not in a window);
 * - windowHidden → "window-hidden"; windowMinimized → "window-minimized";
 * - appSuspended → "app-suspended"; appHidden → "app-hidden";
 * - requested → "requested" (explicit request by the wrapper, tests or later code).
 * Returns { paused, reasons } with the reasons in this order.
 */
export function pauseState({ itemVisible, inWindow, windowHidden, windowMinimized, appSuspended, appHidden, requested }) {
    const reasons = [];
    if (!itemVisible) reasons.push("item-hidden");
    if (!inWindow) reasons.push("no-window");
    if (windowHidden) reasons.push("window-hidden");
    if (windowMinimized) reasons.push("window-minimized");
    if (appSuspended) reasons.push("app-suspended");
    if (appHidden) reasons.push("app-hidden");
    if (requested) reasons.push("requested");
    return { paused: reasons.length > 0, reasons: reasons };
}
