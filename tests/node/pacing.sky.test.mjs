// SPDX-License-Identifier: MIT
// Checks of the sky section of package/contents/ui/pacing.mjs: the sky's angular speed
// against the camera per motion mode, the image speed of the fastest sky point per view
// and screen size, the sky's redraw interval, the pacing rule (the sky counts only while
// dark > 0.01) and the resulting intervals per view, motion mode and orientation.
//
// Expected values are derived here independently of the model:
// - the angular speeds by numerical differentiation of sky.mjs star directions and
//   pacing.mjs camera longitudes (60 s central differences inside one UTC day, where the
//   precession matrix is constant);
// - the image speed by finite differences over a dense pixel grid: each view ray is
//   turned by 1e-5 rad about the Earth's axis and projected again through the camera
//   basis and frame geometry of camera.mjs;
// - the intervals from the one-pixel definition, 1000 / (angular speed · image speed).
//
// Tolerances: 1e-6 relative for the differentiated angular speeds (the rounding of GMST
// over 120 s is about 1e-9 relative); 1e-3 relative between the 9-sample image speed and
// the dense grid (the finite difference over 1e-5 rad is accurate to about 1e-5; a wrong
// axis or a missed corner is off by tens of percent); 1e-12 relative where two values
// are computed by the same arithmetic.
import { test } from "node:test";
import assert from "node:assert/strict";

import * as pacing from "../../package/contents/ui/pacing.mjs";
import * as sky from "../../package/contents/ui/sky.mjs";
import { VIEWS, cameraBasis, frameGeometry } from "../../package/contents/ui/camera.mjs";
import { subsolarOfDate, moonPositionEarthFixed } from "../../package/contents/ui/astronomy.mjs";
import { projectToScreen } from "../../package/contents/ui/camera.mjs";
import { moonImageSpeed, skyMoon } from "../../package/contents/ui/skybodies.mjs";
import { FALLBACK_PLACE } from "../../package/contents/ui/place.mjs";

const DEG = Math.PI / 180;
const VIEW_IDS = Object.keys(VIEWS);
const SIZES = [{ w: 3840, h: 2160 }, { w: 2160, h: 3840 }];
const LATITUDES = [FALLBACK_PLACE.lat, 0, -33.87];
const relDiff = (a, b) => Math.abs(a - b) / Math.abs(b);
const wrap180 = (a) => ((a % 360) + 540) % 360 - 180;

const cameraOf = (id, lat = FALLBACK_PLACE.lat, lon = FALLBACK_PLACE.lon) => Object.assign({ lat, lon }, VIEWS[id]);

// --- Angular speed ------------------------------------------------------------------

test("skyDegPerSec: the GMST rate for fixed, orbit speed plus GMST rate, the Sun's bound for sun", () => {
    assert.ok(Math.abs(pacing.skyDegPerSec({ motion: "fixed" }) - 360.98564736629 / 86400) <= 1e-12);
    for (const speed of [0.4, -0.4, 3])
        assert.equal(pacing.skyDegPerSec({ motion: "orbit", speed }), Math.abs(speed + pacing.GMST_DEG_PER_SEC));
    assert.equal(pacing.skyDegPerSec({ motion: "orbit", speed: -pacing.GMST_DEG_PER_SEC }), 0);
    assert.equal(pacing.skyDegPerSec({ motion: "sun", speed: 0.4 }), pacing.SUN_RA_MAX_DEG_PER_SEC);
    assert.throws(() => pacing.skyDegPerSec({ motion: "spin", speed: 0 }), RangeError);
    assert.throws(() => pacing.skyDegPerSec({ motion: "orbit", speed: NaN }), TypeError);
});

/** Earth-fixed longitude (degrees) of a J2000.0 position at the instant. */
const starLon = (ra, dec, ms) => {
    const v = sky.skyDirection(ra, dec, ms);
    return Math.atan2(-v.z, v.x) / DEG;
};

