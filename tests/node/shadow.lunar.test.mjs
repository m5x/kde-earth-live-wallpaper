// SPDX-License-Identifier: MIT
// Checks of the lunar-eclipse section of package/contents/ui/shadow.mjs: the contact times of the
// total lunar eclipses of 2025-03-14 and 2025-09-07 against NASA's figures
// (tests/node/fixtures/lunar-eclipses.json, F. Espenak, NASA's GSFC, Danjon's shadow rule), the
// info line's notice on the minute ticks, nothing outside an eclipse, a penumbral-only eclipse, the
// shader's flag against the shading formula of shaders/body.frag (written here in double
// precision), the shading against the notice, frame consistency, invalid times and no clock read.
//
// NASA computed the contacts with the ΔT it predicted (greatestTD − greatestUT, else deltaT_s); the
// eclipses happened at the ΔT the IERS observed (tests/node/fixtures/delta-t.json,
// eclipses[date].deltaT_s). Each contact is compared at the observed ΔT: an event at a fixed TT
// occurs at UT + (ΔT_NASA − ΔT_obs).
//
// Bounds: each is the measured worst case of this file's report lines rounded up (contacts to
// 0.1 min, times to whole seconds). The module and the fixture are deterministic, so a bound fails
// only when one of them changes.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

import * as shadow from "../../package/contents/ui/shadow.mjs";
import * as astronomy from "../../package/contents/ui/astronomy.mjs";
import { MOON_K } from "../../package/contents/ui/skybodies.mjs";
import { MINUTE_MS, minuteFloor } from "../../package/contents/ui/pacing.mjs";

const FIXTURE = JSON.parse(readFileSync(new URL("fixtures/lunar-eclipses.json", import.meta.url), "utf8"));
const ECLIPSES = FIXTURE.eclipses;
const OBSERVED = JSON.parse(readFileSync(new URL("fixtures/delta-t.json", import.meta.url), "utf8")).eclipses;
const TOTAL = ["2025-03-14", "2025-09-07"];
const CONTACTS = ["P1", "U1", "U2", "U3", "U4", "P4"];
const DEG = Math.PI / 180;

// --- Bounds (measured, rounded up) ------------------------------------------------------------

/** Largest |module − NASA| of the six contacts at the observed ΔT, minutes, per eclipse. */
const CONTACT_BOUND_MIN = { "2025-03-14": 0.5, "2025-09-07": 0.5 };
/** Largest time between the module's U1/U4 and the shading formula's umbra edge at the point nearest the axis, seconds. */
const SHADING_EDGE_BOUND_S = 5;
/** The shadow Moon against astronomy.mjs moonPositionEarthFixed, Earth radii (as tests/node/shadow.test.mjs). */
const MOON_FRAME_BOUND = 0.0224;

// --- Vectors -----------------------------------------------------------------------------------

const sub = (a, b) => ({ x: a.x - b.x, y: a.y - b.y, z: a.z - b.z });
const add = (a, b) => ({ x: a.x + b.x, y: a.y + b.y, z: a.z + b.z });
const scale = (a, s) => ({ x: a.x * s, y: a.y * s, z: a.z * s });
const dot = (a, b) => a.x * b.x + a.y * b.y + a.z * b.z;
const len = (a) => Math.hypot(a.x, a.y, a.z);
const unit = (a) => scale(a, 1 / len(a));
const cross = (a, b) => ({ x: a.y * b.z - a.z * b.y, y: a.z * b.x - a.x * b.z, z: a.x * b.y - a.y * b.x });

// --- Contacts ----------------------------------------------------------------------------------

/** NASA's contact (an ISO UT string) of the eclipse on date at the observed ΔT, ms. */
function observedContact(date, iso) {
    const e = ECLIPSES[date];
    const nasa = e.greatestTD && e.greatestUT ? (Date.parse(e.greatestTD) - Date.parse(e.greatestUT)) / 1000 : e.deltaT_s;
    return Date.parse(iso) + (nasa - OBSERVED[date].deltaT_s) * 1000;
}

