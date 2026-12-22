// SPDX-License-Identifier: MIT
//
// Write the observed ΔT = TT − UT of the shadow module, tests/node/fixtures/delta-t.json, from the
// IERS Earth Orientation Centre (Paris Observatory). Run it in the dev shell (Node) with network
// access:
//
//     nix develop --command node tools/deltat-reference.mjs
//
// It makes 2 sequential requests to hpiers.obspm.fr and no other host: the IERS EOP 20 C04 series
// (eopc04.1962-now, sampled at 0h UTC, UT1−UTC in seconds in its eighth column after YR MM DD HH
// MJD x y) and the IERS leap-second table (Leap_Second.dat, TAI−UTC from each MJD on).
//
// ΔT = 32.184 s + (TAI−UTC) − (UT1−UTC) for every day of the series from 1972-01-01 on. The fixture
// holds: the two files' URLs, retrieval times and SHA-256; the nodes of the module's table (0h UTC on
// 1 January of every year from 2000 before the last observed day, then that day; 0.001 s); the
// extrapolation rate (the last day's value minus the value on the same calendar day one year
// earlier, per Julian year; 0.0001 s per year); the value on the 1st of every month from 2000-01 on;
// the observed ΔT at the greatest eclipse of every eclipse of tests/node/fixtures/solar-eclipses.json
// and lunar-eclipses.json (linear between the two bracketing days) beside NASA's ΔT of it; and the
// hindcast of the extrapolation rule against holding the value flat (1 January values, horizons of
// 1, 2, 3, 5 and 10 years, start years from 1990).
//
// Nothing is written unless both requests return status 200, both files parse and the leap-second
// table is valid on every day used. The tool then prints the module table of shadow.mjs as
// JavaScript literals. A refresh is a new measurement: copy the printed table into shadow.mjs and
// re-run the shadow tests and reset their bounds from their reports. See docs/development.md
// "Shadow module".
import { createHash } from "node:crypto";
import { readFileSync, writeFileSync } from "node:fs";

const OUT = new URL("../tests/node/fixtures/delta-t.json", import.meta.url);
const SOLAR = new URL("../tests/node/fixtures/solar-eclipses.json", import.meta.url);
const LUNAR = new URL("../tests/node/fixtures/lunar-eclipses.json", import.meta.url);
const EOP_URL = "https://hpiers.obspm.fr/iers/eop/eopc04/eopc04.1962-now";
const LEAP_URL = "https://hpiers.obspm.fr/iers/bul/bulc/Leap_Second.dat";
const FIRST_NODE_YEAR = 2000;
const FIRST_DAY_MS = Date.UTC(1972, 0, 1);
const HINDCAST_FROM = 1990;
const HORIZONS = [1, 2, 3, 5, 10];
const TT_MINUS_TAI = 32.184;
const DAY_MS = 86400000;
const MJD_UNIX = 40587;
const MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September",
    "October", "November", "December"];

async function fetchFile(url) {
    const retrieved = new Date().toISOString();
    const res = await fetch(url);
    const buf = Buffer.from(await res.arrayBuffer());
    if (res.status !== 200)
        throw new Error(`${url}: HTTP ${res.status}`);
    return { url, retrieved, sha256: createHash("sha256").update(buf).digest("hex"), text: buf.toString("latin1") };
}

const round = (x, digits) => Number(x.toFixed(digits));
const day = (ms) => new Date(ms).toISOString().slice(0, 10);

/** UT1−UTC (s) per day (ms of 0h UTC) of the C04 series, in order. */
function parseEop(text) {
    const days = [];
    for (const line of text.split("\n")) {
        if (line.startsWith("#") || line.trim() === "")
            continue;
        const f = line.trim().split(/\s+/);
        const [yr, mm, dd, hh, mjd, , , ut1] = f.map(Number);
        if (f.length < 8 || ![yr, mm, dd, hh, mjd, ut1].every(Number.isFinite) || hh !== 0)
            throw new Error(`C04: cannot parse the row "${line}"`);
        const ms = Date.UTC(yr, mm - 1, dd);
        if (ms !== (mjd - MJD_UNIX) * DAY_MS)
            throw new Error(`C04: the date and the MJD of the row "${line}" disagree`);
        if (days.length > 0 && ms !== days[days.length - 1].ms + DAY_MS)
            throw new Error(`C04: the row "${line}" does not follow the previous day`);
        days.push({ ms, ut1MinusUtc: ut1 });
    }
    if (days.length === 0)
        throw new Error("C04: no rows");
    return days;
}

