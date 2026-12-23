// SPDX-License-Identifier: MIT
//
// The International Space Station in Earth Live's frames: where it is at an instant, where it stands
// over the globe's maps, whether the Sun lights it and the globe hides it, where its marker, its label
// and its path stand in a picture, the cameras of the two ISS views, the orbit flown without live data,
// and how old an element set may be.
//
// Ported in parts from Earth Now (https://github.com/Hensobo/earth-now, commit
// 3688d667ab5c31df7db08966ccb49c839b381006): at, update (the Earth's shadow) and frame in
// web/iss.js, updateIssCamera and placeIssLabel (the globe in front of the station) in
// web/index.html; the marker's size and the path's span are from web/iss.js lines 29–62, the label's
// place from web/index.html placeIssLabel. Copyright (c) 2026 Henning Sobota, MIT License. The full licence text is in the
// repository's LICENSE file.
//
// Deliberate deviations (docs/decisions.md "ISS", docs/iss.md):
// - The station is shown over its geodetic latitude and longitude at its height above the WGS 84
//   ellipsoid (stationShown). The globe is a sphere whose maps are in geodetic latitude, so the
//   station's direction from the Earth's centre, which upstream uses, is up to about 20 km off.
// - The field of view of the ISS views spans the shorter side of the frame, as in every view of this
//   project; upstream's spans the height.
// - The path is a curve through 32 points instead of 140 straight pieces, and the label goes to the
//   marker's left where it would leave the frame and stays inside the frame vertically.
// - The orbit comes from this project's sgp4.mjs, and the orbit flown without live data has no drag.
//
// Frame: Earth-fixed, the layout of astronomy.mjs latLonToVec (y = north pole, lon 0 → +x, lon +90°
// east → −z), in Earth radii of 6378.137 km (BODY_RADII_KM.earth), velocities in Earth radii a
// second against the turning Earth. SGP4's frame TEME is turned into it by the Greenwich mean
// sidereal time; polar motion and UT1 − UTC are ignored.
//
// The file is an ECMAScript module that Node imports natively and QML imports with
// `import "iss.mjs" as Iss`. It imports ./astronomy.mjs, ./camera.mjs and ./sgp4.mjs. No top-level
// await, no `import.meta`, no object spread. Every function is pure: no clock reads, no state. Time
// arguments are a Date or a finite number of milliseconds since the Unix epoch (UTC); anything else
// throws TypeError. See docs/development.md "ISS modules".

import { BODY_RADII_KM, DEG, GMST_HOURS_PER_DAY, gmstDegOfDate, latLonToVec, subsolarOfDate } from "./astronomy.mjs";
import { cameraBasis, paramsFromBasis, projectToScreen } from "./camera.mjs";
import { initOrbit, propagate } from "./sgp4.mjs";

// --- Constants ------------------------------------------------------------------------

/** One Earth radius in kilometres. */
const RADIUS_KM = BODY_RADII_KM.earth;
/** How fast the Earth-fixed frame turns, radians a second. */
const EARTH_RATE = GMST_HOURS_PER_DAY * 15 * DEG / 86400;
const FLATTENING = 1 / 298.257223563;
/** The square of the eccentricity of the WGS 84 ellipsoid. */
export const WGS84_E2 = FLATTENING * (2 - FLATTENING);
/** The soft edge of the Earth's shadow: distances from its axis, Earth radii (upstream). */
const SHADOW_INNER = 0.996, SHADOW_OUTER = 1.004;

// --- Vectors --------------------------------------------------------------------------

const vec = (x, y, z) => ({ x: x, y: y, z: z });
const add = (a, b) => vec(a.x + b.x, a.y + b.y, a.z + b.z);
const sub = (a, b) => vec(a.x - b.x, a.y - b.y, a.z - b.z);
const scale = (a, s) => vec(a.x * s, a.y * s, a.z * s);
const dot = (a, b) => a.x * b.x + a.y * b.y + a.z * b.z;
const cross = (a, b) => vec(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x);
const length = (a) => Math.hypot(a.x, a.y, a.z);
const unit = (a) => scale(a, 1 / length(a));

// --- Position -------------------------------------------------------------------------

