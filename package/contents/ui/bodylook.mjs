// SPDX-License-Identifier: MIT
//
// The look of the bodies that can be shown instead of the Earth (EarthView.body): the map, the
// fit factor on the zoom, the night-side ambient, the Minnaert exponent, the halo, Saturn's rings,
// the band flow of Jupiter and Saturn, the named places of each body, and the radius that bounds
// what shaders/body.frag draws; the Sun's corona extent, its granulation constants and phase
// (shaders/sun.frag); the body's state for a camera motion (bodyStateForMotion),
// the one helper the scheduler's camera, the body's Sun, the night sky's exposure and the info
// line use; and from that state the share of the disc seen lit from the Earth (litFromEarth) with
// the night-side ambient raised near inferior conjunction (nightAmbient) and the info line's
// night-side condition (seesNightSide). Every function is pure: no clock reads, no state.
//
// Transcribed from Earth Now (https://github.com/Hensobo/earth-now, commit
// 3688d667ab5c31df7db08966ccb49c839b381006): web/planets.js BODIES (lines 206–223),
// app/main.swift Planet.places (lines 100–124, the first entry of each body is its default place)
// and web/index.html STORMS (lines 1437–1441, the band flow), sunMat (lines 1443–1490, the
// Sun's corona extent and granulation) and frame() (lines 1993–2003, the near-inferior-conjunction
// rule), Copyright (c) 2026 Henning Sobota, MIT License. The full licence text is in the
// repository's LICENSE file. One deviation in that rule: the state it reads is bodyStateForMotion's
// (with the light-time in "fromEarth"), where upstream's bodySun has no light-time.
//
// The file is an ECMAScript module that Node imports natively and QML imports with
// `import "bodylook.mjs" as BodyLook`. It imports BODY_IDS, bodyState and latLonToVec from
// ./astronomy.mjs and ATMOSPHERE_RADIUS from ./camera.mjs. No top-level await, no `import.meta`.

import { BODY_IDS, bodyState, latLonToVec } from "./astronomy.mjs";
import { ATMOSPHERE_RADIUS } from "./camera.mjs";

const freeze = Object.freeze;

const PLANET_AMBIENT = freeze([0.0006, 0.0006, 0.0007]);

function look(map, fit, ambient, rough, halo, haloAmt, ring, flow) {
    return freeze({
        map: map,
        fit: fit,
        ambient: ambient,
        rough: rough,
        halo: halo === null ? null : freeze(halo),
        haloAmt: haloAmt,
        ring: ring === null ? null : freeze(ring),
        flow: flow === undefined || flow === null ? null
            : freeze({ amount: flow.amount, vortex: freeze(flow.vortex), maxRadPerCycle: flow.maxRadPerCycle })
    });
}

/** One cycle of the band flow, ms of simulated time (upstream's flowTime = seconds / 24). */
export const BAND_CYCLE_MS = 24000;

/**
 * The look of each body (upstream's BODIES): map (file name under contents/textures/planets/),
 * fit (factor on the zoom, so that Saturn's rings fit), ambient (night-side ambient, linear RGB),
 * rough (Minnaert exponent), halo (limb-haze and halo colour, or null), haloAmt (0 without a halo)
 * ring ({ map, inner, outer } in body radii, or null) and flow (the band flow of Jupiter and Saturn,
 * or null).
 *
 * flow is { amount, vortex: [u, v, radius], maxRadPerCycle }: amount and the vortex are upstream's
 * STORMS. The vortex is stored in the package's map convention (shaders/body.frag sphereUv: v = 0 at
 * the north pole, the image's top row), so v is 1 − upstream's v (three.js sphere uv has v = 1 at the
 * north pole); Jupiter's vortex centre lies at 20° S, 47° W, on upstream's place "Great Red Spot".
 * maxRadPerCycle is the fastest displacement of the flow on the map in one cycle, radians of arc
 * (hypot(fx · 2π, fy · π) of shaders/body.frag's flow vector with the amount applied), the maximum
 * of a dense scan over the map rounded up at 4 significant digits (tests/node/bodylook.test.mjs).
 */
export const BODY_LOOK = freeze({
    moon: look("moon.jpg", 1, freeze([0.0045, 0.006, 0.009]), 0.55, null, 0, null),
    mercury: look("mercury.jpg", 1, PLANET_AMBIENT, 0.55, null, 0, null),
    venus: look("venus.jpg", 1, PLANET_AMBIENT, 0.85, [1.0, 0.86, 0.6], 0.9, null),
    mars: look("mars.jpg", 1, PLANET_AMBIENT, 0.7, [1.0, 0.62, 0.45], 0.35, null),
    jupiter: look("jupiter.jpg", 1, PLANET_AMBIENT, 0.85, [1.0, 0.92, 0.8], 0.35, null,
        { amount: 1, vortex: [0.369, 1 - 0.389, 0.035], maxRadPerCycle: 0.03654 }),
    saturn: look("saturn.jpg", 0.5, PLANET_AMBIENT, 0.85, [1.0, 0.9, 0.7], 0.3,
        { map: "saturn-ring.png", inner: 1.22, outer: 2.32 },
        { amount: 0.6, vortex: [0, 1 - 0, 0.001], maxRadPerCycle: 0.01320 }),
    uranus: look("uranus.jpg", 1, PLANET_AMBIENT, 0.9, [0.6, 0.92, 1.0], 0.6, null),
    neptune: look("neptune.jpg", 1, PLANET_AMBIENT, 0.9, [0.45, 0.62, 1.0], 0.6, null)
});

