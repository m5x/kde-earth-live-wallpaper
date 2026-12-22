// SPDX-License-Identifier: MIT
//
// Write the JPL Horizons positions of the Moon and the Sun the shadow module's accuracy test
// compares package/contents/ui/shadow.mjs with, tests/node/fixtures/shadow-horizons.json. Run it in
// the dev shell (Node) with network access:
//
//     nix develop --command node tools/shadow-horizons-reference.mjs
//
// It makes 12 sequential requests to the Horizons API (ssd.jpl.nasa.gov) and no other host: vector
// tables of the Moon (301) and the Sun (10) from the Earth's centre (500@399) in the ICRF equator,
// kilometres, apparent (light time and stellar aberration, VEC_CORR LT+S), and of the geometric Moon
// (VEC_CORR NONE), of which the distance is kept: the length of the apparent vector is the light's
// path, up to 38 km from the Moon's distance by the Earth's own motion during the light time.
//
// Instants, in Terrestrial Time:
//   - every central-line row, the greatest eclipse, P1 and P4 of the solar eclipses of
//     tests/node/fixtures/solar-eclipses.json: the published UT plus NASA's ΔT of that eclipse;
//   - the greatest eclipse and every contact of the lunar eclipses of
//     tests/node/fixtures/lunar-eclipses.json: the published UT plus NASA's ΔT, taken as
//     greatestTD − greatestUT;
//   - 26 general instants from 2000-01-01 00:00 TT in steps of 737.3 days and 5.3 hours (the grid of
//     tools/horizons-reference.mjs, here read as TT).
//
// Nothing is written unless every request returns status 200 with an ephemeris of the expected
// number of rows at the requested instants. The responses are not byte-identical between runs (the
// header carries the request time and the ephemeris version), so a refresh is a new measurement:
// re-run tests/node/shadow.horizons.test.mjs and reset its bounds from its report. See
// docs/development.md "Shadow module".
import { createHash } from "node:crypto";
import { readFileSync, writeFileSync } from "node:fs";

const FIXTURES = new URL("../tests/node/fixtures/", import.meta.url);
const OUT = new URL("shadow-horizons.json", FIXTURES);
const API = "https://ssd.jpl.nasa.gov/api/horizons.api";
const UNIX_EPOCH_JD = 2440587.5;
const MS_PER_DAY = 86400000;
/** The tables: the instant's field each one fills, the target and the correction. */
const TABLES = [
    { field: "moon", id: "301", correction: "LT+S" },
    { field: "sun", id: "10", correction: "LT+S" },
    { field: "moonDistance", id: "301", correction: "NONE" },
];

const read = (name) => JSON.parse(readFileSync(new URL(name, FIXTURES), "utf8")).eclipses;
const solar = read("solar-eclipses.json"), lunar = read("lunar-eclipses.json");
const jd = (ms) => (ms / MS_PER_DAY + UNIX_EPOCH_JD).toFixed(9);
const iso = (ms) => new Date(ms).toISOString();

// --- Instants: { group, label, tt (ms) } --------------------------------------------------------

const central = [], single = [];
for (const [date, e] of Object.entries(solar)) {
    const tt = (ut) => Math.round(Date.parse(ut) + e.deltaT_s * 1000);
    const rows = e.central.map((row) => ({ group: "solar " + date, label: row.ut.slice(11, 16), tt: tt(row.ut) }));
    const step = rows[1].tt - rows[0].tt;
    if (rows.some((row, i) => row.tt !== rows[0].tt + i * step))
        throw new Error(date + ": the central-line rows are not evenly spaced");
    central.push(rows);
    for (const [label, ut] of [["greatest", e.greatest.ut], ["P1", e.P1.ut], ["P4", e.P4.ut]])
        single.push({ group: "solar " + date, label: label, tt: tt(ut) });
}
for (const [date, e] of Object.entries(lunar)) {
    const deltaT = Date.parse(e.greatestTD) - Date.parse(e.greatestUT);
    for (const [label, ut] of [["greatest", e.greatestUT]].concat(Object.entries(e.contacts)))
        single.push({ group: "lunar " + date, label: label, tt: Date.parse(ut) + deltaT });
}
for (let k = 0; k < 26; k++)
    single.push({ group: "general", label: String(k), tt: Math.round(Date.UTC(2000, 0, 1) + k * (737.3 * MS_PER_DAY + 5.3 * 3600000)) });

// Horizons returns the instants of a list in time order.
const listed = single.slice().sort((a, b) => a.tt - b.tt);

// --- Requests -----------------------------------------------------------------------------------

