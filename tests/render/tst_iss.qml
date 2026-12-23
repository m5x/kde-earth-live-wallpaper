// SPDX-License-Identifier: MIT
// Headless pixel assertions of the space station's marker, label and path (IssLayer.qml, shaders/
// isspath.*, issmarker.frag) in the assembled EarthView (build/package, see tools/build.sh) with a fixed
// element set through issElementsOverride and a frozen clock. Each case switches inputs on one view and
// compares its grabs, 1920×1080 and 1080×1920, on the uniform fixture maps:
// (a) every Earth view and Earth & Moon at an instant with the station in front of the globe and at one
//     with it behind (found by search; the log names the views without one): in front, the marker's
//     added light lies at its computed place; behind, nothing changes there. The path is drawn where it
//     is visible, nowhere else, and never where the globe hides it;
// (b) the path where it crosses the plane of the camera: Horizon, a camera inside the station's shell,
//     and one close under the path; every changed pixel lies on the projected path;
// (c) the label right of the marker, left of it at the frame's right edge, and inside the frame;
// (d) sizeScale 2 doubles marker, label, gap and line;
// (e) a constellation's name under the marker or its label is hidden, the others stay;
// (f) nothing exists and no pixel changes with the station off, with issWanted alone, without elements,
//     with elements too far from the instant, on Mars and with the Sun; back on the Earth it returns;
// (g) nothing exists before the globe's maps are loaded.
// The reference cases render at 960×540 and 540×960 with the shipped maps, the bundled clouds and the
// night sky on, and save build/render/iss-<case>-<orientation>.png, which tools/render-test.sh compares
// with tests/render/reference/. No case asks for an orbit: the override replaces the request, and the URL
// is a closed loopback port. See docs/renderer.md "Render tests".
import QtQuick
import QtTest
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/earthmoon.mjs" as EarthMoon
import "../../build/package/contents/ui/iss.mjs" as Iss
import "../../build/package/contents/ui/sgp4.mjs" as Sgp4
import "../../build/package/contents/ui/issorbit.mjs" as OrbitAgent
import "../node/fixtures/iss-reference.mjs" as Reference

