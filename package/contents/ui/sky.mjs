// SPDX-License-Identifier: MIT
//
// The sky for Earth Live: where a star stands against the turning Earth at an instant
// (sidereal time and precession to the date), and how strongly the stars and the Milky
// Way are exposed for a camera over the day or the night side.
//
// Ported from Earth Now (https://github.com/Hensobo/earth-now, commit
// 3688d667ab5c31df7db08966ccb49c839b381006, web/index.html): latLonToVec, the star
// placement latLonToVec(Dec, RA), the sky group's rotation.y = −gmstDegOfDate(date) and
// the exposure rules of updateStars. Copyright (c) 2026 Henning Sobota, MIT License. The
// full licence text is in the repository's LICENSE file.
//
// Precession: the IAU 1976 precession angles ζ, z and θ (Lieske et al. 1977, A&A 58, 1),
// as given in Meeus, Astronomical Algorithms, 2nd ed., chapter 21.
//
// The file is an ECMAScript module that Node imports natively and QML imports with
// `import "sky.mjs" as Sky`. It imports ./astronomy.mjs and ./camera.mjs. No top-level
// await, no `import.meta`, no object spread (Object.assign instead): qmllint must accept it.
//
// Every function is pure apart from the precession cache (one matrix per UTC day, see
// precessionMatrix): no clock reads, no I/O. Time arguments are a Date or a finite number
// of milliseconds since the Unix epoch (UTC), validated by astronomy.mjs.
//
// Conventions:
// - Angles are in degrees.
// - The sky vector of a position (RA, Dec) is latLonToVec(dec, ra): y = celestial north
//   pole, RA 0 → +x, RA 90° → −z. Upstream's star group uses the same axis layout.
// - Positions given to the module are in the J2000.0 mean equator and equinox, except
//   for siderealDirection, which takes a position of date.
// - Earth-fixed directions are in the frame of astronomy.mjs (y = north pole, lon 0 → +x,
//   lon +90° east → −z).
// - Matrices are frozen row-major arrays of 9 numbers applied to a column vector [x, y, z].

import { DEG, MS_PER_DAY, bodyState, daysSinceJ2000, gmstDegOfDate, julianCenturiesSinceJ2000, latLonToVec, subsolarOfDate, wrap360 } from "./astronomy.mjs";
import { LAT_CLAMP } from "./camera.mjs";

// --- Exposure constants (web/index.html, updateStars) --------------------------------

/** Edges of dark = smoothstep(−cd): 0 on the day side and in twilight, 1 in deep night (index.html 1818). */
export const DARK_EDGES = Object.freeze([0.08, 0.5]);
/** Edges of deep = smoothstep(−cd): the Milky Way needs a darker sky (index.html 1819). */
export const DEEP_EDGES = Object.freeze([0.3, 0.7]);
/** Star exposure on the day side, dark = 0 (index.html 1820). */
export const DAY_STAR_EXPOSURE = 2.2;
/** Star exposure added at full darkness: exposure = 2.2 + 58 · dark (index.html 1820). */
export const NIGHT_STAR_EXPOSURE_GAIN = 58;
/** Milky Way strength at full depth: strength = 0.085 · deep (index.html 1822). */
export const MILKY_WAY_GAIN = 0.085;

const ARCSEC = DEG / 3600;

// --- Helpers ------------------------------------------------------------------------

function finite(name, value) {
    if (typeof value !== "number" || !Number.isFinite(value))
        throw new TypeError("sky: " + name + " must be a finite number, got " + value);
    return value;
}

function checkVector(name, v) {
    if (v === null || typeof v !== "object")
        throw new TypeError("sky: " + name + " must be an object { x, y, z }");
    finite(name + ".x", v.x);
    finite(name + ".y", v.y);
    finite(name + ".z", v.z);
    return v;
}

/** Milliseconds since the Unix epoch; the instant is validated by astronomy.mjs (TypeError). */
function epochMs(time) {
    daysSinceJ2000(time);
    return time instanceof Date ? time.getTime() : time;
}

function apply(m, v) {
    return {
        x: m[0] * v.x + m[1] * v.y + m[2] * v.z,
        y: m[3] * v.x + m[4] * v.y + m[5] * v.z,
        z: m[6] * v.x + m[7] * v.y + m[8] * v.z,
    };
}