/**
 * The station's true position and velocity at the instant, { pos, vel }, in the Earth-fixed frame, or
 * null when the orbit has none (decayed). orbit is sgp4.mjs initOrbit().
 */
export function stationAt(orbit, time) {
    const s = propagate(orbit, time);
    if (s === null)
        return null;
    const g = gmstDegOfDate(time) * DEG, c = Math.cos(g), sn = Math.sin(g);
    const x = (s.x * c + s.y * sn) / RADIUS_KM, y = (s.y * c - s.x * sn) / RADIUS_KM;
    const vx = (s.vx * c + s.vy * sn) / RADIUS_KM + EARTH_RATE * y;
    const vy = (s.vy * c - s.vx * sn) / RADIUS_KM - EARTH_RATE * x;
    return { pos: vec(x, s.z / RADIUS_KM, -y), vel: vec(vx, s.vz / RADIUS_KM, -vy) };
}

/**
 * The geodetic place on the WGS 84 ellipsoid under a point of the Earth-fixed frame:
 * { lat, lon, altKm }, degrees (lon east-positive, −180 to 180) and kilometres above the ellipsoid.
 */
export function geodetic(pos) {
    const X = pos.x, Y = -pos.z, Z = pos.y, p = Math.hypot(X, Y);
    let lat = Math.atan2(Z, p * (1 - WGS84_E2));
    for (let i = 0; i < 4; ++i) {
        const s = Math.sin(lat);
        lat = Math.atan2(Z + WGS84_E2 * s / Math.sqrt(1 - WGS84_E2 * s * s), p);
    }
    const s = Math.sin(lat);
    const alt = p * Math.cos(lat) + Z * s - Math.sqrt(1 - WGS84_E2 * s * s);
    return { lat: lat / DEG, lon: Math.atan2(Y, X) / DEG, altKm: alt * RADIUS_KM };
}

/** The point over the globe that stands on the map where pos stands over the ellipsoid. */
function mapPlace(pos) {
    const g = geodetic(pos);
    return scale(latLonToVec(g.lat, g.lon), 1 + g.altKm / RADIUS_KM);
}

/** The place (Earth radii) of stationShown() alone, without the velocity; null as stationAt. */
export function placeShown(orbit, time) {
    const s = stationAt(orbit, time);
    return s === null ? null : mapPlace(s.pos);
}

/**
 * The station as the globe shows it at the instant, { pos, vel }, or null as stationAt: over its
 * geodetic latitude and longitude, at its height above the unit sphere. For everything that is drawn;
 * what an observer on the ground sees follows from stationAt.
 */
export function stationShown(orbit, time) {
    const s = stationAt(orbit, time);
    if (s === null)
        return null;
    // The place moves with the position: the central difference over one second each way.
    const ahead = mapPlace(add(s.pos, s.vel)), behind = mapPlace(sub(s.pos, s.vel));
    return { pos: mapPlace(s.pos), vel: scale(sub(ahead, behind), 0.5) };
}

/**
 * The local frame of a station { pos, vel }: { up, forward, right }, orthonormal. up points away from
 * the Earth's centre, forward along the ground track, right to starboard.
 */
export function localFrame(station) {
    const up = unit(station.pos), forward = unit(sub(station.vel, scale(up, dot(station.vel, up))));
    return { up: up, forward: forward, right: cross(forward, up) };
}

// --- Light and visibility ----------------------------------------------------------------

/** The Sun's direction at the instant, Earth-fixed, unit. */
export function sunDirection(time) {
    const p = subsolarOfDate(time);
    return latLonToVec(p.lat, p.lon);
}

/**
 * How much sunlight reaches a point (Earth radii), 0 to 1: the Earth's shadow is a cylinder of radius
 * 1 around the axis opposite sunDir, its edge a smooth step from 0.996 to 1.004.
 */
export function sunlit(pos, sunDir) {
    const s = dot(pos, sunDir);
    if (s >= 0)
        return 1;
    const d = length(sub(pos, scale(sunDir, s)));
    const t = Math.max(0, Math.min(1, (d - SHADOW_INNER) / (SHADOW_OUTER - SHADOW_INNER)));
    return t * t * (3 - 2 * t);
}

