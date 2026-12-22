// SPDX-License-Identifier: MIT
//
// Write the Moon's series of the shadow module, package/contents/data/moon-series.mjs, from the
// lunar theory ELP/MPP02 (Chapront & Francou). Run it in the dev shell (Node) with network access:
//
//     nix develop --command node tools/moon-series.mjs
//
// It makes 2 requests to raw.githubusercontent.com and no other host, for two files of
// commenthol/astronomia (MIT) at a pinned commit, keeps them in .scratch/moon-series/ and stops
// without writing when a SHA-256 differs:
//   data/elpMppDe.js  ELP/MPP02 with the constants fitted to JPL's DE405: the Moon's mean longitude W1
//                     (radians, powers of T) and the periodic rows of longitude L, latitude B
//                     (arcseconds) and distance R (km) per power of T, each row an amplitude and the
//                     coefficients of its phase (radians, powers of T)
//   src/elp.js        the evaluation, from which the precession in longitude is taken
//
// The cut: a row stays when its amplitude is at least CUT_ARCSEC, a distance row when it is at least
// CUT_ARCSEC times KM_PER_ARCSEC, the length of an arcsecond at the Moon's mean distance.
// The rounding: every number to the fewest decimals that change its row by at most ROUND_ARCSEC (or
// ROUND_ARCSEC times KM_PER_ARCSEC) at |T| = 0.5; trailing zeros of a phase are left out. The tool
// measures the rounding's effect on the position over 2000 to 2050 and stops when it exceeds
// 0.001″ or 1 m. Two runs write identical bytes. See docs/development.md "Shadow module".
import { createHash } from "node:crypto";
import { mkdirSync, writeFileSync } from "node:fs";

const CUT_ARCSEC = 0.02;
const KM_PER_ARCSEC = 1.86;
const ROUND_ARCSEC = 5e-6;
const T_RANGE = 0.5;

const REPOSITORY = "commenthol/astronomia";
const COMMIT = "ff66c5c39e64e3e39d87a4db4b7f496d8627c4e6";
const FILES = {
    "data/elpMppDe.js": "5a4b02da73f365edaf7018e07681edd0851e20df4835d4e29e585c4823ab4b20",
    "src/elp.js": "54c5e725a85b6a4018b0692f48b6ec073cd07426ad3901f2fb39202ae344bfe7",
};
const SCRATCH = new URL("../.scratch/moon-series/", import.meta.url);
const OUT = new URL("../package/contents/data/moon-series.mjs", import.meta.url);

const sha256 = (data) => createHash("sha256").update(data).digest("hex");