/** Horizons' calendar time: "YYYY-MM-DD hh:mm:ss.fff". */
const calendar = (ms) => "'" + iso(ms).replace("T", " ").replace("Z", "") + "'";
const requests = [];
for (const table of TABLES) {
    for (const rows of central) {
        requests.push({
            table: table, instants: rows,
            time: { START_TIME: calendar(rows[0].tt), STOP_TIME: calendar(rows[rows.length - 1].tt), STEP_SIZE: "'" + (rows.length - 1) + "'" },
        });
    }
    requests.push({ table: table, instants: listed, time: { TLIST_TYPE: "JD", TLIST: listed.map((x) => "'" + jd(x.tt) + "'").join(" ") } });
}

function url(request) {
    const q = new URLSearchParams(Object.assign({
        format: "text", OBJ_DATA: "NO", MAKE_EPHEM: "YES", EPHEM_TYPE: "VECTORS", COMMAND: "'" + request.table.id + "'",
        CENTER: "'500@399'", VEC_CORR: "'" + request.table.correction + "'", REF_SYSTEM: "ICRF", REF_PLANE: "FRAME", TIME_TYPE: "TDB",
        OUT_UNITS: "KM-S", VEC_TABLE: "'1'", CSV_FORMAT: "YES",
    }, request.time));
    return API + "?" + q.toString();
}

const log = [];
for (const request of requests) {
    const u = url(request), name = request.table.field + ", " + (request.instants === listed ? "single instants" : request.instants[0].group);
    const retrieved = new Date().toISOString();
    const res = await fetch(u);
    const body = await res.text();
    if (res.status !== 200)
        throw new Error(name + ": HTTP status " + res.status + "; nothing written");
    const ephemeris = /\n\$\$SOE\n([\s\S]*?)\n\$\$EOE\n/.exec(body);
    if (ephemeris === null)
        throw new Error(name + ": response has no ephemeris ($$SOE … $$EOE); nothing written\n" + body.slice(-600));
    const rows = ephemeris[1].split("\n").map((line) => line.split(","));
    if (rows.length !== request.instants.length)
        throw new Error(name + ": " + rows.length + " rows, expected " + request.instants.length + "; nothing written");
    rows.forEach((row, i) => {
        const instant = request.instants[i], xyz = [row[2], row[3], row[4]].map(Number);
        if (Math.abs(Number(row[0]) - Number(jd(instant.tt))) > 1e-8 || !xyz.every((x) => Number.isFinite(x) && x !== 0))
            throw new Error(name + ": unexpected row " + row.join(",") + " for " + iso(instant.tt) + "; nothing written");
        const round = (x) => Number(x.toFixed(3));
        instant[request.table.field] = request.table.correction === "NONE" ? round(Math.hypot(...xyz)) : xyz.map(round);
    });
    log.push({ field: request.table.field, instants: rows.length, url: u, retrieved: retrieved, sha256: createHash("sha256").update(body).digest("hex") });
    console.log(name + ": " + rows.length + " rows");
}

// --- The fixture: one instant per line ----------------------------------------------------------

const groups = {};
for (const instant of central.flat().concat(single)) {
    groups[instant.group] = groups[instant.group] || [];
    groups[instant.group].push({ label: instant.label, tt: iso(instant.tt), moon: instant.moon, moonDistance: instant.moonDistance, sun: instant.sun });
}
const head = {
    source: "JPL Horizons (ssd.jpl.nasa.gov), Solar System Dynamics Group, NASA/JPL-Caltech",
    notes: "moon and sun: apparent geocentric vectors (light time and stellar aberration, VEC_CORR LT+S), ICRF equator, km, rounded to 1 m; moonDistance: the geometric distance of the Moon's centre (VEC_CORR NONE), km. tt is Terrestrial Time written as an ISO string: the published UT plus NASA's ΔT for the eclipses, a fixed grid for the general instants. Horizons is asked for the same number in TDB, which differs from TT by less than 2 ms. Labels: the published UT minute of a central-line row, a contact, the greatest eclipse, or the index of a general instant.",
    requests: log,
};
const lines = Object.entries(groups).map(([name, list]) => "    " + JSON.stringify(name) + ": [\n"
    + list.map((x) => "      " + JSON.stringify(x)).join(",\n") + "\n    ]");
writeFileSync(OUT, JSON.stringify(head, null, 2).replace(/\n\}$/, ",\n  \"instants\": {\n" + lines.join(",\n") + "\n  }\n}\n"));
console.log("wrote " + OUT.pathname);
