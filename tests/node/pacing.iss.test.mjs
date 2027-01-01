// SPDX-License-Identifier: MIT
//
// The ISS marker's term of the redraw interval (package/contents/ui/pacing.mjs, the ISS section):
// - its image speed against the difference of two places projected here with the camera's own basis,
//   for a camera that stands still, orbits and follows the Sun;
// - the interval: 4 logical pixels of motion, the time scale, the clamps, a frozen clock, a marker that
//   does not move;
// - the search while the marker is hidden: the first eighth of the base interval at which it is shown,
//   in the clock's direction, and no propagation where nothing can be gained;
// - the rule stepped through passes: how far the marker moves between two redraws and how late it
//   appears;
// - the redraws of a day for the views on both screens: the report lines "iss day ..." are the table of
//   docs/pacing.md "The ISS marker's term";
// - input checks and no clock read.
// - with the info line's minute tick: the updates of a day in Whole Earth in a minute of the clock and in any 60 s, the
//   report lines "iss info line ..."; the intervals and the updates of five minutes as a lock screen on real hardware
//   logged them.
// The ISS views' term (the section of the ISS views):
// - the ground's speed against points projected here with the camera's own basis, and against a grid of
//   41 × 41 points;
// - a day of both views on three screens: the report lines "iss view ..." are the table of
//   docs/pacing.md "The ISS views"; the stars are slower than the ground at every instant, and the speed
//   hardly changes until it is evaluated again;
// - the updates a minute that a steady view can make with a timer of whole milliseconds, the report lines
//   "iss steady ...", and the new poses of the station's model in a minute, the report lines "iss poses ...";
// - the interval: one device pixel, the time scale, the clamps, a frozen clock, an orbit that ends;
// - input checks and no clock read.
//
// The orbit is a real element set (tests/node/fixtures/iss-reference.mjs). Bounds of the day are the
// report's figures rounded up at the printed precision.
import { test } from "node:test";
import assert from "node:assert/strict";

import * as pacing from "../../package/contents/ui/pacing.mjs";
import * as Iss from "../../package/contents/ui/iss.mjs";
import * as SkyBodies from "../../package/contents/ui/skybodies.mjs";
import { ISS_VIEW_IDS, VIEWS, cameraBasis, frameGeometry, paramsFromBasis } from "../../package/contents/ui/camera.mjs";
import { earthMoonParams } from "../../package/contents/ui/earthmoon.mjs";
import { exposureAt } from "../../package/contents/ui/sky.mjs";
import { subsolarOfDate } from "../../package/contents/ui/astronomy.mjs";
import { initOrbit } from "../../package/contents/ui/sgp4.mjs";
import { ELEMENT_SETS } from "./fixtures/iss-reference.mjs";

const SET = ELEMENT_SETS.find((set) => set.source === "celestrak-1.raw").elements, ORBIT = initOrbit(SET);
const PLACE = { lat: 50.09, lon: 14.4 }, DAY = 86400000, MAX_FPS = 30, MAX_INTERVAL_MS = 60000, SPEED = 0.4;
const DAY_START = Date.UTC(2026, 11, 22, 12);
const LANDSCAPE = ["landscape", 3840, 2160], PORTRAIT = ["portrait", 2160, 3840];
const RULE = pacing.ISS_PACING;

/** The camera of a view over the place as a function of the instant, as the scheduler has it. */
function cameraOf(view, motion, w, h) {
    if (view === "earthMoon")
        return (t) => earthMoonParams(t, w, h);
    return (t) => Object.assign({}, VIEWS[view], {
        lat: PLACE.lat,
        lon: pacing.cameraLonAt({
            motion: motion, placeLon: PLACE.lon, timeMs: t, orbitOriginMs: DAY_START, orbitBaseLon: PLACE.lon, speed: SPEED,
            subsolarLon: subsolarOfDate(t).lon, sunOffset: pacing.DEFAULT_SUN_OFFSET, subEarthLon: 0,
        }),
    });
}

/** The interval of every other term, as RedrawScheduler.qml has it without an eclipse: { ms, dark }. */
function baseOf(view, motion, t, w, h, cameraAt) {
    const camera = cameraAt(t), limits = { pixelWidth: w, pixelHeight: h, maxFps: MAX_FPS, maxIntervalMs: MAX_INTERVAL_MS };
    const dark = exposureAt(camera.lat, camera.lon, t).dark, sky = pacing.skyEntersPacing(dark);
    if (view === "earthMoon") {
        return { dark: sky, ms: pacing.earthMoonIntervalMs(Object.assign({
            timeMs: t, camera: camera, cameraLater: cameraAt(t + pacing.EARTH_MOON_PACING.stepMs), skyTerm: sky,
        }, limits)) };
    }
    const moon = sky ? null : SkyBodies.moonImageSpeed({
        camera: camera, cameraLater: cameraAt(t + pacing.MOON_PACING.stepMs), timeMs: t, stepMs: pacing.MOON_PACING.stepMs, pixelWidth: w, pixelHeight: h,
    });
    return { dark: sky, ms: pacing.redrawIntervalWithSkyMs(Object.assign({
        motion: motion, speed: SPEED, camera: camera, dark: dark, timeMs: t,
        moon: moon === null ? null : { nightSky: true, inFrame: moon.inFrame, visible: moon.visible, pxPerSec: moon.pxPerSec },
    }, limits)) };
}

const args = (cameraAt, t, w, h, extra) => Object.assign({
    orbit: ORBIT, timeMs: t, cameraAt: cameraAt, pixelWidth: w, pixelHeight: h, pixelScale: 1, baseMs: MAX_INTERVAL_MS, maxFps: MAX_FPS,
}, extra);
const speedArgs = (cameraAt, t, w, h, extra) => Object.assign({
    orbit: ORBIT, timeMs: t, cameraAt: cameraAt, pixelWidth: w, pixelHeight: h, pixelScale: 1,
}, extra);
const shownAt = (cameraAt, t, w, h, scale = 1) => Iss.markerAt(ORBIT, t, cameraAt(t), w, h, scale).shown;

