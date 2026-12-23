// SPDX-License-Identifier: MIT
// Checks of package/contents/ui/camera.mjs: the built-in views, agreement with an
// independent port of upstream's camera on landscape frames, the portrait rule, the
// definitions of zoom, fov and frame shift, the globe's screen bounds and the shader
// uniforms.
import { test } from "node:test";
import assert from "node:assert/strict";

import * as camera from "../../package/contents/ui/camera.mjs";
import { latLonToVec } from "../../package/contents/ui/astronomy.mjs";

const DEG = Math.PI / 180;

// --- Helpers ------------------------------------------------------------------------

/** Deterministic pseudo-random numbers in [0, 1) (mulberry32). */
function random(seed) {
    let a = seed >>> 0;
    return () => {
        a = (a + 0x6d2b79f5) >>> 0;
        let t = a;
        t = Math.imul(t ^ (t >>> 15), t | 1);
        t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
        return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    };
}

const vadd = (a, b) => ({ x: a.x + b.x, y: a.y + b.y, z: a.z + b.z });
const vsub = (a, b) => ({ x: a.x - b.x, y: a.y - b.y, z: a.z - b.z });
const vscale = (a, s) => ({ x: a.x * s, y: a.y * s, z: a.z * s });
const vdot = (a, b) => a.x * b.x + a.y * b.y + a.z * b.z;
const vlen = (a) => Math.hypot(a.x, a.y, a.z);
const vcross = (a, b) => ({ x: a.y * b.z - a.z * b.y, y: a.z * b.x - a.x * b.z, z: a.x * b.y - a.y * b.x });
const vnorm = (a) => vscale(a, 1 / vlen(a));

/** Points evenly spread over a sphere of the given radius (Fibonacci lattice). */
function spherePoints(count, radius) {
    const points = [];
    const golden = Math.PI * (3 - Math.sqrt(5));
    for (let i = 0; i < count; i++) {
        const y = 1 - (2 * (i + 0.5)) / count;
        const r = Math.sqrt(1 - y * y);
        points.push({ x: Math.cos(golden * i) * r * radius, y: y * radius, z: Math.sin(golden * i) * r * radius });
    }
    return points;
}

/** Points on the silhouette (limb) of the unit sphere seen from the camera at position. */
function silhouettePoints(position, count) {
    const d = vlen(position);
    const n = vscale(position, 1 / d);
    const helper = Math.abs(n.y) < 0.9 ? { x: 0, y: 1, z: 0 } : { x: 1, y: 0, z: 0 };
    const u = vnorm(vcross(n, helper));
    const v = vcross(n, u);
    const along = 1 / d, across = Math.sqrt(1 - along * along);
    const points = [];
    for (let i = 0; i < count; i++) {
        const angle = (2 * Math.PI * i) / count;
        const t = vadd(vscale(u, Math.cos(angle)), vscale(v, Math.sin(angle)));
        points.push(vadd(vscale(n, along), vscale(t, across)));
    }
    return points;
}

const paramsOf = (view, lat, lon, overrides = {}) => ({ ...camera.viewPreset(view), lat, lon, ...overrides });

const LANDSCAPE_SIZES = [
    [1920, 1080],
    [320, 180],
    [1600, 1200],
    [2560, 1080],
    [1000, 1000],
];
const PORTRAIT_SIZES = [
    [180, 320],
    [1080, 1920],
    [1200, 1600],
    [1080, 2560],
];
const ALL_SIZES = [...LANDSCAPE_SIZES, ...PORTRAIT_SIZES];
const VIEW_IDS = ["wholeEarth", "closeUp", "horizon", "sideView", "sideViewMirrored", "farOut"];

const PLACES = [];
for (const lat of [-89.9, -60, -28, 0, 28, 60, 89.9])
    for (const lon of [-180, -120, -45, 0, 10, 90, 180])
        PLACES.push([lat, lon]);