// --- The Sun ----------------------------------------------------------------------------------
// The Sun is drawn by shaders/sun.frag, not by shaders/body.frag: it has no look (bodyLook("sun") is
// null), no map and no named places (upstream's Planet.places for the Sun is the single "Sun" at
// (0, 0), firstPlace("sun")).

/** The body id of the Sun (config.mjs CONFIG_BODIES; not one of astronomy.mjs BODY_IDS). */
export const SUN = "sun";

/** The corona's extent, solar radii: upstream's SUN_EXTENT, the half size of its camera-facing quad. */
export const SUN_EXTENT = 3.2;

/**
 * The procedural Sun's granulation (shaders/sun.frag): rate is upstream's time * 0.02 (the first
 * noise layer's shift per second of its phase, in noise cells), scale its * 60.0 (noise cells per
 * solar radius at the disc's centre), and phasePeriodS the wrap of the phase in seconds (the
 * prototype's), which keeps the float uniform below 1e5 s.
 */
export const SUN_GRANULATION = freeze({ rate: 0.02, scale: 60, phasePeriodS: 100000 });

/**
 * The granulation's phase at the instant timeMs (ms since the Unix epoch, simulated time), seconds
 * in [0, SUN_GRANULATION.phasePeriodS): the instant's seconds modulo the period, computed in double
 * precision; 0 for a non-finite timeMs.
 */
export function sunPhase(timeMs) {
    if (typeof timeMs !== "number" || !Number.isFinite(timeMs))
        return 0;
    const period = SUN_GRANULATION.phasePeriodS;
    return (((timeMs / 1000) % period) + period) % period;
}

function place(id, lat, lon) {
    return freeze({ id: id, lat: lat, lon: lon });
}

/**
 * The named places of each body (upstream's Planet.places, in its order; the first is the body's
 * default place): { id, lat, lon }, planetocentric, east-positive degrees. The ids name the places
 * in BodyNames.qml, which holds their translated names.
 */
export const BODY_PLACES = freeze({
    moon: freeze([place("nearSide", 0, 0), place("apollo11", 0.67, 23.47), place("tycho", -43.3, -11.2),
        place("mareImbrium", 32.8, -15.6), place("farSide", 0, 180), place("southPole", -85, 0)]),
    mercury: freeze([place("equator", 0, 0), place("calorisBasin", 30.5, -170.2), place("northPole", 80, 0)]),
    venus: freeze([place("equator", 0, 0), place("northPole", 75, 0), place("southPole", -75, 0)]),
    mars: freeze([place("vallesMarineris", -13.9, -59.2), place("olympusMons", 18.65, -133.8),
        place("jezeroCrater", 18.4, 77.5), place("galeCrater", -5.4, 137.8), place("northPole", 85, 0)]),
    jupiter: freeze([place("greatRedSpot", -20, -47), place("equator", 0, 0), place("northPole", 75, 0)]),
    saturn: freeze([place("ringView", -25, 0), place("equator", 0, 0), place("northPole", 78, 0)]),
    uranus: freeze([place("northPole", 75, 0), place("equator", 0, 0)]),
    neptune: freeze([place("equator", 0, 0), place("southPole", -75, 0)])
});

/**
 * The first place of each body in upstream's Planet.places (planetocentric, east-positive degrees):
 * the place the camera stands over while that body is shown and no other place is chosen.
 */
export const FIRST_PLACE = freeze(BODY_IDS.reduce((all, id) => {
    all[id] = freeze({ lat: BODY_PLACES[id][0].lat, lon: BODY_PLACES[id][0].lon });
    return all;
}, {}));

function isBody(id) {
    return typeof id === "string" && BODY_IDS.indexOf(id) >= 0;
}

/** The look of the body id (BODY_LOOK), or null for "earth" and any id outside BODY_IDS. */
export function bodyLook(id) {
    return isBody(id) ? BODY_LOOK[id] : null;
}

// The Sun's single place, upstream's "Sun" at (0, 0).
const SUN_PLACE = freeze({ lat: 0, lon: 0 });

/**
 * The first place of the body id ({ lat, lon }): of BODY_PLACES for an id of BODY_IDS, (0, 0) for
 * the Sun; RangeError for any other id (the Earth's place is its own entries, config.mjs).
 */