mkdirSync(SCRATCH, { recursive: true });
const text = {}, local = {};
for (const [path, expected] of Object.entries(FILES)) {
    const url = `https://raw.githubusercontent.com/${REPOSITORY}/${COMMIT}/${path}`;
    const res = await fetch(url);
    const body = Buffer.from(await res.arrayBuffer());
    if (res.status !== 200)
        throw new Error(`${url}: HTTP ${res.status}; nothing written`);
    if (sha256(body) !== expected)
        throw new Error(`${url}: SHA-256 ${sha256(body)}, expected ${expected}; nothing written`);
    text[path] = body.toString("utf8");
    local[path] = new URL(path.replace(/^.*\//, "").replace(/\.js$/, ".mjs"), SCRATCH);
    writeFileSync(local[path], body);
}

// --- Source tables ------------------------------------------------------------------------------

const series = (await import(local["data/elpMppDe.js"].href)).default;
const pA = /const pA =\s*base\.horner\(T, ([^)]*)\) \*\s*SEC2RAD/.exec(text["src/elp.js"]);
if (pA === null || !/^[-+0-9. ,]+$/.test(pA[1]))
    throw new Error("src/elp.js: the precession in longitude was not found");
/** Each entry of the precession is a number or a sum of two. */
const precession = pA[1].split(",").map((entry) => entry.trim().split(/\s+(?=[-+]\s)/).reduce((sum, x) => sum + Number(x.replace(/\s/g, "")), 0));

/** The rows per power of T of coordinate name whose amplitude is at least cut. */
function rowsOf(name, cut) {
    const powers = Object.keys(series[name]).sort();
    if (powers.some((k, i) => k !== String(i)))
        throw new Error(`${name}: unexpected powers of T ${powers.join(", ")}`);
    const kept = powers.map((k) => series[name][k].filter((row) => Math.abs(row[0]) >= cut));
    while (kept.length > 1 && kept[kept.length - 1].length === 0)
        kept.pop();
    return kept;
}
const cutKm = CUT_ARCSEC * KM_PER_ARCSEC;
const exact = { longitude: rowsOf("L", CUT_ARCSEC), latitude: rowsOf("B", CUT_ARCSEC), distance: rowsOf("R", cutKm) };

// --- Rounding -----------------------------------------------------------------------------------

/** x with the fewest decimals whose error is at most tolerance. */
function round(x, tolerance) {
    for (let digits = 0; digits <= 20; digits++) {
        const y = Number(x.toFixed(digits));
        if (Math.abs(y - x) <= tolerance)
            return y === 0 ? 0 : y;
    }
    return x;
}
function roundRow(row, tolerance) {
    const out = [round(row[0], tolerance)];
    for (let k = 1; k < row.length; k++)
        out.push(round(row[k], tolerance / Math.abs(row[0]) / T_RANGE ** (k - 1)));
    while (out.length > 2 && out[out.length - 1] === 0)
        out.pop();
    return out;
}
const rounded = {
    longitude: exact.longitude.map((rows) => rows.map((row) => roundRow(row, ROUND_ARCSEC))),
    latitude: exact.latitude.map((rows) => rows.map((row) => roundRow(row, ROUND_ARCSEC))),
    distance: exact.distance.map((rows) => rows.map((row) => roundRow(row, ROUND_ARCSEC * KM_PER_ARCSEC))),
};

/** Σ over the powers of T of T^k · Σ amplitude · sin(phase(T)). */
function evaluate(T, tables) {
    let total = 0, power = 1;
    for (const rows of tables) {
        let sum = 0;
        for (const row of rows)
            sum += row[0] * Math.sin(row.slice(1).reduceRight((r, c) => r * T + c, 0));
        total += power * sum;
        power *= T;
    }
    return total;
}
const change = { longitude: 0, latitude: 0, distance: 0 };
for (let T = 0; T <= 0.5; T += 0.00031) {
    for (const name of Object.keys(change))
        change[name] = Math.max(change[name], Math.abs(evaluate(T, rounded[name]) - evaluate(T, exact[name])));
}
if (change.longitude > 0.001 || change.latitude > 0.001 || change.distance > 0.001)
    throw new Error(`rounding changes the position by ${JSON.stringify(change)} (″, ″, km); nothing written`);

// --- The module ---------------------------------------------------------------------------------

const count = (tables) => tables.reduce((n, rows) => n + rows.length, 0);
const rows = count(rounded.longitude) + count(rounded.latitude) + count(rounded.distance);
const table = (tables) => "[\n" + tables.map((list) => "[\n" + list.map((row) => JSON.stringify(row)).join(",\n") + "\n]").join(",\n") + "\n]";
const module = `// SPDX-License-Identifier: MIT
// The Moon's series of the shadow module (contents/ui/shadow.mjs): the lunar theory ELP/MPP02 of
// J. Chapront and G. Francou with its constants fitted to JPL's DE405, cut at ${CUT_ARCSEC}″.
// Generated by tools/moon-series.mjs; do not edit (docs/development.md "Shadow module").
// Source: https://github.com/${REPOSITORY} commit ${COMMIT}, MIT License (CREDITS.md):
// data/elpMppDe.js, SHA-256 ${FILES["data/elpMppDe.js"]},
// Copyright (c) 2013 Sonia Keys, Copyright (c) 2016 Commenthol;
// src/elp.js (the precession), SHA-256 ${FILES["src/elp.js"]},
// Copyright 2020 mdmunir, Copyright 2020 commenthol.
// ${rows} rows: every row of the source with an amplitude of at least ${CUT_ARCSEC}″ (distance: ${Number(cutKm.toFixed(6))} km),
// its numbers rounded. T is in Julian centuries of dynamical time since J2000.0.
// MEAN_LONGITUDE: the Moon's mean longitude from the equinox of J2000.0, radians, powers of T.
// PRECESSION: the precession in longitude from J2000.0 to the date, arcseconds, powers of T.
// LONGITUDE, LATITUDE (arcseconds) and DISTANCE (km): one table per power of T; a row [A, p0, p1, …]
// is the term A · sin(p0 + p1 · T + p2 · T² + …), its phase in radians.
export const MEAN_LONGITUDE = ${JSON.stringify(series.W1)};
export const PRECESSION = ${JSON.stringify(precession.map((x) => Number(x.toPrecision(12))))};
export const LONGITUDE = ${table(rounded.longitude)};
export const LATITUDE = ${table(rounded.latitude)};
export const DISTANCE = ${table(rounded.distance)};
`;
writeFileSync(OUT, module);
console.log(`${rows} rows (longitude ${count(rounded.longitude)}, latitude ${count(rounded.latitude)}, distance ${count(rounded.distance)}), `
    + `${Buffer.byteLength(module)} bytes, SHA-256 ${sha256(module)}`);
console.log(`rounding changes the longitude by at most ${change.longitude.toFixed(6)}″, the latitude by ${change.latitude.toFixed(6)}″ `
    + `and the distance by ${(change.distance * 1000).toFixed(3)} m over 2000 to 2050`);
console.log("wrote " + OUT.pathname);
