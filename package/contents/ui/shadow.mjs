// SPDX-License-Identifier: MIT
//
// The eclipses for Earth Live: where the Moon and the Sun stand for the Moon's shadow on the
// Earth at an instant, whether a solar eclipse is in progress anywhere on the Earth, the
// shader's eclipse uniforms, the ground points of the shadow the redraw scheduler follows, and
// the Earth's shadow on the Moon (whether a lunar eclipse is in progress, the geometry of the
// Moon's eclipse shading). Lighting the Earth stays with astronomy.mjs subsolarOfDate; this
// module serves the shadow only (docs/decisions.md, "Planets and Moon").
//
// Frame and units: the Earth-fixed frame of astronomy.mjs latLonToVec (y = north pole,
// lon 0 → +x, lon +90° east → −z), lengths in Earth equatorial radii (WGS 84 a, 6378.137 km),
// angles in radians unless a name says degrees. The Moon and the Sun are taken in the mean
// equator and equinox of date and turned to the Earth by the Greenwich mean sidereal time of
// astronomy.mjs (gmstDegOfDate), as subsolarOfDate and moonFromEarth are.
//
// Time: every function that depends on time takes the instant as a Date or a finite number
// of milliseconds since the Unix epoch (UTC, taken as UT), validated by astronomy.mjs: any
// other value throws TypeError. The series are evaluated at Terrestrial Time TT = UT + ΔT.
// The module never reads the clock.
//
// Sources:
// - The Moon: Meeus, Astronomical Algorithms, 2nd ed., chapter 47, all 60 terms of the
//   longitude and distance table 47.A and all 60 terms of the latitude table 47.B, with the
//   additive terms and the eccentricity factor E, mean equinox of date. The tables are
//   transcribed from soniakeys/meeus (https://github.com/soniakeys/meeus, commit
//   bfbd9ac2c7f709c94f1dee190c633d24a723f628, v3/moonposition/moonposition.go),
//   Copyright 2013 Sonia Keys; the repository's licence reads Copyright 2018 Sonia Keys,
//   MIT License. The permission notice is the same text as in LICENSE.
// - The Sun: VSOP87 (Bretagnon & Francou) for the Earth, truncated to 51 terms, from
//   Astronomy Engine (https://github.com/cosinekitty/astronomy, commit
//   865d3da7d8112bbc7911238052c6af4aaf877181, source/js/astronomy.js, the Earth series of
//   `vsop` and the ecliptic-to-equator rotation of VsopRotate), Copyright (c) 2019-2025
//   Don Cross <cosinekitty@gmail.com>, MIT License. The permission notice is the same text
//   as in LICENSE. The J2000 direction is precessed to the date with sky.mjs
//   precessionMatrixOfCenturies and shifted by the annual aberration (the constant of
//   aberration 20.49552″ along the Earth's velocity).
// - ΔT = TT − UT: observed, from the IERS Earth Orientation Centre (Paris Observatory,
//   hpiers.obspm.fr): the IERS EOP 20 C04 series (UT1−UTC, sampled at 0h UTC) and the IERS
//   leap-second table (TAI−UTC), ΔT = 32.184 s + (TAI−UTC) − (UT1−UTC). The table below holds the
//   value at 0h UTC on 1 January of every year from 2000 and on the last observed day, linear in
//   UT between them; before 2000 it holds the 2000 value; after the last observed day it continues
//   at the rate of the last observed year. tools/deltat-reference.mjs fetches the series, writes
//   tests/node/fixtures/delta-t.json and prints the table; docs/development.md "Shadow module"
//   gives the refresh and the measured accuracy of the extrapolation.
// - The rule "an eclipse is in progress": the Moon's centre within 1 + l1 Earth radii of the
//   Earth–Sun axis, on the Sun's side of the Earth, with l1 the radius of the penumbra in the
//   fundamental plane of the Besselian elements.
// - Lunar eclipses (the section "Lunar eclipse"): the Earth's shadow at the Moon with Danjon's
//   rule, the shadow's angular radii seen from the Earth's centre from the Moon's parallax
//   enlarged by 1/85, the Sun's semi-diameter and the Sun's parallax, as on NASA's lunar-eclipse
//   figures (F. Espenak, NASA's GSFC, eclipse.gsfc.nasa.gov; the contacts of 2025-03-14 and
//   2025-09-07 in tests/node/fixtures/lunar-eclipses.json). The same Moon and Sun as the solar
//   eclipse. The geometry feeds the info line's notice (U1–U4) and the lunar-eclipse term of
//   shaders/body.frag (skybodies.mjs).
//
// The file is an ECMAScript module that Node imports natively and QML imports with
// `import "shadow.mjs" as Shadow`. It imports ./astronomy.mjs and ./sky.mjs. No top-level
// await, no `import.meta`, no object spread (Object.assign instead): qmllint must accept it.