/** The six contact conditions: negative inside. */
const CONDITIONS = {
    P: (g) => g.offAxis - (g.penumbraRadius + g.moonRadius),
    U: (g) => g.offAxis - (g.umbraRadius + g.moonRadius),
    T: (g) => g.offAxis - (g.umbraRadius - g.moonRadius),
};
const NAMES = { P: ["P1", "P4"], U: ["U1", "U4"], T: ["U2", "U3"] };

/** The contacts between start and stop: 5 s steps and bisection to 1 ms. */
function contacts(start, stop) {
    const out = {};
    for (const key of Object.keys(CONDITIONS)) {
        const f = (ms) => CONDITIONS[key](shadow.lunarShadowGeometry(ms));
        let prev = f(start);
        for (let ms = start + 5000; ms <= stop; ms += 5000) {
            const value = f(ms);
            if (Math.sign(value) !== Math.sign(prev)) {
                let a = ms - 5000, b = ms;
                while (b - a > 1) {
                    const m = (a + b) / 2;
                    if (Math.sign(f(m)) === Math.sign(f(a)))
                        a = m;
                    else
                        b = m;
                }
                out[value < 0 ? NAMES[key][0] : NAMES[key][1]] = (a + b) / 2;
            }
            prev = value;
        }
    }
    return out;
}

const contactsOf = {};
function eclipseContacts(date) {
    if (!contactsOf[date]) {
        const c = ECLIPSES[date].contacts;
        contactsOf[date] = contacts(Date.parse(c.P1) - 1800000, Date.parse(c.P4) + 1800000);
    }
    return contactsOf[date];
}

test("the contacts of both total lunar eclipses match NASA's figures", () => {
    for (const date of TOTAL) {
        const e = ECLIPSES[date], c = eclipseContacts(date);
        const deltas = [];
        let worst = 0;
        for (const name of CONTACTS) {
            assert.ok(c[name] !== undefined, `${date}: no ${name}`);
            const d = (c[name] - observedContact(date, e.contacts[name])) / 60000;
            worst = Math.max(worst, Math.abs(d));
            deltas.push(`${name} ${d >= 0 ? "+" : ""}${d.toFixed(2)}`);
        }
        const g = shadow.lunarShadowGeometry(Date.parse(e.greatestUT));
        const dist = len(g.moon);
        const umbraDeg = Math.atan(g.umbraRadius / dist) / DEG, penumbraDeg = Math.atan(g.penumbraRadius / dist) / DEG;
        console.log(`# ${date} module − NASA at the observed ΔT (min): ${deltas.join(", ")}; worst ${worst.toFixed(2)} min; radii at greatest umbra `
            + `${umbraDeg.toFixed(4)}° (NASA ${e.umbralRadiusDeg}°), penumbra ${penumbraDeg.toFixed(4)}° (NASA ${e.penumbralRadiusDeg}°)`);
        assert.ok(worst <= CONTACT_BOUND_MIN[date], `${date}: worst contact ${worst} min`);
    }
});

test("the notice turns on within a minute of U1 and off within a minute of U4 on the minute ticks", () => {
    for (const date of TOTAL) {
        const e = ECLIPSES[date];
        const u1 = observedContact(date, e.contacts.U1), u4 = observedContact(date, e.contacts.U4);
        let first = null, last = null;
        for (let minute = minuteFloor(u1 - 3600000); minute <= u4 + 3600000; minute += MINUTE_MS) {
            if (shadow.lunarEclipseInProgress(minute)) {
                if (first === null)
                    first = minute;
                last = minute;
            }
        }
        assert.ok(first !== null, date);
        assert.ok(Math.abs(first - u1) <= MINUTE_MS, `${date}: first ${new Date(first).toISOString()}`);
        assert.ok(Math.abs(last - u4) <= MINUTE_MS, `${date}: last ${new Date(last).toISOString()}`);
        console.log(`# ${date} notice from ${new Date(first).toISOString().slice(11, 16)} to ${new Date(last).toISOString().slice(11, 16)} UT `
            + `(NASA U1 ${e.contacts.U1.slice(11, 19)}, U4 ${e.contacts.U4.slice(11, 19)}; at the observed ΔT `
            + `${new Date(u1).toISOString().slice(11, 21)}, ${new Date(u4).toISOString().slice(11, 21)})`);
    }
});

