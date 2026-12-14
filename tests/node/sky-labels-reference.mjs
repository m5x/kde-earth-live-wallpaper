// SPDX-License-Identifier: MIT
// An independent port of Earth Now's sky-label rules for the tests (tests/node/skylayout.test.mjs),
// written in upstream's own coordinates: three.js-style view and projection matrices (column
// vectors, lens shift for the frame centre), normalised device coordinates, half-screen pixels
// with y up, and unproject through the inverse view-projection matrix for the Earth-edge test.
// The sky group is turned by −GMST (astronomy.mjs gmstDegOfDate) about the y axis, applied to
// positions precessed to the date (sky.mjs precess). The items come from upstream's own data
// (tests/node/fixtures/sky-reference/sky.json, upstream's array layout) with upstream's ordering
// code. It never imports skylayout.mjs or contents/data/sky-labels.mjs.
//
// Source: https://github.com/Hensobo/earth-now, commit 3688d667ab5c31df7db08966ccb49c839b381006,
// web/index.html lines 1701–1811 (buildSkyLabels, updateSkyLabels), Copyright (c) 2026 Henning
// Sobota, MIT License. As in Earth Live, the anchors are directions at infinity (w = 0) instead of
// points on upstream's sphere of radius 400. The symbol rule is Earth Live's documented deviation
// (docs/renderer.md "Constellations and deep-sky objects"): a symbol shows when its anchor is in
// front of the camera, its 15-pixel box meets the screen and no corner nor its centre lies on the
// solid Earth.
import { cameraBasis, frameGeometry } from "../../package/contents/ui/camera.mjs";
import { gmstDegOfDate } from "../../package/contents/ui/astronomy.mjs";
import { precess } from "../../package/contents/ui/sky.mjs";

const DEG = Math.PI / 180;

// --- 4×4 matrices, row-major arrays of rows, applied to column vectors ------------------------

function mul4(a, b) {
    const r = [];
    for (let i = 0; i < 4; i++) {
        r.push([]);
        for (let j = 0; j < 4; j++)
            r[i].push(a[i][0] * b[0][j] + a[i][1] * b[1][j] + a[i][2] * b[2][j] + a[i][3] * b[3][j]);
    }
    return r;
}

const apply4 = (m, v) => m.map((row) => row[0] * v[0] + row[1] * v[1] + row[2] * v[2] + row[3] * v[3]);

// Gauss-Jordan inverse with partial pivoting.
function invert4(m) {
    const a = m.map((row, i) => row.concat([0, 1, 2, 3].map((j) => (i === j ? 1 : 0))));
    for (let c = 0; c < 4; c++) {
        let p = c;
        for (let r = c + 1; r < 4; r++)
            if (Math.abs(a[r][c]) > Math.abs(a[p][c]))
                p = r;
        [a[c], a[p]] = [a[p], a[c]];
        const d = a[c][c];
        for (let j = 0; j < 8; j++)
            a[c][j] /= d;
        for (let r = 0; r < 4; r++) {
            if (r === c)
                continue;
            const k = a[r][c];
            for (let j = 0; j < 8; j++)
                a[r][j] -= k * a[c][j];
        }
    }
    return a.map((row) => row.slice(4));
}

// upstream's latLonToVec: lat as y, lon east to −z.
function latLonToVec(lat, lon) {
    const phi = lat * DEG, lambda = lon * DEG;
    return [Math.cos(phi) * Math.cos(lambda), Math.sin(phi), -Math.cos(phi) * Math.sin(lambda)];
}

// The camera of a case as three.js would hold it: the view matrix (inverse of the camera's world
// matrix), a perspective projection whose principal point is the frame centre (lens shift), the
// camera position and the sky group's world matrix at the instant.
function sceneOf(c) {
    const cam = cameraBasis(c.params), fr = frameGeometry(c.params, c.width, c.height);
    const W = c.width, H = c.height, f = fr.focal, near = 0.001, far = 2000;
    const r = cam.right, u = cam.up, p = cam.position, back = [-cam.forward.x, -cam.forward.y, -cam.forward.z];
    const world = [
        [r.x, u.x, back[0], p.x],
        [r.y, u.y, back[1], p.y],
        [r.z, u.z, back[2], p.z],
        [0, 0, 0, 1],
    ];
    const view = invert4(world);
    const projection = [
        [2 * f / W, 0, (W - 2 * fr.centerX) / W, 0],
        [0, 2 * f / H, (2 * fr.centerY - H) / H, 0],
        [0, 0, -(far + near) / (far - near), -2 * far * near / (far - near)],
        [0, 0, -1, 0],
    ];
    // sky.rotation.y = −GMST: three.js's rotation about y by θ.
    const theta = -gmstDegOfDate(c.time) * DEG, ct = Math.cos(theta), st = Math.sin(theta);
    const skyWorld = [[ct, 0, st, 0], [0, 1, 0, 0], [-st, 0, ct, 0], [0, 0, 0, 1]];
    const viewProjection = mul4(projection, view);
    return {
        W, H,
        position: [p.x, p.y, p.z],
        skyM: mul4(viewProjection, skyWorld),
        inverse: invert4(viewProjection),
    };
}

