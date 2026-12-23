// SPDX-License-Identifier: MIT
// Behaviour of package/contents/ui/skylayout.mjs, the layout of the night sky's names and
// deep-sky objects: the same visible texts at the same places and the same symbols as an
// independent port of Earth Now's rules (tests/node/sky-labels-reference.mjs, upstream's own data
// tests/node/fixtures/sky-reference/sky.json) at fixed cameras and instants; every rule exercised;
// priority, the Earth edge and the symbol rule on synthetic items; the opacity rule; the texts and
// their translations; input checks and purity.
//
// Tolerances: box positions agree within 1e-4 px; the two sides compute the same projection in
// different coordinates (a view-projection matrix and its inverse against the camera basis), so
// they differ only by double-precision rounding (far below 1e-6 px).
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

import * as layout from "../../package/contents/ui/skylayout.mjs";
import { VIEWS, cameraBasis, projectToScreen, frameGeometry } from "../../package/contents/ui/camera.mjs";
import { skyMatrix } from "../../package/contents/ui/sky.mjs";
import { subsolarOfDate } from "../../package/contents/ui/astronomy.mjs";
import { NAMES, DSO } from "../../package/contents/data/sky-labels.mjs";
import { referenceTexts, referenceLayout, referenceSymbols } from "./sky-labels-reference.mjs";

const sky = JSON.parse(readFileSync(new URL("./fixtures/sky-reference/sky.json", import.meta.url), "utf8"));

const NIGHT_WHOLE_EARTH = Date.parse("2024-12-21T23:00:00Z");
const DECEMBER = Date.parse("2024-12-21T00:00:00Z");
const JUNE = Date.parse("2024-06-20T12:00:00Z");
const PRAGUE = { lat: 50.09, lon: 14.40 };
const sun = subsolarOfDate(JUNE);

const params = (view, place) => Object.assign({}, VIEWS[view], place);
const BASE_CASES = [
    { tag: "night Whole Earth", params: params("wholeEarth", PRAGUE), time: NIGHT_WHOLE_EARTH },
    { tag: "night Horizon", params: params("horizon", { lat: 45, lon: 10 }), time: DECEMBER },
    { tag: "night Close-up", params: params("closeUp", { lat: 30, lon: 20 }), time: DECEMBER },
    { tag: "day Whole Earth", params: params("wholeEarth", { lat: sun.lat, lon: sun.lon }), time: JUNE },
    { tag: "Side View", params: params("sideView", PRAGUE), time: NIGHT_WHOLE_EARTH },
    { tag: "Far Out", params: params("farOut", PRAGUE), time: NIGHT_WHOLE_EARTH },
];
const CASES = [];
for (const c of BASE_CASES) {
    CASES.push(Object.assign({}, c, { tag: c.tag + " 1920x1080", width: 1920, height: 1080, scale: 1 }));
    CASES.push(Object.assign({}, c, { tag: c.tag + " 1080x1920", width: 1080, height: 1920, scale: 1 }));
}
CASES.push(Object.assign({}, BASE_CASES[0], { tag: "night Whole Earth 320x180", width: 320, height: 180, scale: 1 }));
CASES.push(Object.assign({}, BASE_CASES[1], { tag: "night Horizon 1920x1080 scale 2", width: 1920, height: 1080, scale: 2 }));

// One deterministic width per displayed text and kind, given identically to both sides.
function widthOf(kind, text, scale) {
    const n = [...text].length;
    return kind === "name" ? (n * 5.9 + n * 0.16 * 9.5 + 1) * scale : (n * 5.4 + n * 0.03 * 9.5 + 1) * scale;
}
const displayed = (it) => (it.kind === "name" ? it.text.toUpperCase() : it.text);
const viewOf = (c) => ({ camera: c.params, width: c.width, height: c.height, skyMatrix: skyMatrix(c.time), scale: c.scale });

function runModule(c) {
    const items = layout.textItems(NAMES, DSO, null);
    const widths = items.map((it) => widthOf(it.kind, displayed(it), c.scale));
    return { items, placed: layout.layoutLabels(items, widths, viewOf(c)), symbols: layout.symbolPlacements(DSO, viewOf(c)) };
}

