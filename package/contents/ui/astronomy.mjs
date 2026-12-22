// SPDX-License-Identifier: MIT
//
// Astronomy for Earth Live: where the Sun stands over the Earth and how the Earth is
// turned against the stars, and where the Moon and the planets stand and how they are
// turned, for a given instant.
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
// - Planets: E. M. Standish, JPL "Keplerian Elements for Approximate Positions of the
//   Major Planets", table 1 (valid 1800–2050), heliocentric, J2000 ecliptic. The Earth's
//   distance from the Sun (earthSunDistanceAu, the info line with the Sun shown) is the
//   length of the Earth's heliocentric position from the same elements.
// - Moon: the main periodic terms of Meeus, Astronomical Algorithms, chapter 47.
// - Orientation of the planets: IAU WGCCRE 2015 rotation elements (pole and prime
//   meridian) without their periodic terms.
// - Orientation of the Moon: the IAU lunar rotation model with its periodic terms in the
//   arguments E1…E13 and the quadratic term of the prime meridian (IAU WGCCRE 2009 report,
//   Archinal et al. 2011, Table 2, as carried in NASA/JPL NAIF pck00011.tpc). The ported
//   formulas are upstream's; the Moon's frame differs from upstream's planets.js by these
//   terms.
// - Time: the formulas take the instant as UT where Terrestrial Time is defined, as
//   upstream does.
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
/** The astronomical unit in kilometres (IAU 2012). */
export const AU_KM = 149597870.7;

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
// The Moon and the planets Mercury to Neptune: where they stand, how they are turned and
// which of their sides faces the Sun and the Earth (upstream's web/planets.js, with its
// constants, tables and order of arithmetic). The ISS is a future addition of this section.
//
// Frames:
// - Heliocentric positions are in the J2000 ecliptic, in AU (Standish table 1). The Moon's
//   series is of date and is turned back to J2000 by the general precession in longitude;
//   the equator is reached with the fixed obliquity 23.43928° (upstream's frame, close to
//   the ICRF).
// - Sky vectors are in the layout of sky.mjs: latLonToVec(dec, ra), y = celestial north
//   pole, RA 0 → +x, RA 90° → −z; skyMatrix(time) maps them to the Earth-fixed frame.
// - Body-fixed vectors are in the latLonToVec layout of the body: y = the body's north pole
//   of the IAU frame, longitude 0 → +x, longitude 90° east → −z, the layout of the
//   equirectangular body maps. Planetocentric latitudes and longitudes are east-positive.
// - The Moon from the Earth (moonFromEarth, moonPositionEarthFixed) is in the Earth-fixed
//   frame of date, like subsolarOfDate.

const OBLIQUITY_J2000 = 23.43928 * DEG;
/** Upstream's Earth radius for the Moon's distance, km. */
const EARTH_RADIUS_KM = 6378.137;
/** The speed of light in AU per day. */
const LIGHT_AU_PER_DAY = 299792.458 * 86400 / AU_KM;
/** Convergence limit of the light-time iteration: one millisecond, in days. */
const LIGHT_TIME_EPSILON_DAYS = 1 / MS_PER_DAY;
const LIGHT_TIME_MAX_ITERATIONS = 5;

/** The bodies of this section in upstream's order: the Moon, then Mercury to Neptune. */
export const BODY_IDS = Object.freeze(["moon", "mercury", "venus", "mars", "jupiter", "saturn", "uranus", "neptune"]);

/**
 * Equatorial radius in km of the Sun, the Earth and every body of BODY_IDS. The Earth is
 * upstream's radius for the Moon's distance (WGS 84); the others are the "Target radii" of
 * JPL Horizons (tests/node/fixtures/horizons/).
 */
export const BODY_RADII_KM = Object.freeze({
    sun: 695700, earth: 6378.137, moon: 1737.4, mercury: 2440.53, venus: 6051.8, mars: 3396.19,
    jupiter: 71492, saturn: 60268, uranus: 25559, neptune: 24764,
});

