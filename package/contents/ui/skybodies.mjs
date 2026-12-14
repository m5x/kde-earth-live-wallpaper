// SPDX-License-Identifier: MIT
//
// The Moon and the planets in the night sky of Earth Live: where they stand as seen from the
// camera, how large and how bright they are, whether the Earth hides them, the uniforms of the
// Moon's disc (shaders/body.frag), the star images of the planets' points (shaders/skypoint.frag),
// the anchors of their names (skylayout.mjs) and how fast the Moon's image moves (the scheduler's
// Moon day term, pacing.mjs). SkyBodies.qml and RedrawScheduler.qml call it on scheduler updates.
//
// Sources:
// - Ported from Earth Now (https://github.com/Hensobo/earth-now, commit
//   3688d667ab5c31df7db08966ccb49c839b381006, web/index.html): the Moon's lighting constants
//   (moonMat: rough 0.55, the night-side ambient), latLonToVec. Copyright (c) 2026 Henning Sobota,
//   MIT License. The full licence text is in the repository's LICENSE file.
// - The positions, rotations, radii and distances of the Moon and the planets are the "Other
//   bodies" functions of ./astronomy.mjs; the sky matrix is ./sky.mjs skyMatrix.
// - The star image of a planet mirrors shaders/stars.vert (lum, peak, size, flux, sigma, radius,
//   MIN_FLUX), so a planet looks like a star of its magnitude.
// - The visual magnitudes follow Astronomy Engine by Don Cross (commit
//   865d3da7d8112bbc7911238052c6af4aaf877181, source/js/astronomy.js: MoonMagnitude,
//   VisualMagnitude and SaturnMagnitude), MIT License, Copyright (c) 2019-2025 Don Cross: the
//   polynomials in the phase angle after Hilton 2005 and the Astronomical Almanac, the Moon's
//   phase law, and Saturn's ring term after Paul Schlyter. Saturn's ring tilt is taken from the
//   J2000 ecliptic. Credits in CREDITS.md.
//
// The file is an ECMAScript module that Node imports natively and QML imports with
// `import "skybodies.mjs" as SkyBodies`. It imports ./astronomy.mjs, ./sky.mjs, ./camera.mjs and
// ./shadow.mjs (Danjon's enlargement) only. No top-level await, no `import.meta`, no object spread. Every function is pure: no clock
// reads, no state. Time arguments are a Date or a finite number of milliseconds since the Unix
// epoch (UTC), validated by astronomy.mjs (TypeError); an unknown body name throws RangeError.
//
// Conventions: angles in degrees; vectors are plain { x, y, z } in the Earth-fixed frame of
// astronomy.mjs (y = north pole, lon 0 → +x, lon +90° east → −z), in Earth radii of 6378.137 km;
// item pixels as camera.mjs uses them (origin top-left, y down); device pixels are item pixels
// times the device pixel ratio. See docs/renderer.md "The Moon and the planets" and
// docs/development.md "Sky bodies module".

import { AU_KM, BODY_IDS, BODY_RADII_KM, DEG, bodyState, bodyToIcrf, daysSinceJ2000, latLonToVec, moonPositionEarthFixed, planetGeocentricJ2000 } from "./astronomy.mjs";
import { skyMatrix } from "./sky.mjs";
import { cameraBasis, frameGeometry } from "./camera.mjs";
import { DANJON_ENLARGEMENT } from "./shadow.mjs";

// --- Constants ------------------------------------------------------------------------

const EARTH_RADIUS_KM = BODY_RADII_KM.earth;
const AU_EARTH_RADII = AU_KM / EARTH_RADIUS_KM;

