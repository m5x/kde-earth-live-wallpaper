// SPDX-License-Identifier: MIT
//
// When the International Space Station can next be seen from a place on the ground: the station at
// least 10° above the horizon and in sunlight while the Sun is more than 6° below the horizon
// (nextPass); and when that has to be searched again (passWatch), which EarthView.qml asks once per
// scheduler update.
//
// The rule is ported from Earth Now (https://github.com/Hensobo/earth-now, commit
// 3688d667ab5c31df7db08966ccb49c839b381006), nextVisiblePass in web/iss.js. Copyright (c) 2026
// Henning Sobota, MIT License. The full licence text is in the repository's LICENSE file.
//
// Deliberate deviations (docs/iss.md "Visible passes"):
// - The observer stands on the WGS 84 ellipsoid at sea level, not on a sphere.
// - The scan steps 5 s, not 30 s, and the ends of a pass and its highest point are refined to 0.1 s.
// - passWatch searches again only when the place, the elements or the clock ask for it, not every 5 minutes.
//
// The search looks at the instants from, from + 5 s, from + 10 s … and leaves out those that cannot be
// part of a pass, by two bounds:
// - The Sun's altitude changes at most as fast as the observer's vertical turns against the Sun: at the
//   Earth's turning rate times the cosine of the latitude, plus the change of the Sun's declination
//   (0.41° a day at the equinoxes). While the Sun is at h > −6°, it is not dark for (h + 6°) / rate.
// - The angle at the Earth's centre between the station and the observer's vertical shrinks at most at
//   MAX_CLOSING_RATE. A station at a distance r from the centre is 10° high only within reachDeg(r) of
//   the vertical. While it is farther away by d, it is lower than 10° for d / rate.
// Both hold for any satellite above the ground, so the search finds what a scan of every 5 s finds,
// for every orbit sgp4.mjs parseCsv accepts. A pass that is shorter than 5 s can fall between two
// instants.
//
// The file is an ECMAScript module that Node imports natively and QML imports with
// `import "isspasses.mjs" as IssPasses`. It imports ./astronomy.mjs and ./iss.mjs. No top-level
// await, no `import.meta`, no object spread. Every function is pure: no clock reads, no state.
// Positions are in the Earth-fixed frame of iss.mjs, in Earth radii of 6378.137 km. See
// docs/development.md "ISS modules".

import { DEG, GMST_HOURS_PER_DAY, latLonToVec } from "./astronomy.mjs";
import { WGS84_E2, stationAt, sunDirection, sunlit } from "./iss.mjs";

// --- Constants ------------------------------------------------------------------------

/** The lowest elevation at which the station counts as visible, degrees. */
export const MIN_ELEVATION = 10;
/** The Sun's altitude below which the sky is dark enough, degrees. */
export const DARK_ALTITUDE = -6;
/** How far ahead a pass is searched, milliseconds: 3 days. */
export const SEARCH_MS = 3 * 86400000;
/** After how long a search without a result is repeated, milliseconds: 6 hours. */
export const RETRY_MS = 6 * 3600000;
/**
 * How long after its last visible instant a pass counts as ended, milliseconds. That instant is refined to
 * REFINE_MS from inside the pass, so a search right after it would find the pass's last moment again.
 */
export const ENDED_AFTER_MS = 1000;

/** The step of the scan, and how exactly its results are refined, milliseconds. */
const STEP_MS = 5000, REFINE_MS = 100;
/** How fast the Earth turns, degrees a minute. */
const EARTH_RATE = GMST_HOURS_PER_DAY * 15 / 1440;
/** The fastest change of the Sun's declination, degrees a minute (rounded up). */
const DECLINATION_RATE = 0.0003;
/**
 * The fastest a satellite above the ground closes in on a vertical that turns with the Earth, degrees
 * a minute. Seen from the Earth's centre it moves fastest where it is lowest: skimming the ground at
 * the perigee of an orbit of the largest eccentricity parseCsv accepts (0.02), it would make 4.31° a
 * minute, sqrt(1.02) times the 4.26° of a circle there. The vertical adds at most the Earth's turn.
 */
