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

import { RANGES, CAMERA_KEYS, CAMERA_ENTRIES, CONFIG_BODIES, CONFIG_VIEWS, DEFAULT_BODY, selectViewWrites, resetToViewWrites,
    startFineTuningWrites, settingsFromValues, toFiniteNumber, bodyPlacesWith } from "./config.mjs";
import { ISS_VIEW_IDS, placesOwnCamera } from "./camera.mjs";
import { motionsFor } from "./pacing.mjs";
import { SUN, bodyLook, bodyPlace } from "./bodylook.mjs";
import { CHECK_INTERVALS_MIN } from "./sunimage.mjs";
import { effectiveCloudMode } from "./clouds.mjs";

/** The orbit speed slider's magnitude range, degrees per second (upstream's 0.02 … 3). */
export const SPEED_RANGE = Object.freeze([0.02, 3]);

/** The entries after applying writes to values (neither is changed). */
export function applyWrites(values, writes) {
    return Object.assign({}, values, writes);
}

// --- Body -------------------------------------------------------------------------------------

/**
 * Selecting the body id: { Body: id } for an id of config.mjs CONFIG_BODIES, nothing otherwise.
 * Only Body is written: the Earth's place, the motion, BodyPlaces and every other entry stay, so
 * each body keeps its own last place and a stored motion returns with the body it applies to.
 */
export function selectBody(id) {
    return typeof id === "string" && CONFIG_BODIES.indexOf(id) >= 0 ? { Body: id } : {};
}

/** The body the wallpaper shows for values (config.mjs: an unknown Body shows the Earth). */
export function shownBody(values) {
    return settingsFromValues(values).body;
}

/** Whether the Earth is the body shown. */
export function earthShown(values) {
    return shownBody(values) === DEFAULT_BODY;
}

/** Whether the Sun is the body shown. */
export function sunShown(values) {
    return shownBody(values) === SUN;
}

/**
 * Whether the Place section offers places and coordinates: for every body but the Sun, which looks
 * the same from every side and has no places (upstream shows no place chips for it); the camera then
 * stands over its single place (0, 0).
 */
export function placesApply(values) {
    return !sunShown(values);
}

/**
 * The motions the shown body offers (pacing.mjs motionsFor: "fromEarth" only for the Moon and the
 * planets; "fixed" and "orbit" only for the Sun).
 */
export function motionsShown(values) {
    return motionsFor(shownBody(values));
}

/**
 * The motion the wallpaper uses for values ("fromEarth" with the Earth, "sun" and "fromEarth" with the
 * Sun act as "fixed").
 */
export function effectiveMotion(values) {
    return settingsFromValues(values).motion;
}

/**
 * The place the camera stands over on the shown body other than the Earth ({ id, lat, lon }; id ""
 * for coordinates), as the wallpaper reads it from BodyPlaces; null while the Earth is shown.
 */
export function bodyPlaceOf(values) {
    return settingsFromValues(values).bodyPlace;
}

/**
 * Choosing the named place placeId (bodylook.mjs BODY_PLACES) of body: BodyPlaces with that place
 * as the body's entry and the other bodies' entries kept. Nothing for an unknown body or place.
 */
export function chooseBodyPlace(values, body, placeId) {
    const place = bodyPlace(body, placeId);
    if (place === null)
        return {};
    return { BodyPlaces: bodyPlacesWith(values, body, place) };
}

/**
 * Using manual coordinates on body (not the Earth): BodyPlaces with { id: "", lat, lon } as the
 * body's entry; nothing when the coordinates are not valid (validateCoordinates) or the body is
 * not one of the other bodies.
 */
export function useBodyCoordinates(values, body, lat, lon) {
    if (!validateCoordinates(lat, lon).ok || bodyLook(body) === null)
        return {};
    return { BodyPlaces: bodyPlacesWith(values, body, { id: "", lat: lat, lon: lon }) };
}

/** Whether the band animation switch applies: the shown body has a band flow (Jupiter, Saturn). */
export function bandAnimationAvailable(values) {
    const look = bodyLook(shownBody(values));
    return look !== null && look.flow !== null && look.flow !== undefined;
}

/**
 * Whether the band animation switch shows on: the stored choice (BandAnimation === true), kept while
 * the switch is hidden for a body without bands.
 */
export function bandAnimationOn(values) {
    return values !== null && typeof values === "object" && values.BandAnimation === true;
}

/** Whether the Clouds section's choice applies: clouds are drawn on the Earth only. */
export function cloudsApply(values) {
    return earthShown(values);
}

/**
 * Whether the switch of the finest live clouds can be used: with the Earth, while live clouds are chosen (a
 * missing or unknown mode acts as live). It shows its stored choice either way.
 */
export function fineCloudsAvailable(values) {
    return cloudsApply(values) && effectiveCloudMode(values ? values.Clouds : undefined) === "live";
}

/**
 * Whether the switch of the finest live clouds shows on: the wallpaper's own rule (config.mjs), so only
 * FineClouds false is off and a missing or other value keeps them on.
 */
export function fineCloudsOn(values) {
    return settingsFromValues(values).fineClouds;
}