/** The first instant from start, in steps of stepMs, at which the marker is shown (or hidden, with wanted false). */
function find(cameraAt, w, h, start, stepMs, wanted = true) {
    for (let t = start; Math.abs(t - start) < 2 * DAY; t += stepMs)
        if (shownAt(cameraAt, t, w, h) === wanted)
            return t;
    throw new Error("no such instant");
}

// --- Speed -----------------------------------------------------------------------------------

test("the marker's speed is the difference of its projected places over a second, whatever the camera does", (t) => {
    const project = (p, params, w, h) => {
        const c = cameraBasis(params), f = frameGeometry(params, w, h);
        const v = [p.x - c.position.x, p.y - c.position.y, p.z - c.position.z];
        const along = (a) => v[0] * a.x + v[1] * a.y + v[2] * a.z;
        return [f.centerX + f.focal * along(c.right) / along(c.forward), f.centerY - f.focal * along(c.up) / along(c.forward)];
    };
    for (const motion of ["fixed", "orbit", "sun"]) {
        let worst = 0, fastest = 0, shown = 0;
        for (const [, w, h] of [LANDSCAPE, PORTRAIT]) {
            const cameraAt = cameraOf("wholeEarth", motion, w, h);
            for (let at = DAY_START; at < DAY_START + DAY; at += 613000) {
                const speed = pacing.issMarkerPxPerSec(speedArgs(cameraAt, at, w, h));
                if (!shownAt(cameraAt, at, w, h)) {
                    assert.equal(speed, 0, "hidden at " + at);
                    continue;
                }
                const a = project(Iss.stationShown(ORBIT, at).pos, cameraAt(at), w, h);
                const b = project(Iss.stationShown(ORBIT, at + 1000).pos, cameraAt(at + 1000), w, h);
                worst = Math.max(worst, Math.abs(speed - Math.hypot(b[0] - a[0], b[1] - a[1])));
                fastest = Math.max(fastest, speed);
                ++shown;
            }
        }
        t.diagnostic(`${motion}: ${shown} instants, up to ${fastest.toFixed(2)} px/s, difference ${worst.toExponential(1)} px/s`);
        assert.ok(shown > 50 && worst <= 1e-8, motion + ": " + worst);
    }
});

test("a station that crosses the camera's plane within the step has no bound on its speed", () => {
    // A level camera a tenth of a second ahead of the station, at its height, looking back at it.
    const at = DAY_START, from = Iss.stationShown(ORBIT, at), eye = Iss.placeShown(ORBIT, at + 100);
    const f = Iss.localFrame({ pos: eye, vel: from.vel });
    const camera = paramsFromBasis({
        position: eye, forward: { x: -f.forward.x, y: -f.forward.y, z: -f.forward.z }, up: f.up, focal: 1000,
    }, 3840, 2160);
    assert.equal(shownAt(() => camera, at, 3840, 2160), true);
    assert.equal(pacing.issMarkerPxPerSec(speedArgs(() => camera, at, 3840, 2160)), Infinity);
    assert.equal(pacing.issMarkerIntervalMs(args(() => camera, at, 3840, 2160)), 1000 / MAX_FPS);
});

// --- Interval ----------------------------------------------------------------------------------

test("the shown marker's interval: 4 logical pixels, the time scale and the clamps", () => {
    const [, w, h] = LANDSCAPE, cameraAt = cameraOf("wholeEarth", "fixed", w, h), at = Date.UTC(2026, 11, 23, 9, 46);
    const speed = pacing.issMarkerPxPerSec(speedArgs(cameraAt, at, w, h));
    assert.ok(speed > 0.3 && speed < 1, "px/s " + speed);
    const interval = (extra) => pacing.issMarkerIntervalMs(args(cameraAt, at, w, h, extra));
    const near = (actual, expected) => assert.ok(Math.abs(actual / expected - 1) <= 1e-12, actual + " and " + expected);
    near(interval(), 4000 / speed);
    near(interval({ pixelScale: 2 }), 8000 / speed);
    near(interval({ pixelScale: 1.25 }), 5000 / speed);
    near(interval({ timeScale: 2 }), 2000 / speed);
    near(interval({ timeScale: -2 }), 2000 / speed);
    near(interval({ rule: { thresholdPx: 1, stepMs: 1000, searchSteps: 8 } }), 1000 / speed);
    assert.equal(interval({ timeScale: 1e6 }), 1000 / MAX_FPS);
    assert.equal(interval({ timeScale: 1e6, maxFps: 60 }), 1000 / 60);
    assert.equal(interval({ baseMs: 3000 }), 3000, "never above the base");
    assert.equal(interval({ timeScale: 0 }), MAX_INTERVAL_MS, "a frozen clock");
    assert.deepEqual(pacing.issMarkerTerm(args(cameraAt, at, w, h)), { intervalMs: interval(), pxPerSec: speed });
});

test("a shown marker that does not move leaves the base interval", () => {
    // The camera of ISS Chase flies with the station, which stands still in its picture.
    const [, w, h] = LANDSCAPE, at = Date.UTC(2026, 11, 23, 9, 46);
    let calls = 0;
    const cameraAt = (t) => {
        ++calls;
        return Iss.issViewParams("issChase", Iss.stationShown(ORBIT, t), w, h);
    };
    assert.equal(shownAt(cameraAt, at, w, h), true);
    const speed = pacing.issMarkerPxPerSec(speedArgs(cameraAt, at, w, h));
    assert.ok(speed < 0.01, "px/s " + speed);
    calls = 0;
    assert.equal(pacing.issMarkerIntervalMs(args(cameraAt, at, w, h)), MAX_INTERVAL_MS);
    assert.equal(calls, 2, "the instant and the step after it: no search");
});

