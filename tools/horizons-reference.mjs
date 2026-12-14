// SPDX-License-Identifier: MIT
//
// Write the JPL Horizons reference rows the Moon and planet accuracy test compares
// package/contents/ui/astronomy.mjs with, into tests/node/fixtures/horizons/. Run it in the
// dev shell (Node) with network access:
//
//     nix develop --command node tools/horizons-reference.mjs
//
// It makes 9 sequential requests to the Horizons API (ssd.jpl.nasa.gov) and no other host:
// observer tables from the Earth's centre (500@399) for the Moon (301), the Sun (10) and
// Mercury to Neptune (199 … 899) at fixed UT instants given as Julian dates.
//
// The files, committed so that the gate needs no network:
//   <body>.txt      the raw response of the body's query, verbatim (CSV between $$SOE and $$EOE)
//   requests.jsonl  one JSON line per query: name, url, retrieved (ISO time), status, bytes and
//                   sha256 of the response
//
// Instants: 26 general instants from 2000-01-01 00:00 UTC in steps of 737.3 days and 5.3 hours
// (time of day and season vary), for every body; for the Moon and the Sun also 21 instants of
// the solar eclipses of 2023-10-14, 2024-04-08 and 2026-08-12 (seven along each central line).
//
// The responses are not byte-identical between runs (the header carries the request time and
// the ephemeris version), so a refresh is a new measurement: re-run
// tests/node/astronomy.horizons.test.mjs and reset its bounds from its report. Nothing is
// written unless every request returns status 200 with an ephemeris. See
// docs/development.md "Astronomy module".
import { createHash } from "node:crypto";
import { mkdirSync, writeFileSync } from "node:fs";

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

function url(id, list) {
    const q = new URLSearchParams({
        format: "text", OBJ_DATA: "NO", MAKE_EPHEM: "YES", EPHEM_TYPE: "OBSERVER", CENTER: "'500@399'",
        TIME_TYPE: "UT", ANG_FORMAT: "DEG", EXTRA_PREC: "YES", CSV_FORMAT: "YES", APPARENT: "AIRLESS",
        COMMAND: "'" + id + "'", TLIST_TYPE: "JD",
        TLIST: list.map((x) => "'" + x + "'").join(" "),
        QUANTITIES: "'1,2,9,10,13,14,15,20,24'",
    });
    return API + "?" + q.toString();
}

const results = [];
for (const [name, id] of BODIES) {
    const list = name === "moon" || name === "sun" ? general.concat(eclipse) : general;
    const u = url(id, list);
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
writeFileSync(new URL("requests.jsonl", OUT), results.map((r) => JSON.stringify(r.line)).join("\n") + "\n");
