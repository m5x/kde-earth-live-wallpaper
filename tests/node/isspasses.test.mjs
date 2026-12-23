// SPDX-License-Identifier: MIT
// Checks of package/contents/ui/isspasses.mjs, the search for the next visible pass of the station:
// - the passes over four places in three days against an independent prediction (JPL Horizons and
//   NASA's trajectory, tests/node/fixtures/iss-reference.mjs from tools/iss-reference.mjs);
// - the first pass is the one a plain scan of every 5 s finds, all over the Earth, at the solstices
//   and an equinox, for today's orbit and for orbits at the limits of what parseCsv accepts;
// - a pass in progress, the end of the 3 days, places without night, the poles, a decayed orbit;
// - passWatch searches once for each reason to search, and not otherwise.
import { test } from "node:test";
import assert from "node:assert/strict";

import { latLonToVec } from "../../package/contents/ui/astronomy.mjs";
import { stationAt, sunDirection, sunlit } from "../../package/contents/ui/iss.mjs";
import { DARK_ALTITUDE, MIN_ELEVATION, RETRY_MS, SEARCH_MS, nextPass, passWatch } from "../../package/contents/ui/isspasses.mjs";
import { initOrbit } from "../../package/contents/ui/sgp4.mjs";
import { ELEMENT_SETS, PASSES } from "./fixtures/iss-reference.mjs";

const DEG = Math.PI / 180, MINUTE = 60000, DAY = 86400000;
/** Largest differences from the independent prediction: the ends, seconds, and the highest elevation, degrees. */
const MAX_END_S = 10, MAX_ELEVATION_DEG = 1;

const LIVE = ELEMENT_SETS[PASSES.set].elements, ORBIT = initOrbit(LIVE);

/** Every pass that starts from from to before to; the search goes on 20 minutes after a pass's end. */
function passesBetween(orbit, lat, lon, from, to) {
    const passes = [];
    for (let p = nextPass(orbit, lat, lon, from); p !== null && p.start < to; p = nextPass(orbit, lat, lon, p.end + 20 * MINUTE))
        passes.push(p);
    return passes;
}

for (const place of PASSES.places) {
    test(`${place.name}: ${place.passes.length} visible passes in three days, as the independent prediction has them`, (t) => {
        const found = passesBetween(ORBIT, place.lat, place.lon, PASSES.from, PASSES.to);
        assert.equal(found.length, place.passes.length);
        const worst = { start: 0, end: 0, elevation: 0 };
        found.forEach((p, i) => {
            const expected = place.passes[i];
            worst.start = Math.max(worst.start, Math.abs(p.start - expected.start) / 1000);
            worst.end = Math.max(worst.end, Math.abs(p.end - expected.end) / 1000);
            worst.elevation = Math.max(worst.elevation, Math.abs(p.maxElevation - expected.maxElevation));
        });
        t.diagnostic(`start within ${worst.start.toFixed(1)} s, end within ${worst.end.toFixed(1)} s, highest elevation within ${worst.elevation.toFixed(2)}°`);
        assert.ok(worst.start <= MAX_END_S && worst.end <= MAX_END_S && worst.elevation <= MAX_ELEVATION_DEG, JSON.stringify(worst));
    });
}

// --- Against a scan of every instant ----------------------------------------------------------

const STEP = 5000;

/** Station, its light and the Sun at every step of the search from the instant from. */
function skyFrom(orbit, from) {
    const sky = [];
    for (let t = from; t < from + SEARCH_MS; t += STEP) {
        const station = stationAt(orbit, t), sun = sunDirection(t);
        assert.notEqual(station, null, "the orbit ends at " + new Date(t).toISOString());
        sky.push({ t: t, p: station.pos, sun: sun, lit: sunlit(station.pos, sun) >= 0.5 });
    }
    return sky;
}

/** The first instant of the sky at which the station is visible from the place, or null. */
function firstVisible(sky, lat, lon) {
    const up = latLonToVec(lat, lon), e2 = 1 - (6356.752314245 / 6378.137) ** 2, N = 1 / Math.sqrt(1 - e2 * Math.sin(lat * DEG) ** 2);
    const x = up.x * N, y = up.y * N * (1 - e2), z = up.z * N;
    const sinLowest = Math.sin(MIN_ELEVATION * DEG), sinDark = Math.sin(DARK_ALTITUDE * DEG);
    for (const { t, p, sun, lit } of sky) {
        const dx = p.x - x, dy = p.y - y, dz = p.z - z;
        if (lit && dx * up.x + dy * up.y + dz * up.z >= sinLowest * Math.hypot(dx, dy, dz) && up.x * sun.x + up.y * sun.y + up.z * sun.z < sinDark)
            return t;
    }
    return null;
}

