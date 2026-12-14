// SPDX-License-Identifier: MIT
// Headless pixel assertions of the night sky's Milky Way (the assembled EarthView, build/package,
// see tools/build.sh) in a 960×540 landscape and a 540×960 portrait frame, with the real globe
// textures, cloud mode "off", the night sky on, motion "fixed" and a frozen clock. Each scenario
// renders the same view twice, one view after the other, with two Milky Way maps and compares the
// grabs; the fixture maps (build/render/fixtures/) are written by tools/render-test.sh
// (tests/render/milkyway-fixtures.mjs): milkyway-black.ktx adds nothing, milkyway-spot.ktx is a
// white disc of 3° radius around the J2000.0 position (SPOT_RA, SPOT_DEC) on black.
// (a) the Earth's disc unchanged by the shipped map, and no pixel darkened;
// (b) the spot at its true direction (sky.mjs skyDirection), and turning with the sky;
// (c) the spot precessed to the date like the stars;
// (d) the brightness of a full texel at upstream's strength 0.085 · deep, in deep night and at a
//     partial depth;
// (e) nothing drawn while deep ≤ 0.01, although the view is dark and the map is loaded;
// (f) the spot hidden by the Earth across the limb;
// (g) a map that fails to load: one warning, and the stars without the Milky Way.
// Every measured value is logged. See docs/renderer.md "Milky Way" and docs/development.md.
import QtQuick
import QtTest
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/astronomy.mjs" as Astronomy
import "../../build/package/contents/ui/sky.mjs" as Sky
import "../../build/package/contents/data/sky-tables.mjs" as SkyTables

