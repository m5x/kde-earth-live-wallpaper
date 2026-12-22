// SPDX-License-Identifier: MIT
// Headless pixel assertions of the night sky's constellations (SkyLabels.qml in the assembled
// EarthView, build/package, see tools/build.sh): the constellation figures, names and deep-sky
// objects, in a 960×540 landscape and a 540×960 portrait frame, with the real textures, cloud mode
// "off", motion "fixed", a frozen clock and the night sky on. The figure segments come from the
// shipped line table, decoded by tools/render-test.sh into build/render/fixtures/lines.mjs. Each
// scenario compares the view with the constellations off and on, or measures them against
// skylayout.mjs and the sky module:
// (a) the Earth hides the lines and symbols: no pixel of the Earth's disc changes outside the texts;
// (b) the lines are antialiased, their weight constant along a line, their width following the
//     scale factor;
// (c) the lines stand where the sky puts the stars and turn with them (half an hour apart);
// (d) the shown texts and symbols are skylayout.mjs's, at its places;
// (e) the opacity of texts, symbols and lines follows the darkness of the view;
// (f) text and symbol sizes follow the scale factor;
// (g) the symbols are drawn as upstream draws them, the open cluster dashed (at size scale 2,
//     where its 14 dashes and gaps span whole pixels);
// (h) nothing of the constellations exists with them or the night sky off;
// (i) the cost of one layout and redraw (logged, not asserted).
// Every view shows the black Milky Way map (build/render/fixtures/milkyway-black.ktx), which adds
// nothing. The scale factor is simulated with NightSky.sizeScale at device pixel ratio 1. Gains
// are measured in the encoded (sRGB) channel values: the lines blend over what lies below in
// encoded values, so the gain there is proportional to the line's coverage. Every measured value is
// logged. See docs/renderer.md "Constellations and deep-sky objects" and docs/development.md.
import QtQuick
import QtTest
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/astronomy.mjs" as Astronomy
import "../../build/package/contents/ui/sky.mjs" as Sky
import "../../build/package/contents/ui/skylayout.mjs" as SkyLayout
import "../../build/package/contents/data/sky-labels.mjs" as SkyData
import "../../build/render/fixtures/lines.mjs" as Lines

