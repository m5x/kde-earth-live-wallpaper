// SPDX-License-Identifier: MIT
// Headless pacing tests of the space station's marker (EarthView.iss, IssLayer.qml, the scheduler's
// issOrbit; pacing.mjs issMarkerIntervalMs) under Mesa llvmpipe on Xvfb (tools/pacing-test.sh). While the
// marker is shown the picture is redrawn when it has moved 4 logical pixels, never slower than without it;
// while it is hidden only its appearance shortens the wait (docs/decisions.md "ISS", docs/pacing.md "The
// ISS marker's term"). Cases:
// - rates at a simulated 3840×2160 and 2160×3840 with a sped-up clock, from 30 simulated seconds before
//   the station enters: every update arms the timer with the rule's interval at its instant, they are
//   no more than those of the rule stepped through the window, a frame for each; clearly shorter intervals
//   than without the station where it is in view, and the globe's in Horizon landscape, where it never is.
//   Without the station the same window has the globe's intervals. A machine too busy to run the GUI thread
//   in time makes the updates late and fewer, so no lowest count is compared;
// - the start of a lock screen, with the info line's minute ticks, the bundled clouds and the package's maps: until the
//   globe and the marker are shown at most one update for each of seven causes, then only those of the timer; an orbit that
//   arrives after the globe costs one update and one frame;
// - Earth & Moon: the interval is the marker's over the view's own;
// - two device pixels per logical pixel: twice the step;
// - the station off: the globe's rule and no evaluation;
// - a frozen clock: one update and one frame for each new element set and each switch of iss and issPath;
// - paused with the marker in view: nothing for 2 s and for changed inputs, one update on resume;
// - Mars and the Sun: no layer, no evaluation, the body's own rule;
// - an update of the layer keeps the marker shown or hidden, and the interval with the station is never
//   longer than without it; what both cost in this engine is only logged;
// - no orbit and no cloud map was requested.
// The elements come from tests/node/fixtures/iss-reference.mjs through issElementsOverride, and issUrl is a
// closed loopback port. Every counted or zero-frame window starts after drainFrames (docs/pacing.md
// "Tests"). The night sky, the clouds, the eclipse, the auroras and the live Sun image are off.
import QtQuick
import QtQuick.Window
import QtTest
import "../../build/package/contents/ui/pacing.mjs" as Pacing
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/earthmoon.mjs" as EarthMoon
import "../../build/package/contents/ui/clouds.mjs" as Clouds
import "../../build/package/contents/ui/iss.mjs" as Iss
import "../../build/package/contents/ui/sgp4.mjs" as Sgp4
import "../../build/package/contents/ui/issorbit.mjs" as OrbitAgent
import "../node/fixtures/iss-reference.mjs" as Reference

