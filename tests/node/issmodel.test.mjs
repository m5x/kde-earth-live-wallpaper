// SPDX-License-Identifier: MIT
// Checks of the station's model (package/contents/ui/iss.mjs, "The station's model", and the mesh that
// tools/build-iss-model.mjs writes, contents/textures/iss-model.png with contents/data/iss-model.mjs):
// - the wings' cells face the Sun at every instant of two days, the live orbit's 2026-12-23 and the
//   fallback orbit's day with the Sun farthest from its plane; the joints turn without a jump and stay
//   in place;
// - the light is continuous through the Earth's shadow and its soft edges;
// - the model's camera shows the points of the model where the view's camera of the Earth shows them;
// - the layer's rectangle;
// - the shipped mesh: its format, its triangles, port on the port side, cells on the cells' side, normals
//   that agree with the winding, the box of its picture and its depth in every pose, and how far a wing
//   moves between two pictures.
//
// 1e-12 for the wings' normals and 0.01 px for the camera are requirements; the other bounds are the
// measured worst case rounded outwards.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

import * as Iss from "../../package/contents/ui/iss.mjs";
import * as camera from "../../package/contents/ui/camera.mjs";
import { initOrbit } from "../../package/contents/ui/sgp4.mjs";
import * as Model from "../../package/contents/data/iss-model.mjs";
import { ELEMENT_SETS } from "./fixtures/iss-reference.mjs";
import { decodeIssModel, readPng } from "./sky-files.mjs";

const WINGS = Model.WINGS;
const DEG = Math.PI / 180, DAY = 86400000, RADIUS_M = 6378137;
const VIEWS = Object.keys(Iss.ISS_VIEWS);
/** The largest turn of a joint in 10 s, radians (measured, rounded outwards). */
const MAX_TURN = 0.0145;
/** The largest change of a light over a thousandth of the Sun's share, and in 10 ms of a soft edge. */
const MAX_LIGHT_STEP = 0.003;
/** The farthest a corner of a wing moves on a 4K screen between two pictures of the model, px (measured). */
const MAX_STEP_PX = 1.3;

const vec = (x, y, z) => ({ x: x, y: y, z: z });
const add = (a, b) => vec(a.x + b.x, a.y + b.y, a.z + b.z);
const sub = (a, b) => vec(a.x - b.x, a.y - b.y, a.z - b.z);
const scale = (a, s) => vec(a.x * s, a.y * s, a.z * s);
const dot = (a, b) => a.x * b.x + a.y * b.y + a.z * b.z;
const len = (a) => Math.hypot(a.x, a.y, a.z);
const unit = (a) => scale(a, 1 / len(a));
/** A row-major 4×4 matrix (array of 16) applied to a point. */
const turned = (m, p) => vec(m[0] * p.x + m[1] * p.y + m[2] * p.z + m[3], m[4] * p.x + m[5] * p.y + m[6] * p.z + m[7],
    m[8] * p.x + m[9] * p.y + m[10] * p.z + m[11]);

const LIVE = initOrbit(ELEMENT_SETS[ELEMENT_SETS.length - 1].elements);
/** The Sun's direction in the model frame and its share at an instant. */
function sunAt(orbit, ms) {
    const station = Iss.stationShown(orbit, ms), direction = Iss.sunDirection(ms);
    return { sun: Iss.toModelFrame(Iss.localFrame(station), direction), lit: Iss.sunlit(station.pos, direction) };
}
/** The day of the year after its epoch on which the Sun stands farthest from the fallback orbit's plane. */
const FARTHEST_DAY = (() => {
    let best = { z: 0, ms: 0 };
    for (let d = 0; d < 365; ++d) {
        const ms = Date.UTC(2026, 11, 23) + d * DAY, z = Math.abs(sunAt(Iss.FALLBACK_ORBIT, ms).sun.z);
        if (z > best.z)
            best = { z: z, ms: ms };
    }
    return best.ms;
})();
const DAYS = [["live orbit", LIVE, Date.UTC(2026, 11, 23)], ["fallback orbit", Iss.FALLBACK_ORBIT, FARTHEST_DAY]];