function cameraLon(motion, ms, speed, originMs) {
    return pacing.cameraLonAt({
        motion, placeLon: FALLBACK_PLACE.lon, timeMs: ms, orbitOriginMs: originMs, orbitBaseLon: FALLBACK_PLACE.lon,
        speed, subsolarLon: subsolarOfDate(ms).lon, sunOffset: pacing.DEFAULT_SUN_OFFSET,
    });
}

/** |d(star longitude − camera longitude)/dt| in degrees per second, 60 s central difference. */
function measuredRate(motion, ra, dec, ms, speed, originMs) {
    const h = 60000;
    const relative = (t) => starLon(ra, dec, t) - cameraLon(motion, t, speed, originMs);
    return Math.abs(wrap180(relative(ms + h) - relative(ms - h))) / (2 * h / 1000);
}

test("skyDegPerSec equals the differentiated sky motion for fixed and orbit", () => {
    const instants = [Date.UTC(2026, 2, 20, 12), Date.UTC(2000, 5, 1, 6, 30), Date.UTC(2050, 10, 3, 18, 15)];
    const positions = [{ ra: 0, dec: 0 }, { ra: 101.287155, dec: -16.716117 }, { ra: 250, dec: 60 }, { ra: 330, dec: -75 }];
    for (const ms of instants) {
        for (const { ra, dec } of positions) {
            const fixed = measuredRate("fixed", ra, dec, ms, 0.4, ms);
            assert.ok(relDiff(fixed, pacing.skyDegPerSec({ motion: "fixed" })) <= 1e-6, `fixed: ${fixed}`);
            for (const speed of [0.4, -0.4]) {
                const orbit = measuredRate("orbit", ra, dec, ms, speed, ms - 3600e3);
                assert.ok(relDiff(orbit, pacing.skyDegPerSec({ motion: "orbit", speed })) <= 1e-6, `orbit ${speed}: ${orbit}`);
            }
        }
    }
});

test("the sun-mode bound holds at every hour of 2000, 2026 and 2050 and is within 1 % of the measured maximum", () => {
    let max = 0;
    for (const year of [2000, 2026, 2050]) {
        const start = Date.UTC(year, 0, 1), end = Date.UTC(year + 1, 0, 1);
        // At half past each hour, so that no difference straddles a UTC midnight.
        for (let ms = start + 1800e3; ms < end; ms += 3600e3) {
            const rate = measuredRate("sun", 101.287155, -16.716117, ms, 0.4, ms);
            assert.ok(rate <= pacing.SUN_RA_MAX_DEG_PER_SEC, `${new Date(ms).toISOString()}: ${rate * 86400} deg/day`);
            max = Math.max(max, rate);
        }
    }
    assert.ok(pacing.SUN_RA_MAX_DEG_PER_SEC <= 1.01 * max, `bound ${pacing.SUN_RA_MAX_DEG_PER_SEC}, measured ${max}`);
});

// --- Image speed --------------------------------------------------------------------

/**
 * Dense finite-difference image speed (device px per second at 1 rad/s about the Earth's
 * axis) over a 16-px grid that includes the frame edges: { frame, visible } maxima, the
 * latter over rays that miss the unit sphere.
 */
