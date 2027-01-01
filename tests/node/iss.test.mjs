// SPDX-License-Identifier: MIT
// Checks of package/contents/ui/iss.mjs, the station's place, light and cameras:
// - the point under the station against JPL Horizons, and the station's place over the map;
// - velocities against the change of the positions, and the local frame;
// - the Earth's shadow and the globe in front of the station;
// - the marker's place and when it is shown, the path's curve against the propagation and as its
//   shader computes it, the label's side and its place inside the frame;
// - the cameras of ISS Chase and Above the ISS over a day on both screens: the station at one place
//   of the picture, never behind the globe, in ISS Chase the horizon above it;
// - the fallback orbit over 20 years, the age limit of element sets, and which orbit an ISS view flies.
//
// The references are tests/node/fixtures/iss-reference.mjs (tools/iss-reference.mjs). 5 km for the point
// under the station and 9.5 km for the path are accuracy requirements; the other bounds are the measured worst case rounded outwards.
import { test } from "node:test";
import assert from "node:assert/strict";

import * as Iss from "../../package/contents/ui/iss.mjs";
import * as camera from "../../package/contents/ui/camera.mjs";
import { latLonToVec } from "../../package/contents/ui/astronomy.mjs";
import { initOrbit } from "../../package/contents/ui/sgp4.mjs";
import { ELEMENT_SETS, SUB_POINTS } from "./fixtures/iss-reference.mjs";

const DEG = Math.PI / 180, DAY = 86400000, RADIUS_KM = 6378.137;
/** Largest distance of the point under the station from Horizons' point, km. */
const MAX_SUB_POINT_KM = 5;
/**
 * Largest difference of a velocity from the change of the position over a second, relative (measured,
 * rounded outwards). About half is SGP4's own velocity formula, half the rounding of the Julian date
 * in the sidereal time (1 cm of the station's place).
 */
const MAX_VELOCITY_DIFFERENCE = 5e-6;
/** Largest distance of the drawn path from the propagated one, km. */
const MAX_PATH_KM = 9.5;
/** Largest difference of the path's slope from its curve's central difference, relative (measured, rounded outwards). */
const MAX_SLOPE_DIFFERENCE = 1e-9;
/** The fallback orbit's height over 20 years, km (measured, rounded outwards). */
const FALLBACK_HEIGHT_KM = [412, 440];

const LIVE = ELEMENT_SETS[ELEMENT_SETS.length - 1].elements, ORBIT = initOrbit(LIVE);
const SCREENS = [["landscape", 3840, 2160], ["portrait", 2160, 3840]];
const DAY_START = Date.UTC(2026, 11, 23, 5);

const vec = (x, y, z) => ({ x: x, y: y, z: z });
const add = (a, b) => vec(a.x + b.x, a.y + b.y, a.z + b.z);
const sub = (a, b) => vec(a.x - b.x, a.y - b.y, a.z - b.z);
const scale = (a, s) => vec(a.x * s, a.y * s, a.z * s);
const dot = (a, b) => a.x * b.x + a.y * b.y + a.z * b.z;
const cross = (a, b) => vec(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x);
const len = (a) => Math.hypot(a.x, a.y, a.z);
const unit = (a) => scale(a, 1 / len(a));
const angle = (a, b) => Math.atan2(len(cross(a, b)), dot(a, b));
/** Asserts that two vectors differ by at most tolerance. */
const near = (a, b, tolerance, what) => assert.ok(len(sub(a, b)) <= tolerance, what + ": " + JSON.stringify(a) + " and " + JSON.stringify(b));

// --- Position ------------------------------------------------------------------------------

test("the point under the station against JPL Horizons, and the station over the same place of the map", (t) => {
    const orbits = ELEMENT_SETS.map((set) => initOrbit(set.elements));
    let worst = 0;
    for (const [ms, lat, lon, set] of SUB_POINTS) {
        const g = Iss.geodetic(Iss.stationAt(orbits[set], ms).pos), place = latLonToVec(g.lat, g.lon);
        worst = Math.max(worst, angle(place, latLonToVec(lat, lon)) * RADIUS_KM);
        near(Iss.stationShown(orbits[set], ms).pos, scale(place, 1 + g.altKm / RADIUS_KM), 1e-12, "the station shown at " + ms);
    }
    t.diagnostic(`${SUB_POINTS.length} instants, largest distance ${worst.toFixed(3)} km`);
    assert.ok(worst <= MAX_SUB_POINT_KM, worst + " km");
});