// --- Joints ----------------------------------------------------------------------------------

test("every wing's cells face the Sun, and every joint stays in its place", (t) => {
    for (const [name, orbit, day] of DAYS) {
        let worst = 0, farthest = 0;
        for (let i = 0; i < 2000; ++i) {
            const { sun } = sunAt(orbit, day + i * DAY / 2000), matrices = Iss.jointMatrices(sun, WINGS);
            farthest = Math.max(farthest, Math.asin(Math.abs(sun.z)) / DEG);
            assert.equal(matrices.length, 11);
            for (const m of matrices) {
                const determinant = m[0] * (m[5] * m[10] - m[6] * m[9]) - m[1] * (m[4] * m[10] - m[6] * m[8]) + m[2] * (m[4] * m[9] - m[5] * m[8]);
                assert.ok(Math.abs(determinant - 1) <= 1e-12, "determinant " + determinant);
                assert.deepEqual(m.slice(12), [0, 0, 0, 1]);
            }
            for (const wing of WINGS) {
                const m = matrices[wing.id], normal = scale(vec(m[2], m[6], m[10]), wing.cells);
                worst = Math.max(worst, len(sub(normal, sun)));
                // The mast, along x in the file's pose, perpendicular to the truss; the pivot on its truss.
                assert.ok(Math.abs(m[8]) <= 1e-12, "the mast of joint " + wing.id);
                assert.ok(len(sub(turned(m, wing), turned(matrices[wing.side], wing))) <= 1e-9, "the pivot of joint " + wing.id);
            }
        }
        t.diagnostic(`${name}, ${new Date(day).toISOString().slice(0, 10)}: Sun up to ${farthest.toFixed(1)}° from the orbit's plane, a normal at most ${worst.toExponential(1)} off`);
        assert.ok(worst <= 1e-12, name + ": " + worst);
    }
});

test("the joints turn without a jump", (t) => {
    const difference = (a, b) => Math.atan2(Math.sin(a - b), Math.cos(a - b));
    for (const [name, orbit, day] of DAYS) {
        const largest = { alpha: 0, betaPlus: 0, betaMinus: 0 };
        let previous = null, turns = 0;
        for (let ms = day; ms <= day + DAY; ms += 10000) {
            const angles = Iss.arrayAngles(sunAt(orbit, ms).sun);
            if (previous !== null) {
                for (const key of Object.keys(largest))
                    largest[key] = Math.max(largest[key], Math.abs(difference(angles[key], previous[key])));
                turns += difference(angles.alpha, previous.alpha) / 2 / Math.PI;
            }
            previous = angles;
        }
        t.diagnostic(`${name}: ${turns.toFixed(2)} turns of the trusses a day, at most ${Object.entries(largest).map(([k, v]) => k + " " + (v / DEG / 10).toFixed(4)).join(", ")} degrees a second`);
        assert.ok(Math.abs(Math.abs(turns) - 15.5) <= 0.1, name + ": " + turns + " turns");
        for (const key of Object.keys(largest))
            assert.ok(largest[key] <= MAX_TURN, name + ": " + key + " " + largest[key]);
    }
});

// --- Light -----------------------------------------------------------------------------------

/** The largest change of a light between two of the results. */
const lightStep = (a, b) => Math.max(...Object.keys(a).map((key) => Math.abs(a[key] - b[key])));
const checkLight = (light, what) => {
    assert.deepEqual(Object.keys(light), ["sun", "fill", "earth", "camera"]);
    for (const key of Object.keys(light))
        assert.ok(Number.isFinite(light[key]) && light[key] >= 0, what + ": " + key + " " + light[key]);
};

