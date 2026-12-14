// SPDX-License-Identifier: MIT
//
// The camera of the Earth & Moon view of Earth Live: the Earth and the Moon side by side, seen
// from far out. The rule (upstream's): the camera stands DISTANCE Earth radii from the Earth's
// centre, opposite the Moon and turned SIDE_ANGLE_DEG sideways, looks at the Earth–Moon midpoint
// with the Earth's north as world up, and its field of view fits both bodies with a margin: the
// larger of the angles from the look direction to the Earth's far edge and to the Moon's far edge,
// times FIT_MARGIN, is the frame's half-angle. On a landscape frame that half-angle spans the
// half width and the vertical field of view is at most MAX_FOV_DEG, as upstream sets it.
//
// Ported from Earth Now (https://github.com/Hensobo/earth-now, commit
// 3688d667ab5c31df7db08966ccb49c839b381006): updateEarthMoonCamera in web/index.html, lines
// 1331–1345. Copyright (c) 2026 Henning Sobota, MIT License. The full licence text is in the
// repository's LICENSE file.
//
// Deliberate deviations (docs/decisions.md "Planets and Moon", docs/camera.md "The Earth & Moon
// view"):
// - The side direction is the ecliptic direction perpendicular to the Moon, towards the Moon's
//   motion: unit(n × m̂) with n the J2000 ecliptic north pole turned to the Earth-fixed frame by
//   sky.mjs skyMatrix. It is defined at every instant, also at full and new Moon, where upstream's
//   direction (the Sun's direction perpendicular to the Moon's) vanishes and the camera swings.
// - On a portrait frame the half-angle spans the half of the shorter side, the width: the view is
//   fitted with north up (no rolled camera).
// - Before the frame's size is known (a non-positive or non-finite width or height), the camera is
//   fitted to a 1920 × 1080 landscape frame; the scheduler re-targets on the next size change.
//
// The camera enters the renderer as ordinary camera parameters: earthMoonParams() is
// camera.mjs paramsFromBasis() of earthMoonCamera(), so the globe, the night sky, the Moon and the
// pacing terms work in this view through camera.mjs.
//
// The file is an ECMAScript module that Node imports natively and QML imports with
// `import "earthmoon.mjs" as EarthMoon`. It imports ./astronomy.mjs, ./sky.mjs and ./camera.mjs.
// No top-level await, no `import.meta`, no object spread. Every function is pure: no clock reads,
// no state. Time arguments are a Date or a finite number of milliseconds since the Unix epoch
// (UTC), validated by astronomy.mjs (TypeError).
//
// Conventions: vectors are plain { x, y, z } in the Earth-fixed frame of astronomy.mjs
// latLonToVec (y = north pole, lon 0 → +x, lon +90° east → −z), in Earth radii of 6378.137 km;
// the focal length is in pixels of the given frame. See docs/camera.md and docs/development.md
// "Earth & Moon module".

import { BODY_RADII_KM, DEG, daysSinceJ2000, moonPositionEarthFixed } from "./astronomy.mjs";
import { skyMatrix } from "./sky.mjs";
import { paramsFromBasis } from "./camera.mjs";

// --- Constants ------------------------------------------------------------------------

/** The camera's distance from the Earth's centre, Earth radii (upstream). */
export const DISTANCE = 160;
/** How far the camera is turned from the anti-Moon direction towards the side, degrees (upstream). */
export const SIDE_ANGLE_DEG = 8;
/** The margin on the bodies' larger angular extent (upstream). */
export const FIT_MARGIN = 1.35;
/** The largest vertical field of view on a landscape frame, degrees (upstream). */
export const MAX_FOV_DEG = 40;
/** The Moon's radius in Earth radii. */
export const MOON_RADIUS = BODY_RADII_KM.moon / BODY_RADII_KM.earth;
/** The J2000 obliquity of the ecliptic, degrees (IAU 1976). */
export const OBLIQUITY_J2000_DEG = 23.4392911;
/** The frame used while the size is not known: 16:9 landscape. */
export const FALLBACK_WIDTH = 1920;
export const FALLBACK_HEIGHT = 1080;

// --- Vectors --------------------------------------------------------------------------