test("the geodetic place of known points", () => {
    const polar = 6356.752314245 / RADIUS_KM;
    const places = [
        [vec(1, 0, 0), 0, 0, 0], [vec(0, 0, -1.1), 0, 90, 0.1 * RADIUS_KM], [vec(0, 0, 2), 0, -90, RADIUS_KM],
        [vec(0, polar, 0), 90, null, 0], [vec(0, -polar - 0.1, 0), -90, null, 0.1 * RADIUS_KM],
    ];
    for (const [pos, lat, lon, altKm] of places) {
        const g = Iss.geodetic(pos), what = JSON.stringify(pos);
        assert.ok(Math.abs(g.lat - lat) <= 1e-9 && Math.abs(g.altKm - altKm) <= 1e-6, what + ": " + JSON.stringify(g));
        assert.ok(lon === null ? Number.isFinite(g.lon) : Math.abs(g.lon - lon) <= 1e-12, what + ": " + JSON.stringify(g));
    }
});

test("the geodetic place inverts latitude, longitude and height", () => {
    const e2 = 1 - (6356.752314245 / RADIUS_KM) ** 2;
    for (let lat = -90; lat <= 90; lat += 7.5) {
        for (let lon = -175; lon <= 180; lon += 71) {
            for (const altKm of [0, 420, 2500]) {
                const up = latLonToVec(lat, lon), N = 1 / Math.sqrt(1 - e2 * Math.sin(lat * DEG) ** 2);
                const g = Iss.geodetic(add(vec(up.x * N, up.y * N * (1 - e2), up.z * N), scale(up, altKm / RADIUS_KM)));
                const what = lat + "°, " + lon + "°, " + altKm + " km: " + JSON.stringify(g);
                near(latLonToVec(g.lat, g.lon), up, 1e-11, what);
                assert.ok(Math.abs(g.altKm - altKm) <= 1e-6, what);
            }
        }
    }
});

test("the velocities are the change of the positions, and the local frame follows them", (t) => {
    let worst = 0;
    for (let i = 0; i < 500; ++i) {
        const ms = DAY_START + i * 170000;
        for (const f of [Iss.stationAt, Iss.stationShown]) {
            const s = f(ORBIT, ms), change = sub(f(ORBIT, ms + 500).pos, f(ORBIT, ms - 500).pos);
            worst = Math.max(worst, len(sub(s.vel, change)) / len(change));
            const { up, forward, right } = Iss.localFrame(s);
            for (const [a, b, value] of [[up, up, 1], [forward, forward, 1], [right, right, 1], [up, forward, 0], [forward, right, 0], [right, up, 0]])
                assert.ok(Math.abs(dot(a, b) - value) <= 1e-12);
            near(cross(forward, up), right, 1e-12, "right");
            near(up, unit(s.pos), 1e-12, "up");
            // The ground track's direction: the step of the place on the globe.
            const track = unit(sub(unit(f(ORBIT, ms + 500).pos), unit(f(ORBIT, ms - 500).pos)));
            assert.ok(dot(track, forward) >= 1 - 1e-9, "forward");
        }
    }
    t.diagnostic(`relative difference ${worst.toExponential(2)}`);
    assert.ok(worst <= MAX_VELOCITY_DIFFERENCE, "relative difference " + worst);
});

test("a decayed orbit has no station", () => {
    const orbit = initOrbit(Object.assign({}, LIVE, { bstar: LIVE.bstar * 100 })), late = LIVE.epochMs + 300 * DAY;
    assert.equal(Iss.stationAt(orbit, late), null);
    assert.equal(Iss.stationShown(orbit, late), null);
});

test("a Date is an instant like its milliseconds, and an invalid one throws", () => {
    assert.deepEqual(Iss.stationShown(ORBIT, new Date(DAY_START)), Iss.stationShown(ORBIT, DAY_START));
    assert.deepEqual(Iss.sunDirection(new Date(DAY_START)), Iss.sunDirection(DAY_START));
    for (const time of [NaN, new Date(NaN), undefined, "2026-12-23"]) {
        assert.throws(() => Iss.stationAt(ORBIT, time), TypeError);
        assert.throws(() => Iss.stationShown(ORBIT, time), TypeError);
        assert.throws(() => Iss.sunDirection(time), TypeError);
        assert.throws(() => Iss.usableOrbit(LIVE, time), TypeError);
    }
});