// --- The search while hidden -----------------------------------------------------------------------

test("a hidden marker that appears within the base interval shortens it to the first eighth that shows it", () => {
    const [, w, h] = LANDSCAPE, cameraAt = cameraOf("wholeEarth", "fixed", w, h);
    const hidden = find(cameraAt, w, h, DAY_START, 1000, false), appears = find(cameraAt, w, h, hidden, 1000), base = 40000;
    for (let i = 1; i <= 8; ++i) {
        // The appearance (known to 1 s) lies inside part i of the base interval.
        const at = appears - base * (i - 0.5) / 8;
        assert.equal(shownAt(cameraAt, at, w, h), false);
        assert.equal(pacing.issMarkerIntervalMs(args(cameraAt, at, w, h, { baseMs: base })), base * i / 8, "part " + i);
        assert.equal(pacing.issMarkerIntervalMs(args(cameraAt, at, w, h, { baseMs: base / 4, timeScale: 4 })), base / 4 * i / 8, "four times as fast");
    }
    const early = appears - 2 * base;
    assert.equal(pacing.issMarkerIntervalMs(args(cameraAt, early, w, h, { baseMs: base })), base, "no appearance");
    // Never shorter than the frame-rate limit: an eighth of 40 ms is.
    assert.equal(pacing.issMarkerIntervalMs(args(cameraAt, appears - base / 16, w, h, { baseMs: 40, timeScale: 1000 })), 1000 / MAX_FPS);
});

test("with the clock running backwards the search goes backwards", () => {
    const [, w, h] = LANDSCAPE, cameraAt = cameraOf("wholeEarth", "fixed", w, h), base = 40000;
    const shown = find(cameraAt, w, h, DAY_START, 1000), leaves = find(cameraAt, w, h, shown, 1000, false);
    const at = leaves + base * 2.5 / 8;
    assert.equal(shownAt(cameraAt, at, w, h), false);
    assert.equal(pacing.issMarkerIntervalMs(args(cameraAt, at, w, h, { baseMs: base })), base);
    assert.equal(pacing.issMarkerIntervalMs(args(cameraAt, at, w, h, { baseMs: base, timeScale: -1 })), base * 3 / 8);
});

test("nothing is computed at the frame-rate limit and with a frozen clock", () => {
    const [, w, h] = LANDSCAPE, never = () => { throw new Error("the camera was asked"); };
    assert.equal(pacing.issMarkerIntervalMs(args(never, DAY_START, w, h, { baseMs: 1000 / MAX_FPS })), 1000 / MAX_FPS);
    assert.equal(pacing.issMarkerIntervalMs(args(never, DAY_START, w, h, { timeScale: 0 })), MAX_INTERVAL_MS);
    assert.throws(() => pacing.issMarkerIntervalMs(args(never, DAY_START, w, h)), /the camera was asked/);
});

test("a decayed orbit has no term", () => {
    const [, w, h] = LANDSCAPE, cameraAt = cameraOf("wholeEarth", "fixed", w, h);
    const orbit = initOrbit(Object.assign({}, SET, { bstar: SET.bstar * 100 })), late = SET.epochMs + 300 * DAY;
    assert.equal(pacing.issMarkerPxPerSec(speedArgs(cameraAt, late, w, h, { orbit: orbit })), 0);
    assert.equal(pacing.issMarkerIntervalMs(args(cameraAt, late, w, h, { orbit: orbit })), MAX_INTERVAL_MS);
});

// --- Stepped through passes ----------------------------------------------------------------------

test("stepped through passes, the marker moves 4 logical pixels and appears within an eighth of the base", (t) => {
    // An instant at which the marker is shown.
    const passes = [
        ["wholeEarth", LANDSCAPE, 1, Date.UTC(2026, 11, 23, 9, 46)], ["wholeEarth", PORTRAIT, 2, Date.UTC(2026, 11, 23, 9, 46)],
        ["closeUp", LANDSCAPE, 1, Date.UTC(2026, 11, 22, 14, 57)], ["closeUp", PORTRAIT, 1, Date.UTC(2026, 11, 22, 14, 56)],
        ["horizon", PORTRAIT, 1, Date.UTC(2026, 11, 23, 4, 54, 50)], ["earthMoon", LANDSCAPE, 1, Date.UTC(2026, 11, 30, 2, 2)],
    ];
    for (const [view, [screen, w, h], scale, inside] of passes) {
        const cameraAt = cameraOf(view, "fixed", w, h), at = (ms) => Iss.markerAt(ORBIT, ms, cameraAt(ms), w, h, scale);
        const speedAt = (ms) => pacing.issMarkerPxPerSec(speedArgs(cameraAt, ms, w, h, { pixelScale: scale }));
        assert.equal(at(inside).shown, true, view + " " + screen);
        // From 150 s before the pass.
        let now = find(cameraAt, w, h, inside, -1000, false) - 150000, last = at(now), seen = 0, redraws = 0, furthest = 0, late = 0;
        assert.equal(last.shown, false, view + " starts hidden");
        // Until the marker has been shown and is hidden again.
        while (!(seen > 0 && !last.shown)) {
            const base = baseOf(view, "fixed", now, w, h, cameraAt).ms;
            const wait = pacing.issMarkerIntervalMs(args(cameraAt, now, w, h, { pixelScale: scale, baseMs: base }));
            assert.ok(wait >= 1000 / MAX_FPS && wait <= base);
            const next = at(now + wait);
            ++redraws;
            assert.ok(redraws < 100000, "the pass ends");
            if (last.shown && next.shown) {
                const moved = Math.hypot(next.x - last.x, next.y - last.y), from = speedAt(now);
                let change = 0;
                for (let k = 1; k <= 8; ++k)
                    change = Math.max(change, Math.abs((speedAt(now + wait * k / 8) || from) - from));
                assert.ok(moved <= RULE.thresholdPx * scale + change * wait / 1000 + 1e-3, `${view} ${screen}: moved ${moved} px`);
                furthest = Math.max(furthest, moved / scale);
            } else if (!last.shown && next.shown) {
                // The appearance, to a hundredth of the wait.
                let k = 100;
                while (k > 0 && at(now + wait * (k - 1) / 100).shown)
                    --k;
                late = Math.max(late, (100 - k + 1) / 100 * wait / base);
                assert.ok((100 - k) / 100 * wait <= base / 8, `${view} ${screen}: shown ${(100 - k) / 100 * wait} ms late`);
            }
            seen += next.shown ? 1 : 0;
            now += wait;
            last = next;
        }
        t.diagnostic(`${view} ${screen} at ${scale} px a logical pixel: ${redraws} redraws, shown in ${seen}, at most ${furthest.toFixed(2)} logical px `
            + `between two, shown at most ${late.toFixed(3)} base intervals late`);
        assert.ok(seen > 0);
    }
});