/** GLSL / three.js MathUtils.smoothstep: 0 at or below e0, 1 at or above e1, t²(3 − 2t) between. */
function smoothstep(e0, e1, x) {
    if (x <= e0)
        return 0;
    if (x >= e1)
        return 1;
    const t = (x - e0) / (e1 - e0);
    return t * t * (3 - 2 * t);
}

// --- Sidereal orientation -----------------------------------------------------------

/**
 * Earth-fixed unit direction { x, y, z } of a position (ra, dec) given in the equinox of
 * date, at the instant: latLonToVec(dec, ra − GMST), upstream's sky transform. No
 * precession is applied.
 */
export function siderealDirection(ra, dec, time) {
    finite("ra", ra);
    finite("dec", dec);
    return latLonToVec(dec, ra - gmstDegOfDate(time));
}

// --- Precession ---------------------------------------------------------------------

/**
 * The IAU 1976 precession matrix from the J2000.0 mean equator and equinox to the mean
 * equator and equinox T Julian centuries after J2000.0, in the sky-vector frame. The
 * standard matrix (x = RA 0, y = RA 90°, z = north pole) is conjugated by the axis swap
 * standard (x, y, z) = sky (x, −z, y). Not cached; T = 0 gives the identity.
 */
export function precessionMatrixOfCenturies(T) {
    finite("T", T);
    const T2 = T * T, T3 = T2 * T;
    const zeta = (2306.2181 * T + 0.30188 * T2 + 0.017998 * T3) * ARCSEC;
    const z = (2306.2181 * T + 1.09468 * T2 + 0.018203 * T3) * ARCSEC;
    const theta = (2004.3109 * T - 0.42665 * T2 - 0.041833 * T3) * ARCSEC;
    const cz = Math.cos(zeta), sz = Math.sin(zeta);
    const cZ = Math.cos(z), sZ = Math.sin(z);
    const ct = Math.cos(theta), st = Math.sin(theta);
    // Standard z-up matrix P (Meeus 21.4 in matrix form).
    const p00 = cZ * ct * cz - sZ * sz, p01 = -cZ * ct * sz - sZ * cz, p02 = -cZ * st;
    const p10 = sZ * ct * cz + cZ * sz, p11 = -sZ * ct * sz + cZ * cz, p12 = -sZ * st;
    const p20 = st * cz, p21 = -st * sz, p22 = ct;
    // S · P · Sᵀ with S mapping standard to sky: sky = (x, z, −y).
    return Object.freeze([
        p00, p02, -p01,
        p20, p22, -p21,
        -p10, -p12, p11,
    ]);
}

// The only state of the module: the precession matrix of one UTC day.
let precessionCache = null;

/**
 * The precession matrix (J2000.0 → date, sky-vector frame) for the UTC calendar day that
 * holds the instant, evaluated at 12:00 UTC of that day. Calls on the same UTC day return
 * the same frozen array; a call on another day replaces the single cache entry.
 */
export function precessionMatrix(time) {
    const day = Math.floor(epochMs(time) / MS_PER_DAY);
    if (precessionCache === null || precessionCache.day !== day) {
        const T = julianCenturiesSinceJ2000(day * MS_PER_DAY + MS_PER_DAY / 2);
        precessionCache = { day: day, matrix: precessionMatrixOfCenturies(T) };
    }
    return precessionCache.matrix;
}

/**
 * A J2000.0 position (ra, dec) precessed to the mean equator and equinox of the instant's
 * UTC day: { ra, dec } with ra in [0, 360).
 */
export function precess(ra, dec, time) {
    finite("ra", ra);
    finite("dec", dec);
    const v = apply(precessionMatrix(time), latLonToVec(dec, ra));
    return {
        ra: wrap360(Math.atan2(-v.z, v.x) / DEG),
        dec: Math.atan2(v.y, Math.hypot(v.x, v.z)) / DEG,
    };
}

// --- Sky matrix ---------------------------------------------------------------------

/**
 * The frozen matrix that maps a J2000.0 sky vector to its Earth-fixed direction at the
 * instant: the rotation by −GMST about y (upstream's sky group) after precessionMatrix.
 * Recomputed per call; the precession part comes from the per-day cache.
 */