/** Every body of the night sky: the Moon, then Mercury to Neptune (astronomy.mjs BODY_IDS). */
export const SKY_BODY_IDS = BODY_IDS;
/** The seven planets, drawn as points. */
export const PLANET_IDS = Object.freeze(BODY_IDS.filter((name) => name !== "moon"));
/** The Moon's radius in Earth radii. */
export const MOON_K = BODY_RADII_KM.moon / EARTH_RADIUS_KM;
/** Padding of the Moon's rect around its projected disc, item pixels (as camera.mjs LIMB_MARGIN_PX). */
export const MOON_RECT_PAD_PX = 2;
/** Upstream's moonMat: the Minnaert exponent and the night-side ambient colour (linear). */
export const MOON_ROUGH = 0.55;
export const MOON_AMBIENT = Object.freeze([0.0045, 0.006, 0.009]);
/** The planets' colours (linear RGB), multiplied by their star image's light. */
export const PLANET_COLOURS = Object.freeze({
    mercury: Object.freeze([1, 0.95, 0.88]),
    venus: Object.freeze([1, 0.97, 0.9]),
    mars: Object.freeze([1, 0.72, 0.5]),
    jupiter: Object.freeze([1, 0.95, 0.85]),
    saturn: Object.freeze([1, 0.92, 0.75]),
    uranus: Object.freeze([0.8, 0.95, 1]),
    neptune: Object.freeze([0.7, 0.8, 1]),
});

// The star image of shaders/stars.vert.
/** The smallest sigma of a star's Gaussian, logical pixels (StarField.qml minSigmaPx). */
export const MIN_SIGMA_PX = 0.7;
/** A point whose flux is below this adds no visible light and is not drawn (stars.vert MIN_FLUX). */
export const MIN_FLUX = 1e-4;
const SPRITE_K = 1.4977488;
const FWHM_PER_SIGMA = 2.35482;
const SPRITE_FWHM = 0.675;
const CUTOFF = 1024;

// Astronomy Engine: the Moon's mean distance (km) of MoonMagnitude, Saturn's ring plane of
// SaturnMagnitude, the J2000 obliquity.
const MOON_MEAN_DISTANCE_AU = 385000.6 / AU_KM;
const SATURN_RING_TILT_DEG = 28.06;
const OBLIQUITY_J2000 = 23.4392911 * DEG;
// VisualMagnitude: c0 + c1·x + c2·x² + c3·x³ with x = phase angle / 100°.
const MAGNITUDE_POLYNOMIALS = {
    mercury: [-0.60, 4.98, -4.88, 3.02],
    venus: [-4.47, 1.03, 0.57, 0.13],
    venusLarge: [0.98, -1.02, 0, 0],
    mars: [-1.52, 1.60, 0, 0],
    jupiter: [-9.40, 0.50, 0, 0],
    uranus: [-7.19, 0.25, 0, 0],
    neptune: [-6.87, 0, 0, 0],
};
// Venus switches to its second polynomial at this phase angle.
const VENUS_SWITCH_DEG = 163.6;

// --- Helpers --------------------------------------------------------------------------

const vec = (x, y, z) => ({ x: x, y: y, z: z });
const sub = (a, b) => vec(a.x - b.x, a.y - b.y, a.z - b.z);
const scale = (a, s) => vec(a.x * s, a.y * s, a.z * s);
const dot = (a, b) => a.x * b.x + a.y * b.y + a.z * b.z;
const length = (a) => Math.hypot(a.x, a.y, a.z);
const cross = (a, b) => vec(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x);

function apply(m, v) {
    return vec(m[0] * v.x + m[1] * v.y + m[2] * v.z, m[3] * v.x + m[4] * v.y + m[5] * v.z, m[6] * v.x + m[7] * v.y + m[8] * v.z);
}

function applyTransposed(m, v) {
    return vec(m[0] * v.x + m[3] * v.y + m[6] * v.z, m[1] * v.x + m[4] * v.y + m[7] * v.z, m[2] * v.x + m[5] * v.y + m[8] * v.z);
}

/** a · b for two row-major 3×3 matrices. */
function multiply(a, b) {
    const out = [];
    for (let r = 0; r < 3; ++r)
        for (let c = 0; c < 3; ++c)
            out.push(a[3 * r] * b[c] + a[3 * r + 1] * b[3 + c] + a[3 * r + 2] * b[6 + c]);
    return out;
}

/** The angle between two vectors in degrees: atan2(|a × b|, a · b), accurate also near 0 and 180°. */
function angleDeg(a, b) {
    return Math.atan2(length(cross(a, b)), dot(a, b)) / DEG;
}

