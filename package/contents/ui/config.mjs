// SPDX-License-Identifier: MIT
//
// Configuration for Earth Live: turns the raw entries of contents/config/main.xml (group
// General), which may be absent, out of range or of the wrong type, into a validated view,
// camera parameters, place, orbit speed and motion; and keeps the scheduler's camera inputs
// inside the camera maths' domain. Every function is pure: no clock reads, no state.
// Which views place their own camera, so that fine-tuning does not apply to them, is camera.mjs
// placesOwnCamera. See docs/camera.md.
//
// The ranges of the fine-tuning values and of the orbit speed and the view rule (selecting a
// view writes its camera values; Side View has a mirrored variant with the globe on the left)
// follow Earth Now (https://github.com/Hensobo/earth-now, commit
// 3688d667ab5c31df7db08966ccb49c839b381006): the sliders of cameraSection and the speed
// slider, ViewPreset.apply and ViewPreset.mirrored in app/main.swift. Copyright (c) 2026
// Henning Sobota, MIT License. The full licence text is in the repository's LICENSE file.
//
// The file is an ECMAScript module that Node imports natively and QML imports with
// `import "config.mjs" as Config`. No top-level await, no `import.meta`.

import { BODY_IDS } from "./astronomy.mjs";
import { VIEWS, viewPreset, EARTH_MOON_VIEW, ISS_VIEW_IDS, placesOwnCamera } from "./camera.mjs";
import { wrap180, DEFAULT_ORBIT_SPEED, motionsFor, DEFAULT_MOTION, DEFAULT_SUN_OFFSET, DEFAULT_MAX_FPS,
    MAXIMUM_QUALITY_FPS, DEFAULT_MAX_INTERVAL_MS } from "./pacing.mjs";
import { BODY_PLACES, SUN, bodyLook, bodyPlace, firstPlace } from "./bodylook.mjs";
import { effectiveCheckIntervalMin } from "./sunimage.mjs";

const freeze = Object.freeze;

// --- Configuration ------------------------------------------------------------------

/**
 * The views the configuration entry View may name (the mirrored Side View is SideViewLeft). The
 * ISS views (camera.mjs ISS_VIEW_IDS: issChase, issAbove) and the Earth & Moon view (EARTH_MOON_VIEW)
 * place their own cameras (iss.mjs, earthmoon.mjs; camera.mjs placesOwnCamera). The order is the settings
 * page's.
 */
export const CONFIG_VIEWS = freeze(["wholeEarth", "closeUp", "horizon", "sideView", "farOut"]
    .concat(ISS_VIEW_IDS, [EARTH_MOON_VIEW]));
/** The default view. */
export const DEFAULT_VIEW = "wholeEarth";

/**
 * The bodies the configuration entry Body may name: the Earth, astronomy.mjs BODY_IDS (the Moon
 * and the planets, drawn by shaders/body.frag instead of the Earth) and the Sun (bodylook.mjs SUN,
 * drawn by shaders/sun.frag), in this order (docs/camera.md). The settings page lists them in its
 * own order (settings/BodySection.qml).
 */
export const CONFIG_BODIES = freeze(["earth"].concat(BODY_IDS, [SUN]));
/** The default body. */
export const DEFAULT_BODY = "earth";

/** The seven camera parameters in the order of camera.mjs VIEWS. */
export const CAMERA_KEYS = freeze(["zoom", "pitch", "heading", "tilt", "fov", "shiftX", "shiftY"]);
/** The configuration entry of each camera parameter. */
export const CAMERA_ENTRIES = freeze({
    zoom: "Zoom", pitch: "Pitch", heading: "Heading", tilt: "Tilt", fov: "Fov", shiftX: "ShiftX", shiftY: "ShiftY",
});

/**
 * Valid ranges, [min, max], of the configuration values: upstream's slider ranges for the
 * camera parameters and the orbit speed (its magnitude; the sign is the direction, as
 * EarthView.orbitSpeed), and the latitude of the place.
 */
export const RANGES = freeze({
    zoom: freeze([0.15, 8]),
    pitch: freeze([0, 85]),
    heading: freeze([-180, 180]),
    tilt: freeze([-60, 60]),
    fov: freeze([12, 75]),
    shiftX: freeze([-1.5, 1.5]),
    shiftY: freeze([-1.5, 1.5]),
    lat: freeze([-90, 90]),
    orbitSpeed: freeze([-3, 3]),
});

