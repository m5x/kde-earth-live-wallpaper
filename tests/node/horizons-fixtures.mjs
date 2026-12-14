// SPDX-License-Identifier: MIT
// Reader of the JPL Horizons observer tables in tests/node/fixtures/horizons/, written by
// tools/horizons-reference.mjs (CSV between $$SOE and $$EOE, column names in the line two
// above $$SOE).
import { readFileSync } from "node:fs";

const DIR = new URL("fixtures/horizons/", import.meta.url);
const MONTHS = { Jan: 0, Feb: 1, Mar: 2, Apr: 3, May: 4, Jun: 5, Jul: 6, Aug: 7, Sep: 8, Oct: 9, Nov: 10, Dec: 11 };

/**
 * The table of a body ("moon", "sun", "mercury" … "neptune"):
 * { rows, header, westLongitude, radiiKm }. Each row holds `ms` (the UT instant, ms since
 * the Unix epoch) and every numeric column by its header name. westLongitude is true when
 * the "Target pole/equ" line declares west-positive longitudes; radiiKm are the three
 * "Target radii" values (a, b, c) in km.
 */
export function readHorizons(name) {
    const text = readFileSync(new URL(name + ".txt", DIR), "utf8");
    const lines = text.split("\n");
    const soe = lines.indexOf("$$SOE"), eoe = lines.indexOf("$$EOE");
    if (soe < 2 || eoe < soe)
        throw new Error(name + ": no ephemeris in the fixture");
    const header = lines[soe - 2].split(",").map((s) => s.trim());
    const rows = [];
    for (const line of lines.slice(soe + 1, eoe)) {
        const fields = line.split(",").map((s) => s.trim());
        const m = /^(\d+)-(\w+)-(\d+) (\d+):(\d+)(?::(\d+(?:\.\d+)?))?$/.exec(fields[0]);
        if (m === null)
            throw new Error(name + ": unreadable time " + fields[0]);
        const ms = Date.UTC(+m[1], MONTHS[m[2]], +m[3], +m[4], +m[5]) + Math.round((m[6] ? +m[6] : 0) * 1000);
        const row = { ms: ms };
        header.forEach((h, i) => {
            if (i > 0 && h)
                row[h] = Number(fields[i]);
        });
        rows.push(row);
    }
    const pole = lines.find((l) => l.startsWith("Target pole/equ")) || "";
    const radii = /Target radii\s*:\s*([\d.]+),\s*([\d.]+),\s*([\d.]+)/.exec(text);
    return {
        rows: rows,
        header: header,
        westLongitude: /West-longitude positive/.test(pole),
        radiiKm: radii ? [+radii[1], +radii[2], +radii[3]] : null,
    };
}
