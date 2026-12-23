// SPDX-License-Identifier: MIT
// The rotation from the J2000 equator and equinox (EME2000) to TEME, the frame of SGP4: NASA's
// trajectory file is in EME2000, package/contents/ui/sgp4.mjs answers in TEME. The package itself
// never needs it. A pure ECMAScript module without Node built-ins: tools/iss-reference.mjs, the Node
// tests and tests/qml/tst_iss.qml import it.
//
// Precession: IAU 1976. Nutation: the largest terms of the IAU 1980 series (about 0.05″, 2 m at the
// station's distance). TEME's x axis is the true equator's, turned back by the equation of the
// equinoxes.

const DEG = Math.PI / 180, ARCSEC = DEG / 3600;
/** Terrestrial Time minus UTC, seconds. */
const TT_MINUS_UTC = 69.2;

const multiply = (a, b) => [0, 1, 2].map((i) => [0, 1, 2].map((j) => a[i][0] * b[0][j] + a[i][1] * b[1][j] + a[i][2] * b[2][j]));
const rotX = (a) => [[1, 0, 0], [0, Math.cos(a), Math.sin(a)], [0, -Math.sin(a), Math.cos(a)]];
const rotY = (a) => [[Math.cos(a), 0, -Math.sin(a)], [0, 1, 0], [Math.sin(a), 0, Math.cos(a)]];
const rotZ = (a) => [[Math.cos(a), Math.sin(a), 0], [-Math.sin(a), Math.cos(a), 0], [0, 0, 1]];

/** The 3 × 3 matrix (rows) that takes an EME2000 vector to TEME at the instant, Unix ms (UTC). */
export function j2000ToTeme(ms) {
    const T = (ms / 86400000 + 2440587.5 - 2451545 + TT_MINUS_UTC / 86400) / 36525;
    const node = (125.04452 - 1934.136261 * T) * DEG;
    const sunL = (280.4665 + 36000.7698 * T) * DEG, moonL = (218.3165 + 481267.8813 * T) * DEG;
    const sunM = (357.52772 + 35999.05034 * T) * DEG, moonM = (134.96298 + 477198.867398 * T) * DEG;
    const dpsi = (-17.1996 * Math.sin(node) - 1.3187 * Math.sin(2 * sunL) - 0.2274 * Math.sin(2 * moonL)
        + 0.2062 * Math.sin(2 * node) + 0.1426 * Math.sin(sunM) + 0.0712 * Math.sin(moonM)) * ARCSEC;
    const deps = (9.2025 * Math.cos(node) + 0.5736 * Math.cos(2 * sunL) + 0.0977 * Math.cos(2 * moonL)
        - 0.0895 * Math.cos(2 * node)) * ARCSEC;
    const eps = (84381.448 - 46.815 * T) * ARCSEC;
    const zeta = (2306.2181 * T + 0.30188 * T * T) * ARCSEC, z = (2306.2181 * T + 1.09468 * T * T) * ARCSEC;
    const theta = (2004.3109 * T - 0.42665 * T * T) * ARCSEC;
    const precession = multiply(rotZ(-z), multiply(rotY(theta), rotZ(-zeta)));
    const nutation = multiply(rotX(-(eps + deps)), multiply(rotZ(-dpsi), rotX(eps)));
    return multiply(rotZ(dpsi * Math.cos(eps)), multiply(nutation, precession));
}

/** The matrix (rows) times the vector [x, y, z]. */
export const applyMatrix = (m, v) => m.map((r) => r[0] * v[0] + r[1] * v[1] + r[2] * v[2]);