/** Camera parameter sets: every view at a few places plus custom cameras. */
function cameraCases() {
    const cases = [];
    for (const view of VIEW_IDS)
        for (const [lat, lon] of [[28, 10], [-89.9, 180], [89.9, -180], [0, -120], [60, 45]])
            cases.push(paramsOf(view, lat, lon));
    cases.push({ lat: 50, lon: -120, zoom: 0.9, pitch: 10, heading: 30, tilt: -15, fov: 40, shiftX: 0.2, shiftY: 0.1 });
    cases.push({ lat: -33, lon: 151, zoom: 1.6, pitch: 45, heading: -70, tilt: 25, fov: 35, shiftX: -0.3, shiftY: 0.25 });
    cases.push({ lat: 10, lon: 179, zoom: 3, pitch: 80, heading: 120, tilt: 5, fov: 60, shiftX: 0.1, shiftY: -0.4 });
    cases.push({ lat: 89.9, lon: 0, zoom: 0.45, pitch: 0, heading: 0, tilt: 0, fov: 20, shiftX: -0.6, shiftY: 0.3 });
    return cases;
}

// --- Independent port of upstream's camera (oracle) ---------------------------------
// updateCamera from Earth Now web/index.html (Earth case, smoothing removed), with the
// three.js r160 pieces it relies on: Vector3.applyAxisAngle, Object3D.lookAt (via
// Matrix4.lookAt), PerspectiveCamera.updateProjectionMatrix (vertical fov) and
// setViewOffset(W, H, −x·W/2, y·H/2, W, H). Projection to window pixels follows WebGL's
// viewport transform.

function upstreamLatLonToVec(lat, lon) {
    const la = lat * DEG, lo = lon * DEG;
    return [Math.cos(la) * Math.cos(lo), Math.sin(la), -Math.cos(la) * Math.sin(lo)];
}

function threeApplyAxisAngle(v, axis, angle) {
    const half = angle / 2, s = Math.sin(half);
    const qx = axis[0] * s, qy = axis[1] * s, qz = axis[2] * s, qw = Math.cos(half);
    const [vx, vy, vz] = v;
    const tx = 2 * (qy * vz - qz * vy);
    const ty = 2 * (qz * vx - qx * vz);
    const tz = 2 * (qx * vy - qy * vx);
    return [vx + qw * tx + qy * tz - qz * ty, vy + qw * ty + qz * tx - qx * tz, vz + qw * tz + qx * ty - qy * tx];
}

function upstreamCamera(cam, W, H) {
    const halfFov = (cam.fov * DEG) / 2;
    const dist = Math.max(1.004, 1 / Math.sin(Math.atan(cam.zoom * Math.tan(halfFov))));
    const n = upstreamLatLonToVec(Math.max(-89.9, Math.min(89.9, cam.lat)), cam.lon);
    let north = [0 - n[0] * n[1], 1 - n[1] * n[1], 0 - n[2] * n[1]];
    const nl = Math.hypot(...north);
    north = north.map((c) => c / nl);
    const east = [
        north[1] * n[2] - north[2] * n[1],
        north[2] * n[0] - north[0] * n[2],
        north[0] * n[1] - north[1] * n[0],
    ];
    const h = cam.heading * DEG, p = cam.pitch * DEG;
    const fwd = [0, 1, 2].map((i) => north[i] * Math.cos(h) + east[i] * Math.sin(h));
    const dir = [0, 1, 2].map((i) => n[i] * -Math.cos(p) + fwd[i] * Math.sin(p));
    let up = [0, 1, 2].map((i) => n[i] * Math.sin(p) + fwd[i] * Math.cos(p));
    up = threeApplyAxisAngle(up, dir, cam.tilt * DEG);
    const position = n.map((c) => c * dist);
    const target = position.map((c, i) => c + dir[i]);

    // Matrix4.lookAt(eye = position, target, up): columns x, y, z of the camera's rotation.
    let z = position.map((c, i) => c - target[i]);
    const zl = Math.hypot(...z);
    z = z.map((c) => c / zl);
    let x = [up[1] * z[2] - up[2] * z[1], up[2] * z[0] - up[0] * z[2], up[0] * z[1] - up[1] * z[0]];
    const xl = Math.hypot(...x);
    x = x.map((c) => c / xl);
    const y = [z[1] * x[2] - z[2] * x[1], z[2] * x[0] - z[0] * x[2], z[0] * x[1] - z[1] * x[0]];

    // PerspectiveCamera.updateProjectionMatrix with setViewOffset; near 0.1, camera zoom 1.
    const near = 0.1;
    let top = near * Math.tan(DEG * 0.5 * cam.fov);
    let height = 2 * top;
    let width = (W / H) * height;
    let left = -0.5 * width;
    const offsetX = (-cam.x * W) / 2, offsetY = (cam.y * H) / 2;
    left += (offsetX * width) / W;
    top -= (offsetY * height) / H;
    width *= W / W;
    height *= H / H;
    const right = left + width, bottom = top - height;
    const proj = {
        x: (2 * near) / (right - left),
        a: (right + left) / (right - left),
        y: (2 * near) / (top - bottom),
        b: (top + bottom) / (top - bottom),
    };
    return { position, x, y, z, proj };
}

