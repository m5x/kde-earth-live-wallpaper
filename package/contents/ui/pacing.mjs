// SPDX-License-Identifier: MIT
//
// Frame pacing for Earth Live: where the camera looks in each motion mode, how long the
// picture can stand still before it moves one device pixel, how fast the sky moves against
// the camera (the sky section), how fast the solar eclipse's shadow moves in the frame (the
// eclipse section), how fast the Earth & Moon view's picture moves (the Earth & Moon section), how
// fast the space station's marker moves in the frame (the ISS section), how fast the ground moves in the
// two ISS views (the section of the ISS views), and when the view is paused. With another body shown instead of the Earth (EarthView.body), the
// motion and the sky terms use that body's rotation and sub-solar point (the bodies section); with
// the Sun shown, the still camera has no motion term and the granulation's image speed enters the
// one-pixel rule (the Sun section).
// Every function is pure: no clock reads, no state. RedrawScheduler.qml is the only
// caller in the package; it reads the clock, passes the instant in and arms its timer
// with the globe interval (redrawIntervalMs) or, with the night sky on, with
// redrawIntervalWithSkyMs (with the Moon's day term while the Moon is in frame by day), and with
// the eclipse on, with the shorter of that and eclipseIntervalMs. In the Earth & Moon view it
// arms it with earthMoonIntervalMs (and the eclipse's term) instead. With an orbit of the ISS to show,
// all of that is the base interval of issMarkerIntervalMs, which it arms the timer with. In an ISS view
// it arms it with issViewIntervalMs alone.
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
// `import "pacing.mjs" as Pacing`. It imports cameraBasis, frameGeometry and projectToScreen
// from ./camera.mjs, GMST_HOURS_PER_DAY (the sky section), moonPositionEarthFixed (the Earth &
// Moon section) and BODY_IDS, bodyState and bodyRotationDegPerDay (the bodies section) from
// ./astronomy.mjs, and
// shadowGeometry and shadowContour from ./shadow.mjs (the eclipse section), and BAND_CYCLE_MS,
// bodyLook and SUN_GRANULATION from ./bodylook.mjs (the band term, the Sun section), and markerAt,
// placeShown, stationShown and issViewParams from ./iss.mjs (the ISS sections). No top-level
// await, no `import.meta`.

import { BODY_IDS, GMST_HOURS_PER_DAY, bodyRotationDegPerDay, bodyState, moonPositionEarthFixed } from "./astronomy.mjs";
import { cameraBasis, frameGeometry, projectToScreen } from "./camera.mjs";
import { BAND_CYCLE_MS, SUN_GRANULATION, bodyLook } from "./bodylook.mjs";
import { shadowGeometry, shadowContour } from "./shadow.mjs";
import { issViewParams, markerAt, placeShown, stationShown } from "./iss.mjs";

// --- Constants ----------------------------------------------------------------------

const DEG = Math.PI / 180;

/** Default motion mode: stay above the place. */
export const DEFAULT_MOTION = "fixed";
/** Motion modes of the Earth. */
export const MOTIONS = Object.freeze(["orbit", "fixed", "sun"]);
/**
 * Motion modes of another body: the Earth's and "fromEarth" (as seen from the Earth: the camera over
 * the body's sub-Earth point with the light-time; upstream's Motion.fromEarth).
 */
export const BODY_MOTIONS = Object.freeze(["orbit", "fixed", "sun", "fromEarth"]);
/**
 * Motion modes of the Sun (EarthView.body "sun"): stay above the place and orbit. Its camera-facing
 * disc has no sub-solar point to follow and no side to see "as seen from the Earth".
 */
export const SUN_MOTIONS = Object.freeze(["orbit", "fixed"]);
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

// The motion, checked against the motions of body (motionsFor), or of any body when body is
// undefined (cameraLonAt, cameraLatAt: no body argument).
function checkMotion(motion, body) {
    const motions = body === undefined ? BODY_MOTIONS : motionsFor(body);
    if (motions.indexOf(motion) < 0)
        throw new RangeError("unknown motion " + JSON.stringify(motion) + (body === undefined ? "" : " for " + body)
            + "; expected one of " + motions.join(", "));
    return motion;
}

/**
 * The motion modes of the body: MOTIONS for "earth", SUN_MOTIONS for "sun", BODY_MOTIONS for any
 * other body.
 */
