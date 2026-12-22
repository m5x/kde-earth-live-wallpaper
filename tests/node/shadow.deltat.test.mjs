// SPDX-License-Identifier: MIT
// Checks of the ΔT model of package/contents/ui/shadow.mjs (deltaTSeconds): it equals the observed
// IERS value at every node of its table, stays within the measured bound of the observed daily
// values between the nodes and at every fixture eclipse, holds the first node's value before it,
// continues at the documented rate after the last node, and is continuous at every node.
//
// Reference data: tests/node/fixtures/delta-t.json (tools/deltat-reference.mjs: the IERS EOP 20 C04
// series and the IERS leap-second table, IERS Earth Orientation Centre, Paris Observatory).
//
// Bounds: each is the measured value rounded up (0.01 s); the module and the fixture are
// deterministic, so a bound fails only when the model or the fixture changes (docs/development.md
// "Shadow module"). Invalid times and the clock are checked in shadow.test.mjs.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

import { deltaTSeconds } from "../../package/contents/ui/shadow.mjs";

const FIXTURE = JSON.parse(readFileSync(new URL("fixtures/delta-t.json", import.meta.url), "utf8"));
const NODES = FIXTURE.nodes;
const FINAL = NODES[NODES.length - 1];
const DAY_MS = 86400000;
const JULIAN_YEAR_MS = 365.25 * DAY_MS;

// The module against the observed value on the 1st of every month up to the last node, seconds.
const INTERPOLATION_BOUND_S = 0.08;
// The module against the observed value at the greatest eclipse of each fixture eclipse, seconds.
const ECLIPSE_BOUND_S = 0.05;

const msOf = (date) => Date.parse(date + "T00:00:00Z");

test("deltaTSeconds equals the observed value at every node of the table", () => {
    for (const n of NODES)
        assert.ok(Math.abs(deltaTSeconds(msOf(n.date)) - n.deltaT_s) <= 1e-9, `${n.date}: ${deltaTSeconds(msOf(n.date))} s, fixture ${n.deltaT_s} s`);
});

test("between the nodes deltaTSeconds lies within the measured bound of the observed monthly values", () => {
    let worst = 0, at = "";
    for (const m of FIXTURE.monthly) {
        if (msOf(m.date) > msOf(FINAL.date))
            continue;
        const e = Math.abs(deltaTSeconds(msOf(m.date)) - m.deltaT_s);
        if (e > worst) {
            worst = e;
            at = m.date;
        }
    }
    console.log(`ΔT interpolation: ${FIXTURE.monthly.length} monthly values, max |module − observed| ${worst.toFixed(3)} s on ${at}`);
    assert.ok(worst <= INTERPOLATION_BOUND_S, `${worst} s on ${at}`);
});

test("at each fixture eclipse deltaTSeconds lies within the measured bound of the observed value", () => {
    const report = [];
    let worst = 0;
    for (const [date, e] of Object.entries(FIXTURE.eclipses)) {
        const dt = deltaTSeconds(Date.parse(e.greatestUT));
        worst = Math.max(worst, Math.abs(dt - e.deltaT_s));
        report.push(`${date} ${dt.toFixed(3)} s (observed ${e.deltaT_s} s, NASA ${e.nasaDeltaT_s} s)`);
        assert.ok(Math.abs(dt - e.deltaT_s) <= ECLIPSE_BOUND_S, `${date}: ${dt} s, observed ${e.deltaT_s} s`);
    }
    console.log(`ΔT at the eclipses: ${report.join("; ")}; max |module − observed| ${worst.toFixed(3)} s`);
});

test("after the last node deltaTSeconds continues at the fixture's rate", () => {
    for (const years of [0.5, 1, 5, 25]) {
        const expected = FINAL.deltaT_s + FIXTURE.rate_s_per_year * years;
        const dt = deltaTSeconds(msOf(FINAL.date) + years * JULIAN_YEAR_MS);
        assert.ok(Math.abs(dt - expected) <= 1e-9, `+${years} y: ${dt} s, expected ${expected} s`);
    }
});

test("before the first node deltaTSeconds holds the first node's value", () => {
    for (const iso of ["1999-06-01T00:00:00Z", "1800-12-21T00:00:00Z"])
        assert.equal(deltaTSeconds(Date.parse(iso)), NODES[0].deltaT_s, iso);
});

test("deltaTSeconds is continuous at every node", () => {
    for (const n of NODES) {
        const ms = msOf(n.date);
        const jump = Math.abs(deltaTSeconds(ms - 1) - deltaTSeconds(ms + 1));
        assert.ok(jump < 1e-6, `${n.date}: ${jump} s`);
    }
});

test("the module and the fixture agree on the last node and the rate", () => {
    // Over the day after the last node the module's slope is the fixture's rate.
    const ms = msOf(FINAL.date);
    const after = (deltaTSeconds(ms + DAY_MS) - deltaTSeconds(ms)) / (DAY_MS / JULIAN_YEAR_MS);
    assert.ok(Math.abs(after - FIXTURE.rate_s_per_year) <= 1e-9, `rate ${after} s per year, fixture ${FIXTURE.rate_s_per_year}`);
    assert.ok(Math.abs(deltaTSeconds(ms) - FINAL.deltaT_s) <= 1e-9, `last node ${FINAL.date}: ${deltaTSeconds(ms)} s`);
});