import { DEG, AU_KM, DAYS_PER_JULIAN_CENTURY, daysSinceJ2000, gmstDegOfDate, latLonToVec } from "./astronomy.mjs";
import { precessionMatrixOfCenturies } from "./sky.mjs";

// --- Constants ----------------------------------------------------------------------

/** WGS 84 equatorial radius in km: the module's Earth radius. */
export const WGS84_A_KM = 6378.137;
/** WGS 84 flattening. */
export const WGS84_F = 1 / 298.257223563;
/** The Moon's radius in Earth equatorial radii (k of the Besselian elements, IAU 1982). */
export const MOON_RADIUS = 0.2725076;
/** The Sun's radius in km (IAU 2015 nominal solar radius). */
export const SUN_RADIUS_KM = 695700;
/** Margin added to the largest separation that hides sunlight (eclipseCos), radians. */
export const ECLIPSE_CUTOFF_MARGIN = 0.002;
/** Directions per contour line of shadowContour. */
export const CONTOUR_DIRECTIONS = 12;
/** Danjon's enlargement of the Earth's shadow by its atmosphere: the Earth's parallax times 1 + 1/85. */
export const DANJON_ENLARGEMENT = 1 + 1 / 85;
/**
 * Margin of lunarShadowGeometry's penumbral flag beyond the penumbra's edge plus the Moon's radius,
 * Earth radii at the Moon's distance (tests/node/shadow.lunar.test.mjs "the flag never cuts").
 */
export const LUNAR_FLAG_MARGIN = 0.01;

const AU_EARTH_RADII = AU_KM / WGS84_A_KM;
const SUN_RADIUS_EARTH_RADII = SUN_RADIUS_KM / WGS84_A_KM;
const ABERRATION = 20.49552 / 3600 * DEG;
const DAYS_PER_JULIAN_YEAR = 365.25;
const SECONDS_PER_DAY = 86400;
const DAYS_PER_JULIAN_MILLENNIUM = 365250;