/** True while the globe (the unit sphere) stands between the eye and the point p, both outside it. */
export function hiddenByGlobe(eye, p) {
    const d = sub(p, eye), distance = length(d), u = scale(d, 1 / distance);
    const b = dot(eye, u), disc = b * b - dot(eye, eye) + 1;
    if (disc <= 0)
        return false;
    const t = -b - Math.sqrt(disc);
    return t > 0 && t < distance;
}

// --- Marker, label and path ----------------------------------------------------------------
// Lengths named PX are logical pixels (upstream's CSS pixels). A frame is width × height pixels of the
// caller's choice, item or device pixels; the scale says how many of them one logical pixel has.

/** The side of the marker's square, logical px. */
export const MARKER_PX = 16;
/** The label's distance from the marker's centre, logical px. */
export const LABEL_GAP_PX = 11;
/** The free space the label keeps from the frame's right edge before it goes to the left, logical px. */
const LABEL_EDGE_PX = 4;
/** The path's span: minutes before and after the instant. */
export const PATH_BACK_MIN = 45, PATH_AHEAD_MIN = 95;
/** The path's points: the drawn ones and one beyond each end, which the curve needs. */
export const PATH_POINTS = 32;
/** The time between two of the path's points, minutes. */
const PATH_STEP_MIN = (PATH_BACK_MIN + PATH_AHEAD_MIN) / (PATH_POINTS - 3);

/**
 * The marker at the instant in a frame of width × height pixels: { x, y, shown }, its centre in the
 * frame's pixels. camera is a camera.mjs params object, pixelScale the frame's pixels per logical
 * pixel. shown is true while the station is in front of the camera, the marker's square meets the
 * frame and the globe does not hide the station. Where the station is not in front of the camera or
 * the orbit has none (decayed), x and y are 0.
 */
export function markerAt(orbit, time, camera, width, height, pixelScale) {
    const place = placeShown(orbit, time), p = place === null ? null : projectToScreen(place, camera, width, height);
    if (p === null || !p.inFront)
        return { x: 0, y: 0, shown: false };
    const half = MARKER_PX / 2 * pixelScale;
    const inFrame = p.x + half > 0 && p.x - half < width && p.y + half > 0 && p.y - half < height;
    return { x: p.x, y: p.y, shown: inFrame && !hiddenByGlobe(cameraBasis(camera).position, place) };
}

/**
 * The points of the station's path around the instant as 3 · PATH_POINTS numbers (x, y, z of each,
 * Earth radii, as stationShown places the station), evenly spaced in time: the second point is the
 * path's start, PATH_BACK_MIN before the instant, the last but one its end, PATH_AHEAD_MIN after it.
 * null when the orbit has no position at one of them.
 */
export function pathPoints(orbit, time) {
    const ms = time instanceof Date ? time.getTime() : time, out = [];
    for (let i = 0; i < PATH_POINTS; ++i) {
        const p = placeShown(orbit, ms + (-PATH_BACK_MIN + (i - 1) * PATH_STEP_MIN) * 60000);
        if (p === null)
            return null;
        out.push(p.x, p.y, p.z);
    }
    return out;
}

/**
 * Where the label of labelWidth × labelHeight stands beside the marker { x, y } in a frame of
 * width × height, all in the same pixels, scale of them to a logical pixel: { x, y, flipped }, its
 * top-left corner. It starts LABEL_GAP_PX right of the marker's centre; where it would come nearer than
 * LABEL_EDGE_PX to the right edge it ends LABEL_GAP_PX left of it (flipped). It is centred on the
 * marker vertically and kept inside the frame.
 */
export function labelPlace(marker, labelWidth, labelHeight, width, height, scale) {
    const gap = LABEL_GAP_PX * scale;
    const flipped = marker.x + gap + labelWidth + LABEL_EDGE_PX * scale > width;
    return {
        x: flipped ? marker.x - gap - labelWidth : marker.x + gap,
        y: Math.max(0, Math.min(height - labelHeight, marker.y - labelHeight / 2)),
        flipped: flipped,
    };
}

// --- The ISS views ---------------------------------------------------------------------------