function denseSkySpeed(camera, w, h) {
    const cam = cameraBasis(camera), frame = frameGeometry(camera, w, h), f = frame.focal;
    const P = cam.position, F = cam.forward, R = cam.right, U = cam.up;
    const eps = 1e-5, c = Math.cos(eps), s = Math.sin(eps);
    const project = (d) => {
        const depth = d.x * F.x + d.y * F.y + d.z * F.z;
        return {
            x: frame.centerX + f * (d.x * R.x + d.y * R.y + d.z * R.z) / depth,
            y: frame.centerY - f * (d.x * U.x + d.y * U.y + d.z * U.z) / depth,
        };
    };
    let frameMax = 0, visibleMax = 0;
    for (let py = 0; py <= h; py += 16) {
        for (let px = 0; px <= w; px += 16) {
            const a = (px - frame.centerX) / f, b = (frame.centerY - py) / f;
            const q = { x: F.x + a * R.x + b * U.x, y: F.y + a * R.y + b * U.y, z: F.z + a * R.z + b * U.z };
            const l = Math.hypot(q.x, q.y, q.z);
            const d = { x: q.x / l, y: q.y / l, z: q.z / l };
            // The direction turned about y by eps.
            const r = { x: c * d.x + s * d.z, y: d.y, z: -s * d.x + c * d.z };
            const p0 = project(d), p1 = project(r);
            const speed = Math.hypot(p1.x - p0.x, p1.y - p0.y) / eps;
            frameMax = Math.max(frameMax, speed);
            const tca = -(P.x * d.x + P.y * d.y + P.z * d.z);
            const m2 = P.x * P.x + P.y * P.y + P.z * P.z - tca * tca;
            if (!(tca > 0 && m2 < 1))
                visibleMax = Math.max(visibleMax, speed);
        }
    }
    return { frame: frameMax, visible: visibleMax };
}

const denseCache = new Map();
function dense(id, w, h, lat = FALLBACK_PLACE.lat) {
    const key = [id, w, h, lat].join(",");
    if (!denseCache.has(key))
        denseCache.set(key, denseSkySpeed(cameraOf(id, lat), w, h));
    return denseCache.get(key);
}

test("skyPxPerRad equals the dense frame maximum and is never below the dense visible maximum", () => {
    for (const id of VIEW_IDS) {
        for (const { w, h } of SIZES) {
            for (const lat of LATITUDES) {
                const S = pacing.skyPxPerRad({ camera: cameraOf(id, lat), pixelWidth: w, pixelHeight: h });
                const d = dense(id, w, h, lat);
                const what = `${id} ${w}×${h} lat ${lat}: S ${S}, dense frame ${d.frame}, visible ${d.visible}`;
                assert.ok(relDiff(S, d.frame) <= 1e-3, what);
                assert.ok(S >= 0.999 * d.visible, what);
            }
        }
    }
});

test("skyPxPerRad scales with the screen size and does not depend on the camera longitude", () => {
    for (const id of VIEW_IDS) {
        const full = pacing.skyPxPerRad({ camera: cameraOf(id), pixelWidth: 3840, pixelHeight: 2160 });
        const half = pacing.skyPxPerRad({ camera: cameraOf(id), pixelWidth: 1920, pixelHeight: 1080 });
        assert.ok(relDiff(half, full / 2) <= 1e-12, `${id}: ${half} vs ${full / 2}`);
        for (const lon of [-170, -55.5, 0, 90, 179.9]) {
            const other = pacing.skyPxPerRad({ camera: cameraOf(id, FALLBACK_PLACE.lat, lon), pixelWidth: 3840, pixelHeight: 2160 });
            assert.ok(relDiff(other, full) <= 1e-12, `${id} at lon ${lon}: ${other} vs ${full}`);
        }
    }
    assert.throws(() => pacing.skyPxPerRad({ camera: cameraOf("wholeEarth"), pixelWidth: 0, pixelHeight: 1080 }), RangeError);
    assert.throws(() => pacing.skyPxPerRad({ camera: Object.assign({}, VIEWS.wholeEarth), pixelWidth: 1920, pixelHeight: 1080 }), TypeError);
    assert.throws(() => pacing.skyPxPerRad({ camera: null, pixelWidth: 1920, pixelHeight: 1080 }), TypeError);
});

// --- Interval and rule --------------------------------------------------------------

function skyArgs(extra) {
    return Object.assign({
        motion: "fixed",
        speed: pacing.DEFAULT_ORBIT_SPEED,
        camera: cameraOf("wholeEarth"),
        pixelWidth: 3840,
        pixelHeight: 2160,
        maxFps: 30,
        maxIntervalMs: 60000,
    }, extra);
}

const clamp = (ms, maxFps, maxIntervalMs) => Math.min(maxIntervalMs, Math.max(1000 / maxFps, ms));

