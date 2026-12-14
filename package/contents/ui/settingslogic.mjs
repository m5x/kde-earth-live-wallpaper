// SPDX-License-Identifier: MIT
//
// The write rules of the settings page (contents/ui/config.qml): each function takes the current
// configuration values where it needs them and returns the entries to write, as an object of
// main.xml entry names to values. The page applies them to its cfg_ properties; the wallpaper
// reads the same entries through config.mjs settingsFromValues, so page and runtime agree. Also
// the slider mappings (logarithmic zoom and orbit speed) and the coordinate validation. Every
// function is pure: no clock reads, no state, no QML globals. See docs/settings.md and
// docs/camera.md "The settings page's writes".
//
// The slider ranges, the logarithmic zoom and speed sliders and "min per orbit" follow Earth Now
// (https://github.com/Hensobo/earth-now, commit 3688d667ab5c31df7db08966ccb49c839b381006):
// cameraSection, the speed slider and slider(_:_:_:log:format:) of SettingsView in
// app/main.swift. Copyright (c) 2026 Henning Sobota, MIT License. The full licence text is in the
// repository's LICENSE file.
//
// The file is an ECMAScript module that Node imports natively and QML imports with
// `import "settingslogic.mjs" as Logic`. No top-level await, no `import.meta`.

import { RANGES, CAMERA_KEYS, CAMERA_ENTRIES, selectViewWrites, resetToViewWrites, startFineTuningWrites,
    settingsFromValues, toFiniteNumber } from "./config.mjs";
import { EARTH_MOON_VIEW } from "./camera.mjs";

/** The orbit speed slider's magnitude range, degrees per second (upstream's 0.02 … 3). */
export const SPEED_RANGE = Object.freeze([0.02, 3]);

/** The entries after applying writes to values (neither is changed). */
export function applyWrites(values, writes) {
    return Object.assign({}, values, writes);
}

// --- View and fine-tuning --------------------------------------------------------------------

/**
 * Selecting a view: View, FineTuned false, and SideViewLeft when left is a boolean (the Side
 * View's Earth position); other views leave SideViewLeft as it is.
 */
export function selectView(values, viewId, left) {
    return selectViewWrites(viewId, left);
}

/**
 * Moving a fine-tuning control of the camera parameter param (a config.mjs CAMERA_KEYS key) to
 * value: clamped to RANGES. Not yet fine-tuned: the current view's seven values first (so the
 * other parameters keep them), the moved parameter, and FineTuned true. Already fine-tuned: only
 * the moved parameter. An unknown parameter or a non-finite value writes nothing, and so does
 * any move in the Earth & Moon view, which places its own camera.
 */
export function fineTune(values, param, value) {
    const number = toFiniteNumber(value);
    if (CAMERA_KEYS.indexOf(param) < 0 || number === null || settingsFromValues(values).view === EARTH_MOON_VIEW)
        return {};
    const clamped = Math.min(RANGES[param][1], Math.max(RANGES[param][0], number));
    const writes = settingsFromValues(values).fineTuned ? {} : startFineTuningWrites(values);
    writes[CAMERA_ENTRIES[param]] = clamped;
    return writes;
}

/** "Reset to the view": FineTuned false. */
export function resetToView() {
    return resetToViewWrites();
}

/** The camera the wallpaper shows for values (the effective values the sliders show). */
export function effectiveCamera(values) {
    return settingsFromValues(values).camera;
}

// --- Logarithmic sliders ----------------------------------------------------------------------

/** The position in [0, 1] of value on a logarithmic slider over [min, max] (clamped). */
export function logPosition(value, min, max) {
    const v = Math.min(max, Math.max(min, value));
    return Math.log(v / min) / Math.log(max / min);
}

/** The value at position pos (clamped to [0, 1]) of a logarithmic slider over [min, max]. */
export function logValue(pos, min, max) {
    const p = Math.min(1, Math.max(0, pos));
    return min * Math.pow(max / min, p);
}