// TestCase itself is invisible, so the views under test are parented to this visible root, which
// is large enough for both orientations.
Item {
    id: root

    width: 1920
    height: 1920

    TestCase {
        id: testCase

        name: "Iss"
        when: windowShown

        readonly property var landscape: ({ name: "landscape", width: 1920, height: 1080 })
        readonly property var portrait: ({ name: "portrait", width: 1080, height: 1920 })
        readonly property var views: ["wholeEarth", "closeUp", "horizon", "sideView", "sideViewMirrored", "farOut", "earthMoon"]
        readonly property var place: ({ lat: 50.09, lon: 14.40 })
        readonly property var elements: Reference.ELEMENT_SETS.find(s => s.source === "celestrak-1.raw").elements
        readonly property var orbit: Sgp4.initOrbit(elements)
        readonly property real day: 86400000
        readonly property real dayMarker: Date.UTC(2026, 11, 23, 9, 46)
        // The searches for an instant: from searchStart in steps of searchStep.
        readonly property real searchStart: Date.UTC(2026, 11, 22, 14)
        readonly property int searchStep: 20000
        readonly property int searchCount: 2 * day / searchStep
        property var stations: []
        // grabImage(item) grabs the window region, so the view to grab is raised above the others.
        property int zTop: 1

        SignalSpy {
            id: frameSpy
            signalName: "frameSwapped"
        }

        function initTestCase() {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const s = [];
            for (let i = 0; i < searchCount; ++i)
                s.push(Iss.placeShown(orbit, searchStart + i * searchStep));
            stations = s;
        }

        // Any warning fails, but the one of KI18n's library, which this harness loads late
        // (docs/development.md "Settings page").
        function init() {
            failOnWarning(/^(?!QObject::installEventFilter)/);
        }

        function cleanupTestCase() {
            compare(JSON.stringify(OrbitAgent.sharedAgent.requestLog), "[]", "an orbit was requested");
        }

        // --- Helpers ------------------------------------------------------------------

        function fixture(name) {
            return Qt.resolvedUrl("../../build/render/fixtures/" + name).toString();
        }

        function localPath(relative) {
            const url = Qt.resolvedUrl(relative).toString();
            return decodeURIComponent(url.replace(/^file:\/\//, ""));
        }

        function rows(list) {
            const out = [];
            for (const v of list)
                for (const size of [landscape, portrait])
                    out.push({ tag: v + "-" + size.name, view: v, size: size });
            return out;
        }

        // The camera of a built-in view over the place, with changes, or of Earth & Moon at the instant.
        function cameraFor(viewId, size, t, changes) {
            return viewId === "earthMoon" ? EarthMoon.earthMoonParams(t, size.width, size.height)
                : Object.assign({}, Camera.VIEWS[viewId], place, changes || {});
        }

        // Creates a view over the place with the station's elements set, the station off, its clock
        // standing still at props.time, on the uniform maps; waits until the globe is shown.
        function create(size, props) {
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            const initial = Object.assign({
                z: ++zTop, width: size.width, height: size.height, lat: place.lat, lon: place.lon, motion: "fixed", timeScale: 0,
                clockStart: props.time, cloudMode: "off", nightSky: false, solarEclipse: false, sunLiveImage: false, auroras: false,
                dayMap: fixture("grey.png"), nightMap: fixture("night-black.png"), normalSpecularMap: fixture("flat.png"),
                iss: false, issPath: false, issUrl: "http://127.0.0.1:9/iss-off", issElementsOverride: elements
            }, props);
            delete initial.time;
            const view = createTemporaryObject(component, root, initial);
            verify(view, "EarthView could not be instantiated");
            frameSpy.target = root.Window.window;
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

        function light(image, x, y) {
            return image.red(x, y) + image.green(x, y) + image.blue(x, y);
        }

        // The station's place in the picture of a camera: { x, y, inFront, hidden }.
        function placeIn(p, camera, size) {
            const s = Camera.projectToScreen(p, camera, size.width, size.height);
            s.hidden = Iss.hiddenByGlobe(Camera.cameraBasis(camera).position, p);
            return s;
        }

        // The first searched instant at which the station's place lies at least margin px inside the
        // frame, in front of the globe or behind it; NaN when there is none.
        function findInstant(viewId, size, margin, hidden) {
            let camera = cameraFor(viewId, size, searchStart);
            for (let i = 0; i < searchCount; ++i) {
                if (viewId === "earthMoon")
                    camera = cameraFor(viewId, size, searchStart + i * searchStep);
                const s = placeIn(stations[i], camera, size);
                if (s.inFront && s.hidden === hidden && s.x > margin && s.y > margin && s.x < size.width - margin && s.y < size.height - margin)
                    return searchStart + i * searchStep;
            }
            return NaN;
        }

        // --- The path ----------------------------------------------------------------------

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

        // The path in the picture at the instant, a point at most about a pixel from the next:
        // [{ x, y, s, hidden }], only points in front of the camera and at most 20 px outside the frame.
        // Of the curve, or with straight of the 420 straight pieces it is drawn with, which matter only
        // where it passes the camera closely.
        function projectedPath(t, camera, size, straight) {
            const points = Iss.pathPoints(orbit, t), out = [], ends = [];
            for (let i = 0; straight && i <= 420; ++i)
                ends.push(curve(points, i / 420));
            const world = (s) => {
                if (!straight)
                    return curve(points, s);
                const i = Math.min(419, Math.floor(s * 420)), u = s * 420 - i, a = ends[i], b = ends[i + 1];
                return { x: a.x + u * (b.x - a.x), y: a.y + u * (b.y - a.y), z: a.z + u * (b.z - a.z) };
            };
            const at = (s) => {
                const p = placeIn(world(s), camera, size);
                p.s = s;
                return p;
            };
            const near = (p) => p.inFront && p.x > -20 && p.y > -20 && p.x < size.width + 20 && p.y < size.height + 20;
            // Halves a part of the path until its ends are a pixel apart, or it is far from the frame.
            const refine = (a, b, depth) => {
                if (depth > 14 || (a.inFront && b.inFront && Math.hypot(a.x - b.x, a.y - b.y) <= 1))
                    return;
                if (!near(a) && !near(b) && depth > 5)
                    return;
                const m = at((a.s + b.s) / 2);
                refine(a, m, depth + 1);
                if (near(m))
                    out.push(m);
                refine(m, b, depth + 1);
            };
            let last = at(0);
            for (let i = 1; i <= 420; ++i) {
                const next = at(i / 420);
                if (near(last))
                    out.push(last);
                refine(last, next, 0);
                last = next;
            }
            return out;
        }

        // Checks what switching the path on changed between two grabs; returns a report.
        function checkPath(off, on, t, camera, size, tag, straight) {
            const W = size.width, H = size.height, path = projectedPath(t, camera, size, straight);
            const inside = (p) => p.x >= 4 && p.y >= 4 && p.x <= W - 5 && p.y <= H - 5;
            // The pixels within 3 px of the visible path, and the changed pixels. The path adds most to
            // red, and no uniform map is saturated there, so a changed pixel has changed in red.
            const allowed = new Uint8Array(W * H), changed = new Uint8Array(W * H);
            const visible = path.filter(p => !p.hidden);
            for (const p of visible)
                for (let y = Math.max(0, Math.floor(p.y - 3.5)); y <= Math.min(H - 1, Math.floor(p.y + 3.5)); ++y)
                    for (let x = Math.max(0, Math.floor(p.x - 3.5)); x <= Math.min(W - 1, Math.floor(p.x + 3.5)); ++x)
                        if (Math.hypot(x + 0.5 - p.x, y + 0.5 - p.y) <= 3)
                            allowed[y * W + x] = 1;
            let count = 0, stray = 0, where = "";
            for (let y = 0; y < H; ++y) {
                for (let x = 0; x < W; ++x) {
                    if (on.red(x, y) === off.red(x, y))
                        continue;
                    changed[y * W + x] = 1;
                    ++count;
                    if (allowed[y * W + x] === 0) {
                        ++stray;
                        where += where.length < 200 ? " (" + x + ", " + y + ")" : "";
                    }
                }
            }
            const drawnNear = (p, r) => {
                for (let y = Math.floor(p.y) - r; y <= Math.floor(p.y) + r; ++y)
                    for (let x = Math.floor(p.x) - r; x <= Math.floor(p.x) + r; ++x)
                        if (changed[y * W + x] === 1)
                            return true;
                return false;
            };
            // Visible points outside the faded ends that are drawn.
            const sampled = visible.filter(p => inside(p) && p.s >= 0.06 && p.s <= 0.94);
            const drawn = sampled.filter(p => drawnNear(p, 1)).length;
            // Hidden points farther than 12 px from a visible one, whose pixel must not change.
            const cells = {};
            for (const p of visible)
                cells[Math.floor(p.x / 12) + "," + Math.floor(p.y / 12)] = (cells[Math.floor(p.x / 12) + "," + Math.floor(p.y / 12)] || []).concat([p]);
            const farFromVisible = (p) => {
                for (let i = -1; i <= 1; ++i)
                    for (let j = -1; j <= 1; ++j)
                        for (const q of cells[(Math.floor(p.x / 12) + i) + "," + (Math.floor(p.y / 12) + j)] || [])
                            if (Math.hypot(p.x - q.x, p.y - q.y) <= 12)
                                return false;
                return true;
            };
            const hidden = path.filter(p => p.hidden && inside(p) && farFromVisible(p));
            const wrong = hidden.filter(p => drawnNear(p, 0)).length;
            console.log("iss path " + tag + ": " + count + " pixels changed, " + stray + " of them off the visible path; visible points "
                + sampled.length + ", drawn " + drawn + "; hidden points " + hidden.length + ", drawn " + wrong);
            compare(stray, 0, "pixels changed away from the visible path:" + where);
            compare(wrong, 0, "the path is drawn where the globe hides it");
            verify(drawn >= 0.97 * sampled.length, "the visible path is missing: " + drawn + " of " + sampled.length);
            return { sampled: sampled.length, hidden: hidden.length };
        }

        // --- (a) The views -----------------------------------------------------------------------

        function test_views_data() {
            return rows(views);
        }

        function test_views(data) {
            const size = data.size;
            let view = null;
            for (const hidden of [false, true]) {
                const t = findInstant(data.view, size, 40, hidden), what = data.tag + (hidden ? " behind" : " in front");
                if (isNaN(t)) {
                    console.log("iss " + what + ": no such instant in two days");
                    continue;
                }
                if (view === null) {
                    view = create(size, { time: t, view: data.view });
                    tryVerify(() => view.ready, 60000, "the globe is not shown");
                }
                const off = grab(view, { iss: false, issPath: false, clockStart: t });
                const marker = grab(view, { iss: true });
                const path = grab(view, { issPath: true });
                const camera = cameraFor(data.view, size, t), s = placeIn(Iss.placeShown(orbit, t), camera, size);
                const markerItem = findChild(view, "issMarker"), labelItem = findChild(view, "issLabel");
                verify(findChild(view, "issPath").status !== ShaderEffect.Error && markerItem.status !== ShaderEffect.Error, "a shader error");
                compare(markerItem.visible, !hidden);
                compare(labelItem.visible, !hidden);
                // The light the marker adds in its square, and its centroid.
                let sum = 0, sx = 0, sy = 0, changedAround = 0;
                for (let y = Math.floor(s.y) - 30; y <= Math.floor(s.y) + 30; ++y) {
                    for (let x = Math.floor(s.x) - 40; x <= Math.floor(s.x) + 40; ++x) {
                        const gain = light(marker, x, y) - light(off, x, y);
                        changedAround += gain !== 0 ? 1 : 0;
                        if (Math.hypot(x + 0.5 - s.x, y + 0.5 - s.y) > 8.5)
                            continue;
                        sum += gain;
                        sx += gain * (x + 0.5);
                        sy += gain * (y + 0.5);
                    }
                }
                const px = Math.floor(s.x), py = Math.floor(s.y), centre = light(marker, px, py) - light(off, px, py);
                console.log("iss " + what + " " + new Date(t).toISOString() + ": place (" + s.x.toFixed(2) + ", " + s.y.toFixed(2)
                    + "), brighter there by " + centre + (sum > 0 ? ", light around (" + (sx / sum).toFixed(2) + ", " + (sy / sum).toFixed(2) + ")" : "")
                    + ", pixels changed around it " + changedAround);
                if (hidden) {
                    compare(changedAround, 0, "a hidden station changes the picture");
                } else {
                    verify(centre > 150, "the marker's core is not drawn at its place");
                    verify(Math.abs(sx / sum - s.x) <= 1 && Math.abs(sy / sum - s.y) <= 1, "the marker is not at its place");
                }
                checkPath(marker, path, t, camera, size, what);
            }
            if (data.tag !== "horizon-landscape")
                verify(view !== null, "no instant for the view");
        }

        // --- (b) Across the camera's plane -----------------------------------------------------------

        function test_pathAcrossTheCameraPlane_data() {
            const out = [];
            for (const size of [landscape, portrait]) {
                out.push({ tag: "horizon-" + size.name, size: size, changes: {} });
                // A camera inside the station's shell, looking along the ground.
                out.push({ tag: "inside-" + size.name, size: size, changes: { zoom: 12, pitch: 75 } });
            }
            return out;
        }

        // Every path of 140 minutes crosses the plane of these cameras. The instants: 20 minutes before the
        // three crossings nearest to the camera, and before the station's first three passes through the
        // picture (only Horizon in portrait has any).
        function test_pathAcrossTheCameraPlane(data) {
            const camera = cameraFor("horizon", data.size, 0, data.changes), basis = Camera.cameraBasis(camera);
            const eye = basis.position, f = basis.forward, ahead = 20 * 60000, crossings = [], passes = [];
            const depth = (p) => (p.x - eye.x) * f.x + (p.y - eye.y) * f.y + (p.z - eye.z) * f.z;
            let last = -10;
            for (let i = 1; i < searchCount; ++i) {
                const p = stations[i], t = searchStart + i * searchStep - ahead;
                if (depth(stations[i - 1]) * depth(p) < 0)
                    crossings.push({ t: t, km: 6378.137 * Math.hypot(p.x - eye.x, p.y - eye.y, p.z - eye.z) });
                const s = placeIn(p, camera, data.size);
                if (!s.inFront || s.hidden || s.x < 0 || s.y < 0 || s.x > data.size.width || s.y > data.size.height)
                    continue;
                if (i - last > 2)
                    passes.push({ t: t });
                last = i;
            }
            crossings.sort((a, b) => a.km - b.km);
            verify(crossings.length >= 3, "the path crosses the camera's plane");
            verify(passes.length > 0 || data.tag !== "horizon-portrait", "the station passes through the picture");
            const view = create(data.size, Object.assign({ time: crossings[0].t, view: "horizon" }, data.changes));
            tryVerify(() => view.ready, 60000, "the globe is not shown");
            for (const c of crossings.slice(0, 3).concat(passes.slice(0, 3))) {
                const off = grab(view, { clockStart: c.t, iss: true, issPath: false }), on = grab(view, { issPath: true });
                checkPath(off, on, c.t, camera, data.size, data.tag + " " + new Date(c.t).toISOString() + " "
                    + (c.km === undefined ? "in the picture" : "passing the camera at " + c.km.toFixed(0) + " km"), true);
            }
        }

        function test_pathPastTheCamera_data() {
            return [{ tag: "landscape", size: landscape }, { tag: "portrait", size: portrait }];
        }

        // A level camera 25 km below the station's shell and beside its track, looking along it and 20°
        // aside: the path runs over the camera into the picture, and one of the straight pieces it is
        // drawn with, about 150 km long, has one end behind the camera.
        function test_pathPastTheCamera(data) {
            const t = dayMarker, near = t + 20 * 60000, g = Iss.geodetic(Iss.stationAt(orbit, near).pos);
            const track = Iss.localFrame(Iss.stationShown(orbit, near)), distance = 1 + (g.altKm - 25) / 6378.137, fov = 50;
            const heading = Math.atan2(-track.right.y, track.forward.y) * 180 / Math.PI;
            for (const turn of [0, 20]) {
                const view = create(data.size, { time: t, lat: g.lat + 0.2, lon: g.lon, fov: fov, pitch: 90, heading: heading + turn, tilt: 0,
                    zoom: Math.tan(Math.asin(1 / distance)) / Math.tan(fov / 2 * Math.PI / 180), shiftX: 0, shiftY: 0 });
                tryVerify(() => view.ready, 60000, "the globe is not shown");
                const off = grab(view, { iss: true, issPath: false }), on = grab(view, { issPath: true });
                const r = checkPath(off, on, t, view.cameraParams, data.size, "past the camera " + data.tag + ", turned by " + turn + "°", true);
                verify(r.sampled > 100, "the path is in the picture");
            }
        }

        // --- (c) The label ---------------------------------------------------------------------------

        // Every pixel that the marker and its label change lies in their boxes, and the label's box has
        // some; the label lies in the frame.
        function checkLabel(view, t, tag) {
            const off = grab(view, { clockStart: t, iss: false, issPath: false }), on = grab(view, { iss: true });
            const marker = findChild(view, "issMarker"), label = findChild(view, "issLabel");
            verify(marker.visible && label.visible, "the marker is shown");
            const holds = (item, x, y) => x + 0.5 >= item.x - 1 && x + 0.5 <= item.x + item.width + 1 && y + 0.5 >= item.y - 1 && y + 0.5 <= item.y + item.height + 1;
            let inLabel = 0, stray = 0;
            for (let y = 0; y < view.height; ++y) {
                for (let x = 0; x < view.width; ++x) {
                    if (on.red(x, y) === off.red(x, y))
                        continue;
                    if (holds(label, x, y))
                        ++inLabel;
                    else if (!holds(marker, x, y))
                        ++stray;
                }
            }
            const r = { markerX: marker.x + marker.width / 2, markerY: marker.y + marker.height / 2, x: label.x, y: label.y, w: label.width, h: label.height };
            console.log("iss label " + tag + " " + new Date(t).toISOString() + ": marker (" + r.markerX.toFixed(1) + ", " + r.markerY.toFixed(1) + "), label "
                + r.w.toFixed(1) + " × " + r.h.toFixed(1) + " at (" + r.x.toFixed(1) + ", " + r.y.toFixed(1) + "), " + inLabel + " pixels of it, " + stray + " elsewhere");
            compare(stray, 0, "pixels outside marker and label");
            verify(inLabel > 40, "the label is not drawn");
            verify(r.x >= 0 && r.y >= 0 && r.x + r.w <= view.width && r.y + r.h <= view.height, "the label leaves the frame");
            return r;
        }

        // The first instant, in steps of 200 ms, at which the marker's place satisfies the condition while
        // the marker is shown in the Close-up view.
        function findMarker(size, condition) {
            const camera = cameraFor("closeUp", size, 0);
            for (let i = 0; i < searchCount; ++i) {
                const s = placeIn(stations[i], camera, size);
                if (s.hidden || !s.inFront || s.x < -200 || s.y < -200 || s.x > size.width + 200 || s.y > size.height + 200)
                    continue;
                for (let k = 0; k < searchStep; k += 200) {
                    const t = searchStart + i * searchStep + k, m = Iss.markerAt(orbit, t, camera, size.width, size.height, 1);
                    if (m.shown && condition(m))
                        return t;
                }
            }
            return NaN;
        }

        function test_labelPlace_data() {
            return [{ tag: "landscape", size: landscape }, { tag: "portrait", size: portrait }];
        }

        function test_labelPlace(data) {
            const W = data.size.width, H = data.size.height, middle = (m) => m.y > 60 && m.y < H - 60;
            const right = findMarker(data.size, m => m.x > W - 30 && m.x < W && middle(m));
            const beside = findMarker(data.size, m => m.x > W - 70 && m.x < W - 50 && middle(m));
            verify(!isNaN(right) && !isNaN(beside), "instants at the right edge");
            const view = create(data.size, { time: beside, view: "closeUp" });
            tryVerify(() => view.ready, 60000, "the globe is not shown");
            const b = checkLabel(view, beside, data.tag + " beside the edge");
            verify(Math.abs(b.x - b.markerX - 11) < 0.01, "right of the marker");
            verify(Math.abs(b.y + b.h / 2 - b.markerY) < 0.01, "centred on it");
            const r = checkLabel(view, right, data.tag + " at the right edge");
            verify(Math.abs(r.markerX - 11 - r.x - r.w) < 0.01, "left of the marker");
            // The top and the bottom edge: Whole Earth moved so far that the marker's centre lies 3 px
            // beyond them.
            for (const edge of [{ name: "top", y: -3 }, { name: "bottom", y: H + 3 }]) {
                const m = Iss.markerAt(orbit, dayMarker, cameraFor("wholeEarth", data.size), W, H, 1);
                const moved = create(data.size, { time: dayMarker, shiftY: Camera.VIEWS.wholeEarth.shiftY + (m.y - edge.y) / (Math.min(W, H) / 2) });
                tryVerify(() => moved.ready, 60000, "the globe is not shown");
                const e = checkLabel(moved, dayMarker, data.tag + " at the " + edge.name);
                verify(Math.abs(e.markerY - edge.y) < 0.01, "the marker beyond the edge");
                verify(Math.abs((edge.name === "top" ? e.y : e.y + e.h - H)) < 0.01, "the label on the " + edge.name + " edge");
            }
        }

        // --- (d) Another device pixel ratio ------------------------------------------------------------

        function test_sizeScale_data() {
            return [{ tag: "landscape", size: landscape }, { tag: "portrait", size: portrait }];
        }

        // sizeScale 2 stands in for a device pixel ratio of 2: every measure doubles, and so does the
        // light the line adds.
        function test_sizeScale(data) {
            const view = create(data.size, { time: dayMarker });
            tryVerify(() => view.ready, 60000, "the globe is not shown");
            const measured = [];
            for (const scale of [1, 2]) {
                view.iss = true;
                view.issPath = false;
                frames(view);
                const layer = findChild(view, "issLayer");
                layer.sizeScale = scale;
                const off = grab(view, {}), on = grab(view, { issPath: true });
                let added = 0;
                for (let y = 0; y < view.height; ++y)
                    for (let x = 0; x < view.width; ++x)
                        added += on.red(x, y) - off.red(x, y);
                const marker = findChild(view, "issMarker"), label = findChild(view, "issLabel"), box = layer.takenBoxes[0];
                measured.push({ marker: marker.width, font: label.font.pixelSize, spacing: label.font.letterSpacing, gap: label.x - marker.x - marker.width / 2,
                    line: findChild(view, "issPath").halfWidth, box: box[3] - box[1], added: added });
                compare(marker.height, marker.width);
            }
            console.log("iss size " + data.tag + ": " + JSON.stringify(measured));
            compare(measured[0].marker, 16);
            compare(measured[0].font, 11);
            fuzzyCompare(measured[0].spacing, 0.88, 0.01);
            fuzzyCompare(measured[0].gap, 11, 1e-6);
            fuzzyCompare(measured[0].line, 0.6, 1e-6);
            for (const key of ["marker", "font", "spacing", "gap", "line", "box"])
                fuzzyCompare(measured[1][key], 2 * measured[0][key], 0.02, key);
            verify(Math.abs(measured[1].added / measured[0].added - 2) < 0.1, "the line is twice as wide");
        }

        // --- (e) Names give way ------------------------------------------------------------------------

        function test_namesGiveWay_data() {
            return [{ tag: "landscape", size: landscape }, { tag: "portrait", size: portrait }];
        }

        // The station beside the globe on the name of Centaurus, which shows without it.
        function test_namesGiveWay(data) {
            const view = create(data.size, { time: Date.UTC(2026, 11, 24, 18, 8, 30), nightSky: true, skyLabels: true });
            tryVerify(() => view.ready && findChild(view, "skyLabels") !== null && findChild(view, "skyLabels").ready
                && findChild(view, "skyBodies").settled, 60000, "the constellations are not shown");
            frames(view);
            const labels = findChild(view, "skyLabels"), name = findChild(view, "skyText:name:Cen"), without = labels.shownIds;
            verify(name.visible && without.length >= 3, "names shown without the station: " + without);
            const at = [name.x, name.y, name.x + name.width, name.y + name.height];
            view.iss = true;
            frames(view);
            const box = findChild(view, "issLayer").takenBoxes[0];
            console.log("iss names " + data.tag + ": station and label at " + box.map(v => v.toFixed(0)) + ", the name at " + at.map(v => v.toFixed(0))
                + "; shown without the station " + without.length + ", with it " + labels.shownIds.length);
            verify(at[0] < box[2] && at[2] > box[0] && at[1] < box[3] && at[3] > box[1], "the station lies on the name");
            verify(!name.visible, "the name under the station is hidden");
            for (const id of without)
                compare(labels.shownIds.indexOf(id) >= 0, id !== "name:Cen", id);
            view.iss = false;
            frames(view);
            verify(name.visible, "the name returns");
        }

        // --- (f) Nothing there --------------------------------------------------------------------------

        function test_nothing_data() {
            const out = [];
            for (const size of [landscape, portrait]) {
                out.push({ tag: "off-" + size.name, size: size, on: { iss: false } });
                out.push({ tag: "wanted-alone-" + size.name, size: size, on: { iss: false, issWanted: true } });
                out.push({ tag: "no-elements-" + size.name, size: size, on: { iss: true, issElementsOverride: Object.assign({}, elements, { n: 2 }) } });
                out.push({ tag: "14-days-after-" + size.name, size: size, time: elements.epochMs + 14 * day + 1000, on: { iss: true } });
                out.push({ tag: "14-days-before-" + size.name, size: size, time: elements.epochMs - 14 * day - 1000, on: { iss: true } });
                out.push({ tag: "mars-" + size.name, size: size, body: "mars", on: { iss: true } });
                out.push({ tag: "sun-" + size.name, size: size, body: "sun", on: { iss: true } });
            }
            return out;
        }

        function test_nothing(data) {
            const view = create(data.size, { time: data.time === undefined ? dayMarker : data.time, issPath: true,
                bodyMapBase: fixture("planets/") });
            tryVerify(() => view.ready, 60000, "the globe is not shown");
            const layer = () => findChild(view, "issLayer");
            if (data.body !== undefined) {
                // The station is shown on the Earth first.
                const earth = grab(view, { iss: true });
                verify(layer() !== null && findChild(view, "issMarker").visible, "the station on the Earth");
                view.body = data.body;
                tryVerify(() => view.shownBody === data.body && view.ready, 60000, data.body + " is not shown");
                tryVerify(() => layer() === null, 5000, "the station's items with " + data.body);
                const on = grab(view, {}), off = grab(view, { iss: false });
                verify(on.equals(off), "the station changes the picture of " + data.body);
                view.iss = true;
                view.body = "earth";
                tryVerify(() => view.shownBody === "earth" && view.ready, 60000, "the Earth is not shown");
                tryVerify(() => layer() !== null && findChild(view, "issMarker").visible, 5000, "the station returns");
                verify(grab(view, {}).equals(earth), "the picture is the same as before");
                return;
            }
            const off = grab(view, {}), on = grab(view, data.on);
            tryVerify(() => layer() === null, 5000, "no item of the station");
            verify(on.equals(off), "the picture changed");
            compare(findChild(view, "redrawScheduler").issTermCount, 0, "the marker's term");
            // The same view shows the station with the station on, usable elements and the instant near them.
            verify(!grab(view, { iss: true, issElementsOverride: elements, clockStart: dayMarker }).equals(off), "the station is shown");
            verify(layer() !== null);
        }

        // --- (g) Before the maps -------------------------------------------------------------------------

        function test_nothingBeforeTheMaps() {
            const view = create(landscape, { time: dayMarker, iss: true, issPath: true, dayMap: "" });
            const scheduler = findChild(view, "redrawScheduler");
            tryVerify(() => view.issElements !== null, 10000, "the elements are committed");
            const updates = scheduler.updateCount;
            view.boost(0);
            tryVerify(() => scheduler.updateCount > updates, 5000, "an update with the elements");
            compare(view.texturesReady, false);
            compare(findChild(view, "issLayer"), null, "the station's items before the globe");
            view.dayMap = fixture("grey.png");
            tryVerify(() => view.ready && findChild(view, "issLayer") !== null, 30000, "the station with the globe");
        }

        // --- References -----------------------------------------------------------------------------------

        function test_reference_data() {
            const out = [];
            for (const c of [{ name: "whole-earth-day", view: "wholeEarth", time: dayMarker },
                { name: "whole-earth-night", view: "wholeEarth", time: Date.UTC(2026, 11, 23, 4, 57) },
                { name: "close-up", view: "closeUp", time: Date.UTC(2026, 11, 22, 16, 31) },
                { name: "earth-moon", view: "earthMoon", time: Date.UTC(2026, 11, 30, 2, 2) }])
                for (const size of [{ name: "landscape", width: 960, height: 540 }, { name: "portrait", width: 540, height: 960 }])
                    out.push({ tag: c.name + "-" + size.name, view: c.view, time: c.time, size: size });
            return out;
        }

        function test_reference(data) {
            const shipped = (name) => Qt.resolvedUrl("../../build/package/contents/textures/" + name).toString();
            const view = create(data.size, { time: data.time, view: data.view, cloudMode: "bundled", nightSky: true, solarEclipse: true,
                dayMap: shipped("day.jpg"), nightMap: shipped("night-linear.png"), normalSpecularMap: shipped("normal-specular.png"), iss: true, issPath: true });
            tryVerify(() => view.ready, 60000, "the globe is not shown");
            tryVerify(() => findChild(view, "nightSky") !== null && findChild(view, "nightSky").ready, 30000, "the night sky is not shown");
            const milkyWay = findChild(view, "milkyWay"), milkyWayImage = findChild(view, "milkyWayImage");
            tryVerify(() => milkyWayImage.status !== Image.Loading && (milkyWayImage.status !== Image.Ready || milkyWay.shown), 30000,
                "the Milky Way map did not settle");
            tryVerify(() => findChild(view, "skyBodies").settled, 30000, "the night sky's Moon map did not settle");
            if (data.view === "earthMoon")
                tryVerify(() => findChild(view, "viewMoon").visible, 30000, "the view's Moon is not drawn");
            verify(findChild(view, "issMarker").visible, "the marker is shown");
            grab(view, {}).save(localPath("../../build/render/iss-" + data.tag + ".png"));
        }
    }
}
