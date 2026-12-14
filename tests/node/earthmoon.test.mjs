// SPDX-License-Identifier: MIT
// Checks of package/contents/ui/earthmoon.mjs, the camera of the Earth & Moon view, and of its
// entry into camera.mjs as parameters (paramsFromBasis):
// - both bodies stay fully in frame at every hour of a synodic month and at every minute around
//   two total lunar eclipses, at 3840×2160 and 2160×3840, including full and new Moon;
// - the side direction is defined at full and new Moon and the camera does not swing there;
// - the parameters reproduce the camera (cameraBasis, frameGeometry) and paramsFromBasis inverts
//   cameraBasis for the built-in views;
// - north is up at both orientations;
// - the Moon's orientation chain agrees with astronomy.mjs bodyState;
// - no configuration, no clock read, invalid times throw.
//
// Bounds: each is the measured worst case of this file's report lines rounded outwards (margins
// down to whole pixels, angles up at the printed precision). The modules are deterministic, so a
// bound fails only when the code changes.
import { test } from "node:test";
import assert from "node:assert/strict";

import * as EM from "../../package/contents/ui/earthmoon.mjs";
import * as camera from "../../package/contents/ui/camera.mjs";
import * as astronomy from "../../package/contents/ui/astronomy.mjs";
import { skyMatrix } from "../../package/contents/ui/sky.mjs";
import { moonToEarthFixed } from "../../package/contents/ui/skybodies.mjs";

const DEG = Math.PI / 180;
const MINUTE = 60000, HOUR = 3600000, DAY = 86400000;

// --- Bounds (measured, rounded outwards) ------------------------------------------------

/** Smallest margin between either body's projected disc and the frame's edge, device pixels. */
const MIN_MARGIN_PX = { landscape: 306, portrait: 274 };
/** Largest turn of the camera's look direction among the stars between consecutive minutes around syzygy, degrees. */
const MAX_TURN_PER_MINUTE_DEG = 0.011;
/** Largest angle between the Moon's sub-Earth point from the orientation chain and bodyState, degrees. */
const MAX_SUB_EARTH_DEG = 0.005;

// --- Instants ------------------------------------------------------------------------------

// Greatest eclipse (UT) of the total lunar eclipses of 2025-03-14 and 2025-09-07, and the new and
// full Moons next to them (NASA Eclipse Web Site, F. Espenak: LE2025Mar14T.pdf, LE2025Sep07T.pdf,
// and "Phases of the Moon: 2001 to 2100").
const GREATEST_MAR = Date.UTC(2025, 2, 14, 6, 58, 42);
const GREATEST_SEP = Date.UTC(2025, 8, 7, 18, 11, 43);
const NEW_MAR = Date.UTC(2025, 2, 29, 10, 58);
const NEW_SEP = Date.UTC(2025, 8, 21, 19, 54);
const SYZYGIES = [["full 2025-03-14", GREATEST_MAR], ["new 2025-03-29", NEW_MAR], ["full 2025-09-07", GREATEST_SEP], ["new 2025-09-21", NEW_SEP]];

const ORIENTATIONS = [["landscape", 3840, 2160], ["portrait", 2160, 3840]];

/** The month's hours (−14.8 d … +14.8 d around the March eclipse) and minutes around both eclipses. */
function monthInstants() {
    const out = [];
    for (let t = GREATEST_MAR - 14.8 * DAY; t <= GREATEST_MAR + 14.8 * DAY; t += HOUR)
        out.push(t);
    for (const g of [GREATEST_MAR, GREATEST_SEP])
        for (let t = g - 3 * HOUR; t <= g + 3 * HOUR; t += MINUTE)
            out.push(t);
    return out;
}

// --- Helpers ---------------------------------------------------------------------------------