test("the light on the station grows without a jump with the Sun's share, and there is no sunlight without it", () => {
    for (const view of VIEWS) {
        const toCamera = unit(Iss.modelCamera(view).eye);
        for (const sun of [vec(0, 1, 0), vec(0, -1, 0), vec(1, 0, 0), vec(0, 0, 1), unit(vec(-1, 0.05, 1)), unit(vec(0.4, -0.3, -0.8))]) {
            let previous = Iss.stationLight(sun, toCamera, 0);
            assert.equal(previous.sun, 0);
            assert.ok(previous.camera > 0, "in the shadow the camera's light is left");
            for (let i = 0; i <= 1000; ++i) {
                const light = Iss.stationLight(sun, toCamera, i / 1000), what = view + ", " + JSON.stringify(sun) + " at " + i / 1000;
                checkLight(light, what);
                assert.ok(lightStep(light, previous) <= MAX_LIGHT_STEP, what);
                assert.ok(light.sun >= previous.sun, what);
                previous = light;
            }
        }
    }
});

test("the light changes without a jump through the soft edges of the Earth's shadow", (t) => {
    const from = Date.UTC(2026, 11, 23, 5, 20), to = from + 80 * 60000, edges = [];
    for (let ms = from + 1000; ms <= to; ms += 1000) {
        const before = sunAt(LIVE, ms - 1000).lit, now = sunAt(LIVE, ms).lit;
        if ((before === 0 || before === 1) && now > 0 && now < 1)
            edges.push(ms - 1000);
    }
    assert.equal(edges.length, 2, "one way into the shadow and one out of it");
    for (const view of VIEWS) {
        const toCamera = unit(Iss.modelCamera(view).eye);
        for (const start of edges) {
            let previous = null, largest = 0, ms = start, inside = 0;
            for (; inside === 0 || inside === ms - 10; ms += 10) {
                const { sun, lit } = sunAt(LIVE, ms), light = Iss.stationLight(sun, toCamera, lit);
                checkLight(light, view + " at " + ms);
                if (previous !== null)
                    largest = Math.max(largest, lightStep(light, previous));
                previous = light;
                if (lit > 0 && lit < 1)
                    inside = ms;
                else if (inside !== 0 && ms > inside)
                    break;
            }
            t.diagnostic(`${view}: from ${new Date(start).toISOString()} for ${((inside - start) / 1000).toFixed(1)} s, largest change in 10 ms ${largest.toFixed(5)}`);
            assert.ok(inside - start > 10000 && largest <= MAX_LIGHT_STEP, view + ": " + largest);
        }
    }
});

// --- Camera and rectangle ----------------------------------------------------------------------

const SCREENS = [[3840, 2160], [2160, 3840]];

/** A point of the model frame in the picture of the model's camera, pixels of a width × height frame. */
function inPicture(cam, view, p, width, height) {
    const d = sub(p, cam.eye), depth = dot(d, cam.forward), focal = Iss.viewFocal(view, width, height);
    assert.ok(depth > 0);
    return { x: width / 2 + dot(d, cam.right) / depth * focal, y: height / 2 - dot(d, cam.up) / depth * focal };
}

test("the model's camera shows the model where the view's camera shows it over the Earth", (t) => {
    const points = [vec(0, 0, 0)].concat(...WINGS.map((w) => [vec(w.x - 35, w.y, w.z), vec(w.x + 35, w.y, w.z)]));
    for (const view of VIEWS) {
        const cam = Iss.modelCamera(view);
        let worst = 0;
        for (const [name, orbit, day] of DAYS) {
            for (let i = 0; i < 48; ++i) {
                const ms = day + i * DAY / 48, station = Iss.stationShown(orbit, ms), f = Iss.localFrame(station);
                const matrices = Iss.jointMatrices(sunAt(orbit, ms).sun, WINGS), k = Iss.ISS_VIEWS[view].modelScale / RADIUS_M;
                for (const [width, height] of SCREENS) {
                    const params = Iss.issViewParams(view, station, width, height);
                    points.forEach((point, index) => {
                        const p = index === 0 ? point : turned(matrices[WINGS[Math.floor((index - 1) / 2)].id], point);
                        const world = add(station.pos, scale(add(add(scale(f.forward, p.x), scale(f.up, p.y)), scale(f.right, p.z)), k));
                        const a = inPicture(cam, view, p, width, height), b = camera.projectToScreen(world, params, width, height);
                        worst = Math.max(worst, Math.hypot(a.x - b.x, a.y - b.y));
                    });
                }
            }
            assert.ok(worst <= 0.01, view + ", " + name + ": " + worst + " px");
        }
        t.diagnostic(`${view}: at most ${worst.toExponential(1)} px apart`);
    }
});