const REFERENCE_ITEMS = referenceTexts(sky);
const results = CASES.map((c) => {
    const m = runModule(c);
    const ref = referenceLayout(REFERENCE_ITEMS, (it) => widthOf(it.kind, it.text, c.scale),
        { params: c.params, width: c.width, height: c.height, time: c.time, scale: c.scale });
    const refSymbols = referenceSymbols(sky, { params: c.params, width: c.width, height: c.height, time: c.time, scale: c.scale });
    return { c, m, ref, refSymbols };
});

test("(a) the module shows the same texts at the same places and the same symbols as upstream's rules", () => {
    for (const { c, m, ref, refSymbols } of results) {
        const shown = new Map();
        const reasons = { behind: 0, offscreen: 0, earth: 0, overlap: 0 };
        m.items.forEach((it, i) => {
            const p = m.placed[i];
            if (p.show)
                shown.set(it.kind + "|" + displayed(it), p);
            else
                reasons[p.reason]++;
        });
        const refShown = new Map(ref.map((r) => [r.kind + "|" + r.text, r]));
        const symbolsShown = m.symbols.filter((s) => s.show).length;
        console.log(`${c.tag}: shown ${shown.size} texts, rejected ${JSON.stringify(reasons)}, symbols ${symbolsShown}`);
        assert.deepEqual([...shown.keys()].sort(), [...refShown.keys()].sort(), c.tag + ": shown texts");
        for (const [key, p] of shown) {
            const r = refShown.get(key);
            assert.ok(Math.abs(p.x - r.x) <= 1e-4 && Math.abs(p.y - r.y) <= 1e-4,
                `${c.tag}: ${key} at (${p.x}, ${p.y}), reference (${r.x}, ${r.y})`);
            assert.ok(Math.abs(p.w - r.w) <= 1e-9 && Math.abs(p.h - r.h) <= 1e-9, `${c.tag}: ${key} box size`);
        }
        assert.equal(m.symbols.length, refSymbols.length);
        m.symbols.forEach((s, i) => {
            assert.equal(s.show, refSymbols[i].show, `${c.tag}: symbol ${i} (${DSO[i].desig || DSO[i].src})`);
            if (s.show)
                assert.ok(Math.abs(s.x - refSymbols[i].x) <= 1e-4 && Math.abs(s.y - refSymbols[i].y) <= 1e-4, `${c.tag}: symbol ${i} place`);
        });
    }
});

test("(b) the cases exercise every rule", () => {
    const reasons = { behind: 0, offscreen: 0, earth: 0, overlap: 0 };
    let casesWithThree = 0, lateOrder = 0;
    for (const { m } of results) {
        let shown = 0;
        m.items.forEach((it, i) => {
            const p = m.placed[i];
            if (p.show) {
                shown++;
                if (it.order >= 30)
                    lateOrder++;
            } else
                reasons[p.reason]++;
        });
        if (shown >= 3)
            casesWithThree++;
    }
    console.log(`rejections over all cases ${JSON.stringify(reasons)}; cases with 3 or more texts ${casesWithThree}; shown texts of order ≥ 30 ${lateOrder}`);
    for (const r of Object.keys(reasons))
        assert.ok(reasons[r] > 0, "reason " + r + " occurs");
    assert.ok(casesWithThree >= 6, "cases with at least 3 texts: " + casesWithThree);
    assert.ok(lateOrder > 0, "a text of order ≥ 30 shows");
});

// --- Synthetic items ----------------------------------------------------------------------

const IDENTITY = Object.freeze([1, 0, 0, 0, 1, 0, 0, 0, 1]);
const SYNTHETIC = { camera: params("wholeEarth", { lat: 0, lon: 0 }), width: 1920, height: 1080, skyMatrix: IDENTITY, scale: 1 };

// The (ra, dec) whose direction (identity sky matrix) projects onto item pixel (x, y).
function anchorAt(view, x, y) {
    const cam = cameraBasis(view.camera), fr = frameGeometry(view.camera, view.width, view.height);
    const a = (x - fr.centerX) / fr.focal, b = (fr.centerY - y) / fr.focal;
    const d = { x: cam.forward.x + a * cam.right.x + b * cam.up.x, y: cam.forward.y + a * cam.right.y + b * cam.up.y,
        z: cam.forward.z + a * cam.right.z + b * cam.up.z };
    const l = Math.hypot(d.x, d.y, d.z);
    return { ra: Math.atan2(-d.z / l, d.x / l) * 180 / Math.PI, dec: Math.asin(d.y / l) * 180 / Math.PI };
}