// a [AU], e, I [deg], L [deg], long. perihelion ϖ [deg], long. asc. node Ω [deg]: value and
// rate per century (Standish table 1).
const ELEMENTS = {
    mercury: [0.38709927, 0.00000037, 0.20563593, 0.00001906, 7.00497902, -0.00594749, 252.25032350, 149472.67411175, 77.45779628, 0.16047689, 48.33076593, -0.12534081],
    venus: [0.72333566, 0.00000390, 0.00677672, -0.00004107, 3.39467605, -0.00078890, 181.97909950, 58517.81538729, 131.60246718, 0.00268329, 76.67984255, -0.27769418],
    earth: [1.00000261, 0.00000562, 0.01671123, -0.00004392, -0.00001531, -0.01294668, 100.46457166, 35999.37244981, 102.93768193, 0.32327364, 0, 0],
    mars: [1.52371034, 0.00001847, 0.09339410, 0.00007882, 1.84969142, -0.00813131, -4.55343205, 19140.30268499, -23.94362959, 0.44441088, 49.55953891, -0.29257343],
    jupiter: [5.20288700, -0.00011607, 0.04838624, -0.00013253, 1.30439695, -0.00183714, 34.39644051, 3034.74612775, 14.72847983, 0.21252668, 100.47390909, 0.20469106],
    saturn: [9.53667594, -0.00125060, 0.05386179, -0.00050991, 2.48599187, 0.00193609, 49.95424423, 1222.49362201, 92.59887831, -0.41897216, 113.66242448, -0.28867794],
    uranus: [19.18916464, -0.00196176, 0.04725744, -0.00004397, 0.77263783, -0.00242939, 313.23810451, 428.48202785, 170.95427630, 0.40805281, 74.01692503, 0.04240589],
    neptune: [30.06992276, 0.00026291, 0.00859048, 0.00005105, 1.77004347, 0.00035372, -55.12002969, 218.45945325, 44.96476227, -0.32241464, 131.78422574, -0.00508664],
};

// IAU rotation: pole right ascension α0 = a + da·T, declination δ0 = b + db·T, prime
// meridian W = w + dw·d (T in Julian centuries, d in days since J2000.0). These are the
// mean elements; the Moon's frame adds the periodic terms of MOON_ROTATION_TERMS.
const ROTATION = {
    mercury: [281.0103, -0.0328, 61.4155, -0.0049, 329.5988, 6.1385108],
    venus: [272.76, 0, 67.16, 0, 160.20, -1.4813688],
    earth: [0, -0.641, 90, -0.557, 190.147, 360.9856235],
    moon: [269.9949, 0.0031, 66.5392, 0.0130, 38.3213, 13.17635815],
    mars: [317.269202, -0.10927547, 54.432516, -0.05827105, 176.049863, 350.891982443297],
    jupiter: [268.056595, -0.006499, 64.495303, 0.002413, 284.95, 870.5360000],
    saturn: [40.589, -0.036, 83.537, -0.004, 38.90, 810.7939024],
    uranus: [257.311, 0, -15.175, 0, 203.81, -501.1600928],
    neptune: [299.36, 0, 43.46, 0, 249.978, 541.1397757],
};