function finite(name, value) {
    if (typeof value !== "number" || !Number.isFinite(value))
        throw new TypeError("skybodies: " + name + " must be a finite number, got " + value);
    return value;
}

function positive(name, value) {
    finite(name, value);
    if (!(value > 0))
        throw new TypeError("skybodies: " + name + " must be positive, got " + value);
    return value;
}

function checkVector(name, v) {
    if (v === null || typeof v !== "object")
        throw new TypeError("skybodies: " + name + " must be an object { x, y, z }");
    finite(name + ".x", v.x);
    finite(name + ".y", v.y);
    finite(name + ".z", v.z);
    return v;
}

const CAMERA_FIELDS = ["lat", "lon", "zoom", "pitch", "heading", "tilt", "fov", "shiftX", "shiftY"];

function checkCamera(name, camera) {
    if (camera === null || typeof camera !== "object")
        throw new TypeError("skybodies: " + name + " must be a camera.mjs params object");
    for (let i = 0; i < CAMERA_FIELDS.length; i++)
        finite(name + "." + CAMERA_FIELDS[i], camera[CAMERA_FIELDS[i]]);
    return camera;
}

function checkOptions(options) {
    if (options === null || typeof options !== "object")
        throw new TypeError("skybodies: the argument must be an object");
    return options;
}

function checkBody(name) {
    if (BODY_IDS.indexOf(name) < 0)
        throw new RangeError("skybodies: unknown body " + JSON.stringify(name) + "; expected one of " + BODY_IDS.join(", "));
    return name;
}

/** The instant in ms since the Unix epoch, validated by astronomy.mjs (TypeError). */
function epochMs(time) {
    daysSinceJ2000(time);
    return time instanceof Date ? time.getTime() : time;
}

// --- Positions and directions -----------------------------------------------------------

/**
 * The centre of a body of SKY_BODY_IDS in the Earth-fixed frame of the instant, in Earth radii:
 * the Moon from astronomy.mjs moonPositionEarthFixed; a planet as skyMatrix(time) ·
 * planetGeocentricJ2000(name, time) (geometric, no light-time) times AU / 6378.137 km.
 */
export function bodyEarthFixed(name, time) {
    checkBody(name);
    if (name === "moon")
        return moonPositionEarthFixed(time);
    const g = planetGeocentricJ2000(name, time);
    return scale(apply(skyMatrix(time), g), AU_EARTH_RADII);
}

/**
 * A body as seen from an Earth-fixed point (Earth radii; the camera's position, or a place):
 * { direction (unit, Earth-fixed), distance (Earth radii), parallaxDeg } with parallaxDeg the
 * angle between that direction and the direction from the Earth's centre.
 */
export function bodyFromObserver(name, time, observer) {
    checkBody(name);
    checkVector("observer", observer);
    const b = bodyEarthFixed(name, time);
    const rel = sub(b, observer);
    const distance = length(rel);
    return { direction: scale(rel, 1 / distance), distance: distance, parallaxDeg: angleDeg(rel, b) };
}

/** The angular radius in degrees of a body of SKY_BODY_IDS at a distance in Earth radii. */
export function apparentRadiusDeg(name, distance) {
    checkBody(name);
    finite("distance", distance);
    const k = BODY_RADII_KM[name] / EARTH_RADIUS_KM;
    if (!(distance > k))
        throw new RangeError("skybodies: distance " + distance + " is inside " + name);
    return Math.asin(k / distance) / DEG;
}

// --- Phase and brightness ---------------------------------------------------------------

/**
 * The phase angle in degrees as seen from the Earth's centre (Sun–body–Earth): the angle between
 * the sub-solar and the sub-Earth point of astronomy.mjs bodyState (no light-time).
 */
export function phaseAngleDeg(name, time) {
    checkBody(name);
    const s = bodyState(name, time);
    return angleDeg(latLonToVec(s.sun.lat, s.sun.lon), latLonToVec(s.earth.lat, s.earth.lon));
}