// Does the view ray through item pixel (x, y) hit the sphere of radius² r2?
function rayHits(view, x, y, r2) {
    const cam = cameraBasis(view.camera), fr = frameGeometry(view.camera, view.width, view.height);
    const a = (x - fr.centerX) / fr.focal, b = (fr.centerY - y) / fr.focal;
    const d = [cam.forward.x + a * cam.right.x + b * cam.up.x, cam.forward.y + a * cam.right.y + b * cam.up.y,
        cam.forward.z + a * cam.right.z + b * cam.up.z];
    const l = Math.hypot(...d), P = cam.position;
    const bb = (P.x * d[0] + P.y * d[1] + P.z * d[2]) / l;
    return bb < 0 && bb * bb - (P.x * P.x + P.y * P.y + P.z * P.z - r2) > 0;
}

// The distance above the projected Earth centre, at horizontal offset dx, where the view ray leaves
// the sphere of radius² r2 (bisection).
function limbAbove(view, dx, r2) {
    const c = projectToScreen({ x: 0, y: 0, z: 0 }, view.camera, view.width, view.height);
    let lo = 0, hi = view.height;
    for (let i = 0; i < 80; i++) {
        const mid = (lo + hi) / 2;
        if (rayHits(view, c.x + dx, c.y - mid, r2))
            lo = mid;
        else
            hi = mid;
    }
    return { cx: c.x, cy: c.y, t: (lo + hi) / 2 };
}

const nameItem = (id, anchor, order) => ({ id, ra: anchor.ra, dec: anchor.dec, text: id, centre: true, order, kind: "name", rank: 1, named: true });

test("(c) of two texts at the same place the lower order wins, ties go to the earlier", () => {
    const anchor = anchorAt(SYNTHETIC, 150, 150);
    for (const [first, second, winner] of [[10, 20, 0], [20, 10, 1], [15, 15, 0]]) {
        const items = [nameItem("a", anchor, first), nameItem("b", anchor, second)];
        const placed = layout.layoutLabels(items, [40, 40], SYNTHETIC);
        assert.equal(placed[winner].show, true, `orders ${first}, ${second}: item ${winner} shows`);
        assert.equal(placed[1 - winner].show, false);
        assert.equal(placed[1 - winner].reason, "overlap");
    }
});

test("(d) a name the atmosphere sphere cuts at its middle is hidden; 1 px further out it shows", () => {
    const outer = limbAbove(SYNTHETIC, 0, 1.03), inner = limbAbove(SYNTHETIC, 0, 1);
    console.log(`limb above the Earth's centre: unit sphere ${inner.t.toFixed(3)} px, radius² 1.03 ${outer.t.toFixed(3)} px`);
    const inside = outer.cy - (outer.t - 0.5), outside = outer.cy - (outer.t + 0.5);
    assert.ok(!rayHits(SYNTHETIC, outer.cx, inside, 1), "the hidden name's middle lies outside the solid Earth");
    const hidden = layout.layoutLabels([nameItem("n", anchorAt(SYNTHETIC, outer.cx, inside), 10)], [30], SYNTHETIC)[0];
    assert.equal(hidden.show, false);
    assert.equal(hidden.reason, "earth");
    const shown = layout.layoutLabels([nameItem("n", anchorAt(SYNTHETIC, outer.cx, outside), 10)], [30], SYNTHETIC)[0];
    assert.equal(shown.show, true, "1 px further out");
    assert.ok(Math.abs(shown.y + shown.h / 2 - outside) < 1e-6, "the box's middle line is at the anchor");
});

