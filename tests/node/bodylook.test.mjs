// SPDX-License-Identifier: MIT
//
// The bodies' look (package/contents/ui/bodylook.mjs) against upstream: web/planets.js BODIES,
// imported from the read-only snapshot as tests/node/astronomy.upstream.test.mjs does, and
// app/main.swift Planet.places (the first place of each body).
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

import * as bodylook from "../../package/contents/ui/bodylook.mjs";
import { BODY_IDS } from "../../package/contents/ui/astronomy.mjs";

// planets.js has no imports of its own, so a data: URL loads it as an ECMAScript module.
const upstreamSource = readFileSync(new URL("../../reference/earth-now/web/planets.js", import.meta.url));
const upstream = await import("data:text/javascript;base64," + upstreamSource.toString("base64"));

test("every body's look equals upstream's BODIES entry", () => {
    for (const id of BODY_IDS) {
        const mine = bodylook.bodyLook(id);
        const theirs = upstream.BODIES[id];
        assert.ok(theirs, "upstream has " + id);
        assert.equal(mine.map, theirs.map, id + " map");
        assert.equal(mine.fit, theirs.fit, id + " fit");
        assert.deepEqual(Array.from(mine.ambient), theirs.ambient, id + " ambient");
        assert.equal(mine.rough, theirs.rough, id + " rough");
        assert.deepEqual(mine.halo === null ? undefined : Array.from(mine.halo), theirs.halo, id + " halo");
        assert.equal(mine.haloAmt, theirs.haloAmt === undefined ? 0 : theirs.haloAmt, id + " haloAmt");
        assert.deepEqual(mine.ring === null ? undefined : Object.assign({}, mine.ring), theirs.ring, id + " ring");
    }
    assert.deepEqual(Object.keys(bodylook.BODY_LOOK).sort(), BODY_IDS.slice().sort());
});

test("the first places are upstream's", () => {
    // app/main.swift Planet.places: the first entry of each body.
    assert.deepEqual(bodylook.firstPlace("moon"), { lat: 0, lon: 0 });        // "Near Side"
    assert.deepEqual(bodylook.firstPlace("mercury"), { lat: 0, lon: 0 });     // "Equator"
    assert.deepEqual(bodylook.firstPlace("venus"), { lat: 0, lon: 0 });       // "Equator"
    assert.deepEqual(bodylook.firstPlace("mars"), { lat: -13.9, lon: -59.2 }); // "Valles Marineris"
    assert.deepEqual(bodylook.firstPlace("jupiter"), { lat: -20, lon: -47 }); // "Great Red Spot"
    assert.deepEqual(bodylook.firstPlace("saturn"), { lat: -25, lon: 0 });    // "Ring View"
    assert.deepEqual(bodylook.firstPlace("uranus"), { lat: 75, lon: 0 });     // "North Pole"
    assert.deepEqual(bodylook.firstPlace("neptune"), { lat: 0, lon: 0 });     // "Equator"
});

test("bound radius and fit", () => {
    for (const id of BODY_IDS) {
        assert.ok(Math.abs(bodylook.boundRadius(id) - (id === "saturn" ? 2.33 : 1.03)) < 1e-12, id);
        assert.equal(bodylook.fit(id), id === "saturn" ? 0.5 : 1, id);
    }
    assert.equal(bodylook.boundRadius("earth"), 1.03);
    assert.equal(bodylook.fit("earth"), 1);
});

test("the Earth and unknown ids", () => {
    for (const id of ["earth", "Earth", "sun", "", null, undefined, 3, "toString", "__proto__"]) {
        assert.equal(bodylook.bodyLook(id), null, String(id));
        assert.equal(bodylook.fit(id), 1, String(id));
        assert.throws(() => bodylook.firstPlace(id), RangeError, String(id));
    }
});

test("the tables are frozen", () => {
    assert.ok(Object.isFrozen(bodylook.BODY_LOOK));
    assert.ok(Object.isFrozen(bodylook.BODY_LOOK.saturn.ring));
    assert.ok(Object.isFrozen(bodylook.BODY_LOOK.venus.halo));
    assert.ok(Object.isFrozen(bodylook.FIRST_PLACE.mars));
});