// --- A day ------------------------------------------------------------------------------------------

/**
 * Bounds of the report below, rounded up: the redraws a minute with the marker's term, the mean of the
 * day and the most while the marker is shown (null: it never is), and its largest speed in px/s.
 */
const DAY_BOUNDS = {
    "wholeEarth landscape fixed": [14.1, 18.7, 0.93],
    "wholeEarth landscape orbit": [1208.14, 1799.7, 5.12],
    "wholeEarth landscape sun": [5.63, 14.5, 0.97],
    "wholeEarth portrait fixed": [14.17, 18.8, 0.93],
    "wholeEarth portrait orbit": [1208.38, 1800, 5.12],
    "wholeEarth portrait sun": [5.63, 14.5, 0.97],
    "closeUp landscape fixed": [21.11, 44.9, 2.99],
    "closeUp landscape orbit": [1751.75, 1800, 11.25],
    "closeUp landscape sun": [17.68, 43.5, 2.9],
    "closeUp portrait fixed": [20.84, 83, 5.53],
    "closeUp portrait orbit": [1751.75, 1800, 17.68],
    "closeUp portrait sun": [18.32, 83, 5.54],
    "horizon landscape fixed": [55.96, null, 0],
    "horizon landscape orbit": [1800, null, 0],
    "horizon landscape sun": [56.11, null, 0],
    "horizon portrait fixed": [56.25, 818.7, 54.58],
    "horizon portrait orbit": [1800, null, 0],
    "horizon portrait sun": [56.11, null, 0],
    "earthMoon landscape fixed": [3.24, 6, 0.4],
    "earthMoon portrait fixed": [1.93, 3.4, 0.23],
};
const SAMPLE_MS = 20000;

/**
 * A day of a view: the share of the time the marker is shown, its largest speed, and the redraws a
 * minute without and with it. In "orbit", which redraws up to 30 times a second, the means are those
 * of the rates at instants SAMPLE_MS apart; otherwise the rule is stepped through the day and the
 * redraws are counted.
 */
function dayOf(view, motion, w, h) {
    const cameraAt = cameraOf(view, motion, w, h), sampled = motion === "orbit", minutes = DAY / 60000;
    const r = { shown: 0, fastest: 0, day: NaN, night: NaN, without: 0, with: 0, most: null };
    const light = [0, 0, 0, 0];
    let n = 0;
    for (let t = DAY_START; t < DAY_START + DAY; t += SAMPLE_MS, ++n) {
        const speed = pacing.issMarkerPxPerSec(speedArgs(cameraAt, t, w, h)), base = baseOf(view, motion, t, w, h, cameraAt);
        r.fastest = Math.max(r.fastest, speed);
        r.shown += speed > 0 ? 1 : 0;
        light[base.dark ? 2 : 0] += pacing.framesPerMinute(base.ms);
        light[base.dark ? 3 : 1] += 1;
        if (sampled)
            r.with += pacing.framesPerMinute(pacing.issMarkerIntervalMs(args(cameraAt, t, w, h, { baseMs: base.ms })));
        if (speed > 0)
            r.most = Math.max(r.most || 0, pacing.framesPerMinute(pacing.issMarkerIntervalMs(args(cameraAt, t, w, h, { baseMs: base.ms }))));
    }
    r.shown /= n;
    r.day = light[0] / light[1];
    r.night = light[2] / light[3];
    r.without = (light[0] + light[2]) / n;
    if (sampled) {
        r.with /= n;
    } else {
        for (const marker of [false, true]) {
            let redraws = 0;
            for (let t = DAY_START; t < DAY_START + DAY; ++redraws) {
                const base = baseOf(view, motion, t, w, h, cameraAt).ms;
                t += marker ? pacing.issMarkerIntervalMs(args(cameraAt, t, w, h, { baseMs: base })) : base;
            }
            r[marker ? "with" : "without"] = redraws / minutes;
        }
    }
    return r;
}

for (const view of ["wholeEarth", "closeUp", "horizon", "earthMoon"]) {
    for (const [screen, w, h] of [LANDSCAPE, PORTRAIT]) {
        for (const motion of view === "earthMoon" ? ["fixed"] : ["fixed", "orbit", "sun"]) {
            const name = `${view} ${screen} ${motion}`;
            test("iss day " + name, () => {
                const r = dayOf(view, motion, w, h), f = (x) => (Number.isNaN(x) ? "–" : x >= 100 ? x.toFixed(0) : x.toFixed(1));
                console.log(`iss day ${name}: shown ${(100 * r.shown).toFixed(2)} %, up to ${r.fastest.toFixed(2)} px/s; redraws a minute without it `
                    + `${f(r.day)} by day, ${f(r.night)} by night, ${r.without.toFixed(2)} in the mean; with it ${r.with.toFixed(2)}, `
                    + `at most ${r.most === null ? "–" : f(r.most)} while shown`);
                const [mean, most, fastest] = DAY_BOUNDS[name];
                assert.ok(r.with >= r.without - 0.01 && r.with <= mean, "mean " + r.with);
                assert.ok(most === null ? r.most === null : r.most <= most, "most " + r.most);
                assert.ok(r.fastest <= fastest, "fastest " + r.fastest);
            });
        }
    }
}