const sub = (a, b) => ({ x: a.x - b.x, y: a.y - b.y, z: a.z - b.z });
const scale = (a, s) => ({ x: a.x * s, y: a.y * s, z: a.z * s });
const dot = (a, b) => a.x * b.x + a.y * b.y + a.z * b.z;
const len = (a) => Math.hypot(a.x, a.y, a.z);
const unit = (a) => scale(a, 1 / len(a));
const cross = (a, b) => ({ x: a.y * b.z - a.z * b.y, y: a.z * b.x - a.x * b.z, z: a.x * b.y - a.y * b.x });
const angleDeg = (a, b) => Math.atan2(len(cross(a, b)), dot(a, b)) / DEG;
const dist = (a, b) => len(sub(a, b));

/**
 * The projected extent of a sphere for camera parameters: { left, right, top, bottom } in pixels,
 * from the four planes through the eye that touch the sphere (as camera.mjs globeScreenRect
 * computes them, without padding or clamping), and the projected centre.
 */
function sphereExtent(params, centre, radius, width, height) {
    const cam = camera.cameraBasis(params);
    const frame = camera.frameGeometry(params, width, height);
    const c = sub(centre, cam.position);
    const cx = dot(c, cam.right), cy = dot(c, cam.up), cz = dot(c, cam.forward);
    const range = (lateral) => {
        const L = Math.hypot(lateral, cz), m = Math.atan2(lateral, cz), h = Math.asin(radius / L);
        return [Math.tan(m - h), Math.tan(m + h)];
    };
    const hr = range(cx), vr = range(cy), f = frame.focal;
    const p = camera.projectToScreen(centre, params, width, height);
    return {
        left: frame.centerX + hr[0] * f, right: frame.centerX + hr[1] * f,
        top: frame.centerY - vr[1] * f, bottom: frame.centerY - vr[0] * f,
        x: p.x, y: p.y, inFront: cz > radius,
    };
}

function marginOf(e, width, height) {
    return Math.min(e.left, e.top, width - e.right, height - e.bottom);
}

// --- In frame ------------------------------------------------------------------------------

test("both bodies stay fully in frame at every hour of a month and every minute around two eclipses", () => {
    const instants = monthInstants();
    for (const [name, width, height] of ORIENTATIONS) {
        const stats = { margin: Infinity, focal: [Infinity, -Infinity], earth: [Infinity, -Infinity], moon: [Infinity, -Infinity], sep: [Infinity, -Infinity] };
        const widen = (r, v) => { r[0] = Math.min(r[0], v); r[1] = Math.max(r[1], v); };
        for (const t of instants) {
            const params = EM.earthMoonParams(t, width, height);
            const moon = astronomy.moonPositionEarthFixed(t);
            const earth = sphereExtent(params, { x: 0, y: 0, z: 0 }, camera.ATMOSPHERE_RADIUS, width, height);
            const moonDisc = sphereExtent(params, moon, EM.MOON_RADIUS, width, height);
            assert.ok(earth.inFront && moonDisc.inFront, name + " " + new Date(t).toISOString() + ": a body behind the camera");
            const margin = Math.min(marginOf(earth, width, height), marginOf(moonDisc, width, height));
            assert.ok(margin >= MIN_MARGIN_PX[name], name + " " + new Date(t).toISOString() + ": margin " + margin.toFixed(1) + " px");
            const rect = camera.globeScreenRect(params, width, height);
            assert.ok(rect.x > 0 && rect.y > 0 && rect.x + rect.width < width && rect.y + rect.height < height,
                name + " " + new Date(t).toISOString() + ": globeScreenRect is clipped");
            stats.margin = Math.min(stats.margin, margin);
            widen(stats.focal, camera.frameGeometry(params, width, height).focal);
            widen(stats.earth, (earth.right - earth.left) / 2 / camera.ATMOSPHERE_RADIUS);
            widen(stats.moon, (moonDisc.right - moonDisc.left) / 2);
            widen(stats.sep, Math.hypot(earth.x - moonDisc.x, earth.y - moonDisc.y));
        }
        assert.ok(stats.margin > 0);
        const r = (a) => a[0].toFixed(1) + "–" + a[1].toFixed(1);
        console.log("# in frame " + name + " " + width + "×" + height + ": " + instants.length + " instants; smallest margin "
            + stats.margin.toFixed(1) + " px; focal " + r(stats.focal) + " px; Earth radius " + r(stats.earth)
            + " px; Moon radius " + r(stats.moon) + " px; separation " + r(stats.sep) + " px");
    }
});