/** The illuminated fraction of a disc seen at a phase angle (degrees): (1 + cos φ) / 2. */
export function illuminatedFraction(phaseDeg) {
    finite("phaseDeg", phaseDeg);
    return (1 + Math.cos(phaseDeg * DEG)) / 2;
}

/**
 * Saturn's ring tilt towards the Earth in radians (Astronomy Engine SaturnMagnitude): from the
 * geocentric direction on the J2000 ecliptic and the ring plane's node.
 */
function saturnRingTilt(time) {
    const g = planetGeocentricJ2000("saturn", time);
    // Sky layout → standard equatorial (x, y, z) = (x, −z, y), then to the ecliptic.
    const X = g.x, Y = -g.z, Z = g.y;
    const ex = X, ey = Y * Math.cos(OBLIQUITY_J2000) + Z * Math.sin(OBLIQUITY_J2000);
    const ez = -Y * Math.sin(OBLIQUITY_J2000) + Z * Math.cos(OBLIQUITY_J2000);
    const lon = Math.atan2(ey, ex), lat = Math.asin(ez / Math.hypot(ex, ey, ez));
    const ir = SATURN_RING_TILT_DEG * DEG, node = (169.51 + 3.82e-5 * daysSinceJ2000(time)) * DEG;
    return Math.asin(Math.sin(lat) * Math.cos(ir) - Math.cos(lat) * Math.sin(ir) * Math.sin(lon - node));
}

/**
 * The visual magnitude of a body of SKY_BODY_IDS as seen from the Earth's centre, from the
 * distances of astronomy.mjs bodyState (AU) and phaseAngleDeg, with Astronomy Engine's models
 * (see the header).
 */
export function magnitude(name, time) {
    checkBody(name);
    const s = bodyState(name, time);
    const phase = angleDeg(latLonToVec(s.sun.lat, s.sun.lon), latLonToVec(s.earth.lat, s.earth.lon));
    const helio = s.sunDistance, geo = s.earthDistance;
    if (name === "moon") {
        const rad = phase * DEG, rad2 = rad * rad;
        return -12.717 + 1.49 * Math.abs(rad) + 0.0431 * rad2 * rad2 + 5 * Math.log10(helio * geo / MOON_MEAN_DISTANCE_AU);
    }
    if (name === "saturn") {
        const st = Math.sin(Math.abs(saturnRingTilt(time)));
        return -9.0 + 0.044 * phase + st * (-2.6 + 1.2 * st) + 5 * Math.log10(helio * geo);
    }
    const c = name === "venus" && !(phase < VENUS_SWITCH_DEG) ? MAGNITUDE_POLYNOMIALS.venusLarge : MAGNITUDE_POLYNOMIALS[name];
    const x = phase / 100;
    return c[0] + x * (c[1] + x * (c[2] + x * c[3])) + 5 * Math.log10(helio * geo);
}

/**
 * The star image of shaders/stars.vert for a magnitude at a star exposure (sky.mjs
 * exposure().starExposure): { lum, peak, size, flux, sigma, radius }, size, sigma and radius in
 * device pixels. sizeScale multiplies upstream's point size (the device pixel ratio); minSigma is
 * the smallest sigma in device pixels (default MIN_SIGMA_PX · sizeScale, as StarField.qml).
 */
export function starImage(mag, exposure, sizeScale, minSigma) {
    finite("mag", mag);
    finite("exposure", exposure);
    const k = sizeScale === undefined ? 1 : positive("sizeScale", sizeScale);
    const smallest = minSigma === undefined ? MIN_SIGMA_PX * k : positive("minSigma", minSigma);
    const lum = exposure * Math.pow(10, -0.4 * mag);
    const peak = Math.min(Math.pow(lum, 0.7), 1);
    const size = k * (1.7 + Math.log2(1 + Math.max(lum - 0.6, 0)));
    const flux = peak * SPRITE_K * 0.25 * size * size;
    const sigma = Math.max(SPRITE_FWHM * size / FWHM_PER_SIGMA, smallest);
    const radius = sigma * Math.sqrt(2 * Math.log(Math.max(flux / (2 * Math.PI * sigma * sigma) * CUTOFF, 1))) + 1;
    return { lum: lum, peak: peak, size: size, flux: flux, sigma: sigma, radius: radius };
}