// The Moon's periodic rotation terms: IAU WGCCRE 2009 report (Archinal et al. 2011,
// Table 2), with the same numbers as NASA/JPL NAIF pck00011.tpc (BODY3_NUT_PREC_ANGLES,
// BODY301_NUT_PREC_RA, BODY301_NUT_PREC_DEC, BODY301_NUT_PREC_PM, BODY301_PM).
// angles: E1…E13 as [degrees at J2000.0, degrees per Julian century].
// ra: α0 += Σ ra[n]·sin En; dec: δ0 += Σ dec[n]·cos En; pm: W += Σ pm[n]·sin En, degrees.
// pmQuadratic: W += pmQuadratic·d², degrees with d in days.
const MOON_ROTATION_TERMS = {
    angles: [
        [125.045, -1935.5364525], [250.089, -3871.0729050], [260.008, 475263.3328725],
        [176.625, 487269.6299850], [357.529, 35999.0509575], [311.589, 964468.4993100],
        [134.963, 477198.8693250], [276.617, 12006.3007650], [34.226, 63863.5132425],
        [15.134, -5806.6093575], [119.743, 131.8406400], [239.961, 6003.1503825],
        [25.053, 473327.7964200],
    ],
    ra: [-3.8787, -0.1204, 0.0700, -0.0172, 0, 0.0072, 0, 0, 0, -0.0052, 0, 0, 0.0043],
    dec: [1.5419, 0.0239, -0.0278, 0.0068, 0, -0.0029, 0.0009, 0, 0, 0.0008, 0, 0, -0.0009],
    pm: [3.5610, 0.1208, -0.0642, 0.0158, 0.0252, -0.0066, -0.0047, -0.0046, 0.0028, 0.0052, 0.0040, 0.0019, -0.0044],
    pmQuadratic: -1.4e-12,
};

/**
 * The Moon's pole and prime meridian in degrees at d days and T centuries after J2000.0:
 * [α0, δ0, W], the mean elements of ROTATION.moon plus the periodic terms and W's
 * quadratic term of MOON_ROTATION_TERMS. W is not reduced to [0, 360).
 */
function moonRotationDeg(d, T) {
    const rot = ROTATION.moon, terms = MOON_ROTATION_TERMS;
    let ra = rot[0] + rot[1] * T, dec = rot[2] + rot[3] * T, W = rot[4] + rot[5] * d + terms.pmQuadratic * d * d;
    for (let n = 0; n < terms.angles.length; n++) {
        const E = terms.angles[n][0] + terms.angles[n][1] * T;
        const s = sinD(E);
        ra += terms.ra[n] * s;
        dec += terms.dec[n] * cosD(E);
        W += terms.pm[n] * s;
    }
    return [ra, dec, W];
}

// Meeus ch. 47, main terms. Longitude and distance: D, M, M', F, Σl (1e-6°), Σr (m).
const MOON_LR = [
    [0, 0, 1, 0, 6288774, -20905355], [2, 0, -1, 0, 1274027, -3699111], [2, 0, 0, 0, 658314, -2955968],
    [0, 0, 2, 0, 213618, -569925], [0, 1, 0, 0, -185116, 48888], [0, 0, 0, 2, -114332, -3149],
    [2, 0, -2, 0, 58793, 246158], [2, -1, -1, 0, 57066, -152138], [2, 0, 1, 0, 53322, -170733],
    [2, -1, 0, 0, 45758, -204586], [0, 1, -1, 0, -40923, -129620], [1, 0, 0, 0, -34720, 108743],
    [0, 1, 1, 0, -30383, 104755], [2, 0, 0, -2, 15327, 10321], [0, 0, 1, 2, -12528, 0],
    [0, 0, 1, -2, 10980, 79661], [4, 0, -1, 0, 10675, -34782], [0, 0, 3, 0, 10034, -23210],
    [4, 0, -2, 0, 8548, -21636], [2, 1, -1, 0, -7888, 24208], [2, 1, 0, 0, -6766, 30824],
    [1, 0, -1, 0, -5163, -8379], [1, 1, 0, 0, 4987, -16675], [2, -1, 1, 0, 4036, -12831],
    [2, 0, 2, 0, 3994, -10445], [4, 0, 0, 0, 3861, -11650], [2, 0, -3, 0, 3665, 14403],
    [0, 1, -2, 0, -2689, -7003], [2, 0, -1, 2, -2602, 0], [2, -1, -2, 0, 2390, 10056],
    [1, 0, 1, 0, -2348, 6322], [2, -2, 0, 0, 2236, -9884],
];
// Latitude: D, M, M', F, Σb (1e-6°).
const MOON_B = [
    [0, 0, 0, 1, 5128122], [0, 0, 1, 1, 280602], [0, 0, 1, -1, 277693], [2, 0, 0, -1, 173237],
    [2, 0, -1, 1, 55413], [2, 0, -1, -1, 46271], [2, 0, 0, 1, 32573], [0, 0, 2, 1, 17198],
    [2, 0, 1, -1, 9266], [0, 0, 2, -1, 8822], [2, -1, 0, -1, 8216], [2, 0, -2, -1, 4324],
    [2, 0, 1, 1, 4200], [2, 1, 0, -1, -3359], [2, -1, -1, 1, 2463], [2, -1, 0, 1, 2211],
    [2, -1, -1, -1, 2065], [0, 1, -1, -1, -1870], [4, 0, -1, -1, 1828], [0, 1, 0, 1, -1794],
];