/** The zoom at a position of the zoom slider (logarithmic over RANGES.zoom). */
export function zoomFromSlider(pos) {
    return logValue(pos, RANGES.zoom[0], RANGES.zoom[1]);
}

/** The zoom slider's position for a zoom. */
export function sliderFromZoom(zoom) {
    return logPosition(zoom, RANGES.zoom[0], RANGES.zoom[1]);
}

/**
 * The orbit speed (degrees per second) at a position of the speed slider (logarithmic over
 * SPEED_RANGE), positive (eastward) when east is true, negative otherwise.
 */
export function speedFromSlider(pos, east) {
    const magnitude = logValue(pos, SPEED_RANGE[0], SPEED_RANGE[1]);
    return east ? magnitude : -magnitude;
}

/** The speed slider's position for an orbit speed (its magnitude, clamped to SPEED_RANGE). */
export function sliderFromSpeed(speed) {
    const number = toFiniteNumber(speed);
    return logPosition(Math.abs(number === null ? 0 : number), SPEED_RANGE[0], SPEED_RANGE[1]);
}

/** Whether an orbit speed moves east (zero counts as east). */
export function isEastward(speed) {
    const number = toFiniteNumber(speed);
    return number === null || number >= 0;
}

/** Minutes per orbit at an orbit speed (360° / |speed|), Infinity when the speed is 0. */
export function minutesPerOrbit(speed) {
    const number = Math.abs(toFiniteNumber(speed) || 0);
    return number > 0 ? 360 / number / 60 : Infinity;
}

// --- Place ----------------------------------------------------------------------------------

/** Choosing a city of the city list ({ name, lat, lon }, citysearch.mjs). */
export function chooseCity(city) {
    return { PlaceChosen: true, PlaceName: city.name, PlaceLatitude: city.lat, PlaceLongitude: city.lon };
}

/** Choosing a quick place (place.mjs QUICK_PLACES) under its (translated) display name. */
export function chooseQuickPlace(place, displayName) {
    return { PlaceChosen: true, PlaceName: displayName, PlaceLatitude: place.lat, PlaceLongitude: place.lon };
}

/**
 * Validates manual coordinates (numbers; NaN for text that is not a number in the locale):
 * { ok, latError, lonError }, an error being a non-finite value or a latitude outside
 * [−90, 90] or a longitude outside [−180, 180].
 */
export function validateCoordinates(lat, lon) {
    const latError = !(typeof lat === "number" && Number.isFinite(lat) && lat >= -90 && lat <= 90);
    const lonError = !(typeof lon === "number" && Number.isFinite(lon) && lon >= -180 && lon <= 180);
    return { ok: !latError && !lonError, latError: latError, lonError: lonError };
}

/** Using manual coordinates under the given name; nothing when they are not valid. */
export function useCoordinates(lat, lon, name) {
    if (!validateCoordinates(lat, lon).ok)
        return {};
    return { PlaceChosen: true, PlaceName: name, PlaceLatitude: lat, PlaceLongitude: lon };
}

/** Returning to the default place derived from the system: PlaceChosen false. */
export function useDefaultPlace() {
    return { PlaceChosen: false };
}

// --- Display --------------------------------------------------------------------------------

/**
 * Whether the night sky switch shows on: the wallpaper's own rule (config.mjs), so only
 * NightSky false is off and a missing or other value keeps the night sky on.
 */
export function nightSkyOn(values) {
    return settingsFromValues(values).nightSky;
}

/**
 * Whether the constellations switch shows on: the wallpaper's own rule (config.mjs), so only
 * SkyLabels true is on. The stored choice is shown whether or not the night sky is on.
 */
export function skyLabelsOn(values) {
    return settingsFromValues(values).skyLabels;
}

/**
 * Whether the constellations switch can be used: only while the night sky is on, since the
 * wallpaper draws the constellations only over the night sky.
 */
export function skyLabelsAvailable(values) {
    return nightSkyOn(values);
}