const MAX_CLOSING_RATE = 4.35 + EARTH_RATE;
/** The Earth's polar radius in equatorial radii: the smallest distance of a place from the centre. */
const POLAR_RADIUS = Math.sqrt(1 - WGS84_E2);
/** The largest angle between a place's vertical and the line from the Earth's centre, degrees (rounded up). */
const MAX_VERTICAL_DEFLECTION = 0.2;
/** What the Earth's oblateness adds to the eccentricity of the mean orbit (rounded up). */
const ECCENTRICITY_MARGIN = 0.002;

// --- The observer ------------------------------------------------------------------------

const dot = (a, b) => a.x * b.x + a.y * b.y + a.z * b.z;

/** A place at sea level on the WGS 84 ellipsoid: { pos, up }, up its vertical. */
function observer(lat, lon) {
    const up = latLonToVec(lat, lon), s = Math.sin(lat * DEG), N = 1 / Math.sqrt(1 - WGS84_E2 * s * s);
    return { up: up, pos: { x: up.x * N, y: up.y * N * (1 - WGS84_E2), z: up.z * N } };
}

/** The elevation of p over the observer's horizon, degrees. */
function elevation(o, p) {
    const d = { x: p.x - o.pos.x, y: p.y - o.pos.y, z: p.z - o.pos.z };
    return Math.asin(dot(d, o.up) / Math.hypot(d.x, d.y, d.z)) / DEG;
}

/**
 * The largest angle at the Earth's centre, degrees, between the observer's vertical and a station at
 * least MIN_ELEVATION high whose distance from the centre is at most r: for the lowest place on the
 * ellipsoid, with the vertical's deflection against it in both terms.
 */
function reachDeg(r) {
    const lowest = MIN_ELEVATION - MAX_VERTICAL_DEFLECTION;
    return Math.acos(POLAR_RADIUS * Math.cos(lowest * DEG) / r) / DEG - lowest + MAX_VERTICAL_DEFLECTION;
}

// --- The search --------------------------------------------------------------------------

/**
 * The next visible pass from the instant from (a Date or Unix ms) over the place lat, lon (degrees):
 * { start, end, maxElevation }, the first and the last visible instant (Unix ms) and the highest
 * elevation between them (degrees), or null when none starts before from + SEARCH_MS or the orbit has
 * decayed. A pass in progress is returned with start equal to from. orbit is sgp4.mjs initOrbit();
 * whether its elements are fresh enough is the caller's question (iss.mjs usableOrbit). Throws
 * TypeError for an invalid instant or a place that is not finite.
 */