export function skyMatrix(time) {
    const p = precessionMatrix(time);
    const theta = -gmstDegOfDate(time) * DEG, c = Math.cos(theta), s = Math.sin(theta);
    // Ry(θ) = [[c, 0, s], [0, 1, 0], [−s, 0, c]] times p.
    return Object.freeze([
        c * p[0] + s * p[6], c * p[1] + s * p[7], c * p[2] + s * p[8],
        p[3], p[4], p[5],
        -s * p[0] + c * p[6], -s * p[1] + c * p[7], -s * p[2] + c * p[8],
    ]);
}

/** Earth-fixed unit direction { x, y, z } of a J2000.0 position (ra, dec) at the instant. */
export function skyDirection(ra, dec, time) {
    finite("ra", ra);
    finite("dec", dec);
    return apply(skyMatrix(time), latLonToVec(dec, ra));
}

// --- Exposure -----------------------------------------------------------------------

/**
 * Upstream's exposure rules for the Earth (updateStars) from the camera position (any
 * length but zero, Earth-fixed) and the unit direction to the Sun:
 * { cd, dark, deep, starExposure, milkyWayStrength } with
 * cd = normalize(cameraPosition) · sunDirection, dark = smoothstep(0.08, 0.5, −cd),
 * deep = smoothstep(0.3, 0.7, −cd), starExposure = 2.2 + 58 · dark and
 * milkyWayStrength = 0.085 · deep. Frozen.
 */
export function exposure(cameraPosition, sunDirection) {
    checkVector("cameraPosition", cameraPosition);
    checkVector("sunDirection", sunDirection);
    const length = Math.hypot(cameraPosition.x, cameraPosition.y, cameraPosition.z);
    if (!(length > 0))
        throw new RangeError("sky: cameraPosition must not have zero length");
    const nx = cameraPosition.x / length, ny = cameraPosition.y / length, nz = cameraPosition.z / length;
    const cd = nx * sunDirection.x + ny * sunDirection.y + nz * sunDirection.z;
    const dark = smoothstep(DARK_EDGES[0], DARK_EDGES[1], -cd);
    const deep = smoothstep(DEEP_EDGES[0], DEEP_EDGES[1], -cd);
    return Object.freeze({
        cd: cd,
        dark: dark,
        deep: deep,
        starExposure: DAY_STAR_EXPOSURE + NIGHT_STAR_EXPOSURE_GAIN * dark,
        milkyWayStrength: MILKY_WAY_GAIN * deep,
    });
}

/**
 * The exposure with the Sun shown (EarthView.body "sun"): upstream's cd = 1 at every camera, so
 * dark 0, deep 0, the day star exposure DAY_STAR_EXPOSURE and no Milky Way (updateStars with the
 * Sun shown). The same shape as exposure()'s result. Frozen.
 */
export const SUN_EXPOSURE = Object.freeze({
    cd: 1,
    dark: 0,
    deep: 0,
    starExposure: DAY_STAR_EXPOSURE,
    milkyWayStrength: 0,
});

/**
 * exposure() for a camera above (lat, lon) at the instant, with the Sun at the sub-solar
 * point. The latitude is clamped to ±LAT_CLAMP as camera.mjs cameraBasis does; the result
 * depends on the place under the camera only, not on the view. With body, another body shown
 * instead of the Earth (one of astronomy.mjs BODY_IDS), (lat, lon) is on that body and the Sun is
 * at its sub-solar point (astronomy.mjs bodyState); "earth", the default, is the above. With
 * lightTime true (the motion "As seen from the Earth", bodylook.mjs bodyStateForMotion), the body's
 * Sun is that of its light-time state (bodyState with { lightTime: true }); the Earth ignores it.
 * With body "sun" (the Sun shown) the result is SUN_EXPOSURE at every camera and instant (no
 * bodyState call); the time is still checked.
 */
export function exposureAt(lat, lon, time, body = "earth", lightTime = false) {
    finite("lat", lat);
    finite("lon", lon);
    if (typeof lightTime !== "boolean")
        throw new TypeError("sky: lightTime must be a boolean, got " + lightTime);
    if (body === "sun") {
        daysSinceJ2000(time);
        return SUN_EXPOSURE;
    }
    const camera = latLonToVec(Math.max(-LAT_CLAMP, Math.min(LAT_CLAMP, lat)), lon);
    const sun = body === "earth" ? subsolarOfDate(time) : bodyState(body, time, { lightTime: lightTime }).sun;
    return exposure(camera, latLonToVec(sun.lat, sun.lon));
}