/** Orbits by name: elements with their epoch at the search's start. */
const ORBITS = {
    "today's orbit": {},
    "the highest and most eccentric orbit": { n: 15.0001, ecc: 0.0199 },
    "the fastest and most eccentric orbit, down to 10 km": { n: 16.4999, ecc: 0.0199, bstar: 0 },
    "a fast orbit three days before its decay": { n: 16.45 },
};
for (const [name, changes] of Object.entries(ORBITS)) {
    test(`${name}: the search finds the first pass a scan of every 5 s finds`, (t) => {
        let found = 0, none = 0;
        for (const from of [Date.UTC(2026, 11, 22, 14), Date.UTC(2027, 2, 20, 3, 17), Date.UTC(2027, 5, 21, 20, 41)]) {
            const orbit = initOrbit(Object.assign({}, LIVE, changes, { epochMs: from })), sky = skyFrom(orbit, from);
            for (let lat = -90; lat <= 90; lat += 15) {
                for (let lon = -180 + (lat + 90) / 15; lon < 180; lon += 36) {
                    const pass = nextPass(orbit, lat, lon, from), first = firstVisible(sky, lat, lon);
                    const what = `${lat}°, ${lon}° from ${new Date(from).toISOString()}: ${JSON.stringify(pass)}, scan ${first}`;
                    if (first === null) {
                        ++none;
                        assert.ok(pass === null || pass.start > from + SEARCH_MS - STEP, what);
                        continue;
                    }
                    ++found;
                    assert.ok(pass !== null && pass.start <= first && pass.start > first - STEP, what);
                    assert.ok(first > from || pass.start === from, what);
                    assert.ok(pass.end >= first && pass.maxElevation >= MIN_ELEVATION - 1e-9 && pass.maxElevation <= 90, what);
                }
            }
        }
        t.diagnostic(`${found} searches with a pass, ${none} without`);
        assert.ok(found > 0 && none > 0);
    });
}

// --- The start and the end of the search ---------------------------------------------------------

test("a pass in progress starts at the search's start and keeps its end and highest point", () => {
    // Oslo's second pass rises for about two minutes from 10° on.
    const { lat, lon, passes } = PASSES.places.find((p) => p.name === "Oslo");
    const whole = nextPass(ORBIT, lat, lon, passes[1].start - 20 * MINUTE);
    assert.ok(Math.abs(whole.start - passes[1].start) < 10000);
    const from = whole.start + MINUTE, rest = nextPass(ORBIT, lat, lon, from);
    assert.equal(rest.start, from);
    assert.ok(Math.abs(rest.end - whole.end) <= 200);
    assert.ok(Math.abs(rest.maxElevation - whole.maxElevation) <= 0.001);
    assert.deepEqual(nextPass(ORBIT, lat, lon, new Date(from)), rest);

    const next = nextPass(ORBIT, lat, lon, whole.end + 1000);
    assert.ok(Math.abs(next.start - passes[2].start) < 10000);
});

test("a pass is returned when it starts within the 3 days, not after them", () => {
    // 30° N 120° W has no visible pass in the four days before this one.
    const pass = nextPass(ORBIT, 30, -120, Date.UTC(2026, 11, 28));
    assert.ok(pass.end - pass.start > 5 * MINUTE);
    for (const [margin, expected] of [[60000, true], [4000, true], [1000, true], [-1000, false], [-4000, false], [-60000, false]]) {
        const p = nextPass(ORBIT, 30, -120, pass.start - SEARCH_MS + margin);
        assert.equal(p !== null, expected, margin / 1000 + " s before the end of the search");
        if (expected) {
            assert.ok(Math.abs(p.start - pass.start) <= 200);
            assert.ok(Math.abs(p.end - pass.end) <= 200);
        }
    }
});

test("no pass where it does not get dark", () => {
    const june = Date.UTC(2027, 5, 20), orbit = initOrbit(Object.assign({}, LIVE, { epochMs: june }));
    for (const lat of [62, 70, 90])
        assert.equal(nextPass(orbit, lat, 25, june), null);
});

test("a decayed orbit gives no pass", () => {
    const orbit = initOrbit(Object.assign({}, LIVE, { bstar: LIVE.bstar * 100 }));
    assert.equal(nextPass(orbit, 50.09, 14.4, LIVE.epochMs + 300 * DAY), null);
});

test("a place or an instant that is not finite throws", () => {
    for (const [lat, lon] of [[NaN, 14.4], [50.09, NaN], [Infinity, 0], [undefined, undefined], ["50.09", "14.4"], [null, 0]])
        assert.throws(() => nextPass(ORBIT, lat, lon, PASSES.from), TypeError);
    for (const from of [NaN, Infinity, new Date(NaN), undefined, "2026-12-22"])
        assert.throws(() => nextPass(ORBIT, 50.09, 14.4, from), TypeError);
});

// --- When to search ------------------------------------------------------------------------------

const HOUR = 60 * MINUTE;
const PRAGUE = { orbit: ORBIT, lat: 50.09, lon: 14.42, timeMs: Date.UTC(2026, 11, 23, 4) };
const SINGAPORE = { orbit: ORBIT, lat: 1.29, lon: 103.85, timeMs: Date.UTC(2026, 11, 22, 14) };
const day = (ms) => new Date(ms).toISOString().slice(5, 16);