/** Window pixel (origin top-left) of an Earth-fixed point under upstream's camera. */
function upstreamProject(point, cam, W, H) {
    const c = upstreamCamera(cam, W, H);
    const v = [point.x - c.position[0], point.y - c.position[1], point.z - c.position[2]];
    const cx = v[0] * c.x[0] + v[1] * c.x[1] + v[2] * c.x[2];
    const cy = v[0] * c.y[0] + v[1] * c.y[1] + v[2] * c.y[2];
    const cz = v[0] * c.z[0] + v[1] * c.z[1] + v[2] * c.z[2];
    const ndcX = (c.proj.x * cx + c.proj.a * cz) / -cz;
    const ndcY = (c.proj.y * cy + c.proj.b * cz) / -cz;
    return { x: ((ndcX + 1) / 2) * W, y: ((1 - ndcY) / 2) * H, inFront: cz < 0 };
}

/** Upstream's parameter names: the frame shift is x/y there. */
const upstreamParams = (p) => ({ ...p, x: p.shiftX, y: p.shiftY });

/** Random Earth-fixed points in front of the camera, at varying distances from the Earth. */
function pointsInFront(params, count, rand) {
    const basis = camera.cameraBasis(params);
    const points = [];
    while (points.length < count) {
        const p = { x: rand() * 4 - 2, y: rand() * 4 - 2, z: rand() * 4 - 2 };
        if (vdot(vsub(p, basis.position), basis.forward) > 0.05)
            points.push(p);
    }
    return points;
}

function landscapeAgreementCases() {
    const cases = [];
    for (const view of VIEW_IDS)
        for (const [lat, lon] of PLACES)
            cases.push(paramsOf(view, lat, lon));
    for (const pitch of [45, 75, 85])
        cases.push(paramsOf("wholeEarth", 35, -70, { pitch, zoom: 2.5 }));
    cases.push(...cameraCases());
    return cases;
}

// --- Views --------------------------------------------------------------------------

test("the built-in views equal upstream's ViewPreset.builtins and mirrored rule", () => {
    assert.deepEqual(camera.VIEWS.wholeEarth, { zoom: 0.62, pitch: 0, heading: 0, tilt: 18, fov: 30, shiftX: 0, shiftY: 0 });
    assert.deepEqual(camera.VIEWS.closeUp, { zoom: 2.2, pitch: 20, heading: 0, tilt: 0, fov: 30, shiftX: 0, shiftY: -0.35 });
    assert.deepEqual(camera.VIEWS.horizon, { zoom: 4.2, pitch: 66, heading: 0, tilt: 0, fov: 50, shiftX: 0, shiftY: 0 });
    assert.deepEqual(camera.VIEWS.sideView, { zoom: 1.25, pitch: 0, heading: 0, tilt: 20, fov: 30, shiftX: 0.55, shiftY: 0 });
    assert.deepEqual(camera.VIEWS.sideViewMirrored, { zoom: 1.25, pitch: 0, heading: 0, tilt: -20, fov: 30, shiftX: -0.55, shiftY: 0 });
    assert.deepEqual(camera.VIEWS.farOut, { zoom: 0.3, pitch: 0, heading: 0, tilt: 18, fov: 30, shiftX: 0, shiftY: 0 });
    assert.deepEqual(Object.keys(camera.VIEWS).sort(), [...VIEW_IDS].sort());
    assert.ok(Object.isFrozen(camera.VIEWS) && Object.isFrozen(camera.VIEWS.sideView));
});