// --- Light and visibility ----------------------------------------------------------------------

test("the Earth's shadow is a cylinder with a soft edge", () => {
    const sun = unit(vec(0.3, -0.4, 0.8)), side = unit(cross(sun, vec(0, 1, 0)));
    const at = (along, distance) => Iss.sunlit(add(scale(sun, along), scale(side, distance)), sun);
    for (const distance of [0, 0.5, 1, 1.07])
        assert.equal(at(0.3, distance), 1, "the day side at " + distance);
    assert.equal(at(-1.07, 0), 0);
    assert.equal(at(-0.5, 0.995), 0);
    assert.equal(at(-0.5, 1.005), 1);
    assert.ok(Math.abs(at(-0.5, 1) - 0.5) <= 1e-9);
    for (let d = 0.995; d < 1.005; d += 0.0001)
        assert.ok(at(-0.5, d + 0.0001) >= at(-0.5, d), "falls at " + d);
});

test("the globe hides what is behind it", () => {
    const eye = vec(5, 0, 0);
    assert.equal(Iss.hiddenByGlobe(eye, vec(1.07, 0, 0)), false, "in front");
    assert.equal(Iss.hiddenByGlobe(eye, vec(-1.07, 0, 0)), true, "behind");
    assert.equal(Iss.hiddenByGlobe(eye, vec(0, 1.07, 0)), false, "over the limb");
    // The line that touches the globe leaves the eye at asin(1 / 5) from its centre.
    for (const [slip, hidden] of [[-0.001, true], [0.001, false]]) {
        const a = Math.asin(1 / 5) + slip;
        assert.equal(Iss.hiddenByGlobe(eye, add(eye, scale(vec(-Math.cos(a), Math.sin(a), 0), 5.5))), hidden, "beside the limb by " + slip);
    }
    assert.equal(Iss.hiddenByGlobe(eye, vec(6, 0, 0)), false, "on the far side of the eye");
});

// --- Marker, label and path ----------------------------------------------------------------------

const PLACE = { lat: 50.09, lon: 14.4 };
const cameraOf = (view, changes) => Object.assign({}, camera.VIEWS[view], PLACE, changes);
const DAY_MARKER = Date.UTC(2026, 11, 23, 9, 46), NIGHT_MARKER = Date.UTC(2026, 11, 23, 4, 57);
const FRAMES = [[960, 540], [540, 960]];

test("the marker stands at the station's place in the picture and is shown in front of the globe", (t) => {
    const cam = cameraOf("wholeEarth");
    for (const ms of [DAY_MARKER, NIGHT_MARKER]) {
        for (const [w, h] of FRAMES) {
            const m = Iss.markerAt(ORBIT, ms, cam, w, h, 1), p = camera.projectToScreen(Iss.stationShown(ORBIT, ms).pos, cam, w, h);
            assert.deepEqual(m, { x: p.x, y: p.y, shown: true });
            t.diagnostic(`${new Date(ms).toISOString()} ${w}×${h}: (${m.x.toFixed(1)}, ${m.y.toFixed(1)})`);
        }
    }
});

test("the marker is not shown behind the globe, although its place lies in the frame", () => {
    const cam = cameraOf("wholeEarth"), eye = camera.cameraBasis(cam).position;
    let hidden = 0, shown = 0;
    for (let ms = DAY_START; ms < DAY_START + DAY / 4; ms += 60000) {
        const pos = Iss.stationShown(ORBIT, ms).pos;
        // Independent of hiddenByGlobe: the nearest point of the line of sight to the Earth's centre.
        const d = sub(pos, eye), along = Math.max(0, Math.min(1, -dot(eye, d) / dot(d, d)));
        const behind = len(add(eye, scale(d, along))) < 1;
        for (const [w, h] of FRAMES) {
            const m = Iss.markerAt(ORBIT, ms, cam, w, h, 1);
            assert.ok(m.x > 0 && m.x < w && m.y > 0 && m.y < h, "in the frame at " + ms);
            assert.equal(m.shown, !behind, "at " + ms);
            m.shown ? ++shown : ++hidden;
        }
    }
    assert.ok(hidden > 0 && shown > 0, hidden + " hidden, " + shown + " shown");
});