export function nextPass(orbit, lat, lon, from) {
    const first = from instanceof Date ? from.getTime() : from;
    if (typeof first !== "number" || !Number.isFinite(first))
        throw new TypeError("isspasses: from must be a Date or a finite number of milliseconds since the Unix epoch");
    if (!Number.isFinite(lat) || !Number.isFinite(lon))
        throw new TypeError("isspasses: the place must be two finite numbers");

    const o = observer(lat, lon), end = first + SEARCH_MS;
    const sunRate = EARTH_RATE * Math.abs(Math.cos(lat * DEG)) + DECLINATION_RATE;
    // Until the next evaluation the station's distance grows at most from perigee to apogee.
    const e = orbit.ecco + ECCENTRICITY_MARGIN, growth = (1 + e) / (1 - e);

    const sunAltitude = (sun) => Math.asin(Math.max(-1, Math.min(1, dot(o.up, sun)))) / DEG;
    /** The station's elevation at t when it is visible, NaN otherwise. */
    const visible = (t) => {
        const station = stationAt(orbit, t);
        if (station === null)
            return NaN;
        const h = elevation(o, station.pos), sun = sunDirection(t);
        return h >= MIN_ELEVATION && sunAltitude(sun) < DARK_ALTITUDE && sunlit(station.pos, sun) >= 0.5 ? h : NaN;
    };
    /** The visible end of the interval between a visible and a hidden instant, to REFINE_MS. */
    const edge = (seen, hidden) => {
        while (Math.abs(hidden - seen) > REFINE_MS) {
            const middle = Math.round((seen + hidden) / 2);
            if (visible(middle) >= MIN_ELEVATION)
                seen = middle;
            else
                hidden = middle;
        }
        return seen;
    };
    /** The highest elevation between a and b, where it rises to one peak at most. */
    const peak = (a, b) => {
        const height = (t) => elevation(o, stationAt(orbit, t).pos);
        while (b - a > REFINE_MS) {
            const third = (b - a) / 3;
            if (height(a + third) < height(b - third))
                a += third;
            else
                b -= third;
        }
        return Math.max(height(a), height(b));
    };

    // The last instant is end itself: a pass that starts within the step before it is in time.
    let t = first;
    for (;;) {
        if (t > end)
            return null;
        let wait = (sunAltitude(sunDirection(t)) - DARK_ALTITUDE) / sunRate;
        if (!(wait > 0)) {
            const station = stationAt(orbit, t);
            if (station === null)
                return null;
            const r = Math.hypot(station.pos.x, station.pos.y, station.pos.z);
            const away = Math.acos(Math.max(-1, Math.min(1, dot(station.pos, o.up) / r))) / DEG;
            wait = (away - reachDeg(r * growth)) / MAX_CLOSING_RATE;
            if (!(wait > 0) && visible(t) >= MIN_ELEVATION)
                break;
        }
        t += Math.max(1, Math.floor(wait * 60000 / STEP_MS)) * STEP_MS;
    }

    const start = t === first ? t : edge(t, t - STEP_MS);
    if (start >= end)
        return null;
    let last = t, top = t, highest = visible(t);
    for (let h = visible(last + STEP_MS); h >= MIN_ELEVATION; h = visible(last + STEP_MS)) {
        last += STEP_MS;
        if (h > highest) {
            highest = h;
            top = last;
        }
    }
    const stop = edge(last, last + STEP_MS);
    return { start: start, end: stop, maxElevation: peak(Math.max(start, top - STEP_MS), Math.min(stop, top + STEP_MS)) };
}

// --- When to search ------------------------------------------------------------------------

/** A coordinate in steps of 0.01°, the exactness with which the place is compared. */
const placeStep = (degrees) => Math.round(degrees * 100);

/** Whether the state of an earlier search still holds for the inputs. */
function holds(state, orbit, lat, lon, timeMs) {
    if (state === null || state.orbit !== orbit || placeStep(state.lat) !== placeStep(lat) || placeStep(state.lon) !== placeStep(lon)
            || timeMs < state.searchedMs)
        return false;
    return state.pass !== null ? timeMs < state.pass.endMs + ENDED_AFTER_MS : timeMs < state.searchedMs + RETRY_MS;
}

/**
 * The next visible pass kept up to date: state is what the last call returned (null at first), orbit the
 * live orbit (null for none), lat and lon the place (degrees) and timeMs the instant (Unix ms). Returns
 * null without an orbit or with a place or an instant that is not finite; the same object while no search is
 * due; otherwise, after one nextPass() from timeMs, a new state { orbit, lat, lon, searchedMs, pass } with
 * pass { startMs, endMs, maxElevation } or null when none starts within SEARCH_MS.
 * A search is due without a state, with another orbit object (new elements), when the place has moved to
 * another 0.01° step, ENDED_AFTER_MS after the end of the pass, RETRY_MS after a search without a result, and
 * when the clock stands before the last search. A clock moved back to an instant after it changes nothing:
 * the pass is still the first one since that search.
 */
export function passWatch(state, { orbit, lat, lon, timeMs }) {
    if (!orbit || !Number.isFinite(lat) || !Number.isFinite(lon) || !Number.isFinite(timeMs))
        return null;
    if (holds(state, orbit, lat, lon, timeMs))
        return state;
    const found = nextPass(orbit, lat, lon, timeMs);
    return {
        orbit: orbit, lat: lat, lon: lon, searchedMs: timeMs,
        pass: found === null ? null : { startMs: found.start, endMs: found.end, maxElevation: found.maxElevation }
    };
}