/** passWatch(state, …) with the changes to inputs; checks that a new state is that of one search at its instant. */
function watch(state, inputs, changes) {
    const now = Object.assign({}, inputs, changes), next = passWatch(state, now);
    if (next !== null && next !== state) {
        const p = nextPass(now.orbit, now.lat, now.lon, now.timeMs);
        assert.deepEqual(next, { orbit: now.orbit, lat: now.lat, lon: now.lon, searchedMs: now.timeMs,
            pass: p === null ? null : { startMs: p.start, endMs: p.end, maxElevation: p.maxElevation } });
    }
    return next;
}

test("a search is made at first, for new elements, another place, an ended pass and a clock before the last search", () => {
    const first = watch(null, PRAGUE);
    assert.equal(day(first.pass.startMs), "12-23T04:54");
    const cases = {
        "new elements": { orbit: initOrbit(LIVE) },
        "the latitude in another 0.01° step": { lat: 50.096 },
        "the longitude in another 0.01° step": { lon: 14.414 },
        "a second after the pass": { timeMs: first.pass.endMs + 1000 },
        "a clock before the last search": { timeMs: PRAGUE.timeMs - 1 },
    };
    for (const [name, changes] of Object.entries(cases)) {
        const second = watch(first, PRAGUE, changes);
        assert.notEqual(second, first, name);
        assert.equal(watch(second, PRAGUE, changes), second, name + ": once");
    }
});

test("no search for a place moved within 0.01°, until a second after the pass, or for a clock moved back to after the search", () => {
    const first = watch(null, PRAGUE);
    for (const changes of [{}, { lat: 50.0949, lon: 14.4151 }, { lat: 50.0851 }, { orbit: ORBIT }])
        assert.equal(watch(first, PRAGUE, changes), first, JSON.stringify(Object.keys(changes)));
    const { startMs, endMs } = first.pass;
    for (const timeMs of [startMs - 1, startMs, endMs, endMs + 1, endMs + 999, startMs - 5 * MINUTE, PRAGUE.timeMs + 1, PRAGUE.timeMs])
        assert.equal(watch(first, PRAGUE, { timeMs: timeMs }), first, new Date(timeMs).toISOString());
});

test("without a pass in three days the search is repeated after 6 hours", () => {
    const first = watch(null, SINGAPORE);
    assert.equal(first.pass, null);
    assert.equal(watch(first, SINGAPORE, { timeMs: SINGAPORE.timeMs + 6 * HOUR - 1 }), first);
    const second = watch(first, SINGAPORE, { timeMs: SINGAPORE.timeMs + 6 * HOUR });
    assert.notEqual(second, first);
    assert.equal(RETRY_MS, 6 * HOUR);
});

test("updates every 33 ms across the end of a pass search once and find the next day's pass", () => {
    const first = watch(null, PRAGUE), end = first.pass.endMs;
    let state = first, searches = 0;
    for (let t = end - 2000; t <= end + 5000; t += 33) {
        const next = watch(state, PRAGUE, { timeMs: t });
        searches += next !== state ? 1 : 0;
        state = next;
    }
    assert.equal(searches, 1);
    assert.equal(day(state.pass.startMs), "12-24T04:08");
});

test("a search during a pass gives the pass from that instant to the same end", () => {
    const whole = watch(null, PRAGUE).pass, during = whole.startMs + MINUTE, rest = watch(null, PRAGUE, { timeMs: during }).pass;
    assert.equal(rest.startMs, during);
    assert.ok(Math.abs(rest.endMs - whole.endMs) <= 200);
});

test("no orbit, place or instant gives nothing; one search follows when the orbit is back", () => {
    const first = watch(null, PRAGUE);
    for (const changes of [{ orbit: null }, { orbit: undefined }, { lat: NaN }, { lon: Infinity }, { lat: undefined }, { timeMs: NaN }]) {
        assert.equal(passWatch(first, Object.assign({}, PRAGUE, changes)), null);
        assert.equal(passWatch(null, Object.assign({}, PRAGUE, changes)), null);
    }
    const back = watch(passWatch(first, Object.assign({}, PRAGUE, { orbit: null })), PRAGUE);
    assert.notEqual(back, null);
    assert.equal(watch(back, PRAGUE), back);
});

test("three days with an evaluation a minute: a search at first, for each new element set and each pass ended", (t) => {
    const from = Date.UTC(2026, 11, 22, 14);
    let state = null, orbit = ORBIT, searches = 0, changes = 0, ended = 0;
    for (let at = from; at < from + 3 * DAY; at += MINUTE) {
        if (at > from && (at - from) % (12 * HOUR) === 0) {
            orbit = initOrbit(LIVE);
            ++changes;
        } else if (state !== null && state.pass !== null && at >= state.pass.endMs + 1000) {
            ++ended;
        }
        const next = passWatch(state, { orbit: orbit, lat: PRAGUE.lat, lon: PRAGUE.lon, timeMs: at });
        searches += next !== state ? 1 : 0;
        state = next;
    }
    t.diagnostic(`Prague: ${searches} searches in 3 days, ${(searches / 3).toFixed(1)} a day (${changes} new element sets, ${ended} passes ended)`);
    assert.equal(changes, 5);
    assert.ok(ended >= 3);
    assert.equal(searches, 1 + changes + ended);
});