test("(e) symbols: no overlap rule, dropped when a box corner lies on the Earth, hidden behind the camera", () => {
    const anchor = anchorAt(SYNTHETIC, 150, 150);
    const two = layout.symbolPlacements([anchor, anchor], SYNTHETIC);
    assert.deepEqual(two.map((s) => s.show), [true, true], "two symbols at one place");
    const half = layout.SYMBOL_BOX / 2;
    const limb = limbAbove(SYNTHETIC, -half, 1);
    const cornerY = (offset) => limb.cy - limb.t + offset;
    const at = (offset) => anchorAt(SYNTHETIC, limb.cx, cornerY(offset) - half);
    assert.equal(layout.symbolPlacements([at(1)], SYNTHETIC)[0].show, false, "corner 1 px inside the disc");
    assert.equal(layout.symbolPlacements([at(-1)], SYNTHETIC)[0].show, true, "corner 1 px outside the disc");
    const back = cameraBasis(SYNTHETIC.camera).forward;
    const behind = { ra: Math.atan2(back.z, -back.x) * 180 / Math.PI, dec: Math.asin(-back.y) * 180 / Math.PI };
    assert.equal(layout.symbolPlacements([behind], SYNTHETIC)[0].show, false, "behind the camera");
    const text = layout.layoutLabels([nameItem("n", behind, 10)], [30], SYNTHETIC)[0];
    assert.equal(text.reason, "behind");
});

// --- The names of the Moon and the planets ----------------------------------------------------

const bodyAnchor = (id, at, shown, offsetPx) => ({ id, ra: at.ra, dec: at.dec, shown, offsetPx });

test("(e2) bodies' names: they win overlaps, a hidden body has none, the Moon's text clears its disc", () => {
    const at = anchorAt(SYNTHETIC, 300, 200);
    const name = nameItem("Orion", anchorAt(SYNTHETIC, 330, 200), layout.ORDER_PER_RANK);
    const bodies = layout.bodyTextItems([bodyAnchor("moon", at, true, 12.5), bodyAnchor("mars", anchorAt(SYNTHETIC, 600, 200), false, 0)],
        { moon: "Mond" }, 1);
    assert.deepEqual(bodies.map((b) => b.id), ["body:moon", "body:mars"]);
    assert.equal(bodies[0].text, "Mond", "translated");
    assert.equal(bodies[1].text, "Mars", "the English name without a translation");
    assert.ok(bodies.every((b) => b.kind === "body" && b.centre === false && b.order < layout.ORDER_PER_RANK));
    assert.deepEqual(bodies[0].rgb, layout.OBJECT_RGB);
    assert.equal(bodies[0].alpha, layout.OBJECT_NAMED_ALPHA);
    const placed = layout.layoutLabels([name].concat(bodies), [60, 30, 30], SYNTHETIC);
    assert.equal(placed[1].show, true, "the Moon's name wins against a rank-1 constellation name");
    assert.equal(placed[0].show, false);
    assert.equal(placed[0].reason, "overlap");
    assert.equal(placed[2].show, false, "a body that is not drawn has no name");
    assert.equal(placed[2].reason, "hidden");
    assert.ok(Math.abs(placed[1].x - (300 + layout.OBJECT_TEXT_OFFSET + 12.5)) < 1e-6, "the Moon's text starts beyond its disc");
    // At scale 2 the offset doubles; the disc radius is item pixels already.
    const two = layout.bodyTextItems([bodyAnchor("moon", at, true, 12.5)], null, 2);
    assert.equal(two[0].offset, 2 * layout.OBJECT_TEXT_OFFSET + 12.5);
});

test("(e3) bodies' names follow the Earth-edge, off-screen and behind rules", () => {
    const outer = limbAbove(SYNTHETIC, 0, 1.03);
    const onEdge = bodyAnchor("venus", anchorAt(SYNTHETIC, outer.cx - layout.OBJECT_TEXT_OFFSET - 15, outer.cy - (outer.t - 0.5)), true, 0);
    const off = bodyAnchor("jupiter", anchorAt(SYNTHETIC, SYNTHETIC.width + 50, 200), true, 0);
    // Behind the camera: the direction opposite the view direction.
    const ahead = anchorAt(SYNTHETIC, SYNTHETIC.width / 2, SYNTHETIC.height / 2);
    const behind = bodyAnchor("saturn", { ra: ahead.ra + 180, dec: -ahead.dec }, true, 0);
    const placed = layout.layoutLabels(layout.bodyTextItems([onEdge, off, behind], null, 1), [30, 30, 30], SYNTHETIC);
    assert.deepEqual(placed.map((p) => p.reason), ["earth", "offscreen", "behind"]);
});