// --- Nothing outside an eclipse -----------------------------------------------------------------

// Every instant pinned by the render, pacing, README, live-cloud, settings and QML tests
// (Date.UTC months are 0-based there), and the full Moons of 2025-04-13 00:22 and 2025-10-07 03:48
// UT (NASA, "Phases of the Moon: 2001 to 2100"), next to which NASA lists no lunar eclipse.
const PINNED = [
    "2024-01-01T12:00:00Z", "2024-01-01T23:30:00Z", "2024-02-08T19:25:00Z", "2024-03-03T18:20:00Z",
    "2024-03-20T00:00:00Z", "2024-03-20T10:00:00Z", "2024-03-20T11:00:00Z", "2024-03-20T12:00:00Z",
    "2024-03-20T13:00:00Z", "2024-03-20T17:30:00Z", "2024-03-20T22:00:00Z", "2024-03-21T00:00:00Z",
    "2024-03-21T01:00:00Z", "2024-04-08T14:30:00Z", "2024-04-08T14:42:00Z", "2024-04-08T18:17:18.3Z",
    "2024-06-20T00:00:00Z", "2024-06-20T10:00:00Z", "2024-06-20T11:00:00Z", "2024-06-20T12:00:00Z",
    "2024-06-20T18:00:00Z", "2024-06-20T19:00:00Z", "2024-06-20T20:51:00Z", "2024-12-21T00:00:00Z",
    "2024-12-21T00:20:00Z", "2024-12-21T09:21:00Z", "2024-12-21T23:00:00Z", "2026-01-01T00:00:00Z",
    "2026-01-06T12:00:00Z", "2026-01-06T15:00:00Z", "2026-01-22T12:00:00Z", "2026-01-23T02:45:00Z",
    "2026-01-29T12:00:00Z", "2026-03-20T00:00:00Z", "2026-03-20T12:00:00Z", "2026-03-20T14:05:00Z",
    "2026-03-20T14:06:00Z", "2026-03-20T23:59:59Z", "2026-03-21T12:00:00Z", "2026-05-19T17:00:00Z",
    "2026-07-01T12:00:00Z", "2026-09-06T20:30:00Z", "2026-12-21T18:30:00Z", "2031-03-04T05:06:07Z",
    "2031-05-17T08:09:10Z", "2049-07-01T03:33:00Z", "2050-11-03T18:15:00Z", "2000-01-01T12:00:00Z",
    "2000-06-01T06:30:00Z",
];
const FULL_MOONS = ["2025-04-13T00:22:00Z", "2025-10-07T03:48:00Z"];

test("no lunar eclipse at the pinned test instants nor at full Moons without one", () => {
    for (const iso of PINNED.concat(FULL_MOONS)) {
        const g = shadow.lunarShadowGeometry(Date.parse(iso));
        assert.equal(g.inProgress, false, iso);
        assert.equal(g.penumbral, false, iso);
        assert.equal(shadow.lunarEclipseInProgress(Date.parse(iso)), false, iso);
    }
    for (const iso of FULL_MOONS) {
        const t0 = Date.parse(iso);
        for (let ms = t0 - 86400000; ms <= t0 + 86400000; ms += 600000)
            assert.equal(shadow.lunarShadowGeometry(ms).penumbral, false, new Date(ms).toISOString());
    }
});

