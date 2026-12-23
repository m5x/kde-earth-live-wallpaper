// SPDX-License-Identifier: MIT
// Headless pixel assertions of the two ISS views (view "issChase" and "issAbove") in the assembled
// EarthView (build/package, see tools/build.sh) with a fixed element set through issElementsOverride and a
// frozen clock, 1920×1080 and 1080×1920, on the uniform fixture maps:
// (a) the station: the pixels its model changes lie around the station's place in the picture (camera.mjs
//     projectToScreen of iss.mjs stationShown) and inside the model's rectangle (iss.mjs modelRect);
// (b) the path: in issChase the input issPath changes no pixel; in issAbove it changes pixels only on the
//     projected path and none where the model is opaque;
// (c) neither marker nor label: in issAbove with the path off, the input iss changes no pixel.
// The reference cases render at 960×540 and 540×960 with the shipped maps, the bundled clouds and the
// night sky on, and save build/render/iss-<chase|above>-<light>-<orientation>.png, which
// tools/render-test.sh compares with tests/render/reference/. No case asks for an orbit: the override
// replaces the request, and the URL is a closed loopback port. See docs/renderer.md "Render tests".
import QtQuick
import QtTest
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/iss.mjs" as Iss
import "../../build/package/contents/ui/sgp4.mjs" as Sgp4
import "../../build/package/contents/ui/issorbit.mjs" as OrbitAgent
import "../../build/package/contents/ui/clouds.mjs" as Clouds
import "../../build/package/contents/data/iss-model.mjs" as Mesh
import "../node/fixtures/iss-reference.mjs" as Reference