/** Throws RangeError unless name is one of BODY_IDS. */
function checkBodyId(name) {
    if (BODY_IDS.indexOf(name) < 0)
        throw new RangeError("astronomy: unknown body " + JSON.stringify(name) + "; expected one of " + BODY_IDS.join(", "));
    return name;
}

/** Heliocentric ecliptic (J2000) position in AU, T in Julian centuries (Standish elements). */
function heliocentric(name, T) {
    const el = ELEMENTS[name];
    const v = (i) => el[i] + el[i + 1] * T;
    const a = v(0), e = v(2), I = v(4), L = v(6), peri = v(8), node = v(10);
    const w = peri - node;
    const M = ((L - peri) % 360 + 540) % 360 - 180;
    // Kepler's equation, Newton iteration in degrees.
    const eDeg = e / DEG;
    let E = M + eDeg * sinD(M);
    for (let i = 0; i < 8; i++) {
        const dE = (M - (E - eDeg * sinD(E))) / (1 - e * cosD(E));
        E += dE;
        if (Math.abs(dE) < 1e-7)
            break;
    }
    const xp = a * (cosD(E) - e), yp = a * Math.sqrt(1 - e * e) * sinD(E);
    const cw = cosD(w), sw = sinD(w), cO = cosD(node), sO = sinD(node), cI = cosD(I), sI = sinD(I);
    return [
        (cw * cO - sw * sO * cI) * xp + (-sw * cO - cw * sO * cI) * yp,
        (cw * sO + sw * cO * cI) * xp + (-sw * sO + cw * cO * cI) * yp,
        (sw * sI) * xp + (cw * sI) * yp,
    ];
}

/**
 * Geocentric ecliptic position of the Moon in AU (Meeus ch. 47, main terms). Of date when
 * ofDate is true, else turned back to J2000 by the general precession in longitude.
 */
function moonGeocentric(T, ofDate) {
    const Lp = 218.3164477 + 481267.88123421 * T;
    const D = 297.8501921 + 445267.1114034 * T, M = 357.5291092 + 35999.0502909 * T;
    const Mp = 134.9633964 + 477198.8675055 * T, F = 93.2720950 + 483202.0175233 * T;
    const E = 1 - 0.002516 * T;
    let sl = 0, sr = 0, sb = 0;
    for (const [d, m, mp, f, l, r] of MOON_LR) {
        const arg = d * D + m * M + mp * Mp + f * F, e = Math.abs(m) === 1 ? E : m ? E * E : 1;
        sl += l * e * sinD(arg);
        sr += r * e * cosD(arg);
    }
    for (const [d, m, mp, f, b] of MOON_B) {
        const e = Math.abs(m) === 1 ? E : m ? E * E : 1;
        sb += b * e * sinD(d * D + m * M + mp * Mp + f * F);
    }
    // Additive terms (Venus, Jupiter, the Earth's flattening).
    const A1 = 119.75 + 131.849 * T, A2 = 53.09 + 479264.29 * T, A3 = 313.45 + 481266.484 * T;
    sl += 3958 * sinD(A1) + 1962 * sinD(Lp - F) + 318 * sinD(A2);
    sb += -2235 * sinD(Lp) + 382 * sinD(A3) + 175 * sinD(A1 - F) + 175 * sinD(A1 + F) + 127 * sinD(Lp - Mp) - 115 * sinD(Lp + Mp);
    const lam = Lp + sl / 1e6 - (ofDate ? 0 : 1.3969713 * T);
    const bet = sb / 1e6;
    const r = (385000.56 + sr / 1000) / AU_KM;
    return [r * cosD(bet) * cosD(lam), r * cosD(bet) * sinD(lam), r * sinD(bet)];
}