// --- Occlusion --------------------------------------------------------------------------

/**
 * Whether the Earth (the unit sphere) hides the whole disc of a body seen from observer (Earth
 * radii) along the unit direction at the distance (Earth radii) with the angular radius
 * (degrees): the disc lies inside the Earth's disc and beyond the Earth's tangent points. A disc
 * the limb cuts is not hidden.
 */
export function hiddenByEarth(observer, direction, distance, angularRadius) {
    checkVector("observer", observer);
    checkVector("direction", direction);
    finite("distance", distance);
    finite("angularRadius", angularRadius);
    const r = length(observer);
    if (!(r > 1))
        return false;
    const earthRadiusDeg = Math.asin(1 / r) / DEG;
    const separation = angleDeg(direction, scale(observer, -1));
    return separation + angularRadius <= earthRadiusDeg && distance >= Math.sqrt(r * r - 1);
}

// --- The planets ------------------------------------------------------------------------

/**
 * The planets as points for a view: per planet of PLANET_IDS { name, x, y, direction, distance,
 * magnitude, image, colour, drawn, inFrame }. x and y are device pixels of the item (item size
 * width × height, item pixels); direction is the unit Earth-fixed direction from the camera;
 * image is starImage(magnitude, exposure, sizeScale); colour PLANET_COLOURS. drawn follows the
 * stars' rule of shaders/stars.vert: in front of the camera, not passing inside the Earth by more
 * than twice the drawn radius, and a flux of at least MIN_FLUX. inFrame: the drawn radius reaches
 * into the item.
 */
export function planetPoints(options) {
    const o = checkOptions(options);
    const camera = checkCamera("camera", o.camera);
    const width = positive("width", o.width), height = positive("height", o.height);
    const dpr = o.devicePixelRatio === undefined ? 1 : positive("devicePixelRatio", o.devicePixelRatio);
    const exposure = finite("exposure", o.exposure);
    const sizeScale = o.sizeScale === undefined ? 1 : positive("sizeScale", o.sizeScale);
    const t = epochMs(o.timeMs);
    const cam = cameraBasis(camera);
    const W = width * dpr, H = height * dpr;
    const frame = frameGeometry(camera, W, H);
    const f = frame.focal, planePerPixel = 1 / f;
    const P = cam.position, pp = dot(P, P);
    const out = [];
    for (let i = 0; i < PLANET_IDS.length; ++i) {
        const name = PLANET_IDS[i];
        const seen = bodyFromObserver(name, t, P);
        const e = seen.direction;
        const ef = dot(e, cam.forward);
        const x = frame.centerX + dot(e, cam.right) / ef * f;
        const y = frame.centerY - dot(e, cam.up) / ef * f;
        const mag = magnitude(name, t);
        const image = starImage(mag, exposure, sizeScale);
        const tca = -dot(P, e);
        const m = Math.sqrt(Math.max(pp - tca * tca, 0));
        const hidden = ef <= 0 || (tca > 0 && (1 - m) / tca > image.radius * planePerPixel * 2) || image.flux < MIN_FLUX;
        const inFrame = ef > 0 && x + image.radius > 0 && x - image.radius < W && y + image.radius > 0 && y - image.radius < H;
        out.push({
            name: name,
            x: ef > 0 ? x : 0,
            y: ef > 0 ? y : 0,
            direction: e,
            distance: seen.distance,
            magnitude: mag,
            image: image,
            colour: PLANET_COLOURS[name],
            drawn: !hidden,
            inFrame: inFrame,
        });
    }
    return out;
}

// --- The Moon ---------------------------------------------------------------------------

/**
 * Tangent-plane range [lo, hi] along one screen axis of a sphere of angular radius
 * asin(k / L) whose centre is (lateral, depth) in that axis's plane (the rule of camera.mjs
 * globeScreenRect for a sphere in front of the camera).
 */
function axisRange(lateral, depth, k) {
    const L = Math.hypot(lateral, depth), centre = Math.atan2(lateral, depth), half = Math.asin(Math.min(1, k / L));
    return [Math.tan(centre - half), Math.tan(centre + half)];
}