/** The place used while none is chosen and none can be derived (docs/decisions.md "Defaults"). */
export const FALLBACK_PLACE_NAME = "Prague Castle";

/**
 * A finite number, or null: accepts finite numbers and numeric strings (trimmed, not
 * empty); rejects NaN, ±Infinity, null, undefined, booleans, objects, arrays and
 * non-numeric strings.
 */
export function toFiniteNumber(value) {
    if (typeof value === "number")
        return Number.isFinite(value) ? value : null;
    if (typeof value === "string") {
        const text = value.trim();
        if (text === "")
            return null;
        const number = Number(text);
        return Number.isFinite(number) ? number : null;
    }
    return null;
}

function clamp(value, range) {
    return Math.min(range[1], Math.max(range[0], value));
}

function entry(values, name) {
    if (values === null || values === undefined || (typeof values !== "object" && typeof values !== "function"))
        return undefined;
    return values[name];
}

// A longitude in [−180, 180): unchanged when it already is (so a stored value reads back exactly),
// wrapped otherwise.
function wrapLon(lon) {
    return lon >= -180 && lon < 180 ? lon : wrap180(lon);
}

function isPlainObject(value) {
    return value !== null && typeof value === "object" && !Array.isArray(value);
}

// The stored place of one body in a parsed BodyPlaces object: { id, lat, lon } with the latitude
// clamped and the longitude wrapped, id "" unless it names a place of the body; null when the
// entry is missing or not an object with two accepted coordinates.
function storedBodyPlace(all, body) {
    if (!isPlainObject(all) || !Object.prototype.hasOwnProperty.call(all, body))
        return null;
    const stored = all[body];
    if (!isPlainObject(stored))
        return null;
    const lat = typeof stored.lat === "number" ? toFiniteNumber(stored.lat) : null;
    const lon = typeof stored.lon === "number" ? toFiniteNumber(stored.lon) : null;
    if (lat === null || lon === null)
        return null;
    const named = bodyPlace(body, stored.id);
    return { id: named !== null ? named.id : "", lat: clamp(lat, RANGES.lat), lon: wrapLon(lon) };
}

// The parsed BodyPlaces entry, or null when it is not a JSON object.
function parseBodyPlaces(raw) {
    if (typeof raw !== "string")
        return null;
    try {
        const parsed = JSON.parse(raw);
        return isPlainObject(parsed) ? parsed : null;
    } catch (e) {
        return null;
    }
}