const vec = (x, y, z) => ({ x: x, y: y, z: z });
const add = (a, b) => vec(a.x + b.x, a.y + b.y, a.z + b.z);
const sub = (a, b) => vec(a.x - b.x, a.y - b.y, a.z - b.z);
const scale = (a, s) => vec(a.x * s, a.y * s, a.z * s);
const dot = (a, b) => a.x * b.x + a.y * b.y + a.z * b.z;
const length = (a) => Math.hypot(a.x, a.y, a.z);
const unit = (a) => scale(a, 1 / length(a));
const cross = (a, b) => vec(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x);

function apply(m, v) {
    return vec(m[0] * v.x + m[1] * v.y + m[2] * v.z, m[3] * v.x + m[4] * v.y + m[5] * v.z, m[6] * v.x + m[7] * v.y + m[8] * v.z);
}

/** The angle between two vectors in radians: atan2(|a × b|, a · b), accurate also near 0. */
function angle(a, b) {
    return Math.atan2(length(cross(a, b)), dot(a, b));
}

// --- The camera -----------------------------------------------------------------------

/**
 * The J2000 ecliptic north pole in the Earth-fixed frame of the instant: the pole in the sky-vector
 * layout of sky.mjs, (0, cos ε, sin ε), mapped by skyMatrix(time).
 */
export function eclipticNorth(time) {
    const e = OBLIQUITY_J2000_DEG * DEG;
    return apply(skyMatrix(time), vec(0, Math.cos(e), Math.sin(e)));
}

/**
 * The view's side direction at the instant: unit(n × m̂), the ecliptic direction perpendicular to
 * the Moon's direction m̂, towards the Moon's motion. Earth-fixed, unit.
 */
export function sideDirection(time) {
    return unit(cross(eclipticNorth(time), unit(moonPositionEarthFixed(time))));
}

/**
 * The Earth & Moon camera at the instant for a frame of width × height pixels:
 * { position, forward, right, up, focal, moon, side, halfAngle, width, height } in the Earth-fixed
 * frame (Earth radii): position (DISTANCE from the Earth's centre, opposite the Moon, turned
 * SIDE_ANGLE_DEG towards side), forward (to the Earth–Moon midpoint), right and up (north up: right
 * is horizontal), the focal length in pixels of the frame, moon (astronomy.mjs
 * moonPositionEarthFixed), side (sideDirection), halfAngle (radians) and the frame's size used (the
 * fallback frame when the given size is not positive and finite).
 */
export function earthMoonCamera(time, width, height) {
    daysSinceJ2000(time);
    const sized = Number.isFinite(width) && Number.isFinite(height) && width > 0 && height > 0;
    const w = sized ? width : FALLBACK_WIDTH, h = sized ? height : FALLBACK_HEIGHT;

    const moon = moonPositionEarthFixed(time);
    const m = unit(moon);
    const side = unit(cross(eclipticNorth(time), m));
    const phi = SIDE_ANGLE_DEG * DEG;
    const position = scale(add(scale(m, -Math.cos(phi)), scale(side, Math.sin(phi))), DISTANCE);
    const forward = unit(sub(scale(moon, 0.5), position));
    const right = unit(cross(forward, vec(0, 1, 0)));
    const up = cross(right, forward);

    // The angle from forward to a sphere's far edge.
    const farEdge = (centre, radius) => {
        const rel = sub(centre, position);
        return angle(rel, forward) + Math.asin(Math.min(1, radius / length(rel)));
    };
    const halfAngle = Math.max(farEdge(vec(0, 0, 0), 1), farEdge(moon, MOON_RADIUS)) * FIT_MARGIN;
    let focal;
    if (w >= h) {
        const fov = Math.min(MAX_FOV_DEG * DEG, 2 * Math.atan(Math.tan(halfAngle) / (w / h)));
        focal = h / 2 / Math.tan(fov / 2);
    } else {
        focal = w / 2 / Math.tan(halfAngle);
    }
    return {
        position: position, forward: forward, right: right, up: up, focal: focal,
        moon: moon, side: side, halfAngle: halfAngle, width: w, height: h,
    };
}

/**
 * The Earth & Moon camera at the instant as camera.mjs parameters for a frame of width × height
 * pixels: paramsFromBasis(earthMoonCamera(time, width, height)) on the frame used (shift 0).
 */
export function earthMoonParams(time, width, height) {
    const cam = earthMoonCamera(time, width, height);
    return paramsFromBasis(cam, cam.width, cam.height);
}