// --- With the info line ---------------------------------------------------------------------------------

/** The instants of the updates in Whole Earth, "fixed", the night sky off, from `from` to `to`, as armNext arms them with minuteTicks. */
function updatesWithMinuteTicks(w, h, from, to) {
    const cameraAt = cameraOf("wholeEarth", "fixed", w, h), v = VIEWS.wholeEarth, times = [], shown = [];
    const base = pacing.redrawIntervalMs({ motion: "fixed", speed: SPEED, zoom: v.zoom, pitch: v.pitch, pixelWidth: w, pixelHeight: h, maxFps: MAX_FPS, maxIntervalMs: MAX_INTERVAL_MS });
    for (let t = from; t < to;) {
        times.push(t);
        shown.push(shownAt(cameraAt, t, w, h));
        const regular = pacing.issMarkerIntervalMs(args(cameraAt, t, w, h, { baseMs: base })), minute = Math.ceil(pacing.msToNextMinute(t)) + 1;
        t += minute < regular ? minute : Math.ceil(regular);
    }
    return { times: times, shown: shown };
}

/** The least and the most of the instants (ascending) in any 60 s that lie between the first and the last of them: [least, most]. */
function rangeInAnyMinute(times) {
    const last = times[times.length - 1];
    let least = Infinity, most = 0;
    // The count is largest from an instant on, and least from just after one.
    for (let i = 0, j = 0; times[i] + 60000 <= last; ++i) {
        while (times[j] < times[i] + 60000)
            ++j;
        most = Math.max(most, j - i);
        if (times[i] + 60000 < last)
            least = Math.min(least, j - i - (times[j] === times[i] + 60000 ? 0 : 1));
    }
    return [least, most];
}

for (const [screen, w, h] of [LANDSCAPE, PORTRAIT]) {
    test("iss info line " + screen, () => {
        const { times, shown } = updatesWithMinuteTicks(w, h, DAY_START, DAY_START + DAY);
        const minutes = new Map();
        times.forEach((t, i) => {
            const key = pacing.minuteFloor(t), m = minutes.get(key) || { n: 0, shown: false };
            m.n += 1;
            m.shown = m.shown || shown[i];
            minutes.set(key, m);
        });
        const all = [...minutes.values()], hidden = all.filter((m) => !m.shown), inView = all.filter((m) => m.shown);
        const most = Math.max(...inView.map((m) => m.n)), [, anyMinute] = rangeInAnyMinute(times);
        console.log(`iss info line ${screen}: at most ${most} updates in a minute of the clock and ${anyMinute} in any 60 s; `
            + `${[...new Set(hidden.map((m) => m.n))].join(", ")} in a minute of the clock in which the marker stays hidden`);
        assert.equal(all.length, DAY / 60000, "every minute of the clock has an update");
        assert.ok(hidden.length > 100 && inView.length > 100);
        assert.ok(hidden.every((m) => m.n === 3), "hidden");
        assert.ok(most <= 14, "in a minute of the clock: " + most);
        assert.ok(anyMinute <= 15, "in any 60 s: " + anyMinute);
    });
}

test("five minutes of the marker with the info line: the intervals and the updates a lock screen logged", (t) => {
    const [, w, h] = LANDSCAPE, cameraAt = cameraOf("wholeEarth", "fixed", w, h), start = Date.UTC(2027, 0, 1, 17, 31, 40);
    const logged = [5506.5, 5315.9, 5131.4, 4983.8, 4856.8];
    const intervals = logged.map((_, i) => pacing.issMarkerIntervalMs(args(cameraAt, start + i * 60000, w, h)));
    intervals.forEach((ms, i) => assert.ok(Math.abs(ms - logged[i]) <= 10, `minute ${i}: ${ms}, logged ${logged[i]}`));
    // Whatever the phase of the updates at the beginning.
    let least = Infinity, most = 0;
    for (let phase = 0; phase < 6000; phase += 100) {
        const range = rangeInAnyMinute(updatesWithMinuteTicks(w, h, start - 60000 + phase, start + 4 * 60000).times.filter((at) => at >= start - 6000));
        least = Math.min(least, range[0]);
        most = Math.max(most, range[1]);
    }
    t.diagnostic(`intervals ${intervals.map((ms) => ms.toFixed(1)).join(", ")} ms; ${least} to ${most} updates in any 60 s`);
    assert.ok(least >= 11 && most <= 13, `${least} to ${most}`);
});

// --- Inputs and clock -----------------------------------------------------------------------------------

test("input checks of the marker's term", () => {
    const [, w, h] = LANDSCAPE, cameraAt = cameraOf("wholeEarth", "fixed", w, h);
    const bad = (extra) => () => pacing.issMarkerIntervalMs(args(cameraAt, DAY_START, w, h, extra));
    assert.doesNotThrow(bad({}));
    for (const extra of [{ orbit: null }, { orbit: undefined }, { timeMs: NaN }, { cameraAt: null }, { cameraAt: () => null }, { pixelWidth: NaN },
        { pixelScale: "2" }, { baseMs: NaN }, { maxFps: undefined }, { timeScale: NaN }, { rule: null }, { rule: { thresholdPx: 4 } },
        { rule: { thresholdPx: 4, stepMs: 1000, searchSteps: 0 } }])
        assert.throws(bad(extra), TypeError, JSON.stringify(extra));
    for (const extra of [{ pixelWidth: 0 }, { pixelHeight: -1 }, { pixelScale: 0 }, { baseMs: 0 }, { maxFps: 0 }, { rule: { thresholdPx: 0, stepMs: 1000, searchSteps: 8 } }])
        assert.throws(bad(extra), RangeError, JSON.stringify(extra));
    assert.throws(() => pacing.issMarkerPxPerSec(speedArgs(cameraAt, NaN, w, h)), TypeError);
    assert.deepEqual(pacing.ISS_PACING, { thresholdPx: 4, stepMs: 1000, searchSteps: 8 });
    assert.ok(Object.isFrozen(pacing.ISS_PACING));
});