test("the marker is shown while its square meets the frame, at one and two pixels a logical pixel", () => {
    // The camera's shift moves the picture without changing what the globe hides: by d px to the right.
    const w = 960, h = 540, base = Iss.markerAt(ORBIT, DAY_MARKER, cameraOf("wholeEarth"), w, h, 1);
    const at = (x, y, pixelScale) => Iss.markerAt(ORBIT, DAY_MARKER,
        cameraOf("wholeEarth", { shiftX: (x - base.x) / (w / 2), shiftY: (base.y - y) / (h / 2) }), w, h, pixelScale);
    for (const pixelScale of [1, 2]) {
        const half = Iss.MARKER_PX / 2 * pixelScale;
        for (const [x, y] of [[w, 200], [0, 200], [300, h], [300, 0]]) {
            const outX = x === w ? 1 : x === 0 ? -1 : 0, outY = y === h ? 1 : y === 0 ? -1 : 0;
            for (const [out, shown] of [[0, true], [half - 0.01, true], [half + 0.01, false]]) {
                const m = at(x + outX * out, y + outY * out, pixelScale);
                assert.ok(Math.abs(m.x - x - outX * out) <= 1e-6 && Math.abs(m.y - y - outY * out) <= 1e-6, "moved to its place");
                assert.equal(m.shown, shown, `${out} px beyond (${x}, ${y}) at ${pixelScale}`);
            }
        }
    }
});

test("a station behind the camera has no marker", () => {
    // Horizon looks along the ground: the station over the place's far side of the camera is behind it.
    const cam = cameraOf("horizon"), basis = camera.cameraBasis(cam);
    let behind = 0;
    for (let ms = DAY_START; ms < DAY_START + DAY / 4; ms += 30000) {
        if (dot(sub(Iss.stationShown(ORBIT, ms).pos, basis.position), basis.forward) > 0)
            continue;
        ++behind;
        assert.deepEqual(Iss.markerAt(ORBIT, ms, cam, 960, 540, 1), { x: 0, y: 0, shown: false });
    }
    assert.ok(behind > 0);
});

test("a decayed orbit has no marker and no path", () => {
    const orbit = initOrbit(Object.assign({}, LIVE, { bstar: LIVE.bstar * 100 })), late = LIVE.epochMs + 300 * DAY;
    assert.equal(Iss.markerAt(orbit, late, cameraOf("wholeEarth"), 960, 540, 1).shown, false);
    assert.equal(Iss.pathPoints(orbit, late), null);
});

/**
 * The path's curve at s (0 to 1): Catmull-Rom through four points p (iss.mjs pathPoints), put back on the
 * radius between the middle two.
 */
function pathCurve(p, s) {
    const x = s * (Iss.PATH_POINTS - 3) + 1, i = Math.min(Math.floor(x), Iss.PATH_POINTS - 3), u = x - i;
    const [a, b, c, d] = [i - 1, i, i + 1, i + 2].map((k) => vec(p[3 * k], p[3 * k + 1], p[3 * k + 2]));
    const f = (k) => b[k] + 0.5 * u * (c[k] - a[k] + u * (2 * a[k] - 5 * b[k] + 4 * c[k] - d[k] + u * (3 * (b[k] - c[k]) + d[k] - a[k])));
    return scale(unit(vec(f("x"), f("y"), f("z"))), len(b) * (1 - u) + len(c) * u);
}

/**
 * The same curve and its change with x = s · (PATH_POINTS − 3) + 1, { at, slope }, as shaders/isspath.vert
 * computes them: the matrices of iss.mjs pathMatrices times the weights of their columns.
 */
function weightedCurve(matrices, s) {
    const x = s * (Iss.PATH_POINTS - 3) + 1, q = [0, 0, 0, 0], dq = [0, 0, 0, 0];
    matrices.forEach((m, n) => {
        for (let c = 0; c < 4; ++c) {
            const v = x - (4 * n + c), u = Math.abs(v), near = u < 1, rest = Math.max(2 - u, 0);
            const w = near ? 1 + u * u * (1.5 * u - 2.5) : 0.5 * (1 - u) * rest * rest;
            const dw = Math.sign(v) * (near ? u * (4.5 * u - 5) : rest * (1.5 * u - 2));
            for (let row = 0; row < 3; ++row) {
                q[row] += m[4 * row + c] * w;
                dq[row] += m[4 * row + c] * dw;
            }
            q[3] += near ? m[12 + c] * (1 - u) : 0;
            dq[3] -= near ? m[12 + c] * Math.sign(v) : 0;
        }
    });
    const p = vec(q[0], q[1], q[2]), dp = vec(dq[0], dq[1], dq[2]), up = unit(p);
    return { at: scale(up, q[3]), slope: add(scale(up, dq[3]), scale(sub(dp, scale(up, dot(up, dp))), q[3] / len(p))) };
}