test("a penumbral-only eclipse turns the shading flag on but not the notice", () => {
    const e = ECLIPSES["2024-03-25"];
    const g = shadow.lunarShadowGeometry(Date.parse(e.greatestUT));
    assert.equal(g.penumbral, true);
    assert.equal(g.inProgress, false);
    const p1 = Date.parse(e.contacts.P1), p4 = Date.parse(e.contacts.P4);
    for (let ms = p1 - 3600000; ms <= p4 + 3600000; ms += 60000)
        assert.equal(shadow.lunarEclipseInProgress(ms), false, new Date(ms).toISOString());
});

// --- The shader's formula ---------------------------------------------------------------------

/** shaders/body.frag's occult(ab, as, sep): the hidden fraction of the Sun's disc. */
function occult(ab, as, sep) {
    if (sep >= ab + as)
        return 0;
    const total = Math.min(1, (ab * ab) / (as * as));
    const t = Math.min(1, Math.max(0, (ab + as - sep) / Math.max(ab + as - Math.abs(ab - as), 1e-6)));
    return total * t * t * (3 - 2 * t);
}

/**
 * The shading term of shaders/body.frag at the Moon point N (unit vector from the Moon's centre,
 * any frame): the Earth's radius times DANJON_ENLARGEMENT seen from the point, the Sun's angular
 * radius seen from the Moon's centre, their separation along the Sun's direction from the Moon's
 * centre. Earth radii; the point is MOON_K from the shadow Moon's centre (the disc's radius).
 */
function shading(N, g) {
    const P = add(g.moon, scale(N, MOON_K));
    const toE = scale(P, -1), de = len(toE), u = scale(toE, 1 / de);
    const s = unit(sub(g.sun, g.moon));
    const sep = Math.atan2(len(cross(u, s)), dot(u, s));
    const ab = Math.asin(Math.min(1, shadow.DANJON_ENLARGEMENT / de)), as = g.sunRadiusAtMoon;
    return { hidden: occult(ab, as, sep), umbraEdge: sep - (ab - as) };
}

/** The Moon's point nearest the anti-solar axis through the Earth's centre (unit, from the Moon's centre). */
function nearestPoint(g) {
    const axis = unit(scale(g.sun, -1));
    const foot = sub(g.moon, scale(axis, dot(g.moon, axis)));
    return len(foot) > 1e-12 ? unit(scale(foot, -1)) : scale(axis, -1);
}

/** Points over the Moon: a Fibonacci lattice of 4000 points and a fine patch around the nearest point. */
function moonGrid(g) {
    const points = [];
    const golden = Math.PI * (3 - Math.sqrt(5));
    for (let i = 0; i < 4000; i++) {
        const y = 1 - 2 * (i + 0.5) / 4000, r = Math.sqrt(1 - y * y);
        points.push({ x: Math.cos(golden * i) * r, y: y, z: Math.sin(golden * i) * r });
    }
    const n = nearestPoint(g);
    const e1 = unit(cross(n, Math.abs(n.y) < 0.9 ? { x: 0, y: 1, z: 0 } : { x: 1, y: 0, z: 0 })), e2 = cross(n, e1);
    for (let a = -10; a <= 10; a += 1)
        for (let b = -10; b <= 10; b += 1)
            points.push(unit(add(n, add(scale(e1, Math.tan(a * DEG)), scale(e2, Math.tan(b * DEG))))));
    return points;
}

test("wherever the shading formula darkens the Moon, the shader's flag is on", () => {
    let hiddenPoints = 0, worstExcess = -Infinity;
    for (const date of TOTAL.concat(["2024-03-25"])) {
        const c = ECLIPSES[date].contacts;
        for (const contact of [Date.parse(c.P1), Date.parse(c.P4)]) {
            for (let ms = contact - 600000; ms <= contact + 600000; ms += 10000) {
                const g = shadow.lunarShadowGeometry(ms);
                for (const N of moonGrid(g)) {
                    if (shading(N, g).hidden > 0) {
                        hiddenPoints++;
                        worstExcess = Math.max(worstExcess, g.offAxis - (g.penumbraRadius + g.moonRadius));
                        assert.equal(g.penumbral, true, `${new Date(ms).toISOString()}: shaded with the flag off`);
                    }
                }
            }
        }
    }
    assert.ok(hiddenPoints > 0);
    console.log(`# flag: shaded points at most ${worstExcess.toFixed(4)} Earth radii beyond penumbra + Moon radius `
        + `(flag margin ${shadow.LUNAR_FLAG_MARGIN})`);
});