test("viewPreset returns the named view and falls back to wholeEarth", () => {
    for (const id of VIEW_IDS)
        assert.equal(camera.viewPreset(id), camera.VIEWS[id]);
    for (const id of ["", "unknown", "toString", "__proto__", undefined])
        assert.equal(camera.viewPreset(id), camera.VIEWS.wholeEarth);
});

test("the Earth & Moon view has an id but no preset: its camera comes from earthmoon.mjs", () => {
    assert.equal(camera.EARTH_MOON_VIEW, "earthMoon");
    assert.ok(!Object.prototype.hasOwnProperty.call(camera.VIEWS, camera.EARTH_MOON_VIEW));
    assert.equal(camera.viewPreset(camera.EARTH_MOON_VIEW), camera.VIEWS.wholeEarth);
});

test("the ISS views have ids but no preset, and three views place their own camera", () => {
    assert.deepEqual(camera.ISS_VIEW_IDS, ["issChase", "issAbove"]);
    assert.ok(Object.isFrozen(camera.ISS_VIEW_IDS));
    for (const id of camera.ISS_VIEW_IDS) {
        assert.ok(!Object.prototype.hasOwnProperty.call(camera.VIEWS, id));
        assert.equal(camera.viewPreset(id), camera.VIEWS.wholeEarth);
    }
    for (const id of ["earthMoon", "issChase", "issAbove"])
        assert.equal(camera.placesOwnCamera(id), true, id);
    for (const id of [...VIEW_IDS, "", "unknown", "toString", "__proto__", "length", null, undefined, 0, 1, NaN, ["issChase"], {}])
        assert.equal(camera.placesOwnCamera(id), false, String(id));
});

test("paramsFromBasis inverts cameraBasis and frameGeometry, and rejects invalid bases", () => {
    for (const params of [paramsOf("closeUp", 50, 14), paramsOf("horizon", -20, 170, { heading: 135, tilt: -7 }),
        paramsOf("wholeEarth", 0, 0), paramsOf("farOut", 60, -60)]) {
        const p = Object.assign({}, params, { shiftX: 0, shiftY: 0 });
        const b = camera.cameraBasis(p);
        const focal = camera.frameGeometry(p, 1280, 720).focal;
        const back = camera.paramsFromBasis({ position: b.position, forward: b.forward, up: b.up, focal }, 1280, 720);
        const b2 = camera.cameraBasis(back);
        for (const key of ["position", "forward", "right", "up"])
            assert.ok(vlen(vsub(b[key], b2[key])) < 1e-9, key);
        assert.ok(Math.abs(camera.frameGeometry(back, 1280, 720).focal / focal - 1) < 1e-9);
        assert.equal(back.shiftX, 0);
        assert.equal(back.shiftY, 0);
    }
    const b = camera.cameraBasis(paramsOf("closeUp", 50, 14));
    const basis = { position: b.position, forward: b.forward, up: b.up, focal: 1000 };
    const bad = (over, w = 1280, h = 720) => () => camera.paramsFromBasis(Object.assign({}, basis, over), w, h);
    assert.throws(bad({ position: vscale(vnorm(b.position), 1.001) }), RangeError);
    assert.throws(bad({ position: { x: 0, y: 3, z: 0 } }), RangeError);
    assert.throws(bad({ forward: vscale(b.forward, 1.01) }), RangeError);
    assert.throws(bad({ up: b.forward }), RangeError);
    assert.throws(bad({ focal: -1 }), RangeError);
    assert.throws(bad({}, 1280, 0), RangeError);
    assert.throws(bad({ up: null }), RangeError);
});

// --- Agreement with upstream ----------------------------------------------------------