// Meeus ch. 47, table 47.A: D, M, M', F, Σl (1e-6°), Σr (m).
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
    [1, 0, 1, 0, -2348, 6322], [2, -2, 0, 0, 2236, -9884], [0, 1, 2, 0, -2120, 5751],
    [0, 2, 0, 0, -2069, 0], [2, -2, -1, 0, 2048, -4950], [2, 0, 1, -2, -1773, 4130],
    [2, 0, 0, 2, -1595, 0], [4, -1, -1, 0, 1215, -3958], [0, 0, 2, 2, -1110, 0],
    [3, 0, -1, 0, -892, 3258], [2, 1, 1, 0, -810, 2616], [4, -1, -2, 0, 759, -1897],
    [0, 2, -1, 0, -713, -2117], [2, 2, -1, 0, -700, 2354], [2, 1, -2, 0, 691, 0],
    [2, -1, 0, -2, 596, 0], [4, 0, 1, 0, 549, -1423], [0, 0, 4, 0, 537, -1117],
    [4, -1, 0, 0, 520, -1571], [1, 0, -2, 0, -487, -1739], [2, 1, 0, -2, -399, 0],
    [0, 0, 2, -2, -381, -4421], [1, 1, 1, 0, 351, 0], [3, 0, -2, 0, -340, 0],
    [4, 0, -3, 0, 330, 0], [2, -1, 2, 0, 327, 0], [0, 2, 1, 0, -323, 1165],
    [1, 1, -1, 0, 299, 0], [2, 0, 3, 0, 294, 0], [2, 0, -1, -2, 0, 8752],
];
// Meeus ch. 47, table 47.B: D, M, M', F, Σb (1e-6°).
const MOON_B = [
    [0, 0, 0, 1, 5128122], [0, 0, 1, 1, 280602], [0, 0, 1, -1, 277693], [2, 0, 0, -1, 173237],
    [2, 0, -1, 1, 55413], [2, 0, -1, -1, 46271], [2, 0, 0, 1, 32573], [0, 0, 2, 1, 17198],
    [2, 0, 1, -1, 9266], [0, 0, 2, -1, 8822], [2, -1, 0, -1, 8216], [2, 0, -2, -1, 4324],
    [2, 0, 1, 1, 4200], [2, 1, 0, -1, -3359], [2, -1, -1, 1, 2463], [2, -1, 0, 1, 2211],
    [2, -1, -1, -1, 2065], [0, 1, -1, -1, -1870], [4, 0, -1, -1, 1828], [0, 1, 0, 1, -1794],
    [0, 0, 0, 3, -1749], [0, 1, -1, 1, -1565], [1, 0, 0, 1, -1491], [0, 1, 1, 1, -1475],
    [0, 1, 1, -1, -1410], [0, 1, 0, -1, -1344], [1, 0, 0, -1, -1335], [0, 0, 3, 1, 1107],
    [4, 0, 0, -1, 1021], [4, 0, -1, 1, 833], [0, 0, 1, -3, 777], [4, 0, -2, 1, 671],
    [2, 0, 0, -3, 607], [2, 0, 2, -1, 596], [2, -1, 1, -1, 491], [2, 0, -2, 1, -451],
    [0, 0, 3, -1, 439], [2, 0, 2, 1, 422], [2, 0, -3, -1, 421], [2, 1, -1, 1, -366],
    [2, 1, 0, 1, -351], [4, 0, 0, 1, 331], [2, -1, 1, 1, 315], [2, -2, 0, -1, 302],
    [0, 0, 1, 3, -283], [2, 1, 1, -1, -229], [1, 1, 0, -1, 223], [1, 1, 0, 1, 223],
    [0, 1, -2, -1, -220], [2, 1, -1, -1, -220], [1, 0, 1, 1, -185], [2, -1, -2, -1, 181],
    [0, 1, 2, 1, -177], [4, 0, -2, -1, 176], [4, -1, -1, -1, 166], [1, 0, 1, -1, -164],
    [4, 0, 1, -1, 132], [1, 0, -1, -1, -119], [4, -1, 0, -1, 115], [2, -2, 0, 1, 107],
];
// VSOP87 Earth, 51 terms: per coordinate (longitude and latitude in rad, radius in AU) and
// power of t (Julian millennia of TT since J2000), terms [A, B, C] of A · cos(B + C · t).
const VSOP_EARTH = [
    [   // longitude
        [   // T^0
            [1.75347045673, 0.00000000000, 0.00000000000], [0.03341656453, 4.66925680415, 6283.07584999140],
            [0.00034894275, 4.62610242189, 12566.15169998280], [0.00003417572, 2.82886579754, 3.52311834900],
            [0.00003497056, 2.74411783405, 5753.38488489680], [0.00003135899, 3.62767041756, 77713.77146812050],
            [0.00002676218, 4.41808345438, 7860.41939243920], [0.00002342691, 6.13516214446, 3930.20969621960],
            [0.00001273165, 2.03709657878, 529.69096509460], [0.00001324294, 0.74246341673, 11506.76976979360],
            [0.00000901854, 2.04505446477, 26.29831979980], [0.00001199167, 1.10962946234, 1577.34354244780],
            [0.00000857223, 3.50849152283, 398.14900340820], [0.00000779786, 1.17882681962, 5223.69391980220],
            [0.00000990250, 5.23268072088, 5884.92684658320], [0.00000753141, 2.53339052847, 5507.55323866740],
            [0.00000505267, 4.58292599973, 18849.22754997420], [0.00000492392, 4.20505711826, 775.52261132400],
            [0.00000356672, 2.91954114478, 0.06731030280], [0.00000284125, 1.89869240932, 796.29800681640],
            [0.00000242879, 0.34481445893, 5486.77784317500], [0.00000317087, 5.84901948512, 11790.62908865880],
            [0.00000271112, 0.31486255375, 10977.07880469900], [0.00000206217, 4.80646631478, 2544.31441988340],
            [0.00000205478, 1.86953770281, 5573.14280143310], [0.00000202318, 2.45767790232, 6069.77675455340],
            [0.00000126225, 1.08295459501, 20.77539549240], [0.00000155516, 0.83306084617, 213.29909543800],
        ],
        [   // T^1
            [6283.07584999140, 0.00000000000, 0.00000000000], [0.00206058863, 2.67823455808, 6283.07584999140],
            [0.00004303419, 2.63512233481, 12566.15169998280],
        ],
        [   // T^2
            [0.00008721859, 1.07253635559, 6283.07584999140],
        ],
    ],
    [   // latitude
        [   // T^0

        ],
        [   // T^1
            [0.00227777722, 3.41376620530, 6283.07584999140], [0.00003805678, 3.37063423795, 12566.15169998280],
        ],
    ],
    [   // radius
        [   // T^0
            [1.00013988784, 0.00000000000, 0.00000000000], [0.01670699632, 3.09846350258, 6283.07584999140],
            [0.00013956024, 3.05524609456, 12566.15169998280], [0.00003083720, 5.19846674381, 77713.77146812050],
            [0.00001628463, 1.17387558054, 5753.38488489680], [0.00001575572, 2.84685214877, 7860.41939243920],
            [0.00000924799, 5.45292236722, 11506.76976979360], [0.00000542439, 4.56409151453, 3930.20969621960],
            [0.00000472110, 3.66100022149, 5884.92684658320], [0.00000085831, 1.27079125277, 161000.68573767410],
            [0.00000057056, 2.01374292245, 83996.84731811189], [0.00000055736, 5.24159799170, 71430.69561812909],
            [0.00000174844, 3.01193636733, 18849.22754997420], [0.00000243181, 4.27349530790, 11790.62908865880],
        ],
        [   // T^1
            [0.00103018607, 1.10748968172, 6283.07584999140], [0.00001721238, 1.06442300386, 12566.15169998280],
        ],
        [   // T^2
            [0.00004359385, 5.78455133808, 6283.07584999140],
        ],
    ],
];

