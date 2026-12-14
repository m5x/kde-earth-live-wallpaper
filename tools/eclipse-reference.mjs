// SPDX-License-Identifier: MIT
//
// Write the NASA reference data of the solar-eclipse tests, tests/node/fixtures/solar-eclipses.json,
// from the NASA Eclipse Web Site (Fred Espenak). Run it in the dev shell (Node) with network
// access:
//
//     nix develop --command node tools/eclipse-reference.mjs
//
// It makes 6 sequential requests to eclipse.gsfc.nasa.gov and no other host: the path table and
// the Besselian-element page of the total solar eclipses of 2024-04-08 and 2026-08-12 and of the
// annular eclipse of 2023-10-14.
//
// Per eclipse the fixture holds: the two pages' URLs, retrieval times and SHA-256; the published
// polynomial Besselian elements and their t0 (TT); the published ΔT; the instant (UT) and the point
// of greatest eclipse; every two-minute row of the central line (UT, geodetic WGS 84 latitude and
// east-positive longitude, degrees; the "Limits" rows without a time are left out); and the global
// first and last penumbral contacts P1 and P4 in UT. The pages do not publish P1 and P4: they are
// derived from the polynomial elements as the instants where √(x² + y²) = 1 + l1 (the penumbra's
// edge touches the Earth's limb in the fundamental plane, spherical Earth), found to 0.1 s and
// converted to UT with the published ΔT, and marked "derived".
//
// Nothing is written unless every request returns status 200 and every page parses. A refresh
// that changes the data is a new measurement: re-run tests/node/shadow.test.mjs and reset its
// bounds from its report. See docs/development.md "Shadow module".
import { createHash } from "node:crypto";
import { writeFileSync } from "node:fs";

const OUT = new URL("../tests/node/fixtures/solar-eclipses.json", import.meta.url);
const HOST = "https://eclipse.gsfc.nasa.gov/";
const ECLIPSES = [["2024-04-08", "SE2024Apr08T"], ["2026-08-12", "SE2026Aug12T"], ["2023-10-14", "SE2023Oct14A"]];

async function fetchPage(path) {
    const url = HOST + path;
    const retrieved = new Date().toISOString();
    const res = await fetch(url);
    const buf = Buffer.from(await res.arrayBuffer());
    if (res.status !== 200)
        throw new Error(`${url}: HTTP ${res.status}`);
    return { url, retrieved, sha256: createHash("sha256").update(buf).digest("hex"), text: buf.toString("latin1") };
}

const angle = (d, m, h) => (Number(d) + Number(m) / 60) * (h === "S" || h === "W" ? -1 : 1);
const round6 = (x) => Number(x.toFixed(6));

/** The central-line rows, the ΔT and the greatest eclipse of a path table. */
function parsePath(date, text) {
    const central = [];
    // UT, northern limit, southern limit, central line, ratio, Sun altitude, azimuth, width, duration
    const re = /^\s*(\d\d):(\d\d)\s+(?:\d+ \d+\.\d[NS] \d+ \d+\.\d[EW]|-\s+-)\s+(?:\d+ \d+\.\d[NS] \d+ \d+\.\d[EW]|-\s+-)\s+(\d+) (\d+\.\d)([NS]) (\d+) (\d+\.\d)([EW])\s+\d\.\d+\s+\d+\s+\S+\s+\d+/gm;
    let m;
    while ((m = re.exec(text)))
        central.push({ ut: `${date}T${m[1]}:${m[2]}:00Z`, lat: round6(angle(m[3], m[4], m[5])), lon: round6(angle(m[6], m[7], m[8])) });
    const flat = text.replace(/<[^>]*>/g, " ").replace(/\s+/g, " ");
    const dT = /&Delta;T\s*=\s*([\d.]+)/.exec(flat);
    const ge = /Greatest Eclipse<\/a>:\s*Time =\s*([\d:.]+) UT\s*Lat =\s*(\d+)&#176;([\d.]+)&#39;([NS])\s*Long =\s*(\d+)&#176;([\d.]+)&#39;([EW])/.exec(text);
    if (central.length === 0 || !dT || !ge)
        throw new Error(`${date}: the path table did not parse`);
    return {
        deltaT: Number(dT[1]), central,
        greatest: { ut: `${date}T${ge[1]}Z`, lat: round6(angle(ge[2], ge[3], ge[4])), lon: round6(angle(ge[5], ge[6], ge[7])) },
    };
}