// TestCase itself is invisible, so the views under test are parented to this visible root, which
// is large enough for both orientations.
Item {
    id: root

    width: 1920
    height: 1920

    // One colour between the globe and the model.
    Component {
        id: backdropComponent

        Rectangle {
            anchors.fill: parent
            z: 1
        }
    }

    TestCase {
        id: testCase

        name: "IssViews"
        when: windowShown

        readonly property var landscape: ({ name: "landscape", width: 1920, height: 1080 })
        readonly property var portrait: ({ name: "portrait", width: 1080, height: 1920 })
        readonly property var elements: Reference.ELEMENT_SETS.find(s => s.source === "celestrak-1.raw").elements
        readonly property var orbit: Sgp4.initOrbit(elements)
        // The station in the Sun over lit ground, and in the Earth's shadow over the night side.
        readonly property real day: Date.UTC(2026, 11, 23, 5, 8)
        readonly property real shadow: Date.UTC(2026, 11, 23, 6, 12)
        // grabImage(item) grabs the window region, so the view to grab is raised above the others.
        property int zTop: 1

        SignalSpy {
            id: frameSpy
            signalName: "frameSwapped"
        }

        function initTestCase() {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            compare(Iss.sunlit(Iss.stationShown(orbit, day).pos, Iss.sunDirection(day)), 1);
            compare(Iss.sunlit(Iss.stationShown(orbit, shadow).pos, Iss.sunDirection(shadow)), 0);
        }

        // Any warning fails, but the one of KI18n's library, which this harness loads late
        // (docs/development.md "Settings page").
        function init() {
            failOnWarning(/^(?!QObject::installEventFilter)/);
        }

        function cleanupTestCase() {
            compare(JSON.stringify(OrbitAgent.sharedAgent.requestLog), "[]", "an orbit was requested");
            compare(JSON.stringify(Clouds.sharedHub.requestLog), "[]", "a cloud map was requested");
        }

        // --- Helpers ------------------------------------------------------------------

        function fixture(name) {
            return Qt.resolvedUrl("../../build/render/fixtures/" + name).toString();
        }

        function localPath(relative) {
            return decodeURIComponent(Qt.resolvedUrl(relative).toString().replace(/^file:\/\//, ""));
        }

        function rows() {
            const out = [];
            for (const v of ["issChase", "issAbove"])
                for (const size of [landscape, portrait])
                    out.push({ tag: v + "-" + size.name, view: v, size: size });
            return out;
        }

        // An ISS view on the test's elements, the station off outside it, its clock standing still at
        // props.time, on the uniform maps; waits until the globe and the model are shown.
        function create(size, props) {
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            const initial = Object.assign({
                z: ++zTop, width: size.width, height: size.height, motion: "fixed", timeScale: 0, clockStart: props.time,
                cloudMode: "off", nightSky: false, solarEclipse: false, sunLiveImage: false, auroras: false,
                dayMap: fixture("grey.png"), nightMap: fixture("night-black.png"), normalSpecularMap: fixture("flat.png"),
                iss: false, issPath: false, issUrl: "http://127.0.0.1:9/iss-off", issElementsOverride: elements
            }, props);
            delete initial.time;
            const view = createTemporaryObject(component, root, initial);
            verify(view, "EarthView could not be instantiated");
            frameSpy.target = root.Window.window;
            tryVerify(() => view.ready, 60000, "the globe is not shown");
            tryVerify(() => findChild(view, "issModel") !== null && findChild(view, "issModel").shown, 30000, "the model is not shown");
            verify(findChild(view, "issModelMesh").status !== ShaderEffect.Error, "shader error: " + findChild(view, "issModelMesh").log);
            return view;
        }

        function frames(view) {
            for (let i = 0; i < 2; ++i) {
                frameSpy.clear();
                view.boost(0);
                frameSpy.wait(10000);
            }
        }

        // A grab of the view after setting props on it.
        function grab(view, props) {
            view.z = ++zTop;
            for (const key in props)
                view[key] = props[key];
            frames(view);
            const image = grabImage(view);
            compare(image.width, view.width, "grabbed image width");
            compare(image.height, view.height, "grabbed image height");
            return image;
        }

        function differs(a, b, x, y) {
            return a.red(x, y) !== b.red(x, y) || a.green(x, y) !== b.green(x, y) || a.blue(x, y) !== b.blue(x, y);
        }

        // --- (a) The station ----------------------------------------------------------------

        function test_station_data() {
            return rows();
        }

        function test_station(data) {
            const view = create(data.size, { view: data.view, time: day }), loader = findChild(view, "issModelLoader");
            const W = data.size.width, H = data.size.height, on = grab(view, {});
            loader.visible = false;
            const off = grab(view, {});
            let n = 0, sx = 0, sy = 0, x0 = W, y0 = H, x1 = -1, y1 = -1;
            for (let y = 0; y < H; ++y) {
                for (let x = 0; x < W; ++x) {
                    if (!differs(on, off, x, y))
                        continue;
                    ++n;
                    sx += x + 0.5;
                    sy += y + 0.5;
                    x0 = Math.min(x0, x);
                    x1 = Math.max(x1, x + 1);
                    y0 = Math.min(y0, y);
                    y1 = Math.max(y1, y + 1);
                }
            }
            verify(n > 0, "the station is not drawn");
            const place = Camera.projectToScreen(Iss.stationShown(orbit, day).pos, view.cameraParams, W, H);
            const rect = Iss.modelRect(data.view, Mesh.MODEL_BOX[data.view], W, H, 1), dx = sx / n - place.x, dy = sy / n - place.y;
            console.log("iss station " + data.tag + ": " + n + " pixels in (" + x0 + ", " + y0 + ") to (" + x1 + ", " + y1 + "), rectangle (" + rect.x + ", " + rect.y
                + ") to (" + (rect.x + rect.width) + ", " + (rect.y + rect.height) + "), its place (" + place.x.toFixed(1) + ", " + place.y.toFixed(1)
                + "), their mean (" + dx.toFixed(1) + ", " + dy.toFixed(1) + ") from it");
            verify(place.inFront && x0 < place.x && x1 > place.x && y0 < place.y && y1 > place.y, "the station's place lies in its picture");
            verify(x0 >= rect.x && y0 >= rect.y && x1 <= rect.x + rect.width && y1 <= rect.y + rect.height, "pixels outside the model's rectangle");
            // The mean lies nearer to the place than a tenth of the picture's width.
            verify(Math.hypot(dx, dy) < (x1 - x0) / 10, "the station is off its place");
            verify(n > 0.1 * (x1 - x0) * (y1 - y0), "most of the station is missing");
        }

        // --- (b) The path ----------------------------------------------------------------------

        // The path's curve at s (0 to 1): Catmull-Rom through iss.mjs pathPoints, put back on the
        // interpolated radius, as docs/renderer.md describes it.
        function curve(points, s) {
            const x = s * (Iss.PATH_POINTS - 3) + 1, i = Math.min(Math.floor(x), Iss.PATH_POINTS - 3), u = x - i;
            const q = [0, 0, 0];
            for (let k = 0; k < 3; ++k) {
                const a = points[3 * (i - 1) + k], b = points[3 * i + k], c = points[3 * (i + 1) + k], d = points[3 * (i + 2) + k];
                q[k] = b + 0.5 * u * (c - a + u * (2 * a - 5 * b + 4 * c - d + u * (3 * (b - c) + d - a)));
            }
            const r = (j) => Math.hypot(points[3 * j], points[3 * j + 1], points[3 * j + 2]);
            const f = (r(i) * (1 - u) + r(i + 1) * u) / Math.hypot(q[0], q[1], q[2]);
            return { x: q[0] * f, y: q[1] * f, z: q[2] * f };
        }

        // 1 for each pixel whose centre lies within 3 px of the path in the picture at the instant.
        function nearPath(t, camera, W, H) {
            const points = Iss.pathPoints(orbit, t), near = new Uint8Array(W * H), steps = 60000;
            for (let i = 0; i <= steps; ++i) {
                const p = Camera.projectToScreen(curve(points, i / steps), camera, W, H);
                if (!p.inFront || !(p.x > -4 && p.y > -4 && p.x < W + 4 && p.y < H + 4))
                    continue;
                for (let y = Math.max(0, Math.floor(p.y - 3.5)); y <= Math.min(H - 1, Math.floor(p.y + 3.5)); ++y)
                    for (let x = Math.max(0, Math.floor(p.x - 3.5)); x <= Math.min(W - 1, Math.floor(p.x + 3.5)); ++x)
                        if (Math.hypot(x + 0.5 - p.x, y + 0.5 - p.y) <= 3)
                            near[y * W + x] = 1;
            }
            return near;
        }

        // 1 for each pixel where the model is opaque: the same over a black and over a white backdrop.
        function opaquePixels(view, W, H) {
            const loader = findChild(view, "issModelLoader"), backdrop = createTemporaryObject(backdropComponent, view, { color: "black" });
            loader.z = 2;
            const black = grab(view, {});
            backdrop.color = "white";
            const white = grab(view, {}), opaque = new Uint8Array(W * H);
            loader.z = 0;
            backdrop.visible = false;
            for (let y = 0; y < H; ++y)
                for (let x = 0; x < W; ++x)
                    opaque[y * W + x] = differs(black, white, x, y) ? 0 : 1;
            return opaque;
        }

        function test_path_data() {
            return rows();
        }

        function test_path(data) {
            const view = create(data.size, { view: data.view, time: day }), W = data.size.width, H = data.size.height;
            const opaque = opaquePixels(view, W, H), off = grab(view, {}), on = grab(view, { issPath: true });
            if (data.view === "issChase") {
                verify(on.equals(off), "issPath changes the picture of issChase");
                compare(findChild(view, "issLayer"), null);
                return;
            }
            const near = nearPath(day, view.cameraParams, W, H);
            let changed = 0, stray = 0, over = 0, under = 0, covered = 0;
            for (let y = 0; y < H; ++y) {
                for (let x = 0; x < W; ++x) {
                    const i = y * W + x;
                    covered += opaque[i];
                    under += opaque[i] & near[i];
                    if (!differs(on, off, x, y))
                        continue;
                    ++changed;
                    stray += near[i] === 0 ? 1 : 0;
                    over += opaque[i];
                }
            }
            console.log("iss path " + data.tag + ": " + changed + " pixels changed, " + stray + " off the path, " + over + " of the " + covered
                + " opaque pixels of the station, of which " + under + " lie on the path");
            verify(changed > Math.max(W, H) / 2, "the path is not drawn");
            verify(covered > 1000 && under > 20, "the path runs behind the station");
            compare(stray, 0, "pixels changed away from the path");
            compare(over, 0, "the path is drawn over the station");
        }

        // --- (c) No marker and no label ----------------------------------------------------------

        function test_noMarker_data() {
            return rows();
        }

        function test_noMarker(data) {
            const view = create(data.size, { view: data.view, time: day });
            const off = grab(view, {}), on = grab(view, { iss: true });
            verify(on.equals(off), "the input iss changes the picture");
        }

        // --- References ------------------------------------------------------------------------------

        function test_reference_data() {
            const out = [];
            for (const c of [{ name: "chase-day", view: "issChase", time: day }, { name: "chase-shadow", view: "issChase", time: shadow },
                { name: "above-day", view: "issAbove", time: day }])
                for (const size of [{ name: "landscape", width: 960, height: 540 }, { name: "portrait", width: 540, height: 960 }])
                    out.push({ tag: c.name + "-" + size.name, view: c.view, time: c.time, size: size });
            return out;
        }

        function test_reference(data) {
            const shipped = (name) => Qt.resolvedUrl("../../build/package/contents/textures/" + name).toString();
            const view = create(data.size, { time: data.time, view: data.view, cloudMode: "bundled", nightSky: true, solarEclipse: true,
                dayMap: shipped("day.jpg"), nightMap: shipped("night-linear.png"), normalSpecularMap: shipped("normal-specular.png"), iss: true, issPath: true });
            tryVerify(() => findChild(view, "nightSky") !== null && findChild(view, "nightSky").ready, 30000, "the night sky is not shown");
            const milkyWay = findChild(view, "milkyWay"), milkyWayImage = findChild(view, "milkyWayImage");
            tryVerify(() => milkyWayImage.status !== Image.Loading && (milkyWayImage.status !== Image.Ready || milkyWay.shown), 30000,
                "the Milky Way map did not settle");
            tryVerify(() => findChild(view, "skyBodies").settled, 30000, "the night sky's Moon map did not settle");
            compare(findChild(view, "cloudLayer").front.status, Image.Ready);
            grab(view, {}).save(localPath("../../build/render/iss-" + data.tag + ".png"));
        }
    }
}