test("on landscape frames every point projects to upstream's pixel", () => {
    const rand = random(5);
    let compared = 0;
    for (const params of landscapeAgreementCases()) {
        for (const [W, H] of LANDSCAPE_SIZES) {
            for (const point of pointsInFront(params, 6, rand)) {
                const ours = camera.projectToScreen(point, params, W, H);
                const theirs = upstreamProject(point, upstreamParams(params), W, H);
                assert.equal(ours.inFront, theirs.inFront);
                assert.ok(
                    Math.abs(ours.x - theirs.x) <= 1e-6 && Math.abs(ours.y - theirs.y) <= 1e-6,
                    `${JSON.stringify(params)} at ${W}x${H}: ours (${ours.x}, ${ours.y}), upstream (${theirs.x}, ${theirs.y})`,
                );
                compared++;
            }
        }
    }
    assert.ok(compared > 1000);
});

test("a portrait frame shows the landscape composition of the same screen", () => {
    const rand = random(11);
    for (const params of landscapeAgreementCases()) {
        for (const [W, H] of PORTRAIT_SIZES) {
            for (const point of pointsInFront(params, 4, rand)) {
                const ours = camera.projectToScreen(point, params, W, H);
                const landscape = upstreamProject(point, upstreamParams(params), H, W);
                const x = landscape.x + (W - H) / 2, y = landscape.y + (H - W) / 2;
                assert.ok(
                    Math.abs(ours.x - x) <= 1e-6 && Math.abs(ours.y - y) <= 1e-6,
                    `${JSON.stringify(params)} at ${W}x${H}: (${ours.x}, ${ours.y}) vs (${x}, ${y})`,
                );
            }
        }
    }
});

// --- Definitions ----------------------------------------------------------------------

test("zoom is the Earth's silhouette radius relative to half the shorter side", () => {
    for (const fov of [10, 30, 50, 75])
        for (const zoom of [0.2, 0.62, 1.25, 2.2])
            for (const [W, H] of ALL_SIZES) {
                const params = { lat: 28, lon: 10, zoom, pitch: 0, heading: 0, tilt: 18, fov, shiftX: 0, shiftY: 0 };
                const basis = camera.cameraBasis(params);
                if (basis.distance <= camera.MIN_DISTANCE)
                    continue;
                const expected = (zoom * Math.min(W, H)) / 2;
                for (const p of silhouettePoints(basis.position, 16)) {
                    const s = camera.projectToScreen(p, params, W, H);
                    const r = Math.hypot(s.x - W / 2, s.y - H / 2);
                    assert.ok(Math.abs(r - expected) <= 1e-9 * expected, `fov ${fov} zoom ${zoom} ${W}x${H}: ${r} vs ${expected}`);
                }
            }
});

test("the place under the camera lands at the shifted frame centre", () => {
    for (const [W, H] of ALL_SIZES)
        for (const [shiftX, shiftY] of [[0, 0], [0.55, 0], [-0.55, 0], [0, -0.35], [0.3, 0.4]]) {
            const params = { lat: -12, lon: 77, zoom: 0.8, pitch: 0, heading: 15, tilt: 18, fov: 30, shiftX, shiftY };
            const s = camera.latLonToScreen(-12, 77, params, W, H);
            const x = W / 2 + (shiftX * Math.max(W, H)) / 2, y = H / 2 - (shiftY * Math.min(W, H)) / 2;
            assert.ok(Math.abs(s.x - x) <= 1e-9 && Math.abs(s.y - y) <= 1e-9, `${W}x${H} shift ${shiftX},${shiftY}`);
            assert.ok(s.inFront);
        }
});

test("the camera distance follows upstream's formula and its 1.004 floor", () => {
    for (const fov of [20, 30, 50])
        for (const zoom of [0.3, 0.62, 2.2, 4.2]) {
            const { distance, tanHalfFov } = camera.cameraBasis({ lat: 0, lon: 0, zoom, pitch: 0, heading: 0, tilt: 0, fov, shiftX: 0, shiftY: 0 });
            assert.equal(tanHalfFov, Math.tan((fov * DEG) / 2));
            assert.equal(distance, Math.max(1.004, 1 / Math.sin(Math.atan(zoom * tanHalfFov))));
        }
    const huge = camera.cameraBasis({ lat: 0, lon: 0, zoom: 1000, pitch: 0, heading: 0, tilt: 0, fov: 30, shiftX: 0, shiftY: 0 });
    assert.equal(huge.distance, 1.004);
    assert.equal(camera.MIN_DISTANCE, 1.004);
});