test("(e4) an item without offset lays out exactly as before", () => {
    const at = anchorAt(SYNTHETIC, 400, 300);
    const object = { id: "dso:x", ra: at.ra, dec: at.dec, text: "x", centre: false, order: 20, kind: "object", rank: 0, named: true };
    const placed = layout.layoutLabels([object], [25], SYNTHETIC)[0];
    assert.ok(Math.abs(placed.x - (400 + layout.OBJECT_TEXT_OFFSET)) < 1e-9);
    const scaled = layout.layoutLabels([object], [25], Object.assign({}, SYNTHETIC, { scale: 2 }))[0];
    assert.ok(Math.abs(scaled.x - (400 + 2 * layout.OBJECT_TEXT_OFFSET)) < 1e-9);
});

test("(e5) taken boxes hide the texts that overlap them, bodies' names too, and nothing else", () => {
    // A name, an object text and a body's name, far apart; their padded boxes.
    const items = [
        nameItem("name", anchorAt(SYNTHETIC, 300, 150), 10),
        Object.assign(nameItem("object", anchorAt(SYNTHETIC, 960, 100), 15), { centre: false, kind: "object" }),
        layout.bodyTextItems([Object.assign({ id: "moon", shown: true, offsetPx: 0 }, anchorAt(SYNTHETIC, 1500, 150))], null, 1)[0],
    ];
    const widths = [60, 50, 30], free = layout.layoutLabels(items, widths, SYNTHETIC);
    assert.ok(free.every((b) => b.show));
    const padded = (b) => [b.x - layout.LABEL_PAD_X, b.y - layout.LABEL_PAD_Y, b.x + b.w + layout.LABEL_PAD_X, b.y + b.h + layout.LABEL_PAD_Y];
    free.forEach((own, i) => {
        const [x0, y0, x1, y1] = padded(own);
        // Boxes of 20 × 20 at each side, 0.01 px into the padded box or beside it.
        for (const [d, hidden] of [[0.01, true], [-0.01, false]]) {
            for (const box of [[x1 - d, y0, x1 + 20, y1], [x0 - 20, y0, x0 + d, y1], [x0, y0 - 20, x1, y0 + d], [x0, y1 - d, x1, y1 + 20]]) {
                const placed = layout.layoutLabels(items, widths, SYNTHETIC, [box]);
                placed.forEach((b, k) => {
                    assert.equal(b.show, !(hidden && k === i), `${items[k].id} beside ${items[i].id}, ${d} px`);
                    assert.equal(b.reason, hidden && k === i ? "overlap" : null);
                    assert.deepEqual([b.x, b.y, b.w, b.h], [free[k].x, free[k].y, free[k].w, free[k].h]);
                });
            }
        }
    });
});

test("(e6) a text that a taken box hides leaves its place to the next one", () => {
    const items = [nameItem("first", anchorAt(SYNTHETIC, 300, 150), 10), nameItem("second", anchorAt(SYNTHETIC, 300, 150), 20)];
    // The first is wider than the second: the box lies over its right end only.
    const widths = [100, 40], alone = layout.layoutLabels(items, widths, SYNTHETIC);
    assert.deepEqual(alone.map((b) => b.reason), [null, "overlap"]);
    const end = alone[0].x + alone[0].w;
    const placed = layout.layoutLabels(items, widths, SYNTHETIC, [[end - 5, alone[0].y, end + 20, alone[0].y + 10]]);
    assert.deepEqual(placed.map((b) => b.reason), ["overlap", null]);
});

test("(e7) no taken box changes nothing, and one leaves the symbols alone", () => {
    for (const { c, m } of results) {
        const items = layout.textItems(NAMES, DSO, null), widths = items.map((it) => widthOf(it.kind, displayed(it), c.scale));
        assert.deepEqual(layout.layoutLabels(items, widths, viewOf(c), []), m.placed, c.tag);
        const all = layout.layoutLabels(items, widths, viewOf(c), [[0, 0, c.width, c.height]]);
        assert.equal(all.filter((b) => b.show).length, 0, c.tag);
        assert.deepEqual(layout.symbolPlacements(DSO, viewOf(c)), m.symbols, c.tag);
    }
});

test("(f) opacity: k = 0.5 + 0.5 · dark, lines 0.34 · k", () => {
    assert.equal(layout.labelOpacity(0), 0.5);
    assert.equal(layout.labelOpacity(1), 1);
    assert.equal(layout.labelOpacity(0.5), 0.75);
    assert.equal(layout.labelOpacity(-3), 0.5);
    assert.equal(layout.labelOpacity(7), 1);
    assert.equal(layout.lineOpacity(1), 0.34);
    assert.equal(layout.lineOpacity(0), 0.17);
});

