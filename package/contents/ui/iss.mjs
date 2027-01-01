// SPDX-License-Identifier: MIT
//
// The International Space Station in Earth Live's frames: where it is at an instant, where it stands
// over the globe's maps, whether the Sun lights it and the globe hides it, where its marker, its label
// and its path stand in a picture, the cameras of the two ISS views, the joints, the light and the
// camera of the station's model, the orbit flown without live data, how old an element set may be, and
// which orbit an ISS view flies.
//
// Ported in parts from Earth Now (https://github.com/Hensobo/earth-now, commit
// 3688d667ab5c31df7db08966ccb49c839b381006): at, update (the Earth's shadow) and frame in
// web/iss.js, updateIssCamera and placeIssLabel (the globe in front of the station) in
// web/index.html; the marker's size and the path's span are from web/iss.js lines 29–62, the label's
// place from web/index.html placeIssLabel, the strength of the model's lights from web/iss.js pose.
// Copyright (c) 2026 Henning Sobota, MIT License. The full licence text is in the repository's LICENSE
// file.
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
// - The model's wings face the Sun exactly, by a formula (arrayAngles); upstream searches the angles in
//   steps of 2°. Its lights are four terms of one formula without highlights, and the station's own lamps
//   and the Cupola's glow are left out.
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
 * The points of pathPoints() for the path's shader (shaders/isspath.vert): PATH_POINTS / 4 arrays of 16
 * numbers in the row order of Qt.matrix4x4. Column c of matrix m is point 4 · m + c: x, y, z and, in the
 * fourth row, its distance from the Earth's centre.
 */