test("the path's curve follows the propagation from 45 minutes back to 95 minutes ahead", (t) => {
    let worst = 0;
    for (let k = 0; k < 40; ++k) {
        const start = DAY_START + k * DAY / 40, points = Iss.pathPoints(ORBIT, start);
        assert.equal(points.length, 96);
        for (let i = 0; i < 420; ++i) {
            const s = i / 419, at = start + (-45 + s * 140) * 60000;
            worst = Math.max(worst, len(sub(pathCurve(points, s), Iss.stationShown(ORBIT, at).pos)) * RADIUS_KM);
        }
    }
    t.diagnostic(`largest distance from the propagated path ${worst.toFixed(2)} km`);
    assert.ok(worst <= MAX_PATH_KM, worst + " km");
    assert.deepEqual(Iss.pathPoints(ORBIT, new Date(DAY_START)), Iss.pathPoints(ORBIT, DAY_START));
});

test("the path's matrices hold the points and their radii, and their weighted sum is the path's curve", (t) => {
    const parts = Iss.PATH_POINTS - 3, pieces = 420, step = 1e-5;
    let worst = 0, worstSlope = 0;
    for (let k = 0; k < 10; ++k) {
        const points = Iss.pathPoints(ORBIT, DAY_START + k * DAY / 10), matrices = Iss.pathMatrices(points);
        assert.deepEqual(matrices.map((m) => m.length), new Array(8).fill(16));
        for (let i = 0; i < Iss.PATH_POINTS; ++i) {
            const [x, y, z] = points.slice(3 * i, 3 * i + 3), m = matrices[Math.floor(i / 4)], c = i % 4;
            assert.deepEqual([m[c], m[4 + c], m[8 + c], m[12 + c]], [x, y, z, Math.hypot(x, y, z)], "point " + i);
        }
        // The places of the mesh's vertices, both ends among them, and the points.
        for (let i = 0; i <= pieces; ++i)
            worst = Math.max(worst, len(sub(weightedCurve(matrices, i / pieces).at, pathCurve(points, i / pieces))));
        for (let i = 0; i <= parts; ++i)
            worst = Math.max(worst, len(sub(weightedCurve(matrices, i / parts).at, pathCurve(points, i / parts))));
        // Without the two ends: they are points, where the radius has a corner. No other vertex is one.
        for (let i = 1; i < pieces; ++i) {
            const s = i / pieces, ahead = pathCurve(points, s + step / parts), behind = pathCurve(points, s - step / parts);
            const difference = scale(sub(ahead, behind), 1 / (2 * step)), slope = weightedCurve(matrices, s).slope;
            worstSlope = Math.max(worstSlope, len(sub(slope, difference)) / len(difference));
        }
    }
    t.diagnostic(`largest difference of the curve ${worst.toExponential(1)} Earth radii, of its slope ${worstSlope.toExponential(1)} of it`);
    assert.ok(worst <= 1e-9, worst + " Earth radii");
    assert.ok(worstSlope <= MAX_SLOPE_DIFFERENCE, worstSlope + " of the slope");
});

test("the label stands right of the marker, left of it near the right edge, and inside vertically", () => {
    for (const s of [1, 2]) {
        const w = 960 * s, h = 540 * s, lw = 24 * s, lh = 14 * s;
        const place = (x, y, width) => Iss.labelPlace({ x: x * s, y: y * s }, width === undefined ? lw : width, lh, w, h, s);
        assert.deepEqual(place(300, 200), { x: 311 * s, y: 193 * s, flipped: false });
        assert.deepEqual(place(930, 200), { x: 895 * s, y: 193 * s, flipped: true });
        // At 900 the text may be 960 − 4 − 911 = 45 logical px wide.
        assert.deepEqual(place(900, 200, 45 * s), { x: 911 * s, y: 193 * s, flipped: false });
        assert.deepEqual(place(900, 200, 45 * s + 0.01), { x: 889 * s - 45 * s - 0.01, y: 193 * s, flipped: true });
        assert.equal(place(300, 3).y, 0);
        assert.equal(place(300, -5).y, 0);
        assert.equal(place(300, 538).y, h - lh);
        assert.equal(place(300, 545).y, h - lh);
    }
});