test("an unknown view has no camera, no focal length and no rectangle", () => {
    for (const view of ["", "wholeEarth", "toString", undefined]) {
        assert.throws(() => Iss.modelCamera(view), RangeError);
        assert.throws(() => Iss.viewFocal(view, 1920, 1080), RangeError);
        assert.throws(() => Iss.modelRect(view, [-1, -1, 1, 1], 1920, 1080, 1), RangeError);
    }
});

test("the layer's rectangle lies on whole device pixels inside the item, a pixel around the box", () => {
    const box = [-500, -310, 450, 340];
    for (const view of VIEWS) {
        for (const dpr of [1, 1.25, 1.5, 2]) {
            for (const [w, h] of [[3840, 2160], [2160, 3840], [1920, 1080], [640, 360], [360, 640], [1366, 768]]) {
                const width = w / dpr, height = h / dpr, what = `${view} ${w}×${h} at ${dpr}`;
                const r = Iss.modelRect(view, box, width, height, dpr);
                for (const v of [r.x, r.y, r.width, r.height])
                    assert.ok(Math.abs(v * dpr - Math.round(v * dpr)) <= 1e-9, what + ": " + JSON.stringify(r));
                assert.ok(r.x >= 0 && r.y >= 0 && r.width > 0 && r.height > 0 && r.x + r.width <= width + 1e-9 && r.y + r.height <= height + 1e-9, what);
                // Each side lies 1 to 2 device pixels outside the box, or at the item's edge.
                const p = inPicture(Iss.modelCamera(view), view, vec(0, 0, 0), w, h), k = Math.min(w, h) / 2160;
                const sides = [[p.x + box[0] * k - r.x * dpr, r.x === 0], [p.y + box[1] * k - r.y * dpr, r.y === 0],
                    [(r.x + r.width) * dpr - p.x - box[2] * k, (r.x + r.width) * dpr > w - 0.5], [(r.y + r.height) * dpr - p.y - box[3] * k, (r.y + r.height) * dpr > h - 0.5]];
                for (const [margin, atEdge] of sides)
                    assert.ok(margin <= 2 + 1e-6 && (margin >= 1 - 1e-6 || atEdge), what + ": margin " + margin);
            }
        }
        // A box larger than the item, and items without area.
        assert.deepEqual(Iss.modelRect(view, [-9000, -9000, 9000, 9000], 1920, 1080, 1), { x: 0, y: 0, width: 1920, height: 1080 });
        for (const [w, h] of [[0, 1080], [1920, 0], [0, 0], [NaN, 1080]])
            assert.deepEqual(Iss.modelRect(view, box, w, h, 1), { x: 0, y: 0, width: 0, height: 0 });
    }
});

// --- The mesh ----------------------------------------------------------------------------------

const PICTURE = readPng(readFileSync(new URL("../../package/contents/textures/iss-model.png", import.meta.url)));
const TRIANGLES = PICTURE.px === null ? [] : decodeIssModel(PICTURE, Model);
const cross = (a, b) => vec(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x);
/** The normal of a triangle by its winding, twice its area long. */
const faceOf = (t) => cross(sub(t.p[1], t.p[0]), sub(t.p[2], t.p[0]));
const isPort = (joint) => joint >= 1 && joint <= 5;
/** The corners of each joint. */
const CORNERS = Array.from({ length: 11 }, (_, joint) => TRIANGLES.filter((t) => t.joint === joint).flatMap((t) => t.p));