/** What run() gives while every read of the clock throws. */
function withoutClock(run) {
    const RealDate = globalThis.Date, realNow = RealDate.now;
    class ClocklessDate extends RealDate {
        constructor(...a) {
            if (a.length === 0)
                throw new Error("the clock was read (new Date())");
            super(...a);
        }
        static now() {
            throw new Error("the clock was read (Date.now())");
        }
    }
    try {
        globalThis.Date = ClocklessDate;
        RealDate.now = ClocklessDate.now;
        return run();
    } finally {
        globalThis.Date = RealDate;
        RealDate.now = realNow;
    }
}

test("no function of the marker's section reads the clock", () => {
    const [, w, h] = LANDSCAPE, cameraAt = cameraOf("wholeEarth", "fixed", w, h);
    const hidden = find(cameraAt, w, h, DAY_START, 60000, false), shown = find(cameraAt, w, h, DAY_START, 60000);
    const run = () => [hidden, shown].map((t) => pacing.issMarkerTerm(args(cameraAt, t, w, h)));
    assert.deepEqual(withoutClock(run), run());
});

// --- The ISS views ------------------------------------------------------------------------------------------

const VIEW_RULE = pacing.ISS_VIEW_PACING, FULL_HD = ["1920×1080", 1920, 1080];
const viewArgs = (view, t, w, h, extra) => Object.assign({ view: view, orbit: ORBIT, timeMs: t, pixelWidth: w, pixelHeight: h }, extra);
const viewLimits = { maxFps: MAX_FPS, maxIntervalMs: MAX_INTERVAL_MS };

/**
 * How far the ground at the fraction (fx, fy) of the frame moves in a second, device pixels, computed with
 * the cameras' bases alone; null where the frame shows no ground.
 */
function groundMoves(view, t, w, h, fx, fy) {
    const at = (ms) => {
        const params = Iss.issViewParams(view, Iss.stationShown(ORBIT, ms), w, h);
        return { c: cameraBasis(params), f: frameGeometry(params, w, h) };
    };
    const from = at(t), to = at(t + 1000), axes = ["x", "y", "z"], dot3 = (a, b) => axes.reduce((sum, k) => sum + a[k] * b[k], 0);
    const px = fx * w, py = fy * h, d = {};
    for (const k of axes)
        d[k] = from.f.focal * from.c.forward[k] + (px - from.f.centerX) * from.c.right[k] + (from.f.centerY - py) * from.c.up[k];
    const size = Math.sqrt(dot3(d, d)), along = -dot3(from.c.position, d) / size, miss2 = dot3(from.c.position, from.c.position) - along * along;
    if (along <= 0 || miss2 >= 1)
        return null;
    const reach = along - Math.sqrt(1 - miss2), v = {};
    for (const k of axes)
        v[k] = from.c.position[k] + reach * d[k] / size - to.c.position[k];
    const depth = dot3(v, to.c.forward);
    return Math.hypot(to.f.centerX + to.f.focal * dot3(v, to.c.right) / depth - px, to.f.centerY - to.f.focal * dot3(v, to.c.up) / depth - py);
}

test("the views of the pacing rule are the views iss.mjs has cameras for", () => {
    assert.deepEqual([...ISS_VIEW_IDS], Object.keys(Iss.ISS_VIEWS));
});

/** The largest excess of the fastest point of a 41 × 41 grid over the rule's grid (measured, rounded up). */
const FINE_GRID_EXCESS = { issChase: 0.00001, issAbove: 0.0035 };

test("the ground's speed is that of the fastest of 5 × 7 points, and a fine grid finds hardly a faster one", (t) => {
    for (const view of ISS_VIEW_IDS) {
        let excess = 0, difference = 0;
        for (const [, w, h] of [LANDSCAPE, PORTRAIT, FULL_HD]) {
            for (let at = DAY_START; at < DAY_START + 93 * 60000; at += 7 * 60000 + 13000) {
                const fastest = (columns, rows) => {
                    let best = 0;
                    for (let i = 0; i < columns; ++i)
                        for (let j = 0; j < rows; ++j)
                            best = Math.max(best, groundMoves(view, at, w, h, i / (columns - 1), j / (rows - 1)) || 0);
                    return best;
                };
                const speed = pacing.issViewPxPerSec(viewArgs(view, at, w, h)), own = fastest(5, 7);
                difference = Math.max(difference, Math.abs(speed / own - 1));
                excess = Math.max(excess, fastest(41, 41) / speed - 1);
            }
        }
        t.diagnostic(`${view}: difference from the computation here ${difference.toExponential(1)}, a 41 × 41 grid finds ${(100 * excess).toFixed(3)} % more`);
        assert.ok(difference <= 1e-8, view + ": " + difference);
        assert.ok(excess <= FINE_GRID_EXCESS[view], view + ": " + excess);
    }
});

/** Bounds of the report below, rounded outwards: the ground's least and largest speed, px/s, and the largest change within a minute. */
const VIEW_DAY_BOUNDS = {
    "issChase landscape": [10.16, 10.94, 0.0036],
    "issChase portrait": [17.65, 18.38, 0.0022],
    "issChase 1920×1080": [5.07, 5.47, 0.0036],
    "issAbove landscape": [7.02, 7.19, 0.0014],
    "issAbove portrait": [7.03, 7.2, 0.0014],
    "issAbove 1920×1080": [3.51, 3.6, 0.0014],
};