test("skyIntervalMs is the one-pixel interval of the fastest sky point, clamped", () => {
    for (const id of VIEW_IDS) {
        for (const maxFps of [30, 60]) {
            for (const [motion, speed, timeScale] of [["fixed", 0.4, 1], ["orbit", 0.4, 1], ["orbit", -3, 1], ["sun", 0.4, 1], ["fixed", 0.4, -600], ["fixed", 0.4, 30]]) {
                const args = skyArgs({ motion, speed, camera: cameraOf(id), maxFps, timeScale });
                const S = pacing.skyPxPerRad(args);
                const raw = 1000 * 1 / (pacing.skyDegPerSec({ motion, speed }) * DEG * S * Math.abs(timeScale));
                const ms = pacing.skyIntervalMs(args);
                assert.ok(relDiff(ms, clamp(raw, maxFps, 60000)) <= 1e-12, `${id} ${motion} ${speed} ×${timeScale} at ${maxFps} fps: ${ms}`);
            }
        }
    }
    assert.equal(pacing.skyIntervalMs(skyArgs({ timeScale: 0 })), 60000);
    assert.equal(pacing.skyIntervalMs(skyArgs({ motion: "orbit", speed: -pacing.GMST_DEG_PER_SEC })), 60000);
    // A coarser threshold doubles an unclamped interval.
    const one = pacing.skyIntervalMs(skyArgs()), two = pacing.skyIntervalMs(skyArgs({ rule: { darkAbove: 0.01, thresholdPx: 2 } }));
    assert.ok(one > 1000 / 30 && two < 60000);
    assert.ok(relDiff(two, 2 * one) <= 1e-12, `${two} vs ${2 * one}`);
    assert.throws(() => pacing.skyIntervalMs(skyArgs({ maxFps: 0 })), RangeError);
    assert.throws(() => pacing.skyIntervalMs(skyArgs({ timeScale: NaN })), TypeError);
    assert.throws(() => pacing.skyIntervalMs(skyArgs({ rule: { darkAbove: 0.01, thresholdPx: 0 } })), RangeError);
});

function globeMs(args) {
    return pacing.redrawIntervalMs({
        motion: args.motion, speed: args.speed, zoom: args.camera.zoom, pitch: args.camera.pitch,
        pixelWidth: args.pixelWidth, pixelHeight: args.pixelHeight, maxFps: args.maxFps, maxIntervalMs: args.maxIntervalMs,
        timeScale: args.timeScale === undefined ? 1 : args.timeScale,
    });
}

test("redrawIntervalWithSkyMs: the sky counts only while dark > 0.01", () => {
    const args = skyArgs();
    const globe = globeMs(args), skyMs = pacing.skyIntervalMs(args);
    assert.ok(skyMs < globe, "the sky is faster than the globe in this view");
    assert.equal(pacing.redrawIntervalWithSkyMs(Object.assign({ dark: 0 }, args)), globe);
    assert.equal(pacing.redrawIntervalWithSkyMs(Object.assign({ dark: 0.01 }, args)), globe);
    assert.equal(pacing.redrawIntervalWithSkyMs(Object.assign({ dark: 0.0101 }, args)), Math.min(globe, skyMs));
    assert.equal(pacing.redrawIntervalWithSkyMs(Object.assign({ dark: 1 }, args)), Math.min(globe, skyMs));

    const strict = { darkAbove: -Infinity, thresholdPx: 1 }, never = { darkAbove: Infinity, thresholdPx: 1 };
    assert.equal(pacing.redrawIntervalWithSkyMs(Object.assign({ dark: 0, rule: strict }, args)), Math.min(globe, skyMs));
    assert.equal(pacing.redrawIntervalWithSkyMs(Object.assign({ dark: 1, rule: never }, args)), globe);
    assert.equal(pacing.skyEntersPacing(0, strict), true);
    assert.equal(pacing.skyEntersPacing(1, never), false);
    assert.equal(pacing.skyEntersPacing(0.01), false);
    assert.equal(pacing.skyEntersPacing(0.0101), true);

    for (const bad of [NaN, undefined, "1", null, Infinity]) {
        assert.throws(() => pacing.redrawIntervalWithSkyMs(Object.assign({}, args, { dark: bad })), TypeError, String(bad));
        assert.throws(() => pacing.skyEntersPacing(bad), TypeError, String(bad));
    }
    assert.ok(Object.isFrozen(pacing.SKY_PACING));
    assert.equal(pacing.SKY_PACING.darkAbove, 0.01);
    assert.equal(pacing.SKY_PACING.thresholdPx, 1);
});