test("the picture is an opaque 8-bit RGB table that no colour management touches", () => {
    assert.deepEqual([PICTURE.w, PICTURE.h, PICTURE.bitDepth, PICTURE.colourType, PICTURE.interlace], [Model.TABLE_WIDTH, Model.TABLE_HEIGHT, 8, 2, 0]);
    assert.equal(Model.TABLE_WIDTH, 2048);
    for (const type of ["gAMA", "iCCP", "sRGB", "cHRM", "tIME", "tRNS"])
        assert.ok(!PICTURE.chunks.includes(type), type);
});

test("the table holds the model's triangles, and nothing after them", (t) => {
    assert.ok(Model.TRIANGLES > 0 && Model.TRIANGLES <= 10922, "one mesh holds " + Model.TRIANGLES);
    assert.equal(Model.TABLE_HEIGHT, Math.ceil(Model.TRIANGLES / Model.TRIANGLES_PER_ROW));
    assert.equal(TRIANGLES.length, Model.TRIANGLES);
    let farthest = 0, smallest = Infinity;
    for (const triangle of TRIANGLES) {
        smallest = Math.min(smallest, len(faceOf(triangle)) / 2);
        for (const p of triangle.p) {
            assert.ok(Math.max(Math.abs(p.x), Math.abs(p.y), Math.abs(p.z)) < Model.COORDINATE_RANGE, JSON.stringify(p));
            farthest = Math.max(farthest, len(p));
        }
    }
    t.diagnostic(`${TRIANGLES.length} triangles, the smallest ${smallest.toExponential(1)} m², the farthest corner at ${farthest.toFixed(2)} m`);
    assert.ok(smallest > 0 && farthest <= Model.MODEL_RADIUS && farthest > Model.MODEL_RADIUS - 1);
    assert.deepEqual([...new Set(TRIANGLES.map((triangle) => triangle.joint))].sort((a, b) => a - b), [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);

    // Every texel behind the last triangle, at the end of each row too, is empty.
    const used = new Uint8Array(PICTURE.w * PICTURE.h);
    for (let i = 0; i < Model.TRIANGLES; ++i) {
        const first = Math.floor(i / Model.TRIANGLES_PER_ROW) * PICTURE.w + (i % Model.TRIANGLES_PER_ROW) * 12;
        used.fill(1, first, first + 12);
    }
    assert.ok(used.every((inUse, i) => inUse || (PICTURE.px[i * 3] | PICTURE.px[i * 3 + 1] | PICTURE.px[i * 3 + 2]) === 0));
});

test("port is port: the outer truss and wings of each side, and the modules in front of the truss", (t) => {
    for (const triangle of TRIANGLES) {
        if (triangle.joint > 0)
            assert.ok(triangle.p.every((p) => isPort(triangle.joint) ? p.z < 0 : p.z > 0), "joint " + triangle.joint);
    }
    for (const wing of WINGS) {
        assert.equal(wing.side, isPort(wing.id) ? 1 : 6);
        assert.ok(isPort(wing.id) ? wing.z < 0 : wing.z > 0, "the pivot of joint " + wing.id);
    }
    // The Japanese laboratory on the port side reaches farther out than Columbus on the starboard side.
    const front = CORNERS[0].filter((p) => p.x > 5), port = -Math.min(...front.map((p) => p.z)), starboard = Math.max(...front.map((p) => p.z));
    t.diagnostic(`in front of the truss: ${port.toFixed(1)} m to port, ${starboard.toFixed(1)} m to starboard`);
    assert.ok(port > starboard + 5, port + " and " + starboard);
});

test("the cells are the darker side of each wing", () => {
    for (const wing of WINGS) {
        const brightness = (side) => {
            let area = 0, sum = 0;
            for (const triangle of TRIANGLES) {
                const face = faceOf(triangle), a = len(face);
                if (triangle.joint === wing.id && face.z / a * side > 0.8) {
                    area += a;
                    sum += a * triangle.colour.reduce((total, c) => total + c[0] + c[1] + c[2], 0) / 9;
                }
            }
            assert.ok(area > 0);
            return sum / area;
        };
        assert.ok(brightness(wing.cells) < brightness(-wing.cells) - 20, "joint " + wing.id);
    }
});

test("each corner's normal looks to the side the winding names", (t) => {
    let least = 1;
    for (const triangle of TRIANGLES) {
        const face = unit(faceOf(triangle));
        for (const n of triangle.normal)
            least = Math.min(least, dot(n, face));
    }
    t.diagnostic(`at most ${(Math.acos(least) / DEG).toFixed(1)}° between a normal and its face`);
    assert.ok(least > 0.5, "cosine " + least);
});

test("the box and the depth range hold every corner for every direction of the Sun", (t) => {
    for (const view of VIEWS) {
        const cam = Iss.modelCamera(view), box = Model.MODEL_BOX[view], origin = inPicture(cam, view, vec(0, 0, 0), 2160, 2160);
        const seen = [Infinity, Infinity, -Infinity, -Infinity], distance = len(cam.eye);
        let near = 1, far = 0;
        // Directions spread evenly over the sphere (a golden spiral).
        for (let i = 0; i < 500; ++i) {
            const z = 1 - (2 * i + 1) / 500, around = i * Math.PI * (3 - Math.sqrt(5)), r = Math.sqrt(1 - z * z);
            const matrices = Iss.jointMatrices(vec(r * Math.cos(around), r * Math.sin(around), z), WINGS);
            for (let joint = i === 0 ? 0 : 1; joint < 11; ++joint) {
                for (const corner of CORNERS[joint]) {
                    const p = turned(matrices[joint], corner), s = inPicture(cam, view, p, 2160, 2160);
                    seen[0] = Math.min(seen[0], s.x - origin.x);
                    seen[1] = Math.min(seen[1], s.y - origin.y);
                    seen[2] = Math.max(seen[2], s.x - origin.x);
                    seen[3] = Math.max(seen[3], s.y - origin.y);
                    // The depth shaders/issmodel.vert writes.
                    const depth = (dot(sub(p, cam.eye), cam.forward) - distance + Model.MODEL_RADIUS) / (2 * Model.MODEL_RADIUS);
                    near = Math.min(near, depth);
                    far = Math.max(far, depth);
                }
            }
        }
        t.diagnostic(`${view}: corners within ${seen.map((v) => v.toFixed(1)).join(", ")} px, box ${box.join(", ")}, depth ${near.toFixed(3)} to ${far.toFixed(3)}`);
        assert.ok(seen[0] >= box[0] && seen[1] >= box[1] && seen[2] <= box[2] && seen[3] <= box[3], view);
        assert.ok(seen[0] - box[0] < 3 && seen[1] - box[1] < 3 && box[2] - seen[2] < 3 && box[3] - seen[3] < 3, view + ": the box is tight");
        assert.ok(near > 0 && far < 0.999, view + ": depth " + near + " to " + far);
    }
});

test("between two pictures of the model no wing moves by much more than a pixel", (t) => {
    const step = { issChase: 2700, issAbove: 4700 };
    for (const view of VIEWS) {
        const cam = Iss.modelCamera(view);
        for (const [name, orbit, day] of DAYS) {
            let worst = 0, at = 0;
            for (let ms = day; ms < day + 93 * 60000; ms += 60000) {
                const a = Iss.jointMatrices(sunAt(orbit, ms).sun, WINGS), b = Iss.jointMatrices(sunAt(orbit, ms + step[view]).sun, WINGS);
                for (const wing of WINGS) {
                    for (const corner of CORNERS[wing.id]) {
                        const p = inPicture(cam, view, turned(a[wing.id], corner), 3840, 2160), q = inPicture(cam, view, turned(b[wing.id], corner), 3840, 2160);
                        const moved = Math.hypot(p.x - q.x, p.y - q.y);
                        if (moved > worst)
                            [worst, at] = [moved, ms];
                    }
                }
            }
            t.diagnostic(`${view}, ${name}: at most ${worst.toFixed(3)} px in ${step[view] / 1000} s, at ${new Date(at).toISOString()}`);
            assert.ok(worst <= MAX_STEP_PX, view + ", " + name + ": " + worst + " px");
        }
    }
});