for (const view of ISS_VIEW_IDS) {
    for (const [screen, w, h] of [LANDSCAPE, PORTRAIT, FULL_HD]) {
        test(`iss view ${view} ${screen}`, () => {
            const speedAt = (t) => pacing.issViewPxPerSec(viewArgs(view, t, w, h));
            let least = Infinity, most = 0, stars = 0, ratio = 0, change = 0, updates = 0, n = 0;
            let next = speedAt(DAY_START);
            for (let at = DAY_START; at < DAY_START + DAY; at += VIEW_RULE.renewMs, ++n) {
                const speed = next, cameraAt = (ms) => Iss.issViewParams(view, Iss.stationShown(ORBIT, ms), w, h);
                next = speedAt(at + VIEW_RULE.renewMs);
                const sky = pacing.skyPxPerSecBetween({ camera: cameraAt(at), cameraLater: cameraAt(at + 1000), stepMs: 1000, pixelWidth: w, pixelHeight: h });
                least = Math.min(least, speed);
                most = Math.max(most, speed);
                stars = Math.max(stars, sky);
                ratio = Math.max(ratio, sky / speed);
                change = Math.max(change, Math.abs(next / speed - 1));
                updates += 1000 / pacing.issViewIntervalMs(viewArgs(view, at, w, h, viewLimits));
            }
            console.log(`iss view ${view} ${screen}: the ground ${least.toFixed(2)} to ${most.toFixed(2)} px/s, ${(updates / n).toFixed(2)} updates a second in the mean, `
                + `${(60 * updates / n).toFixed(0)} a minute; the stars up to ${stars.toFixed(2)} px/s, at most ${(100 * ratio).toFixed(0)} % of the ground; `
                + `change within a minute up to ${(100 * change).toFixed(2)} %`);
            assert.ok(ratio < 1, "the stars are slower than the ground: " + ratio);
            const [low, high, worst] = VIEW_DAY_BOUNDS[view + " " + screen];
            assert.ok(least >= low && most <= high, `${least} to ${most}`);
            assert.ok(change <= worst, "change " + change);
        });
    }
}

/**
 * The longest duration of an update seen on real hardware in an ISS view, ms: a minute's updates against the timer's wait
 * (docs/pacing.md "The ISS views").
 */
const UPDATE_MS = 5.5;

/** Bounds of the report below, rounded outwards: the least and the most updates a minute of a steady view, and the least with UPDATE_MS. */
const STEADY_BOUNDS = {
    "issChase landscape": [606, 652.2, 574.1],
    "issChase portrait": [1052.6, 1091, 960],
    "issAbove landscape": [419.5, 428.6, 404],
    "issAbove portrait": [419.5, 428.6, 404],
};

for (const view of ISS_VIEW_IDS) {
    for (const [screen, w, h] of [LANDSCAPE, PORTRAIT]) {
        test(`iss steady ${view} ${screen}`, () => {
            let least = Infinity, most = 0, slow = Infinity, fast = 0;
            for (let at = DAY_START; at < DAY_START + DAY; at += VIEW_RULE.renewMs) {
                const wait = Math.ceil(pacing.issViewIntervalMs(viewArgs(view, at, w, h, viewLimits)));
                least = Math.min(least, 60000 / wait);
                most = Math.max(most, 60000 / wait);
                slow = Math.min(slow, 60000 / (wait + UPDATE_MS));
                fast = Math.max(fast, 60000 / (wait + UPDATE_MS));
            }
            console.log(`iss steady ${view} ${screen}: at most ${least.toFixed(1)} to ${most.toFixed(1)} updates a minute, `
                + `${slow.toFixed(1)} to ${fast.toFixed(1)} with ${UPDATE_MS} ms for the update itself`);
            const [low, high, lowest] = STEADY_BOUNDS[view + " " + screen];
            assert.ok(least >= low && most <= high, `${least} to ${most}`);
            assert.ok(slow >= lowest, "with the update's duration " + slow);
        });
    }
}

/**
 * The model's pose rule. Its constants are those of IssModel.qml (poseStepMs, poseLitStep), which Node cannot load;
 * tests/pacing/tst_issmodel.qml checks the product against the same numbers.
 */
const POSE_STEP_MS = { issChase: 2700, issAbove: 4700 }, POSE_LIT_STEP = 0.02;

/**
 * The new poses in any 60 s of an orbit and two minutes from the instant `from`, with updateMs for each update's own
 * duration: { usual: [least, most] } in the Sun or in the shadow throughout, { edge: [least, most] } with a whole soft edge
 * of the shadow inside. As in the product the interval is evaluated once a minute.
 */
function posesInAnyMinute(view, from, updateMs) {
    const [, w, h] = LANDSCAPE, end = from + 95 * 60000, lits = [], poses = [], times = [];
    let held = null, renewed = -Infinity, wait = 0;
    for (let t = from; t < end; t += wait + updateMs) {
        const lit = Iss.sunlit(Iss.placeShown(ORBIT, t), Iss.sunDirection(t));
        const due = held === null || t - held.t >= POSE_STEP_MS[view] || Math.abs(lit - held.lit) > POSE_LIT_STEP;
        if (due)
            held = { t: t, lit: lit };
        if (t - renewed >= VIEW_RULE.renewMs) {
            renewed = t;
            wait = Math.ceil(pacing.issViewIntervalMs(viewArgs(view, t, w, h, viewLimits)));
        }
        times.push(t);
        lits.push(lit);
        poses.push(due ? 1 : 0);
    }
    const r = { usual: [Infinity, 0], edge: [Infinity, 0] }, partly = (i) => (lits[i] > 0 && lits[i] < 1 ? 1 : 0);
    let sum = 0, soft = 0;
    for (let i = 0, j = 0; times[i] + 60000 <= times[times.length - 1]; ++i) {
        for (; times[j] < times[i] + 60000; ++j) {
            sum += poses[j];
            soft += partly(j);
        }
        const range = soft === 0 ? r.usual : lits[i] + lits[j - 1] === 1 && !partly(i) ? r.edge : null;
        if (range !== null) {
            range[0] = Math.min(range[0], sum);
            range[1] = Math.max(range[1], sum);
        }
        sum -= poses[i];
        soft -= partly(i);
    }
    return r;
}