// --- Time ---------------------------------------------------------------------------

// Observed ΔT (IERS EOP 20 C04 and the leap-second table), seconds, printed by
// tools/deltat-reference.mjs and equal to the nodes of tests/node/fixtures/delta-t.json: the value
// at 0h UTC on 1 January of each year from DELTA_T_FIRST_YEAR, the last observed day (0h UTC) and
// its value, and the rate of the last observed year in seconds per Julian year.
const DELTA_T_FIRST_YEAR = 2000;
const DELTA_T_YEARLY = [
    63.829, 64.091, 64.300, 64.473, 64.574, 64.688, 64.845, 65.146, 65.457, 65.777,
    66.070, 66.325, 66.603, 66.907, 67.281, 67.644, 68.102, 68.593, 68.968, 69.220,
    69.361, 69.359, 69.295, 69.204, 69.175, 69.138, 69.110,
];
const DELTA_T_FINAL_MS = Date.UTC(2026, 10, 21);
const DELTA_T_FINAL = 69.262;
const DELTA_T_RATE = 0.1621;

// The table's nodes in days since J2000.0 (UT) and their values, in order.
const DELTA_T_NODE_DAYS = DELTA_T_YEARLY.map((v, i) => daysSinceJ2000(Date.UTC(DELTA_T_FIRST_YEAR + i, 0, 1)))
    .concat([daysSinceJ2000(DELTA_T_FINAL_MS)]);
const DELTA_T_NODE_VALUES = DELTA_T_YEARLY.concat([DELTA_T_FINAL]);

/**
 * ΔT = TT − UT in seconds at the instant: the observed value of the IERS table above at its nodes
 * (0h UTC on 1 January of each year from 2000 and on the last observed day), linear in UT between
 * them, the first node's value before it, and after the last node that value plus DELTA_T_RATE
 * seconds per Julian year.
 */
export function deltaTSeconds(time) {
    const d = daysSinceJ2000(time);
    const last = DELTA_T_NODE_DAYS.length - 1;
    if (d <= DELTA_T_NODE_DAYS[0])
        return DELTA_T_NODE_VALUES[0];
    if (d >= DELTA_T_NODE_DAYS[last])
        return DELTA_T_FINAL + DELTA_T_RATE * (d - DELTA_T_NODE_DAYS[last]) / DAYS_PER_JULIAN_YEAR;
    let i = last - 1;
    while (DELTA_T_NODE_DAYS[i] > d)
        i--;
    const f = (d - DELTA_T_NODE_DAYS[i]) / (DELTA_T_NODE_DAYS[i + 1] - DELTA_T_NODE_DAYS[i]);
    return DELTA_T_NODE_VALUES[i] + (DELTA_T_NODE_VALUES[i + 1] - DELTA_T_NODE_VALUES[i]) * f;
}