test("with heading 0 and positive pitch the camera looks north", () => {
    for (const [W, H] of [[320, 180], [180, 320]]) {
        const params = paramsOf("closeUp", 30, 20, { shiftY: 0 });
        const place = camera.latLonToScreen(30, 20, params, W, H);
        const north = camera.latLonToScreen(35, 20, params, W, H);
        assert.ok(north.inFront && north.y < place.y, `north of the place projects above it at ${W}x${H}`);
        assert.ok(Math.abs(north.x - place.x) < 1e-6);
    }
});

test("the camera basis is orthonormal and the latitude is clamped to ±89.9°", () => {
    for (const params of cameraCases()) {
        const b = camera.cameraBasis(params);
        for (const v of [b.forward, b.right, b.up])
            assert.ok(Math.abs(vlen(v) - 1) < 1e-12);
        assert.ok(Math.abs(vdot(b.forward, b.right)) < 1e-12);
        assert.ok(Math.abs(vdot(b.forward, b.up)) < 1e-12);
        assert.ok(Math.abs(vdot(b.right, b.up)) < 1e-12);
    }
    const pole = camera.cameraBasis(paramsOf("wholeEarth", 90, 30));
    const clamped = camera.cameraBasis(paramsOf("wholeEarth", 89.9, 30));
    assert.deepEqual(pole, clamped);
    assert.equal(camera.LAT_CLAMP, 89.9);
});

// --- Whole globe in frame (acceptance) ----------------------------------------------

test("Whole Earth and Far Out show the whole globe in landscape and portrait frames", () => {
    for (const view of ["wholeEarth", "farOut"])
        for (const [W, H] of ALL_SIZES)
            for (const [lat, lon] of PLACES) {
                const params = paramsOf(view, lat, lon);
                const basis = camera.cameraBasis(params);
                for (const p of silhouettePoints(basis.position, 720)) {
                    const s = camera.projectToScreen(p, params, W, H);
                    assert.ok(
                        s.inFront && s.x >= 1 && s.x <= W - 1 && s.y >= 1 && s.y <= H - 1,
                        `${view} at ${lat},${lon} on ${W}x${H}: limb point at (${s.x}, ${s.y})`,
                    );
                }
            }
});

// --- Shader uniforms -----------------------------------------------------------------

/** Tangent-plane coordinates as the shader forms them from qt_TexCoord0. */
function shaderRay(u, uv) {
    const a = u.planeMap.x + uv.x * u.planeMap.z;
    const b = u.planeMap.y + uv.y * u.planeMap.w;
    return vadd(vadd(u.camForward, vscale(u.camRight, a)), vscale(u.camUp, b));
}

test("the ray the shader rebuilds from the uniforms passes through the projected point", () => {
    const rand = random(23);
    const sun = latLonToVec(23.4, -40);
    for (const params of cameraCases())
        for (const [W, H] of [[320, 180], [180, 320], [1920, 1080], [1080, 1920]]) {
            const rect = camera.globeScreenRect(params, W, H);
            if (rect.width === 0)
                continue;
            const u = camera.shaderUniforms({ params, sunDir: sun, width: W, height: H, devicePixelRatio: 1, rect });
            for (const point of pointsInFront(params, 8, rand)) {
                const s = camera.projectToScreen(point, params, W, H);
                const uv = { x: (s.x - rect.x) / rect.width, y: (s.y - rect.y) / rect.height };
                const q = vnorm(shaderRay(u, uv));
                const v = vsub(point, u.camPos);
                const t = vdot(v, q);
                const miss = vlen(vsub(v, vscale(q, t)));
                assert.ok(t > 0 && miss <= 1e-9, `${JSON.stringify(params)} ${W}x${H}: miss ${miss}`);
            }
        }
});