/**
 * The validated settings of the raw configuration entries
 * { Body, BodyPlaces, View, SideViewLeft, FineTuned, Zoom, Pitch, Heading, Tilt, Fov, ShiftX,
 *   ShiftY, PlaceChosen, PlaceName, PlaceLatitude, PlaceLongitude, OrbitSpeed, Motion,
 *   FineClouds, MaximumQuality, InfoLine, NightSky, SkyLabels, BandAnimation, SunLiveImage,
 *   SunCheckInterval, Auroras, Iss, IssPath, DetailTiles }:
 * { body, bodyPlace, view, viewId, camera: { zoom, pitch, heading, tilt, fov, shiftX, shiftY },
 *   fineTuned, place: { chosen, name, lat, lon }, orbitSpeed, motion, fineClouds, maxFps, infoLine,
 *   nightSky, skyLabels, bandAnimation, sunLiveImage, sunCheckIntervalMin, auroras, iss, issPath,
 *   detailTiles }. Every number is finite.
 * An entry that does not apply to the body shown has no effect, and is kept for when it applies
 * again.
 *
 * - body is Body when it is one of CONFIG_BODIES exactly (case-sensitive), otherwise earth.
 * - View outside CONFIG_VIEWS → wholeEarth; viewId is sideViewMirrored for sideView with
 *   SideViewLeft === true, otherwise the view. With a body other than the Earth, a view that places its
 *   own camera (placesOwnCamera: issChase, issAbove, earthMoon) gives viewId wholeEarth (view keeps the
 *   stored value, so it returns with the Earth).
 * - FineTuned !== true → camera = the view's values; the stored values are ignored.
 *   FineTuned === true → each stored value clamped to RANGES; a rejected value falls back to
 *   the view's value of that parameter.
 * - A view that places its own camera → fineTuned false whatever FineTuned says, and camera = the
 *   Whole Earth values: these only keep the scheduler's camera inputs defined.
 * - PlaceChosen === true with both coordinates accepted → the place (latitude clamped,
 *   longitude wrapped into [−180, 180)); otherwise not chosen (lat/lon 0, the default place
 *   applies).
 * - bodyPlace (the place the camera stands over on another body): null for the Earth. For another
 *   body, BodyPlaces is a JSON object of body id → { id, lat, lon } (docs/place.md); the shown
 *   body's entry with numbers lat and lon gives { id, lat, lon } with the latitude clamped, the
 *   longitude wrapped and id "" (coordinates) unless it names one of the body's places
 *   (bodylook.mjs BODY_PLACES); anything else (no string, no JSON object, no entry, no numbers)
 *   gives the body's first place with its id. The Sun has no places: its bodyPlace is its single
 *   place (0, 0) (bodylook.mjs firstPlace) with id "", and BodyPlaces is not read for it. The
 *   Earth's place (place) is computed from its own entries whatever the body.
 * - OrbitSpeed clamped to RANGES.orbitSpeed, rejected → DEFAULT_ORBIT_SPEED; Motion outside
 *   the body's motions (pacing.mjs motionsFor: "fromEarth" only for the Moon and the planets,
 *   "fixed" and "orbit" only for the Sun) → DEFAULT_MOTION, so a stored "fromEarth" acts as "fixed"
 *   with the Earth and the Sun, a stored "sun" acts as "fixed" with the Sun, and each returns with
 *   a body it applies to.
 * - fineClouds (the larger live cloud map in views above zoom 1, docs/clouds.md) is false only for
 *   FineClouds === false; any other value (missing included) keeps it on, its default. It is read whatever
 *   the body and the cloud mode and acts only with live clouds on the Earth.
 * - maxFps is MAXIMUM_QUALITY_FPS (60) with MaximumQuality === true, otherwise DEFAULT_MAX_FPS
 *   (30); infoLine is InfoLine === true.
 * - nightSky is false only for NightSky === false; any other value (missing included) keeps
 *   the night sky on, its default.
 * - skyLabels is SkyLabels === true; any other value (missing included) keeps the constellations
 *   off, their default.
 * - bandAnimation is BandAnimation === true for a body with a band flow (Jupiter and Saturn,
 *   bodylook.mjs flow), false otherwise.
 * - sunLiveImage (NASA's live image of the Sun, docs/sun-image.md) is false only for
 *   SunLiveImage === false; any other value (missing included) keeps it on, its default.
 *   sunCheckIntervalMin is SunCheckInterval as a finite number when it is exactly 30, 60 or 180
 *   (sunimage.mjs CHECK_INTERVALS_MIN), otherwise 30. Both act only while the Sun is shown (the
 *   wallpaper requests the image only then).
 * - auroras (NOAA's aurora forecast, docs/aurora-data.md) is false only for Auroras === false; any
 *   other value (missing included) keeps them on, their default. It is read whatever the body and
 *   acts only while the Earth is shown (the view requests the forecast only then).
 * - iss (the space station in the Earth's views, docs/iss-data.md) is false only for Iss === false, issPath
 *   (its path) only for IssPath === false; any other value (missing included) keeps them on, their
 *   defaults. They are read whatever the body and independently of each other, and act only while the
 *   Earth is shown. An ISS view requests the orbit whatever Iss says (EarthView.issWanted).
 * - detailTiles (the full-resolution maps of the detail pack in close views, docs/settings.md) is false
 *   only for DetailTiles === false; any other value (missing included) keeps them on, their default. It is
 *   read whatever the body and acts only in the Earth's close views, with an installed pack.
 */