/** Days of TT since J2000.0 at the UT instant. */
function ttDaysSinceJ2000(time) {
    return daysSinceJ2000(time) + deltaTSeconds(time) / SECONDS_PER_DAY;
}

// --- Vectors ------------------------------------------------------------------------

const dot = (a, b) => a.x * b.x + a.y * b.y + a.z * b.z;
const length = (a) => Math.sqrt(dot(a, a));
const sub = (a, b) => ({ x: a.x - b.x, y: a.y - b.y, z: a.z - b.z });
const add = (a, b) => ({ x: a.x + b.x, y: a.y + b.y, z: a.z + b.z });
const scale = (a, s) => ({ x: a.x * s, y: a.y * s, z: a.z * s });
const unit = (a) => scale(a, 1 / length(a));
const cross = (a, b) => ({ x: a.y * b.z - a.z * b.y, y: a.z * b.x - a.x * b.z, z: a.x * b.y - a.y * b.x });

// --- The Moon -----------------------------------------------------------------------

function horner(T, c) {
    let r = 0;
    for (let i = c.length - 1; i >= 0; i--)
        r = r * T + c[i];
    return r;
}

/** The Moon's geocentric ecliptic position of date, [x, y, z] in Earth radii, T in TT centuries. */
function moonEclipticOfDate(T) {
    const Lp = horner(T, [218.3164477, 481267.88123421, -0.0015786, 1 / 538841, -1 / 65194000]);
    const D = horner(T, [297.8501921, 445267.1114034, -0.0018819, 1 / 545868, -1 / 113065000]);
    const M = horner(T, [357.5291092, 35999.0502909, -0.0001535, 1 / 24490000]);
    const Mp = horner(T, [134.9633964, 477198.8675055, 0.0087414, 1 / 69699, -1 / 14712000]);
    const F = horner(T, [93.272095, 483202.0175233, -0.0036539, -1 / 3526000, 1 / 863310000]);
    const E = horner(T, [1, -0.002516, -0.0000074]);
    const A1 = 119.75 + 131.849 * T, A2 = 53.09 + 479264.29 * T, A3 = 313.45 + 481266.484 * T;
    const s = (x) => Math.sin(x * DEG);
    let sl = 3958 * s(A1) + 1962 * s(Lp - F) + 318 * s(A2), sr = 0;
    let sb = -2235 * s(Lp) + 382 * s(A3) + 175 * s(A1 - F) + 175 * s(A1 + F) + 127 * s(Lp - Mp) - 115 * s(Lp + Mp);
    for (let i = 0; i < MOON_LR.length; i++) {
        const t = MOON_LR[i];
        const arg = (t[0] * D + t[1] * M + t[2] * Mp + t[3] * F) * DEG;
        const e = t[1] === 0 ? 1 : (Math.abs(t[1]) === 1 ? E : E * E);
        sl += t[4] * e * Math.sin(arg);
        sr += t[5] * e * Math.cos(arg);
    }
    for (let i = 0; i < MOON_B.length; i++) {
        const t = MOON_B[i];
        const e = t[1] === 0 ? 1 : (Math.abs(t[1]) === 1 ? E : E * E);
        sb += t[4] * e * Math.sin((t[0] * D + t[1] * M + t[2] * Mp + t[3] * F) * DEG);
    }
    const lam = (Lp + sl / 1e6) * DEG, bet = sb / 1e6 * DEG, r = (385000.56 + sr / 1000) / WGS84_A_KM;
    return [r * Math.cos(bet) * Math.cos(lam), r * Math.cos(bet) * Math.sin(lam), r * Math.sin(bet)];
}

/**
 * The Moon's centre for the shadow: Earth-fixed { x, y, z } in Earth equatorial radii at
 * the UT instant (full Meeus series at TT, mean equator of date, GMST).
 */