// --- The cameras -----------------------------------------------------------------------------------

/** The camera of a view as docs/decisions.md "ISS" has it, in the Earth-fixed frame. */
function decidedCamera(view, station) {
    const up = unit(station.pos), forward = unit(sub(station.vel, scale(up, dot(station.vel, up)))), right = cross(forward, up);
    const place = (back, high, side) => add(station.pos, scale(add(add(scale(forward, -back), scale(up, high)), scale(right, side)), 1 / RADIUS_KM));
    const position = view === "issChase" ? place(1150, 900, 160) : place(300, 2500, 0);
    const look = view === "issChase"
        ? unit(add(add(unit(sub(station.pos, position)), scale(forward, 0.32)), scale(up, 0.1)))
        : unit(add(scale(up, -1), scale(forward, 0.12)));
    const hint = view === "issChase" ? up : forward;
    return { position: position, forward: look, up: unit(sub(hint, scale(look, dot(hint, look)))), fov: view === "issChase" ? 50 : 40 };
}

/** Where the station stands in the picture, px (measured, to 0.1 px). */
const STATION_PLACE = {
    issChase: { landscape: [1845.2, 1613.8], portrait: [1005.2, 2453.8] },
    issAbove: { landscape: [1920, 1080], portrait: [1080, 1920] },
};
/** The top of the globe in ISS Chase over the day, px from the top (measured, rounded outwards). */
const HORIZON = { landscape: [1137, 1151], portrait: [1977, 1991] };

for (const view of ["issChase", "issAbove"]) {
    for (const [screen, width, height] of SCREENS) {
        test(`${view}, ${screen}: the station stands still in the picture for a day`, (t) => {
            let worst = 0, basis = 0;
            const horizon = [Infinity, -Infinity], place = STATION_PLACE[view][screen];
            for (let ms = DAY_START; ms < DAY_START + DAY; ms += 30000) {
                const station = Iss.stationShown(ORBIT, ms), params = Iss.issViewParams(view, station, width, height);
                const wanted = decidedCamera(view, station), cam = camera.cameraBasis(params);
                basis = Math.max(basis, len(sub(cam.position, wanted.position)), len(sub(cam.forward, wanted.forward)), len(sub(cam.up, wanted.up)));
                assert.ok(Math.abs(params.fov - wanted.fov) <= 1e-9 && params.shiftX === 0 && params.shiftY === 0);
                const p = camera.projectToScreen(station.pos, params, width, height);
                assert.ok(p.inFront);
                worst = Math.max(worst, Math.abs(p.x - place[0]), Math.abs(p.y - place[1]));
                assert.equal(Iss.hiddenByGlobe(cam.position, station.pos), false);
                const top = camera.globeScreenRect(params, width, height, 1).y;
                horizon[0] = Math.min(horizon[0], top);
                horizon[1] = Math.max(horizon[1], top);
            }
            t.diagnostic(`station within ${worst.toFixed(2)} px of (${place.join(", ")}), top of the globe at ${horizon.join(" to ")} px, basis within ${basis.toExponential(1)}`);
            assert.ok(worst <= 0.1, "the station moves by " + worst + " px");
            assert.ok(basis <= 1e-9, "the basis differs by " + basis);
            if (view === "issChase") {
                assert.ok(horizon[0] >= HORIZON[screen][0] && horizon[1] <= HORIZON[screen][1], "horizon " + horizon);
                assert.ok(horizon[0] > 0 && horizon[1] < place[1]);
            }
        });
    }
}

test("an unknown frame size stands for 1920 × 1080", () => {
    const station = Iss.stationShown(ORBIT, DAY_START);
    for (const view of ["issChase", "issAbove"]) {
        const expected = Iss.issViewParams(view, station, 1920, 1080);
        for (const [w, h] of [[0, 0], [1080, 0], [-1, 1920], [NaN, 1080], [undefined, undefined], [Infinity, 1080]])
            assert.deepEqual(Iss.issViewParams(view, station, w, h), expected);
    }
});

test("an unknown view throws", () => {
    const station = Iss.stationShown(ORBIT, DAY_START);
    for (const view of ["wholeEarth", "", undefined, "toString"])
        assert.throws(() => Iss.issViewParams(view, station, 3840, 2160), RangeError);
});