/** Heliocentric ecliptic (J2000) position of the Earth or a body of BODY_IDS, AU. */
function position(name, T) {
    if (name !== "moon")
        return heliocentric(name, T);
    const e = heliocentric("earth", T), m = moonGeocentric(T, false);
    return [e[0] + m[0], e[1] + m[1], e[2] + m[2]];
}

/** J2000 ecliptic → equator (standard axes: x = equinox, z = north), fixed obliquity. */
function eclipticToEquatorial(v) {
    const x = v[0], y = v[1], z = v[2];
    return [
        x,
        y * Math.cos(OBLIQUITY_J2000) - z * Math.sin(OBLIQUITY_J2000),
        y * Math.sin(OBLIQUITY_J2000) + z * Math.cos(OBLIQUITY_J2000),
    ];
}

/**
 * An equatorial vector (standard axes) in the body-fixed standard axes (x = longitude 0,
 * y = longitude 90° east, z = north pole): Rz(W) · Rx(90° − δ0) · Rz(90° + α0) · v, with
 * the rotation elements at d days and T centuries after J2000.0 (for the Moon with its
 * periodic terms, moonRotationDeg).
 */
function equatorialToBody(name, v, d, T) {
    let ra, dec, W;
    if (name === "moon") {
        const m = moonRotationDeg(d, T);
        ra = m[0] * DEG;
        dec = m[1] * DEG;
        W = (m[2] % 360) * DEG;
    } else {
        const rot = ROTATION[name];
        ra = (rot[0] + rot[1] * T) * DEG;
        dec = (rot[2] + rot[3] * T) * DEG;
        W = ((rot[4] + rot[5] * d) % 360) * DEG;
    }
    let x = v[0], y = v[1], z = v[2], t;
    let c = Math.cos(Math.PI / 2 + ra), s = Math.sin(Math.PI / 2 + ra);
    t = c * x + s * y;
    y = -s * x + c * y;
    x = t;
    c = Math.cos(Math.PI / 2 - dec);
    s = Math.sin(Math.PI / 2 - dec);
    t = c * y + s * z;
    z = -s * y + c * z;
    y = t;
    c = Math.cos(W);
    s = Math.sin(W);
    t = c * x + s * y;
    y = -s * x + c * y;
    x = t;
    return [x, y, z];
}

/** Planetocentric { lat, lon } in degrees of an equatorial vector (upstream's bodyLatLon). */
function bodyLatLon(name, v, d, T) {
    const b = equatorialToBody(name, v, d, T);
    const r = Math.hypot(b[0], b[1], b[2]);
    return { lat: Math.asin(b[2] / r) / DEG, lon: Math.atan2(b[1], b[0]) / DEG };
}

/** Whether bodyState's options ask for the light-time; throws TypeError for invalid options. */
function lightTimeOption(options) {
    if (options === undefined)
        return false;
    if (typeof options !== "object" || options === null)
        throw new TypeError("astronomy: bodyState options must be an object");
    if (options.lightTime === undefined)
        return false;
    if (typeof options.lightTime !== "boolean")
        throw new TypeError("astronomy: bodyState option lightTime must be a boolean");
    return options.lightTime;
}

