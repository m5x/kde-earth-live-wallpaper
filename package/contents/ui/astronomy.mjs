// SPDX-License-Identifier: MIT
//
// Astronomy for Earth Live: where the Sun stands over the Earth and how the Earth is
// turned against the stars, for a given instant.
//
// Ported from Earth Now (https://github.com/Hensobo/earth-now, commit
// 3688d667ab5c31df7db08966ccb49c839b381006, web/planets.js and latLonToVec in
// web/index.html), Copyright (c) 2026 Henning Sobota, MIT License. The full licence
// text is in the repository's LICENSE file.
//
// Sources of the ported formulas, as cited by Earth Now:
// - Sun: the Astronomical Almanac's low-precision formulas for the Sun's position
//   (equinox of date, about 0.01°).
// - Greenwich mean sidereal time at J2000.0: 18h 41m 50.5s = 280.46° (Astronomical
//   Almanac).
//
// The file is an ECMAScript module that Node imports natively and QML imports with
// `import "astronomy.mjs" as Astronomy`. It must stay self-contained: no imports, no
// top-level await, no `import.meta`.
//
// Time: every function that depends on time takes the instant as an argument, either a
// Date or a finite number of milliseconds since the Unix epoch (UTC). The module never
// reads the clock.
//
// Earth-fixed frame (latLonToVec): y points to the north pole, longitude 0 on the
// equator is +x, longitude +90° (east) is −z. This is the layout of an equirectangular
// texture on a THREE.SphereGeometry, which the shaders follow.

// --- Constants ----------------------------------------------------------------------

/** Degrees to radians. */
export const DEG = Math.PI / 180;
/** Julian date of the J2000.0 epoch (2000-01-01 12:00; the formulas take the instant as UTC). */
export const J2000_JD = 2451545.0;
/** Julian date of the Unix epoch (1970-01-01 00:00 UTC). */
export const UNIX_EPOCH_JD = 2440587.5;
/** Milliseconds per day. */
export const MS_PER_DAY = 86400000;
/** Days per Julian century. */
export const DAYS_PER_JULIAN_CENTURY = 36525;

// --- Time ---------------------------------------------------------------------------

/**
 * Milliseconds since the Unix epoch for a Date or a millisecond count.
 * Throws TypeError for an invalid Date, a non-finite number or any other type.
 */
function epochMs(time) {
    if (time instanceof Date) {
        const ms = time.getTime();
        if (Number.isFinite(ms))
            return ms;
        throw new TypeError("astronomy: invalid Date");
    }
    if (typeof time === "number" && Number.isFinite(time))
        return time;
    throw new TypeError("astronomy: time must be a Date or a finite number of milliseconds since the Unix epoch");
}

/** Days since J2000.0 (fractional), computed in the same order as upstream. */
export function daysSinceJ2000(time) {
    return epochMs(time) / MS_PER_DAY + UNIX_EPOCH_JD - J2000_JD;
}

/** Julian centuries since J2000.0. */
export function julianCenturiesSinceJ2000(time) {
    return daysSinceJ2000(time) / DAYS_PER_JULIAN_CENTURY;
}

// --- Angles -------------------------------------------------------------------------

const sinD = (x) => Math.sin(x * DEG);
const cosD = (x) => Math.cos(x * DEG);

/** Wraps an angle in degrees to [−180, 180). */
export const wrap180 = (a) => ((a % 360) + 540) % 360 - 180;

/** Wraps an angle in degrees to [0, 360). */
export const wrap360 = (a) => ((a % 360) + 360) % 360;

// --- Earth orientation --------------------------------------------------------------

/**
 * Sidereal hours per day of the Greenwich mean sidereal time formula (upstream's
 * coefficient): how fast the stars turn against the Earth.
 */
export const GMST_HOURS_PER_DAY = 24.06570982441908;

/** Greenwich mean sidereal time in degrees for d days since J2000.0 (upstream's gmstDeg). */
const gmstDegFromDays = (d) => ((18.697374558 + GMST_HOURS_PER_DAY * d) % 24) * 15;

/** Greenwich mean sidereal time in degrees, [0, 360): the right ascension over longitude 0. */
export function gmstDegOfDate(time) {
    return wrap360(gmstDegFromDays(daysSinceJ2000(time)));
}

// --- Sun ----------------------------------------------------------------------------

/**
 * Sub-solar point on the Earth (equinox of date, Astronomical Almanac low-precision
 * formulas, about 0.01°): { lat, lon } in degrees, lon east-positive in [−180, 180).
 */
export function subsolarOfDate(time) {
    const d = daysSinceJ2000(time);
    const g = 357.529 + 0.98560028 * d, q = 280.459 + 0.98564736 * d;
    const L = q + 1.915 * sinD(g) + 0.020 * sinD(2 * g), e = 23.439 - 0.00000036 * d;
    const ra = Math.atan2(cosD(e) * sinD(L), cosD(L)) / DEG, dec = Math.asin(sinD(e) * sinD(L)) / DEG;
    return { lat: dec, lon: wrap180(ra - gmstDegFromDays(d)) };
}

// --- Other bodies -------------------------------------------------------------------
// The Moon, planets and the ISS go here, each as a function of the instant returning a
// position in the Earth-fixed frame, reusing the time and angle helpers above.

// --- Frames -------------------------------------------------------------------------

/**
 * Unit direction for a latitude/longitude (degrees) in the Earth-fixed frame:
 * y = north pole, lon 0 → +x, lon +90° (east) → −z. Returns a plain { x, y, z };
 * QML callers build a Qt.vector3d from it.
 */
export function latLonToVec(lat, lon) {
    const la = lat * DEG, lo = lon * DEG;
    return { x: Math.cos(la) * Math.cos(lo), y: Math.sin(la), z: -Math.cos(la) * Math.sin(lo) };
}