const EMPTY_RECT = Object.freeze({ x: 0, y: 0, width: 0, height: 0 });

/**
 * The Moon's geometry for a camera and an item of width × height item pixels at the instant:
 * { cam, frame, position, rel, distance, direction, parallaxDeg, angularRadiusDeg, inFront,
 * centre, radiusPx, rect, inFrame, visible }.
 */
function moonGeometry(camera, width, height, t) {
    const cam = cameraBasis(camera);
    const frame = frameGeometry(camera, width, height);
    const f = frame.focal;
    const M = bodyEarthFixed("moon", t);
    const rel = sub(M, cam.position);
    const distance = length(rel);
    const direction = scale(rel, 1 / distance);
    const angularRadiusDeg = Math.asin(MOON_K / distance) / DEG;
    const cx = dot(rel, cam.right), cy = dot(rel, cam.up), cz = dot(rel, cam.forward);
    const result = {
        cam: cam, frame: frame, position: M, rel: rel, distance: distance, direction: direction,
        parallaxDeg: angleDeg(rel, M), angularRadiusDeg: angularRadiusDeg, inFront: cz > 0,
        centre: { x: frame.centerX + cx / cz * f, y: frame.centerY - cy / cz * f },
        radiusPx: Math.tan(angularRadiusDeg * DEG) * f,
        rect: EMPTY_RECT, inFrame: false, visible: false,
    };
    // The whole disc must lie in front of the camera plane for the rect rule.
    if (!(cz > MOON_K)) {
        result.centre = { x: 0, y: 0 };
        return result;
    }
    const h = axisRange(cx, cz, MOON_K), v = axisRange(cy, cz, MOON_K);
    const x0 = Math.max(0, Math.floor(frame.centerX + h[0] * f - MOON_RECT_PAD_PX));
    const x1 = Math.min(width, Math.ceil(frame.centerX + h[1] * f + MOON_RECT_PAD_PX));
    const y0 = Math.max(0, Math.floor(frame.centerY - v[1] * f - MOON_RECT_PAD_PX));
    const y1 = Math.min(height, Math.ceil(frame.centerY - v[0] * f + MOON_RECT_PAD_PX));
    if (!(x1 > x0 && y1 > y0))
        return result;
    result.rect = { x: x0, y: y0, width: x1 - x0, height: y1 - y0 };
    result.inFrame = true;
    result.visible = !hiddenByEarth(cam.position, direction, distance, angularRadiusDeg);
    return result;
}

/** The Moon's body → Earth-fixed rotation at the instant: skyMatrix(t) · bodyToIcrf("moon", t). */
export function moonToEarthFixed(time) {
    return Object.freeze(multiply(skyMatrix(time), bodyToIcrf("moon", time)));
}

/**
 * The Moon's disc for a view: { inFrame, visible, rect, centre, radiusPx, direction, distance,
 * parallaxDeg, phaseAngleDeg, illuminatedFraction, uniforms }.
 * - rect: the item-pixel rectangle that holds the projected disc, padded by MOON_RECT_PAD_PX and
 *   clamped to the item (empty when the disc is not in front of the camera or not on the item);
 *   inFrame: rect is not empty; visible: inFrame and not hiddenByEarth from the camera.
 * - centre, radiusPx: the projected centre and the disc's radius, item pixels.
 * - direction, distance, parallaxDeg: bodyFromObserver from the camera.
 * - phaseAngleDeg, illuminatedFraction: as seen from the camera, with sunDirection.
 * - uniforms (null unless inFrame): the uniforms of shaders/body.frag in Moon radii and the
 *   Moon's body frame (R = moonToEarthFixed(t); body = Rᵀ · Earth-fixed): camPos, camForward,
 *   camRight, camUp, planeMap (as camera.mjs shaderUniforms for rect), planePerPixel, sunDir,
 *   earthPos (the Earth's centre) and earthRadius (1 / MOON_K), and the lunar eclipse's
 *   (moonEclipseUniforms of the option lunarShadow).
 * sunDirection is the renderer's unit direction to the Sun, Earth-fixed. lunarShadow is a
 * shadow.mjs lunarShadowGeometry() result for timeMs, or null/undefined (no eclipse term).
 * The Moon's disc is placed with astronomy.mjs's Moon; the eclipse's geometry is the shadow
 * module's (docs/renderer.md "Lunar eclipses"). The Earth & Moon view's Moon uses this function
 * with the view's camera too: one Moon geometry for both.
 */