export function settingsFromValues(values) {
    const rawBody = entry(values, "Body");
    const body = typeof rawBody === "string" && CONFIG_BODIES.indexOf(rawBody) >= 0 ? rawBody : DEFAULT_BODY;
    const rawView = entry(values, "View");
    const view = typeof rawView === "string" && CONFIG_VIEWS.indexOf(rawView) >= 0 ? rawView : DEFAULT_VIEW;
    const viewId = view === "sideView" && entry(values, "SideViewLeft") === true ? "sideViewMirrored"
        : placesOwnCamera(view) && body !== DEFAULT_BODY ? DEFAULT_VIEW : view;
    const preset = viewPreset(viewId);

    const fineTuned = !placesOwnCamera(view) && entry(values, "FineTuned") === true;
    const camera = {};
    for (const key of CAMERA_KEYS) {
        const stored = fineTuned ? toFiniteNumber(entry(values, CAMERA_ENTRIES[key])) : null;
        camera[key] = stored === null ? preset[key] : clamp(stored, RANGES[key]);
    }

    const lat = toFiniteNumber(entry(values, "PlaceLatitude"));
    const lon = toFiniteNumber(entry(values, "PlaceLongitude"));
    const chosen = entry(values, "PlaceChosen") === true && lat !== null && lon !== null;
    const rawName = entry(values, "PlaceName");
    const place = chosen
        ? { chosen: true, name: typeof rawName === "string" ? rawName : "", lat: clamp(lat, RANGES.lat), lon: wrap180(lon) }
        : { chosen: false, name: "", lat: 0, lon: 0 };

    let shownBodyPlace = null;
    if (body === SUN) {
        const sunPlace = firstPlace(SUN);
        shownBodyPlace = { id: "", lat: sunPlace.lat, lon: sunPlace.lon };
    } else if (body !== DEFAULT_BODY) {
        const stored = storedBodyPlace(parseBodyPlaces(entry(values, "BodyPlaces")), body);
        const first = BODY_PLACES[body][0];
        shownBodyPlace = stored !== null ? stored : { id: first.id, lat: first.lat, lon: first.lon };
    }
    const look = bodyLook(body);

    const speed = toFiniteNumber(entry(values, "OrbitSpeed"));
    const rawMotion = entry(values, "Motion");
    return {
        body: body,
        bodyPlace: shownBodyPlace,
        view: view,
        viewId: viewId,
        camera: camera,
        fineTuned: fineTuned,
        place: place,
        orbitSpeed: speed === null ? DEFAULT_ORBIT_SPEED : clamp(speed, RANGES.orbitSpeed),
        motion: typeof rawMotion === "string" && motionsFor(body).indexOf(rawMotion) >= 0 ? rawMotion : DEFAULT_MOTION,
        fineClouds: entry(values, "FineClouds") !== false,
        maxFps: entry(values, "MaximumQuality") === true ? MAXIMUM_QUALITY_FPS : DEFAULT_MAX_FPS,
        infoLine: entry(values, "InfoLine") === true,
        nightSky: entry(values, "NightSky") !== false,
        skyLabels: entry(values, "SkyLabels") === true,
        bandAnimation: entry(values, "BandAnimation") === true && look !== null && look.flow !== null,
        sunLiveImage: entry(values, "SunLiveImage") !== false,
        sunCheckIntervalMin: effectiveCheckIntervalMin(toFiniteNumber(entry(values, "SunCheckInterval"))),
        auroras: entry(values, "Auroras") !== false,
        iss: entry(values, "Iss") !== false,
        issPath: entry(values, "IssPath") !== false,
        detailTiles: entry(values, "DetailTiles") !== false,
    };
}

/**
 * The BodyPlaces entry to store when the place of body (one of astronomy.mjs BODY_IDS) becomes
 * place ({ id, lat, lon }; id "" for coordinates) with the raw entries values: a JSON object with
 * the valid entries of the other bodies kept (as settingsFromValues reads them) and the body's new
 * entry, in BODY_IDS order with the keys id, lat, lon, so the text is deterministic. Invalid and
 * unknown entries are dropped. RangeError for a body outside BODY_IDS, TypeError for a place
 * without finite coordinates.
 */
export function bodyPlacesWith(values, body, place) {
    if (BODY_IDS.indexOf(body) < 0)
        throw new RangeError("unknown body " + JSON.stringify(body) + "; expected one of " + BODY_IDS.join(", "));
    const lat = place ? toFiniteNumber(place.lat) : null;
    const lon = place ? toFiniteNumber(place.lon) : null;
    if (lat === null || lon === null || typeof place.lat !== "number" || typeof place.lon !== "number")
        throw new TypeError("place must have finite numbers lat and lon");
    const all = parseBodyPlaces(entry(values, "BodyPlaces"));
    const out = {};
    for (const id of BODY_IDS) {
        const kept = id === body
            ? { id: bodyPlace(body, place.id) !== null ? place.id : "", lat: clamp(lat, RANGES.lat), lon: wrapLon(lon) }
            : storedBodyPlace(all, id);
        if (kept !== null)
            out[id] = { id: kept.id, lat: kept.lat, lon: kept.lon };
    }
    return JSON.stringify(out);
}

// --- Writes of the settings page (the contract of docs/camera.md) ---------------------

/**
 * Entries written when a view is selected: the view (and side), and FineTuned off (also for the
 * views that place their own camera, which ignore the camera values).
 */