test("the interval per view, motion mode and orientation by day and while dark", () => {
    const motions = [["fixed", 0.4], ["orbit", 0.4], ["sun", 0.4]];
    for (const id of VIEW_IDS) {
        for (const { w, h } of SIZES) {
            const S = dense(id, w, h).frame;
            for (const [motion, speed] of motions) {
                for (const maxFps of [30, 60]) {
                    const args = skyArgs({ motion, speed, camera: cameraOf(id), pixelWidth: w, pixelHeight: h, maxFps });
                    const globe = globeMs(args);
                    const skyExpected = clamp(1000 / (pacing.skyDegPerSec({ motion, speed }) * DEG * S), maxFps, 60000);
                    const day = pacing.redrawIntervalWithSkyMs(Object.assign({ dark: 0 }, args));
                    const dark = pacing.redrawIntervalWithSkyMs(Object.assign({ dark: 1 }, args));
                    const what = `${id} ${w}×${h} ${motion} ${maxFps} fps`;
                    assert.equal(day, globe, what + " by day");
                    assert.ok(relDiff(dark, Math.min(globe, skyExpected)) <= 1e-3, `${what} while dark: ${dark} vs ${Math.min(globe, skyExpected)}`);
                    if (motion === "sun")
                        assert.equal(dark, day, what + ": the sky never shortens the sun-mode interval");
                }
            }
        }
    }
    // Whole Earth, 3840×2160, fixed, by day: the terminator over a globe of 0.62 · 1080 px.
    const day = pacing.redrawIntervalWithSkyMs(Object.assign({ dark: 0 }, skyArgs()));
    assert.ok(relDiff(day, 1000 / (360 / 86400 * DEG * 0.62 * 1080)) <= 1e-12, `${day}`);
});

// --- The Moon's day term ---------------------------------------------------------------

// The Moon's image speed, derived independently: the Moon's centre (astronomy.mjs) projected with
// camera.mjs at t − 5 s and t + 5 s, each with the camera of its instant; device px per second.
function centralSpeed(cameraAt, t, w, h) {
    const a = projectToScreen(moonPositionEarthFixed(t - 5000), cameraAt(t - 5000), w, h);
    const b = projectToScreen(moonPositionEarthFixed(t + 5000), cameraAt(t + 5000), w, h);
    return Math.hypot(b.x - a.x, b.y - a.y) / 10;
}

// The scheduler's rule for a view: { dark, moon, interval } with the Moon's term from skybodies.mjs
// (only evaluated in a view that is not dark, as RedrawScheduler.qml does).
function withMoon(args, t, cameraAt, nightSky) {
    const dark = sky.exposureAt(args.camera.lat, args.camera.lon, t).dark;
    let moon;
    if (!pacing.skyEntersPacing(dark)) {
        const s = moonImageSpeed({ camera: cameraAt(t), cameraLater: cameraAt(t + pacing.MOON_PACING.stepMs), timeMs: t,
            stepMs: pacing.MOON_PACING.stepMs, pixelWidth: args.pixelWidth, pixelHeight: args.pixelHeight });
        moon = { nightSky: nightSky, inFrame: s.inFrame, visible: s.visible, pxPerSec: s.pxPerSec };
    }
    return { dark: dark, moon: moon, interval: pacing.redrawIntervalWithSkyMs(Object.assign({ dark: dark, moon: moon }, args)) };
}