/**
 * The Sun and the Earth as seen from a body of BODY_IDS at the instant:
 * { sun: { lat, lon }, earth: { lat, lon }, sunDistance, earthDistance }. sun and earth
 * are the sub-solar and sub-Earth points (planetocentric degrees, east-positive, in the
 * body's IAU frame); the distances are in AU.
 *
 * Without options, or with { lightTime: false }, this is upstream's bodyState: the body,
 * its rotation and the Earth at the same instant, except that the Moon's body frame adds
 * the IAU periodic terms (moonRotationDeg). With { lightTime: true } the body is
 * taken as its light reaches the Earth at the instant: the light-time τ = |E(t) − P(t − τ)| / c
 * is iterated from the geometric distance until it changes by less than 1 ms (at most 5
 * times); the body's position, its rotation and its Sun direction are evaluated at t − τ,
 * the Earth at t. Then sunDistance = |P(t − τ)| and earthDistance = |E(t) − P(t − τ)|.
 * Only the motion "As seen from the Earth" uses the light-time.
 *
 * Throws RangeError for a name outside BODY_IDS and TypeError for invalid options or time.
 */
export function bodyState(name, time, options) {
    checkBodyId(name);
    const lightTime = lightTimeOption(options);
    let d = daysSinceJ2000(time);
    const e = position("earth", d / 36525);
    if (lightTime) {
        const p0 = position(name, d / 36525);
        let tau = Math.hypot(e[0] - p0[0], e[1] - p0[1], e[2] - p0[2]) / LIGHT_AU_PER_DAY;
        for (let i = 0; i < LIGHT_TIME_MAX_ITERATIONS; i++) {
            const p = position(name, (d - tau) / 36525);
            const next = Math.hypot(e[0] - p[0], e[1] - p[1], e[2] - p[2]) / LIGHT_AU_PER_DAY;
            const change = next - tau;
            tau = next;
            if (Math.abs(change) < LIGHT_TIME_EPSILON_DAYS)
                break;
        }
        d = d - tau;
    }
    const T = d / 36525;
    const p = position(name, T);
    const sun = bodyLatLon(name, eclipticToEquatorial([-p[0], -p[1], -p[2]]), d, T);
    const sunDistance = Math.hypot(p[0], p[1], p[2]);
    const toEarth = eclipticToEquatorial([e[0] - p[0], e[1] - p[1], e[2] - p[2]]);
    return {
        sun: sun,
        earth: bodyLatLon(name, toEarth, d, T),
        sunDistance: sunDistance,
        earthDistance: Math.hypot(toEarth[0], toEarth[1], toEarth[2]),
    };
}

/**
 * The Moon as seen from the Earth's centre, Earth-fixed, equinox of date (like
 * subsolarOfDate): { lat, lon, distance } with the sub-lunar point in degrees, lon
 * east-positive in [−180, 180), and the distance in Earth radii of 6378.137 km. The Moon's
 * series is of date, turned to the equator by the mean obliquity of date and to the Earth
 * by the Greenwich mean sidereal time.
 */
export function moonFromEarth(time) {
    const d = daysSinceJ2000(time);
    const T = d / 36525;
    const m = moonGeocentric(T, true);
    const x = m[0], y = m[1], z = m[2];
    const e = (23.439 - 0.00000036 * d) * DEG;
    const X = x, Y = y * Math.cos(e) - z * Math.sin(e), Z = y * Math.sin(e) + z * Math.cos(e);
    const r = Math.hypot(X, Y, Z);
    return { lat: Math.asin(Z / r) / DEG, lon: wrap180(Math.atan2(Y, X) / DEG - gmstDegFromDays(d)), distance: r * AU_KM / EARTH_RADIUS_KM };
}

/**
 * The Moon's centre in the Earth-fixed frame of date, in Earth radii of 6378.137 km:
 * latLonToVec(lat, lon) × distance of moonFromEarth. Returns a plain { x, y, z }.
 */