export function motionsFor(body) {
    return body === "earth" ? MOTIONS : body === "sun" ? SUN_MOTIONS : BODY_MOTIONS;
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
 * moving over the surface for "fixed". With the Sun (body "sun", motions SUN_MOTIONS): the orbit
 * speed for "orbit" and 0 for "fixed" (its camera-facing disc never turns; upstream's rotation of
 * the Sun is 0), without any bodyState call. With another body (body one of astronomy.mjs BODY_IDS;
 * "earth", the default, is the above): the orbit speed for "orbit", the body's rotation
 * (|bodyRotationDegPerDay| / 86400, upstream) for "sun", for "fixed" the body's terminator
 * over its surface, |subsolarLonRateDegPerSec(body, timeMs)|, and for "fromEarth" the faster of
 * the surface passing under the camera, |subEarthLonRateDegPerSec(body, timeMs)|, and the
 * terminator moving against the camera, |d(sun.lon − earth.lon)/dt| of the light-time state
 * (fromEarthRates); timeMs is required for "fixed" and "fromEarth". "fromEarth" with the Earth is a
 * RangeError.
 */
export function motionDegPerSec({ motion, speed, body = "earth", timeMs }) {
    const other = checkBody(body) !== "earth";
    checkMotion(motion, body);
    if (motion === "orbit")
        return Math.abs(finite("speed", speed));
    if (body === "sun")
        return 0;
    if (!other)
        return motion === "sun" ? SIDEREAL_DEG_PER_SEC : SOLAR_DEG_PER_SEC;
    if (motion === "sun")
        return Math.abs(bodyRotationDegPerDay(body)) / 86400;
    if (motion === "fromEarth") {
        const rates = fromEarthRates(body, timeMs);
        return Math.max(Math.abs(rates.subEarth), Math.abs(rates.terminator));
    }
    return Math.abs(subsolarLonRateDegPerSec(body, timeMs));
}

/**
 * Real milliseconds until the picture has moved one device pixel, clamped to
 * [1000 / maxFps, maxIntervalMs]. timeScale is simulated seconds per real second
 * (1 = real time, 0 = frozen clock); its sign does not matter. body and timeMs as in
 * motionDegPerSec (timeMs is needed only for another body in "fixed"). featurePxPerSec is the
 * image speed of a feature that moves on its own, in device pixels per second of simulated time
 * (the Sun's granulation, sunGranulationPxPerSec; 0, the default, adds nothing): the faster of it
 * and the motion's image speed sets the interval, with no floor (a frozen clock waits
 * maxIntervalMs). Unrounded.
 */
export function redrawIntervalMs({ motion, speed, zoom, pitch, pixelWidth, pixelHeight, maxFps, maxIntervalMs, timeScale = 1, body = "earth", timeMs, featurePxPerSec = 0 }) {
    positive("maxFps", maxFps);
    positive("maxIntervalMs", maxIntervalMs);
    finite("timeScale", timeScale);
    finite("featurePxPerSec", featurePxPerSec);
    if (featurePxPerSec < 0)
        throw new RangeError("featurePxPerSec must not be negative, got " + featurePxPerSec);
    const radius = pixelRadius({ zoom: zoom, pitch: pitch, pixelWidth: pixelWidth, pixelHeight: pixelHeight });
    const pxPerRealSec = Math.max(motionDegPerSec({ motion: motion, speed: speed, body: body, timeMs: timeMs }) * DEG * radius,
        featurePxPerSec) * Math.abs(timeScale);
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

/**
 * How early a timer armed for a minute boundary may fire, real milliseconds: share of the wait it was
 * armed with, at least minMs and at most maxMs. Qt rounds a coarse system timer by at most 5 % of its
 * interval below 20 s and to whole seconds from 20 s. docs/pacing.md "Info line".
 */
export const EARLY_FIRING = Object.freeze({ share: 0.05, minMs: 50, maxMs: 1000 });

/**
 * What a timer armed for a minute boundary does when it fires remainingMs (real ms by the clock; 0 or
 * less once the boundary is reached) before it: the whole milliseconds to wait again, rounded up plus
 * 1 ms so that the clock has passed the boundary, or 0 to update at once. It waits again only for a
 * remainder that an early firing explains (rule, for the armedMs the timer was armed with): a longer
 * one means that the clock was set back, and waiting for it would stop the picture for that long.
 */
export function earlyFiringWaitMs({ remainingMs, armedMs, rule = EARLY_FIRING }) {
    finite("remainingMs", remainingMs);
    positive("armedMs", armedMs);
    const limit = Math.min(rule.maxMs, Math.max(rule.minMs, rule.share * armedMs));
    return remainingMs > 0 && remainingMs <= limit ? Math.ceil(remainingMs) + 1 : 0;
}

// --- Motion -------------------------------------------------------------------------

/**
 * Camera longitude (degrees, [−180, 180)) at the instant timeMs (ms since the Unix epoch):
 * - "orbit": orbitBaseLon + speed · (timeMs − orbitOriginMs) / 1000, a function of the
 *   instant only; positive speed moves the camera east;
 * - "fixed": the place, placeLon;
 * - "sun": subsolarLon + sunOffset;
 * - "fromEarth" (another body only): the body's sub-Earth longitude with the light-time,
 *   subEarthLon (bodylook.mjs bodyStateForMotion(...).earth.lon; upstream's targetLon).
 * The camera latitude is cameraLatAt's.
 */
export function cameraLonAt({ motion, placeLon, timeMs, orbitOriginMs, orbitBaseLon, speed, subsolarLon, sunOffset, subEarthLon }) {
    checkMotion(motion);
    if (motion === "orbit")
        return wrap180(finite("orbitBaseLon", orbitBaseLon)
            + finite("speed", speed) * (finite("timeMs", timeMs) - finite("orbitOriginMs", orbitOriginMs)) / 1000);
    if (motion === "sun")
        return wrap180(finite("subsolarLon", subsolarLon) + finite("sunOffset", sunOffset));
    if (motion === "fromEarth")
        return wrap180(finite("subEarthLon", subEarthLon));
    return wrap180(finite("placeLon", placeLon));
}

/**
 * Camera latitude (degrees): the body's sub-Earth latitude with the light-time, subEarthLat, in
 * "fromEarth", and the place's latitude, placeLat, in every other mode (upstream's targetLat).
 */
export function cameraLatAt({ motion, placeLat, subEarthLat }) {
    checkMotion(motion);
    return motion === "fromEarth" ? finite("subEarthLat", subEarthLat) : finite("placeLat", placeLat);
}

// --- Bodies -------------------------------------------------------------------------
// Another body shown instead of the Earth (EarthView.body): its rotation (astronomy.mjs
// bodyRotationDegPerDay) and the motion of its sub-solar point over its surface (astronomy.mjs
// bodyState). docs/pacing.md "Other bodies".

/**
 * Half the time step of subsolarLonRateDegPerSec, ms. A body-fixed longitude sampled once a day
 * aliases for Mars and the giant planets (their sub-solar point turns 350–870° a day); over one
 * hour it turns at most about 36°.
 */
export const SUBSOLAR_RATE_HALF_STEP_MS = 30 * 60000;

function checkBody(body) {
    if (body !== "earth" && body !== "sun" && (typeof body !== "string" || BODY_IDS.indexOf(body) < 0))
        throw new RangeError("unknown body " + JSON.stringify(body) + "; expected earth, sun or one of " + BODY_IDS.join(", "));
    return body;
}

/**
 * The signed rate of the body's sub-solar longitude (astronomy.mjs bodyState().sun.lon,
 * east-positive), degrees per second of simulated time, at the instant timeMs (ms since the Unix
 * epoch): the central difference over ±SUBSOLAR_RATE_HALF_STEP_MS. Negative for a body turning
 * east faster than it goes round the Sun. TypeError for a non-finite timeMs, RangeError for a body
 * outside BODY_IDS.
 */
export function subsolarLonRateDegPerSec(body, timeMs) {
    checkOtherBody(body);
    finite("timeMs", timeMs);
    const before = bodyState(body, timeMs - SUBSOLAR_RATE_HALF_STEP_MS).sun.lon;
    const after = bodyState(body, timeMs + SUBSOLAR_RATE_HALF_STEP_MS).sun.lon;
    return wrap180(after - before) / (2 * SUBSOLAR_RATE_HALF_STEP_MS / 1000);
}

function checkOtherBody(body) {
    if (typeof body !== "string" || BODY_IDS.indexOf(body) < 0)
        throw new RangeError("unknown body " + JSON.stringify(body) + "; expected one of " + BODY_IDS.join(", "));
    return body;
}

/**
 * The signed rates of the motion "fromEarth" at the instant timeMs, degrees per second of
 * simulated time, from the light-time states (astronomy.mjs bodyState with { lightTime: true }) at
 * timeMs ± SUBSOLAR_RATE_HALF_STEP_MS: subEarth, the rate of the sub-Earth longitude (the camera's
 * longitude), and terminator, the rate of the sub-solar longitude against it, d(sun.lon −
 * earth.lon)/dt. TypeError for a non-finite timeMs, RangeError for a body outside BODY_IDS.
 */
export function fromEarthRates(body, timeMs) {
    checkOtherBody(body);
    finite("timeMs", timeMs);
    const before = bodyState(body, timeMs - SUBSOLAR_RATE_HALF_STEP_MS, { lightTime: true });
    const after = bodyState(body, timeMs + SUBSOLAR_RATE_HALF_STEP_MS, { lightTime: true });
    const seconds = 2 * SUBSOLAR_RATE_HALF_STEP_MS / 1000;
    return {
        subEarth: wrap180(after.earth.lon - before.earth.lon) / seconds,
        terminator: wrap180((after.sun.lon - after.earth.lon) - (before.sun.lon - before.earth.lon)) / seconds,
    };
}

/**
 * The signed rate of the body's sub-Earth longitude with the light-time (bodyState(...,
 * { lightTime: true }).earth.lon, east-positive), degrees per second of simulated time, at the
 * instant timeMs: the central difference over ±SUBSOLAR_RATE_HALF_STEP_MS (fromEarthRates).
 */
export function subEarthLonRateDegPerSec(body, timeMs) {
    return fromEarthRates(body, timeMs).subEarth;
}

// --- Band term ----------------------------------------------------------------------
// The flow of Jupiter's and Saturn's cloud bands (EarthView.bandAnimation, shaders/body.frag): its
// phase follows the scheduler's instant, so it is a function of the simulated time like every
// other motion, and its fastest displacement enters the one-pixel rule. docs/pacing.md "Band term".

/**
 * The band term's threshold, device pixels: the fastest point of the flow may move one pixel
 * between two redraws, with no frame-rate floor (docs/decisions.md "Planets and Moon": the band
 * animation enters the one-pixel rule; there is no fixed frame-rate floor).
 */
export const BAND_THRESHOLD_PX = 1;

/**
 * The band flow's phase at the instant timeMs (ms since the Unix epoch, simulated time): in
 * [0, 1), one cycle per bodylook.mjs BAND_CYCLE_MS. The remainder is taken first, so the phase
 * keeps full precision at epoch-scale instants. TypeError for a non-finite timeMs.
 */
export function bandPhase(timeMs) {
    finite("timeMs", timeMs);
    return (((timeMs % BAND_CYCLE_MS) + BAND_CYCLE_MS) % BAND_CYCLE_MS) / BAND_CYCLE_MS;
}

/**
 * The fastest displacement of the body's band flow, radians of arc per second of simulated time
 * (bodylook.mjs flow.maxRadPerCycle over one BAND_CYCLE_MS); 0 for a body without a flow (the Earth
 * included).
 */
export function bandRadPerSec(body) {
    const look = bodyLook(checkBody(body));
    return look !== null && look.flow !== null ? look.flow.maxRadPerCycle * 1000 / BAND_CYCLE_MS : 0;
}

/**
 * The band term of the redraw interval, real milliseconds: Infinity unless bandAnimation is true
 * and the body has a band flow (Jupiter and Saturn), or with timeScale 0; otherwise the time until
 * the flow's fastest point has moved BAND_THRESHOLD_PX device pixels on a globe of pixelRadius
 * (zoom: the effective zoom, the body's fit included), clamped to [1000 / maxFps, maxIntervalMs].
 * timeScale as in redrawIntervalMs. Unrounded.
 */
export function bandIntervalMs({ body, bandAnimation, zoom, pitch, pixelWidth, pixelHeight, maxFps, maxIntervalMs, timeScale = 1 }) {
    checkBody(body);
    checkBool("bandAnimation", bandAnimation);
    positive("maxFps", maxFps);
    positive("maxIntervalMs", maxIntervalMs);
    finite("timeScale", timeScale);
    const radPerSec = bandRadPerSec(body);
    if (!bandAnimation || !(radPerSec > 0) || timeScale === 0)
        return Infinity;
    const radius = pixelRadius({ zoom: zoom, pitch: pitch, pixelWidth: pixelWidth, pixelHeight: pixelHeight });
    const raw = 1000 * BAND_THRESHOLD_PX / (radPerSec * radius * Math.abs(timeScale));
    return Math.min(maxIntervalMs, Math.max(1000 / maxFps, raw));
}

// --- The Sun ------------------------------------------------------------------------
// The Sun shown instead of the Earth (EarthView.body "sun", shaders/sun.frag): its still camera has
// no motion term ("fixed" turns nothing), and the procedural disc's granulation moves on its own;
// its phase follows the scheduler's instant (bodylook.mjs sunPhase), and its image speed enters the
// one-pixel rule through redrawIntervalMs's featurePxPerSec, with no floor. docs/pacing.md "The Sun".

/**
 * The image speed of the Sun's granulation, device pixels per second of simulated time: the first
 * noise layer shifts SUN_GRANULATION.rate noise cells per second, and the disc's centre holds
 * SUN_GRANULATION.scale cells per solar radius, so the pattern moves rate / scale solar radii per
 * second there, times the disc's radius in pixels (pixelRadius: zoom, the Sun's fit 1, and the
 * pitch factor). This is the fastest feature: the second layer moves 0.015 cells per second at
 * 2.1 times the cell density, 0.015 / 2.1 / 0.02 = 0.36 of the first in solar radii, and towards
 * the limb q = vP / μ · 60 holds more cells per radius, so the pattern moves slower on screen there.
 */
export function sunGranulationPxPerSec({ zoom, pitch, pixelWidth, pixelHeight }) {
    return SUN_GRANULATION.rate / SUN_GRANULATION.scale
        * pixelRadius({ zoom: zoom, pitch: pitch, pixelWidth: pixelWidth, pixelHeight: pixelHeight });
}

// --- Sky ----------------------------------------------------------------------------
// The sky's motion against the camera (docs/pacing.md, "Sky motion"). A star's Earth-fixed
// longitude is RA − GMST (sky.mjs), so the sky turns about the Earth's axis against the
// camera.

/** The sky's rotation against the Earth, degrees per second (the GMST rate of astronomy.mjs). */
export const GMST_DEG_PER_SEC = GMST_HOURS_PER_DAY * 15 / 86400;
/**
 * Upper bound of the Sun's motion in right ascension under astronomy.mjs subsolarOfDate,
 * degrees per second: 1.111° per day, the measured maximum rounded up (docs/pacing.md).
 */
export const SUN_RA_MAX_DEG_PER_SEC = 1.111 / 86400;

/**
 * The sky's pacing rule, the only place that holds it: the sky's motion enters the
 * one-pixel rule while dark > darkAbove (sky.mjs exposure), and then a sky point may move
 * thresholdPx device pixels between two redraws. darkAbove: -Infinity gives the strict
 * rule (always), Infinity upstream's rule (never); thresholdPx: 2 a coarser threshold.
 * Confirmed in docs/decisions.md, "Night sky"; to be confirmed by measurement on real
 * hardware.
 */
export const SKY_PACING = Object.freeze({ darkAbove: 0.01, thresholdPx: 1 });

function checkRule(rule) {
    if (rule === null || typeof rule !== "object")
        throw new TypeError("rule must be an object { darkAbove, thresholdPx }");
    if (typeof rule.darkAbove !== "number" || Number.isNaN(rule.darkAbove))
        throw new TypeError("rule.darkAbove must be a number, got " + rule.darkAbove);
    positive("rule.thresholdPx", rule.thresholdPx);
    return rule;
}

const CAMERA_FIELDS = ["lat", "lon", "zoom", "pitch", "heading", "tilt", "fov", "shiftX", "shiftY"];

function checkCamera(camera) {
    if (camera === null || typeof camera !== "object")
        throw new TypeError("camera must be a camera.mjs params object");
    for (let i = 0; i < CAMERA_FIELDS.length; i++)
        finite("camera." + CAMERA_FIELDS[i], camera[CAMERA_FIELDS[i]]);
    return camera;
}

/** Whether the sky's motion enters the pacing rule at this darkness: dark > rule.darkAbove. */
export function skyEntersPacing(dark, rule = SKY_PACING) {
    finite("dark", dark);
    return dark > checkRule(rule).darkAbove;
}

/**
 * How fast the sky turns against the camera, |d(star Earth-fixed longitude − camera
 * longitude)/dt| in degrees per second of simulated time: the GMST rate for "fixed",
 * |speed + GMST rate| for "orbit" (a positive speed moves the camera east while the
 * stars' Earth-fixed longitude decreases), and the bound on the Sun's motion in right
 * ascension for "sun" (the camera follows the Sun). With another body (body as in
 * motionDegPerSec) the stars keep the Earth's orientation while the camera follows the body's
 * sub-solar longitude in "sun": |GMST rate + subsolarLonRateDegPerSec(body, timeMs)| there, and
 * its sub-Earth longitude in "fromEarth": |GMST rate + subEarthLonRateDegPerSec(body, timeMs)|; for
 * both timeMs is required; "fixed" and "orbit" are as for the Earth.
 */
export function skyDegPerSec({ motion, speed, body = "earth", timeMs }) {
    const other = checkBody(body) !== "earth";
    checkMotion(motion, body);
    if (motion === "orbit")
        return Math.abs(finite("speed", speed) + GMST_DEG_PER_SEC);
    if (motion === "sun")
        return other ? Math.abs(GMST_DEG_PER_SEC + subsolarLonRateDegPerSec(body, timeMs)) : SUN_RA_MAX_DEG_PER_SEC;
    if (motion === "fromEarth")
        return Math.abs(GMST_DEG_PER_SEC + subEarthLonRateDegPerSec(body, timeMs));
    return GMST_DEG_PER_SEC;
}

const SAMPLE_FRACTIONS = [0, 0.5, 1];

/**
 * Device pixels per second that the fastest sky point in the frame moves under a 1 rad/s
 * rotation of the sky about the Earth's axis, from the analytic image velocity at nine
 * samples: the frame corners, the edge midpoints and the centre. camera is a camera.mjs
 * params object; pixelWidth and pixelHeight are the view's full size in device pixels.
 * The Earth's occlusion is ignored, so the value is never below the fastest visible sky
 * point (conservative).
 */
export function skyPxPerRad({ camera, pixelWidth, pixelHeight }) {
    checkCamera(camera);
    positive("pixelWidth", pixelWidth);
    positive("pixelHeight", pixelHeight);
    const cam = cameraBasis(camera);
    const frame = frameGeometry(camera, pixelWidth, pixelHeight);
    const f = frame.focal;
    // The rotation axis (Earth-fixed y) in camera coordinates (right, up, forward).
    const kr = cam.right.y, ku = cam.up.y, kf = cam.forward.y;
    let best = 0;
    for (let i = 0; i < SAMPLE_FRACTIONS.length; i++) {
        for (let j = 0; j < SAMPLE_FRACTIONS.length; j++) {
            const a = (SAMPLE_FRACTIONS[i] * pixelWidth - frame.centerX) / f;
            const b = (frame.centerY - SAMPLE_FRACTIONS[j] * pixelHeight) / f;
            // The ray (a, b, 1) turns at k × (a, b, 1); its image (a, b) = (r / f, u / f)
            // moves at (w_r − a · w_f, w_u − b · w_f) per radian.
            const wr = ku - kf * b, wu = kf * a - kr, wf = kr * b - ku * a;
            best = Math.max(best, f * Math.hypot(wr - a * wf, wu - b * wf));
        }
    }
    return best;
}

/**
 * Real milliseconds until the fastest sky point has moved rule.thresholdPx device pixels,
 * clamped to [1000 / maxFps, maxIntervalMs]; without motion it is maxIntervalMs.
 * timeScale, body and timeMs as in redrawIntervalMs and skyDegPerSec. Unrounded.
 */
export function skyIntervalMs({ motion, speed, camera, pixelWidth, pixelHeight, maxFps, maxIntervalMs, timeScale = 1, rule = SKY_PACING, body = "earth", timeMs }) {
    positive("maxFps", maxFps);
    positive("maxIntervalMs", maxIntervalMs);
    finite("timeScale", timeScale);
    checkRule(rule);
    const pxPerRad = skyPxPerRad({ camera: camera, pixelWidth: pixelWidth, pixelHeight: pixelHeight });
    const pxPerRealSec = skyDegPerSec({ motion: motion, speed: speed, body: body, timeMs: timeMs }) * DEG * pxPerRad * Math.abs(timeScale);
    const raw = pxPerRealSec > 0 ? 1000 * rule.thresholdPx / pxPerRealSec : Infinity;
    return Math.min(maxIntervalMs, Math.max(1000 / maxFps, raw));
}

/**
 * The Moon's day term, the only place that holds it: while the night sky is on and the Moon is
 * in frame and visible by day (the view not dark, so the sky term does not apply), the Moon's
 * image may move thresholdPx device pixels between two redraws; its speed is the distance its
 * image moves over stepMs of simulated time (skybodies.mjs moonImageSpeed). Confirmed in
 * docs/decisions.md, "Planets and Moon"; to be confirmed on real hardware.
 */
export const MOON_PACING = Object.freeze({ thresholdPx: 1, stepMs: 60000 });

function checkMoonRule(rule) {
    if (rule === null || typeof rule !== "object")
        throw new TypeError("moonRule must be an object { thresholdPx, stepMs }");
    positive("moonRule.thresholdPx", rule.thresholdPx);
    positive("moonRule.stepMs", rule.stepMs);
    return rule;
}

function checkBool(name, value) {
    if (typeof value !== "boolean")
        throw new TypeError(name + " must be a boolean, got " + value);
    return value;
}

/**
 * Whether the Moon's motion enters the pacing rule: the night sky is on, the Moon is in frame and
 * visible (any part of its disc not hidden by the Earth), and the view is not dark
 * (skyEntersPacing false: in a dark view the sky term, faster than the Moon, applies).
 */
export function moonEntersPacing({ nightSky, inFrame, visible, dark, rule = SKY_PACING }) {
    checkBool("nightSky", nightSky);
    checkBool("inFrame", inFrame);
    checkBool("visible", visible);
    return nightSky && inFrame && visible && !skyEntersPacing(dark, rule);
}

/**
 * The Moon's term of the redraw interval, real milliseconds: until the Moon's image has moved
 * moonRule.thresholdPx device pixels at moonPxPerSec (device pixels per simulated second) times
 * |timeScale|, clamped to [1000 / maxFps, maxIntervalMs]; maxIntervalMs without motion. Unrounded.
 */
export function moonIntervalMs({ moonPxPerSec, maxFps, maxIntervalMs, timeScale = 1, moonRule = MOON_PACING }) {
    finite("moonPxPerSec", moonPxPerSec);
    if (moonPxPerSec < 0)
        throw new TypeError("moonPxPerSec must not be negative, got " + moonPxPerSec);
    positive("maxFps", maxFps);
    positive("maxIntervalMs", maxIntervalMs);
    finite("timeScale", timeScale);
    checkMoonRule(moonRule);
    const pxPerRealSec = moonPxPerSec * Math.abs(timeScale);
    const raw = pxPerRealSec > 0 ? 1000 * moonRule.thresholdPx / pxPerRealSec : Infinity;
    return Math.min(maxIntervalMs, Math.max(1000 / maxFps, raw));
}

/**
 * The redraw interval with the sky: the globe interval (redrawIntervalMs, from camera.zoom
 * and camera.pitch) while the sky does not enter the pacing rule (skyEntersPacing), and
 * otherwise the shorter of the globe and the sky interval (skyIntervalMs). dark is
 * sky.mjs exposure().dark for the camera. With moon ({ nightSky, inFrame, visible, pxPerSec },
 * pxPerSec from skybodies.mjs moonImageSpeed), while moonEntersPacing holds, the shorter of the
 * globe interval and the Moon's term (moonIntervalMs); without moon, or while it does not hold,
 * exactly the interval without it. body, timeMs and featurePxPerSec (the globe interval's) as in
 * redrawIntervalMs and skyDegPerSec. Unrounded.
 */
export function redrawIntervalWithSkyMs({ motion, speed, camera, pixelWidth, pixelHeight, maxFps, maxIntervalMs, timeScale = 1, dark, rule = SKY_PACING, moon, moonRule = MOON_PACING, body = "earth", timeMs, featurePxPerSec = 0 }) {
    const entersPacing = skyEntersPacing(dark, rule);
    checkCamera(camera);
    const globe = redrawIntervalMs({
        motion: motion, speed: speed, zoom: camera.zoom, pitch: camera.pitch,
        pixelWidth: pixelWidth, pixelHeight: pixelHeight, maxFps: maxFps, maxIntervalMs: maxIntervalMs, timeScale: timeScale,
        body: body, timeMs: timeMs, featurePxPerSec: featurePxPerSec,
    });
    if (entersPacing) {
        return Math.min(globe, skyIntervalMs({
            motion: motion, speed: speed, camera: camera, pixelWidth: pixelWidth, pixelHeight: pixelHeight,
            maxFps: maxFps, maxIntervalMs: maxIntervalMs, timeScale: timeScale, rule: rule, body: body, timeMs: timeMs,
        }));
    }
    if (moon === undefined || moon === null)
        return globe;
    if (typeof moon !== "object")
        throw new TypeError("moon must be an object { nightSky, inFrame, visible, pxPerSec }");
    if (!moonEntersPacing({ nightSky: moon.nightSky, inFrame: moon.inFrame, visible: moon.visible, dark: dark, rule: rule }))
        return globe;
    return Math.min(globe, moonIntervalMs({
        moonPxPerSec: moon.pxPerSec, maxFps: maxFps, maxIntervalMs: maxIntervalMs, timeScale: timeScale, moonRule: moonRule,
    }));
}

// --- Eclipse ------------------------------------------------------------------------
// While a solar eclipse is in progress (shadow.mjs), the Moon's shadow moves over the globe.
// Its ground points that carry contrast (shadow.mjs shadowContour: the axis, the half-overlap
// line and the umbra's edge) enter the one-pixel rule while one of them is in frame on the
// globe's visible side.

/**
 * The eclipse's pacing rule, the only place that holds it: the fastest visible contour point
 * may move thresholdPx device pixels between two redraws; its speed is the distance it moves
 * over stepMs of simulated time. Confirmed in docs/decisions.md, "Planets and Moon"; to be
 * confirmed on real hardware.
 */
export const ECLIPSE_PACING = Object.freeze({ thresholdPx: 1, stepMs: 10000 });

function checkEclipseRule(rule) {
    if (rule === null || typeof rule !== "object")
        throw new TypeError("rule must be an object { thresholdPx, stepMs }");
    positive("rule.thresholdPx", rule.thresholdPx);
    positive("rule.stepMs", rule.stepMs);
    return rule;
}

/**
 * The device-pixel position of a ground point (unit sphere, or null) when it lies on the
 * globe's side facing the camera and inside the frame, else null.
 */
function visibleOnScreen(p, camera, position, pixelWidth, pixelHeight) {
    if (p === null)
        return null;
    if (p.x * (position.x - p.x) + p.y * (position.y - p.y) + p.z * (position.z - p.z) <= 0)
        return null;
    const s = projectToScreen(p, camera, pixelWidth, pixelHeight);
    return s.inFront && s.x >= 0 && s.x <= pixelWidth && s.y >= 0 && s.y <= pixelHeight ? s : null;
}

/**
 * Device pixels per second of simulated time that the fastest visible point of the shadow's
 * contour moves: each contour point (shadow.mjs shadowContour) at timeMs seen with camera, and
 * the same point at timeMs + rule.stepMs seen with cameraLater (the camera of that instant, so
 * the camera's motion counts; camera when omitted); only points in frame on the globe's visible
 * side at both instants count. 0 when no eclipse is in progress or no contour point is visible.
 * camera and cameraLater are camera.mjs params objects; pixelWidth and pixelHeight are the
 * view's full size in device pixels.
 */
export function eclipsePxPerSec({ timeMs, camera, cameraLater, pixelWidth, pixelHeight, rule = ECLIPSE_PACING }) {
    finite("timeMs", timeMs);
    checkCamera(camera);
    const later = cameraLater === undefined ? camera : checkCamera(cameraLater);
    positive("pixelWidth", pixelWidth);
    positive("pixelHeight", pixelHeight);
    checkEclipseRule(rule);
    const a = shadowContour(shadowGeometry(timeMs));
    if (a.length === 0)
        return 0;
    const b = shadowContour(shadowGeometry(timeMs + rule.stepMs));
    const posA = cameraBasis(camera).position, posB = cameraBasis(later).position;
    let best = 0;
    for (let i = 0; i < a.length && i < b.length; i++) {
        const sa = visibleOnScreen(a[i], camera, posA, pixelWidth, pixelHeight);
        if (sa === null)
            continue;
        const sb = visibleOnScreen(b[i], later, posB, pixelWidth, pixelHeight);
        if (sb !== null)
            best = Math.max(best, Math.hypot(sb.x - sa.x, sb.y - sa.y));
    }
    return best / (rule.stepMs / 1000);
}

/**
 * The eclipse's term of the redraw interval, real milliseconds: until the fastest visible
 * contour point has moved rule.thresholdPx device pixels (eclipsePxPerSec times |timeScale|),
 * clamped to [1000 / maxFps, maxIntervalMs]; Infinity when no eclipse is in progress, no
 * contour point is visible or the clock stands still. Unrounded.
 */
export function eclipseIntervalMs({ timeMs, camera, cameraLater, pixelWidth, pixelHeight, maxFps, maxIntervalMs, timeScale = 1, rule = ECLIPSE_PACING }) {
    positive("maxFps", maxFps);
    positive("maxIntervalMs", maxIntervalMs);
    finite("timeScale", timeScale);
    const pxPerRealSec = eclipsePxPerSec({
        timeMs: timeMs, camera: camera, cameraLater: cameraLater, pixelWidth: pixelWidth, pixelHeight: pixelHeight, rule: rule,
    }) * Math.abs(timeScale);
    if (!(pxPerRealSec > 0))
        return Infinity;
    return Math.min(maxIntervalMs, Math.max(1000 / maxFps, 1000 * rule.thresholdPx / pxPerRealSec));
}

// --- Earth & Moon ----------------------------------------------------------------------
// The Earth & Moon view (earthmoon.mjs) places its own camera, which follows the Moon; the
// motion mode and the globe's zoom do not describe how its picture moves. Its own image speed
// enters the one-pixel rule instead: the Earth's surface at the centre of its disc, the Moon's
// centre and, while the view is dark with the night sky on, the stars.

/**
 * The Earth & Moon view's pacing rule, the only place that holds it: the fastest of its moving
 * points may move thresholdPx device pixels between two redraws; each speed is the distance its
 * image moves over stepMs of simulated time, the camera of that instant included. Confirmed in
 * docs/decisions.md, "Planets and Moon"; to be confirmed on real hardware.
 */
export const EARTH_MOON_PACING = Object.freeze({ thresholdPx: 1, stepMs: 60000 });

function checkEarthMoonRule(rule) {
    if (rule === null || typeof rule !== "object")
        throw new TypeError("rule must be an object { thresholdPx, stepMs }");
    positive("rule.thresholdPx", rule.thresholdPx);
    positive("rule.stepMs", rule.stepMs);
    return rule;
}

/** The image of an Earth-fixed direction (a point at infinity) for camera: { x, y } device pixels, or null behind. */
function directionToScreen(d, cam, frame) {
    const depth = d.x * cam.forward.x + d.y * cam.forward.y + d.z * cam.forward.z;
    if (!(depth > 0))
        return null;
    const a = (d.x * cam.right.x + d.y * cam.right.y + d.z * cam.right.z) / depth;
    const b = (d.x * cam.up.x + d.y * cam.up.y + d.z * cam.up.z) / depth;
    return { x: frame.centerX + a * frame.focal, y: frame.centerY - b * frame.focal };
}

/**
 * Device pixels per second of simulated time that the fastest sky point in the frame moves
 * between two cameras: at the nine samples of skyPxPerRad (corners, edge midpoints, centre), the
 * sky direction of the sample under camera is turned by the sky's rotation against the Earth over
 * stepMs (GMST_DEG_PER_SEC; the stars' Earth-fixed longitude decreases) and projected with
 * cameraLater (the camera stepMs later). For a camera that does not move this equals
 * skyPxPerRad · GMST_DEG_PER_SEC in radians up to the step's curvature.
 */
export function skyPxPerSecBetween({ camera, cameraLater, stepMs, pixelWidth, pixelHeight }) {
    checkCamera(camera);
    checkCamera(cameraLater);
    positive("stepMs", stepMs);
    positive("pixelWidth", pixelWidth);
    positive("pixelHeight", pixelHeight);
    const cam = cameraBasis(camera), later = cameraBasis(cameraLater);
    const frame = frameGeometry(camera, pixelWidth, pixelHeight), frameLater = frameGeometry(cameraLater, pixelWidth, pixelHeight);
    const angle = -GMST_DEG_PER_SEC * DEG * stepMs / 1000;
    const c = Math.cos(angle), s = Math.sin(angle);
    let best = 0;
    for (let i = 0; i < SAMPLE_FRACTIONS.length; i++) {
        for (let j = 0; j < SAMPLE_FRACTIONS.length; j++) {
            const x = SAMPLE_FRACTIONS[i] * pixelWidth, y = SAMPLE_FRACTIONS[j] * pixelHeight;
            const a = (x - frame.centerX) / frame.focal, b = (frame.centerY - y) / frame.focal;
            const d = {
                x: cam.forward.x + a * cam.right.x + b * cam.up.x,
                y: cam.forward.y + a * cam.right.y + b * cam.up.y,
                z: cam.forward.z + a * cam.right.z + b * cam.up.z,
            };
            // Ry(angle): the sky turned about the Earth's axis.
            const turned = { x: c * d.x + s * d.z, y: d.y, z: -s * d.x + c * d.z };
            const p = directionToScreen(turned, later, frameLater);
            if (p !== null)
                best = Math.max(best, Math.hypot(p.x - x, p.y - y));
        }
    }
    return best / (stepMs / 1000);
}

/**
 * Device pixels per second of simulated time that the Earth & Moon view's picture moves: the
 * fastest of the Earth's surface point under the camera (the unit vector of camera's position, an
 * Earth-fixed point) projected with camera and with cameraLater, the Moon's centre
 * (astronomy.mjs moonPositionEarthFixed at timeMs and timeMs + stepMs) projected with each, and
 * with skyTerm skyPxPerSecBetween. camera and cameraLater are the view's camera.mjs parameters at
 * timeMs and timeMs + stepMs; pixelWidth and pixelHeight are the view's full size in device pixels.
 */
export function earthMoonPxPerSec({ timeMs, camera, cameraLater, stepMs = EARTH_MOON_PACING.stepMs, pixelWidth, pixelHeight, skyTerm = false }) {
    finite("timeMs", timeMs);
    checkCamera(camera);
    checkCamera(cameraLater);
    positive("stepMs", stepMs);
    positive("pixelWidth", pixelWidth);
    positive("pixelHeight", pixelHeight);
    if (typeof skyTerm !== "boolean")
        throw new TypeError("skyTerm must be a boolean, got " + skyTerm);
    const seconds = stepMs / 1000;
    const moved = (p, q) => (p.inFront && q.inFront ? Math.hypot(q.x - p.x, q.y - p.y) : 0);
    const position = cameraBasis(camera).position;
    const r = Math.hypot(position.x, position.y, position.z);
    const surface = { x: position.x / r, y: position.y / r, z: position.z / r };
    let best = moved(projectToScreen(surface, camera, pixelWidth, pixelHeight), projectToScreen(surface, cameraLater, pixelWidth, pixelHeight));
    best = Math.max(best, moved(projectToScreen(moonPositionEarthFixed(timeMs), camera, pixelWidth, pixelHeight),
        projectToScreen(moonPositionEarthFixed(timeMs + stepMs), cameraLater, pixelWidth, pixelHeight)));
    best /= seconds;
    if (skyTerm) {
        best = Math.max(best, skyPxPerSecBetween({
            camera: camera, cameraLater: cameraLater, stepMs: stepMs, pixelWidth: pixelWidth, pixelHeight: pixelHeight,
        }));
    }
    return best;
}

/**
 * The Earth & Moon view's redraw interval, real milliseconds: until its picture has moved
 * rule.thresholdPx device pixels (earthMoonPxPerSec with rule.stepMs, times |timeScale|), clamped
 * to [1000 / maxFps, maxIntervalMs]; maxIntervalMs without motion. Unrounded.
 */
export function earthMoonIntervalMs({ timeMs, camera, cameraLater, pixelWidth, pixelHeight, skyTerm = false, maxFps, maxIntervalMs, timeScale = 1, rule = EARTH_MOON_PACING }) {
    positive("maxFps", maxFps);
    positive("maxIntervalMs", maxIntervalMs);
    finite("timeScale", timeScale);
    checkEarthMoonRule(rule);
    const pxPerRealSec = earthMoonPxPerSec({
        timeMs: timeMs, camera: camera, cameraLater: cameraLater, stepMs: rule.stepMs,
        pixelWidth: pixelWidth, pixelHeight: pixelHeight, skyTerm: skyTerm,
    }) * Math.abs(timeScale);
    const raw = pxPerRealSec > 0 ? 1000 * rule.thresholdPx / pxPerRealSec : Infinity;
    return Math.min(maxIntervalMs, Math.max(1000 / maxFps, raw));
}

// --- The ISS marker --------------------------------------------------------------------
// The marker of the International Space Station (iss.mjs, IssLayer.qml) moves in steps: while it is
// shown, the picture is renewed when it has moved a few logical pixels, so the motion of a small mark
// costs few redraws. While it is hidden (behind the globe, outside the frame) it asks for none, but the
// wait until the next redraw is searched for the instant at which it appears.

/**
 * The marker's pacing rule, the only place that holds it: the shown marker may move thresholdPx
 * logical pixels between two redraws; its speed is the distance its image moves over stepMs of
 * simulated time, the camera of each instant included. While it is hidden, its appearance is looked for
 * at the inner boundaries of searchSteps equal parts of the base interval. Confirmed in
 * docs/decisions.md, "ISS" and "Frame pacing".
 */
export const ISS_PACING = Object.freeze({ thresholdPx: 4, stepMs: 1000, searchSteps: 8 });

function checkIssRule(rule) {
    if (rule === null || typeof rule !== "object")
        throw new TypeError("rule must be an object { thresholdPx, stepMs, searchSteps }");
    positive("rule.thresholdPx", rule.thresholdPx);
    positive("rule.stepMs", rule.stepMs);
    if (!Number.isInteger(rule.searchSteps) || rule.searchSteps < 1)
        throw new TypeError("rule.searchSteps must be a positive whole number, got " + rule.searchSteps);
    return rule;
}

function checkIssView(orbit, timeMs, cameraAt, pixelWidth, pixelHeight, pixelScale) {
    if (orbit === null || typeof orbit !== "object")
        throw new TypeError("orbit must be an orbit of sgp4.mjs initOrbit()");
    finite("timeMs", timeMs);
    if (typeof cameraAt !== "function")
        throw new TypeError("cameraAt must be a function of the instant");
    positive("pixelWidth", pixelWidth);
    positive("pixelHeight", pixelHeight);
    positive("pixelScale", pixelScale);
}

/**
 * How far the shown marker's image moves from its place from ({ x, y }, at timeMs) in stepMs, device
 * pixels per simulated second; 0 when the orbit ends there, Infinity when the station is behind the
 * camera then.
 */
function issSpeedFrom(from, orbit, timeMs, cameraAt, pixelWidth, pixelHeight, stepMs) {
    const later = timeMs + stepMs, place = placeShown(orbit, later);
    if (place === null)
        return 0;
    const to = projectToScreen(place, checkCamera(cameraAt(later)), pixelWidth, pixelHeight);
    return to.inFront ? Math.hypot(to.x - from.x, to.y - from.y) / (stepMs / 1000) : Infinity;
}

/**
 * The image speed of the station's marker, device pixels per second of simulated time, 0 while the
 * marker is not shown (iss.mjs markerAt). orbit is sgp4.mjs initOrbit(); cameraAt(t) gives the
 * camera.mjs parameters at the instant t; pixelWidth and pixelHeight are the view's full size in device
 * pixels, pixelScale the device pixels per logical pixel. Infinity when the station passes through the
 * plane of the camera within rule.stepMs: its image then has no bound.
 */
export function issMarkerPxPerSec({ orbit, timeMs, cameraAt, pixelWidth, pixelHeight, pixelScale, rule = ISS_PACING }) {
    checkIssView(orbit, timeMs, cameraAt, pixelWidth, pixelHeight, pixelScale);
    checkIssRule(rule);
    const from = markerAt(orbit, timeMs, checkCamera(cameraAt(timeMs)), pixelWidth, pixelHeight, pixelScale);
    return from.shown ? issSpeedFrom(from, orbit, timeMs, cameraAt, pixelWidth, pixelHeight, rule.stepMs) : 0;
}

/**
 * The marker's term with the speed it follows from: { intervalMs, pxPerSec }, the results of
 * issMarkerIntervalMs and issMarkerPxPerSec for the same arguments in one evaluation; pxPerSec is 0
 * where the speed was not needed (a frozen clock, or a base interval at the frame-rate limit).
 */
export function issMarkerTerm({ orbit, timeMs, cameraAt, pixelWidth, pixelHeight, pixelScale, baseMs, maxFps, timeScale = 1, rule = ISS_PACING }) {
    checkIssView(orbit, timeMs, cameraAt, pixelWidth, pixelHeight, pixelScale);
    positive("baseMs", baseMs);
    positive("maxFps", maxFps);
    finite("timeScale", timeScale);
    checkIssRule(rule);
    const minMs = 1000 / maxFps;
    if (timeScale === 0 || baseMs <= minMs)
        return { intervalMs: baseMs, pxPerSec: 0 };
    const at = (t) => markerAt(orbit, t, checkCamera(cameraAt(t)), pixelWidth, pixelHeight, pixelScale);
    const from = at(timeMs);
    if (from.shown) {
        const pxPerSec = issSpeedFrom(from, orbit, timeMs, cameraAt, pixelWidth, pixelHeight, rule.stepMs);
        const wait = pxPerSec > 0 ? 1000 * rule.thresholdPx * pixelScale / (pxPerSec * Math.abs(timeScale)) : baseMs;
        return { intervalMs: Math.min(baseMs, Math.max(minMs, wait)), pxPerSec: pxPerSec };
    }
    for (let i = 1; i < rule.searchSteps; ++i) {
        const wait = baseMs * i / rule.searchSteps;
        if (at(timeMs + wait * timeScale).shown)
            return { intervalMs: Math.max(minMs, wait), pxPerSec: 0 };
    }
    return { intervalMs: baseMs, pxPerSec: 0 };
}

/**
 * The redraw interval with the marker, real milliseconds, for baseMs, the interval of every other
 * term: never longer than baseMs and never shorter than 1000 / maxFps (unless baseMs is). While the
 * marker is shown and moves, the time in which it moves rule.thresholdPx · pixelScale device pixels at
 * issMarkerPxPerSec times |timeScale|; while it is hidden, the first of the waits baseMs · i /
 * rule.searchSteps (0 < i < rule.searchSteps) after which it is shown; otherwise baseMs. The search
 * follows the clock: backwards with a negative timeScale. With a frozen clock, and where baseMs is
 * 1000 / maxFps already, nothing is computed. The other arguments as for issMarkerPxPerSec. Unrounded.
 */
export function issMarkerIntervalMs({ orbit, timeMs, cameraAt, pixelWidth, pixelHeight, pixelScale, baseMs, maxFps, timeScale = 1, rule = ISS_PACING }) {
    return issMarkerTerm({
        orbit: orbit, timeMs: timeMs, cameraAt: cameraAt, pixelWidth: pixelWidth, pixelHeight: pixelHeight, pixelScale: pixelScale,
        baseMs: baseMs, maxFps: maxFps, timeScale: timeScale, rule: rule,
    }).intervalMs;
}

// --- The ISS views ---------------------------------------------------------------------
// The camera of an ISS view (iss.mjs issViewParams) flies with the station, so the ground moves through
// the picture all the time while the station stands still in it. The fastest point of the ground in the
// frame enters the one-pixel rule. The stars, the Moon and an eclipse's shadow move slower than it and
// add no term.

/**
 * The ISS views' pacing rule, the only place that holds it: the fastest point of the ground may move
 * thresholdPx device pixels between two redraws. It is looked for among the points of the ground in a
 * grid of columns × rows points of the frame, the first and the last of each on the frame's edges, and
 * its speed is the distance its image moves over stepMs of simulated time. The scheduler evaluates the
 * speed on entering a view, when the orbit or the size changes, and again after renewMs of clock time.
 * Confirmed in docs/decisions.md, "ISS" and "Frame pacing".
 */
export const ISS_VIEW_PACING = Object.freeze({ thresholdPx: 1, stepMs: 1000, columns: 5, rows: 7, renewMs: 60000 });

function checkIssViewRule(rule) {
    if (rule === null || typeof rule !== "object")
        throw new TypeError("rule must be an object { thresholdPx, stepMs, columns, rows }");
    positive("rule.thresholdPx", rule.thresholdPx);
    positive("rule.stepMs", rule.stepMs);
    for (const name of ["columns", "rows"])
        if (!Number.isInteger(rule[name]) || rule[name] < 2)
            throw new TypeError("rule." + name + " must be a whole number of at least 2, got " + rule[name]);
    return rule;
}

/**
 * The image speed of the ground in an ISS view, device pixels per second of simulated time: the fastest
 * of the ground points of rule's grid at timeMs, each projected with the view's camera at timeMs and
 * rule.stepMs later. Rays that miss the globe count for nothing. view is a key of iss.mjs ISS_VIEWS
 * (anything else throws RangeError), orbit is sgp4.mjs initOrbit(), pixelWidth and pixelHeight are the
 * view's full size in device pixels. 0 when the orbit has no position at one of the two instants.
 */
export function issViewPxPerSec({ view, orbit, timeMs, pixelWidth, pixelHeight, rule = ISS_VIEW_PACING }) {
    if (orbit === null || typeof orbit !== "object")
        throw new TypeError("orbit must be an orbit of sgp4.mjs initOrbit()");
    finite("timeMs", timeMs);
    positive("pixelWidth", pixelWidth);
    positive("pixelHeight", pixelHeight);
    checkIssViewRule(rule);
    const station = stationShown(orbit, timeMs), stationLater = stationShown(orbit, timeMs + rule.stepMs);
    if (station === null || stationLater === null)
        return 0;
    const camera = issViewParams(view, station, pixelWidth, pixelHeight);
    const cameraLater = issViewParams(view, stationLater, pixelWidth, pixelHeight);
    const cam = cameraBasis(camera), frame = frameGeometry(camera, pixelWidth, pixelHeight), eye = cam.position;
    let best = 0;
    for (let j = 0; j < rule.rows; ++j) {
        for (let i = 0; i < rule.columns; ++i) {
            const x = pixelWidth * i / (rule.columns - 1), y = pixelHeight * j / (rule.rows - 1);
            const a = (x - frame.centerX) / frame.focal, b = (frame.centerY - y) / frame.focal;
            const d = {
                x: cam.forward.x + a * cam.right.x + b * cam.up.x,
                y: cam.forward.y + a * cam.right.y + b * cam.up.y,
                z: cam.forward.z + a * cam.right.z + b * cam.up.z,
            };
            // The nearer intersection of eye + s · d with the unit sphere.
            const dd = d.x * d.x + d.y * d.y + d.z * d.z, ed = eye.x * d.x + eye.y * d.y + eye.z * d.z;
            const disc = ed * ed - dd * (eye.x * eye.x + eye.y * eye.y + eye.z * eye.z - 1);
            const s = disc > 0 ? (-ed - Math.sqrt(disc)) / dd : 0;
            if (!(s > 0))
                continue;
            const to = projectToScreen({ x: eye.x + s * d.x, y: eye.y + s * d.y, z: eye.z + s * d.z }, cameraLater, pixelWidth, pixelHeight);
            if (to.inFront)
                best = Math.max(best, Math.hypot(to.x - x, to.y - y));
        }
    }
    return best / (rule.stepMs / 1000);
}

/**
 * The redraw interval of an ISS view, real milliseconds: until the ground has moved rule.thresholdPx
 * device pixels (issViewPxPerSec, times |timeScale|), clamped to [1000 / maxFps, maxIntervalMs];
 * maxIntervalMs without motion and with a frozen clock. The other arguments as for issViewPxPerSec.
 * Unrounded.
 */
export function issViewIntervalMs({ view, orbit, timeMs, pixelWidth, pixelHeight, maxFps, maxIntervalMs, timeScale = 1, rule = ISS_VIEW_PACING }) {
    positive("maxFps", maxFps);
    positive("maxIntervalMs", maxIntervalMs);
    finite("timeScale", timeScale);
    const pxPerRealSec = issViewPxPerSec({
        view: view, orbit: orbit, timeMs: timeMs, pixelWidth: pixelWidth, pixelHeight: pixelHeight, rule: rule,
    }) * Math.abs(timeScale);
    const raw = pxPerRealSec > 0 ? 1000 * rule.thresholdPx / pxPerRealSec : Infinity;
    return Math.min(maxIntervalMs, Math.max(1000 / maxFps, raw));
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