export function shadowMoonCentre(time) {
    const T = ttDaysSinceJ2000(time) / DAYS_PER_JULIAN_CENTURY;
    const m = moonEclipticOfDate(T), eps = (23.4392911 - 0.0130042 * T) * DEG;
    const me = [m[0], m[1] * Math.cos(eps) - m[2] * Math.sin(eps), m[1] * Math.sin(eps) + m[2] * Math.cos(eps)];
    const ra = Math.atan2(me[1], me[0]) / DEG, dec = Math.atan2(me[2], Math.hypot(me[0], me[1])) / DEG;
    const dist = Math.hypot(me[0], me[1], me[2]);
    return scale(latLonToVec(dec, ra - gmstDegOfDate(time)), dist);
}

// --- The Sun ------------------------------------------------------------------------

/** One VSOP87 coordinate (Astronomy Engine's VsopFormula), t in TT Julian millennia. */
function vsop(formula, t, angle) {
    let tp = 1, c = 0;
    for (let k = 0; k < formula.length; k++) {
        let sum = 0;
        for (let i = 0; i < formula[k].length; i++) {
            const a = formula[k][i];
            sum += a[0] * Math.cos(a[1] + t * a[2]);
        }
        let inc = tp * sum;
        if (angle)
            inc %= 2 * Math.PI;
        c += inc;
        tp *= t;
    }
    return c;
}

/** The heliocentric Earth on the J2000 equator (x → RA 0, z → north), AU, at TT days since J2000. */
function earthJ2000(ttDays) {
    const t = ttDays / DAYS_PER_JULIAN_MILLENNIUM;
    const lon = vsop(VSOP_EARTH[0], t, true), lat = vsop(VSOP_EARTH[1], t, false), rad = vsop(VSOP_EARTH[2], t, false);
    const e = [rad * Math.cos(lat) * Math.cos(lon), rad * Math.cos(lat) * Math.sin(lon), rad * Math.sin(lat)];
    return [
        e[0] + 0.000000440360 * e[1] - 0.000000190919 * e[2],
        -0.000000479966 * e[0] + 0.917482137087 * e[1] - 0.397776982902 * e[2],
        0.397776982902 * e[1] + 0.917482137087 * e[2],
    ];
}

/**
 * The Sun's centre for the shadow: Earth-fixed { x, y, z } in Earth equatorial radii at the
 * UT instant (VSOP87 Earth at TT, annual aberration, precessed to the date, GMST).
 */
export function shadowSunCentre(time) {
    const days = ttDaysSinceJ2000(time), T = days / DAYS_PER_JULIAN_CENTURY;
    const e0 = earthJ2000(days), e1 = earthJ2000(days + 1 / 24);
    const r = Math.hypot(e0[0], e0[1], e0[2]);
    const vel = [e1[0] - e0[0], e1[1] - e0[1], e1[2] - e0[2]], vn = Math.hypot(vel[0], vel[1], vel[2]);
    const u = [-e0[0] / r + vel[0] / vn * ABERRATION, -e0[1] / r + vel[1] / vn * ABERRATION, -e0[2] / r + vel[2] / vn * ABERRATION];
    const un = Math.hypot(u[0], u[1], u[2]);
    // Standard axes (x, y, z) → the sky-vector layout (x, z, −y), precessed to the date.
    const p = precessionMatrixOfCenturies(T), s = [u[0] / un, u[2] / un, -u[1] / un];
    const d = [
        p[0] * s[0] + p[1] * s[1] + p[2] * s[2],
        p[3] * s[0] + p[4] * s[1] + p[5] * s[2],
        p[6] * s[0] + p[7] * s[1] + p[8] * s[2],
    ];
    // Earth-fixed: turned by −GMST about the pole.
    const th = -gmstDegOfDate(time) * DEG, c = Math.cos(th), sn = Math.sin(th);
    const dist = r * AU_EARTH_RADII;
    return { x: (c * d[0] + sn * d[2]) * dist, y: d[1] * dist, z: (-sn * d[0] + c * d[2]) * dist };
}

// --- The shadow ---------------------------------------------------------------------

/**
 * The shadow's geometry at the UT instant: { moon, sun, sunRadius, offAxis, l1, inProgress }.
 * moon and sun are shadowMoonCentre and shadowSunCentre; sunRadius is the Sun's angular
 * radius at the Earth's centre (rad); offAxis is the Moon's centre's distance from the
 * Earth–Sun axis and l1 the penumbra's radius in the fundamental plane, both in Earth
 * radii: l1 = k + z · tan f1 with z the Moon's distance along the axis and f1 the half-angle
 * of the cone that touches the Sun and the Moon externally. inProgress is true while the
 * Moon is on the Sun's side and offAxis < 1 + l1: the penumbra touches the Earth.
 */
