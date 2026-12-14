// SPDX-License-Identifier: MIT
// Headless pacing tests of the bodies shown instead of the Earth (EarthView.body) under Mesa
// llvmpipe on Xvfb (tools/pacing-test.sh, which writes the map sets build/pacing/fixtures/set-<n>/,
// each loaded by one case only, so its maps are not in Qt's pixmap cache when the case loads them):
// - a switch sequence earth → moon → saturn → mars → earth: a cut (no flight), one update for the
//   switch plus at most one per map that reached Image.Ready, a frame per update (and the one more
//   frame Qt Quick requests once a new map has been uploaded), nothing afterwards, and only the
//   shown body's maps holding a source;
// - the release order in both directions, with the Earth's maps cold and warm in the pixmap cache:
//   every old map source cleared, then a synchronised and swapped frame, then the first new map
//   source; never an old and a new map source at once;
// - nothing while paused: a body change draws and loads nothing until the resume;
// - the rate of a rotating body in "sun" (Jupiter, in both 4K orientations) and of Mars in "fixed"
//   follows the one-pixel rule with the body's rotation and sub-solar rate; the Earth's is as before;
// - the Earth-only parts off: no night-sky Moon and planets, no eclipse term.
// The clock stands still unless a case runs it; the night sky, the clouds and the eclipse are off
// unless a case turns them on.
import QtQuick
import QtQuick.Window
import QtTest
import "../../build/package/contents/ui/pacing.mjs" as Pacing
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/bodylook.mjs" as BodyLook