// --- Which orbit ------------------------------------------------------------------------------------

test("the fallback orbit stays at the station's height for 20 years, and both views can fly it", (t) => {
    assert.equal(Iss.FALLBACK_ELEMENTS.bstar, 0);
    // Steps of 97.3 min: over the years they meet every part of the 92.9 min revolution.
    const step = 97.3 * 60000, end = Iss.FALLBACK_ELEMENTS.epochMs + 20 * 365.25 * DAY, height = [Infinity, -Infinity];
    let n = 0;
    for (let ms = Iss.FALLBACK_ELEMENTS.epochMs; ms <= end; ms += step, ++n) {
        const { altKm } = Iss.geodetic(Iss.stationAt(Iss.FALLBACK_ORBIT, ms).pos);
        height[0] = Math.min(height[0], altKm);
        height[1] = Math.max(height[1], altKm);
        if (n % 50 === 0) {
            for (const view of ["issChase", "issAbove"])
                assert.ok(Object.values(Iss.issViewParams(view, Iss.stationShown(Iss.FALLBACK_ORBIT, ms), 3840, 2160)).every(Number.isFinite));
        }
    }
    t.diagnostic(`${n} instants, ${height.map((x) => x.toFixed(1)).join(" to ")} km high`);
    assert.ok(height[0] >= FALLBACK_HEIGHT_KM[0] && height[1] <= FALLBACK_HEIGHT_KM[1], height.join(" to "));
});

test("an element set is usable up to 14 days from its epoch, before and after", () => {
    const epochMs = Date.UTC(2026, 11, 22, 13), elements = Object.assign({}, LIVE, { epochMs: epochMs });
    for (const now of [epochMs, epochMs + 14 * DAY, epochMs - 14 * DAY, new Date(epochMs + DAY)])
        assert.deepEqual(Iss.usableOrbit(elements, now), initOrbit(elements));
    assert.equal(Iss.usableOrbit(elements, epochMs + 14 * DAY + 1), null);
    assert.equal(Iss.usableOrbit(elements, epochMs - 14 * DAY - 1), null);
});

test("what is not an element set of a near-Earth orbit is not usable", () => {
    const incomplete = Object.assign({}, LIVE);
    delete incomplete.argp;
    for (const elements of [null, undefined, 25544, "25544", {}, incomplete, Object.assign({}, LIVE, { n: 2 }), Object.assign({}, LIVE, { epochMs: NaN }), Object.assign({}, LIVE, { epochMs: 1n })])
        assert.equal(Iss.usableOrbit(elements, LIVE.epochMs), null);
});

test("element sets are the same when their values are", () => {
    assert.equal(Iss.sameElements(LIVE, Object.assign({}, LIVE)), true);
    assert.equal(Iss.sameElements(null, null), true);
    assert.equal(Iss.sameElements(LIVE, null), false);
    assert.equal(Iss.sameElements(null, LIVE), false);
    for (const key of Object.keys(Iss.FALLBACK_ELEMENTS))
        assert.equal(Iss.sameElements(LIVE, Object.assign({}, LIVE, { [key]: LIVE[key] + 1 })), false, key);
});

test("an ISS view flies the live orbit while it has a position, else the fallback orbit once it gives up", () => {
    const live = initOrbit(LIVE), decays = initOrbit(Object.assign({}, LIVE, { bstar: LIVE.bstar * 100 }));
    const late = LIVE.epochMs + 300 * DAY;
    assert.notEqual(Iss.stationAt(decays, LIVE.epochMs), null);
    assert.equal(Iss.stationAt(decays, late), null);
    for (const giveUp of [false, true]) {
        const flown = Iss.viewOrbit(live, giveUp, LIVE.epochMs);
        assert.equal(flown.orbit, live, "the same object");
        assert.equal(flown.live, true);
        assert.equal(Iss.viewOrbit(decays, giveUp, LIVE.epochMs).live, true);
    }
    for (const [orbit, time] of [[null, LIVE.epochMs], [decays, late]]) {
        assert.equal(Iss.viewOrbit(orbit, false, time), null, "wait");
        const flown = Iss.viewOrbit(orbit, true, time);
        assert.equal(flown.orbit, Iss.FALLBACK_ORBIT);
        assert.equal(flown.live, false);
    }
});
