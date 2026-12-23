// SPDX-License-Identifier: MIT
// Headless pixel assertions of the International Space Station's model (IssModel.qml, shaders/issmodel.*)
// alone on black, with a fixed element set and instant (build/package, see tools/build.sh). No view of the
// wallpaper creates it, so the tests call its update() as an owner does on a scheduler update. Cases:
// (a) depth: of two overlapping triangles the nearer one is seen in both list orders, and one seen from
//     behind is not drawn;
// (b) shape: with every colour white, both views, 12 instants over one revolution and 12 on the fallback
//     orbit's day with the Sun farthest from its plane: the box around the drawn pixels is the one of the
//     mesh's projected corners, every triangle that faces the camera and is at least a pixel wide is drawn
//     where it is projected, and nothing touches the edge of the layer's rectangle, so nothing is cut;
//     one pose a view in portrait;
// (c) light: bright in the Sun, dim but not black in the Earth's shadow;
// (d) nothing is drawn before the first update(), on a decayed orbit, without a view and without a table.
// The reference cases render the shipped table at 640×360, in the Sun and in the Earth's shadow, and save
// build/render/iss-model-<view>-<light>-landscape.png, which tools/render-test.sh compares with
// tests/render/reference/. The fixtures are written by tests/render/issmodel-fixture.mjs. See
// docs/renderer.md "Render tests".
import QtQuick
import QtTest
import "../../build/package/contents/ui"
import "../../build/package/contents/ui/iss.mjs" as Iss
import "../../build/package/contents/ui/sgp4.mjs" as Sgp4
import "../../build/package/contents/data/iss-model.mjs" as Mesh
import "../../build/render/fixtures/iss-triangles.mjs" as Fixture
import "../node/fixtures/iss-reference.mjs" as Reference