Item {
    id: root

    width: 192
    height: 192

    TestCase {
        id: testCase

        name: "IssMarkerPacing"
        when: windowShown

        readonly property var place: ({ lat: 50.09, lon: 14.40 })
        readonly property var landscape4k: ({ name: "3840x2160", w: 3840, h: 2160, iw: 192, ih: 108 })
        readonly property var portrait4k: ({ name: "2160x3840", w: 2160, h: 3840, iw: 108, ih: 192 })
        readonly property var elements: Reference.ELEMENT_SETS.find(s => s.source === "celestrak-1.raw").elements
        // An older set of the same week.
        readonly property var otherElements: Reference.ELEMENT_SETS[0].elements
        readonly property var orbit: Sgp4.initOrbit(elements)
        // The marker in view of Whole Earth, and hidden behind the globe.
        readonly property real shownAt: Date.UTC(2026, 11, 23, 9, 46)
        readonly property real hiddenAt: Date.UTC(2026, 11, 23, 10, 20)

        // Frames swapped, counted by a Connections connected before any view's.
        property int framesSeen: 0

        Connections {
            id: frameWatch
            target: null
            function onFrameSwapped() {
                testCase.framesSeen += 1;
            }
        }

        // The updates of the scheduler under test, recorded in each one's frameRequested: the instant of the
        // update before it and the interval and wait that one armed.
        property var records: []
        property real armedAt: NaN

        Connections {
            id: recorder
            target: null
            function onFrameRequested() {
                const scheduler = recorder.target;
                testCase.records.push({ armedAt: testCase.armedAt, intervalMs: scheduler.intervalMs, waitMs: scheduler.timerIntervalMs });
                testCase.armedAt = scheduler.timeMs;
            }
        }

        function initTestCase() {
            frameWatch.target = root.Window.window;
            verify(frameWatch.target, "the test window");
        }

        function init() {
            failOnWarning(/./);
        }

        function cleanupTestCase() {
            compare(JSON.stringify(OrbitAgent.sharedAgent.requestLog), "[]", "an orbit was requested");
            compare(JSON.stringify(Clouds.sharedHub.requestLog), "[]", "live-cloud requests were made");
        }

        // --- Helpers ------------------------------------------------------------------

        function fixture(name) {
            return Qt.resolvedUrl("../../build/pacing/fixtures/" + name).toString();
        }

        // An EarthView over the place, motion "fixed", the station on, the clock standing still, at the
        // simulated size: { view, scheduler, window }.
        function make(res, props) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            const view = createTemporaryObject(component, root, Object.assign({
                width: res.iw, height: res.ih, pixelWidth: res.w, pixelHeight: res.h,
                cloudMode: "off", nightSky: false, solarEclipse: false, sunLiveImage: false, auroras: false,
                dayMap: fixture("grey.png"), nightMap: fixture("night-black.png"), normalSpecularMap: fixture("flat.png"),
                skyMoonMap: fixture("moon-view-rate.jpg"),
                lat: place.lat, lon: place.lon, motion: "fixed", timeScale: 0, clockStart: shownAt,
                iss: true, issUrl: "http://127.0.0.1:9/iss-off", issElementsOverride: elements
            }, props || {}));
            verify(view, "EarthView could not be instantiated");
            const r = { view: view, scheduler: findChild(view, "redrawScheduler"), window: view.Window.window };
            compare(r.window, frameWatch.target, "the view is in the test window");
            return r;
        }

        // The view of make() once the globe and the station's layer are shown and nothing is left to be drawn.
        function create(res, props) {
            const r = make(res, props);
            tryVerify(() => r.view.ready && (r.view.view !== "earthMoon" || findChild(r.view, "viewMoon").visible), 30000, "the globe is not shown");
            if (r.view.iss)
                tryVerify(() => stationLayer(r) !== null, 5000, "the station's layer");
            drainFrames(r.window);
            return r;
        }

        function stationLayer(r) {
            return findChild(r.view, "issLayer");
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

        function cameraAt(viewId, res) {
            if (viewId === "earthMoon")
                return t => EarthMoon.earthMoonParams(t, res.w, res.h);
            const camera = Object.assign({}, Camera.VIEWS[viewId], place);
            return t => camera;
        }

        // The interval without the station: the globe's (pacing.mjs redrawIntervalMs), or Earth & Moon's.
        function baseRule(viewId, res, t, timeScale) {
            const limits = { pixelWidth: res.w, pixelHeight: res.h, maxFps: Pacing.DEFAULT_MAX_FPS,
                maxIntervalMs: Pacing.DEFAULT_MAX_INTERVAL_MS, timeScale: timeScale };
            if (viewId === "earthMoon") {
                const at = cameraAt(viewId, res);
                return Pacing.earthMoonIntervalMs(Object.assign({ timeMs: t, camera: at(t), cameraLater: at(t + Pacing.EARTH_MOON_PACING.stepMs) }, limits));
            }
            return Pacing.redrawIntervalMs(Object.assign({ motion: "fixed", speed: Pacing.DEFAULT_ORBIT_SPEED, zoom: Camera.VIEWS[viewId].zoom,
                pitch: Camera.VIEWS[viewId].pitch }, limits));
        }

        // The interval with the station's marker.
        function rule(viewId, res, t, timeScale, pixelScale) {
            return Pacing.issMarkerIntervalMs({ orbit: orbit, timeMs: t, cameraAt: cameraAt(viewId, res), pixelWidth: res.w, pixelHeight: res.h,
                pixelScale: pixelScale === undefined ? 1 : pixelScale, baseMs: baseRule(viewId, res, t, timeScale), maxFps: Pacing.DEFAULT_MAX_FPS,
                timeScale: timeScale });
        }

        function checkInterval(r, expected, label) {
            verify(Math.abs(r.scheduler.intervalMs / expected - 1) < 1e-9, label + ": interval " + r.scheduler.intervalMs + ", rule " + expected);
        }

        // The updates of the rule stepped from t0 over realMs, the one at t0 not counted.
        function steps(intervalAt, t0, timeScale, realMs) {
            let n = 0;
            for (let at = intervalAt(t0); at <= realMs; at += intervalAt(t0 + at * timeScale))
                ++n;
            return n;
        }

        // --- Rates ------------------------------------------------------------------------------

        // after: where the search for the station's entry starts; warp: simulated seconds a second;
        // seconds: the simulated length of the window from 30 s before the entry; more: how many times the
        // globe's interval the marker's is shortened by at least, on average over the updates.
        function test_rate_data() {
            const rows = [];
            for (const res of [landscape4k, portrait4k]) {
                rows.push({ tag: "wholeEarth/" + res.name, view: "wholeEarth", res: res, after: Date.UTC(2026, 11, 23, 9, 36), warp: 40, seconds: 320, more: 1.6 });
                rows.push({ tag: "closeUp/" + res.name, view: "closeUp", res: res, after: Date.UTC(2026, 11, 22, 14, 54), warp: 20, seconds: 120, more: 1.4 });
                rows.push({ tag: "horizon/" + res.name, view: "horizon", res: res, after: Date.UTC(2026, 11, 23, 4, 54), warp: 8, seconds: 64,
                    entry: Date.UTC(2026, 11, 23, 4, 54, 32), more: res === portrait4k ? 1.4 : 0 });
            }
            return rows;
        }

        function test_rate(data) {
            const at = cameraAt(data.view, data.res), shown = t => Iss.markerAt(orbit, t, at(t), data.res.w, data.res.h, 1).shown;
            // The first entry after a time out of view, to a second; in Horizon landscape there is none.
            let entry = data.after;
            while (shown(entry))
                entry += 1000;
            while (!shown(entry) && entry < data.after + 2 * 3600000)
                entry += 1000;
            if (data.more > 0)
                verify(shown(entry) && !shown(entry - 30000), "the station enters");
            else
                entry = data.entry;
            const start = entry - 30000, realMs = data.seconds * 1000 / data.warp;
            const shorter = {};
            for (const on of data.view === "wholeEarth" ? [true, false] : [true]) {
                const intervalAt = t => on ? rule(data.view, data.res, t, data.warp) : baseRule(data.view, data.res, t, data.warp);
                const r = create(data.res, { view: data.view, iss: on, clockStart: start });
                r.view.timeScale = data.warp;
                drainFrames(r.window);
                const updates = r.scheduler.updateCount, terms = r.scheduler.issTermCount, from = Date.now(), t0 = r.scheduler.timeMs;
                framesSeen = 0;
                records = [];
                armedAt = t0;
                recorder.target = r.scheduler;
                wait(realMs);
                const made = records.length;
                tryVerify(() => records.length > made, 30000, "the updates go on");
                recorder.target = null;
                const elapsed = Date.now() - from, counted = r.scheduler.updateCount - updates, frames = framesSeen;
                const evaluated = r.scheduler.issTermCount - terms, waits = records.map(u => u.waitMs);
                const allowed = steps(intervalAt, t0, data.warp, elapsed);
                const globeAt = t => baseRule(data.view, data.res, t, data.warp);
                // How many times the globe's interval is as long as the updates' own, on average over them. When
                // no update is late it is the ratio of the updates to those without the station in the same time.
                const sum = values => values.reduce((a, b) => a + b, 0);
                shorter[on] = sum(records.map(u => globeAt(u.armedAt))) / sum(records.map(u => u.intervalMs));
                console.log("iss rate " + data.tag + (on ? " on" : " off") + ", from " + new Date(t0).toISOString() + " for " + (elapsed * data.warp / 1000).toFixed(0)
                    + " s at " + data.warp + "×: updates " + counted + ", rule " + allowed + ", without the station " + steps(globeAt, t0, data.warp, elapsed)
                    + ", frames " + frames + "; intervals " + shorter[on].toFixed(2) + " times shorter than without the station, armed waits "
                    + Math.min(...waits) + " to " + Math.max(...waits) + " ms; a real minute: " + (counted * 60000 / elapsed / data.warp).toFixed(1));
                records.forEach((u, i) => {
                    const label = "update " + (i + 1) + " at " + new Date(u.armedAt).toISOString() + ": ", expected = intervalAt(u.armedAt);
                    verify(Math.abs(u.intervalMs / expected - 1) < 1e-9, label + "interval " + u.intervalMs + ", rule " + expected);
                    verify(u.waitMs <= Math.ceil(u.intervalMs) && u.waitMs >= Math.floor(u.intervalMs / 2),
                        label + "timer armed with " + u.waitMs + ", interval " + u.intervalMs);
                    if (on && data.more === 0)
                        compare(expected, globeAt(u.armedAt), label + "the globe's interval");
                });
                compare(counted, records.length, "every update requests one frame");
                verify(counted - allowed <= Math.max(3, 0.08 * allowed), "updates " + counted + ", rule " + allowed);
                verify(Math.abs(frames - counted) <= 2, "frames " + frames + ", updates " + counted);
                compare(evaluated, on ? counted : 0, "one evaluation an update");
                if (on && data.more > 0)
                    verify(shorter[on] > data.more, "clearly shorter intervals than without the station: " + shorter[on] + " times");
                r.view.destroy();
            }
            if (shorter[false] !== undefined)
                verify(shorter[true] > data.more * shorter[false], "with the station " + shorter[true] + ", without " + shorter[false]);
        }

        // --- The start ----------------------------------------------------------------------------

        // The start of a lock screen with the package's own maps: the inputs of the info line, the bundled clouds.
        function startProps(more) {
            const map = name => Qt.resolvedUrl("../../build/package/contents/textures/" + name).toString();
            return Object.assign({ minuteTicks: true, cloudMode: "bundled", dayMap: map("day.ktx"), nightMap: map("night-linear.ktx"),
                normalSpecularMap: map("relief-water.ktx") }, more);
        }

        // In real time with the marker in view. An update that comes before the timer armed by the one before it can have
        // fired was posted. Until the globe and the station are shown there is at most one for each cause; after that there
        // is none, and every update is the timer's. A busy machine only makes the updates later.
        function test_start() {
            const causes = ["the scheduler's first", "the inputs set while the view is built", "day map", "night map", "relief", "clouds", "orbit"];
            let last = Date.now();
            const r = make(landscape4k, startProps({ timeScale: 1 })), seen = [];
            const posted = () => seen.filter(u => u.gapMs < 0.9 * u.waitMs).length;
            r.scheduler.frameRequested.connect(() => {
                const real = Date.now();
                // Before this update arms the timer: the wait of the one before.
                seen.push({ gapMs: real - last, waitMs: r.scheduler.timerIntervalMs });
                last = real;
            });
            const first = r.scheduler.updateCount;
            tryVerify(() => r.view.ready && stationLayer(r) !== null && findChild(r.view, "issMarker").visible, 30000, "the globe and the marker");
            // A request of the same turn of the event loop is served by now.
            wait(0);
            const shown = seen.length, start = first + posted();
            tryVerify(() => seen.length >= shown + 2, 60000, "two updates of the timer");
            console.log("iss start: " + start + " updates until the globe and the marker are shown, then after "
                + seen.slice(shown).map(u => u.gapMs + " ms (armed " + u.waitMs + ")").join(", "));
            compare(first, 1, "updates while the view is built");
            verify(start <= causes.length, start + " updates for " + causes.length + " causes: " + causes.join(", "));
            compare(first + posted(), start, "updates posted after the start");
            compare(r.scheduler.updateCount, first + seen.length, "every update requests one frame");
        }

        // The same start without an orbit, the clock standing still, so that no timer is due: the orbit that arrives once
        // the globe is shown costs one update and one frame.
        function test_startOrbitLater() {
            const r = make(landscape4k, startProps({ issElementsOverride: ({ n: 1 }) }));
            tryVerify(() => r.view.ready, 30000, "the globe is not shown");
            wait(300);
            compare(stationLayer(r), null, "no station yet");
            checkOne(r, "the orbit arrives", () => { r.view.issElementsOverride = elements; });
            verify(stationLayer(r) !== null && findChild(r.view, "issMarker").visible, "the marker is shown");
        }

        function test_earthMoon_data() {
            return [{ tag: landscape4k.name, res: landscape4k }, { tag: portrait4k.name, res: portrait4k }];
        }

        // The marker's term over the view's own interval, with the marker in view and hidden.
        function test_earthMoon(data) {
            const at = cameraAt("earthMoon", data.res), warp = 20, seen = {};
            const r = create(data.res, { view: "earthMoon" });
            r.view.timeScale = warp;
            for (const shown of [true, false]) {
                let t = shownAt;
                while (Iss.markerAt(orbit, t, at(t), data.res.w, data.res.h, 1).shown !== shown)
                    t += 60000;
                r.view.clockStart = t + 60000;
                tryVerify(() => r.scheduler.timeMs >= t + 60000, 5000, "the clock is set");
                checkInterval(r, rule("earthMoon", data.res, r.scheduler.timeMs, warp), shown ? "shown" : "hidden");
                compare(r.scheduler.issPxPerSec > 0, shown);
                const base = baseRule("earthMoon", data.res, r.scheduler.timeMs, warp);
                console.log("iss earthMoon " + data.tag + (shown ? " shown" : " hidden") + ": interval " + r.scheduler.intervalMs.toFixed(0) + " ms, without the station "
                    + base.toFixed(0) + " ms at " + warp + "×; " + r.scheduler.issPxPerSec.toFixed(2) + " px/s");
                verify(shown ? r.scheduler.intervalMs < 0.8 * base : r.scheduler.intervalMs <= base);
            }
        }

        // Two device pixels per logical pixel: the marker may move 8 device pixels.
        function test_pixelScale() {
            const r = create(landscape4k, { timeScale: 1 }), intervals = [];
            for (const scale of [1, 2]) {
                r.scheduler.issPixelScale = scale;
                const updates = r.scheduler.updateCount;
                r.view.boost(0);
                tryVerify(() => r.scheduler.updateCount > updates, 5000);
                checkInterval(r, rule("wholeEarth", landscape4k, r.scheduler.timeMs, 1, scale), "scale " + scale);
                intervals.push(r.scheduler.intervalMs);
            }
            verify(Math.abs(intervals[1] / intervals[0] - 2) < 0.01, "twice the step: " + intervals);
        }

        // --- Off ----------------------------------------------------------------------------------

        function test_off_data() {
            return [{ tag: "off", props: { iss: false } }, { tag: "wanted alone", props: { iss: false, issWanted: true } },
                { tag: "no elements", props: { iss: false, issElementsOverride: ({ n: 1 }) }, then: true }];
        }

        // Without a station to show: the globe's rule exactly, no layer and no evaluation.
        function test_off(data) {
            const r = create(landscape4k, Object.assign({ timeScale: 60 }, data.props));
            if (data.then)
                r.view.iss = true;
            wait(1000);
            compare(r.scheduler.intervalMs, baseRule("wholeEarth", landscape4k, r.scheduler.timeMs, 60));
            compare(r.scheduler.issTermCount, 0);
            compare(r.scheduler.issPxPerSec, 0);
            compare(stationLayer(r), null);
        }

        // --- Updates and frames ----------------------------------------------------------------------

        // Waits for the update after the count updates and for a frame since framesSeen was set to 0, however
        // long they take, then for quietMs, in which any further ones would come.
        function awaitUpdateAndFrame(r, updates, quietMs, label) {
            tryVerify(() => r.scheduler.updateCount > updates && framesSeen >= 1, 30000, label + ": no update or no frame");
            wait(quietMs);
        }

        // Runs change and checks that it costs exactly one update and one frame.
        function checkOne(r, label, change) {
            drainFrames(r.window);
            const updates = r.scheduler.updateCount;
            framesSeen = 0;
            change();
            awaitUpdateAndFrame(r, updates, 400, label);
            compare(r.scheduler.updateCount, updates + 1, label + ": updates");
            compare(framesSeen, 1, label + ": frames");
        }

        function test_oneUpdateEach() {
            const r = create(landscape4k);
            wait(300);
            checkOne(r, "an update with a frozen clock", () => r.view.boost(0));
            const before = findChild(r.view, "issMarker").x;
            checkOne(r, "new elements", () => { r.view.issElementsOverride = otherElements; });
            verify(findChild(r.view, "issMarker").x !== before, "the marker follows the new elements");
            checkOne(r, "the path off", () => { r.view.issPath = false; });
            verify(!findChild(r.view, "issPath").visible);
            checkOne(r, "the path on", () => { r.view.issPath = true; });
            verify(findChild(r.view, "issPath").visible);
            checkOne(r, "the station off", () => { r.view.iss = false; });
            compare(stationLayer(r), null);
            checkOne(r, "the station on", () => { r.view.iss = true; });
            verify(findChild(r.view, "issMarker").visible && findChild(r.view, "issPath").visible);
            drainFrames(r.window);
            const updates = r.scheduler.updateCount;
            framesSeen = 0;
            wait(1000);
            compare(r.scheduler.updateCount, updates, "no update without a change");
            compare(framesSeen, 0, "no frame without a change");
        }

        function test_paused_data() {
            return [{ tag: landscape4k.name, res: landscape4k }, { tag: portrait4k.name, res: portrait4k }];
        }

        // Paused with the marker in view and the clock running fast: nothing for 2 s, nothing for
        // changed inputs, then one update that shows them.
        function test_paused(data) {
            const r = create(data.res, { timeScale: 60 });
            verify(r.scheduler.issPxPerSec > 0, "the marker is in view");
            r.view.pauseRequested = true;
            verify(r.view.paused);
            wait(300);
            drainFrames(r.window);
            const updates = r.scheduler.updateCount, x = findChild(r.view, "issMarker").x;
            framesSeen = 0;
            wait(2000);
            const orbitItem = findChild(r.view, "issOrbit");
            verify(!r.scheduler.timerRunning && !r.scheduler.boosting && !orbitItem.checkTimerRunning && !orbitItem.requestTimerRunning, "a timer runs");
            for (const change of [() => { r.view.issElementsOverride = otherElements; }, () => { r.view.issPath = false; }, () => { r.view.iss = false; },
                () => { r.view.iss = true; }]) {
                change();
                wait(150);
            }
            compare(r.scheduler.updateCount, updates, "updates while paused");
            compare(framesSeen, 0, "frames while paused");
            compare(findChild(r.view, "issMarker").x, x);
            verify(findChild(r.view, "issPath").visible);

            r.view.timeScale = 0;
            wait(150);
            r.view.pauseRequested = false;
            awaitUpdateAndFrame(r, updates, 500, "resume");
            compare(r.scheduler.updateCount, updates + 1, "one update on resume");
            compare(framesSeen, 1, "one frame on resume");
            verify(!findChild(r.view, "issPath").visible, "the path as switched while paused");
            verify(r.view.issElements === otherElements, "the elements of the pause");
        }

        // --- Other bodies ------------------------------------------------------------------------------

        function test_otherBody_data() {
            return [{ tag: "mars", body: "mars" }, { tag: "sun", body: "sun" }];
        }

        function test_otherBody(data) {
            const r = create(landscape4k, { timeScale: 60 });
            verify(r.scheduler.issTermCount > 0, "evaluated on the Earth");
            r.view.body = data.body;
            tryVerify(() => r.view.shownBody === data.body && r.view.ready, 30000, data.body + " is shown");
            const terms = r.scheduler.issTermCount, updates = r.scheduler.updateCount;
            tryVerify(() => r.scheduler.updateCount > updates + 1, 30000, "redraws of " + data.body);
            const v = Camera.VIEWS.wholeEarth, size = { zoom: v.zoom, pitch: v.pitch, pixelWidth: landscape4k.w, pixelHeight: landscape4k.h };
            checkInterval(r, Pacing.redrawIntervalMs(Object.assign({ motion: "fixed", speed: Pacing.DEFAULT_ORBIT_SPEED, maxFps: Pacing.DEFAULT_MAX_FPS,
                maxIntervalMs: Pacing.DEFAULT_MAX_INTERVAL_MS, timeScale: 60, body: data.body, timeMs: r.scheduler.timeMs,
                featurePxPerSec: data.body === "sun" ? Pacing.sunGranulationPxPerSec(size) : 0 }, size)), "the rule of " + data.body);
            compare(r.scheduler.issTermCount, terms, "no evaluation");
            compare(r.scheduler.issPxPerSec, 0);
            compare(stationLayer(r), null, "no layer");
        }

        // --- Cost ------------------------------------------------------------------------------------------

        function test_cost_data() {
            const rows = [];
            for (const viewId of ["wholeEarth", "earthMoon"])
                for (const shown of [true, false])
                    rows.push({ tag: viewId + (shown ? "/shown" : "/hidden"), view: viewId, shown: shown });
            return rows;
        }

        // An update of the layer leaves the marker shown or hidden, and the station never lengthens the
        // interval. The times of an update and of the term (the interval with it less the interval without),
        // means of 200, are logged only: they vary with the machine's load, and the difference can be negative.
        function test_cost(data) {
            const r = create(landscape4k, { view: data.view, clockStart: data.shown ? shownAt : hiddenAt, timeScale: 1 });
            if (data.view === "earthMoon") {
                const at = cameraAt("earthMoon", landscape4k);
                let t = shownAt;
                while (Iss.markerAt(orbit, t, at(t), landscape4k.w, landscape4k.h, 1).shown !== data.shown)
                    t += 60000;
                r.view.clockStart = t + 60000;
                tryVerify(() => r.scheduler.timeMs >= t + 60000, 5000);
            }
            compare(findChild(r.view, "issMarker").visible, data.shown);
            const mean = f => {
                const from = Date.now();
                for (let i = 0; i < 200; ++i)
                    f();
                return (Date.now() - from) / 200;
            };
            const item = stationLayer(r), inputs = r.scheduler.inputs();
            const update = mean(() => item.update()), all = mean(() => r.scheduler.computeInterval(inputs)), others = mean(() => r.scheduler.intervalWithoutIss(inputs));
            console.log("iss cost " + data.tag + ": an update of the layer " + update.toFixed(2) + " ms, the term " + (all - others).toFixed(2)
                + " ms (the other terms " + others.toFixed(2) + " ms)");
            compare(findChild(r.view, "issMarker").visible, data.shown, "the marker after updates of the layer");
            const withIss = r.scheduler.computeInterval(inputs), without = r.scheduler.intervalWithoutIss(inputs);
            const intervals = "interval with the station " + withIss + " ms, without " + without + " ms";
            verify(isFinite(withIss) && withIss > 0, intervals);
            verify(isFinite(without) && without > 0, intervals);
            verify(withIss <= without, intervals);
        }
    }
}