/** The polynomial Besselian elements (t0 in TT) of a Besselian-element page. */
function parseElements(date, html) {
    const text = html.replace(/<[^>]*>/g, "");
    const t0 = /(\d\d):(\d\d):([\d.]+)\s*TDT\s*\(=t0\)/.exec(text);
    if (!t0)
        throw new Error(`${date}: no t0 on the Besselian-element page`);
    const tail = text.slice(text.indexOf("(=t0)"));
    const rows = [0, 1, 2, 3].map((n) => {
        const row = new RegExp("^\\s+" + n + "\\s+(.*)$", "m").exec(tail);
        if (!row)
            throw new Error(`${date}: no row ${n} of the Besselian elements`);
        return row[1].trim().split(/\s+/).map(Number);
    });
    const coefficients = {};
    ["x", "y", "d", "l1", "l2", "mu"].forEach((k, i) => { coefficients[k] = rows.map((r) => (r[i] === undefined ? 0 : r[i])); });
    return {
        t0: `${date}T${t0[1]}:${t0[2]}:${t0[3]} TT`,
        t0Ms: Date.parse(`${date}T${t0[1]}:${t0[2]}:${t0[3].padStart(4, "0")}Z`),
        coefficients,
    };
}

/** P1 and P4 (UT ms) from the elements: where √(x² + y²) − (1 + l1) changes sign. */
function penumbralContacts(el, deltaT) {
    const at = (ms, k) => {
        const t = (ms - el.t0Ms) / 3600000, c = el.coefficients[k];
        return c[0] + c[1] * t + c[2] * t * t + c[3] * t * t * t;
    };
    const f = (ms) => Math.hypot(at(ms, "x"), at(ms, "y")) - (1 + at(ms, "l1"));
    const contacts = [];
    const step = 10000, from = el.t0Ms - 3.5 * 3600000, to = el.t0Ms + 3.5 * 3600000;
    for (let ms = from + step; ms <= to; ms += step) {
        if (Math.sign(f(ms)) === Math.sign(f(ms - step)))
            continue;
        let a = ms - step, b = ms;
        for (let i = 0; i < 50; i++) {
            const mid = (a + b) / 2;
            if (Math.sign(f(mid)) === Math.sign(f(a)))
                a = mid;
            else
                b = mid;
        }
        contacts.push((a + b) / 2 - deltaT * 1000);
    }
    if (contacts.length !== 2)
        throw new Error(`${contacts.length} penumbral contacts found, expected 2`);
    return contacts;
}

const iso = (ms) => new Date(Math.round(ms / 100) * 100).toISOString().replace(/\.000Z$/, "Z").replace(/(\.\d)00Z$/, "$1Z");
const out = {
    source: "NASA Eclipse Web Site (eclipse.gsfc.nasa.gov), path tables and Besselian elements",
    acknowledgment: "Eclipse Predictions by Fred Espenak, NASA's GSFC",
    notes: "Times UT; latitudes geodetic (WGS 84), longitudes east-positive, degrees. P1 and P4 are not published on these pages: they are derived from the page's polynomial Besselian elements (x² + y² = (1 + l1)², converted to UT with the published ΔT) and marked \"derived\".",
    eclipses: {},
};
for (const [date, stem] of ECLIPSES) {
    const path = await fetchPage(`SEpath/SEpath2001/${stem}path.html`);
    const bessel = await fetchPage(`SEbeselm/SEbeselm2001/${stem}beselm.html`);
    const p = parsePath(date, path.text);
    const el = parseElements(date, bessel.text);
    const [p1, p4] = penumbralContacts(el, p.deltaT);
    out.eclipses[date] = {
        pathTable: { url: path.url, retrieved: path.retrieved, sha256: path.sha256 },
        besselianElements: { url: bessel.url, retrieved: bessel.retrieved, sha256: bessel.sha256, t0: el.t0, coefficients: el.coefficients },
        deltaT_s: p.deltaT,
        greatest: p.greatest,
        P1: { ut: iso(p1), source: "derived" },
        P4: { ut: iso(p4), source: "derived" },
        central: p.central,
    };
    console.log(`${date}: ${p.central.length} central-line rows, ΔT ${p.deltaT} s, greatest eclipse ${p.greatest.ut}, P1 ${iso(p1)}, P4 ${iso(p4)} (derived)`);
}
// One central-line row and one coefficient row per line.
let json = JSON.stringify(out, null, 2);
json = json.replace(/\{\n\s+"ut": ("[^"]+"),\n\s+"lat": ([-\d.]+),\n\s+"lon": ([-\d.]+)\n\s+\}/g, '{ "ut": $1, "lat": $2, "lon": $3 }');
json = json.replace(/\[\n\s+([-\d.]+),\n\s+([-\d.]+),\n\s+([-\d.]+),\n\s+([-\d.]+)\n\s+\]/g, "[$1, $2, $3, $4]");
json = json.replace(/\{\n\s+"ut": ("[^"]+"),\n\s+"source": "derived"\n\s+\}/g, '{ "ut": $1, "source": "derived" }');
writeFileSync(OUT, json + "\n");
console.log(`wrote ${new URL(OUT).pathname}`);
