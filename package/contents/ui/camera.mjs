// SPDX-License-Identifier: MIT
//
// Camera for Earth Live: the built-in views, the camera basis over a place, the
// orientation-aware projection, the globe's screen bounds and the uniforms of the globe
// shader. Every function is pure: no clock reads, no state.
//
// Ported from Earth Now (https://github.com/Hensobo/earth-now, commit
// 3688d667ab5c31df7db08966ccb49c839b381006): updateCamera and latLonToVec in
// web/index.html, ViewPreset.builtins and ViewPreset.mirrored in app/main.swift.
// Copyright (c) 2026 Henning Sobota, MIT License. The full licence text is in the
// repository's LICENSE file. Upstream's camera smoothing (flights) is not part of this
// module.
//
// The orientation rule is this port's own (docs/renderer.md): zoom and fov refer to the
// shorter screen side, and the frame shift moves the globe by shiftX · (longer side) / 2
// sideways and shiftY · (shorter side) / 2 upwards. On a landscape frame this is exactly
// upstream's camera; a portrait frame shows the landscape composition of the same screen.
// frameGeometry() is the only place that implements the rule.
//
// The file is an ECMAScript module that Node imports natively and QML imports with
// `import "camera.mjs" as Camera`. No top-level await, no `import.meta`.
//
// Conventions: angles in degrees; vectors are plain { x, y, z } in the Earth-fixed frame
// of astronomy.mjs (y = north pole, lon 0 → +x, lon +90° east → −z); screen positions
// are item pixels with the origin at the top-left and y growing downwards.

import { latLonToVec } from "./astronomy.mjs";

// --- Constants ----------------------------------------------------------------------

const DEG = Math.PI / 180;

/** Closest camera distance from the Earth's centre, in Earth radii (upstream). */
export const MIN_DISTANCE = 1.004;
/** Latitude limit of the place under the camera, in degrees (upstream). */
export const LAT_CLAMP = 89.9;
/** Radius the globe item is sized for: upstream's atmosphere shell (ATMO), in Earth radii. */
export const ATMOSPHERE_RADIUS = 1.03;
/** Padding of the globe item around the projected atmosphere sphere, in item pixels. */
export const LIMB_MARGIN_PX = 2;

// --- Views --------------------------------------------------------------------------

const freeze = Object.freeze;

/** Upstream's mirrored variant: the frame shift and the tilt change sign. */
function mirrored(view) {
    return freeze(Object.assign({}, view, { shiftX: -view.shiftX, tilt: -view.tilt }));
}

const SIDE_VIEW = freeze({ zoom: 1.25, pitch: 0, heading: 0, tilt: 20, fov: 30, shiftX: 0.55, shiftY: 0 });

/**
 * The built-in views with upstream's exact values (ViewPreset.builtins). shiftX and
 * shiftY are upstream's x and y.
 */
export const VIEWS = freeze({
    wholeEarth: freeze({ zoom: 0.62, pitch: 0, heading: 0, tilt: 18, fov: 30, shiftX: 0, shiftY: 0 }),
    closeUp: freeze({ zoom: 2.2, pitch: 20, heading: 0, tilt: 0, fov: 30, shiftX: 0, shiftY: -0.35 }),
    horizon: freeze({ zoom: 4.2, pitch: 66, heading: 0, tilt: 0, fov: 50, shiftX: 0, shiftY: 0 }),
    sideView: SIDE_VIEW,
    sideViewMirrored: mirrored(SIDE_VIEW),
    farOut: freeze({ zoom: 0.3, pitch: 0, heading: 0, tilt: 18, fov: 30, shiftX: 0, shiftY: 0 }),
});

/** The view with the given id; unknown ids fall back to wholeEarth. */
export function viewPreset(id) {
    return Object.prototype.hasOwnProperty.call(VIEWS, id) ? VIEWS[id] : VIEWS.wholeEarth;
}

// --- Vectors ------------------------------------------------------------------------

const vec = (x, y, z) => ({ x, y, z });
const add = (a, b) => vec(a.x + b.x, a.y + b.y, a.z + b.z);
const sub = (a, b) => vec(a.x - b.x, a.y - b.y, a.z - b.z);
const scale = (a, s) => vec(a.x * s, a.y * s, a.z * s);
const dot = (a, b) => a.x * b.x + a.y * b.y + a.z * b.z;
const cross = (a, b) => vec(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x);
const normalize = (a) => scale(a, 1 / Math.hypot(a.x, a.y, a.z));

