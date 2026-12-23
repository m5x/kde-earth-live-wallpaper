// SPDX-License-Identifier: MIT
// Builds the shipped model of the International Space Station from NASA's original (docs/development.md
// "The station's model"):
//
//     nix develop --command node tools/build-iss-model.mjs [target]
//
// target: the triangles aimed at (default TARGET below); the result has a few less.
// Inputs, both in the git-ignored .scratch/iss-model/, prepared by hand with the commands of
// docs/development.md (this tool makes no network request):
// - iss-original.glb, NASA's "International Space Station (ISS) (D) (IGOAL)" of
//   https://github.com/nasa/NASA-3D-Resources at SOURCE_COMMIT, checked against SOURCE_SHA256 before
//   anything else is done;
// - npm/, the packages of tools/iss-model/package-lock.json.
// Writes package/contents/textures/iss-model.png and package/contents/data/iss-model.mjs, or nothing
// when a check fails. The same inputs always give byte-identical outputs. Never part of the gate.
//
// Steps: drop the small parts with everything that hangs on them; undo the file's mirroring (x negated);
// scale the truss to 109 m; turn round the triangles wound against their normals, which the renderer's
// culling would otherwise show inside out; per joint weld the corners, average the texture under each
// triangle and then over the triangles of a corner, and simplify; corner normals from the reduced faces.
//
// DROP, the list of small parts, and the 109 m of the truss are from Earth Now
// (https://github.com/Hensobo/earth-now, commit 3688d667ab5c31df7db08966ccb49c839b381006,
// design/iss/optimize.mjs and web/iss.js loadModel), Copyright (c) 2026 Henning Sobota, MIT License. The
// full licence text is in the repository's LICENSE file.
import { createHash } from "node:crypto";
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { createRequire } from "node:module";
import { dirname, join, relative } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

import { ISS_VIEWS, jointMatrices, modelCamera, viewFocal } from "../package/contents/ui/iss.mjs";

const SOURCE_COMMIT = "11ebb4ee043715aefbba6aeec8a61746fad67fa7";
const SOURCE_SHA256 = "57cecfaf332efb2127d07796c4b65ca570d95a11516c8e046feb5a12efee491d";
const TARGET = 10900;
/** The most triangles one GridMesh can hold: 65536 vertices (16-bit indices), 6 a triangle. */
const MAX_TRIANGLES = 10922;
/** The largest error allowed against NASA's model, metres. */
const MAX_ERROR = 0.4;

const DROP = /Details|Handrail|Connector|GITAI|Payload_|STP|ESP\d|ORU|Ikarus|Workstation|CRPCM|Lettering|Antenna|m-NLP|EMIT|i-SEEP/i;
const TRUSS_LENGTH = 109;
/** The joints in the table's order (package/contents/ui/iss.mjs "The station's model"). */
const JOINTS = ["body", "PORT_ALPHA_ROT", "PORT_BETA_ROT_2A", "PORT_BETA_ROT_4A", "PORT_BETA_ROT_2B", "PORT_BETA_ROT_4B",
    "STBD_ALPHA_ROT", "STBD_BETA_ROT_1A", "STBD_BETA_ROT_3A", "STBD_BETA_ROT_1B", "STBD_BETA_ROT_3B"];
const PORT_TRUSS = 1, STARBOARD_TRUSS = 6;
const isTruss = (joint) => joint === PORT_TRUSS || joint === STARBOARD_TRUSS;
/** The share of the triangles a joint gets. */
const shareOf = (joint) => joint === 0 ? 0.62 : isTruss(joint) ? 0.09 : 0.025;
/** The sign of z a wing's cells look along in the file's pose. */
const cellsOf = (joint) => joint < STARBOARD_TRUSS ? 1 : -1;

// The table: TEXELS RGB texels a triangle, PER_ROW triangles a row. Per corner x, y and z as 16 bits
// over ±RANGE m (high byte first), the normal as an octahedral byte pair, joint × 20 and the sRGB colour.
const WIDTH = 2048, PER_ROW = 170, TEXELS = 12, RANGE = 64, JOINT_STEP = 20;

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const scratch = join(root, ".scratch", "iss-model");
const sourcePath = join(scratch, "iss-original.glb"), packages = join(scratch, "npm");
const picturePath = join(root, "package", "contents", "textures", "iss-model.png");
const modulePath = join(root, "package", "contents", "data", "iss-model.mjs");