export function pathMatrices(points) {
    const out = [];
    for (let first = 0; first < points.length; first += 12) {
        const m = [];
        for (let c = 0; c < 4; ++c) {
            const x = points[first + 3 * c], y = points[first + 3 * c + 1], z = points[first + 3 * c + 2];
            m[c] = x;
            m[4 + c] = y;
            m[8 + c] = z;
            m[12 + c] = Math.hypot(x, y, z);
        }
        out.push(m);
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

/** The view's entry of ISS_VIEWS; anything else than its keys throws RangeError. */
function viewOf(view) {
    if (!Object.prototype.hasOwnProperty.call(ISS_VIEWS, view))
        throw new RangeError("iss: unknown view " + view);
    return ISS_VIEWS[view];
}

/**
 * How the camera of a view (viewOf) stands to a station with the local frame f: { offset, forward,
 * right, up }, the offset from the station in kilometres and the unit axes of the picture, in the frame
 * f is given in.
 */
function viewBasis(v, f) {
    const offset = add(add(scale(f.forward, -v.back), scale(f.up, v.up)), scale(f.right, v.right));
    const toStation = scale(unit(offset), -v.look.station);
    const forward = unit(add(add(toStation, scale(f.forward, v.look.forward)), scale(f.up, v.look.up)));
    const right = unit(cross(forward, f[v.imageUp]));
    return { offset: offset, forward: forward, right: right, up: cross(right, forward) };
}

/**
 * The focal length of an ISS view in a frame of width × height pixels, in those pixels: fov spans the
 * shorter side. An unknown view throws RangeError.
 */
export function viewFocal(view, width, height) {
    return Math.min(width, height) / 2 / Math.tan(viewOf(view).fov * DEG / 2);
}

/**
 * The camera of an ISS view as camera.mjs parameters for a frame of width × height pixels, through
 * paramsFromBasis (shift 0). view is a key of ISS_VIEWS; anything else throws RangeError. station is
 * stationShown() at the instant. A width or height that is not positive and finite stands for a
 * 1920 × 1080 frame.
 */
export function issViewParams(view, station, width, height) {
    const b = viewBasis(viewOf(view), localFrame(station));
    const sized = Number.isFinite(width) && Number.isFinite(height) && width > 0 && height > 0;
    const w = sized ? width : FALLBACK_WIDTH, h = sized ? height : FALLBACK_HEIGHT;
    return paramsFromBasis({
        position: add(station.pos, scale(b.offset, 1 / RADIUS_KM)), forward: b.forward, up: b.up,
        focal: viewFocal(view, w, h),
    }, w, h);
}

// --- The station's model ---------------------------------------------------------------------
// The model frame: metres, x = flight direction, y = zenith, z = starboard, its origin the station's
// point. Its parts hang on eleven joints: 0 the body, 1 the port and 6 the starboard outer truss, which
// turn about the truss (the alpha joints, z through the origin), 2 to 5 and 7 to 10 the wings on them,
// each turning about its mast (the beta joints, parallel to x in the file's pose). The mesh and the
// wings' pivots (WINGS) are in ../data/iss-model.mjs.

/** The model's joints. */
const JOINT_COUNT = 11, PORT_TRUSS = 1, STARBOARD_TRUSS = 6;

/** A direction of the Earth-fixed frame in the model frame of a station with the localFrame() f. */
export function toModelFrame(f, direction) {
    return vec(dot(direction, f.forward), dot(direction, f.up), dot(direction, f.right));
}

/**
 * The angles of the joints that turn every wing's cells to the Sun: { alpha, betaPlus, betaMinus },
 * radians. sun is the unit direction to the Sun in the model frame. The masts turn perpendicular to the
 * Sun, along z × sun, and each wing turns about its mast until its cells look at the Sun: by betaPlus
 * where they look along +z in the file's pose, by betaMinus where they look along −z.
 */
export function arrayAngles(sun) {
    const alpha = Math.atan2(sun.x, -sun.y);
    // The Sun with the alpha turn undone: (0, y, sun.z).
    const y = sun.y * Math.cos(alpha) - sun.x * Math.sin(alpha);
    return { alpha: alpha, betaPlus: Math.atan2(-y, sun.z), betaMinus: Math.atan2(y, -sun.z) };
}

/**
 * The turns of the eleven joints for the Sun's direction (arrayAngles), as row-major 4×4 matrices
 * (arrays of 16) that take the file's pose to the turned one. wings is WINGS of ../data/iss-model.mjs:
 * { id, side, x, y, z, cells } of each wing, its joint, its truss's joint, the pivot of its mast and the
 * sign of z its cells look along in the file's pose.
 */
export function jointMatrices(sun, wings) {
    const a = arrayAngles(sun), c = Math.cos(a.alpha), s = Math.sin(a.alpha), out = [];
    for (let i = 0; i < JOINT_COUNT; ++i) {
        out.push(i === PORT_TRUSS || i === STARBOARD_TRUSS
            ? [c, -s, 0, 0, s, c, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1] : [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]);
    }
    for (const wing of wings) {
        const beta = wing.cells > 0 ? a.betaPlus : a.betaMinus, cb = Math.cos(beta), sb = Math.sin(beta);
        // The turn about the line parallel to x through the pivot, then the truss's turn.
        const ty = wing.y - cb * wing.y + sb * wing.z, tz = wing.z - sb * wing.y - cb * wing.z;
        out[wing.id] = [c, -s * cb, s * sb, -s * ty, s, c * cb, -c * sb, c * ty, 0, sb, cb, tz, 0, 0, 0, 1];
    }
    return out;
}

const smoothstep = (a, b, x) => {
    const t = Math.max(0, Math.min(1, (x - a) / (b - a)));
    return t * t * (3 - 2 * t);
};

/**
 * The strength of the light on the model, { sun, fill, earth, camera }: the Sun's, a little from
 * everywhere, the light the Earth throws up from below and a soft one from the camera's side, so that the
 * unlit side and the station in the Earth's shadow can be seen. sun and toCamera are unit directions in
 * the model frame, lit is sunlit() at the station, which carries the soft edge of the Earth's shadow.
 */
export function stationLight(sun, toCamera, lit) {
    const night = 1 - lit;
    // 1 over the night side of the Earth, and 1 while the camera looks at the unlit side.
    const dark = Math.max(night, 1 - smoothstep(-0.1, 0.12, sun.y));
    const back = Math.max(0, Math.min(1, (0.5 - dot(toCamera, sun)) / 0.8));
    return {
        sun: 4.5 * lit / Math.PI,
        fill: ((0.35 + 0.45 * dark) * lit + 0.13 * night) / Math.PI,
        earth: (lit * (0.4 + 1.4 * Math.max(0, sun.y)) + 0.15 * night) / Math.PI,
        camera: (3.8 * lit * back * (0.3 + 0.7 * dark) + 0.42 * night) / Math.PI,
    };
}

/**
 * The camera of an ISS view in the model frame: { eye, forward, right, up }, the eye in metres of the
 * model, which is drawn modelScale times its true size. It is the same at every instant. An unknown view
 * throws RangeError.
 */
export function modelCamera(view) {
    const v = viewOf(view), b = viewBasis(v, { forward: vec(1, 0, 0), up: vec(0, 1, 0), right: vec(0, 0, 1) });
    return { eye: scale(b.offset, 1000 / v.modelScale), forward: b.forward, right: b.right, up: b.up };
}

/**
 * The rectangle of an item of width × height that holds the model in every pose: { x, y, width, height }
 * in item pixels, on whole device pixels, inside the item, with one device pixel to spare around box; all
 * 0 for an item without area. box is [left, top, right, bottom] around the station's point in the picture,
 * pixels at a shorter side of 2160 (MODEL_BOX of ../data/iss-model.mjs). An unknown view throws RangeError.
 */
export function modelRect(view, box, width, height, devicePixelRatio) {
    const c = modelCamera(view);
    if (!(width > 0 && height > 0))
        return { x: 0, y: 0, width: 0, height: 0 };
    const dpr = devicePixelRatio > 0 ? devicePixelRatio : 1;
    const toStation = scale(c.eye, -1), depth = dot(toStation, c.forward), focal = viewFocal(view, width, height);
    const x = width / 2 + dot(toStation, c.right) / depth * focal, y = height / 2 - dot(toStation, c.up) / depth * focal;
    const k = Math.min(width, height) / 2160;
    // The item's whole device pixels; a size that is one up to rounding counts as whole.
    const w = Math.floor(width * dpr + 1e-6), h = Math.floor(height * dpr + 1e-6);
    const from = (v, limit) => Math.max(0, Math.min(limit, Math.floor(v * dpr) - 1));
    const to = (v, limit) => Math.max(0, Math.min(limit, Math.ceil(v * dpr) + 1));
    const x0 = from(x + box[0] * k, w), y0 = from(y + box[1] * k, h), x1 = to(x + box[2] * k, w), y1 = to(y + box[3] * k, h);
    return { x: x0 / dpr, y: y0 / dpr, width: (x1 - x0) / dpr, height: (y1 - y0) / dpr };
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
 * The orbit of an element set whatever its age: initOrbit(elements), or null when elements is not an
 * element set initOrbit accepts (null and undefined included).
 */
export function orbitOf(elements) {
    try {
        return initOrbit(elements);
    } catch (error) {
        if (error instanceof RangeError)
            return null;
        throw error;
    }
}

/** The fields of an element set that initOrbit reads. */
const ELEMENT_FIELDS = Object.freeze(Object.keys(FALLBACK_ELEMENTS));

/**
 * True for two element sets with the same values, and for null twice. A QML property may give a new
 * object at every read of the same set, so sets are told apart by their values.
 */
export function sameElements(a, b) {
    return a === b || (a !== null && b !== null && ELEMENT_FIELDS.every((name) => a[name] === b[name]));
}

/** The instant now in milliseconds since the Unix epoch, checked. */
function instantOf(now) {
    const ms = now instanceof Date ? now.getTime() : now;
    if (typeof ms !== "number" || !Number.isFinite(ms))
        throw new TypeError("iss: now must be a Date or a finite number of milliseconds since the Unix epoch");
    return ms;
}

/** True while the orbit's epoch is at most MAX_ELEMENTS_AGE_MS from the instant now, before or after it. */
export function orbitInAge(orbit, now) {
    return Math.abs(instantOf(now) - orbit.epochMs) <= MAX_ELEMENTS_AGE_MS;
}

/**
 * The orbit of an element set when it can be shown at the instant now: orbitOf(elements), or null when
 * there is none or its epoch is too far from now (orbitInAge). A new object on every call.
 */
export function usableOrbit(elements, now) {
    const ms = instantOf(now), orbit = orbitOf(elements);
    return orbit !== null && orbitInAge(orbit, ms) ? orbit : null;
}

/**
 * The orbit an ISS view flies at the instant: { orbit, live }. The live orbit (usableOrbit's, or null)
 * while there is one with a position at the instant; otherwise FALLBACK_ORBIT once giveUp is true (no
 * live orbit is to be waited for any more), and null, wait, while it is false.
 */
export function viewOrbit(liveOrbit, giveUp, time) {
    if (liveOrbit !== null && stationAt(liveOrbit, time) !== null)
        return { orbit: liveOrbit, live: true };
    return giveUp ? { orbit: FALLBACK_ORBIT, live: false } : null;
}