test("planePerPixel is one device pixel on the tangent plane", () => {
    const params = paramsOf("sideView", 28, -20);
    for (const [W, H] of [[320, 180], [180, 320]])
        for (const dpr of [1, 1.5, 2]) {
            const rect = camera.globeScreenRect(params, W, H);
            const u = camera.shaderUniforms({ params, sunDir: { x: 1, y: 0, z: 0 }, width: W, height: H, devicePixelRatio: dpr, rect });
            const { focal } = camera.frameGeometry(params, W, H);
            assert.ok(Math.abs(u.planePerPixel - 1 / (focal * dpr)) < 1e-15);
            assert.ok(Math.abs(Math.abs(u.planeMap.z) / rect.width - 1 / focal) < 1e-12);
            assert.ok(Math.abs(Math.abs(u.planeMap.w) / rect.height - 1 / focal) < 1e-12);
            assert.deepEqual(u.sunDir, { x: 1, y: 0, z: 0 });
        }
});

test("the uniforms are finite for every view, the poles, the date line and empty frames", () => {
    const sun = latLonToVec(-23.4, 170);
    const finite = (value) => {
        if (typeof value === "number")
            return Number.isFinite(value);
        return Object.values(value).every(finite);
    };
    for (const view of VIEW_IDS)
        for (const [lat, lon] of [[90, 180], [-90, -180], [89.9, 0], [-89.9, 180], [0, -180]])
            for (const [W, H] of [[320, 180], [180, 320], [0, 180], [320, 0], [0, 0]]) {
                const params = paramsOf(view, lat, lon);
                const rect = camera.globeScreenRect(params, W, H);
                const u = camera.shaderUniforms({ params, sunDir: sun, width: W, height: H, devicePixelRatio: 1, rect });
                assert.ok(finite(u), `${view} ${lat},${lon} ${W}x${H}: ${JSON.stringify(u)}`);
            }
});

// --- Globe bounds --------------------------------------------------------------------

const DENSE_SPHERE = spherePoints(40000, camera.ATMOSPHERE_RADIUS);

/** The dense atmosphere sphere projected; inFront points only. */
function projectedPoints(params, W, H) {
    const points = [];
    for (const p of DENSE_SPHERE) {
        const s = camera.projectToScreen(p, params, W, H);
        if (s.inFront)
            points.push(s);
    }
    return points;
}

const isEmpty = (r) => r.x === 0 && r.y === 0 && r.width === 0 && r.height === 0;

test("globeScreenRect holds the whole visible atmosphere sphere and is tight", () => {
    const boundsCases = [
        ...VIEW_IDS.map((view) => paramsOf(view, 28, 10)),
        { lat: 50, lon: -120, zoom: 0.9, pitch: 10, heading: 30, tilt: -15, fov: 40, shiftX: 0.2, shiftY: 0.1 },
        { lat: -60, lon: 179, zoom: 0.45, pitch: 0, heading: 0, tilt: 0, fov: 20, shiftX: -0.3, shiftY: 0.3 },
        { lat: 0, lon: -90, zoom: 1.0, pitch: 0, heading: 0, tilt: 0, fov: 30, shiftX: 1.0, shiftY: 0 },
        { lat: 89.9, lon: 45, zoom: 0.62, pitch: 5, heading: 90, tilt: 40, fov: 45, shiftX: 0, shiftY: -0.2 },
    ];
    for (const params of boundsCases)
        for (const [W, H] of [[320, 180], [180, 320], [1920, 1080], [1080, 1920]]) {
            const rect = camera.globeScreenRect(params, W, H);
            const projected = projectedPoints(params, W, H);
            const visible = projected.filter((s) => s.x >= 0 && s.x <= W && s.y >= 0 && s.y <= H);
            const label = `${JSON.stringify(params)} ${W}x${H} rect ${JSON.stringify(rect)}`;
            assert.ok(visible.length > 0, label);
            assert.ok(Number.isInteger(rect.x) && Number.isInteger(rect.y) && Number.isInteger(rect.width) && Number.isInteger(rect.height));
            assert.ok(rect.x >= 0 && rect.y >= 0 && rect.x + rect.width <= W && rect.y + rect.height <= H, label);
            for (const s of visible)
                assert.ok(
                    s.x >= rect.x && s.x <= rect.x + rect.width && s.y >= rect.y && s.y <= rect.y + rect.height,
                    `${label}: point (${s.x}, ${s.y}) outside`,
                );
            // A side not at the frame edge is the tangent of the projected sphere plus the
            // margin: every projected point lies inside it, and the closest is near it.
            const near = camera.LIMB_MARGIN_PX + 1.5;
            const sides = [
                [rect.x > 0, (s) => s.x - rect.x],
                [rect.y > 0, (s) => s.y - rect.y],
                [rect.x + rect.width < W, (s) => rect.x + rect.width - s.x],
                [rect.y + rect.height < H, (s) => rect.y + rect.height - s.y],
            ];
            for (const [bounded, gap] of sides) {
                if (!bounded)
                    continue;
                const closest = Math.min(...projected.map(gap));
                assert.ok(closest >= 0 && closest <= near, `${label}: closest point ${closest} px inside a bounded side`);
            }
        }
});