function fail(message) {
    console.error(`build-iss-model: FAIL: ${message}`);
    process.exit(1);
}

const sha256 = (bytes) => createHash("sha256").update(bytes).digest("hex");

// --- Inputs -----------------------------------------------------------------------------------

const target = process.argv.length > 2 ? Number(process.argv[2]) : TARGET;
if (!Number.isInteger(target) || target < 1000 || target > 100000)
    fail(`the target must be a whole number of triangles, 1000 to 100000, not ${process.argv[2]}`);
if (!existsSync(sourcePath))
    fail(`${relative(root, sourcePath)} is missing; docs/development.md "The station's model" has the commands that fetch it`);
const source = readFileSync(sourcePath);
if (sha256(source) !== SOURCE_SHA256)
    fail(`${relative(root, sourcePath)} has the SHA-256 ${sha256(source)}, not ${SOURCE_SHA256}`);
if (!existsSync(join(packages, "node_modules")))
    fail(`${relative(root, packages)}/node_modules is missing; docs/development.md "The station's model" has the commands that install it`);

const require = createRequire(join(packages, "package.json"));
const load = (name) => import(pathToFileURL(require.resolve(name)).href);
const { NodeIO } = await load("@gltf-transform/core");
const { ALL_EXTENSIONS } = await load("@gltf-transform/extensions");
const { default: draco } = await load("draco3dgltf");
const { MeshoptSimplifier } = await load("meshoptimizer");
const { default: sharp } = await load("sharp");
await MeshoptSimplifier.ready;

const document = await new NodeIO().registerExtensions(ALL_EXTENSIONS)
    .registerDependencies({ "draco3d.decoder": await draco.createDecoderModule() }).readBinary(source);

// --- Vectors ------------------------------------------------------------------------------------

const sub = (a, b) => [a[0] - b[0], a[1] - b[1], a[2] - b[2]];
const dot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
const cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
/** The normal of a triangle by its winding, as long as twice its area. */
const faceOf = (p) => cross(sub(p[1], p[0]), sub(p[2], p[0]));
const unit = (v) => {
    const l = Math.hypot(...v) || 1;
    return v.map((x) => x / l);
};
/** A glTF world matrix (column-major) applied to a point, and to a direction. */
const place = (m, p) => [0, 1, 2].map((k) => m[k] * p[0] + m[4 + k] * p[1] + m[8 + k] * p[2] + m[12 + k]);
const turn = (m, d) => [0, 1, 2].map((k) => m[k] * d[0] + m[4 + k] * d[1] + m[8 + k] * d[2]);

const toLinear = (c) => c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
const toSrgb = (c) => c <= 0.0031308 ? c * 12.92 : 1.055 * c ** (1 / 2.4) - 0.055;

// --- NASA's file: the kept triangles in metres of the model frame ------------------------------------

/** The kept primitives with their joint, and the pivots of the joints, in the file's own coordinates. */
const primitives = [], pivots = new Array(JOINTS.length).fill(null);
let dropped = 0;
function walk(node, joint, path) {
    const name = node.getName(), matrix = node.getWorldMatrix();
    if (DROP.test(name)) {
        ++dropped;
        return;
    }
    if (/_ALPHA_ROT|_BETA_ROT_/.test(name)) {
        joint = JOINTS.indexOf(name);
        if (joint < 0 || pivots[joint] !== null)
            fail(`unexpected joint ${name}`);
        pivots[joint] = place(matrix, [0, 0, 0]);
    }
    const here = path + "/" + name;
    for (const primitive of node.getMesh()?.listPrimitives() ?? [])
        primitives.push({ joint: joint, matrix: matrix, primitive: primitive, path: here });
    node.listChildren().forEach((child) => walk(child, joint, here));
}
document.getRoot().listScenes()[0].listChildren().forEach((node) => walk(node, 0, ""));
JOINTS.forEach((name, joint) => {
    if (joint > 0 && pivots[joint] === null)
        fail(`the file has no joint ${name}`);
});