/** Rotates v about the unit axis k by angle (radians), as three.js Vector3.applyAxisAngle. */
function rotateAboutAxis(v, k, angle) {
    const c = Math.cos(angle), s = Math.sin(angle);
    return add(add(scale(v, c), scale(cross(k, v), s)), scale(k, dot(k, v) * (1 - c)));
}

// --- Camera -------------------------------------------------------------------------

/**
 * The camera over the place (lat, lon), as upstream's updateCamera for the Earth:
 * { position, forward, right, up, distance, tanHalfFov } in the Earth-fixed frame.
 * forward, right and up are orthonormal; the camera looks along forward.
 */
export function cameraBasis(params) {
    const tanHalfFov = Math.tan(params.fov * DEG / 2);
    const distance = Math.max(MIN_DISTANCE, 1 / Math.sin(Math.atan(params.zoom * tanHalfFov)));

    const n = latLonToVec(Math.max(-LAT_CLAMP, Math.min(LAT_CLAMP, params.lat)), params.lon);
    const north = normalize(sub(vec(0, 1, 0), scale(n, n.y)));
    const east = cross(north, n);
    const h = params.heading * DEG, p = params.pitch * DEG;
    const fwd = add(scale(north, Math.cos(h)), scale(east, Math.sin(h)));
    const dir = add(scale(n, -Math.cos(p)), scale(fwd, Math.sin(p)));
    const up0 = rotateAboutAxis(add(scale(n, Math.sin(p)), scale(fwd, Math.cos(p))), dir, params.tilt * DEG);

    // three.js Object3D.lookAt(position + dir) with camera.up = up0.
    const forward = normalize(dir);
    const right = normalize(cross(forward, up0));
    const up = cross(right, forward);
    return { position: scale(n, distance), forward, right, up, distance, tanHalfFov };
}

/**
 * The orientation rule. For an item of width × height pixels: the focal length
 * (pixels per unit of the camera's tangent plane), such that fov spans the shorter side,
 * and the projection centre, where the look-at direction lands: shiftX · (longer side) / 2
 * right of the item centre and shiftY · (shorter side) / 2 above it.
 */
export function frameGeometry(params, width, height) {
    const shorter = Math.min(width, height), longer = Math.max(width, height);
    const focal = shorter / 2 / Math.tan(params.fov * DEG / 2);
    return {
        focal,
        centerX: width / 2 + params.shiftX * longer / 2,
        centerY: height / 2 - params.shiftY * shorter / 2,
    };
}

/**
 * Item-pixel position of an Earth-fixed point: { x, y, inFront }. inFront is false for
 * points at or behind the camera plane, whose x and y are then not meaningful.
 */
export function projectToScreen(point, params, width, height) {
    const cam = cameraBasis(params);
    const frame = frameGeometry(params, width, height);
    const v = sub(point, cam.position);
    const depth = dot(v, cam.forward);
    const a = dot(v, cam.right) / depth, b = dot(v, cam.up) / depth;
    return { x: frame.centerX + a * frame.focal, y: frame.centerY - b * frame.focal, inFront: depth > 0 };
}

/** Item-pixel position of a geographic point on the unit sphere (see projectToScreen). */
export function latLonToScreen(lat, lon, params, width, height) {
    return projectToScreen(latLonToVec(lat, lon), params, width, height);
}

const EMPTY_RECT = freeze({ x: 0, y: 0, width: 0, height: 0 });

/**
 * Visible range of tangent-plane coordinates along one screen axis for a sphere whose
 * centre is (lateral, depth) in the plane of that axis and the view direction. The two
 * planes through the eye that contain the other screen axis and touch the sphere make
 * angles atan2(lateral, depth) ± asin(radius / L) with the view direction. Returns
 * { lo, hi } in tangent units (±Infinity where a tangent plane reaches ±90°), or null
 * when the sphere lies entirely behind the camera along this axis.
 */