/**
 * The cameras of the two ISS views (upstream's numbers). back, up and right place the camera relative
 * to the station, in kilometres of its local frame: behind it, above it, to its right. The camera
 * looks along the unit vector of look.station times the unit vector to the station, look.forward
 * times forward and look.up times up. imageUp names the direction of the local frame that points up
 * in the picture. fov spans the shorter side of the frame, degrees. The station's model is drawn
 * modelScale times its true size.
 */
export const ISS_VIEWS = Object.freeze({
    issChase: Object.freeze({
        back: 1150, up: 900, right: 160,
        look: Object.freeze({ station: 1, forward: 0.32, up: 0.1 }), imageUp: "up",
        fov: 50, modelScale: 4300,
    }),
    issAbove: Object.freeze({
        back: 300, up: 2500, right: 0,
        look: Object.freeze({ station: 0, forward: 0.12, up: -1 }), imageUp: "forward",
        fov: 40, modelScale: 3800,
    }),
});

/** The frame used while the size is not known, as in earthmoon.mjs: 16:9 landscape. */
const FALLBACK_WIDTH = 1920, FALLBACK_HEIGHT = 1080;

/**
 * The camera of an ISS view as camera.mjs parameters for a frame of width × height pixels, through
 * paramsFromBasis (shift 0). view is a key of ISS_VIEWS; anything else throws RangeError. station is
 * stationShown() at the instant. A width or height that is not positive and finite stands for a
 * 1920 × 1080 frame.
 */
export function issViewParams(view, station, width, height) {
    if (!Object.prototype.hasOwnProperty.call(ISS_VIEWS, view))
        throw new RangeError("iss: unknown view " + view);
    const sized = Number.isFinite(width) && Number.isFinite(height) && width > 0 && height > 0;
    const w = sized ? width : FALLBACK_WIDTH, h = sized ? height : FALLBACK_HEIGHT;

    const v = ISS_VIEWS[view], f = localFrame(station);
    const offset = add(add(scale(f.forward, -v.back), scale(f.up, v.up)), scale(f.right, v.right));
    const position = add(station.pos, scale(offset, 1 / RADIUS_KM));
    const toStation = scale(unit(offset), -v.look.station);
    const forward = unit(add(add(toStation, scale(f.forward, v.look.forward)), scale(f.up, v.look.up)));
    const right = unit(cross(forward, f[v.imageUp]));
    return paramsFromBasis({
        position: position, forward: forward, up: cross(right, forward),
        focal: Math.min(w, h) / 2 / Math.tan(v.fov * DEG / 2),
    }, w, h);
}

// --- Which orbit ----------------------------------------------------------------------------

/**
 * The orbit the ISS views fly without live elements: a real element set of the station (CelesTrak,
 * epoch 2026-12-22T13:02:23.767Z) with its drag set to 0, so that it stays an orbit for decades. It
 * is a typical orbit, not the station's position, and stands for nothing else than those views.
 */
export const FALLBACK_ELEMENTS = Object.freeze({
    catalog: 25544, epochMs: Date.UTC(2026, 11, 22, 13, 2, 23, 767), bstar: 0,
    incl: 51.6323, raan: 87.8343, ecc: 0.000676, argp: 155.6488, ma: 204.4821, n: 15.49957443,
});
/** The fallback orbit for stationAt and stationShown. usableOrbit's age limit is not for it. */
export const FALLBACK_ORBIT = initOrbit(FALLBACK_ELEMENTS);

/** The largest age of an element set the station is shown with, milliseconds: 14 days. */
export const MAX_ELEMENTS_AGE_MS = 14 * 86400000;

/**
 * The orbit of an element set when it can be shown at the instant now: initOrbit(elements), or null
 * when the epoch is more than MAX_ELEMENTS_AGE_MS from now, before or after it, or when elements is
 * not an element set initOrbit accepts (null and undefined included).
 */
export function usableOrbit(elements, now) {
    const ms = now instanceof Date ? now.getTime() : now;
    if (typeof ms !== "number" || !Number.isFinite(ms))
        throw new TypeError("iss: now must be a Date or a finite number of milliseconds since the Unix epoch");
    let orbit;
    try {
        orbit = initOrbit(elements);
    } catch (error) {
        if (error instanceof RangeError)
            return null;
        throw error;
    }
    return Math.abs(ms - orbit.epochMs) <= MAX_ELEMENTS_AGE_MS ? orbit : null;
}