export function selectViewWrites(view, sideViewLeft) {
    const writes = { View: CONFIG_VIEWS.indexOf(view) >= 0 ? view : DEFAULT_VIEW, FineTuned: false };
    if (sideViewLeft === true || sideViewLeft === false)
        writes.SideViewLeft = sideViewLeft;
    return writes;
}

/** Entries written by "reset to the view": FineTuned off (the stored values stay, ignored). */
export function resetToViewWrites() {
    return { FineTuned: false };
}

/**
 * Entries written when fine-tuning starts from the raw entries `values`: when not yet fine-
 * tuned, the current view's seven values (so untouched parameters keep them), then FineTuned
 * on; when already fine-tuned, only FineTuned.
 */
export function startFineTuningWrites(values) {
    const settings = settingsFromValues(values);
    const writes = {};
    if (!settings.fineTuned) {
        for (const key of CAMERA_KEYS)
            writes[CAMERA_ENTRIES[key]] = settings.camera[key];
    }
    writes.FineTuned = true;
    return writes;
}

// --- Renderer safety ----------------------------------------------------------------

/**
 * Limits that keep the scheduler's inputs inside the camera maths' domain. They are not the
 * user ranges (RANGES): EarthView accepts any finite value inside them.
 * - zoom: above 0 (zoom 0 puts the camera at infinity) and bounded;
 * - fov: strictly between 0° and 180° (tan(fov / 2) finite and positive);
 * - shiftX, shiftY: bounded so that the projection centre stays finite;
 * - orbitSpeed: bounded so that the orbit longitude stays finite;
 * - angles (pitch, heading, tilt, sunOffset) beyond ±ANGLE_LIMIT and longitudes are wrapped
 *   into [−180, 180), which shows the same picture.
 */
export const SAFE_LIMITS = freeze({
    zoom: freeze([0.01, 10000]),
    fov: freeze([1, 179]),
    shift: freeze([-10, 10]),
    lat: freeze([-90, 90]),
    orbitSpeed: freeze([-360, 360]),
    angle: 360,
});

function finiteOr(value, fallback) {
    return typeof value === "number" && Number.isFinite(value) ? value : fallback;
}

function safeAngle(value, fallback) {
    const a = finiteOr(value, fallback);
    return Math.abs(a) > SAFE_LIMITS.angle ? wrap180(a) : a;
}

/**
 * The scheduler's inputs made safe: non-finite numbers replaced (camera parameters by the
 * Whole Earth view's value, the place by 0, the orbit speed, sun offset and frame-rate limits
 * by their defaults) and every value kept within SAFE_LIMITS. Accepts { placeLat, placeLon,
 * zoom, pitch, heading, tilt, fov, shiftX, shiftY, orbitSpeed, sunOffset, maxFps,
 * maxIntervalMs }; returns the same keys, all finite (maxFps and maxIntervalMs positive).
 */
export function safeInputs(inputs) {
    const v = inputs || {};
    const whole = VIEWS.wholeEarth;
    const positiveOr = (value, fallback) => (typeof value === "number" && value > 0 && Number.isFinite(value) ? value : fallback);
    return {
        placeLat: clamp(finiteOr(v.placeLat, 0), SAFE_LIMITS.lat),
        placeLon: wrap180(finiteOr(v.placeLon, 0)),
        zoom: clamp(finiteOr(v.zoom, whole.zoom), SAFE_LIMITS.zoom),
        pitch: safeAngle(v.pitch, whole.pitch),
        heading: safeAngle(v.heading, whole.heading),
        tilt: safeAngle(v.tilt, whole.tilt),
        fov: clamp(finiteOr(v.fov, whole.fov), SAFE_LIMITS.fov),
        shiftX: clamp(finiteOr(v.shiftX, whole.shiftX), SAFE_LIMITS.shift),
        shiftY: clamp(finiteOr(v.shiftY, whole.shiftY), SAFE_LIMITS.shift),
        orbitSpeed: clamp(finiteOr(v.orbitSpeed, DEFAULT_ORBIT_SPEED), SAFE_LIMITS.orbitSpeed),
        sunOffset: safeAngle(v.sunOffset, DEFAULT_SUN_OFFSET),
        maxFps: positiveOr(v.maxFps, DEFAULT_MAX_FPS),
        maxIntervalMs: positiveOr(v.maxIntervalMs, DEFAULT_MAX_INTERVAL_MS),
    };
}
