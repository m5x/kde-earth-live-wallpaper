// SPDX-License-Identifier: MIT
// Pure derivation of the star table (package/contents/textures/star-table.png) from the Yale
// Bright Star Catalogue, 5th revised edition (bsc5.dat): parsing the catalogue's fixed-width
// records (a port of Earth Now's design/stars/build.py parser, with the proper motions
// added), moving each star by its proper motion from the catalogue epoch J2000.0 to the
// shipped epoch J2030.0, and encoding the records as RGB texels. No I/O;
// tools/sky/build.mjs reads the catalogue and writes the file. See docs/development.md
// "Night-sky data".
//
// Catalogue columns used (bsc5.readme, 1-based bytes): 1-4 HR, 76-77 RA h, 78-79 RA min,
// 80-83 RA s, 84 Dec sign, 85-86 Dec deg, 87-88 Dec arcmin, 89-90 Dec arcsec (J2000.0
// equinox and epoch), 103-107 V, 110-114 B-V, 149-154 pmRA, 155-160 pmDE (arcsec per year,
// J2000; pmRA is the projected motion cos(Dec)·dRA/dt).
//
// The table is a strip DATA_TABLE_WIDTH texels wide: Qt Quick puts an Image into its texture atlas
// when both of its sides are below half the atlas (docs/renderer.md "Textures", "The texture atlas"),
// so the width keeps the picture out of it for windows up to 8192 pixels on their longer side.
//
// Star record = 3 RGB texels, 1365 records per row, rows padded with zero:
//   texel 0: RA as 24 bits, round(RA / 360° · 2^24) mod 2^24 (R = high byte);
//   texel 1: Dec as 24 bits, round((Dec + 90°) / 180° · (2^24 − 1));
//   texel 2: [round((V + 2) · 25), round((B−V + 0.5) · 100), 0], each clamped to 0..255.

export const CATALOGUE_EPOCH = 2000;
export const STAR_EPOCH = 2030;
export const STAR_EQUINOX = 2000;
/** Width of the star table and of the line table (labels.mjs), texels. */
export const DATA_TABLE_WIDTH = 4096;
export const STAR_TEXELS_PER_RECORD = 3;
export const STAR_RECORDS_PER_ROW = Math.floor(DATA_TABLE_WIDTH / STAR_TEXELS_PER_RECORD);
/** B−V of a star the catalogue gives none for, as Earth Now's build.py uses. */
export const DEFAULT_BV = 0.6;

const DEG = Math.PI / 180;
const ARCSEC = DEG / 3600;

const isInt = (x) => /^\s*[+-]?\d+\s*$/.test(x);
const isFloat = (x) => /^\s*[+-]?(\d+\.?\d*|\.\d+)\s*$/.test(x);

/**
 * The stars of a bsc5.dat text with a position and a V magnitude: { hr, ra, dec (degrees,
 * J2000.0), mag, bv, pmRA, pmDE (arcsec per year) }, sorted by magnitude, then HR (the
 * catalogue order build.py's stable sort keeps). A record without a position (the
 * catalogue's removed entries) is skipped; a missing B−V becomes DEFAULT_BV, a missing proper
 * motion 0.
 */
export function parseBsc5(text) {
    const stars = [];
    for (const line of text.split("\n")) {
        if (line.length < 10)
            continue;
        const s = (a, b) => line.slice(a, b);
        const f = [s(75, 77), s(77, 79), s(79, 83), s(84, 86), s(86, 88), s(88, 90), s(102, 107)];
        if (!isInt(f[0]) || !isInt(f[1]) || !isFloat(f[2]) || !isInt(f[3]) || !isInt(f[4]) || !isInt(f[5])
            || !isFloat(f[6]))
            continue;
        const ra = (parseInt(f[0], 10) + parseInt(f[1], 10) / 60 + parseFloat(f[2]) / 3600) * 15;
        const dec = (parseInt(f[3], 10) + parseInt(f[4], 10) / 60 + parseInt(f[5], 10) / 3600)
            * (line[83] === "-" ? -1 : 1);
        const bv = s(109, 114), pmRA = s(148, 154), pmDE = s(154, 160);
        stars.push({
            hr: parseInt(s(0, 4), 10),
            ra,
            dec,
            mag: parseFloat(f[6]),
            bv: isFloat(bv) ? parseFloat(bv) : DEFAULT_BV,
            pmRA: isFloat(pmRA) ? parseFloat(pmRA) : 0,
            pmDE: isFloat(pmDE) ? parseFloat(pmDE) : 0,
        });
    }
    return stars.sort((a, b) => a.mag - b.mag || a.hr - b.hr);
}

/**
 * The star moved by its proper motion over `years` (Julian years): a copy with ra in
 * [0, 360) and dec in degrees. The motion is applied on the unit sphere along the local east
 * and north directions, p' = normalise(p + years · (pmRA · e_east + pmDE · e_north)), with
 * pmRA already the projected (cos Dec) rate.
 */
export function propagate(star, years) {
    const a = star.ra * DEG, d = star.dec * DEG;
    const ca = Math.cos(a), sa = Math.sin(a), cd = Math.cos(d), sd = Math.sin(d);
    const ma = star.pmRA * ARCSEC * years, md = star.pmDE * ARCSEC * years;
    let x = cd * ca + ma * -sa + md * -sd * ca;
    let y = cd * sa + ma * ca + md * -sd * sa;
    let z = sd + md * cd;
    const n = Math.hypot(x, y, z);
    x /= n; y /= n; z /= n;
    let ra = Math.atan2(y, x) / DEG;
    if (ra < 0)
        ra += 360;
    if (ra >= 360)
        ra -= 360;
    return Object.assign({}, star, { ra, dec: Math.atan2(z, Math.hypot(x, y)) / DEG });
}

/** RA in degrees as the 24-bit texel value. */
export function encodeRa(ra) {
    return Math.round(ra / 360 * 16777216) % 16777216;
}

/** Dec in degrees as the 24-bit texel value. */
export function encodeDec(dec) {
    return Math.round((dec + 90) / 180 * 16777215);
}

/** Writes a 24-bit value as one RGB texel at byte offset o (R = high byte). */
export function put24(px, o, v) {
    px[o] = (v >>> 16) & 255;
    px[o + 1] = (v >>> 8) & 255;
    px[o + 2] = v & 255;
}

const byte = (v) => Math.max(0, Math.min(255, Math.round(v)));

/**
 * The star table of parsed stars (in their order) at STAR_EPOCH: { w, h, px, count } with px
 * the w·h·3 RGB bytes, w = DATA_TABLE_WIDTH, h = ceil(count / STAR_RECORDS_PER_ROW).
 */
export function starTable(stars) {
    const perRow = STAR_RECORDS_PER_ROW, w = DATA_TABLE_WIDTH;
    const h = Math.ceil(stars.length / perRow), px = new Uint8Array(w * h * 3);
    stars.forEach((star, i) => {
        const s = propagate(star, STAR_EPOCH - CATALOGUE_EPOCH);
        const o = (Math.floor(i / perRow) * w + (i % perRow) * STAR_TEXELS_PER_RECORD) * 3;
        put24(px, o, encodeRa(s.ra));
        put24(px, o + 3, encodeDec(s.dec));
        px[o + 6] = byte((s.mag + 2) * 25);
        px[o + 7] = byte((s.bv + 0.5) * 100);
        px[o + 8] = 0;
    });
    return { w, h, px, count: stars.length };
}