test("the shading's umbra edge and the notice agree at U1 and U4", () => {
    let worst = 0;
    for (const date of TOTAL) {
        const c = eclipseContacts(date);
        for (const name of ["U1", "U4"]) {
            const f = (ms) => {
                const g = shadow.lunarShadowGeometry(ms);
                return shading(nearestPoint(g), g).umbraEdge;
            };
            let a = c[name] - 300000, b = c[name] + 300000;
            assert.ok(Math.sign(f(a)) !== Math.sign(f(b)), `${date} ${name}: no edge crossing`);
            while (b - a > 100) {
                const m = (a + b) / 2;
                if (Math.sign(f(m)) === Math.sign(f(a)))
                    a = m;
                else
                    b = m;
            }
            const d = ((a + b) / 2 - c[name]) / 1000;
            worst = Math.max(worst, Math.abs(d));
            console.log(`# ${date} ${name}: the shading's umbra edge reaches the Moon ${d.toFixed(1)} s from the module's contact`);
        }
    }
    assert.ok(worst <= SHADING_EDGE_BOUND_S, `${worst} s`);
});

// --- Frame, inputs, clock ----------------------------------------------------------------------

test("the lunar section's Moon agrees with astronomy.mjs in frame and units", () => {
    let worst = 0;
    for (let ms = Date.UTC(2000, 0, 1); ms <= Date.UTC(2050, 0, 1); ms += 86400000 * 36.53 + 3600000 * 5.3)
        worst = Math.max(worst, len(sub(shadow.lunarShadowGeometry(ms).moon, astronomy.moonPositionEarthFixed(ms))));
    assert.ok(worst <= MOON_FRAME_BOUND, `${worst}`);
    const t = Date.parse(ECLIPSES["2025-03-14"].greatestUT);
    const g = shadow.lunarShadowGeometry(t);
    assert.deepEqual(g.moon, shadow.shadowMoonCentre(t));
    assert.deepEqual(g.sun, shadow.shadowSunCentre(t));
    assert.equal(g.moonRadius, shadow.MOON_RADIUS);
    assert.deepEqual(shadow.lunarShadowGeometry(new Date(t)), g);
});

test("invalid times throw TypeError; no function reads the clock", () => {
    for (const bad of [NaN, Infinity, "2025-03-14", null, undefined, new Date(NaN), {}]) {
        assert.throws(() => shadow.lunarShadowGeometry(bad), TypeError);
        assert.throws(() => shadow.lunarEclipseInProgress(bad), TypeError);
    }
    const t = Date.parse(ECLIPSES["2025-09-07"].greatestUT);
    const expected = [shadow.lunarShadowGeometry(t), shadow.lunarEclipseInProgress(t)];
    const RealDate = globalThis.Date;
    const realNow = RealDate.now;
    class ClocklessDate extends RealDate {
        constructor(...args) {
            if (args.length === 0)
                throw new Error("the clock was read (new Date())");
            super(...args);
        }
        static now() {
            throw new Error("the clock was read (Date.now())");
        }
    }
    try {
        globalThis.Date = ClocklessDate;
        RealDate.now = ClocklessDate.now;
        assert.deepEqual([shadow.lunarShadowGeometry(t), shadow.lunarEclipseInProgress(t)], expected);
    } finally {
        globalThis.Date = RealDate;
        RealDate.now = realNow;
    }
});