/** The leap-second steps [{ ms, taiMinusUtc }] and the table's expiry (ms of 0h UTC). */
function parseLeap(text) {
    const steps = [];
    for (const m of text.matchAll(/^\s+(\d+\.\d)\s+(\d+)\s+(\d+)\s+(\d{4})\s+(\d+)\s*$/gm)) {
        const ms = (Number(m[1]) - MJD_UNIX) * DAY_MS;
        if (ms !== Date.UTC(Number(m[4]), Number(m[3]) - 1, Number(m[2])))
            throw new Error(`Leap_Second.dat: the date and the MJD of "${m[0].trim()}" disagree`);
        steps.push({ ms, taiMinusUtc: Number(m[5]) });
    }
    const exp = /File expires on\s+(\d+)\s+([A-Za-z]+)\s+(\d{4})/.exec(text);
    if (steps.length === 0 || !exp || MONTHS.indexOf(exp[2]) < 0)
        throw new Error("Leap_Second.dat: did not parse");
    return { steps, expiresMs: Date.UTC(Number(exp[3]), MONTHS.indexOf(exp[2]), Number(exp[1])) };
}

const eop = await fetchFile(EOP_URL);
const leap = await fetchFile(LEAP_URL);
const series = parseEop(eop.text);
const leaps = parseLeap(leap.text);

// ΔT per day from 1972-01-01.
const deltaT = new Map();
let lastMs = -Infinity;
for (const d of series) {
    if (d.ms < FIRST_DAY_MS)
        continue;
    if (d.ms < leaps.steps[0].ms || d.ms >= leaps.expiresMs)
        throw new Error(`Leap_Second.dat does not cover ${day(d.ms)}`);
    let tai = null;
    for (const s of leaps.steps)
        if (s.ms <= d.ms)
            tai = s.taiMinusUtc;
    deltaT.set(d.ms, TT_MINUS_TAI + tai - d.ut1MinusUtc);
    lastMs = d.ms;
}
const at = (ms) => {
    const v = deltaT.get(ms);
    if (v === undefined)
        throw new Error(`no ΔT on ${day(ms)}`);
    return v;
};
const finalDate = new Date(lastMs);
const lastYear = finalDate.getUTCFullYear();

// The nodes: 1 January of each year from FIRST_NODE_YEAR before the last day, then the last day.
const nodes = [];
for (let y = FIRST_NODE_YEAR; Date.UTC(y, 0, 1) < lastMs; y++)
    nodes.push({ date: day(Date.UTC(y, 0, 1)), deltaT_s: round(at(Date.UTC(y, 0, 1)), 3) });
nodes.push({ date: day(lastMs), deltaT_s: round(at(lastMs), 3) });

// The rate: the last day against the same calendar day one year earlier.
const yearEarlier = Date.UTC(lastYear - 1, finalDate.getUTCMonth(), finalDate.getUTCDate());
const rate = round((at(lastMs) - at(yearEarlier)) / ((lastMs - yearEarlier) / DAY_MS / 365.25), 4);

const monthly = [];
for (let y = FIRST_NODE_YEAR; y <= lastYear; y++)
    for (let m = 0; m < 12; m++)
        if (Date.UTC(y, m, 1) <= lastMs)
            monthly.push({ date: day(Date.UTC(y, m, 1)), deltaT_s: round(at(Date.UTC(y, m, 1)), 3) });

// The observed ΔT at each fixture eclipse's greatest eclipse, linear between the two days.
const eclipses = {};
const observedAt = (iso) => {
    const ms = Date.parse(iso), d0 = Math.floor(ms / DAY_MS) * DAY_MS, f = (ms - d0) / DAY_MS;
    return round(at(d0) + (at(d0 + DAY_MS) - at(d0)) * f, 3);
};
for (const [date, e] of Object.entries(JSON.parse(readFileSync(SOLAR, "utf8")).eclipses))
    eclipses[date] = { kind: "solar", greatestUT: e.greatest.ut, deltaT_s: observedAt(e.greatest.ut), nasaDeltaT_s: e.deltaT_s };
for (const [date, e] of Object.entries(JSON.parse(readFileSync(LUNAR, "utf8")).eclipses))
    eclipses[date] = {
        kind: "lunar", greatestUT: e.greatestUT, deltaT_s: observedAt(e.greatestUT),
        nasaDeltaT_s: e.greatestTD ? round((Date.parse(e.greatestTD) - Date.parse(e.greatestUT)) / 1000, 1) : e.deltaT_s,
    };

