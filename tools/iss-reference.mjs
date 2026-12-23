// SPDX-License-Identifier: MIT
//
// Write the reference numbers the tests of package/contents/ui/sgp4.mjs, iss.mjs and isspasses.mjs
// compare the modules with, tests/node/fixtures/iss-reference.mjs, from saved answers:
//
//     nix develop --command node tools/iss-reference.mjs <directory with the saved answers>
//
// The tool contacts no server: it reads the files of INPUTS from the directory and checks each
// against its SHA-256 first. When a file is missing or differs, or its content is not as expected,
// it ends with an error and writes nothing. The same files give a byte-identical fixture. What the
// files are and where they come from: docs/development.md "ISS modules".
//
// The fixture is an ECMAScript module, so that the Node tests and tests/qml/tst_iss.qml read the
// same numbers. It holds:
//   - SOURCES: the files read, with URL and retrieval time where the request ledger has them;
//   - VERIFICATION: the published SGP4 verification cases of the near-Earth satellites;
//   - ELEMENT_SETS: the station's element sets the parts below refer to by index;
//   - NASA: 20 states of NASA's trajectory, evenly over its first 24 hours, EME2000;
//   - SUB_POINTS: JPL Horizons' points under the station;
//   - PASSES: the visible passes of an independent prediction for four places.
//
// The independent prediction uses nothing of the modules under test: JPL Horizons' airless elevations
// (cubic interpolation between its minutes) and twilight codes, and NASA's trajectory (cubic Hermite
// between its 4-minute states) for the elevations above HIGH_ELEVATION, where a minute is too coarse,
// and for the Earth's shadow, taken as a cone: the station counts as lit while at least half of the
// Sun's disc is above the limb. Ends are whole seconds: the first and the last visible one.
import { createHash } from "node:crypto";
import { readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";

import { BODY_RADII_KM, DEG, gmstDegOfDate, latLonToVec, subsolarOfDate } from "../package/contents/ui/astronomy.mjs";
import { applyMatrix, j2000ToTeme } from "../tests/node/iss-frames.mjs";

const OUT = new URL("../tests/node/fixtures/iss-reference.mjs", import.meta.url);

/** The saved answers and their SHA-256. */
const INPUTS = {
    "SGP4-VER.TLE": "d246d1d9d768ace445a38a965713fa9ba52d80fd8a41a0502ff83d7acffe2881",
    "tcppver.out": "687bf28dbe52df86e8e60ab5cb4a08d1aa3dbcaf4e63b1f7ab95f044fbe3833b",
    "sets.json": "6d14f3fd713b6d410f78247b21a9c1aa31425f120ee33f655ffe605530d6ba2d",
    "oem-raw.txt": "ffc7214b2db8a0b8560c06094478f857a6eed5d98293e9993070e0b84c17c183",
    "hz-sub.txt": "0bc06254b60464b5080a093526a504a01dec01da1c95936e43b0d7db66274975",
    "hz-pass-prague.txt": "b7b825d247ff4f986c4eb3c4fdf027f34b45c3607767423897e5d3a46dae657f",
    "hz-pass-sydney.txt": "a8bb3223c06e7b7e78d702ca93709c1d07589c5296b0f2537e8a8c41684c6185",
    "hz-pass-oslo.txt": "c99cf472dd34fab8cce0c9d8371ea2df76f753bd57c9ff1161229290f2cdcd6c",
    "hz-pass-singapore.txt": "60df673a51b331a4ae92acf482e08c6c6ab44524aaeb41e931d33c12bb8dd360",
    "requests.jsonl": "61437122ab7ddc2d8292cdb6339a2fa0dd102553461e8f766bb9bb5c5bd4106a",
};
/** The places of the pass prediction: { name, lat, lon } (degrees). */
const PLACES = [
    { name: "Prague", lat: 50.09, lon: 14.4 },
    { name: "Sydney", lat: -33.87, lon: 151.21 },
    { name: "Oslo", lat: 59.91, lon: 10.75 },
    { name: "Singapore", lat: 1.35, lon: 103.82 },
];
const DAY = 86400000, MINUTE = 60000;
const WINDOW_START = Date.UTC(2026, 11, 22, 14), WINDOW_END = WINDOW_START + 3 * DAY;
const NASA_STATES = 20;
const MIN_ELEVATION = 10, HIGH_ELEVATION = 20;
/** Horizons' codes of a Sun above −6°: daylight and civil twilight. */
const BRIGHT_CODES = ["*", "C"];

function fail(message) {
    console.error("iss-reference: " + message + "; nothing written");
    process.exit(1);
}

// --- Inputs ---------------------------------------------------------------------------------

if (process.argv.length !== 3)
    fail("usage: node tools/iss-reference.mjs <directory with the saved answers>");
const text = {}, sources = [];
for (const [name, sha256] of Object.entries(INPUTS)) {
    let bytes;
    try {
        bytes = readFileSync(join(process.argv[2], name));
    } catch (error) {
        fail("cannot read " + name + " (" + error.message + ")");
    }
    const actual = createHash("sha256").update(bytes).digest("hex");
    if (actual !== sha256)
        fail(name + " has SHA-256 " + actual + ", expected " + sha256);
    text[name] = bytes.toString("utf8");
    sources.push({ file: name, sha256: sha256, bytes: bytes.length });
}
const ledger = text["requests.jsonl"].trim().split("\n").map((line) => JSON.parse(line));
for (const source of sources) {
    const request = ledger.find((r) => r.sha256 === source.sha256);
    if (request !== undefined)
        Object.assign(source, { url: request.url, retrieved: request.time });
}

/** The rows of a Horizons table, split at the commas. */
function horizonsRows(name) {
    const table = /\n\$\$SOE\n([\s\S]*?)\n\$\$EOE\n/.exec(text[name]);
    if (table === null)
        fail(name + " has no ephemeris");
    return table[1].split("\n").map((line) => line.split(",").map((field) => field.trim()));
}
/** "2026-Dec-22 14:00" or "2026-Dec-22 14:00:00" (UT) to Unix ms. */
const horizonsTime = (field) => Date.parse(field.replace("-Dec-", "-12-").replace(" ", "T") + (field.length > 17 ? "Z" : ":00Z"));

// --- Element sets -----------------------------------------------------------------------------

/** The elements of a two-line set, checksums not looked at. */
function readTle(line1, line2) {
    const year = Number(line1.slice(18, 20));
    const exponent = (s) => Number(s[0] + "." + s.slice(1, 6) + "e" + s.slice(6)) || 0;
    const elements = {
        catalog: Number(line1.slice(2, 7)),
        epochMs: Date.UTC(year < 57 ? 2000 + year : 1900 + year, 0, 1) + (Number(line1.slice(20, 32)) - 1) * DAY,
        bstar: exponent(line1.slice(53, 61)),
        incl: Number(line2.slice(8, 16)), raan: Number(line2.slice(17, 25)), ecc: Number("0." + line2.slice(26, 33).trim()),
        argp: Number(line2.slice(34, 42)), ma: Number(line2.slice(43, 51)), n: Number(line2.slice(52, 63)),
    };
    if (!Object.values(elements).every(Number.isFinite))
        fail("unreadable two-line set: " + line1);
    return elements;
}
function checksumHolds(line) {
    let sum = 0;
    for (const c of line.slice(0, 68))
        sum += c === "-" ? 1 : c >= "0" && c <= "9" ? Number(c) : 0;
    return line.length >= 69 && sum % 10 === Number(line[68]);
}

const sets = JSON.parse(text["sets.json"]).map((set) => {
    if (!checksumHolds(set.line1) || !checksumHolds(set.line2))
        fail("a checksum fails in the element set of " + set.epoch);
    return { source: set.source, elements: readTle(set.line1, set.line2) };
});
const newest = sets[sets.length - 1];
const nearestSet = (ms) => sets.reduce((a, b) => (Math.abs(b.elements.epochMs - ms) < Math.abs(a.elements.epochMs - ms) ? b : a));
const usedSets = [];
/** The set's index in ELEMENT_SETS. */
function setIndex(set) {
    if (usedSets.indexOf(set) < 0)
        usedSets.push(set);
    return usedSets.indexOf(set);
}

// --- Verification cases -------------------------------------------------------------------------

/** Some published lines carry deliberate checksum faults, so the fields are read without the check. */
function verificationCases() {
    const lines = text["SGP4-VER.TLE"].split("\n"), cases = [];
    // The first table of a satellite; one satellite is listed a second time at the end.
    const tables = new Map();
    let table = null;
    for (const line of text["tcppver.out"].split("\n")) {
        const head = /^\s*(\d+) xx/.exec(line);
        if (head !== null) {
            table = [];
            if (!tables.has(Number(head[1])))
                tables.set(Number(head[1]), table);
            continue;
        }
        const row = line.trim().split(/\s+/).slice(0, 7).map(Number);
        if (row.length === 7 && row.every(Number.isFinite))
            table.push(row);
    }
    lines.forEach((line, i) => {
        if (!line.startsWith("1 "))
            return;
        const elements = readTle(line, lines[i + 1]);
        // SGP4's limit between the near-Earth and the deep-space model: a period of 225 minutes.
        if (elements.n > 1440 / 225)
            cases.push({ elements: elements, points: tables.get(elements.catalog) });
    });
    return cases;
}
const verification = verificationCases();
if (verification.length !== 9 || verification.some((c) => c.points === undefined || c.points.length === 0))
    fail("expected the points of 9 near-Earth satellites");

// --- NASA's trajectory ----------------------------------------------------------------------------

const trajectory = text["oem-raw.txt"].split("\n").filter((line) => /^\d{4}-\d\d-\d\dT/.test(line)).map((line) => {
    const fields = line.trim().split(/\s+/);
    return { ms: Date.parse(fields[0] + "Z"), r: fields.slice(1, 4).map(Number), v: fields.slice(4, 7).map(Number) };
});
if (!/REF_FRAME\s*= EME2000/.test(text["oem-raw.txt"]) || !/TIME_SYSTEM\s*= UTC/.test(text["oem-raw.txt"]))
    fail("the trajectory is not in EME2000 and UTC");
const firstDay = trajectory.filter((state) => state.ms <= trajectory[0].ms + DAY);
const nasa = {
    set: setIndex(nearestSet(trajectory[0].ms)),
    states: Array.from({ length: NASA_STATES }, (_, i) => {
        const state = firstDay[Math.round(i * (firstDay.length - 1) / (NASA_STATES - 1))];
        return [state.ms].concat(state.r, state.v);
    }),
};

// --- Sub-points -------------------------------------------------------------------------------------

const subPoints = horizonsRows("hz-sub.txt")
    .map((row) => ({ ms: horizonsTime(row[0]), lat: Number(row[4]), lon: Number(row[3]) }))
    .filter((p) => p.ms <= newest.elements.epochMs)
    .map((p) => [p.ms, p.lat, p.lon, setIndex(nearestSet(p.ms))]);

// --- The independent passes ---------------------------------------------------------------------------

const vec = (x, y, z) => ({ x: x, y: y, z: z });
const dot = (a, b) => a.x * b.x + a.y * b.y + a.z * b.z;
const length = (a) => Math.hypot(a.x, a.y, a.z);

const teme = trajectory.map((state) => {
    const m = j2000ToTeme(state.ms);
    return { ms: state.ms, r: applyMatrix(m, state.r), v: applyMatrix(m, state.v) };
});
/** NASA's position at the instant in the Earth-fixed frame of latLonToVec, Earth radii. */
function nasaPosition(ms) {
    let lo = 0, hi = teme.length - 1;
    while (hi - lo > 1) {
        const mid = (lo + hi) >> 1;
        if (teme[mid].ms <= ms)
            lo = mid;
        else
            hi = mid;
    }
    const a = teme[lo], b = teme[hi], h = (b.ms - a.ms) / 1000, s = (ms - a.ms) / (b.ms - a.ms);
    const r = [0, 1, 2].map((i) => (2 * s ** 3 - 3 * s * s + 1) * a.r[i] + (s ** 3 - 2 * s * s + s) * h * a.v[i]
        + (-2 * s ** 3 + 3 * s * s) * b.r[i] + (s ** 3 - s * s) * h * b.v[i]);
    const g = gmstDegOfDate(ms) * DEG, c = Math.cos(g), sn = Math.sin(g), R = BODY_RADII_KM.earth;
    return vec((r[0] * c + r[1] * sn) / R, r[2] / R, (r[0] * sn - r[1] * c) / R);
}
/** True while at least half of the Sun's disc is above the limb of a globe of radius 1. */
function litThroughCone(p, sun) {
    const d = length(p), cosA = -dot(p, sun) / d;
    return cosA <= 0 || Math.acos(cosA) >= Math.asin(Math.min(1, 1 / d));
}
const E2 = (1 / 298.257223563) * (2 - 1 / 298.257223563);
/** The elevation in degrees of p over a place at sea level on the WGS 84 ellipsoid. */
function elevationFrom(place, p) {
    const up = latLonToVec(place.lat, place.lon), N = 1 / Math.sqrt(1 - E2 * Math.sin(place.lat * DEG) ** 2);
    const d = vec(p.x - up.x * N, p.y - up.y * N * (1 - E2), p.z - up.z * N);
    return Math.asin(dot(d, up) / length(d)) / DEG;
}

function independentPasses(place) {
    const rows = horizonsRows("hz-pass-" + place.name.toLowerCase() + ".txt")
        .map((row) => ({ ms: horizonsTime(row[0]), code: row[1], elevation: Number(row[4]) }));
    if (rows[0].ms !== WINDOW_START || rows[rows.length - 1].ms !== WINDOW_END || rows.some((r, i) => r.ms !== WINDOW_START + i * MINUTE))
        fail("the rows for " + place.name + " do not cover the window minute by minute");
    const passes = [];
    let current = null;
    for (let t = WINDOW_START; t < WINDOW_END; t += 1000) {
        const x = (t - WINDOW_START) / MINUTE;
        let elevation = NaN, visible = false;
        if (rows[Math.floor(x)].elevation >= 1) {
            const i = Math.max(1, Math.min(rows.length - 3, Math.floor(x))), s = x - i;
            const [a, b, c, d] = rows.slice(i - 1, i + 3).map((r) => r.elevation);
            elevation = b + 0.5 * s * (c - a + s * (2 * a - 5 * b + 4 * c - d + s * (3 * (b - c) + d - a)));
            const p = nasaPosition(t), sun = subsolarOfDate(t);
            if (elevation >= HIGH_ELEVATION)
                elevation = elevationFrom(place, p);
            visible = elevation >= MIN_ELEVATION && BRIGHT_CODES.indexOf(rows[Math.round(x)].code) < 0
                && litThroughCone(p, latLonToVec(sun.lat, sun.lon));
        }
        if (visible) {
            if (current === null) {
                current = { start: t, end: t, maxElevation: elevation };
                passes.push(current);
            }
            current.end = t;
            current.maxElevation = Math.max(current.maxElevation, elevation);
        } else {
            current = null;
        }
    }
    return passes.map((p) => ({ start: p.start, end: p.end, maxElevation: Number(p.maxElevation.toFixed(3)) }));
}
const passes = {
    from: WINDOW_START, to: WINDOW_END, set: setIndex(newest),
    places: PLACES.map((place) => Object.assign({}, place, { passes: independentPasses(place) })),
};

// --- The fixture ----------------------------------------------------------------------------------------

/** An array with one element per line. */
const lines = (list, indent) => "[\n" + list.map((x) => indent + "    " + JSON.stringify(x) + ",\n").join("") + indent + "]";
const parts = [
    "// SPDX-License-Identifier: MIT\n"
    + "// Generated by tools/iss-reference.mjs from saved answers; do not edit. The sources and their credits:\n"
    + "// CREDITS.md \"Test reference data\". Instants are Unix ms (UTC), angles degrees (east longitudes\n"
    + "// positive), distances km, velocities km/s.\n",
    "/** The files the numbers come from. */\nexport const SOURCES = " + lines(sources, "") + ";\n",
    "/**\n * The published SGP4 verification cases of the near-Earth satellites: the elements and the points\n"
    + " * [minutes after the epoch, x, y, z, vx, vy, vz] in TEME.\n */\nexport const VERIFICATION = [\n"
    + verification.map((c) => "    {\n        elements: " + JSON.stringify(c.elements) + ",\n        points: " + lines(c.points, "        ") + ",\n    },\n").join("")
    + "];\n",
    "/** Element sets of the station (catalogue number 25544), referred to by index below. */\nexport const ELEMENT_SETS = " + lines(usedSets, "") + ";\n",
    "/**\n * States of NASA's trajectory, [instant, x, y, z, vx, vy, vz] in EME2000, evenly over its first 24\n"
    + " * hours; set is the element set nearest to the trajectory's start.\n */\nexport const NASA = {\n    set: " + nasa.set
    + ",\n    states: " + lines(nasa.states, "    ") + ",\n};\n",
    "/**\n * The points under the station by JPL Horizons, [instant, latitude, longitude, nearest element set]:\n"
    + " * the geodetic place where the line from the Earth's centre to the station meets the ellipsoid.\n */\nexport const SUB_POINTS = "
    + lines(subPoints, "") + ";\n",
    "/**\n * The visible passes between from and to by the independent prediction; set is the element set for the\n"
    + " * modules' own search. start and end are the first and the last visible whole second.\n */\nexport const PASSES = {\n"
    + "    from: " + passes.from + ",\n    to: " + passes.to + ",\n    set: " + passes.set + ",\n    places: [\n"
    + passes.places.map((p) => "        {\n            name: " + JSON.stringify(p.name) + ", lat: " + p.lat + ", lon: " + p.lon + ",\n            passes: "
        + (p.passes.length === 0 ? "[]" : lines(p.passes, "            ")) + ",\n        },\n").join("")
    + "    ],\n};\n",
];
writeFileSync(OUT, parts.join("\n"));
console.log("wrote " + OUT.pathname + ": " + verification.length + " verification satellites with "
    + verification.reduce((sum, c) => sum + c.points.length, 0) + " points, " + usedSets.length + " element sets, "
    + nasa.states.length + " trajectory states, " + subPoints.length + " sub-points, "
    + passes.places.map((p) => p.name + " " + p.passes.length).join(", ") + " passes");
for (const place of passes.places)
    for (const p of place.passes)
        console.log("  " + place.name + " " + new Date(p.start).toISOString().slice(0, 19) + " to " + new Date(p.end).toISOString().slice(11, 19) + ", up to " + p.maxElevation.toFixed(1) + "°");