export function shadowGeometry(time) {
    const moon = shadowMoonCentre(time), sun = shadowSunCentre(time);
    const sunDistance = length(sun);
    const sunRadius = Math.asin(SUN_RADIUS_EARTH_RADII / sunDistance);
    const z = dot(moon, sun) / sunDistance, moonDistance = length(moon);
    const offAxis = Math.sqrt(Math.max(0, moonDistance * moonDistance - z * z));
    const f1 = Math.asin((SUN_RADIUS_EARTH_RADII + MOON_RADIUS) / length(sub(sun, moon)));
    const l1 = MOON_RADIUS + z * Math.tan(f1);
    return { moon: moon, sun: sun, sunRadius: sunRadius, offAxis: offAxis, l1: l1, inProgress: z > 0 && offAxis < 1 + l1 };
}

/** Whether a solar eclipse is in progress anywhere on the Earth at the UT instant. */
export function solarEclipseInProgress(time) {
    return shadowGeometry(time).inProgress;
}

/** Throws TypeError unless geometry is a shadowGeometry result. */
function checkGeometry(geometry) {
    const ok = typeof geometry === "object" && geometry !== null
        && ["moon", "sun"].every((k) => typeof geometry[k] === "object" && geometry[k] !== null
            && ["x", "y", "z"].every((c) => Number.isFinite(geometry[k][c])))
        && Number.isFinite(geometry.sunRadius) && typeof geometry.inProgress === "boolean";
    if (!ok)
        throw new TypeError("shadow: geometry must be a shadowGeometry() result or null");
    return geometry;
}

/** The uniforms of eclipseUniforms(null): no eclipse, a Moon opposite the Sun. */
const NEUTRAL_UNIFORMS = Object.freeze({
    moonPos: Object.freeze({ x: -60, y: 0, z: 0 }),
    sunPos: Object.freeze({ x: 23455, y: 0, z: 0 }),
    sunRadius: Math.asin(SUN_RADIUS_EARTH_RADII / AU_EARTH_RADII),
    eclipseOn: 0,
    eclipseCos: 1,
});

/**
 * The shader's eclipse uniforms for a shadowGeometry result, or the neutral ones for null:
 * { moonPos, sunPos, sunRadius, eclipseOn, eclipseCos }. eclipseOn is 1 exactly while
 * geometry.inProgress, else 0. eclipseCos is the cosine of the largest Sun–Moon separation
 * that hides any sunlight from any point of the Earth: the Moon's angular radius seen from
 * one Earth radius closer, asin(k / (|moon| − 1)), plus the Sun's angular radius plus
 * ECLIPSE_CUTOFF_MARGIN. Throws TypeError for anything else.
 */
export function eclipseUniforms(geometry) {
    if (geometry === null)
        return NEUTRAL_UNIFORMS;
    checkGeometry(geometry);
    const cutoff = Math.asin(MOON_RADIUS / (length(geometry.moon) - 1)) + geometry.sunRadius + ECLIPSE_CUTOFF_MARGIN;
    return {
        moonPos: { x: geometry.moon.x, y: geometry.moon.y, z: geometry.moon.z },
        sunPos: { x: geometry.sun.x, y: geometry.sun.y, z: geometry.sun.z },
        sunRadius: geometry.sunRadius,
        eclipseOn: geometry.inProgress ? 1 : 0,
        eclipseCos: Math.cos(cutoff),
    };
}

/** The first point where the ray p + t·d (t > 0, d unit) meets the unit sphere, or null. */
function hitSphere(p, d) {
    const b = dot(p, d), c = dot(p, p) - 1, disc = b * b - c;
    if (disc < 0)
        return null;
    const t = -b - Math.sqrt(disc);
    return t > 0 ? add(p, scale(d, t)) : null;
}

/**
 * The ground points of the shadow the redraw scheduler follows, on the unit sphere, for a
 * shadowGeometry result: [] for null or while no eclipse is in progress, otherwise
 * 1 + 2 · CONTOUR_DIRECTIONS entries: the axis (the line from the Sun's centre through the
 * Moon's), then the half-overlap line (Sun–Moon separation equal to the Moon's angular
 * radius ab) and the umbra's edge (separation |ab − as|, as the Sun's angular radius), each in
 * CONTOUR_DIRECTIONS directions around the axis. The penumbra's outer edge carries no
 * contrast and is left out. An entry is null where its line misses the Earth; entry i
 * follows the same point of the pattern at every instant.
 */