Item {
    id: root

    width: 1920
    height: 1920

    // The model on black.
    component Stage: Rectangle {
        property alias model: issModel

        color: "black"

        IssModel {
            id: issModel
            anchors.fill: parent
        }
    }

    Component {
        id: stageComponent
        Stage {}
    }

    TestCase {
        id: testCase

        name: "IssModel"
        when: windowShown

        readonly property var elements: Reference.ELEMENT_SETS.find(s => s.source === "celestrak-1.raw").elements
        readonly property var orbit: Sgp4.initOrbit(elements)
        // In the Sun, and deep in the Earth's shadow.
        readonly property real sunlit: Date.UTC(2026, 11, 23, 5, 20)
        readonly property real shadow: Date.UTC(2026, 11, 23, 6, 8)
        // The day on which the Sun stands farthest from the fallback orbit's plane (tests/node/issmodel.test.mjs).
        readonly property real farthestSun: Date.UTC(2027, 6, 7)
        readonly property real revolution: 93 * 60000
        // The smallest share of all triangles whose centre is drawn (measured, rounded outwards): the rest
        // are thinner than a pixel or seen from behind.
        readonly property real smallestShare: 0.965

        // The mesh's corners as [joint, x, y, z]: three a triangle, and every place once.
        property var vertices: []
        property var corners: []
        // grabImage(item) grabs the window region, so the stage to grab is raised above the others.
        property int zTop: 1

        function initTestCase() {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            compare(Fixture.TRIANGLES.length, Mesh.TRIANGLES);
            const places = {}, all = [];
            for (const t of Fixture.TRIANGLES) {
                for (let k = 1; k < 10; k += 3) {
                    const corner = [t[0], t[k], t[k + 1], t[k + 2]];
                    all.push(corner);
                    places[corner.join()] = corner;
                }
            }
            corners = Object.keys(places).map(key => places[key]);
            vertices = all;
        }

        function init() {
            failOnWarning(/./);
        }

        // --- Helpers ------------------------------------------------------------------

        function fixture(name) {
            return Qt.resolvedUrl("../../build/render/fixtures/" + name).toString();
        }

        function localPath(relative) {
            return decodeURIComponent(Qt.resolvedUrl(relative).toString().replace(/^file:\/\//, ""));
        }

        // A stage of width × height with the model's inputs set and its table loaded; no update yet.
        function create(width, height, props) {
            const stage = createTemporaryObject(stageComponent, root, { width: width, height: height, z: ++zTop });
            verify(stage, "the stage could not be created");
            for (const key in props)
                stage.model[key] = props[key];
            tryVerify(() => stage.model.ready, 30000, "the table did not load");
            return stage;
        }

        // The stage's picture, in which a pixel is an image pixel (the ratio of the test display is 1).
        function grab(stage) {
            const image = grabImage(stage);
            compare(image.width, stage.width);
            compare(image.height, stage.height);
            return image;
        }

        function layerOf(stage) {
            return findChild(stage, "issModelLayer");
        }

        function sum(image, x, y) {
            return image.red(x, y) + image.green(x, y) + image.blue(x, y);
        }

        // The model in the picture: the number of pixels that are not black, their box
        // [left, top, right, bottom] with the right and bottom edges exclusive, and their mean brightness
        // (0 to 255), over the whole picture or the rectangle [x, y, width, height].
        function drawn(image, rect) {
            const r = rect || [0, 0, image.width, image.height];
            const box = [Infinity, Infinity, -Infinity, -Infinity];
            let count = 0, total = 0;
            for (let y = r[1]; y < r[1] + r[3]; ++y) {
                for (let x = r[0]; x < r[0] + r[2]; ++x) {
                    const s = sum(image, x, y);
                    if (s === 0)
                        continue;
                    ++count;
                    total += s;
                    if (x < box[0]) box[0] = x;
                    if (y < box[1]) box[1] = y;
                    if (x >= box[2]) box[2] = x + 1;
                    if (y >= box[3]) box[3] = y + 1;
                }
            }
            return { count: count, box: box, mean: count > 0 ? total / count / 3 : 0 };
        }

        // Places points [joint, x, y, z] of the model at an instant into the picture of a view: [[x, y], …].
        function project(points, o, ms, view, width, height) {
            const sun = Iss.toModelFrame(Iss.localFrame(Iss.stationShown(o, ms)), Iss.sunDirection(ms));
            const joints = Iss.jointMatrices(sun, Mesh.WINGS), c = Iss.modelCamera(view), focal = Iss.viewFocal(view, width, height);
            return points.map(q => {
                const m = joints[q[0]];
                const x = m[0] * q[1] + m[1] * q[2] + m[2] * q[3] + m[3] - c.eye.x, y = m[4] * q[1] + m[5] * q[2] + m[6] * q[3] + m[7] - c.eye.y,
                    z = m[8] * q[1] + m[9] * q[2] + m[10] * q[3] + m[11] - c.eye.z;
                const depth = x * c.forward.x + y * c.forward.y + z * c.forward.z;
                return [width / 2 + (x * c.right.x + y * c.right.y + z * c.right.z) / depth * focal,
                    height / 2 - (x * c.up.x + y * c.up.y + z * c.up.z) / depth * focal];
            });
        }

        // --- Depth ------------------------------------------------------------------------------

        function test_depth_data() {
            return [
                { tag: "near first", table: "iss-depth-near-first.png", redShown: true },
                { tag: "far first", table: "iss-depth-far-first.png", redShown: true },
                { tag: "near one from behind", table: "iss-depth-reversed.png", redShown: false }
            ];
        }

        function test_depth(data) {
            const stage = create(1920, 1080, { orbit: orbit, view: "issAbove", timeMs: sunlit, tableSource: fixture(data.table), triangles: 2 });
            stage.model.update();
            const image = grab(stage);
            // Forward is up in the picture and starboard to the right: a place both cover, and one a triangle.
            const at = (x, y, z) => {
                const p = project([[0, x, y, z]], orbit, sunlit, "issAbove", 1920, 1080)[0];
                return [image.red(Math.floor(p[0]), Math.floor(p[1])), image.green(Math.floor(p[0]), Math.floor(p[1]))];
            };
            const both = at(0, 5, 0), redOnly = at(-28, 10, 26), greenOnly = at(28, 0, 26);
            console.log("depth " + data.tag + ": both " + both + ", red's own " + redOnly + ", green's own " + greenOnly);
            verify(greenOnly[1] > 100 && greenOnly[0] === 0, "green is drawn");
            if (data.redShown) {
                verify(redOnly[0] > 100 && redOnly[1] === 0, "red is drawn");
                verify(both[0] > 100 && both[1] === 0, "the nearer triangle covers the farther one");
            } else {
                compare(redOnly[0], 0, "the triangle seen from behind is not drawn");
                verify(both[1] > 100 && both[0] === 0, "the triangle behind it is seen");
            }
        }

        // --- Shape --------------------------------------------------------------------------------

        // Checks the white model's picture at an instant; returns the share of the triangles' centres
        // that are drawn.
        function checkShape(stage, o, ms, view) {
            const what = view + " at " + new Date(ms).toISOString(), w = stage.width, h = stage.height;
            stage.model.orbit = o;
            stage.model.view = view;
            stage.model.timeMs = ms;
            stage.model.update();
            compare(stage.model.poseMs, ms, what);
            const layer = layerOf(stage), rect = [layer.x, layer.y, layer.width, layer.height], image = grab(stage);
            verify(layer.x >= 0 && layer.y >= 0 && layer.x + layer.width <= w && layer.y + layer.height <= h, what + ": the layer lies in the item");
            const box = drawn(image, rect).box;

            const expected = [Infinity, Infinity, -Infinity, -Infinity];
            for (const p of project(corners, o, ms, view, w, h)) {
                expected[0] = Math.min(expected[0], p[0]);
                expected[1] = Math.min(expected[1], p[1]);
                expected[2] = Math.max(expected[2], p[0]);
                expected[3] = Math.max(expected[3], p[1]);
            }
            for (let i = 0; i < 4; ++i)
                verify(Math.abs(box[i] - expected[i]) <= 2, what + ": drawn " + box + ", projected " + expected);
            verify(box[0] > rect[0] && box[1] > rect[1] && box[2] < rect[0] + rect[2] && box[3] < rect[1] + rect[3],
                what + ": drawn " + box + " reaches the edge of the layer " + rect);

            // Each triangle's centre: drawn or not, and whether the triangle must be: it faces the camera (its
            // corners run anticlockwise in the picture) and is at least a pixel wide, so that it holds
            // sample points. Of the thinner ones some fall between them.
            const places = project(vertices, o, ms, view, w, h);
            let covered = 0, missing = 0;
            for (let i = 0; i < places.length; i += 3) {
                const a = places[i], b = places[i + 1], c = places[i + 2];
                if (sum(image, Math.floor((a[0] + b[0] + c[0]) / 3), Math.floor((a[1] + b[1] + c[1]) / 3)) > 0) {
                    ++covered;
                    continue;
                }
                const twiceArea = (b[1] - a[1]) * (c[0] - a[0]) - (b[0] - a[0]) * (c[1] - a[1]);
                const longest = Math.max(Math.hypot(b[0] - a[0], b[1] - a[1]), Math.hypot(c[0] - b[0], c[1] - b[1]), Math.hypot(a[0] - c[0], a[1] - c[1]));
                if (twiceArea >= longest)
                    ++missing;
            }
            compare(missing, 0, what + ": triangles that must be seen and are not drawn");
            return covered / (places.length / 3);
        }

        function test_shape_data() {
            return [{ tag: "ISS Chase", view: "issChase" }, { tag: "Above the ISS", view: "issAbove" }];
        }

        function test_shape(data) {
            const stage = create(1920, 1080, { tableSource: fixture("iss-white.png") });
            let smallest = 1;
            for (const [o, from] of [[orbit, sunlit], [Iss.FALLBACK_ORBIT, farthestSun]]) {
                for (let i = 0; i < 12; ++i)
                    smallest = Math.min(smallest, checkShape(stage, o, from + i * revolution / 12, data.view));
            }
            const portrait = create(1080, 1920, { tableSource: fixture("iss-white.png") });
            smallest = Math.min(smallest, checkShape(portrait, orbit, sunlit, data.view));
            console.log("shape " + data.view + ": at least " + (smallest * 100).toFixed(2) + " % of the triangles' centres are drawn");
            verify(smallest >= smallestShare, "only " + smallest + " of the triangles' centres are drawn");
        }

        // --- Light --------------------------------------------------------------------------------

        function test_light_data() {
            return test_shape_data();
        }

        function test_light(data) {
            const stage = create(1920, 1080, { orbit: orbit, view: data.view }), means = [];
            for (const ms of [sunlit, shadow]) {
                stage.model.timeMs = ms;
                stage.model.update();
                const layer = layerOf(stage);
                means.push(drawn(grab(stage), [layer.x, layer.y, layer.width, layer.height]).mean);
            }
            console.log("light " + data.view + ": mean " + means[0].toFixed(1) + " in the Sun, " + means[1].toFixed(1) + " in the shadow");
            verify(means[0] > 1.5 * means[1], "clearly brighter in the Sun");
            verify(means[1] > 20 && means[1] < 80, "dim but not black in the shadow");
        }

        // --- Nothing to draw --------------------------------------------------------------------------

        function verifyBlack(stage, what) {
            verify(!stage.model.shown, what);
            verify(isNaN(stage.model.poseMs), what);
            compare(drawn(grab(stage)).count, 0, what);
        }

        function test_nothing() {
            const stage = create(640, 360, { orbit: orbit, view: "issChase", timeMs: sunlit });
            wait(100);
            verifyBlack(stage, "before the first update");
            stage.model.update();
            verify(stage.model.shown);
            verify(drawn(grab(stage)).count > 0, "after it");
            // An orbit whose drag brings the station down before the instant.
            const decayed = Sgp4.initOrbit(Object.assign({}, elements, { bstar: elements.bstar * 100 })), late = elements.epochMs + 300 * 86400000;
            compare(Iss.stationShown(decayed, late), null);
            stage.model.orbit = decayed;
            stage.model.timeMs = late;
            stage.model.update();
            verifyBlack(stage, "a decayed orbit");
            stage.model.orbit = orbit;
            stage.model.timeMs = sunlit;
            stage.model.view = "";
            stage.model.update();
            verifyBlack(stage, "no view");
            stage.model.view = "issAbove";
            stage.model.update();
            verify(drawn(grab(stage)).count > 0, "a view again");
            stage.model.orbit = null;
            stage.model.update();
            verifyBlack(stage, "no orbit");
        }

        function test_missingTable() {
            // ignoreWarning consumes the first matching warning; failOnWarning fails the test on any further one.
            ignoreWarning(/iss-missing\.png/);
            const stage = createTemporaryObject(stageComponent, root, { width: 640, height: 360, z: ++zTop });
            stage.model.tableSource = fixture("iss-missing.png");
            stage.model.orbit = orbit;
            stage.model.view = "issChase";
            stage.model.timeMs = sunlit;
            tryVerify(() => findChild(stage, "issModelTable").status === Image.Error, 10000);
            stage.model.update();
            verifyBlack(stage, "no table");
        }

        // --- Reference images ------------------------------------------------------------------------

        function test_reference_data() {
            const rows = [];
            for (const [name, view, lit, dark] of [["chase", "issChase", 4189, 4584], ["above", "issAbove", 2965, 3001]]) {
                rows.push({ tag: name + "-lit", view: view, time: sunlit, pixels: lit });
                rows.push({ tag: name + "-shadow", view: view, time: shadow, pixels: dark });
            }
            return rows;
        }

        // The comparison of tools/render-test.sh allows about as many differing pixels as the station
        // covers in Above the ISS, so each case also counts the pixels that are not black.
        function test_reference(data) {
            const stage = create(640, 360, { orbit: orbit, view: data.view, timeMs: data.time });
            stage.model.update();
            const image = grab(stage), count = drawn(image).count;
            console.log("reference " + data.tag + ": " + count + " pixels");
            image.save(localPath("../../build/render/iss-model-" + data.tag + "-landscape.png"));
            verify(Math.abs(count - data.pixels) <= 0.05 * data.pixels, data.tag + ": " + count + " pixels are not black, expected about " + data.pixels);
        }
    }
}