test("globeScreenRect covers the frame when the globe fills it or the camera is inside the shell", () => {
    for (const [W, H] of ALL_SIZES) {
        const full = { x: 0, y: 0, width: W, height: H };
        assert.deepEqual(camera.globeScreenRect(paramsOf("wholeEarth", -40, 100, { zoom: 8 }), W, H), full);
        assert.deepEqual(camera.globeScreenRect(paramsOf("closeUp", 28, 10, { shiftY: 0, zoom: 6 }), W, H), full);
        // zoom 1000 puts the camera at 1.004, inside the 1.03 atmosphere shell.
        assert.deepEqual(camera.globeScreenRect(paramsOf("horizon", 10, 10, { zoom: 1000 }), W, H), full);
        // Close-up and Horizon: the Earth fills the frame's width and lower part; the sky
        // above the atmosphere shell stays outside the rect.
        for (const view of ["closeUp", "horizon"]) {
            const rect = camera.globeScreenRect(paramsOf(view, 45, 10), W, H);
            assert.equal(rect.x, 0);
            assert.equal(rect.width, W);
            assert.equal(rect.y + rect.height, H);
            assert.ok(rect.y > 0, `${view} ${W}x${H}: ${JSON.stringify(rect)}`);
        }
    }
});

test("globeScreenRect is empty when the globe is off-screen or the frame has no area", () => {
    for (const [W, H] of ALL_SIZES) {
        assert.ok(isEmpty(camera.globeScreenRect(paramsOf("farOut", 0, 0, { shiftX: 3 }), W, H)));
        assert.ok(isEmpty(camera.globeScreenRect(paramsOf("farOut", 0, 0, { shiftY: -4 }), W, H)));
        assert.ok(isEmpty(camera.globeScreenRect(paramsOf("wholeEarth", 0, 0, { zoom: 0.3, pitch: 150 }), W, H)));
    }
    for (const [W, H] of [[0, 180], [320, 0], [0, 0], [-5, 10], [NaN, 100]])
        assert.ok(isEmpty(camera.globeScreenRect(paramsOf("wholeEarth", 28, 10), W, H)));
});

// --- Clock independence --------------------------------------------------------------

test("no function reads the clock", () => {
    const params = paramsOf("sideView", 28, -20);
    const run = () => {
        const rect = camera.globeScreenRect(params, 320, 180);
        return [
            camera.viewPreset("horizon"),
            camera.cameraBasis(params),
            camera.frameGeometry(params, 320, 180),
            camera.projectToScreen({ x: 1, y: 0.2, z: -0.1 }, params, 320, 180),
            camera.latLonToScreen(10, 20, params, 180, 320),
            rect,
            camera.shaderUniforms({ params, sunDir: { x: 0, y: 0, z: 1 }, width: 320, height: 180, devicePixelRatio: 2, rect }),
        ];
    };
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
    let result;
    try {
        globalThis.Date = ClocklessDate;
        RealDate.now = ClocklessDate.now;
        result = run();
    } finally {
        globalThis.Date = RealDate;
        RealDate.now = realNow;
    }
    assert.deepEqual(result, expected);
});
