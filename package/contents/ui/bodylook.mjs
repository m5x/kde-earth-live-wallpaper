// SPDX-License-Identifier: MIT
//
// The look of the bodies that can be shown instead of the Earth (EarthView.body): the map, the
// fit factor on the zoom, the night-side ambient, the Minnaert exponent, the halo, Saturn's rings,
// the first place the camera stands over and the radius that bounds what shaders/body.frag draws.
// Every function is pure: no clock reads, no state.
//
// Transcribed from Earth Now (https://github.com/Hensobo/earth-now, commit
// 3688d667ab5c31df7db08966ccb49c839b381006): web/planets.js BODIES (lines 206–223) and
// app/main.swift Planet.places (lines 100–124, the first entry of each body is its default place),
// Copyright (c) 2026 Henning Sobota, MIT License. The full licence text is in the repository's
// LICENSE file. Upstream's band flow (STORMS) is not part of it.
//
// The file is an ECMAScript module that Node imports natively and QML imports with
// `import "bodylook.mjs" as BodyLook`. It imports BODY_IDS from ./astronomy.mjs and
// ATMOSPHERE_RADIUS from ./camera.mjs. No top-level await, no `import.meta`.

import { BODY_IDS } from "./astronomy.mjs";
import { ATMOSPHERE_RADIUS } from "./camera.mjs";

const freeze = Object.freeze;

const PLANET_AMBIENT = freeze([0.0006, 0.0006, 0.0007]);

function look(map, fit, ambient, rough, halo, haloAmt, ring) {
    return freeze({
        map: map,
        fit: fit,
        ambient: ambient,
        rough: rough,
        halo: halo === null ? null : freeze(halo),
        haloAmt: haloAmt,
        ring: ring === null ? null : freeze(ring)
    });
}

/**
 * The look of each body (upstream's BODIES): map (file name under contents/textures/planets/),
 * fit (factor on the zoom, so that Saturn's rings fit), ambient (night-side ambient, linear RGB),
 * rough (Minnaert exponent), halo (limb-haze and halo colour, or null), haloAmt (0 without a halo)
 * and ring ({ map, inner, outer } in body radii, or null).
 */
export const BODY_LOOK = freeze({
    moon: look("moon.jpg", 1, freeze([0.0045, 0.006, 0.009]), 0.55, null, 0, null),
    mercury: look("mercury.jpg", 1, PLANET_AMBIENT, 0.55, null, 0, null),
    venus: look("venus.jpg", 1, PLANET_AMBIENT, 0.85, [1.0, 0.86, 0.6], 0.9, null),
    mars: look("mars.jpg", 1, PLANET_AMBIENT, 0.7, [1.0, 0.62, 0.45], 0.35, null),
    jupiter: look("jupiter.jpg", 1, PLANET_AMBIENT, 0.85, [1.0, 0.92, 0.8], 0.35, null),
    saturn: look("saturn.jpg", 0.5, PLANET_AMBIENT, 0.85, [1.0, 0.9, 0.7], 0.3,
        { map: "saturn-ring.png", inner: 1.22, outer: 2.32 }),
    uranus: look("uranus.jpg", 1, PLANET_AMBIENT, 0.9, [0.6, 0.92, 1.0], 0.6, null),
    neptune: look("neptune.jpg", 1, PLANET_AMBIENT, 0.9, [0.45, 0.62, 1.0], 0.6, null)
});

/**
 * The first place of each body in upstream's Planet.places (planetocentric, east-positive degrees):
 * the place the camera stands over while that body is shown.
 */
export const FIRST_PLACE = freeze({
    moon: freeze({ lat: 0, lon: 0 }),
    mercury: freeze({ lat: 0, lon: 0 }),
    venus: freeze({ lat: 0, lon: 0 }),
    mars: freeze({ lat: -13.9, lon: -59.2 }),
    jupiter: freeze({ lat: -20, lon: -47 }),
    saturn: freeze({ lat: -25, lon: 0 }),
    uranus: freeze({ lat: 75, lon: 0 }),
    neptune: freeze({ lat: 0, lon: 0 })
});

function isBody(id) {
    return typeof id === "string" && BODY_IDS.indexOf(id) >= 0;
}

/** The look of the body id (BODY_LOOK), or null for "earth" and any id outside BODY_IDS. */
export function bodyLook(id) {
    return isBody(id) ? BODY_LOOK[id] : null;
}

/** The first place of the body id ({ lat, lon }); RangeError for an id outside BODY_IDS. */
export function firstPlace(id) {
    if (!isBody(id))
        throw new RangeError("unknown body " + JSON.stringify(id) + "; expected one of " + BODY_IDS.join(", "));
    return FIRST_PLACE[id];
}

/**
 * The radius, in body radii, of the sphere that holds everything drawn for the body id: the
 * atmosphere shell of the Earth (camera.mjs ATMOSPHERE_RADIUS, which also holds the halo shell of
 * radius 1.025), and for a body with rings their outer edge plus 0.01. The Earth and unknown ids
 * give ATMOSPHERE_RADIUS.
 */
export function boundRadius(id) {
    const l = bodyLook(id);
    return l !== null && l.ring !== null ? l.ring.outer + 0.01 : ATMOSPHERE_RADIUS;
}

/** The factor on the zoom for the body id: 1 for the Earth and unknown ids, else the look's fit. */
export function fit(id) {
    const l = bodyLook(id);
    return l !== null ? l.fit : 1;
}