export function skyMoon(options) {
    const o = checkOptions(options);
    const camera = checkCamera("camera", o.camera);
    const width = positive("width", o.width), height = positive("height", o.height);
    const dpr = o.devicePixelRatio === undefined ? 1 : positive("devicePixelRatio", o.devicePixelRatio);
    const sun = checkVector("sunDirection", o.sunDirection);
    const t = epochMs(o.timeMs);
    const g = moonGeometry(camera, width, height, t);
    const toCamera = scale(g.rel, -1);
    const phase = angleDeg(sun, toCamera);
    const result = {
        inFrame: g.inFrame,
        visible: g.visible,
        rect: g.rect,
        centre: g.centre,
        radiusPx: g.radiusPx,
        direction: g.direction,
        distance: g.distance,
        parallaxDeg: g.parallaxDeg,
        phaseAngleDeg: phase,
        illuminatedFraction: illuminatedFraction(phase),
        uniforms: null,
    };
    if (!g.inFrame)
        return result;
    const R = moonToEarthFixed(t);
    const toBody = (v) => applyTransposed(R, v);
    const f = g.frame.focal, rect = g.rect;
    result.uniforms = {
        camPos: scale(toBody(toCamera), 1 / MOON_K),
        camForward: toBody(g.cam.forward),
        camRight: toBody(g.cam.right),
        camUp: toBody(g.cam.up),
        planeMap: {
            x: (rect.x - g.frame.centerX) / f,
            y: (g.frame.centerY - rect.y) / f,
            z: rect.width / f,
            w: -rect.height / f,
        },
        planePerPixel: 1 / (f * dpr),
        sunDir: toBody(scale(sun, 1 / length(sun))),
        earthPos: scale(toBody(scale(g.position, -1)), 1 / MOON_K),
        earthRadius: 1 / MOON_K,
    };
    Object.assign(result.uniforms, moonEclipseUniforms(o.lunarShadow === undefined ? null : o.lunarShadow, R));
    return result;
}

/** The eclipse uniforms of moonEclipseUniforms(null): the flag off, finite placeholders. */
const NEUTRAL_ECLIPSE = Object.freeze({
    lunarEclipseOn: 0,
    shadowPos: Object.freeze({ x: 0, y: 0, z: -1 / MOON_K }),
    shadowSunDir: Object.freeze({ x: 0, y: 0, z: 1 }),
    shadowRadius: DANJON_ENLARGEMENT / MOON_K,
    shadowSunRadius: 0.004653,
});

/**
 * The lunar-eclipse uniforms of shaders/body.frag for a shadow.mjs lunarShadowGeometry() result
 * in the Moon's body frame R (moonToEarthFixed of the same instant; body = Rᵀ · Earth-fixed):
 * { lunarEclipseOn, shadowPos, shadowSunDir, shadowRadius, shadowSunRadius }. lunarEclipseOn is 1
 * exactly while geometry.penumbral; shadowPos is the Earth's centre seen from the shadow Moon's
 * centre in Moon radii (MOON_K), shadowSunDir the unit direction from the shadow Moon to the shadow
 * Sun, shadowRadius the Earth's radius times DANJON_ENLARGEMENT in Moon radii and shadowSunRadius
 * geometry.sunRadiusAtMoon. null gives the neutral values (the flag off). Throws TypeError for a
 * geometry without finite moon and sun.
 */