/** Bounds of the report below: the least and the most poses in any 60 s, usually and with a whole edge of the shadow inside. */
const POSE_BOUNDS = { issChase: { usual: [21, 23], edge: [56, 60] }, issAbove: { usual: [12, 13], edge: [45, 52] } };

for (const view of ISS_VIEW_IDS) {
    test(`iss poses ${view}`, () => {
        const all = { usual: [Infinity, 0], edge: [Infinity, 0] };
        // The soft edge lasts 19 to 22 s, by how steeply the orbit meets it: two days, ten days apart.
        for (const from of [DAY_START, Date.UTC(2027, 0, 1)]) {
            for (const updateMs of [0, UPDATE_MS]) {
                const r = posesInAnyMinute(view, from, updateMs);
                for (const key of ["usual", "edge"])
                    all[key] = [Math.min(all[key][0], r[key][0]), Math.max(all[key][1], r[key][1])];
            }
        }
        console.log(`iss poses ${view}: ${all.usual.join(" to ")} in any 60 s, ${all.edge.join(" to ")} with an edge of the Earth's shadow inside`);
        for (const key of ["usual", "edge"]) {
            const [low, high] = POSE_BOUNDS[view][key];
            assert.ok(all[key][0] >= low && all[key][1] <= high, `${key}: ${all[key]}`);
        }
    });
}

test("an ISS view's interval: one device pixel, the time scale and the clamps", () => {
    const at = DAY_START;
    for (const view of ISS_VIEW_IDS) {
        for (const [, w, h] of [LANDSCAPE, PORTRAIT]) {
            const speed = pacing.issViewPxPerSec(viewArgs(view, at, w, h));
            const interval = (extra) => pacing.issViewIntervalMs(viewArgs(view, at, w, h, Object.assign({}, viewLimits, extra)));
            const near = (actual, expected) => assert.ok(Math.abs(actual / expected - 1) <= 1e-12, actual + " and " + expected);
            near(interval(), 1000 / speed);
            near(interval({ timeScale: 0.5 }), 2000 / speed);
            near(interval({ timeScale: 1.25 }), 800 / speed);
            assert.equal(interval({ timeScale: -1 }), interval());
            near(interval({ rule: Object.assign({}, VIEW_RULE, { thresholdPx: 3 }) }), 3000 / speed);
            assert.equal(interval({ timeScale: 0 }), MAX_INTERVAL_MS, "a frozen clock");
            assert.equal(interval({ timeScale: 1e-9 }), MAX_INTERVAL_MS);
            assert.equal(interval({ timeScale: 1e6 }), 1000 / MAX_FPS);
            assert.equal(interval({ timeScale: 1e6, maxFps: 60 }), 1000 / 60);
        }
    }
    const [, w, h] = LANDSCAPE, double = pacing.issViewIntervalMs(viewArgs("issAbove", at, w, h, Object.assign({ timeScale: 2 }, viewLimits)));
    assert.ok(Math.abs(double * 2 / pacing.issViewIntervalMs(viewArgs("issAbove", at, w, h, viewLimits)) - 1) <= 1e-12);
});

test("an orbit that has ended gives an ISS view no motion", () => {
    const orbit = initOrbit(Object.assign({}, SET, { bstar: SET.bstar * 100 })), late = SET.epochMs + 300 * DAY;
    assert.equal(pacing.issViewPxPerSec(viewArgs("issChase", late, 3840, 2160, { orbit: orbit })), 0);
    assert.equal(pacing.issViewIntervalMs(viewArgs("issChase", late, 3840, 2160, Object.assign({ orbit: orbit }, viewLimits))), MAX_INTERVAL_MS);
});

test("input checks of the ISS views' term", () => {
    const bad = (extra) => () => pacing.issViewIntervalMs(viewArgs("issChase", DAY_START, 3840, 2160, Object.assign({}, viewLimits, extra)));
    const rule = (extra) => ({ rule: Object.assign({}, VIEW_RULE, extra) });
    assert.doesNotThrow(bad({}));
    for (const extra of [{ orbit: null }, { orbit: undefined }, { timeMs: NaN }, { pixelWidth: "3840" }, { pixelHeight: NaN }, { maxFps: undefined },
        { maxIntervalMs: NaN }, { timeScale: NaN }, { rule: null }, rule({ thresholdPx: NaN }), rule({ columns: 1 }), rule({ rows: 6.5 })])
        assert.throws(bad(extra), TypeError, JSON.stringify(extra));
    for (const extra of [{ view: "wholeEarth" }, { view: "toString" }, { view: "" }, { pixelWidth: 0 }, { pixelHeight: -1 }, { maxFps: 0 },
        { maxIntervalMs: 0 }, rule({ thresholdPx: 0 }), rule({ stepMs: 0 })])
        assert.throws(bad(extra), RangeError, JSON.stringify(extra));
    assert.deepEqual(VIEW_RULE, { thresholdPx: 1, stepMs: 1000, columns: 5, rows: 7, renewMs: 60000 });
    assert.ok(Object.isFrozen(VIEW_RULE));
});

test("the ISS views' term reads no clock", () => {
    const run = () => ISS_VIEW_IDS.map((view) => pacing.issViewIntervalMs(viewArgs(view, DAY_START, 3840, 2160, viewLimits)));
    assert.deepEqual(withoutClock(run), run());
});