// --- Full and new Moon ----------------------------------------------------------------------

/** Upstream's side vector: the Sun's direction perpendicular to the Moon's (undefined at syzygy). */
function upstreamSide(t) {
    const s = astronomy.subsolarOfDate(t), S = astronomy.latLonToVec(s.lat, s.lon);
    const m = unit(astronomy.moonPositionEarthFixed(t));
    const side = sub(S, scale(m, dot(S, m)));
    return len(side) < 1e-3 ? { x: 0, y: 1, z: 0 } : unit(side);
}

/** An Earth-fixed direction at the instant in the J2000 sky frame: skyMatrix(t)ᵀ · v. */
function toSky(v, t) {
    const K = skyMatrix(t);
    return { x: K[0] * v.x + K[3] * v.y + K[6] * v.z, y: K[1] * v.x + K[4] * v.y + K[7] * v.z, z: K[2] * v.x + K[5] * v.y + K[8] * v.z };
}

test("the side direction is defined at full and new Moon and the camera does not swing there", () => {
    let worst = 0;
    for (const [name, t0] of SYZYGIES) {
        const side = EM.sideDirection(t0);
        const m = unit(astronomy.moonPositionEarthFixed(t0));
        assert.ok(Number.isFinite(side.x) && Number.isFinite(side.y) && Number.isFinite(side.z), name);
        assert.ok(Math.abs(len(side) - 1) < 1e-12, name + ": side is not unit");
        assert.ok(Math.abs(dot(side, m)) < 1e-12, name + ": side is not perpendicular to the Moon");
        // Directions compared among the stars (J2000 sky frame): the Earth-fixed frame itself turns
        // with the Earth.
        let turn = 0, upstreamTurn = 0;
        for (let t = t0 - HOUR; t < t0 + HOUR; t += MINUTE) {
            const a = EM.earthMoonCamera(t, 3840, 2160), b = EM.earthMoonCamera(t + MINUTE, 3840, 2160);
            turn = Math.max(turn, angleDeg(toSky(a.forward, t), toSky(b.forward, t + MINUTE)));
            upstreamTurn = Math.max(upstreamTurn, angleDeg(toSky(upstreamSide(t), t), toSky(upstreamSide(t + MINUTE), t + MINUTE)));
        }
        worst = Math.max(worst, turn);
        assert.ok(turn <= MAX_TURN_PER_MINUTE_DEG, name + ": the camera turns " + turn + "° per minute");
        console.log("# " + name + ": camera direction turns at most " + turn.toFixed(6) + "° per minute (±1 h); "
            + "upstream's Sun-side vector turns up to " + upstreamTurn.toFixed(3) + "° per minute");
    }
    console.log("# largest turn per minute at syzygy: " + worst.toFixed(6) + "°");
});

// --- Round trip ------------------------------------------------------------------------------

test("the parameters reproduce the camera's basis and focal length", () => {
    const start = Date.UTC(2025, 0, 1), stop = Date.UTC(2030, 11, 31);
    let worstVec = 0, worstFocal = 0;
    for (let i = 0; i < 100; i++) {
        const t = start + (stop - start) * (i + 0.37) / 100;
        for (const [, width, height] of ORIENTATIONS) {
            const cam = EM.earthMoonCamera(t, width, height);
            const params = EM.earthMoonParams(t, width, height);
            const b = camera.cameraBasis(params);
            const d = Math.max(dist(b.position, cam.position) / EM.DISTANCE, dist(b.forward, cam.forward), dist(b.right, cam.right), dist(b.up, cam.up));
            const f = Math.abs(camera.frameGeometry(params, width, height).focal / cam.focal - 1);
            worstVec = Math.max(worstVec, d);
            worstFocal = Math.max(worstFocal, f);
            assert.ok(d < 1e-9 && f < 1e-9, new Date(t).toISOString() + ": basis " + d + ", focal " + f);
            assert.equal(params.shiftX, 0);
            assert.equal(params.shiftY, 0);
        }
    }
    console.log("# round trip, 100 instants 2025–2030 × 2 orientations: basis " + worstVec.toExponential(2) + ", focal " + worstFocal.toExponential(2) + " relative");
});