export function moonEclipseUniforms(geometry, R) {
    if (geometry === null)
        return NEUTRAL_ECLIPSE;
    if (typeof geometry !== "object")
        throw new TypeError("skybodies: lunarShadow must be a lunarShadowGeometry() result or null");
    checkVector("lunarShadow.moon", geometry.moon);
    checkVector("lunarShadow.sun", geometry.sun);
    finite("lunarShadow.sunRadiusAtMoon", geometry.sunRadiusAtMoon);
    const toBody = (v) => applyTransposed(R, v);
    const toSun = sub(geometry.sun, geometry.moon);
    return {
        lunarEclipseOn: geometry.penumbral === true ? 1 : 0,
        shadowPos: scale(toBody(scale(geometry.moon, -1)), 1 / MOON_K),
        shadowSunDir: toBody(scale(toSun, 1 / length(toSun))),
        shadowRadius: DANJON_ENLARGEMENT / MOON_K,
        shadowSunRadius: geometry.sunRadiusAtMoon,
    };
}

/**
 * How fast the Moon's image moves: { inFrame, visible, pxPerSec } with pxPerSec the distance in
 * device pixels between the Moon's projected centres at timeMs (seen with camera) and at
 * timeMs + stepMs (seen with cameraLater, the camera of that instant; camera when omitted),
 * divided by stepMs in seconds: device pixels per simulated second. inFrame and visible are
 * skyMoon's at timeMs; pxPerSec is 0 unless both are true. pixelWidth and pixelHeight are the
 * view's size in device pixels.
 */
export function moonImageSpeed(options) {
    const o = checkOptions(options);
    const camera = checkCamera("camera", o.camera);
    const later = o.cameraLater === undefined ? camera : checkCamera("cameraLater", o.cameraLater);
    const t = epochMs(o.timeMs);
    const stepMs = positive("stepMs", o.stepMs);
    const W = positive("pixelWidth", o.pixelWidth), H = positive("pixelHeight", o.pixelHeight);
    const a = moonGeometry(camera, W, H, t);
    if (!(a.inFrame && a.visible))
        return { inFrame: a.inFrame, visible: a.visible, pxPerSec: 0 };
    const b = moonGeometry(later, W, H, t + stepMs);
    const moved = b.inFront ? Math.hypot(b.centre.x - a.centre.x, b.centre.y - a.centre.y) : 0;
    return { inFrame: true, visible: true, pxPerSec: moved / (stepMs / 1000) };
}

// --- Names ------------------------------------------------------------------------------

/**
 * The anchors of the bodies' names for skylayout.mjs bodyTextItems, in the order of
 * SKY_BODY_IDS: { id, ra, dec, shown, offsetPx }. (ra, dec) is the body's direction from the
 * camera mapped back by skyMatrix(timeMs)ᵀ, so skylayout.mjs projects it to the body's pixel.
 * moon is a skyMoon() result, or null when the Moon is not drawn; planets is a planetPoints()
 * result. shown: the Moon is visible, a planet drawn and in frame. offsetPx: the Moon's disc
 * radius in item pixels, 0 for the planets.
 */
export function bodyLabelAnchors(options) {
    const o = checkOptions(options);
    const t = epochMs(o.timeMs);
    const m = skyMatrix(t);
    const anchor = (id, direction, shown, offsetPx) => {
        if (!direction)
            return { id: id, ra: 0, dec: 0, shown: false, offsetPx: 0 };
        const v = applyTransposed(m, direction);
        const ra = Math.atan2(-v.z, v.x) / DEG;
        return {
            id: id,
            ra: ra < 0 ? ra + 360 : ra,
            dec: Math.atan2(v.y, Math.hypot(v.x, v.z)) / DEG,
            shown: shown,
            offsetPx: offsetPx,
        };
    };
    const out = [];
    const moon = o.moon;
    out.push(moon ? anchor("moon", moon.direction, moon.visible === true, moon.radiusPx) : anchor("moon", null, false, 0));
    const planets = Array.isArray(o.planets) ? o.planets : [];
    for (let i = 0; i < PLANET_IDS.length; ++i) {
        const name = PLANET_IDS[i];
        let p = null;
        for (let j = 0; j < planets.length; ++j)
            if (planets[j].name === name)
                p = planets[j];
        out.push(p ? anchor(name, p.direction, p.drawn === true && p.inFrame === true, 0) : anchor(name, null, false, 0));
    }
    return out;
}