export function shadowContour(geometry) {
    if (geometry === null)
        return [];
    checkGeometry(geometry);
    if (!geometry.inProgress)
        return [];
    const axis = unit(sub(geometry.moon, geometry.sun));
    const ab = Math.asin(MOON_RADIUS / (length(geometry.moon) - 1)), as = geometry.sunRadius;
    const e1 = unit(cross(axis, { x: 0, y: 1, z: 0 })), e2 = cross(axis, e1);
    const points = [hitSphere(geometry.moon, axis)];
    const separations = [ab, Math.abs(ab - as)];
    for (let j = 0; j < separations.length; j++) {
        const cs = Math.cos(separations[j]), sn = Math.sin(separations[j]);
        for (let k = 0; k < CONTOUR_DIRECTIONS; k++) {
            const f = k / CONTOUR_DIRECTIONS * 2 * Math.PI;
            const side = add(scale(e1, Math.cos(f)), scale(e2, Math.sin(f)));
            points.push(hitSphere(geometry.moon, unit(add(scale(axis, cs), scale(side, sn)))));
        }
    }
    return points;
}

// --- Lunar eclipse --------------------------------------------------------------------

/**
 * The Earth's shadow at the Moon at the UT instant: { moon, sun, offAxis, umbraRadius,
 * penumbraRadius, moonRadius, sunRadiusAtMoon, inProgress, penumbral }. moon and sun are
 * shadowMoonCentre and shadowSunCentre. Lengths in Earth radii at the Moon's distance: offAxis is
 * the Moon's centre's distance from the anti-solar axis through the Earth's centre; umbraRadius
 * and penumbraRadius are |moon| · tan ρ with Danjon's rule (as NASA's lunar-eclipse figures):
 * ρU = k·πM − sS + πS and ρP = k·πM + sS + πS, k = DANJON_ENLARGEMENT, πM the Moon's
 * parallax, sS the Sun's semi-diameter and πS the Sun's parallax, all seen from the Earth's
 * centre; moonRadius is MOON_RADIUS. sunRadiusAtMoon is the Sun's angular radius seen from the
 * Moon's centre (rad). inProgress (the info line's notice) is true while the Moon is on the
 * anti-solar side and offAxis < umbraRadius + moonRadius: from the umbra's first contact U1 to its
 * last U4. penumbral (the shader's flag) is true while offAxis < penumbraRadius + moonRadius +
 * LUNAR_FLAG_MARGIN on the anti-solar side: whenever the shading can darken any point of the Moon.
 */
export function lunarShadowGeometry(time) {
    const moon = shadowMoonCentre(time), sun = shadowSunCentre(time);
    const moonDistance = length(moon), sunDistance = length(sun);
    const along = -dot(moon, sun) / sunDistance;
    const offAxis = Math.sqrt(Math.max(0, moonDistance * moonDistance - along * along));
    const parallaxMoon = Math.asin(1 / moonDistance);
    const sunSemiDiameter = Math.asin(SUN_RADIUS_EARTH_RADII / sunDistance);
    const parallaxSun = Math.asin(1 / sunDistance);
    const umbraRadius = moonDistance * Math.tan(DANJON_ENLARGEMENT * parallaxMoon - sunSemiDiameter + parallaxSun);
    const penumbraRadius = moonDistance * Math.tan(DANJON_ENLARGEMENT * parallaxMoon + sunSemiDiameter + parallaxSun);
    return {
        moon: moon,
        sun: sun,
        offAxis: offAxis,
        umbraRadius: umbraRadius,
        penumbraRadius: penumbraRadius,
        moonRadius: MOON_RADIUS,
        sunRadiusAtMoon: Math.asin(SUN_RADIUS_EARTH_RADII / length(sub(sun, moon))),
        inProgress: along > 0 && offAxis < umbraRadius + MOON_RADIUS,
        penumbral: along > 0 && offAxis < penumbraRadius + MOON_RADIUS + LUNAR_FLAG_MARGIN,
    };
}

/** Whether a lunar eclipse's umbral phase (U1 to U4) is in progress at the UT instant. */
export function lunarEclipseInProgress(time) {
    return lunarShadowGeometry(time).inProgress;
}
