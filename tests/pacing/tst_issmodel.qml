// SPDX-License-Identifier: MIT
// Headless pacing tests of the International Space Station's model (IssModel.qml) under Mesa llvmpipe on
// Xvfb (tools/pacing-test.sh). A change inside the model's layer costs the window a second frame, so a new
// pose of the arrays and the light is drawn only after 2700 ms (ISS Chase) or 4700 ms (Above the ISS) of
// clock time, or when the Sun's share on the station has changed by more than 0.02, and only in a
// scheduler update (docs/decisions.md "ISS"). No view of the wallpaper creates the model: here it lies
// over an EarthView whose camera orbits so fast that it updates about 10 times a second, and is updated on
// that view's RedrawScheduler.frameRequested as its owner will. Cases:
// - both views over 10 s of the clock and more than 50 updates, however long they take: the poses are those
//   of the rule replayed over the recorded updates, and the frames are at most updates + poses + 2;
// - the way into the Earth's shadow: more poses, each after a change of more than 0.02, the same bound;
// - an update between two poses changes nothing of the mesh and draws one frame;
// - paused: no update and no frame for 2 s, nor when the orbit, the view and the instant change; one update
//   with the new state on resume;
// - a table that is loaded while paused shows with the resume;
// - a clock set back: a new pose with the next update; a new size: none; a frozen clock: none;
// - the cost of an update in this engine, with and without a new pose, as log lines.
// Every counted or zero-frame window starts after drainFrames (docs/pacing.md "Tests"). The night sky, the
// clouds, the eclipse, the auroras, the live Sun image and the station's marker are off.
import QtQuick
import QtQuick.Window
import QtTest
import "../../build/package/contents/ui"
import "../../build/package/contents/ui/pacing.mjs" as Pacing
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/clouds.mjs" as Clouds
import "../../build/package/contents/ui/iss.mjs" as Iss
import "../../build/package/contents/ui/sgp4.mjs" as Sgp4
import "../node/fixtures/iss-reference.mjs" as Reference