/** The colour textures as RGB bytes; their alpha is not used. */
const images = new Map();
async function imageOf(texture) {
    if (!images.has(texture)) {
        const { data, info } = await sharp(Buffer.from(texture.getImage())).toColourspace("srgb").removeAlpha().raw().toBuffer({ resolveWithObject: true });
        if (info.channels !== 3)
            fail(`a texture has ${info.channels} channels`);
        images.set(texture, { width: info.width, height: info.height, data: data });
    }
    return images.get(texture);
}

let zMin = Infinity, zMax = -Infinity;
for (const p of primitives) {
    const positions = p.primitive.getAttribute("POSITION");
    p.points = Array.from({ length: positions.getCount() }, (_, i) => place(p.matrix, positions.getElement(i, [])));
    for (const point of p.points) {
        zMin = Math.min(zMin, point[2]);
        zMax = Math.max(zMax, point[2]);
    }
}
const metres = TRUSS_LENGTH / (zMax - zMin);
/** The file's coordinates in the model frame: x negated, because the file is a mirror image. */
const unmirror = (v) => [-v[0], v[1], v[2]];
const toModel = (v) => unmirror(v).map((x) => x * metres);

/** The points of a triangle at which its texture is read, as weights of its first two corners. */
const SAMPLES = [];
for (let i = 0; i < 8; ++i) {
    for (let j = 0; j < 8 - i; ++j)
        SAMPLES.push([(i + 0.3) / 8, (j + 0.3) / 8]);
}
/** The mean linear colour of the triangle with the texture coordinates uv: the texture averaged in sRGB. */
function meanColour(image, uv, factor) {
    const sum = [0, 0, 0];
    for (const [a, b] of SAMPLES) {
        const c = 1 - a - b, u = uv[0][0] * a + uv[1][0] * b + uv[2][0] * c, v = uv[0][1] * a + uv[1][1] * b + uv[2][1] * c;
        const x = Math.min(image.width - 1, Math.floor((u - Math.floor(u)) * image.width));
        const y = Math.min(image.height - 1, Math.floor((v - Math.floor(v)) * image.height));
        for (let k = 0; k < 3; ++k)
            sum[k] += image.data[(y * image.width + x) * 3 + k];
    }
    return sum.map((s, k) => toLinear(s / SAMPLES.length / 255) * factor[k]);
}

/** Per joint the triangles { p, n, c, area } and the names that lead to them. */
const parts = JOINTS.map(() => []);
let reversed = 0;
for (const { joint, matrix, primitive, points, path } of primitives) {
    const normals = primitive.getAttribute("NORMAL"), coordinates = primitive.getAttribute("TEXCOORD_0"), indices = primitive.getIndices();
    const material = primitive.getMaterial(), texture = material.getBaseColorTexture(), factor = material.getBaseColorFactor();
    if (primitive.getMode() !== 4 || normals === null || indices === null || (texture !== null && coordinates === null))
        fail(`${path} is not a list of triangles with indices, normals and texture coordinates`);
    const image = texture === null ? null : await imageOf(texture);
    const model = points.map(toModel), directions = points.map((_, i) => unit(unmirror(turn(matrix, normals.getElement(i, [])))));
    for (let i = 0; i < indices.getCount(); i += 3) {
        let corners = [0, 1, 2].map((k) => indices.getScalar(i + k));
        const face = faceOf(corners.map((k) => model[k]));
        if (corners.reduce((sum, k) => sum + dot(face, directions[k]), 0) < 0) {
            corners = [corners[0], corners[2], corners[1]];
            ++reversed;
        }
        parts[joint].push({
            p: corners.map((k) => model[k]), n: corners.map((k) => directions[k]), area: Math.hypot(...face) / 2, path: path,
            c: image === null ? factor.slice(0, 3) : meanColour(image, corners.map((k) => coordinates.getElement(k, [])), factor),
        });
    }
}
console.log(`NASA's model: ${dropped} small parts dropped, ${parts.reduce((n, list) => n + list.length, 0)} triangles kept, `
    + `${reversed} of them wound against their normals and turned round`);

// --- Reduction -----------------------------------------------------------------------------------------

const quantised = (v) => Math.round((v + RANGE) / (2 * RANGE) * 65535);
const stored = (v) => quantised(v) / 65535 * 2 * RANGE - RANGE;