// --- View and fine-tuning --------------------------------------------------------------------

/**
 * The views the page offers for the shown body, in the page's order: config.mjs CONFIG_VIEWS for the
 * Earth; without the views that place their own camera (the ISS views and Earth & Moon) for another
 * body, since the wallpaper shows them only with the Earth.
 */
export function viewsShown(values) {
    return earthShown(values) ? CONFIG_VIEWS : CONFIG_VIEWS.filter(view => !placesOwnCamera(view));
}

/** Whether an ISS view (ISS Chase, Above the ISS) is shown: only with the Earth. */
export function issViewShown(values) {
    return earthShown(values) && ISS_VIEW_IDS.indexOf(settingsFromValues(values).view) >= 0;
}

/**
 * Whether fine-tuning applies: not while a view that places its own camera (camera.mjs
 * placesOwnCamera) is shown with the Earth. With another body such a stored view acts as Whole Earth,
 * which can be fine-tuned.
 */
export function fineTuningApplies(values) {
    return !(earthShown(values) && placesOwnCamera(settingsFromValues(values).view));
}

/**
 * Whether the Motion section's controls can be used: always but in an ISS view, whose camera flies
 * with the station (in the Earth & Moon view they stay available, with a note).
 */
export function motionApplies(values) {
    return !issViewShown(values);
}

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
 * any move in a view that places its own camera while the Earth is shown (fineTuningApplies). With
 * another body shown such a stored view acts as Whole Earth (config.mjs), so a move there fine-tunes
 * Whole Earth: View wholeEarth is written with the first values.
 */
export function fineTune(values, param, value) {
    const number = toFiniteNumber(value);
    const settings = settingsFromValues(values);
    if (CAMERA_KEYS.indexOf(param) < 0 || number === null || !fineTuningApplies(values))
        return {};
    const clamped = Math.min(RANGES[param][1], Math.max(RANGES[param][0], number));
    const writes = settings.fineTuned ? {} : startFineTuningWrites(values);
    if (placesOwnCamera(settings.view))
        writes.View = settings.viewId;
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

/**
 * Whether the Sun's live-image controls apply: the Sun is the body shown (the wallpaper requests
 * NASA's picture only then; docs/sun-image.md).
 */
export function sunLiveImageAvailable(values) {
    return sunShown(values);
}

/**
 * Whether the live-image switch shows on: the wallpaper's own rule (config.mjs), so only
 * SunLiveImage false is off and a missing or other value keeps it on.
 */
export function sunLiveImageOn(values) {
    return settingsFromValues(values).sunLiveImage;
}

/** The check interval the combo shows, minutes: the wallpaper's rule (30, 60 or 180; anything else 30). */
export function sunCheckIntervalOf(values) {
    return settingsFromValues(values).sunCheckIntervalMin;
}

/** Choosing a check interval: { SunCheckInterval: min } for 30, 60 or 180, nothing otherwise. */
export function selectSunCheckInterval(min) {
    return CHECK_INTERVALS_MIN.indexOf(min) >= 0 ? { SunCheckInterval: min } : {};
}

/**
 * Whether the auroras switch applies: the Earth is the body shown, the Earth & Moon view included
 * (the wallpaper requests NOAA's aurora forecast only then; docs/aurora-data.md).
 */
export function aurorasAvailable(values) {
    return earthShown(values);
}

/**
 * Whether the auroras switch shows on: the wallpaper's own rule (config.mjs), so only Auroras false
 * is off and a missing or other value keeps them on. The stored choice is kept while the switch is
 * hidden.
 */
export function aurorasOn(values) {
    return settingsFromValues(values).auroras;
}

/**
 * Whether the space station's controls apply: the Earth is the body shown, in every view (the wallpaper
 * requests the station's orbit only then; docs/iss-data.md).
 */
export function issAvailable(values) {
    return earthShown(values);
}

/**
 * Whether the station switch shows on: the wallpaper's own rule (config.mjs), so only Iss false is off
 * and a missing or other value keeps it on. The stored choice is kept while the switch is hidden.
 */
export function issOn(values) {
    return settingsFromValues(values).iss;
}

/** Whether the switch of the station's path shows on: only IssPath false is off (config.mjs). */
export function issPathOn(values) {
    return settingsFromValues(values).issPath;
}

/**
 * Whether the switch of the station's path can be used: with the Earth, while the station is on or an
 * ISS view is shown (Above the ISS draws the path whatever Iss says). It shows its stored choice either
 * way.
 */
export function issPathAvailable(values) {
    return issAvailable(values) && (issOn(values) || issViewShown(values));
}

/**
 * Whether the detail tiles' controls apply: the Earth is the body shown, in every view (the wallpaper
 * draws the tiles only in its close views; docs/settings.md).
 */
export function detailTilesAvailable(values) {
    return earthShown(values);
}

/**
 * Whether the detail tiles' switch shows on: the wallpaper's own rule (config.mjs), so only DetailTiles
 * false is off and a missing or other value keeps them on. The stored choice is kept while the switch is
 * hidden.
 */
export function detailTilesOn(values) {
    return settingsFromValues(values).detailTiles;
}
