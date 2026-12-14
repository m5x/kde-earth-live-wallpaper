// SPDX-License-Identifier: MIT
//
// Write the JPL Horizons reference rows the Moon and planet accuracy test compares
// package/contents/ui/astronomy.mjs with, into tests/node/fixtures/horizons/. Run it in the
// dev shell (Node) with network access:
//
//     nix develop --command node tools/horizons-reference.mjs [name ...]
//
// It makes 10 sequential requests to the Horizons API (ssd.jpl.nasa.gov) and no other host:
// observer tables from the Earth's centre (500@399) for the Moon (301), the Sun (10) and
// Mercury to Neptune (199 … 899), and one table of the Moon from Prague Castle ("moon-prague":
// the WGS 84 geodetic point 50.09° N, 14.40° E, 0.25 km, for the sky bodies' parallax and the
// Moon's position angle), at fixed UT instants given as Julian dates. With names (e.g.
// `moon-prague`), only those requests are made, and only their files and their lines of
// requests.jsonl are rewritten.
//
// The files, committed so that the gate needs no network:
//   <name>.txt      the raw response of the query, verbatim (CSV between $$SOE and $$EOE)
//   requests.jsonl  one JSON line per query: name, url, retrieved (ISO time), status, bytes and
//                   sha256 of the response
//
// Instants: 26 general instants from 2000-01-01 00:00 UTC in steps of 737.3 days and 5.3 hours
// (time of day and season vary), for every body; for the Moon and the Sun also 21 instants of
// the solar eclipses of 2023-10-14, 2024-04-08 and 2026-08-12 (seven along each central line).
// "moon-prague" uses the 26 general instants.
//
// The responses are not byte-identical between runs (the header carries the request time and
// the ephemeris version), so a refresh is a new measurement: re-run
// tests/node/astronomy.horizons.test.mjs and tests/node/skybodies.test.mjs and reset their
// bounds from their reports. Nothing is written unless every request made returns status 200
// with an ephemeris. See docs/development.md "Astronomy module" and "Sky bodies module".
import { createHash } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";

const OUT = new URL("../tests/node/fixtures/horizons/", import.meta.url);
const API = "https://ssd.jpl.nasa.gov/api/horizons.api";
const UNIX_EPOCH_JD = 2440587.5;
const MS_PER_DAY = 86400000;

const jd = (ms) => (ms / MS_PER_DAY + UNIX_EPOCH_JD).toFixed(8);

const general = [];
for (let k = 0; k < 26; k++)
    general.push(jd(Date.UTC(2000, 0, 1, 0, 0, 0) + k * (737.3 * MS_PER_DAY + 5.3 * 3600000)));
if (general[0] !== "2451544.50000000")
    throw new Error("first general instant is " + general[0] + ", expected 2451544.50000000");

// Solar-eclipse instants (JD, UT): 2024-04-08, 2026-08-12, 2023-10-14.
const eclipse = [
    "2460409.20138889", "2460409.22083333", "2460409.24166667", "2460409.28194444", "2460409.30277778",
    "2460409.32222222", "2460409.26201736",
    "2461265.21250000", "2461265.22222222", "2461265.23194444", "2461265.25000000", "2461265.25972222",
    "2461265.26944444", "2461265.24020602",
    "2460232.18333333", "2460232.20555556", "2460232.22777778", "2460232.27222222", "2460232.29444444",
    "2460232.31666667", "2460232.24964699",
];

const BODIES = [
    ["moon", "301"], ["sun", "10"], ["mercury", "199"], ["venus", "299"], ["mars", "499"],
    ["jupiter", "599"], ["saturn", "699"], ["uranus", "799"], ["neptune", "899"],
];

// Every request: its name, target, observer (CENTER and, for a site, COORD_TYPE and SITE_COORD),
// quantities and instants. The query parameters keep one order for every request.
const REQUESTS = BODIES.map(([name, id]) => ({
    name: name,
    command: id,
    site: { CENTER: "'500@399'" },
    quantities: "1,2,9,10,13,14,15,20,24",
    list: name === "moon" || name === "sun" ? general.concat(eclipse) : general,
}));
REQUESTS.push({
    name: "moon-prague",
    command: "301",
    site: { CENTER: "'coord@399'", COORD_TYPE: "GEODETIC", SITE_COORD: "'14.40,50.09,0.25'" },
    quantities: "1,10,13,14,15,17,20,24",
    list: general,
});

function url(request) {
    const q = new URLSearchParams(Object.assign({ format: "text", OBJ_DATA: "NO", MAKE_EPHEM: "YES", EPHEM_TYPE: "OBSERVER" },
        request.site, {
            TIME_TYPE: "UT", ANG_FORMAT: "DEG", EXTRA_PREC: "YES", CSV_FORMAT: "YES", APPARENT: "AIRLESS",
            COMMAND: "'" + request.command + "'", TLIST_TYPE: "JD",
            TLIST: request.list.map((x) => "'" + x + "'").join(" "),
            QUANTITIES: "'" + request.quantities + "'",
        }));
    return API + "?" + q.toString();
}

const names = process.argv.slice(2);
for (const name of names) {
    if (!REQUESTS.some((r) => r.name === name))
        throw new Error("unknown request " + name + "; expected one of " + REQUESTS.map((r) => r.name).join(", "));
}
const selected = names.length > 0 ? REQUESTS.filter((r) => names.indexOf(r.name) >= 0) : REQUESTS;

const results = [];
for (const request of selected) {
    const name = request.name;
    const u = url(request);
    const retrieved = new Date().toISOString();
    const res = await fetch(u);
    const body = await res.text();
    if (res.status !== 200)
        throw new Error(name + ": HTTP status " + res.status + "; nothing written");
    if (!body.includes("\n$$SOE\n") || !body.includes("\n$$EOE\n"))
        throw new Error(name + ": response has no ephemeris ($$SOE … $$EOE); nothing written");
    const bytes = Buffer.byteLength(body);
    const sha256 = createHash("sha256").update(body).digest("hex");
    results.push({ file: name + ".txt", body: body, line: { name: name, url: u, retrieved: retrieved, status: res.status, bytes: bytes, sha256: sha256 } });
}

mkdirSync(OUT, { recursive: true });
for (const r of results) {
    writeFileSync(new URL(r.file, OUT), r.body);
    console.log(r.file, r.line.bytes, "bytes, sha256", r.line.sha256);
}
// requests.jsonl: the lines of the requests made replace their old lines; the order is REQUESTS'.
const lines = new Map();
const jsonl = new URL("requests.jsonl", OUT);
if (names.length > 0 && existsSync(jsonl)) {
    for (const text of readFileSync(jsonl, "utf8").split("\n").filter(Boolean))
        lines.set(JSON.parse(text).name, text);
}
for (const r of results)
    lines.set(r.line.name, JSON.stringify(r.line));
const ordered = REQUESTS.filter((r) => lines.has(r.name)).map((r) => lines.get(r.name));
writeFileSync(jsonl, ordered.join("\n") + "\n");