Item {
    id: root

    width: 192
    height: 192

    Component {
        id: modelComponent

        IssModel {
            width: 192
            height: 108
            z: 1
        }
    }

    TestCase {
        id: testCase

        name: "IssModelPacing"
        when: windowShown

        readonly property var orbit: Sgp4.initOrbit(Reference.ELEMENT_SETS.find(s => s.source === "celestrak-1.raw").elements)
        // The same station by an older set of the same week.
        readonly property var otherOrbit: Sgp4.initOrbit(Reference.ELEMENT_SETS[0].elements)
        // In the Sun; and where the station enters the soft edge of the Earth's shadow, 20 s long.
        readonly property real sunlit: Date.UTC(2026, 11, 23, 5, 20)
        readonly property real shadowEdge: Date.UTC(2026, 11, 23, 5, 51, 33, 600)
        readonly property var stepMs: ({ issChase: 2700, issAbove: 4700 })
        readonly property var uniforms: ["alphaTurn", "wing0", "wing1", "wing2", "wing3", "wing4", "wing5", "wing6", "wing7", "eye", "camForward",
            "camRight", "camUp", "centre", "focal", "radius", "tableSize", "trianglesPerRow", "coordinateRange", "triangles", "sunDir", "toCamera", "light"]

        // Frames swapped, counted by a Connections connected before any view's.
        property int framesSeen: 0

        Connections {
            id: frameWatch
            target: null
            function onFrameSwapped() {
                testCase.framesSeen += 1;
            }
        }

        // The model's owner: gives it the scheduler's instant and updates it with each update, and asks for
        // one when its table is loaded. records holds { t, poseMs } of the updates.
        property var model: null
        property var records: []

        Connections {
            id: ownerUpdates
            target: null
            function onFrameRequested() {
                testCase.model.timeMs = ownerUpdates.target.timeMs;
                testCase.model.update();
                testCase.records.push({ t: ownerUpdates.target.timeMs, poseMs: testCase.model.poseMs });
            }
        }

        Connections {
            target: testCase.model
            function onLoaded() {
                ownerUpdates.target.boost(0);
            }
        }

        function initTestCase() {
            frameWatch.target = root.Window.window;
            verify(frameWatch.target, "the test window");
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
        }

        function init() {
            failOnWarning(/./);
        }

        function cleanup() {
            ownerUpdates.target = null;
            testCase.model = null;
        }

        function cleanupTestCase() {
            compare(JSON.stringify(Clouds.sharedHub.requestLog), "[]", "live-cloud requests were made");
        }

        // --- Helpers ------------------------------------------------------------------

        function fixture(name) {
            return Qt.resolvedUrl("../../build/pacing/fixtures/" + name).toString();
        }

        // The orbit speed with which Whole Earth at a simulated 3840×2160 updates every 100 ms at timeScale.
        function speedFor(timeScale) {
            const v = Camera.VIEWS.wholeEarth;
            const interval = Pacing.redrawIntervalMs({ motion: "orbit", speed: 1, zoom: v.zoom, pitch: v.pitch, pixelWidth: 3840, pixelHeight: 2160,
                maxFps: 1e6, maxIntervalMs: 1e12, timeScale: timeScale });
            return interval / 100;
        }

        // An EarthView at the instant start, its clock standing still, with the model of the view over it
        // (props of the model on top) once both are shown: { view, scheduler, model, window }.
        function create(start, viewId, props) {
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            const view = createTemporaryObject(component, root, {
                width: 192, height: 108, pixelWidth: 3840, pixelHeight: 2160, cloudMode: "off", nightSky: false, solarEclipse: false,
                sunLiveImage: false, auroras: false, iss: false, dayMap: fixture("grey.png"), nightMap: fixture("night-black.png"),
                normalSpecularMap: fixture("flat.png"), lat: 50.09, lon: 14.40, motion: "orbit", orbitSpeed: speedFor(1), timeScale: 0, clockStart: start
            });
            verify(view, "EarthView could not be instantiated");
            const r = { view: view, scheduler: findChild(view, "redrawScheduler"), window: view.Window.window };
            compare(r.window, frameWatch.target, "the view is in the test window");
            tryVerify(() => view.ready, 30000, "the globe is not shown");
            ownerUpdates.target = r.scheduler;
            r.model = addModel(viewId, props);
            if (r.model.ready)
                r.view.boost(0);
            tryVerify(() => r.model.shown, 30000, "the model is not shown");
            drainFrames(r.window);
            return r;
        }

        function addModel(viewId, props) {
            const model = createTemporaryObject(modelComponent, root, Object.assign({ orbit: orbit, view: viewId }, props || {}));
            verify(model, "IssModel could not be instantiated");
            testCase.model = model;
            return model;
        }

        // Requests one frame and waits until a frame synchronised after the request has been swapped
        // (tests/pacing/tst_maxquality.qml): every frame requested before is then delivered.
        function drainFrames(window) {
            let synced = false;
            let swapped = false;
            const onSync = () => { synced = true; };
            const onSwap = () => { if (synced) swapped = true; };
            window.afterSynchronizing.connect(onSync);
            window.frameSwapped.connect(onSwap);
            window.update();
            tryVerify(() => swapped, 30000, "the requested frame was not swapped");
            window.afterSynchronizing.disconnect(onSync);
            window.frameSwapped.disconnect(onSwap);
        }

        // Waits for the update after the count updates and for a frame since framesSeen was set to 0, however
        // long they take, then for quietMs, in which any further ones would come.
        function awaitUpdateAndFrame(r, updates, quietMs) {
            tryVerify(() => r.scheduler.updateCount > updates && framesSeen >= 1, 30000, "no update or no frame");
            wait(quietMs);
        }

        // One update and the frames it draws: the number of frames.
        function oneUpdate(r) {
            drainFrames(r.window);
            const updates = r.scheduler.updateCount;
            framesSeen = 0;
            r.view.boost(0);
            awaitUpdateAndFrame(r, updates, 300);
            compare(r.scheduler.updateCount, updates + 1);
            return framesSeen;
        }

        function litAt(o, ms) {
            return Iss.sunlit(Iss.stationShown(o, ms).pos, Iss.sunDirection(ms));
        }

        // Lets the view run from the pose held until an update spanMs of clock time later, and for more than 50
        // updates, and checks the poses of the recorded updates against the rule and the frames against their
        // bound: { updates, byTime, byLight, spanMs, gapMs, gapLit }, the last three the clock time from the
        // first pose to the last update and the largest steps of the clock and of the light between updates.
        function run(r, viewId, timeScale, spanMs, label) {
            r.view.orbitSpeed = speedFor(timeScale);
            drainFrames(r.window);
            let held = r.model.poseMs, heldLit = litAt(orbit, held);
            const poses = r.model.poseCount, updates = r.scheduler.updateCount;
            records = [];
            framesSeen = 0;
            r.view.timeScale = timeScale;
            tryVerify(() => records.length > 50 && records[records.length - 1].t - held >= spanMs, 120000, label + ": the updates of the window");
            r.view.timeScale = 0;
            wait(500);
            const seen = { updates: r.scheduler.updateCount - updates, byTime: 0, byLight: 0, spanMs: records[records.length - 1].t - held, gapMs: 0, gapLit: 0 };
            const frames = framesSeen;
            let last = { t: held, lit: heldLit };
            compare(records.length, seen.updates, "the model was updated with every update");
            for (const e of records) {
                const lit = litAt(orbit, e.t);
                seen.gapMs = Math.max(seen.gapMs, e.t - last.t);
                seen.gapLit = Math.max(seen.gapLit, Math.abs(lit - last.lit));
                last = { t: e.t, lit: lit };
                if (Math.abs(e.t - held) >= stepMs[viewId])
                    seen.byTime += 1;
                else if (Math.abs(lit - heldLit) > 0.02)
                    seen.byLight += 1;
                else {
                    compare(e.poseMs, held, label + ": the pose at " + new Date(e.t).toISOString());
                    continue;
                }
                compare(e.poseMs, e.t, label + ": a new pose at " + new Date(e.t).toISOString());
                held = e.t;
                heldLit = lit;
            }
            const drawn = r.model.poseCount - poses;
            console.log("iss model " + label + ": " + seen.updates + " updates and " + drawn + " poses (" + seen.byLight + " by the light) in "
                + (seen.spanMs / 1000).toFixed(1) + " s of the clock at " + timeScale + "×, " + frames + " frames");
            compare(drawn, seen.byTime + seen.byLight, label);
            verify(frames <= seen.updates + drawn + 2, label + ": " + frames + " frames for " + seen.updates + " updates and " + drawn + " poses");
            return seen;
        }

        // --- Poses and frames ---------------------------------------------------------------------

        function test_poses_data() {
            return [{ tag: "issChase" }, { tag: "issAbove" }];
        }

        function test_poses(data) {
            const seen = run(create(sunlit, data.tag), data.tag, 1, 10000, data.tag), step = stepMs[data.tag];
            compare(seen.byLight, 0, "in the Sun");
            // Each pose comes with the first update a step after the one before.
            const fewest = Math.floor(seen.spanMs / (step + seen.gapMs)), most = Math.floor(seen.spanMs / step);
            verify(seen.byTime >= fewest && seen.byTime <= most, seen.byTime + " poses, not " + fewest + " to " + most);
        }

        // At twice the clock's rate, from 2 s before the soft edge to beyond it.
        function test_shadowEdge() {
            const seen = run(create(shadowEdge - 2000, "issChase"), "issChase", 2, 23000, "issChase into the shadow");
            compare(litAt(orbit, sunlit), 1);
            compare(litAt(orbit, shadowEdge + 21000), 0);
            // The share falls from 1 to 0, in each pose by at most 0.02 and the step to the update that draws it.
            const fewest = 0.98 / (0.02 + seen.gapLit) - seen.byTime;
            verify(seen.byLight > 0 && seen.byLight >= fewest, "poses by the light: " + seen.byLight + ", at least " + fewest.toFixed(1));
        }

        function test_betweenPoses() {
            const r = create(sunlit, "issChase"), mesh = findChild(r.model, "issModelMesh");
            const state = () => uniforms.map(name => {
                verify(mesh[name] !== undefined, name);
                return name + " " + mesh[name];
            }).join("; ");
            const poseMs = r.model.poseMs, before = state();
            compare(poseMs, sunlit);
            // The last whole ms before a pose is due, then the first at which it is.
            r.view.clockStart = sunlit + 2699;
            compare(oneUpdate(r), 1, "one frame without a new pose");
            compare(r.model.timeMs, sunlit + 2699);
            compare(r.model.poseMs, poseMs);
            compare(state(), before);
            r.view.clockStart = sunlit + 2700;
            verify(oneUpdate(r) <= 2, "at most two frames with a new pose");
            compare(r.model.poseMs, sunlit + 2700);
            verify(state() !== before);
        }

        // --- Paused --------------------------------------------------------------------------------

        // Pauses the view and checks that nothing happens for 2 s; returns the number of updates.
        function pause(r) {
            r.view.pauseRequested = true;
            verify(r.view.paused);
            wait(300);
            drainFrames(r.window);
            const updates = r.scheduler.updateCount;
            framesSeen = 0;
            wait(2000);
            compare(r.scheduler.updateCount, updates, "updates while paused");
            compare(framesSeen, 0, "frames while paused");
            return updates;
        }

        // Ends the pause with the clock standing still and checks its one update.
        function resume(r, updates) {
            compare(r.scheduler.updateCount, updates, "updates while paused");
            compare(framesSeen, 0, "frames while paused");
            r.view.timeScale = 0;
            wait(150);
            compare(framesSeen, 0, "frames while paused");
            r.view.pauseRequested = false;
            awaitUpdateAndFrame(r, updates, 500);
            compare(r.scheduler.updateCount, updates + 1, "one update on resume");
            verify(framesSeen >= 1 && framesSeen <= 2, "one frame and one for the layer on resume, not " + framesSeen);
        }

        function test_paused() {
            const r = create(sunlit, "issChase");
            r.view.timeScale = 1;
            const updates = pause(r), poseMs = r.model.poseMs, poses = r.model.poseCount;
            for (const change of [() => { r.model.orbit = otherOrbit; }, () => { r.model.view = "issAbove"; }, () => { r.model.timeMs += 3600000; }]) {
                change();
                wait(150);
            }
            compare(r.model.poseMs, poseMs);
            resume(r, updates);
            compare(r.model.poseCount, poses + 1, "one new pose on resume");
            compare(r.model.poseMs, r.scheduler.timeMs);
            const eye = Iss.modelCamera("issAbove").eye, drawn = findChild(r.model, "issModelMesh").eye;
            verify(Math.hypot(drawn.x - eye.x, drawn.y - eye.y, drawn.z - eye.z) < 1e-3, "the new view is drawn: " + drawn);
        }

        // A table no other case loads: the query makes it another picture for Qt's pixmap cache.
        function test_tableLoadedWhilePaused() {
            const r = create(sunlit, "issChase");
            r.model.destroy();
            testCase.model = null;
            wait(100);
            r.view.timeScale = 1;
            const updates = r.scheduler.updateCount;
            r.view.pauseRequested = true;
            r.model = addModel("issChase", { tableSource: Qt.resolvedUrl("../../build/package/contents/textures/iss-model.png") + "?paused" });
            verify(!r.model.ready, "the table is not loaded at creation");
            tryVerify(() => r.model.ready, 10000);
            const pausedUpdates = pause(r);
            verify(pausedUpdates >= updates);
            verify(!r.model.shown, "not shown while paused");
            compare(r.model.poseCount, 0);
            resume(r, pausedUpdates);
            verify(r.model.shown, "shown with the resume");
            compare(r.model.poseCount, 1);
        }

        // --- Other changes ----------------------------------------------------------------------------

        function test_otherChanges() {
            const r = create(sunlit, "issChase");
            let poses = r.model.poseCount;
            // A frozen clock.
            for (let i = 0; i < 5; ++i)
                compare(oneUpdate(r), 1);
            compare(r.model.poseCount, poses, "a frozen clock");
            // The orbit initialised anew from the same elements, as EarthView does with each update.
            r.model.orbit = Sgp4.initOrbit(Reference.ELEMENT_SETS.find(s => s.source === "celestrak-1.raw").elements);
            oneUpdate(r);
            compare(r.model.poseCount, poses, "the same orbit");
            // Another size: the rectangle follows without an update, the pose stays.
            const layer = findChild(r.model, "issModelLayer"), width = layer.width, updates = r.scheduler.updateCount;
            r.model.width = 96;
            r.model.height = 54;
            drainFrames(r.window);
            verify(Math.abs(layer.width - width / 2) <= 2, "the layer's width " + layer.width + " after " + width);
            oneUpdate(r);
            compare(r.scheduler.updateCount, updates + 1);
            compare(r.model.poseCount, poses, "another size");
            // The clock set back by less than a step, and by more.
            r.view.clockStart = sunlit - 2000;
            oneUpdate(r);
            compare(r.model.poseCount, poses, "2 s back");
            r.view.clockStart = sunlit - 60000;
            oneUpdate(r);
            compare(r.model.poseCount, poses + 1, "a minute back");
            compare(r.model.poseMs, sunlit - 60000);
        }

        // --- Cost -------------------------------------------------------------------------------------------

        // The mean time of 200 updates that keep the pose and of 200 that draw a new one.
        function test_cost() {
            const r = create(sunlit, "issChase"), poses = r.model.poseCount, means = [];
            for (const step of [0, stepMs.issChase]) {
                const from = Date.now();
                for (let i = 0; i < 200; ++i) {
                    r.model.timeMs += step;
                    r.model.update();
                }
                means.push((Date.now() - from) / 200);
            }
            compare(r.model.poseCount, poses + 200);
            console.log("iss model cost: an update without a new pose " + means[0].toFixed(3) + " ms, with one " + means[1].toFixed(3) + " ms");
        }
    }
}