// The direction of a J2000.0 position in the sky group, precessed to the date (w = 0: at infinity).
function skyDir(ra, dec, time) {
    const q = precess(ra, dec, time);
    return latLonToVec(q.dec, q.ra).concat([0]);
}

// Does the ray through the half-screen point (x, y) (y up) hit the sphere of radius² r2?
// Upstream: _skyP.set(x / (W/2), y / (H/2), 0.5).unproject(camera).sub(c).normalize().
function behind(scene, x, y, r2) {
    const v = apply4(scene.inverse, [x / (scene.W / 2), y / (scene.H / 2), 0.5, 1]);
    const P = scene.position;
    const d = [v[0] / v[3] - P[0], v[1] / v[3] - P[1], v[2] / v[3] - P[2]];
    const l = Math.hypot(d[0], d[1], d[2]);
    const b = (P[0] * d[0] + P[1] * d[1] + P[2] * d[2]) / l;
    const cc = P[0] * P[0] + P[1] * P[1] + P[2] * P[2] - r2;
    return b < 0 && b * b - cc > 0;
}

/**
 * Upstream's text items from sky.json, in construction order and sorted as upstream sorts
 * skyTexts (Array.prototype.sort is stable): [{ text, kind, ra, dec, centre, order }], names as
 * (la).toUpperCase(), object texts [desig, en].filter(Boolean).join(' ').
 */
export function referenceTexts(skyJson) {
    const items = [];
    for (const [ra, dec, rank, la] of skyJson.names)
        items.push({ ra, dec, text: la.toUpperCase(), kind: "name", centre: true, order: rank * 10 });
    for (const [ra, dec, kind, mag, desig, en] of skyJson.dso) {
        items.push({ ra, dec, mark: kind });
        const name = en;
        const text = [desig, name].filter(Boolean).join(" ");
        if (text)
            items.push({ ra, dec, text, kind: "object", centre: false, order: (name ? 15 : 35) + mag * 0.1 });
    }
    return items.filter((it) => it.text).sort((a, b) => a.order - b.order);
}

/**
 * Upstream's updateSkyLabels on the items for case c = { params, width, height, time, scale }.
 * widthOf(item) is the drawn width of the item's text in item pixels. The box sizes are
 * upstream's in CSS pixels times the scale: width text + 1, height ceil(9.5 · 2 · 1.5) / 2,
 * names centred, object texts 8 to the right, padding 4 and 2. Returns the shown items
 * [{ text, kind, x, y, w, h }] with the box in item pixels (top-left, y down).
 */
export function referenceLayout(items, widthOf, c) {
    const scene = sceneOf(c), s = c.scale, W = scene.W, H = scene.H;
    const taken = [], shown = [];
    for (const it of items) {
        const w = (widthOf(it) / s + 1) * s, h = (Math.ceil(9.5 * 2 * 1.5) / 2) * s;
        const box = [(it.centre ? -w / 2 : 8 * s), -h / 2, w, h];
        const v = apply4(scene.skyM, skyDir(it.ra, it.dec, c.time));
        if (!(v[3] > 0))
            continue;
        const px = (v[0] / v[3]) * W / 2 + box[0], py = (v[1] / v[3]) * H / 2 + box[1];
        const x0 = px - 4 * s, y0 = py - 2 * s, x1 = px + box[2] + 4 * s, y1 = py + box[3] + 2 * s;
        if (!(x1 > -W / 2 && x0 < W / 2 && y1 > -H / 2 && y0 < H / 2))
            continue;
        const ym = (y0 + y1) / 2;
        if (behind(scene, x0, ym, 1.03) || behind(scene, (x0 + x1) / 2, ym, 1.03) || behind(scene, x1, ym, 1.03))
            continue;
        if (taken.some((t) => x0 < t[2] && x1 > t[0] && y0 < t[3] && y1 > t[1]))
            continue;
        taken.push([x0, y0, x1, y1]);
        shown.push({ text: it.text, kind: it.kind, x: W / 2 + px, y: H / 2 - (py + box[3]), w: box[2], h: box[3] });
    }
    return shown;
}

/**
 * The documented symbol rule for every object of sky.json, in its order: [{ show, x, y }] with the
 * object's place in item pixels.
 */
export function referenceSymbols(skyJson, c) {
    const scene = sceneOf(c), W = scene.W, H = scene.H, half = 7.5 * c.scale;
    return skyJson.dso.map(([ra, dec]) => {
        const v = apply4(scene.skyM, skyDir(ra, dec, c.time));
        if (!(v[3] > 0))
            return { show: false, x: 0, y: 0 };
        const px = (v[0] / v[3]) * W / 2, py = (v[1] / v[3]) * H / 2;
        const onScreen = px + half > -W / 2 && px - half < W / 2 && py + half > -H / 2 && py - half < H / 2;
        const points = [[px, py], [px - half, py - half], [px + half, py - half], [px - half, py + half], [px + half, py + half]];
        const show = onScreen && !points.some(([x, y]) => behind(scene, x, y, 1));
        return { show, x: W / 2 + px, y: H / 2 - py };
    });
}