Item {
    id: root

    width: 192
    height: 108

    TestCase {
        id: testCase

        name: "BodyPacing"
        when: windowShown

        readonly property real t0: Date.UTC(2026, 0, 15, 12, 0, 0)
        // Real observation period and target interval of the rate cases, milliseconds; the band of
        // their frame counts as in tests/pacing/tst_pacing.qml.
        readonly property int period: 2000
        readonly property real targetInterval: 100
        readonly property real bandLow: 0.2
        readonly property real bandHigh: 0.1

        // Frames swapped, counted by a Connections connected before any view's.
        property int framesSeen: 0
        // The release-order timeline (test_releaseOrder): the window's synchronised and swapped frames
        // through Connections connected before the view's own, so they are delivered in the same order.
        property var timeline: null

        SignalSpy {
            id: frameSpy
            signalName: "frameSwapped"
        }

        SignalSpy {
            id: flyingSpy
            signalName: "flyingChanged"
        }

        Connections {
            id: frameWatch
            target: null
            function onFrameSwapped() {
                testCase.framesSeen += 1;
                testCase.diag += "F";
            }
        }

        // The order of the scheduler's updates (U) and the swapped frames (F) of a switch, for the log.
        property string diag: ""
        Connections {
            id: updateWatch
            target: null
            function onFrameRequested() {
                testCase.diag += "U";
            }
        }

        Connections {
            id: timelineWatch
            target: null
            function onAfterSynchronizing() {
                if (testCase.timeline)
                    testCase.timeline.push({ kind: "sync" });
            }
            function onFrameSwapped() {
                if (testCase.timeline)
                    testCase.timeline.push({ kind: "swap" });
            }
        }

        // --- Helpers ------------------------------------------------------------------

        function fixture(name) {
            return Qt.resolvedUrl("../../build/pacing/fixtures/" + name).toString();
        }

        // The inputs of a map set: the Earth's maps, the bundled cloud map and the body maps.
        function mapSet(n) {
            const dir = "set-" + n + "/";
            return {
                dayMap: fixture(dir + "grey.png"),
                nightMap: fixture(dir + "night-black.png"),
                normalSpecularMap: fixture(dir + "flat.png"),
                bundledCloudMap: fixture(dir + "clouds.png"),
                bodyMapBase: fixture(dir + "planets/")
            };
        }

        // An EarthView with the clock standing still at t0, the clouds, the night sky and the eclipse
        // off: { view, scheduler, window }.
        function create(props, parentItem) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            const parent = parentItem ? parentItem : root;
            const view = createTemporaryObject(component, parent, Object.assign({
                width: parent.width, height: parent.height, motion: "fixed", timeScale: 0, clockStart: testCase.t0,
                cloudMode: "off", nightSky: false, solarEclipse: false
            }, props));
            verify(view, "EarthView could not be instantiated");
            const scheduler = findChild(view, "redrawScheduler");
            verify(scheduler);
            return { view: view, scheduler: scheduler, window: view.Window.window };
        }

        // Waits until the view shows its body and the switch is over.
        function waitReady(r, body) {
            tryVerify(() => r.view.ready && r.view.shownBody === body && !r.view.bodySwitchPending, 15000,
                "the view did not show " + body);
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

        readonly property var earthImages: ["dayMapImage", "nightMapImage", "normalSpecularImage", "cloudMapImageA", "cloudMapImageB"]
        readonly property var bodyImages: ["bodyMapImage", "ringMapImage"]

        function held(r, names) {
            return names.filter(name => findChild(r.view, name).source.toString() !== "");
        }

        function inBand(count, expected) {
            return count >= expected * (1 - bandLow) - 1 && count <= expected * (1 + bandHigh) + 1;
        }

        // --- The switch -------------------------------------------------------------------

        // earth → moon → saturn → mars → earth: each a cut with one update for the switch and at most
        // one per loaded map, the frames of those updates, nothing afterwards.
        function test_switchSequence() {
            const r = create(mapSet(0));
            frameWatch.target = r.window;
            waitReady(r, "earth");
            drainFrames(r.window);
            flyingSpy.target = r.scheduler;
            const maps = { moon: 1, saturn: 2, mars: 1, earth: 3 };
            for (const body of ["moon", "saturn", "mars", "earth"]) {
                flyingSpy.clear();
                const flightMs = r.view.flightDurationMs;
                const updates = r.scheduler.updateCount;
                framesSeen = 0;
                diag = "";
                updateWatch.target = r.scheduler;
                r.view.body = body;
                waitReady(r, body);
                // The frames of the updates made so far are delivered once a requested frame is.
                const delta = r.scheduler.updateCount - updates;
                wait(200);
                const framesBeforeDrain = framesSeen;
                drainFrames(r.window);
                console.log("bodies: switch to " + body + ": " + delta + " updates, " + framesBeforeDrain + " frames " + diag);
                verify(delta >= 1 && delta <= 1 + maps[body], body + ": " + delta + " updates for " + maps[body] + " maps");
                // One frame per update, and at most one more: the frame Qt Quick's texture provider
                // requests once a newly loaded map has been uploaded for the item that samples it.
                verify(framesBeforeDrain >= 1 && framesBeforeDrain <= delta + 1, body + ": " + framesBeforeDrain + " frames for " + delta
                    + " updates");
                compare(flyingSpy.count, 0, body + ": no flight");
                verify(!r.view.flying);
                compare(r.view.flightDurationMs, flightMs, body + ": no new flight");
                // Nothing afterwards.
                const after = r.scheduler.updateCount;
                framesSeen = 0;
                wait(1000);
                compare(r.scheduler.updateCount, after, body + ": no update afterwards");
                compare(framesSeen, 0, body + ": no frame afterwards");
                // Only the shown body's maps hold a source.
                if (body === "earth") {
                    compare(held(r, bodyImages).length, 0, "no body map with the Earth");
                    compare(held(r, ["dayMapImage", "nightMapImage", "normalSpecularImage"]).length, 3);
                } else {
                    compare(held(r, earthImages).length, 0, body + ": no Earth map");
                    compare(held(r, bodyImages).join(","), body === "saturn" ? "bodyMapImage,ringMapImage" : "bodyMapImage");
                    compare(findChild(r.view, "bodyMapImage").source.toString(), mapSet(0).bodyMapBase + BodyLook.bodyLook(body).map);
                }
            }
            frameWatch.target = null;
        }

        // --- Release order ----------------------------------------------------------------

        function test_releaseOrder_data() {
            return [
                { tag: "earth-to-mars", from: "earth", to: "mars", set: 1, warm: false },
                { tag: "mars-to-earth", from: "mars", to: "earth", set: 2, warm: false },
                { tag: "earth-to-mars-warm", from: "earth", to: "mars", set: 3, warm: true },
                { tag: "mars-to-earth-warm", from: "mars", to: "earth", set: 4, warm: true }
            ];
        }

        // One timeline of every map image's source and status changes and the window's synchronised
        // and swapped frames (connected before the view's own connection): every old map source is
        // cleared, then a frame is synchronised and swapped, then the first new map source is set,
        // and at no event an old and a new map hold a source at once. Warm: a second view in the same
        // window still shows the Earth with the same maps, so they stay in the pixmap cache.
        function test_releaseOrder(data) {
            const maps = mapSet(data.set);
            let other = null;
            if (data.warm) {
                other = create(Object.assign({ cloudMode: "bundled" }, maps));
                waitReady(other, "earth");
            }
            const r = create(Object.assign({ body: data.from, cloudMode: "bundled" }, maps));
            waitReady(r, data.from);
            drainFrames(r.window);
            const names = earthImages.concat(bodyImages);
            const oldNames = data.from === "earth" ? earthImages : bodyImages;
            const newNames = data.from === "earth" ? bodyImages : earthImages;
            const state = {};
            const log = [];
            const handlers = [];
            timeline = log;
            timelineWatch.target = r.window;
            for (const name of names) {
                const image = findChild(r.view, name);
                state[name] = image.source.toString() !== "";
                const onSource = () => log.push({ kind: "source", name: name, has: image.source.toString() !== "" });
                const onStatus = () => log.push({ kind: "status", name: name, status: image.status });
                image.sourceChanged.connect(onSource);
                image.statusChanged.connect(onStatus);
                handlers.push({ image: image, onSource: onSource, onStatus: onStatus });
            }
            verify(oldNames.some(name => state[name]), "an old map holds a source before the switch");
            if (data.from === "earth")
                verify(state.cloudMapImageA || state.cloudMapImageB, "a cloud map is held before the switch");

            r.view.body = data.to;
            waitReady(r, data.to);
            if (data.to === "earth")
                tryVerify(() => findChild(r.view, "cloudLayer").cloudsOn, 10000, "the cloud map is shown again");
            timelineWatch.target = null;
            timeline = null;
            for (const h of handlers) {
                h.image.sourceChanged.disconnect(h.onSource);
                h.image.statusChanged.disconnect(h.onStatus);
            }

            let lastOldClear = -1, firstNewSet = -1, both = -1;
            for (let i = 0; i < log.length; ++i) {
                const e = log[i];
                if (e.kind !== "source")
                    continue;
                state[e.name] = e.has;
                const anyOld = oldNames.some(name => state[name]), anyNew = newNames.some(name => state[name]);
                if (!e.has && oldNames.indexOf(e.name) >= 0 && !anyOld && lastOldClear < 0)
                    lastOldClear = i;
                if (e.has && newNames.indexOf(e.name) >= 0 && firstNewSet < 0)
                    firstNewSet = i;
                if (anyOld && anyNew && both < 0)
                    both = i;
            }
            const syncAfter = log.findIndex((e, i) => i > lastOldClear && e.kind === "sync");
            const swapAfter = log.findIndex((e, i) => i > syncAfter && e.kind === "swap");
            console.log("bodies: " + data.tag + ": " + log.map(e => e.kind === "source" ? e.name + (e.has ? "+" : "-")
                : e.kind === "status" ? e.name + ":" + e.status : e.kind).join(" "));
            verify(lastOldClear >= 0, "every old map source was cleared");
            verify(firstNewSet > lastOldClear, "the first new map source after the last old one was cleared");
            verify(syncAfter > lastOldClear && syncAfter < firstNewSet, "a frame was synchronised in between");
            verify(swapAfter > syncAfter && swapAfter < firstNewSet, "and swapped in between");
            compare(both, -1, "an old and a new map held a source at once");
            verify(newNames.some(name => state[name]), "a new map holds a source after the switch");
            if (other)
                verify(other.view.ready && other.view.shownBody === "earth", "the second view still shows the Earth");
        }

        // --- Pause ------------------------------------------------------------------------

        // A body change while paused: no update, no frame, the sources unchanged; the resume makes
        // the switch.
        function test_pausedSwitch() {
            const r = create(mapSet(5));
            frameWatch.target = r.window;
            waitReady(r, "earth");
            drainFrames(r.window);
            r.view.pauseRequested = true;
            verify(r.view.paused);
            wait(300);
            const updates = r.scheduler.updateCount;
            const sources = held(r, earthImages.concat(bodyImages)).join(",");
            framesSeen = 0;
            r.view.body = "jupiter";
            wait(1000);
            compare(r.scheduler.updateCount, updates, "no update while paused");
            compare(framesSeen, 0, "no frame while paused");
            compare(held(r, earthImages.concat(bodyImages)).join(","), sources, "the sources unchanged");
            compare(r.view.shownBody, "earth");
            r.view.pauseRequested = false;
            waitReady(r, "jupiter");
            compare(held(r, earthImages).length, 0);
            frameWatch.target = null;
        }

        // --- Rates ------------------------------------------------------------------------

        function test_rate_data() {
            return [
                { tag: "jupiter-sun-3840x2160", body: "jupiter", motion: "sun", w: 3840, h: 2160, set: 6 },
                { tag: "jupiter-sun-2160x3840", body: "jupiter", motion: "sun", w: 2160, h: 3840, set: 6 },
                { tag: "mars-fixed-3840x2160", body: "mars", motion: "fixed", w: 3840, h: 2160, set: 6 },
                { tag: "earth-sun-3840x2160", body: "earth", motion: "sun", w: 3840, h: 2160, set: 6 }
            ];
        }

        // The time warp makes the computed interval about 100 ms; the frame count over 2 s lies in the
        // band of tests/pacing/tst_pacing.qml.
        function test_rate(data) {
            const zoom = Camera.VIEWS.wholeEarth.zoom * BodyLook.fit(data.body);
            const rule = (timeScale, extra) => Pacing.redrawIntervalMs(Object.assign({
                motion: data.motion, speed: Pacing.DEFAULT_ORBIT_SPEED, zoom: zoom, pitch: 0, pixelWidth: data.w, pixelHeight: data.h,
                maxFps: Pacing.DEFAULT_MAX_FPS, maxIntervalMs: Pacing.DEFAULT_MAX_INTERVAL_MS, timeScale: timeScale
            }, extra));
            const bodyArgs = data.body === "earth" ? {} : { body: data.body, timeMs: t0 };
            const timeScale = rule(1, bodyArgs) / targetInterval;
            compare(Math.round(rule(timeScale, bodyArgs)), targetInterval);
            const r = create(Object.assign({ body: data.body, motion: data.motion, timeScale: timeScale, pixelWidth: data.w,
                pixelHeight: data.h }, mapSet(data.set)));
            waitReady(r, data.body);
            drainFrames(r.window);
            // The interval the scheduler computed for its last instant, against the rule then.
            const expected = rule(timeScale, data.body === "earth" ? {} : { body: data.body, timeMs: r.scheduler.timeMs });
            verify(Math.abs(r.scheduler.intervalMs - expected) < 1e-6 * expected, "interval " + r.scheduler.intervalMs + ", rule " + expected);
            verify(Math.abs(r.scheduler.intervalMs - targetInterval) < 2, "about 100 ms: " + r.scheduler.intervalMs);
            if (data.body === "earth")
                compare(rule(timeScale, {}), Pacing.redrawIntervalMs({ motion: "sun", speed: Pacing.DEFAULT_ORBIT_SPEED, zoom: zoom, pitch: 0,
                    pixelWidth: data.w, pixelHeight: data.h, maxFps: 30, maxIntervalMs: 60000, timeScale: timeScale }));
            frameSpy.target = r.window;
            frameSpy.clear();
            wait(period);
            const count = frameSpy.count;
            const expectedCount = period / targetInterval;
            console.log("bodies: rate " + data.tag + ": " + count + " frames in " + period + " ms, expected " + expectedCount
                + " (time scale " + timeScale.toFixed(1) + ")");
            verify(inBand(count, expectedCount), data.tag + ": " + count + " frames, expected " + expectedCount);
        }

        // --- Earth-only parts --------------------------------------------------------------

        // With the night sky on, the Earth's view has its Moon and planets; another body's has none.
        function test_skyBodiesOff() {
            const r = create(Object.assign({ nightSky: true }, mapSet(7)));
            waitReady(r, "earth");
            tryVerify(() => findChild(r.view, "nightSky") !== null && findChild(r.view, "skyBodies") !== null, 10000,
                "the Earth's night sky has its Moon and planets");
            r.view.body = "mars";
            waitReady(r, "mars");
            tryVerify(() => findChild(r.view, "skyBodies") === null, 5000, "no Moon and planets in the sky of Mars");
            verify(findChild(r.view, "nightSky") !== null, "the stars stay");
            compare(r.view.lunarShadow, null);
        }

        // During the total solar eclipse of 2024-04-08 (greatest at 18:17 UTC), Mars's interval is the
        // body rule's: no eclipse term. The Earth's Close-up over the shadow at the same instant has it.
        function test_noEclipseTerm() {
            const t = Date.UTC(2024, 3, 8, 18, 17, 0);
            const common = { clockStart: t, timeScale: 1, solarEclipse: true, view: "closeUp", pixelWidth: 3840, pixelHeight: 2160 };
            const mars = create(Object.assign({ body: "mars" }, common, mapSet(8)));
            waitReady(mars, "mars");
            mars.view.boost(0);
            const marsUpdates = mars.scheduler.updateCount;
            tryVerify(() => mars.scheduler.updateCount > marsUpdates, 5000);
            const rule = (body, timeMs) => Pacing.redrawIntervalMs(Object.assign({ motion: "fixed", speed: Pacing.DEFAULT_ORBIT_SPEED,
                zoom: Camera.VIEWS.closeUp.zoom, pitch: Camera.VIEWS.closeUp.pitch, pixelWidth: 3840, pixelHeight: 2160,
                maxFps: Pacing.DEFAULT_MAX_FPS, maxIntervalMs: Pacing.DEFAULT_MAX_INTERVAL_MS, timeScale: 1 },
                body === "earth" ? {} : { body: body, timeMs: timeMs }));
            const expected = rule("mars", mars.scheduler.timeMs);
            verify(Math.abs(mars.scheduler.intervalMs - expected) < 1e-6 * expected,
                "Mars: interval " + mars.scheduler.intervalMs + ", body rule " + expected);
            const earth = create(Object.assign({ lat: 10, lon: -104 }, common, mapSet(9)));
            waitReady(earth, "earth");
            const globe = rule("earth");
            console.log("bodies: eclipse instant: Mars " + mars.scheduler.intervalMs.toFixed(1) + " ms (rule " + expected.toFixed(1)
                + "), Earth " + earth.scheduler.intervalMs.toFixed(1) + " ms (globe rule " + globe.toFixed(1) + ")");
            verify(earth.scheduler.intervalMs < globe, "the Earth's view has the eclipse term");
        }
    }
}
