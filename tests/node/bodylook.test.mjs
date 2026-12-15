// SPDX-License-Identifier: MIT
//
// The bodies' look (package/contents/ui/bodylook.mjs) against upstream: web/planets.js BODIES,
// imported from the read-only snapshot as tests/node/astronomy.upstream.test.mjs does,
// app/main.swift Planet.places (the first place of each body), and web/index.html's STORMS and
// near-inferior-conjunction rule (the lit share seen from the Earth and the night-side boost).
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

import * as bodylook from "../../package/contents/ui/bodylook.mjs";
import { BODY_IDS, bodyState, earthSunDistanceAu, latLonToVec } from "../../package/contents/ui/astronomy.mjs";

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
    for (const id of ["earth", "Earth", "Sun", "SUN", "", null, undefined, 3, "toString", "__proto__"]) {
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

// --- Places, band flow and the body state of a motion ---------------------------------------

// app/main.swift as text: each `case .<body>: return [...]` list of Planet.places.
const swiftSource = readFileSync(new URL("../../reference/earth-now/app/main.swift", import.meta.url), "utf8");

function upstreamPlaces(body) {
    const m = new RegExp("case \\." + body + ": return \\[([\\s\\S]*?)\\]\\n").exec(swiftSource.slice(swiftSource.indexOf("var places: [Place]")));
    assert.ok(m, "main.swift lists the places of " + body);
    const out = [];
    const re = /\.init\(name: L\("([^"]+)"\), lat: (-?[\d.]+), lon: (-?[\d.]+)\)/g;
    let p;
    while ((p = re.exec(m[1])) !== null)
        out.push({ name: p[1], lat: Number(p[2]), lon: Number(p[3]) });
    return out;
}

// The English names of the place ids (upstream's names, translated in BodyNames.qml).
const PLACE_NAMES = {
    nearSide: "Near Side", apollo11: "Apollo 11", tycho: "Tycho", mareImbrium: "Mare Imbrium", farSide: "Far Side",
    southPole: "South Pole", equator: "Equator", calorisBasin: "Caloris Basin", northPole: "North Pole",
    vallesMarineris: "Valles Marineris", olympusMons: "Olympus Mons", jezeroCrater: "Jezero Crater",
    galeCrater: "Gale Crater", greatRedSpot: "Great Red Spot", ringView: "Ring View",
};

test("the places of every body are upstream's, in its order", () => {
    assert.deepEqual(Object.keys(bodylook.BODY_PLACES).sort(), BODY_IDS.slice().sort());
    for (const body of BODY_IDS) {
        const theirs = upstreamPlaces(body);
        const mine = bodylook.BODY_PLACES[body];
        assert.equal(mine.length, theirs.length, body + " place count");
        for (let i = 0; i < mine.length; i++) {
            assert.equal(PLACE_NAMES[mine[i].id], theirs[i].name, body + " place " + i + " name");
            assert.equal(mine[i].lat, theirs[i].lat, body + " " + mine[i].id + " lat");
            assert.equal(mine[i].lon, theirs[i].lon, body + " " + mine[i].id + " lon");
            assert.equal(bodylook.bodyPlace(body, mine[i].id), mine[i]);
        }
        assert.deepEqual(bodylook.firstPlace(body), { lat: mine[0].lat, lon: mine[0].lon }, body + " first place");
        assert.ok(Object.isFrozen(mine) && Object.isFrozen(mine[0]));
    }
    assert.equal(bodylook.bodyPlace("mars", "greatRedSpot"), null);
    assert.equal(bodylook.bodyPlace("earth", "equator"), null);
    assert.equal(bodylook.bodyPlace("mars", "toString"), null);
    assert.equal(bodylook.bodyPlace("mars", 3), null);
});

// web/index.html STORMS.
const indexSource = readFileSync(new URL("../../reference/earth-now/web/index.html", import.meta.url), "utf8");
const storms = (() => {
    const m = /const STORMS = (\{[\s\S]*?\n\});/.exec(indexSource);
    assert.ok(m, "index.html has STORMS");
    return Function("return " + m[1])();
})();

test("the band flow is upstream's STORMS, the vortex in the package's map convention", () => {
    for (const body of BODY_IDS) {
        const flow = bodylook.bodyLook(body).flow;
        if (!storms[body]) {
            assert.equal(flow, null, body + " has no flow");
            continue;
        }
        assert.equal(flow.amount, storms[body].amount, body + " amount");
        assert.equal(flow.vortex[0], storms[body].vortex[0], body + " vortex u");
        assert.equal(flow.vortex[1], 1 - storms[body].vortex[1], body + " vortex v = 1 − upstream v");
        assert.equal(flow.vortex[2], storms[body].vortex[2], body + " vortex radius");
        assert.ok(Object.isFrozen(flow) && Object.isFrozen(flow.vortex));
    }
    assert.deepEqual(Object.keys(storms).sort(), ["jupiter", "saturn"]);
    assert.equal(bodylook.BAND_CYCLE_MS, 24000);
});

// shaders/body.frag sphereUv: u = atan(−N.z, N.x) / 2π + 0.5, v = 0.5 − asin(N.y) / π.
function sphereUv(n) {
    return [Math.atan2(-n.z, n.x) / (2 * Math.PI) + 0.5, 0.5 - Math.asin(Math.max(-1, Math.min(1, n.y))) / Math.PI];
}

test("Jupiter's vortex sits on the Great Red Spot", () => {
    const vortex = bodylook.bodyLook("jupiter").flow.vortex;
    const spot = sphereUv(latLonToVec(-20, -47));
    const mirrored = sphereUv(latLonToVec(20, -47));
    assert.ok(Math.hypot(spot[0] - vortex[0], spot[1] - vortex[1]) < 0.01, "spot uv " + spot);
    assert.ok(Math.hypot(mirrored[0] - vortex[0], mirrored[1] - vortex[1]) > 0.1, "mirrored uv " + mirrored);
});

// The flow vector of shaders/body.frag (package convention) at uv, with the amount applied.
function flowRadAt(u, v, flow) {
    const lat = (0.5 - v) * Math.PI;
    let fx = (Math.sin(lat * 13) * 0.65 + Math.sin(lat * 6 + 1.3) * 0.35) * 0.0035, fy = 0;
    const dx = (u - flow.vortex[0]) * 2, dy = v - flow.vortex[1];
    const w = Math.exp(-(dx * dx + dy * dy) / (flow.vortex[2] * flow.vortex[2]));
    fx += -dy * w * 0.35;
    fy += dx * 0.5 * w * 0.35;
    return flow.amount * Math.hypot(fx * 2 * Math.PI, fy * Math.PI);
}

test("maxRadPerCycle bounds the flow's fastest displacement", () => {
    for (const body of ["jupiter", "saturn"]) {
        const flow = bodylook.bodyLook(body).flow;
        let m = 0;
        for (let i = 0; i <= 4000; i++) {
            for (let j = 0; j <= 2000; j++)
                m = Math.max(m, flowRadAt(i / 4000, j / 2000, flow));
        }
        // Rounded up at 4 significant digits: at most 0.1 % above the maximum.
        assert.ok(m <= flow.maxRadPerCycle && flow.maxRadPerCycle <= 1.001 * m, body + ": max " + m + ", constant " + flow.maxRadPerCycle);
        console.log("bodylook: " + body + " band flow max " + m.toPrecision(7) + " rad per cycle, constant " + flow.maxRadPerCycle);
    }
});

test("bodyStateForMotion: the light-time only in fromEarth", () => {
    const t = Date.UTC(2026, 0, 15, 12);
    for (const body of BODY_IDS) {
        assert.deepEqual(bodylook.bodyStateForMotion(body, "fromEarth", t), bodyState(body, t, { lightTime: true }), body);
        for (const motion of ["fixed", "orbit", "sun"])
            assert.deepEqual(bodylook.bodyStateForMotion(body, motion, t), bodyState(body, t), body + " " + motion);
    }
    assert.equal(bodylook.bodyStateForMotion("earth", "fromEarth", t), null);
    assert.equal(bodylook.bodyStateForMotion("earth", "fixed", t), null);
    for (const id of ["sun", "Earth", "", null, undefined, "toString"])
        assert.throws(() => bodylook.bodyStateForMotion(id, "fixed", t), RangeError, String(id));
});

test("the Sun: no look, upstream's fit, the corona's bound and the single place", () => {
    assert.equal(bodylook.bodyLook("sun"), null);
    assert.equal(bodylook.fit("sun"), upstream.BODIES.sun.fit);
    assert.equal(bodylook.fit("sun"), 1);
    assert.equal(bodylook.SUN_EXTENT, 3.2);
    assert.equal(bodylook.boundRadius("sun"), 3.2);
    // app/main.swift Planet.places for .sun: the single place "Sun" at (0, 0).
    assert.deepEqual(bodylook.firstPlace("sun"), { lat: 0, lon: 0 });
    assert.ok(Object.isFrozen(bodylook.firstPlace("sun")));
    assert.equal(bodylook.bodyPlace("sun", "sun"), null);
    assert.equal(bodylook.BODY_PLACES.sun, undefined);
    assert.ok(Object.isFrozen(bodylook.SUN_GRANULATION));
    // Upstream's sunMat: noise(q + time * 0.02) with q = vP / max(mu, 0.15) * 60.0.
    assert.equal(bodylook.SUN_GRANULATION.rate, 0.02);
    assert.equal(bodylook.SUN_GRANULATION.scale, 60);
    assert.equal(bodylook.SUN_GRANULATION.phasePeriodS, 100000);
});

test("sunPhase: the instant's seconds modulo 100 000 s", () => {
    assert.equal(bodylook.sunPhase(0), 0);
    assert.equal(bodylook.sunPhase(99999500), 99999.5);
    assert.equal(bodylook.sunPhase(100000000), 0);
    const t = Date.UTC(2026, 2, 20, 12, 0, 0);
    // Independent: whole seconds since the epoch modulo the period, as integers.
    assert.equal(bodylook.sunPhase(t), (t / 1000) - Math.floor(t / 1000 / 100000) * 100000);
    assert.equal(bodylook.sunPhase(t + 600000) - bodylook.sunPhase(t), 600);
    for (const bad of [NaN, Infinity, -Infinity, undefined, null, "1"])
        assert.equal(bodylook.sunPhase(bad), 0, String(bad));
    assert.ok(bodylook.sunPhase(-1500) >= 0);
});

// --- Near inferior conjunction (upstream's frame(), web/index.html lines 1993–2003) -------------

// The lit share of the disc from the phase angle of the triangle body–Earth–Sun (law of cosines on
// bodyState's distances and the Earth–Sun distance), independent of the body frame's lat/lon.
function litByPhase(body, t) {
    const s = bodyState(body, t, { lightTime: true });
    const r = s.sunDistance, d = s.earthDistance, R = earthSunDistanceAu(t);
    return (1 + (r * r + d * d - R * R) / (2 * r * d)) / 2;
}

function near(actual, expected, eps, what) {
    assert.equal(actual.length, expected.length, what);
    for (let i = 0; i < expected.length; i++)
        assert.ok(Math.abs(actual[i] - expected[i]) <= eps, what + " [" + i + "] " + actual[i] + " vs " + expected[i]);
}

test("the near-inferior-conjunction constants are upstream's", () => {
    const rule = /litFromEarth < ([0-9.]+) && shownBody !== 'moon' \? ([0-9.]+) : 0/.exec(indexSource);
    assert.ok(rule, "index.html has the ambient boost");
    assert.equal(bodylook.NIGHT_SIDE_LIT_BELOW, Number(rule[1]));
    assert.equal(bodylook.NIGHT_SIDE_AMBIENT_BOOST, Number(rule[2]));
    const note = /dist \+ \(litFromEarth < ([0-9.]+) \?/.exec(indexSource);
    assert.ok(note, "index.html has the info-line note");
    assert.equal(bodylook.NIGHT_SIDE_LIT_BELOW, Number(note[1]));
});

test("Venus at inferior conjunction: its night side raised in fromEarth only", () => {
    const t = Date.UTC(2026, 9, 24, 14);
    const state = bodylook.bodyStateForMotion("venus", "fromEarth", t);
    const lit = bodylook.litFromEarth("venus", "fromEarth", state);
    assert.ok(lit < 0.01, "lit " + lit);
    assert.ok(Math.abs(lit - litByPhase("venus", t)) < 1e-6, "lit " + lit + " vs phase " + litByPhase("venus", t));
    assert.equal(bodylook.seesNightSide(lit), true);
    const ambient = bodylook.nightAmbient("venus", "fromEarth", state);
    near(ambient, [0.0126, 0.0126, 0.0127], 1e-12, "venus fromEarth");
    assert.ok(!Object.isFrozen(ambient) && Array.isArray(ambient));
    for (const motion of ["fixed", "sun", "orbit"]) {
        const other = bodylook.bodyStateForMotion("venus", motion, t);
        assert.equal(bodylook.litFromEarth("venus", motion, other), 1, motion);
        assert.deepEqual(bodylook.nightAmbient("venus", motion, other), Array.from(bodylook.BODY_LOOK.venus.ambient), motion);
    }
});

test("Mercury is raised near inferior conjunction, the Moon around new Moon is not", () => {
    const tm = Date.UTC(2026, 10, 4, 15);
    const mercury = bodylook.bodyStateForMotion("mercury", "fromEarth", tm);
    assert.ok(bodylook.litFromEarth("mercury", "fromEarth", mercury) < 0.06);
    near(bodylook.nightAmbient("mercury", "fromEarth", mercury),
        bodylook.BODY_LOOK.mercury.ambient.map((a) => a + 0.012), 1e-12, "mercury");
    const tn = Date.UTC(2026, 0, 18, 18);
    const moon = bodylook.bodyStateForMotion("moon", "fromEarth", tn);
    const lit = bodylook.litFromEarth("moon", "fromEarth", moon);
    assert.ok(lit < 0.06, "moon lit " + lit);
    assert.ok(Math.abs(lit - litByPhase("moon", tn)) < 1e-6, "moon lit " + lit + " vs phase " + litByPhase("moon", tn));
    assert.deepEqual(bodylook.nightAmbient("moon", "fromEarth", moon), Array.from(bodylook.BODY_LOOK.moon.ambient));
});

test("Mars and the outer planets never show their night side from the Earth", () => {
    const start = Date.UTC(2025, 0, 1), end = Date.UTC(2027, 0, 1);
    for (const body of ["mars", "jupiter", "saturn", "uranus", "neptune"]) {
        let least = 1;
        for (let t = start; t < end; t += 6 * 3600000) {
            const state = bodylook.bodyStateForMotion(body, "fromEarth", t);
            const lit = bodylook.litFromEarth(body, "fromEarth", state);
            least = Math.min(least, lit);
            assert.equal(bodylook.seesNightSide(lit), false, body + " " + new Date(t).toISOString());
            assert.deepEqual(bodylook.nightAmbient(body, "fromEarth", state), Array.from(bodylook.BODY_LOOK[body].ambient));
        }
        console.log("bodylook: " + body + " least lit from the Earth in 2025–2026 " + (least * 100).toFixed(1) + " %");
    }
});

test("seesNightSide, the Earth and the Sun", () => {
    assert.equal(bodylook.seesNightSide(0.0599), true);
    assert.equal(bodylook.seesNightSide(0), true);
    assert.equal(bodylook.seesNightSide(0.06), false);
    assert.equal(bodylook.seesNightSide(1), false);
    for (const bad of [NaN, -Infinity, undefined, null, "0.01"])
        assert.equal(bodylook.seesNightSide(bad), false, String(bad));
    const t = Date.UTC(2026, 9, 24, 14);
    const venus = bodyState("venus", t, { lightTime: true });
    assert.equal(bodylook.litFromEarth("earth", "fromEarth", null), 1);
    assert.equal(bodylook.litFromEarth("sun", "fromEarth", null), 1);
    assert.equal(bodylook.litFromEarth("earth", "fromEarth", venus), 1);
    assert.equal(bodylook.litFromEarth("sun", "fromEarth", venus), 1);
    assert.equal(bodylook.litFromEarth("venus", "fromEarth", null), 1);
    assert.equal(bodylook.nightAmbient("earth", "fromEarth", null), null);
    assert.equal(bodylook.nightAmbient("sun", "fromEarth", venus), null);
    near(bodylook.nightAmbient("venus", "fromEarth", null), Array.from(bodylook.BODY_LOOK.venus.ambient), 0, "venus without a state");
});