// The same over the term's step: the chord from t to t + MOON_PACING.stepMs, as the rule defines it.
function chordSpeed(cameraAt, t, w, h) {
    const step = pacing.MOON_PACING.stepMs;
    const a = projectToScreen(moonPositionEarthFixed(t), cameraAt(t), w, h);
    const b = projectToScreen(moonPositionEarthFixed(t + step), cameraAt(t + step), w, h);
    return Math.hypot(b.x - a.x, b.y - a.y) / (step / 1000);
}

const fpm = (ms) => (60000 / ms).toFixed(2);
const fixedAt = (camera) => () => camera;

test("the Moon's day term: Whole Earth by day with the Moon in frame, at both orientations", () => {
    const t = Date.parse("2026-01-06T14:20:00Z");
    const camera = cameraOf("wholeEarth", 0, 0);
    const report = [];
    for (const { w, h } of SIZES) {
        for (const maxFps of [30, 60]) {
            const args = skyArgs({ camera: camera, pixelWidth: w, pixelHeight: h, maxFps: maxFps });
            const r = withMoon(args, t, fixedAt(camera), true);
            assert.equal(r.dark, 0, "by day");
            assert.ok(r.moon.inFrame && r.moon.visible, "the Moon is in frame");
            const expectedSpeed = centralSpeed(fixedAt(camera), t, w, h);
            assert.ok(relDiff(r.moon.pxPerSec, expectedSpeed) <= 0.01, `${r.moon.pxPerSec} vs ${expectedSpeed}`);
            const globe = globeMs(args);
            const expected = Math.min(globe, clamp(1000 / expectedSpeed, maxFps, 60000));
            assert.ok(relDiff(r.interval, expected) <= 0.01, `${w}×${h}: ${r.interval} vs ${expected}`);
            assert.ok(r.interval < globe, "the Moon binds");
            assert.equal(pacing.redrawIntervalWithSkyMs(Object.assign({ dark: 0 }, args)), globe, "without moon: today's interval");
            if (maxFps === 30)
                report.push(`${w}×${h}: ${r.moon.pxPerSec.toFixed(3)} px/s, ${fpm(globe)} → ${fpm(r.interval)} fpm`);
        }
    }
    console.log("pacing: the Moon's day term, Whole Earth over 0° N 0° E at 2026-01-06 14:20 UTC: " + report.join("; "));
});

test("the Moon's day term: Horizon over Prague by day, the globe binds", () => {
    const t = Date.parse("2026-01-01T07:30:00Z");
    for (const { w, h } of SIZES) {
        const camera = cameraOf("horizon");
        const args = skyArgs({ camera: camera, pixelWidth: w, pixelHeight: h });
        const r = withMoon(args, t, fixedAt(camera), true);
        assert.equal(r.dark, 0, "by day");
        assert.ok(r.moon.inFrame && r.moon.visible, `${w}×${h}: the Moon is in frame`);
        assert.equal(r.interval, globeMs(args), "the globe is faster than the Moon");
        console.log(`pacing: Horizon over Prague at 2026-01-01 07:30 UTC, ${w}×${h}: the Moon ${r.moon.pxPerSec.toFixed(3)} px/s, ${fpm(r.interval)} fpm`);
    }
});

test("the Moon's day term: dark views keep the sky's interval", () => {
    const cases = [
        { t: Date.parse("2026-09-06T20:30:00Z"), camera: cameraOf("horizon") },
        { t: Date.parse("2026-05-19T17:00:00Z"), camera: cameraOf("wholeEarth", -33.87, 151.21) },
        { t: Date.parse("2026-01-23T02:45:00Z"), camera: cameraOf("wholeEarth", 0, 0) },
    ];
    for (const c of cases) {
        for (const { w, h } of SIZES) {
            const args = skyArgs({ camera: c.camera, pixelWidth: w, pixelHeight: h });
            const r = withMoon(args, c.t, fixedAt(c.camera), true);
            assert.ok(pacing.skyEntersPacing(r.dark), "dark");
            assert.equal(r.moon, undefined, "the Moon's term is not evaluated in a dark view");
            // Even with the Moon in frame, a dark view's interval is the sky's.
            const moving = { nightSky: true, inFrame: true, visible: true, pxPerSec: 100 };
            assert.equal(pacing.redrawIntervalWithSkyMs(Object.assign({ dark: r.dark, moon: moving }, args)),
                pacing.redrawIntervalWithSkyMs(Object.assign({ dark: r.dark }, args)));
        }
    }
});