test("(g) the texts: names, designations with common names, translations only of names", () => {
    const items = layout.textItems(NAMES, DSO, null);
    const withText = DSO.filter((d) => d.desig || d.name).length;
    assert.equal(items.length, NAMES.length + withText);
    assert.deepEqual(items.slice(0, NAMES.length).map((it) => it.id), NAMES.map((n) => "name:" + n.key), "names first, in data order");
    const byId = new Map(items.map((it) => [it.id, it]));
    assert.equal(byId.get("dso:M57").text, "M57 Ring Nebula");
    const designationOnly = DSO.find((d) => d.desig && !d.name);
    assert.equal(byId.get("dso:" + designationOnly.desig).text, designationOnly.desig);
    assert.equal(byId.get("dso:" + designationOnly.desig).order, 35 + 0.1 * designationOnly.mag);
    const nameOnly = DSO.find((d) => !d.desig && d.name);
    assert.equal(byId.get("dso:" + nameOnly.src).text, nameOnly.name);
    assert.equal(byId.get("dso:" + nameOnly.src).order, 15 + 0.1 * nameOnly.mag);
    assert.equal(byId.get("name:Ori").text, "Orion");
    assert.equal(byId.get("name:Ori").order, 10 * NAMES.find((n) => n.key === "Ori").rank);

    const looked = [];
    const objects = new Proxy({ M57: "Y" }, { get: (target, key) => { looked.push(key); return target[key]; } });
    const translated = layout.textItems(NAMES, DSO, { constellations: { Ori: "X" }, objects: objects });
    const tById = new Map(translated.map((it) => [it.id, it]));
    assert.equal(tById.get("name:Ori").text, "X");
    assert.equal(tById.get("dso:M57").text, "M57 Y");
    assert.equal(tById.get("name:And").text, "Andromeda", "a missing translation keeps the data text");
    const named = new Set(DSO.filter((d) => d.name).map((d) => d.desig || d.src));
    assert.equal(looked.length, named.size, "one lookup per object with a common name");
    for (const key of looked)
        assert.ok(named.has(key), key + " is looked up although it has no common name");
});

test("(h) invalid inputs throw TypeError; no function reads the clock", () => {
    const items = [nameItem("n", { ra: 0, dec: 0 }, 10)];
    const good = SYNTHETIC;
    const bad = [
        Object.assign({}, good, { width: NaN }),
        Object.assign({}, good, { height: Infinity }),
        Object.assign({}, good, { scale: undefined }),
        Object.assign({}, good, { skyMatrix: [1, 0, 0] }),
        Object.assign({}, good, { skyMatrix: [1, 0, 0, 0, 1, 0, 0, 0, NaN] }),
        Object.assign({}, good, { skyMatrix: null }),
        Object.assign({}, good, { camera: null }),
        null,
    ];
    for (const view of bad) {
        assert.throws(() => layout.layoutLabels(items, [10], view), TypeError);
        assert.throws(() => layout.symbolPlacements(DSO, view), TypeError);
    }
    assert.throws(() => layout.layoutLabels(items, [NaN], good), TypeError);
    for (const taken of [null, {}, [[0, 0, 10]], [[0, 0, 10, NaN]], [[0, 0, Infinity, 10]], [null], ["0,0,1,1"]])
        assert.throws(() => layout.layoutLabels(items, [10], good, taken), TypeError);

    const run = () => {
        const c = CASES[0];
        const m = runModule(c);
        return [m.placed, m.symbols, layout.labelOpacity(0.3), layout.lineOpacity(0.3)];
    };
    const expected = run();
    const RealDate = Date, realNow = Date.now;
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
    let got;
    const view = viewOf(CASES[0]);
    try {
        globalThis.Date = ClocklessDate;
        RealDate.now = ClocklessDate.now;
        const m = layout.textItems(NAMES, DSO, null);
        const widths = m.map((it) => widthOf(it.kind, displayed(it), 1));
        got = [layout.layoutLabels(m, widths, view), layout.symbolPlacements(DSO, view), layout.labelOpacity(0.3), layout.lineOpacity(0.3)];
    } finally {
        globalThis.Date = RealDate;
        RealDate.now = realNow;
    }
    assert.deepEqual(got, expected);
});