test("paramsFromBasis inverts cameraBasis for every built-in view at several places", () => {
    const places = [[0, 0], [28, 10], [50.09, 14.4], [-33.9, 151.2], [89.5, -120], [-75, 179.9]];
    let worst = 0;
    for (const id of Object.keys(camera.VIEWS)) {
        for (const [lat, lon] of places) {
            for (const [width, height] of [[1920, 1080], [1080, 1920]]) {
                const params = Object.assign({ lat: lat, lon: lon }, camera.VIEWS[id], { shiftX: 0, shiftY: 0 });
                const b = camera.cameraBasis(params);
                const focal = camera.frameGeometry(params, width, height).focal;
                const back = camera.paramsFromBasis({ position: b.position, forward: b.forward, up: b.up, focal: focal }, width, height);
                const b2 = camera.cameraBasis(back);
                const d = Math.max(dist(b.position, b2.position), dist(b.forward, b2.forward), dist(b.right, b2.right), dist(b.up, b2.up),
                    Math.abs(camera.frameGeometry(back, width, height).focal / focal - 1));
                worst = Math.max(worst, d);
                assert.ok(d < 1e-9, id + " at " + lat + ", " + lon + ": " + d);
                assert.ok(Math.abs(back.lat - lat) < 1e-9 && Math.abs(astronomy.wrap180(back.lon - lon)) < 1e-9, id + ": the place");
                assert.ok(Math.abs(back.fov - params.fov) < 1e-9 && Math.abs(back.zoom / params.zoom - 1) < 1e-9, id + ": zoom and fov");
            }
        }
    }
    console.log("# paramsFromBasis ∘ cameraBasis, every view: largest difference " + worst.toExponential(2));
});

test("paramsFromBasis throws RangeError for the documented invalid bases", () => {
    const good = EM.earthMoonCamera(GREATEST_MAR, 1920, 1080);
    const call = (over, w, h) => camera.paramsFromBasis(Object.assign({}, good, over), w === undefined ? 1920 : w, h === undefined ? 1080 : h);
    assert.doesNotThrow(() => call({}));
    assert.throws(() => call({ position: scale(unit(good.position), 1.003) }), RangeError);
    assert.throws(() => call({ position: { x: 0, y: 160, z: 0 } }), RangeError);
    assert.throws(() => call({ forward: scale(good.forward, 1.001) }), RangeError);
    assert.throws(() => call({ up: unit({ x: good.up.x + 0.01, y: good.up.y, z: good.up.z }) }), RangeError);
    assert.throws(() => call({ position: { x: NaN, y: 0, z: 0 } }), RangeError);
    assert.throws(() => call({ focal: 0 }), RangeError);
    assert.throws(() => call({}, 0, 1080), RangeError);
    assert.throws(() => camera.paramsFromBasis(null, 1920, 1080), RangeError);
});

// --- North up ---------------------------------------------------------------------------------