export function firstPlace(id) {
    if (id === SUN)
        return SUN_PLACE;
    if (!isBody(id))
        throw new RangeError("unknown body " + JSON.stringify(id) + "; expected sun or one of " + BODY_IDS.join(", "));
    return FIRST_PLACE[id];
}

/** The named place placeId of the body ({ id, lat, lon } of BODY_PLACES), or null. */
export function bodyPlace(body, placeId) {
    if (!isBody(body) || typeof placeId !== "string")
        return null;
    const places = BODY_PLACES[body];
    for (let i = 0; i < places.length; i++) {
        if (places[i].id === placeId)
            return places[i];
    }
    return null;
}

/**
 * The state of the body (astronomy.mjs bodyState) that the camera motion shows at the instant
 * timeMs: with the light-time in "fromEarth" (the body as its light reaches the Earth, decision
 * "Planet rotation" of docs/decisions.md), at the instant in every other motion; null for "earth".
 * RangeError for a body outside "earth" and BODY_IDS.
 */
export function bodyStateForMotion(body, motion, timeMs) {
    if (body === "earth")
        return null;
    if (!isBody(body))
        throw new RangeError("unknown body " + JSON.stringify(body) + "; expected earth or one of " + BODY_IDS.join(", "));
    return bodyState(body, timeMs, { lightTime: motion === "fromEarth" });
}

// --- Near inferior conjunction ------------------------------------------------------------------
// Upstream's frame() (web/index.html lines 1993–2003): "as seen from the Earth", a body between the
// Earth and the Sun shows almost only its night side; its silhouette is then raised slightly so the
// screen does not look plain black, and the info line says why (lines 2034–2035).

/** The lit share of the disc seen from the Earth below which the night side is noted and raised (upstream's 0.06). */
export const NIGHT_SIDE_LIT_BELOW = 0.06;

/** Added to each channel of the night-side ambient below NIGHT_SIDE_LIT_BELOW, except for the Moon (upstream's 0.012). */
export const NIGHT_SIDE_AMBIENT_BOOST = 0.012;

/**
 * The share of the body's disc seen lit from the Earth, in [0, 1]: (1 + e·s) / 2 with e and s the
 * unit directions (astronomy.mjs latLonToVec) of state.earth (the sub-Earth point) and state.sun
 * (the sub-solar point), state being the body's state for the motion (bodyStateForMotion). 1 unless
 * motion is "fromEarth", body is one of BODY_IDS and state is an object (so the Earth, the Sun and a
 * missing state give 1, upstream's default).
 */
export function litFromEarth(body, motion, state) {
    if (motion !== "fromEarth" || !isBody(body) || state === null || typeof state !== "object"
        || !state.earth || !state.sun)
        return 1;
    const e = latLonToVec(state.earth.lat, state.earth.lon);
    const s = latLonToVec(state.sun.lat, state.sun.lon);
    return (1 + e.x * s.x + e.y * s.y + e.z * s.z) / 2;
}

/** True when the lit share lit (litFromEarth) is a finite number below NIGHT_SIDE_LIT_BELOW. */
export function seesNightSide(lit) {
    return typeof lit === "number" && Number.isFinite(lit) && lit < NIGHT_SIDE_LIT_BELOW;
}

/**
 * The night-side ambient (linear RGB, a new 3-element array) of the body for the motion and its
 * state (bodyStateForMotion): the look's ambient, plus NIGHT_SIDE_AMBIENT_BOOST on each channel
 * while seesNightSide(litFromEarth(body, motion, state)) and the body is not the Moon. null when the
 * body has no look (the Earth, the Sun, unknown ids).
 */
export function nightAmbient(body, motion, state) {
    const l = bodyLook(body);
    if (l === null)
        return null;
    const boost = body !== "moon" && seesNightSide(litFromEarth(body, motion, state)) ? NIGHT_SIDE_AMBIENT_BOOST : 0;
    return [l.ambient[0] + boost, l.ambient[1] + boost, l.ambient[2] + boost];
}

/**
 * The radius, in body radii, of the sphere that holds everything drawn for the body id: the
 * atmosphere shell of the Earth (camera.mjs ATMOSPHERE_RADIUS, which also holds the halo shell of
 * radius 1.025), for a body with rings their outer edge plus 0.01, and for the Sun its corona
 * (SUN_EXTENT). The Earth and unknown ids give ATMOSPHERE_RADIUS.
 */
export function boundRadius(id) {
    if (id === SUN)
        return SUN_EXTENT;
    const l = bodyLook(id);
    return l !== null && l.ring !== null ? l.ring.outer + 0.01 : ATMOSPHERE_RADIUS;
}

/**
 * The factor on the zoom for the body id: 1 for the Earth, the Sun (upstream's BODIES.sun.fit) and
 * unknown ids, else the look's fit.
 */
export function fit(id) {
    const l = bodyLook(id);
    return l !== null ? l.fit : 1;
}