test("the Moon's day term: today's interval with the Moon out of frame, behind the Earth or the night sky off", () => {
    const camera = cameraOf("wholeEarth", 0, 0);
    const args = skyArgs({ camera: camera });
    const globe = globeMs(args);
    // Out of frame: 2026-01-06 12:00 UTC.
    const out = withMoon(args, Date.parse("2026-01-06T12:00:00Z"), fixedAt(camera), true);
    assert.equal(out.moon.inFrame, false);
    assert.equal(out.moon.pxPerSec, 0);
    assert.equal(out.interval, globe);
    // In frame by day but the night sky off, or the Moon hidden behind the Earth: no term.
    const t = Date.parse("2026-01-06T14:20:00Z");
    const off = withMoon(args, t, fixedAt(camera), false);
    assert.equal(off.interval, globe, "night sky off");
    const hidden = { nightSky: true, inFrame: true, visible: false, pxPerSec: 100 };
    assert.equal(pacing.redrawIntervalWithSkyMs(Object.assign({ dark: 0, moon: hidden }, args)), globe, "behind the Earth");
    // The skybodies rule for "behind the Earth": Sydney 2026-05-19 17:00 UTC, the Moon in frame but hidden.
    const sydney = cameraOf("wholeEarth", -33.87, 151.21);
    const m = skyMoon({ camera: sydney, width: 3840, height: 2160, timeMs: Date.parse("2026-05-19T17:00:00Z"),
        sunDirection: { x: 1, y: 0, z: 0 } });
    assert.ok(m.inFrame && !m.visible, "the Moon in frame behind the Earth");
});

test("the Moon's day term in the orbit and sun motions", () => {
    const t = Date.parse("2026-01-06T14:20:00Z");
    const base = cameraOf("wholeEarth", 0, 0);
    const orbitAt = (ms) => Object.assign({}, base, { lon: wrap180(0.4 * (ms - t) / 1000) });
    const args = skyArgs({ motion: "orbit", camera: base });
    const r = withMoon(args, t, orbitAt, true);
    assert.ok(r.moon.inFrame && r.moon.visible);
    // The orbiting camera turns the Moon's image along a curve: the 60 s chord is the rule's speed,
    // within 2 % of the instantaneous one.
    const speed = chordSpeed(orbitAt, t, 3840, 2160);
    assert.ok(relDiff(r.moon.pxPerSec, speed) <= 1e-9, `orbit: ${r.moon.pxPerSec} vs ${speed}`);
    assert.ok(relDiff(r.moon.pxPerSec, centralSpeed(orbitAt, t, 3840, 2160)) <= 0.02, "orbit: near the instantaneous speed");
    assert.equal(r.interval, Math.min(globeMs(args), clamp(1000 / r.moon.pxPerSec, 30, 60000)));
    console.log(`pacing: the Moon's term in orbit, Whole Earth 3840×2160: ${r.moon.pxPerSec.toFixed(2)} px/s, globe ${fpm(globeMs(args))} fpm, `
        + `with the Moon ${fpm(r.interval)} fpm`);
    // "sun": the camera follows the sub-solar point 55° west; the Moon's speed counts the camera's motion.
    const sunAt = (ms) => Object.assign({}, base, { lon: wrap180(subsolarOfDate(ms).lon + pacing.DEFAULT_SUN_OFFSET) });
    const sunArgs = skyArgs({ motion: "sun", camera: sunAt(t) });
    const s = withMoon(sunArgs, t, sunAt, true);
    if (s.moon && s.moon.inFrame && s.moon.visible) {
        const expected = chordSpeed(sunAt, t, 3840, 2160);
        assert.ok(relDiff(s.moon.pxPerSec, expected) <= 1e-9, `sun: ${s.moon.pxPerSec} vs ${expected}`);
    }
    console.log(`pacing: the Moon's term in sun motion at 2026-01-06 14:20 UTC: ${s.moon ? (s.moon.inFrame ? s.moon.pxPerSec.toFixed(3) + " px/s" : "out of frame") : "dark"}, `
        + `${fpm(s.interval)} fpm`);
});