/** Welds and simplifies the triangles of a joint: { triangles: [{ joint, p, c, face }], error (m) }. */
function reduce(joint) {
    const index = new Map(), position = [], colour = [], weight = [], indices = [];
    for (const t of parts[joint]) {
        const area = t.area + 1e-6;
        for (let k = 0; k < 3; ++k) {
            // Corners within 5 mm whose normals round to the same direction are one.
            const key = t.p[k].map((x) => Math.round(x * 200)).join() + "|" + t.n[k].map((x) => Math.round(x)).join();
            let i = index.get(key);
            if (i === undefined) {
                i = weight.length;
                index.set(key, i);
                position.push(...t.p[k]);
                colour.push(0, 0, 0);
                weight.push(0);
            }
            for (let q = 0; q < 3; ++q)
                colour[i * 3 + q] += t.c[q] * area;
            weight[i] += area;
            indices.push(i);
        }
    }
    // The simplifier sees the square root of the colour, near to how different two colours look.
    const positions = new Float32Array(position), roots = new Float32Array(colour.map((c, i) => Math.sqrt(c / weight[Math.floor(i / 3)])));
    const extent = MeshoptSimplifier.getScale(positions, 3), wanted = Math.min(indices.length, Math.round(target * shareOf(joint)) * 3);
    const [kept, error] = MeshoptSimplifier.simplifyWithAttributes(new Uint32Array(indices), positions, 3, roots, 3, [0.6, 0.6, 0.6], null,
        wanted, MAX_ERROR / extent, ["Prune", "Permissive"]);
    const triangles = [];
    for (let i = 0; i < kept.length; i += 3) {
        const corners = [kept[i], kept[i + 1], kept[i + 2]], p = corners.map((k) => Array.from(positions.subarray(k * 3, k * 3 + 3), stored));
        const face = faceOf(p);
        // Without area as the table stores it.
        if (Math.hypot(...face) / 2 >= 1e-5)
            triangles.push({ joint: joint, p: p, c: corners.map((k) => Array.from(roots.subarray(k * 3, k * 3 + 3), (c) => c * c)), face: face });
    }
    return { triangles: triangles, error: error * extent };
}

const triangles = [];
let largest = 0;
JOINTS.forEach((name, joint) => {
    const result = reduce(joint);
    triangles.push(...result.triangles);
    largest = Math.max(largest, result.error);
    console.log(`  ${name}: ${parts[joint].length} -> ${result.triangles.length} triangles, error ${result.error.toFixed(3)} m`);
});
console.log(`triangles: ${triangles.length}, largest error ${largest.toFixed(3)} m`);

// Corner normals: the mean of the faces that meet there and lie within 40° of the corner's own, by area.
const cornerKey = (t, p) => t.joint + ":" + p.map(quantised).join();
const meeting = new Map();
for (const t of triangles) {
    for (const p of t.p) {
        const key = cornerKey(t, p);
        meeting.has(key) ? meeting.get(key).push(t) : meeting.set(key, [t]);
    }
}
for (const t of triangles) {
    t.n = t.p.map((p) => {
        const sum = [0, 0, 0];
        for (const other of meeting.get(cornerKey(t, p))) {
            if (dot(unit(other.face), unit(t.face)) > Math.cos(40 * Math.PI / 180))
                other.face.forEach((x, k) => { sum[k] += x; });
        }
        return unit(sum);
    });
}

// --- What the wallpaper needs to know of the mesh --------------------------------------------------------

const wings = JOINTS.map((name, id) => {
    const [x, y, z] = id === 0 ? [0, 0, 0] : toModel(pivots[id]).map((v) => Number(v.toFixed(4)));
    return { id: id, side: id < STARBOARD_TRUSS ? PORT_TRUSS : STARBOARD_TRUSS, x: x, y: y, z: z, cells: cellsOf(id) };
}).filter((wing) => wing.id !== 0 && !isTruss(wing.id));

/** The model's corners of each joint, each place once. */
const corners = JOINTS.map((_, joint) => {
    const places = new Map();
    for (const t of triangles) {
        if (t.joint === joint)
            t.p.forEach((p) => places.set(p.join(), p));
    }
    return [...places.values()];
});
const farthest = Math.max(...corners.flat().map((p) => Math.hypot(...p)));
const coordinate = Math.max(...corners.flat(2).map(Math.abs));