export function moonPositionEarthFixed(time) {
    const m = moonFromEarth(time);
    const v = latLonToVec(m.lat, m.lon);
    return { x: v.x * m.distance, y: v.y * m.distance, z: v.z * m.distance };
}

/**
 * How fast a body turns: the rate of its prime meridian in degrees per day, the sign giving
 * the direction (negative: retrograde). Takes "earth", "sun" (0, as upstream) and every id
 * of BODY_IDS; throws RangeError for any other name. The Moon's rate is the mean rate of
 * ROTATION.moon, without the periodic terms of its prime meridian.
 */
export function bodyRotationDegPerDay(name) {
    if (name === "sun")
        return 0;
    if (name !== "earth")
        checkBodyId(name);
    return ROTATION[name][5];
}

/**
 * Heliocentric ecliptic longitude (J2000) in degrees, [0, 360), of "earth" or a body of
 * BODY_IDS (the Moon as the Earth plus the Moon). Throws RangeError for any other name.
 */
export function heliocentricLongitude(name, time) {
    if (name !== "earth")
        checkBodyId(name);
    const T = daysSinceJ2000(time) / 36525;
    const p = position(name, T);
    return ((Math.atan2(p[1], p[0]) / DEG) + 360) % 360;
}

/**
 * The distance between the Earth and the Sun at the instant, in AU: the length of the Earth's
 * heliocentric position (Standish elements, upstream's position("earth", T) and time handling).
 * Throws TypeError for an invalid time.
 */
export function earthSunDistanceAu(time) {
    const p = position("earth", daysSinceJ2000(time) / 36525);
    return Math.hypot(p[0], p[1], p[2]);
}

/**
 * Geocentric position of a body of BODY_IDS (the seven planets and the Moon) in AU,
 * geometric (no light-time), on the J2000 equator in the sky-vector layout of sky.mjs:
 * latLonToVec(dec, ra) × distance, so skyMatrix(time) maps it to the Earth-fixed frame. Its
 * length is bodyState(name, time).earthDistance. Returns a plain { x, y, z }. Throws
 * RangeError for any other name.
 */
export function planetGeocentricJ2000(name, time) {
    checkBodyId(name);
    const T = daysSinceJ2000(time) / 36525;
    const p = position(name, T), e = position("earth", T);
    const v = eclipticToEquatorial([p[0] - e[0], p[1] - e[1], p[2] - e[2]]);
    return { x: v[0], y: v[2], z: -v[1] };
}

/**
 * The rotation from a body's IAU frame to the J2000 equator at the instant, as a frozen
 * row-major array of 9 numbers applied to a column vector. It maps a body-fixed vector in
 * the latLonToVec layout (y = the body's north pole, longitude 0 → +x, longitude 90° east
 * → −z) to the sky-vector layout of sky.mjs (y = celestial north, RA 0 → +x, RA 90° → −z):
 * the transpose of upstream's Rz(W) · Rx(90° − δ0) · Rz(90° + α0), with both layouts
 * applied. Earth-fixed = skyMatrix(t) · bodyToIcrf(name, t) · v. A caller that applies the
 * light-time passes t − τ. Throws RangeError for a name outside BODY_IDS.
 */
export function bodyToIcrf(name, time) {
    checkBodyId(name);
    const d = daysSinceJ2000(time), T = d / 36525;
    // Rows of the standard body → equator matrix: the images of the equatorial axes.
    const r0 = equatorialToBody(name, [1, 0, 0], d, T);
    const r1 = equatorialToBody(name, [0, 1, 0], d, T);
    const r2 = equatorialToBody(name, [0, 0, 1], d, T);
    // Both layouts: layout (x, y, z) = standard (x, z, −y) on either side.
    return Object.freeze([
        r0[0], r0[2], -r0[1],
        r2[0], r2[2], -r2[1],
        -r1[0], -r1[2], r1[1],
    ]);
}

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