// TestCase itself is invisible, so the views under test are parented to this visible root,
// which is large enough for both orientations.
Item {
    id: root

    width: 960
    height: 960

    TestCase {
        id: testCase

        name: "SkyLabels"
        when: windowShown

        readonly property var orientations: [
            { name: "landscape", width: 960, height: 540 },
            { name: "portrait", width: 540, height: 960 }
        ]
        readonly property var landscape: orientations[0]
        readonly property real deg: Math.PI / 180
        readonly property real june: Date.parse("2024-06-20T12:00:00Z")
        readonly property real december: Date.parse("2024-12-21T00:00:00Z")
        // grabImage(item) grabs the window region, so the view to grab is raised above the others.
        property int zTop: 1

        SignalSpy {
            id: frameSpy
            signalName: "frameSwapped"
        }

        // --- Helpers ------------------------------------------------------------------

        function wrap180(a) {
            return ((a % 360) + 540) % 360 - 180;
        }

        function quantile(values, q) {
            const s = values.slice().sort((a, b) => a - b);
            return s[Math.min(s.length - 1, Math.floor(q * (s.length - 1) + 0.5))];
        }

        function mean(values) {
            return values.reduce((a, b) => a + b, 0) / values.length;
        }

        function fmt(v) {
            return Number(v).toFixed(4);
        }

        // The night Whole Earth of the reference case night-sky-whole-earth-night: over the
        // antisolar point at the June instant.
        function nightProps() {
            const sun = Astronomy.subsolarOfDate(june);
            return { time: june, view: "wholeEarth", lat: -sun.lat, lon: wrap180(sun.lon + 180) };
        }

        function horizonProps() {
            return { time: december, view: "horizon", lat: 45, lon: 10 };
        }

        // Creates an EarthView with the night sky on, raised above the other views, and waits until it
        // is drawn with the night sky (and the constellations, when on) ready.
        function create(props, size) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            frameSpy.target = root.Window.window;
            verify(frameSpy.valid, "the test window does not expose frameSwapped");
            const initial = Object.assign({ z: ++zTop, width: size.width, height: size.height, motion: "fixed", timeScale: 0,
                cloudMode: "off", nightSky: true, skyLabels: false,
                milkyWayMap: Qt.resolvedUrl("../../build/render/fixtures/milkyway-black.ktx").toString() }, props);
            if (props.time !== undefined) {
                initial.clockStart = props.time;
                delete initial.time;
            }
            const view = createTemporaryObject(component, root, initial);
            verify(view, "EarthView could not be instantiated");
            tryVerify(() => view.ready, 30000, "the view did not become ready");
            waitSky(view);
            return view;
        }

        // Two rendered frames after the view's last change.
        function frames(view) {
            for (let i = 0; i < 2; ++i) {
                frameSpy.clear();
                view.boost(0);
                frameSpy.wait(10000);
            }
        }

        // Waits until the night sky (if on) is drawn with its Milky Way map settled, and the
        // constellations are ready (on) or gone (off), then for two frames.
        function waitSky(view) {
            if (view.nightSky) {
                tryVerify(() => findChild(view, "nightSky") !== null && findChild(view, "nightSky").ready, 30000,
                    "the night sky did not become ready");
                const milkyWay = findChild(view, "milkyWay"), milkyWayImage = findChild(view, "milkyWayImage");
                tryVerify(() => milkyWayImage.status !== Image.Loading && (milkyWayImage.status !== Image.Ready || milkyWay.shown),
                    30000, "the Milky Way map did not settle");
            }
            if (view.nightSky && view.skyLabels)
                tryVerify(() => findChild(view, "skyLabels") !== null && findChild(view, "skyLabels").ready, 30000,
                    "the constellations did not become ready");
            else
                tryVerify(() => findChild(view, "skyLabels") === null, 5000, "the constellations are still loaded");
            frames(view);
        }

        function setLabels(view, on) {
            view.skyLabels = on;
            waitSky(view);
        }

        function setTime(view, t) {
            view.clockStart = t;
            const scheduler = findChild(view, "redrawScheduler");
            tryVerify(() => scheduler.timeMs === t, 5000, "the view did not show the instant");
            frames(view);
        }

        function grab(view) {
            view.z = ++zTop;
            frames(view);
            const image = grabImage(view);
            compare(image.width, view.width, "grabbed image width");
            compare(image.height, view.height, "grabbed image height");
            return image;
        }

        // The item position of an Earth-fixed direction at infinity: { x, y, inFront }.
        function projectDirection(e, params, size) {
            const c = Camera.cameraBasis(params).position;
            return Camera.projectToScreen({ x: c.x + 1e6 * e.x, y: c.y + 1e6 * e.y, z: c.z + 1e6 * e.z }, params,
                size.width, size.height);
        }

        // A fixture segment's ends on screen at the instant: { x0, y0, x1, y1, inFront }.
        function segmentScreen(seg, t, params, size) {
            const a = projectDirection(Sky.skyDirection(seg[0], seg[1], t), params, size);
            const b = projectDirection(Sky.skyDirection(seg[2], seg[3], t), params, size);
            return { x0: a.x, y0: a.y, x1: b.x, y1: b.y, inFront: a.inFront && b.inFront };
        }

        function pointSegmentDistance(px, py, s) {
            const dx = s.x1 - s.x0, dy = s.y1 - s.y0;
            const l2 = dx * dx + dy * dy;
            const t = l2 > 0 ? Math.max(0, Math.min(1, ((px - s.x0) * dx + (py - s.y0) * dy) / l2)) : 0;
            return Math.hypot(px - (s.x0 + t * dx), py - (s.y0 + t * dy));
        }

        function pointLineDistance(px, py, s) {
            const dx = s.x1 - s.x0, dy = s.y1 - s.y0;
            return Math.abs((px - s.x0) * dy - (py - s.y0) * dx) / Math.hypot(dx, dy);
        }

        // The ray through item point (x, y): its closest approach to the Earth's centre and the angle
        // of one pixel, as shaders/earth.frag. rayGeometry computes a view's camera basis and frame
        // geometry once; rayIn traces one ray in it, so a per-pixel loop computes the geometry once
        // per view; rayAt does both for a single point.
        function rayGeometry(params, size) {
            return { cam: Camera.cameraBasis(params), frame: Camera.frameGeometry(params, size.width, size.height) };
        }

        function rayIn(g, x, y) {
            const cam = g.cam, frame = g.frame;
            const f = frame.focal;
            const a = (x - frame.centerX) / f, b = (frame.centerY - y) / f;
            const qx = cam.forward.x + a * cam.right.x + b * cam.up.x;
            const qy = cam.forward.y + a * cam.right.y + b * cam.up.y;
            const qz = cam.forward.z + a * cam.right.z + b * cam.up.z;
            const l = Math.sqrt(qx * qx + qy * qy + qz * qz);
            const p = cam.position;
            const tca = -(p.x * qx + p.y * qy + p.z * qz) / l;
            const m = Math.sqrt(Math.max(p.x * p.x + p.y * p.y + p.z * p.z - tca * tca, 0));
            return { tca: tca, m: m, pixelAngle: 1 / f / l };
        }

        function rayAt(params, size, x, y) {
            return rayIn(rayGeometry(params, size), x, y);
        }

        // How many pixels the point lies outside the Earth's disc (negative inside).
        function outsideDisc(params, size, x, y) {
            const r = rayAt(params, size, x, y);
            return r.tca > 0 ? (r.m - 1) / (r.tca * r.pixelAngle) : 1e9;
        }

        // The constellations' delegates: { texts: [Text], symbols: [Shape] } of the SkyLabels item.
        function delegates(labels) {
            const texts = [], symbols = [];
            for (const child of labels.children) {
                const name = child.objectName;
                if (name.startsWith("skyText:"))
                    texts.push(child);
                else if (name.startsWith("skySymbol:"))
                    symbols.push(child);
            }
            return { texts: texts, symbols: symbols };
        }

        // The rectangles of the visible texts and symbols: [{ x, y, w, h, id }].
        function shownRects(labels) {
            const d = delegates(labels), rects = [];
            for (const item of d.texts.concat(d.symbols))
                if (item.visible)
                    rects.push({ x: item.x, y: item.y, w: item.width, h: item.height, id: item.objectName });
            return rects;
        }

        function inRect(x, y, r, grow) {
            return x >= r.x - grow && x < r.x + r.w + grow && y >= r.y - grow && y < r.y + r.h + grow;
        }

        // The encoded gain of pixel (x, y) from off to on: the mean of the three channels, 0–1.
        function gain(on, off, x, y) {
            return ((on.red(x, y) - off.red(x, y)) + (on.green(x, y) - off.green(x, y)) + (on.blue(x, y) - off.blue(x, y))) / 3 / 255;
        }

        function differs(on, off, x, y) {
            return on.red(x, y) !== off.red(x, y) || on.green(x, y) !== off.green(x, y) || on.blue(x, y) !== off.blue(x, y);
        }

        // Every fixture segment fully on screen at instant t (at least 10 px inside the frame, at least
        // 40 px long, at 20°–70° from the horizontal, at least margin px outside the Earth's disc along
        // its length): [{ i, s }].
        function segmentCandidates(t, params, size, margin) {
            const result = [];
            for (let i = 0; i < Lines.SEGMENTS.length; ++i) {
                const s = segmentScreen(Lines.SEGMENTS[i], t, params, size);
                if (!s.inFront)
                    continue;
                if (Math.min(s.x0, s.x1) < 10 || Math.min(s.y0, s.y1) < 10 || Math.max(s.x0, s.x1) > size.width - 10
                    || Math.max(s.y0, s.y1) > size.height - 10)
                    continue;
                const dx = s.x1 - s.x0, dy = s.y1 - s.y0;
                const angle = Math.atan2(Math.abs(dy), Math.abs(dx)) / deg;
                if (Math.hypot(dx, dy) < 40 || angle < 20 || angle > 70)
                    continue;
                let clear = true;
                for (let k = 0; k <= 20 && clear; ++k)
                    clear = outsideDisc(params, size, s.x0 + dx * k / 20, s.y0 + dy * k / 20) >= margin;
                if (clear)
                    result.push({ i: i, s: s });
            }
            return result;
        }

        // The places of the 10 profiles along a segment (t from 0.2 to 0.8).
        function profilePoints(s) {
            const points = [];
            for (let k = 0; k < 10; ++k) {
                const t = 0.2 + 0.6 * k / 9;
                points.push({ x: s.x0 + t * (s.x1 - s.x0), y: s.y0 + t * (s.y1 - s.y0) });
            }
            return points;
        }

        // Is the segment's neighbourhood free of other things that change with the constellations: no
        // shown text or symbol within 10 px of it, no other fixture segment within 8 px of a profile?
        function segmentClear(c, t, params, size, rects) {
            const s = c.s;
            for (let k = 0; k <= 20; ++k) {
                const x = s.x0 + (s.x1 - s.x0) * k / 20, y = s.y0 + (s.y1 - s.y0) * k / 20;
                if (rects.some(r => inRect(x, y, r, 10)))
                    return false;
            }
            const points = profilePoints(s);
            for (let j = 0; j < Lines.SEGMENTS.length; ++j) {
                if (j === c.i)
                    continue;
                const o = segmentScreen(Lines.SEGMENTS[j], t, params, size);
                if (!o.inFront)
                    continue;
                if (points.some(p => pointSegmentDistance(p.x, p.y, o) < 8))
                    return false;
            }
            return true;
        }

        // The 10 profiles across a segment: for each, 7 pixels across the line (a column for a line
        // nearer the horizontal, a row otherwise): { sum, max, partial, peak: { x, y } } of the
        // encoded gains.
        function profiles(on, off, s) {
            const columns = Math.abs(s.x1 - s.x0) >= Math.abs(s.y1 - s.y0);
            return profilePoints(s).map(p => {
                const cx = Math.floor(p.x), cy = Math.floor(p.y);
                const gains = [];
                for (let k = -3; k <= 3; ++k) {
                    const x = columns ? cx : cx + k, y = columns ? cy + k : cy;
                    gains.push({ x: x, y: y, g: gain(on, off, x, y) });
                }
                const max = Math.max.apply(null, gains.map(q => q.g));
                const peak = gains.find(q => q.g === max);
                return {
                    sum: gains.reduce((a, q) => a + q.g, 0),
                    max: max,
                    partial: gains.some(q => q.g >= 0.1 * max && q.g <= 0.9 * max),
                    peak: { x: peak.x + 0.5, y: peak.y + 0.5 }
                };
            });
        }

        // skylayout.mjs's layout for the view at its instant, from the item's own text widths:
        // { texts: [{ id, show, x, y, reason }], symbols: [{ id, show, x, y }] }.
        function moduleLayout(view, labels) {
            const size = { width: labels.width, height: labels.height };
            const d = delegates(labels);
            const byName = {};
            for (const t of d.texts)
                byName[t.objectName] = t;
            const items = labels.items;
            const widths = items.map(it => byName["skyText:" + it.id].implicitWidth);
            const v = { camera: view.cameraParams, width: size.width, height: size.height,
                skyMatrix: Sky.skyMatrix(findChild(view, "redrawScheduler").timeMs), scale: labels.labelScale };
            const placed = SkyLayout.layoutLabels(items, widths, v);
            const symbols = SkyLayout.symbolPlacements(SkyData.DSO, v);
            return {
                texts: items.map((it, i) => Object.assign({ id: it.id }, placed[i])),
                symbols: SkyData.DSO.map((o, i) => Object.assign({ id: o.desig || o.src, kind: o.kind }, symbols[i]))
            };
        }

        function initTestCase() {
            console.log("GraphicsInfo: api " + GraphicsInfo.api + ", OpenGL " + GraphicsInfo.majorVersion + "."
                + GraphicsInfo.minorVersion + ", profile " + GraphicsInfo.profile);
            verify(Lines.SEGMENTS.length > 500, "the line fixture holds the figures: " + Lines.SEGMENTS.length);
        }

        // --- (a) The Earth hides lines and symbols ------------------------------------------------

        function test_earthHides_data() {
            return [
                { tag: "whole-earth-landscape", props: nightProps(), size: orientations[0] },
                { tag: "whole-earth-portrait", props: nightProps(), size: orientations[1] },
                { tag: "inside-shell", props: Object.assign(horizonProps(), { zoom: 12, pitch: 75 }), size: orientations[0] }
            ];
        }

        function test_earthHides(data) {
            const view = create(data.props, data.size);
            const off = grab(view);
            setLabels(view, true);
            const on = grab(view);
            const labels = findChild(view, "skyLabels");
            const textRects = shownRects(labels).filter(r => r.id.startsWith("skyText:"));
            const params = view.cameraParams, size = data.size;
            const geometry = rayGeometry(params, size);
            let disc = 0, discChanged = 0, outsideChanged = 0;
            for (let y = 0; y < size.height; ++y) {
                for (let x = 0; x < size.width; ++x) {
                    const differs = off.red(x, y) !== on.red(x, y) || off.green(x, y) !== on.green(x, y) || off.blue(x, y) !== on.blue(x, y);
                    const ray = rayIn(geometry, x + 0.5, y + 0.5);
                    if (ray.tca > 0 && (1 - ray.m) / ray.tca > 2 * ray.pixelAngle) {
                        if (textRects.some(r => inRect(x, y, r, 1)))
                            continue;
                        ++disc;
                        if (differs)
                            ++discChanged;
                    } else if (differs) {
                        ++outsideChanged;
                    }
                }
            }
            console.log("skylabels (a) " + data.tag + ": disc pixels outside the texts " + disc + ", changed " + discChanged
                + "; pixels outside the disc changed " + outsideChanged + "; shown " + JSON.stringify(labels.shownIds)
                + ", symbols " + JSON.stringify(labels.shownSymbolIds));
            verify(disc > 1000, "the disc is in view: " + disc);
            compare(discChanged, 0, "lines or symbols drawn over the Earth's disc");
            verify(outsideChanged > 50, "the constellations change pixels outside the disc: " + outsideChanged);
        }

        // --- (b) Antialiased lines whose width follows the scale factor, (c) at their places -------

        function test_lines() {
            const size = landscape;
            const props = nightProps();
            const t1 = props.time;
            const view = create(props, size);
            const params = view.cameraParams;
            // Half an hour later the sky has turned by 7.5°: the figures move by more than 100 px.
            const t2 = t1 + 1800000;
            const atT1 = segmentCandidates(t1, params, size, 10).filter(c => segmentClear(c, t1, params, size, []));
            const sky = findChild(view, "nightSky");
            // Both instants at size scale 1, then t1 at size scale 2; off and on each.
            const shots = [];
            for (const step of [{ t: t1, scale: 1 }, { t: t2, scale: 1 }, { t: t1, scale: 2 }]) {
                sky.sizeScale = step.scale;
                setTime(view, step.t);
                setLabels(view, false);
                const off = grab(view);
                setLabels(view, true);
                const on = grab(view);
                shots.push({ t: step.t, scale: step.scale, off: off, on: on, rects: shownRects(findChild(view, "skyLabels")) });
            }
            const atT2 = segmentCandidates(t2, params, size, 10).map(c => c.i);
            const picked = atT1.filter(c => {
                if (atT2.indexOf(c.i) < 0)
                    return false;
                const c2 = { i: c.i, s: segmentScreen(Lines.SEGMENTS[c.i], t2, params, size) };
                if (Math.hypot(c2.s.x0 - c.s.x0, c2.s.y0 - c.s.y0) <= 20)
                    return false;
                return segmentClear(c, t1, params, size, shots[0].rects) && segmentClear(c2, t2, params, size, shots[1].rects)
                    && segmentClear(c, t1, params, size, shots[2].rects);
            });
            verify(picked.length > 0, "a figure segment fully in view and clear of other items at both instants");
            const c = picked[0];
            const s1 = c.s, s2 = segmentScreen(Lines.SEGMENTS[c.i], t2, params, size);
            const p1 = profiles(shots[0].on, shots[0].off, s1);
            const p2 = profiles(shots[1].on, shots[1].off, s2);
            const pWide = profiles(shots[2].on, shots[2].off, s1);
            const sums = p1.map(p => p.sum);
            const m = mean(sums);
            const cv = Math.sqrt(mean(sums.map(v => (v - m) * (v - m)))) / m;
            const partial = p1.filter(p => p.partial).length;
            const widthRatio = mean(pWide.map(p => p.sum)) / m;
            const offsets1 = p1.map(p => pointLineDistance(p.peak.x, p.peak.y, s1));
            const offsets2 = p2.map(p => pointLineDistance(p.peak.x, p.peak.y, s2));
            console.log("skylabels (b): segment " + c.i + " " + JSON.stringify(Lines.SEGMENTS[c.i]) + " from (" + fmt(s1.x0) + ", "
                + fmt(s1.y0) + ") to (" + fmt(s1.x1) + ", " + fmt(s1.y1) + "), " + picked.length + " candidates; profile sums "
                + sums.map(fmt).join(" ") + "; mean " + fmt(m) + ", coefficient of variation " + fmt(cv)
                + "; profiles with a partial pixel " + partial + "; mean sum at size scale 2 " + fmt(mean(pWide.map(p => p.sum)))
                + ", ratio " + fmt(widthRatio));
            console.log("skylabels (c): moved " + fmt(Math.hypot(s2.x0 - s1.x0, s2.y0 - s1.y0)) + " px in half an hour; peak distance from the "
                + "projected line at t1 " + offsets1.map(fmt).join(" ") + ", at t2 " + offsets2.map(fmt).join(" "));
            verify(m > 0, "the line adds light");
            verify(cv <= 0.15, "constant weight along the line: " + cv);
            verify(partial >= 5, "antialiased: profiles with a partial pixel " + partial);
            verify(widthRatio >= 1.6 && widthRatio <= 2.4, "width follows the scale factor: " + widthRatio);
            verify(Math.max.apply(null, offsets1) <= 1, "the line at its stars at t1");
            verify(Math.max.apply(null, offsets2) <= 1, "the line at its stars at t2");
            verify(p2.every(p => p.sum > 0.5 * m), "the line drawn at t2");
        }

        // --- (d) The item's visible set equals the module's -----------------------------------------

        function test_layout_data() {
            const rows = [];
            for (const o of orientations) {
                rows.push({ tag: "horizon-" + o.name, props: horizonProps(), size: o });
                rows.push({ tag: "whole-earth-" + o.name, props: nightProps(), size: o });
            }
            return rows;
        }

        property var layoutReasons: ({ overlap: 0, earth: 0 })

        function test_layout(data) {
            const view = create(Object.assign({ skyLabels: true }, data.props), data.size);
            const labels = findChild(view, "skyLabels");
            const d = delegates(labels);
            const expected = moduleLayout(view, labels);
            const byName = {};
            for (const item of d.texts.concat(d.symbols))
                byName[item.objectName] = item;
            const reasons = {};
            let texts = 0, symbols = 0;
            for (const t of expected.texts) {
                const item = byName["skyText:" + t.id];
                compare(item.visible, t.show, data.tag + ": text " + t.id);
                if (t.show) {
                    ++texts;
                    verify(Math.abs(item.x - t.x) <= 0.01 && Math.abs(item.y - t.y) <= 0.01,
                        data.tag + ": " + t.id + " at (" + item.x + ", " + item.y + "), module (" + t.x + ", " + t.y + ")");
                } else
                    reasons[t.reason] = (reasons[t.reason] || 0) + 1;
            }
            const half = SkyLayout.SYMBOL_BOX * labels.labelScale / 2;
            for (const s of expected.symbols) {
                const item = byName["skySymbol:" + s.id];
                compare(item.visible, s.show, data.tag + ": symbol " + s.id);
                if (s.show) {
                    ++symbols;
                    verify(Math.abs(item.x + half - s.x) <= 0.01 && Math.abs(item.y + half - s.y) <= 0.01, data.tag + ": symbol " + s.id);
                }
            }
            layoutReasons = { overlap: layoutReasons.overlap + (reasons.overlap || 0), earth: layoutReasons.earth + (reasons.earth || 0) };
            console.log("skylabels (d) " + data.tag + ": " + texts + " texts and " + symbols + " symbols as the module places them; "
                + "rejected " + JSON.stringify(reasons));
            verify(texts >= 3, "texts shown: " + texts);
        }

        // Runs after the test_layout rows (alphabetical order).
        function test_layoutRules() {
            console.log("skylabels (d): rejected over the layout cases " + JSON.stringify(layoutReasons));
            verify(layoutReasons.earth > 0, "a text cut by the Earth's edge");
            verify(layoutReasons.overlap > 0, "a text rejected for overlap");
        }

        // --- (e) Opacity follows darkness ---------------------------------------------------------

        function test_opacity() {
            const size = landscape;
            const t1 = Date.parse("2024-03-20T00:00:00Z");
            const lon = wrap180(Astronomy.subsolarOfDate(t1).lon + 180);
            // 182 sidereal days later: the same sky at the same Earth-fixed place, the camera on the day side.
            const t2 = t1 + 182 * 86164.0905 * 1000;
            compare(Sky.exposureAt(0, lon, t1).dark, 1, "night at t1");
            compare(Sky.exposureAt(0, lon, t2).dark, 0, "day at t2");
            const view = create({ time: t1, view: "wholeEarth", lat: 0, lon: lon }, size);
            const params = view.cameraParams;
            const shots = [];
            for (const t of [t1, t2]) {
                setTime(view, t);
                setLabels(view, false);
                const off = grab(view);
                setLabels(view, true);
                const on = grab(view);
                const labels = findChild(view, "skyLabels");
                const d = delegates(labels);
                const opacities = d.texts.concat(d.symbols).filter(item => item.visible).map(item => item.opacity);
                shots.push({ off: off, on: on, rects: shownRects(labels), opacities: opacities });
            }
            console.log("skylabels (e): opacities of the shown texts and symbols at night " + JSON.stringify(shots[0].opacities)
                + ", by day " + JSON.stringify(shots[1].opacities));
            verify(shots[0].opacities.length > 0 && shots[1].opacities.length > 0, "texts or symbols shown at both instants");
            verify(shots[0].opacities.every(o => Math.abs(o - 1) <= 1e-6), "opacity 1 at night");
            verify(shots[1].opacities.every(o => Math.abs(o - 0.5) <= 1e-6), "opacity 0.5 by day");
            const picked = segmentCandidates(t1, params, size, 20).filter(c => segmentClear(c, t1, params, size, shots[0].rects)
                && segmentClear({ i: c.i, s: segmentScreen(Lines.SEGMENTS[c.i], t2, params, size) }, t2, params, size, shots[1].rects));
            verify(picked.length > 0, "a figure segment in view and clear at both instants");
            const c = picked[0];
            const night = mean(profiles(shots[0].on, shots[0].off, c.s).map(p => p.sum));
            const day = mean(profiles(shots[1].on, shots[1].off, segmentScreen(Lines.SEGMENTS[c.i], t2, params, size)).map(p => p.sum));
            console.log("skylabels (e): segment " + c.i + ", mean profile sum at night " + fmt(night) + ", by day " + fmt(day)
                + ", ratio " + fmt(night / day));
            verify(night / day >= 1.8 && night / day <= 2.2, "line opacity ratio " + night / day);
        }

        // --- (f) Sizes follow the scale factor ------------------------------------------------------

        function test_sizes() {
            const view = create(Object.assign({ skyLabels: true }, nightProps()), landscape);
            const labels = findChild(view, "skyLabels");
            const names = () => delegates(labels).texts.filter(t => t.objectName.startsWith("skyText:name:"));
            const one = names().map(t => ({ size: t.font.pixelSize, width: t.implicitWidth }));
            const shapes1 = delegates(labels).symbols.map(s => s.width);
            findChild(view, "nightSky").sizeScale = 2;
            frames(view);
            const two = names().map(t => ({ size: t.font.pixelSize, width: t.implicitWidth }));
            const shapes2 = delegates(labels).symbols.map(s => s.width);
            const ratio = quantile(one.map((o, i) => two[i].width / o.width), 0.5);
            console.log("skylabels (f): name font size " + one[0].size + " px at size scale 1, " + two[0].size
                + " px at size scale 2; median width ratio " + fmt(ratio) + "; symbol box " + shapes1[0] + " and " + shapes2[0] + " px");
            verify(one.length === SkyData.NAMES.length, "a Text per name");
            verify(one.every(o => o.size === 10), "font size 10 at size scale 1");
            verify(two.every(o => o.size === 19), "font size 19 at size scale 2");
            verify(ratio >= 1.8 && ratio <= 2.2, "width ratio " + ratio);
            verify(shapes1.every((w, i) => Math.abs(shapes2[i] / w - 2) <= 1e-9), "symbols twice as large");
        }

        // --- (g) Symbols drawn as upstream ---------------------------------------------------------

        // A shown symbol of the kind, isolated (no other shown text or symbol and no figure line near
        // it), for a Far Out camera over latitude 0 at some hour of the June day: { t, lon, symbol }.
        function isolatedSymbol(kind, labels, size, scale) {
            const items = labels.items;
            const d = delegates(labels);
            const byName = {};
            for (const t of d.texts)
                byName[t.objectName] = t;
            const widths = items.map(it => byName["skyText:" + it.id].implicitWidth);
            const half = SkyLayout.SYMBOL_BOX * scale / 2;
            for (let hour = 0; hour < 24; ++hour) {
                for (let lon = -180; lon < 180; lon += 30) {
                    const t = june + hour * 3600000;
                    const params = Object.assign({}, Camera.VIEWS.farOut, { lat: 0, lon: lon });
                    const v = { camera: params, width: size.width, height: size.height, skyMatrix: Sky.skyMatrix(t), scale: scale };
                    const placed = SkyLayout.layoutLabels(items, widths, v);
                    const symbols = SkyLayout.symbolPlacements(SkyData.DSO, v);
                    const rects = [];
                    placed.forEach((p, j) => { if (p.show) rects.push({ x: p.x, y: p.y, w: p.w, h: p.h, id: items[j].id }); });
                    symbols.forEach((p, j) => {
                        if (p.show)
                            rects.push({ x: p.x - half, y: p.y - half, w: 2 * half, h: 2 * half, id: "symbol:" + j });
                    });
                    for (let i = 0; i < SkyData.DSO.length; ++i) {
                        const s = symbols[i];
                        if (SkyData.DSO[i].kind !== kind || !s.show)
                            continue;
                        if (s.x < 20 || s.y < 20 || s.x > size.width - 20 || s.y > size.height - 20)
                            continue;
                        const box = { x: s.x - half, y: s.y - half, w: 2 * half, h: 2 * half };
                        const own = "dso:" + (SkyData.DSO[i].desig || SkyData.DSO[i].src);
                        // Other shown items: only this symbol's own text (right of it) may be near.
                        if (rects.some(r => r.id !== own && r.id !== "symbol:" + i && r.x < box.x + box.w + 8
                            && r.x + r.w > box.x - 8 && r.y < box.y + box.h + 8 && r.y + r.h > box.y - 8))
                            continue;
                        const text = rects.find(r => r.id === own) || null;
                        let near = false;
                        for (const seg of Lines.SEGMENTS) {
                            const o = segmentScreen(seg, t, params, size);
                            if (o.inFront && pointSegmentDistance(s.x, s.y, o) < half + 8) {
                                near = true;
                                break;
                            }
                        }
                        if (!near && outsideDisc(params, size, s.x, s.y) > half + 10)
                            return { t: t, lon: lon, symbol: s, index: i, text: text };
                    }
                }
            }
            return null;
        }

        function test_symbols_data() {
            return ["oc", "gc", "gal", "neb"].map(k => ({ tag: k, kind: k }));
        }

        function test_symbols(data) {
            const size = landscape;
            const scale = 2;
            // The search view finds the symbol; the measured view is created at the found camera and
            // instant, so it shows them in its first update instead of after a camera flight.
            const probe = create({ time: june, view: "farOut", lat: 0, lon: 0, skyLabels: true }, size);
            findChild(probe, "nightSky").sizeScale = scale;
            frames(probe);
            const found = isolatedSymbol(data.kind, findChild(probe, "skyLabels"), size, scale);
            verify(found, "an isolated " + data.kind + " symbol");
            probe.destroy();
            const view = create({ time: found.t, view: "farOut", lat: 0, lon: found.lon, skyLabels: true }, size);
            findChild(view, "nightSky").sizeScale = scale;
            frames(view);
            tryVerify(() => !view.flying && Math.abs(view.cameraParams.lon - found.lon) < 1e-9, 10000, "the camera moved");
            const on = grab(view);
            setLabels(view, false);
            const off = grab(view);
            const half = SkyLayout.SYMBOL_BOX * scale / 2;
            const s = found.symbol, box = { x: s.x - half, y: s.y - half, w: 2 * half, h: 2 * half };
            let inside = 0, outside = 0;
            for (let y = Math.floor(box.y) - 6; y <= Math.ceil(box.y + box.h) + 6; ++y)
                for (let x = Math.floor(box.x) - 6; x <= Math.ceil(box.x + box.w) + 6; ++x) {
                    if (!differs(on, off, x, y) || (found.text && inRect(x, y, found.text, 1)))
                        continue;
                    if (inRect(x, y, box, 1))
                        ++inside;
                    else
                        ++outside;
                }
            // The ring of the circle (radius r): the encoded gain at 128 angles, runs above half its maximum.
            const r = SkyLayout.SYMBOL_RADIUS * scale;
            const ring = [];
            for (let k = 0; k < 128; ++k) {
                const a = 2 * Math.PI * k / 128;
                ring.push(gain(on, off, Math.floor(s.x + r * Math.cos(a)), Math.floor(s.y + r * Math.sin(a))));
            }
            const top = Math.max.apply(null, ring);
            let runs = 0;
            for (let k = 0; k < 128; ++k)
                if (ring[k] > 0.5 * top && !(ring[(k + 127) % 128] > 0.5 * top))
                    ++runs;
            console.log("skylabels (g) " + data.kind + ": " + (SkyData.DSO[found.index].desig || SkyData.DSO[found.index].src)
                + " at (" + fmt(s.x) + ", " + fmt(s.y) + "), " + new Date(found.t).toISOString() + " lon " + found.lon
                + "; changed pixels in the symbol box " + inside + ", outside it " + outside + "; runs above half the maximum on the circle of radius r " + runs);
            compare(outside, 0, "changed pixels outside the symbol's box");
            verify(inside > 6, "the symbol is drawn: " + inside);
            if (data.kind === "oc")
                verify(runs >= 8, "the open cluster's circle is dashed: " + runs + " runs");
            else if (data.kind === "gc")
                verify(runs <= 1, "the globular cluster's circle is closed: " + runs + " runs");
        }

        // --- (h) Zero cost off ------------------------------------------------------------------------

        function test_offCreatesNothing_data() {
            return [
                { tag: "constellations off", props: { nightSky: true, skyLabels: false } },
                { tag: "night sky off", props: { nightSky: false, skyLabels: true } }
            ];
        }

        function test_offCreatesNothing(data) {
            const view = create(Object.assign(nightProps(), data.props), landscape);
            const loader = findChild(view, "skyLabelsLoader");
            verify(loader === null || loader.item === null, "no SkyLabels item");
            compare(findChild(view, "skyLabels"), null);
            compare(findChild(view, "skyNames"), null);
            compare(findChild(view, "skyLinesImage"), null);
            compare(findChild(view, "skyLines"), null);
        }

        // --- (i) Cost per redraw (logged) ---------------------------------------------------------------

        function test_cost() {
            const size = { width: 1920, height: 1080 };
            const view = create(Object.assign({ skyLabels: true }, horizonProps()), size);
            const labels = findChild(view, "skyLabels");
            const times = [];
            for (let k = 0; k < 20; ++k) {
                const start = Date.now();
                labels.update();
                times.push(Date.now() - start);
            }
            console.log("skylabels (i): update() at 1920x1080, night Horizon: best " + Math.min.apply(null, times) + " ms, mean "
                + fmt(mean(times)) + " ms over 20 calls; shown texts " + labels.shownIds.length + ", symbols "
                + labels.shownSymbolIds.length + "; Text delegates " + delegates(labels).texts.length + ", Shape delegates "
                + delegates(labels).symbols.length);
            verify(labels.layoutCount >= 20);
        }
    }
}