// The hindcast at the 1 January values: the one-year rate rule against holding the value flat.
const jan1 = (y) => at(Date.UTC(y, 0, 1));
const lastJan1Year = new Date(nodes[nodes.length - 2].date + "T00:00:00Z").getUTCFullYear();
const hindcast = HORIZONS.map((h) => {
    const rule = [], flat = [];
    for (let y = HINDCAST_FROM; y + h <= lastJan1Year; y++) {
        const observed = jan1(y + h);
        rule.push(Math.abs(jan1(y) + (jan1(y) - jan1(y - 1)) * h - observed));
        flat.push(Math.abs(jan1(y) - observed));
    }
    const stats = (a) => ({ mean_s: round(a.reduce((s, x) => s + x, 0) / a.length, 3), max_s: round(Math.max(...a), 3) });
    return { horizon_years: h, startYears: `${HINDCAST_FROM}–${lastJan1Year - h}`, count: rule.length, rule: stats(rule), flat: stats(flat) };
});

const out = {
    source: "IERS Earth Orientation Centre (Paris Observatory, hpiers.obspm.fr): IERS EOP 20 C04 series (UT1−UTC) and the IERS leap-second table (TAI−UTC)",
    notes: "ΔT = TT − UT1 = 32.184 s + (TAI−UTC) − (UT1−UTC), seconds, from the C04 values sampled at 0h UTC. nodes: 0h UTC on 1 January of every year from 2000 before the last observed day, then that day; values rounded to 0.001 s. rate_s_per_year: the last day's value minus the value on the same calendar day one year earlier, per Julian year of 365.25 days, rounded to 0.0001. monthly: 0h UTC on the 1st of every month, 0.001 s. eclipses: the observed ΔT at the greatest eclipse of each fixture eclipse, linear between the two bracketing days, 0.001 s, with NASA's ΔT (the published value; for a lunar eclipse greatestTD − greatestUT when both are published). hindcast: at the 1 January values, |value at Y + (value at Y − value at Y−1) · H − value at Y+H| (rule) and |value at Y − value at Y+H| (flat), seconds.",
    files: [eop, leap].map((f) => ({ url: f.url, retrieved: f.retrieved, sha256: f.sha256 })),
    nodes,
    rate_s_per_year: rate,
    eclipses,
    hindcast,
    monthly,
};
let json = JSON.stringify(out, null, 2);
json = json.replace(/\{\n\s+"date": ("[^"]+"),\n\s+"deltaT_s": ([-\d.]+)\n\s+\}/g, '{ "date": $1, "deltaT_s": $2 }');
json = json.replace(/\{\n\s+"mean_s": ([-\d.]+),\n\s+"max_s": ([-\d.]+)\n\s+\}/g, '{ "mean_s": $1, "max_s": $2 }');
writeFileSync(OUT, json + "\n");

const final = nodes[nodes.length - 1];
console.log(`C04 ${day(series[0].ms)} … ${day(lastMs)}, leap-second table valid until ${day(leaps.expiresMs)}; ` +
    `${nodes.length} nodes, ΔT ${nodes[0].deltaT_s} s on ${nodes[0].date} … ${final.deltaT_s} s on ${final.date}, rate ${rate} s per year`);
for (const [date, e] of Object.entries(eclipses))
    console.log(`${date} (${e.kind}): observed ΔT ${e.deltaT_s} s, NASA ${e.nasaDeltaT_s} s`);
for (const h of hindcast)
    console.log(`hindcast ${h.horizon_years} y (${h.count} starts ${h.startYears}): rule mean ${h.rule.mean_s} max ${h.rule.max_s} s; flat mean ${h.flat.mean_s} max ${h.flat.max_s} s`);
console.log(`wrote ${new URL(OUT).pathname}`);
console.log("\nThe table of package/contents/ui/shadow.mjs:\n");
const yearly = nodes.slice(0, -1).map((n) => n.deltaT_s.toFixed(3));
const lines = [];
for (let i = 0; i < yearly.length; i += 10)
    lines.push("    " + yearly.slice(i, i + 10).join(", ") + ",");
console.log(`const DELTA_T_FIRST_YEAR = ${FIRST_NODE_YEAR};`);
console.log(`const DELTA_T_YEARLY = [\n${lines.join("\n")}\n];`);
console.log(`const DELTA_T_FINAL_MS = Date.UTC(${finalDate.getUTCFullYear()}, ${finalDate.getUTCMonth()}, ${finalDate.getUTCDate()});`);
console.log(`const DELTA_T_FINAL = ${final.deltaT_s.toFixed(3)};`);
console.log(`const DELTA_T_RATE = ${rate.toFixed(4)};`);