test("moonEntersPacing: the gate at dark 0.01, the night sky, in frame and visible", () => {
    const yes = { nightSky: true, inFrame: true, visible: true };
    assert.equal(pacing.moonEntersPacing(Object.assign({ dark: 0.01 }, yes)), true, "0.01 is not dark");
    assert.equal(pacing.moonEntersPacing(Object.assign({ dark: 0.0101 }, yes)), false, "0.0101 is dark");
    assert.equal(pacing.moonEntersPacing(Object.assign({}, yes, { dark: 0, nightSky: false })), false);
    assert.equal(pacing.moonEntersPacing(Object.assign({}, yes, { dark: 0, inFrame: false })), false);
    assert.equal(pacing.moonEntersPacing(Object.assign({}, yes, { dark: 0, visible: false })), false);
    assert.equal(pacing.moonIntervalMs({ moonPxPerSec: 0, maxFps: 30, maxIntervalMs: 60000 }), 60000);
    assert.equal(pacing.moonIntervalMs({ moonPxPerSec: 0.25, maxFps: 30, maxIntervalMs: 60000 }), 4000);
    assert.equal(pacing.moonIntervalMs({ moonPxPerSec: 0.25, maxFps: 30, maxIntervalMs: 60000, timeScale: 40 }), 100);
    assert.equal(pacing.moonIntervalMs({ moonPxPerSec: 1e6, maxFps: 30, maxIntervalMs: 60000 }), 1000 / 30);
    assert.ok(Object.isFrozen(pacing.MOON_PACING));
    assert.equal(pacing.MOON_PACING.thresholdPx, 1);
    assert.equal(pacing.MOON_PACING.stepMs, 60000);
    for (const bad of [NaN, -1, "1", undefined])
        assert.throws(() => pacing.moonIntervalMs({ moonPxPerSec: bad, maxFps: 30, maxIntervalMs: 60000 }), TypeError, String(bad));
    assert.throws(() => pacing.moonEntersPacing({ nightSky: 1, inFrame: true, visible: true, dark: 0 }), TypeError);
    assert.throws(() => pacing.redrawIntervalWithSkyMs(Object.assign({ dark: 0, moon: "yes" }, skyArgs())), TypeError);
});

// --- Purity -------------------------------------------------------------------------

test("no sky pacing function reads the clock", () => {
    const run = () => [
        pacing.skyDegPerSec({ motion: "orbit", speed: 0.4 }),
        pacing.skyEntersPacing(0.5),
        pacing.skyPxPerRad(skyArgs({ camera: cameraOf("sideView") })),
        pacing.skyIntervalMs(skyArgs({ motion: "orbit" })),
        pacing.redrawIntervalWithSkyMs(Object.assign({ dark: 1 }, skyArgs({ camera: cameraOf("closeUp") }))),
        pacing.moonEntersPacing({ nightSky: true, inFrame: true, visible: true, dark: 0 }),
        pacing.moonIntervalMs({ moonPxPerSec: 0.3, maxFps: 30, maxIntervalMs: 60000 }),
        pacing.redrawIntervalWithSkyMs(Object.assign({ dark: 0, moon: { nightSky: true, inFrame: true, visible: true, pxPerSec: 0.3 } }, skyArgs())),
    ];
    const expected = run();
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
    let actual;
    try {
        globalThis.Date = ClocklessDate;
        RealDate.now = ClocklessDate.now;
        actual = run();
    } finally {
        globalThis.Date = RealDate;
        RealDate.now = realNow;
    }
    assert.deepEqual(actual, expected);
});