/** The box around the model's picture for every direction of the Sun, in steps of 1° (MODEL_BOX). */
function boxOf(view) {
    const cam = modelCamera(view), focal = viewFocal(view, 2160, 2160), box = [Infinity, Infinity, -Infinity, -Infinity];
    const list = (v) => [v.x, v.y, v.z];
    const eye = list(cam.eye), forward = list(cam.forward), right = list(cam.right), up = list(cam.up);
    const screen = (d) => [dot(d, right) / dot(d, forward) * focal, -dot(d, up) / dot(d, forward) * focal];
    const origin = screen(eye.map((x) => -x));
    const add = (p) => {
        const [x, y] = screen(sub(p, eye));
        box[0] = Math.min(box[0], x - origin[0]);
        box[1] = Math.min(box[1], y - origin[1]);
        box[2] = Math.max(box[2], x - origin[0]);
        box[3] = Math.max(box[3], y - origin[1]);
    };
    corners[0].forEach(add);
    for (let height = -90; height <= 90; ++height) {
        for (let around = 0; around < 360; ++around) {
            const h = height * Math.PI / 180, a = around * Math.PI / 180;
            const matrices = jointMatrices({ x: Math.cos(h) * Math.cos(a), y: Math.cos(h) * Math.sin(a), z: Math.sin(h) }, wings);
            for (let joint = 1; joint < JOINTS.length; ++joint) {
                // The trusses turn with the angle around alone.
                if (isTruss(joint) && height !== 0)
                    continue;
                const m = matrices[joint];
                for (const p of corners[joint])
                    add([m[0] * p[0] + m[1] * p[1] + m[2] * p[2] + m[3], m[4] * p[0] + m[5] * p[1] + m[6] * p[2] + m[7], m[8] * p[0] + m[9] * p[1] + m[10] * p[2] + m[11]]);
            }
        }
    }
    return [Math.floor(box[0]), Math.floor(box[1]), Math.ceil(box[2]), Math.ceil(box[3])];
}

// --- Checks ------------------------------------------------------------------------------------------------

const meanSrgb = (list) => {
    const area = list.reduce((sum, t) => sum + Math.hypot(...t.face), 0);
    return [0, 1, 2].map((k) => toSrgb(list.reduce((sum, t) => sum + Math.hypot(...t.face) * (t.c[0][k] + t.c[1][k] + t.c[2][k]) / 3, 0) / area) * 255);
};
for (const wing of wings) {
    const side = (sign) => triangles.filter((t) => t.joint === wing.id && unit(t.face)[2] * sign > 0.8);
    const cells = meanSrgb(side(wing.cells)), back = meanSrgb(side(-wing.cells)), text = (c) => c.map((x) => x.toFixed(0)).join(", ");
    console.log(`  ${JOINTS[wing.id]}: pivot ${wing.x}, ${wing.y}, ${wing.z}; cells along ${wing.cells > 0 ? "+z" : "−z"} sRGB ${text(cells)}; back ${text(back)}`);
    if (!(cells.reduce((a, b) => a + b) < back.reduce((a, b) => a + b)))
        fail(`the side named as the cells of ${JOINTS[wing.id]} is not the darker one`);
}
for (const [name, where] of [["PMA2", "+x, forward"], ["Zvezda", "−x, aft"], ["JEM", "−z, port"], ["Columbus", "+z, starboard"]]) {
    const list = parts[0].filter((t) => t.path.split("/").some((part) => part.startsWith(name))), area = list.reduce((sum, t) => sum + t.area, 0);
    if (list.length === 0)
        fail(`the file has no part ${name}`);
    const mean = [0, 1, 2].map((k) => list.reduce((sum, t) => sum + t.area * (t.p[0][k] + t.p[1][k] + t.p[2][k]) / 3, 0) / area);
    console.log(`  ${name} (${where}): ${mean.map((x) => x.toFixed(1)).join(", ")} m`);
}
console.log(`farthest corner ${farthest.toFixed(2)} m from the origin, largest coordinate ${coordinate.toFixed(2)} m`);
if (triangles.length > MAX_TRIANGLES)
    fail(`${triangles.length} triangles are more than the ${MAX_TRIANGLES} of one mesh; use a smaller target`);
if (!(largest <= MAX_ERROR))
    fail(`the error of ${largest.toFixed(3)} m is larger than ${MAX_ERROR} m`);
if (!(coordinate < RANGE))
    fail(`a coordinate of ${coordinate.toFixed(2)} m leaves ±${RANGE} m`);