function axisRange(lateral, depth, radius) {
    const length = Math.hypot(lateral, depth);
    if (length <= radius)
        return { lo: -Infinity, hi: Infinity };
    const centre = Math.atan2(lateral, depth), half = Math.asin(radius / length);
    const lo = centre - half, hi = centre + half;
    if (lo >= Math.PI / 2 || hi <= -Math.PI / 2)
        return null;
    return {
        lo: lo <= -Math.PI / 2 ? -Infinity : Math.tan(lo),
        hi: hi >= Math.PI / 2 ? Infinity : Math.tan(hi),
    };
}

/**
 * The integer item-pixel rectangle { x, y, width, height } that holds the projection of
 * the sphere of the given radius around the Earth's centre (default: the atmosphere
 * shell), padded by LIMB_MARGIN_PX and clamped to the item. Empty (all zero) when nothing
 * of the sphere is on screen or the item has no area; the whole item when the camera is
 * inside the sphere.
 */
export function globeScreenRect(params, width, height, radius = ATMOSPHERE_RADIUS) {
    if (!(width > 0 && height > 0))
        return EMPTY_RECT;
    const cam = cameraBasis(params);
    const frame = frameGeometry(params, width, height);
    const centre = scale(cam.position, -1);
    const cx = dot(centre, cam.right), cy = dot(centre, cam.up), cz = dot(centre, cam.forward);

    let left = 0, top = 0, right = width, bottom = height;
    if (Math.hypot(cx, cy, cz) > radius) {
        const horizontal = axisRange(cx, cz, radius), vertical = axisRange(cy, cz, radius);
        if (!horizontal || !vertical)
            return EMPTY_RECT;
        const f = frame.focal;
        if (horizontal.lo > -Infinity) left = Math.max(left, Math.floor(frame.centerX + horizontal.lo * f - LIMB_MARGIN_PX));
        if (horizontal.hi < Infinity) right = Math.min(right, Math.ceil(frame.centerX + horizontal.hi * f + LIMB_MARGIN_PX));
        if (vertical.hi < Infinity) top = Math.max(top, Math.floor(frame.centerY - vertical.hi * f - LIMB_MARGIN_PX));
        if (vertical.lo > -Infinity) bottom = Math.min(bottom, Math.ceil(frame.centerY - vertical.lo * f + LIMB_MARGIN_PX));
    }
    if (right <= left || bottom <= top)
        return EMPTY_RECT;
    return { x: left, y: top, width: right - left, height: bottom - top };
}

// --- Shader uniforms ----------------------------------------------------------------

const finiteOr = (value, fallback) => (Number.isFinite(value) ? value : fallback);

/**
 * The uniforms of shaders/earth.frag for a globe item at rect (item pixels, usually
 * globeScreenRect) inside an item of width × height:
 * - camPos, camForward, camRight, camUp: the camera (unit vectors except camPos);
 * - planeMap { x, y, z, w }: the tangent-plane coordinates (a, b) of the rect's top-left
 *   corner (x, y) and their change across the rect (z, w), so that
 *   (a, b) = planeMap.xy + qt_TexCoord0 · planeMap.zw and the view ray is
 *   camForward + a · camRight + b · camUp;
 * - planePerPixel: the tangent-plane size of one device pixel;
 * - sunDir: the unit direction to the Sun, passed through.
 * Every value is finite, also for an empty rect or an item without area.
 */
export function shaderUniforms({ params, sunDir, width, height, devicePixelRatio, rect }) {
    const cam = cameraBasis(params);
    const frame = frameGeometry(params, width, height);
    const f = frame.focal > 0 && Number.isFinite(frame.focal) ? frame.focal : 1;
    const dpr = devicePixelRatio > 0 ? devicePixelRatio : 1;
    return {
        camPos: cam.position,
        camForward: cam.forward,
        camRight: cam.right,
        camUp: cam.up,
        planeMap: {
            x: finiteOr((rect.x - frame.centerX) / f, 0),
            y: finiteOr((frame.centerY - rect.y) / f, 0),
            z: finiteOr(rect.width / f, 0),
            w: finiteOr(-rect.height / f, 0),
        },
        planePerPixel: 1 / (f * dpr),
        sunDir: vec(sunDir.x, sunDir.y, sunDir.z),
    };
}