// TestCase itself is invisible, so the views under test are parented to this visible root,
// which is large enough for both orientations.
Item {
    id: root

    width: 960
    height: 960

    TestCase {
        id: testCase

        name: "MilkyWay"
        when: windowShown

        readonly property var orientations: [
            { name: "landscape", width: 960, height: 540 },
            { name: "portrait", width: 540, height: 960 }
        ]
        // The spot of milkyway-spot.ktx, degrees (the same values as tests/render/milkyway-fixtures.mjs).
        readonly property real spotRa: 280
        readonly property real spotDec: 30
        // Horizon over northern Italy: the spot stands about 120 px above the horizon, near the
        // frame's centre column, in both orientations at each of these instants (chosen with
        // camera.mjs and sky.mjs): deep night (deep 1), 20 minutes later, deep night in 1800 (the
        // spot 17 px from its unprecessed place), a partial depth (deep 0.501) and dark twilight
        // with deep 0 (dark 0.278).
        readonly property var italy: ({ view: "horizon", lat: 45, lon: 10 })
        readonly property real deepNight: Date.parse("2024-12-21T00:00:00Z")
        readonly property real twentyMinutesLater: Date.parse("2024-12-21T00:20:00Z")
        readonly property real deepNight1800: Date.parse("1800-12-21T00:00:00Z")
        readonly property real partialDepth: Date.parse("2024-02-08T19:25:00Z")
        readonly property real darkNotDeep: Date.parse("2024-03-03T18:20:00Z")
        // Whole Earth over Namibia's coast in deep night: the spot's centre lies on the Earth's limb.
        readonly property var limbCase: ({ view: "wholeEarth", lat: -21, lon: 10, time: Date.parse("2024-01-01T23:30:00Z") })
        // The views of the reference cases milky-way-whole-earth and milky-way-horizon
        // (tests/render/tst_earthview.qml).
        readonly property var referenceViews: [
            { name: "whole-earth", view: "wholeEarth", lat: 45, lon: 0, time: Date.parse("2024-12-21T00:00:00Z") },
            { name: "horizon", view: "horizon", lat: 20, lon: 0, time: Date.parse("2024-03-20T00:00:00Z") }
        ]
        // A spot centroid lies within this distance (pixels) of the spot's projected direction.
        readonly property real centroidTolerance: 1.5
        // grabImage(item) grabs the window region, so the view to grab is raised above the others.
        property int zTop: 1

        SignalSpy {
            id: frameSpy
            signalName: "frameSwapped"
        }

        // --- Helpers ------------------------------------------------------------------

        function fixture(name) {
            return Qt.resolvedUrl("../../build/render/fixtures/" + name).toString();
        }

        function encodeSrgb(c) {
            c = Math.max(0, Math.min(1, c));
            return c < 0.0031308 ? c * 12.92 : 1.055 * Math.pow(c, 1 / 2.4) - 0.055;
        }

        function maxChannel(img, x, y) {
            return Math.max(img.red(x, y), img.green(x, y), img.blue(x, y));
        }

        function fmt(v) {
            return Number(v).toFixed(3);
        }

        // Creates an EarthView with the night sky on, the given Milky Way map and properties ({ view,
        // lat, lon, time }), raised above the other views; waits until it is drawn and its Milky Way
        // map has settled.
        function create(props, size, map) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            frameSpy.target = root.Window.window;
            verify(frameSpy.valid, "the test window does not expose frameSwapped");
            const view = createTemporaryObject(component, root, { z: ++zTop, width: size.width, height: size.height,
                motion: "fixed", timeScale: 0, cloudMode: "off", nightSky: true, milkyWayMap: map, clockStart: props.time,
                view: props.view, lat: props.lat, lon: props.lon });
            verify(view, "EarthView could not be instantiated");
            tryVerify(() => view.ready, 30000, "the view did not become ready");
            const effect = findChild(view, "earthEffect");
            verify(effect.status !== ShaderEffect.Error, "shader error: " + effect.log);
            tryVerify(() => findChild(view, "nightSky") !== null && findChild(view, "nightSky").ready, 30000,
                "the night sky did not become ready");
            waitMilkyWay(view);
            return view;
        }

        // Waits until the Milky Way map is not loading and, once loaded, shown by an update.
        function waitMilkyWay(view) {
            const image = findChild(view, "milkyWayImage"), item = findChild(view, "milkyWay");
            tryVerify(() => image.status !== Image.Loading && (image.status !== Image.Ready || item.shown), 30000,
                "the Milky Way map did not settle");
        }

        // Two rendered frames after the view's last change, then the grab.
        function grab(view) {
            view.z = ++zTop;
            for (let i = 0; i < 2; ++i) {
                frameSpy.clear();
                view.boost(0);
                frameSpy.wait(10000);
            }
            const image = grabImage(view);
            compare(image.width, view.width, "grabbed image width");
            compare(image.height, view.height, "grabbed image height");
            return image;
        }

        // Renders the view with the given map and returns { image, params, view state }; the view
        // is destroyed before the next one is created.
        function render(props, size, map) {
            const view = create(props, size, map);
            const image = grab(view);
            const result = {
                image: image,
                params: view.cameraParams,
                status: findChild(view, "milkyWayImage").status,
                requested: findChild(view, "milkyWay").requested,
                drawn: findChild(view, "milkyWayEffect").visible
            };
            view.destroy();
            wait(0);
            return result;
        }

        // Upstream's exposure for the rendered camera (sky.mjs exposure()).
        function exposureOf(params, t) {
            const sun = Astronomy.subsolarOfDate(t);
            return Sky.exposure(Camera.cameraBasis(params).position, Astronomy.latLonToVec(sun.lat, sun.lon));
        }

        // The item position of an Earth-fixed direction at infinity: { x, y, inFront }.
        function projectDirection(e, params, size) {
            const c = Camera.cameraBasis(params).position;
            const p = Camera.projectToScreen({ x: c.x + 1e6 * e.x, y: c.y + 1e6 * e.y, z: c.z + 1e6 * e.z }, params,
                size.width, size.height);
            return { x: p.x, y: p.y, inFront: p.inFront };
        }

        // The ray through the centre of pixel (x, y): how far inside the Earth's limb it passes, in
        // pixels (negative outside), as shaders/earth.frag measures its limb coverage.
        function rayGeometry(params, size) {
            return { cam: Camera.cameraBasis(params), frame: Camera.frameGeometry(params, size.width, size.height) };
        }

        function insideLimbPx(g, x, y) {
            const f = g.frame.focal, cam = g.cam;
            const a = (x + 0.5 - g.frame.centerX) / f, b = (g.frame.centerY - y - 0.5) / f;
            const qx = cam.forward.x + a * cam.right.x + b * cam.up.x;
            const qy = cam.forward.y + a * cam.right.y + b * cam.up.y;
            const qz = cam.forward.z + a * cam.right.z + b * cam.up.z;
            const l = Math.sqrt(qx * qx + qy * qy + qz * qz);
            const p = cam.position;
            const tca = -(p.x * qx + p.y * qy + p.z * qz) / l;
            if (tca <= 0)
                return -Infinity;
            const m = Math.sqrt(Math.max(p.x * p.x + p.y * p.y + p.z * p.z - tca * tca, 0));
            return (1 - m) / tca / (1 / f / l);
        }

        // The difference image (a − b), as the largest channel difference per pixel: its weighted
        // centroid, its sum and largest value, and the pixels that differ.
        function difference(a, b, size) {
            let sum = 0, sx = 0, sy = 0, peak = 0, differing = 0, darker = 0;
            for (let y = 0; y < size.height; ++y) {
                for (let x = 0; x < size.width; ++x) {
                    const dr = a.red(x, y) - b.red(x, y), dg = a.green(x, y) - b.green(x, y), db = a.blue(x, y) - b.blue(x, y);
                    if (dr < 0 || dg < 0 || db < 0)
                        ++darker;
                    const d = Math.max(dr, dg, db, 0);
                    if (dr !== 0 || dg !== 0 || db !== 0)
                        ++differing;
                    sum += d;
                    sx += d * (x + 0.5);
                    sy += d * (y + 0.5);
                    peak = Math.max(peak, d);
                }
            }
            return { x: sx / sum, y: sy / sum, sum: sum, peak: peak, differing: differing, darker: darker };
        }

        function spotCase(props, size) {
            const spot = render(props, size, fixture("milkyway-spot.ktx"));
            const black = render(props, size, fixture("milkyway-black.ktx"));
            compare(spot.status, Image.Ready, "the spot map is loaded");
            verify(spot.drawn, "the Milky Way is drawn");
            const d = difference(spot.image, black.image, size);
            compare(d.darker, 0, "the Milky Way darkened a pixel");
            verify(d.sum > 0, "the spot is in view");
            return { spot: spot, black: black, d: d, params: spot.params };
        }

        function initTestCase() {
            console.log("GraphicsInfo: api " + GraphicsInfo.api + ", OpenGL " + GraphicsInfo.majorVersion + "."
                + GraphicsInfo.minorVersion + ", profile " + GraphicsInfo.profile);
        }

        // --- (a) The Earth's disc unchanged, nothing darkened ------------------------------

        function test_discUnchanged_data() {
            const rows = [];
            for (const v of referenceViews)
                for (const o of orientations)
                    rows.push({ tag: v.name + "-" + o.name, props: v, size: o });
            return rows;
        }

        function test_discUnchanged(data) {
            const real = render(data.props, data.size, Qt.resolvedUrl("../../build/package/contents/textures/milkyway.ktx").toString());
            const black = render(data.props, data.size, fixture("milkyway-black.ktx"));
            verify(exposureOf(real.params, data.props.time).deep === 1, "deep night");
            verify(real.drawn, "the Milky Way is drawn");
            const g = rayGeometry(real.params, data.size);
            let disc = 0, discChanged = 0, darker = 0, brighter = 0;
            for (let y = 0; y < data.size.height; ++y) {
                for (let x = 0; x < data.size.width; ++x) {
                    const r0 = black.image.red(x, y), g0 = black.image.green(x, y), b0 = black.image.blue(x, y);
                    const r1 = real.image.red(x, y), g1 = real.image.green(x, y), b1 = real.image.blue(x, y);
                    if (r1 < r0 || g1 < g0 || b1 < b0)
                        ++darker;
                    if (insideLimbPx(g, x, y) >= 2) {
                        ++disc;
                        if (r0 !== r1 || g0 !== g1 || b0 !== b1)
                            ++discChanged;
                    } else if (r1 > r0 || g1 > g0 || b1 > b0) {
                        ++brighter;
                    }
                }
            }
            console.log("milkyway (a) " + data.tag + ": disc pixels " + disc + ", changed " + discChanged
                + "; pixels outside the disc brightened " + brighter + "; darkened anywhere " + darker);
            verify(disc > 10000, "the disc is in view: " + disc);
            compare(discChanged, 0, "the Milky Way drawn over the Earth's disc");
            compare(darker, 0, "the Milky Way darkened a pixel");
            verify(brighter > 1000, "the Milky Way outside the disc: " + brighter);
        }

        // --- (b), (c) The spot at its true direction, turning and precessed ----------------

        function test_direction_data() {
            const rows = [];
            for (const o of orientations) {
                rows.push({ tag: "deep-night-" + o.name, time: deepNight, size: o });
                rows.push({ tag: "twenty-minutes-later-" + o.name, time: twentyMinutesLater, size: o });
            }
            return rows;
        }

        function test_direction(data) {
            const props = Object.assign({ time: data.time }, italy);
            const r = spotCase(props, data.size);
            const p = projectDirection(Sky.skyDirection(spotRa, spotDec, data.time), r.params, data.size);
            verify(p.inFront && p.x > 20 && p.y > 20 && p.x < data.size.width - 20 && p.y < data.size.height - 20,
                "the spot is inside the frame: " + JSON.stringify(p));
            const residual = Math.hypot(r.d.x - p.x, r.d.y - p.y);
            console.log("milkyway (b) " + data.tag + ": spot centroid (" + fmt(r.d.x) + ", " + fmt(r.d.y) + "), projected ("
                + fmt(p.x) + ", " + fmt(p.y) + "), residual " + fmt(residual) + " px");
            verify(residual <= centroidTolerance, "spot centroid " + fmt(residual) + " px from its direction");
        }

        function test_precession_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        function test_precession(data) {
            const t = deepNight1800;
            const props = Object.assign({ time: t }, italy);
            const r = spotCase(props, data.size);
            verify(exposureOf(r.params, t).deep === 1, "deep night");
            const precessed = projectDirection(Sky.skyDirection(spotRa, spotDec, t), r.params, data.size);
            const unprecessed = projectDirection(Sky.siderealDirection(spotRa, spotDec, t), r.params, data.size);
            const separation = Math.hypot(precessed.x - unprecessed.x, precessed.y - unprecessed.y);
            verify(separation >= 5, "the precessed and unprecessed places are apart: " + fmt(separation) + " px");
            const residual = Math.hypot(r.d.x - precessed.x, r.d.y - precessed.y);
            const fromUnprecessed = Math.hypot(r.d.x - unprecessed.x, r.d.y - unprecessed.y);
            console.log("milkyway (c) " + data.tag + ": precessed and unprecessed places " + fmt(separation)
                + " px apart; spot centroid " + fmt(residual) + " px from the precessed place, " + fmt(fromUnprecessed)
                + " px from the unprecessed one");
            verify(residual <= centroidTolerance, "spot centroid " + fmt(residual) + " px from the precessed direction");
        }

        // --- (d) Brightness at upstream's strength -------------------------------------------

        function test_strength_data() {
            return [
                { tag: "deep-night", time: deepNight, size: orientations[0] },
                { tag: "partial-depth", time: partialDepth, size: orientations[0] }
            ];
        }

        function test_strength(data) {
            const props = Object.assign({ time: data.time }, italy);
            const r = spotCase(props, data.size);
            const e = exposureOf(r.params, data.time);
            if (data.tag === "deep-night")
                compare(e.deep, 1, "deep night");
            else
                verify(e.deep > 0.2 && e.deep < 0.8, "a partial depth: " + e.deep);
            const p = projectDirection(Sky.skyDirection(spotRa, spotDec, data.time), r.params, data.size);
            // The pixel near the spot's centre without starlight.
            let best = null;
            for (let y = Math.floor(p.y) - 6; y <= Math.floor(p.y) + 6; ++y)
                for (let x = Math.floor(p.x) - 6; x <= Math.floor(p.x) + 6; ++x)
                    if (!best || maxChannel(r.black.image, x, y) < best.level)
                        best = { x: x, y: y, level: maxChannel(r.black.image, x, y) };
            verify(best.level <= 2, "a pixel near the spot's centre without starlight: " + JSON.stringify(best));
            const expected = Math.round(255 * encodeSrgb(SkyTables.MILKY_WAY_SCALE * Sky.MILKY_WAY_GAIN * e.deep));
            const added = [r.spot.image.red(best.x, best.y) - r.black.image.red(best.x, best.y),
                r.spot.image.green(best.x, best.y) - r.black.image.green(best.x, best.y),
                r.spot.image.blue(best.x, best.y) - r.black.image.blue(best.x, best.y)];
            console.log("milkyway (d) " + data.tag + ": deep " + fmt(e.deep) + "; a full texel adds " + JSON.stringify(added)
                + " at (" + best.x + ", " + best.y + "), expected " + expected);
            for (const a of added)
                verify(Math.abs(a - expected) <= 1, "added " + a + ", expected " + expected);
        }

        // --- (e) Nothing drawn while deep ≤ 0.01 -----------------------------------------------

        function test_deepGate() {
            const size = orientations[0];
            const props = Object.assign({ time: darkNotDeep }, italy);
            const spot = render(props, size, fixture("milkyway-spot.ktx"));
            const black = render(props, size, fixture("milkyway-black.ktx"));
            const e = exposureOf(spot.params, darkNotDeep);
            verify(e.dark > 0.01 && e.deep <= 0.01, "dark but not deep: dark " + e.dark + ", deep " + e.deep);
            const p = projectDirection(Sky.skyDirection(spotRa, spotDec, darkNotDeep), spot.params, size);
            verify(p.inFront && p.x > 20 && p.y > 20 && p.x < size.width - 20 && p.y < size.height - 20,
                "the spot would be in view: " + JSON.stringify(p));
            verify(spot.requested, "the map is requested");
            compare(spot.status, Image.Ready, "the map is loaded");
            verify(!spot.drawn, "the Milky Way is not drawn");
            const d = difference(spot.image, black.image, size);
            console.log("milkyway (e): dark " + fmt(e.dark) + ", deep " + fmt(e.deep) + "; pixels differing from the black map "
                + d.differing);
            compare(d.differing, 0, "the grab differs from the black map's");
        }

        // --- (f) Hidden by the Earth ---------------------------------------------------------

        function test_hiddenByEarth_data() {
            return orientations.map(o => ({ tag: o.name, size: o }));
        }

        function test_hiddenByEarth(data) {
            const r = spotCase(limbCase, data.size);
            compare(exposureOf(r.params, limbCase.time).deep, 1, "deep night");
            const g = rayGeometry(r.params, data.size);
            let insideChanged = 0, inside = 0, outsideLit = 0;
            for (let y = 0; y < data.size.height; ++y) {
                for (let x = 0; x < data.size.width; ++x) {
                    const changed = r.spot.image.red(x, y) !== r.black.image.red(x, y) || r.spot.image.green(x, y) !== r.black.image.green(x, y)
                        || r.spot.image.blue(x, y) !== r.black.image.blue(x, y);
                    const depth = insideLimbPx(g, x, y);
                    if (depth >= 2) {
                        ++inside;
                        if (changed)
                            ++insideChanged;
                    } else if (depth <= -2 && changed) {
                        ++outsideLit;
                    }
                }
            }
            const p = projectDirection(Sky.skyDirection(spotRa, spotDec, limbCase.time), r.params, data.size);
            console.log("milkyway (f) " + data.tag + ": spot centre (" + fmt(p.x) + ", " + fmt(p.y) + "); pixels inside the limb "
                + inside + ", changed " + insideChanged + "; spot pixels outside the limb " + outsideLit);
            compare(insideChanged, 0, "the spot drawn inside the Earth's limb");
            verify(outsideLit > 0, "the spot outside the limb");
        }

        // --- (g) A map that fails to load ----------------------------------------------------

        function test_loadError() {
            const size = orientations[0];
            const props = Object.assign({ time: deepNight }, italy);
            const pattern = /^MilkyWay: the Milky Way map failed to load/;
            // ignoreWarning consumes the first matching warning; failOnWarning fails the test on any further one.
            ignoreWarning(pattern);
            failOnWarning(pattern);
            const failed = render(props, size, fixture("milkyway-missing.ktx"));
            const black = render(props, size, fixture("milkyway-black.ktx"));
            compare(failed.status, Image.Error, "the map ends in an error");
            verify(!failed.drawn, "the Milky Way is not drawn");
            const d = difference(failed.image, black.image, size);
            const g = rayGeometry(black.params, size);
            let stars = 0;
            for (let y = 0; y < size.height; ++y)
                for (let x = 0; x < size.width; ++x)
                    if (maxChannel(black.image, x, y) >= 40 && insideLimbPx(g, x, y) < -2)
                        ++stars;
            console.log("milkyway (g): pixels differing from the black map " + d.differing + "; sky pixels of 40 or more "
                + stars);
            compare(d.differing, 0, "the grab differs from the black map's");
            verify(stars > 0, "the stars are drawn");
        }
    }
}