JOINTS.forEach((name, joint) => {
    if (corners[joint].length === 0)
        fail(`no triangle is left of ${name}`);
});

// --- Outputs ----------------------------------------------------------------------------------------------

/** The octahedral map of a unit vector as two bytes. */
function octahedral(n) {
    const s = Math.abs(n[0]) + Math.abs(n[1]) + Math.abs(n[2]);
    let x = n[0] / s, y = n[1] / s;
    if (n[2] < 0)
        [x, y] = [(1 - Math.abs(y)) * (x < 0 ? -1 : 1), (1 - Math.abs(x)) * (y < 0 ? -1 : 1)];
    return [x, y].map((v) => Math.round((v * 0.5 + 0.5) * 255));
}

const height = Math.ceil(triangles.length / PER_ROW), pixels = Buffer.alloc(WIDTH * height * 3);
triangles.forEach((t, i) => {
    const offset = (Math.floor(i / PER_ROW) * WIDTH + (i % PER_ROW) * TEXELS) * 3;
    t.p.forEach((p, k) => {
        const [x, y, z] = p.map(quantised);
        pixels.set([x >> 8, x & 255, y >> 8, y & 255, z >> 8, z & 255, ...octahedral(t.n[k]), t.joint * JOINT_STEP,
            ...t.c[k].map((c) => Math.round(Math.max(0, Math.min(1, toSrgb(c))) * 255))], offset + k * 12);
    });
});
const picture = await sharp(pixels, { raw: { width: WIDTH, height: height, channels: 3 } }).png({ compressionLevel: 9 }).toBuffer();

const boxes = Object.keys(ISS_VIEWS).map((view) => [view, boxOf(view)]);
const text = `// SPDX-License-Identifier: MIT
// How to read ../textures/iss-model.png, the mesh of the International Space Station's model, and what the
// renderer needs to know of it (docs/renderer.md "The space station's model").
// Generated by tools/build-iss-model.mjs; do not edit (docs/development.md "The station's model").
// Source: NASA, International Space Station (ISS) (D) (IGOAL), https://github.com/nasa/NASA-3D-Resources
// commit ${SOURCE_COMMIT}, SHA-256
// ${SOURCE_SHA256} (CREDITS.md).
//
// The model frame: metres, x = flight direction, y = zenith, z = starboard (../ui/iss.mjs). The table holds
// TRIANGLES triangles, TRIANGLES_PER_ROW a row, 12 RGB texels each, 4 a corner: x, y and z as 16 bits
// (high byte first) over ±COORDINATE_RANGE, the normal as an octahedral byte pair, the joint times
// ${JOINT_STEP}, and the sRGB colour. The rows end with zero texels.
export const TRIANGLES = ${triangles.length};
export const TABLE_WIDTH = ${WIDTH};
export const TABLE_HEIGHT = ${height};
export const TRIANGLES_PER_ROW = ${PER_ROW};
export const COORDINATE_RANGE = ${RANGE};
// The wings: the joint of each, the joint of its truss, the pivot of its mast and the sign of z its cells
// look along, in the table's pose.
export const WINGS = Object.freeze([
${wings.map((w) => `    Object.freeze({ id: ${w.id}, side: ${w.side}, x: ${w.x}, y: ${w.y}, z: ${w.z}, cells: ${w.cells} }),`).join("\n")}
]);
// The radius of the sphere around the origin that holds every corner in the table's pose, whole metres.
export const MODEL_RADIUS = ${Math.ceil(farthest)};
// Where the model lies in the picture of an ISS view for every direction of the Sun: left, top, right and
// bottom around the station's point, pixels at a shorter side of 2160.
export const MODEL_BOX = Object.freeze({
${boxes.map(([view, box]) => `    ${view}: Object.freeze([${box.join(", ")}]),`).join("\n")}
});
`;
for (const [view, box] of boxes)
    console.log(`  ${view}: every pose within ${box.join(", ")} px, ${box[2] - box[0]}×${box[3] - box[1]} px`);

writeFileSync(picturePath, picture);
writeFileSync(modulePath, text);
for (const [path, bytes] of [[picturePath, picture], [modulePath, Buffer.from(text)]])
    console.log(`${relative(root, path)}: ${bytes.length} bytes, SHA-256 ${sha256(bytes)}`);
console.log(`table ${WIDTH}×${height}`);