test("north is up at both orientations: no roll", () => {
    let worstLean = 0;
    for (const t of [GREATEST_MAR, NEW_MAR, Date.UTC(2026, 0, 29, 18), Date.UTC(2027, 6, 4, 3)]) {
        for (const [name, width, height] of ORIENTATIONS) {
            const cam = EM.earthMoonCamera(t, width, height);
            assert.ok(Math.abs(cam.right.y) < 1e-12, name + ": right is not horizontal");
            const params = EM.earthMoonParams(t, width, height);
            const pole = camera.projectToScreen({ x: 0, y: 1, z: 0 }, params, width, height);
            const centre = camera.projectToScreen({ x: 0, y: 0, z: 0 }, params, width, height);
            assert.ok(pole.y < centre.y, name + ": the north pole is not above the Earth's centre");
            // The images of the Earth's axis and of every north-pointing line meet at the vanishing
            // point of the north direction, straight above (or below) the frame's centre: the
            // pole's image lies on the line from the Earth centre's image to that point.
            const frame = camera.frameGeometry(params, width, height);
            const vy = frame.centerY - cam.up.y / cam.forward.y * frame.focal;
            const expectedX = centre.x + (frame.centerX - centre.x) * (pole.y - centre.y) / (vy - centre.y);
            assert.ok(Math.abs(pole.x - expectedX) < 0.01, name + ": the north pole is " + (pole.x - expectedX) + " px off the vertical");
            worstLean = Math.max(worstLean, Math.abs(pole.x - centre.x));
        }
    }
    console.log("# north up: the pole's image lies on the vertical through the vanishing point; perspective lean of the axis up to "
        + worstLean.toFixed(2) + " px");
});

// --- Orientation and phase ----------------------------------------------------------------------

test("the Moon's orientation chain agrees with bodyState's sub-Earth point", () => {
    let worst = 0;
    for (const t of [GREATEST_MAR, GREATEST_SEP, Date.UTC(2026, 0, 29, 18), Date.UTC(2030, 5, 1)]) {
        const R = moonToEarthFixed(t);
        const m = unit(astronomy.moonPositionEarthFixed(t));
        const d = scale(m, -1);
        const b = { x: R[0] * d.x + R[3] * d.y + R[6] * d.z, y: R[1] * d.x + R[4] * d.y + R[7] * d.z, z: R[2] * d.x + R[5] * d.y + R[8] * d.z };
        const e = astronomy.bodyState("moon", t).earth;
        const a = angleDeg(b, astronomy.latLonToVec(e.lat, e.lon));
        worst = Math.max(worst, a);
        assert.ok(a <= MAX_SUB_EARTH_DEG, new Date(t).toISOString() + ": " + a + "°");
    }
    // The chain is the one skyMatrix · bodyToIcrf("moon") states.
    const t = GREATEST_MAR, K = skyMatrix(t), B = astronomy.bodyToIcrf("moon", t), R = moonToEarthFixed(t);
    for (let r = 0; r < 3; r++)
        for (let c = 0; c < 3; c++)
            assert.ok(Math.abs(R[3 * r + c] - (K[3 * r] * B[c] + K[3 * r + 1] * B[3 + c] + K[3 * r + 2] * B[6 + c])) < 1e-12);
    console.log("# sub-Earth point, orientation chain vs bodyState: largest " + worst.toFixed(5) + "°");
});

// --- Independence --------------------------------------------------------------------------------

test("no configuration, no clock read, invalid times throw TypeError", () => {
    const t = Date.UTC(2026, 0, 29, 18);
    const run = () => [EM.earthMoonCamera(t, 3840, 2160), EM.earthMoonParams(t, 2160, 3840), EM.sideDirection(t), EM.eclipticNorth(t),
        EM.earthMoonParams(new Date(t), 0, 0)];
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
    try {
        globalThis.Date = ClocklessDate;
        RealDate.now = ClocklessDate.now;
        assert.deepEqual(run(), expected);
    } finally {
        globalThis.Date = RealDate;
        RealDate.now = realNow;
    }
    for (const bad of [NaN, Infinity, "2025-03-14", null, undefined, new Date(NaN)]) {
        assert.throws(() => EM.earthMoonCamera(bad, 1920, 1080), TypeError);
        assert.throws(() => EM.earthMoonParams(bad, 1920, 1080), TypeError);
    }
    // The size fallback: a 16:9 landscape frame.
    assert.deepEqual(EM.earthMoonParams(t, 0, 0), EM.earthMoonParams(t, EM.FALLBACK_WIDTH, EM.FALLBACK_HEIGHT));
    assert.deepEqual(EM.earthMoonParams(t, NaN, 1080), EM.earthMoonParams(t, EM.FALLBACK_WIDTH, EM.FALLBACK_HEIGHT));
    assert.equal(EM.earthMoonCamera.length, 3);
});
