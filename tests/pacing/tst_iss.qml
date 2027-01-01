// SPDX-License-Identifier: MIT
// Headless pacing tests of the two ISS views, issChase and issAbove (EarthView.issView, IssModel.qml,
// IssLayer.qml, IssOrbit.qml, CloudLayer.qml), under Mesa llvmpipe on Xvfb (tools/pacing-test.sh). The
// camera flies with the space station: the ground moves all the time, and its fastest point in the frame
// sets the redraw interval by the one-pixel rule (docs/pacing.md "The ISS views"). Cases:
// - the rates in real time at a simulated 3840×2160 and 2160×3840, over the updates the rule makes in 10 s,
//   however long they take: every update arms the timer with the rule's interval, they come at most 5 %
//   faster than it, and the frames are at least updates − 2 and at most updates + new poses + 2;
// - the frame counter over a change from ISS Chase to Above the ISS within its period: the period starts again with the
//   update that shows Above the ISS, and the lines after it hold at most the updates a steady Above the ISS can make and a
//   frame more for each new pose; while an ISS view waits for an orbit, the period of the picture before it goes on;
// - when the ground's speed is evaluated: on entering, for a new size, a new orbit and after a minute of
//   clock time, and not between; "Maximum quality", the night sky, the Moon and a solar eclipse change
//   nothing;
// - the cut: into, out of and between the views, during a flight, to and from the Earth & Moon view and
//   with a camera entry changed in the same event-loop turn: the first update shows the target;
// - the place, the motion and the camera entries post no update, and apply after leaving;
// - paused: nothing for 2 s, and a view chosen meanwhile is shown by the resume's one update;
// - what is drawn: the model in both views, the path only in issAbove, never a marker or a label;
// - 60 changes between the ISS views and Earth views: the same pictures as at first;
// - the clouds: the 8192×4096 live map; one shown or loading on entering stays, also between the two views and back in
//   Close-up, with one request in all; from Whole Earth its map stays until the 8192×4096 one replaces it; never a moment
//   without clouds, and the model always comes with the entering update, also the one of a resume;
// - the orbit: the fallback orbit after a failure, after 2 s without an answer and with elements too old;
//   the picture before it stays meanwhile, black at start-up; a late answer changes to the live orbit
//   with one update; the wait starts again after a pause;
// - Mars and the Sun: the views act as Whole Earth; back on the Earth no frame shows it from the other
//   body's camera;
// - every orbit and cloud request went to 127.0.0.1.
// The orbit comes from issElementsOverride, from the loopback server (tests/clouds/server.mjs, started by
// tools/pacing-test.sh, its address in build/pacing/server.mjs) under a prefix of the case's own, or is
// asked for at a closed loopback port. Every counted or zero-frame window starts after drainFrames
// (docs/pacing.md "Tests"). The night sky, the eclipse, the auroras and the live Sun image are off where a
// case does not need them.
import QtQuick
import QtQuick.Window
import QtTest
import "../../build/package/contents/ui/pacing.mjs" as Pacing
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/clouds.mjs" as Clouds
import "../../build/package/contents/ui/earthmoon.mjs" as EarthMoon
import "../../build/package/contents/ui/iss.mjs" as Iss
import "../../build/package/contents/ui/issorbit.mjs" as OrbitAgent
import "../../build/package/contents/ui/sgp4.mjs" as Sgp4
import "../../build/pacing/server.mjs" as Server
import "../node/fixtures/iss-reference.mjs" as Reference

Item {
    id: root

    width: 192
    height: 192

    TestCase {
        id: testCase

        name: "IssViewsPacing"
        when: windowShown

        readonly property var elements: Reference.ELEMENT_SETS.find(s => s.source === "celestrak-1.raw").elements
        readonly property var orbit: Sgp4.initOrbit(elements)
        // The same station by an older set of the same week.
        readonly property var otherElements: Reference.ELEMENT_SETS[0].elements
        // The station in the Sun over a lit ground, and in the Earth's shadow over the night side.
        readonly property real t0: Date.UTC(2026, 11, 23, 5, 8)
        readonly property real night: Date.UTC(2026, 11, 23, 6, 12)
        readonly property real day: 86400000
        readonly property var place: ({ lat: 50.09, lon: 14.40 })
        readonly property var landscape: ({ name: "3840x2160", w: 3840, h: 2160, iw: 192, ih: 108 })
        readonly property var portrait: ({ name: "2160x3840", w: 2160, h: 3840, iw: 108, ih: 192 })
        readonly property var cameraKeys: ["lat", "lon", "zoom", "pitch", "heading", "tilt", "fov", "shiftX", "shiftY"]
        readonly property string orbitPath: "/NORAD/elements/gp.php?CATNR=25544&FORMAT=CSV"
        // A loopback port where nothing listens: a request there fails at once (status 0).
        readonly property string closedBase: "http://127.0.0.1:9/"
        // How long an ISS view waits for elements, real ms.
        readonly property int waitMs: 2000

        // Frames swapped, counted by a Connections connected before any view's.
        property int framesSeen: 0

        Connections {
            id: frameWatch
            target: null
            function onFrameSwapped() {
                testCase.framesSeen += 1;
            }
        }

        // What the view under test shows after each scheduler update (the view's own handler of the signal
        // is connected first).
        property var sampled: null
        property var samples: []

        Connections {
            id: sampler
            target: null
            function onFrameRequested() {
                const r = testCase.sampled, model = testCase.findChild(r.view, "issModel");
                testCase.samples.push({
                    t: r.scheduler.timeMs,
                    real: Date.now(),
                    camera: r.scheduler.camera,
                    flying: r.scheduler.flying,
                    issView: r.view.shownIssView,
                    live: r.view.issLive,
                    terms: r.scheduler.issViewTermCount,
                    // Of the update before this one.
                    intervalMs: r.scheduler.intervalMs,
                    waitMs: r.scheduler.timerIntervalMs,
                    model: model !== null,
                    cloudsOn: r.clouds.cloudsOn,
                    // The live map shown, 0 for none.
                    cloudId: r.clouds.shownPicture !== null ? r.clouds.shownPicture.id : 0
                });
            }
        }

        SignalSpy {
            id: flyingSpy
            signalName: "flyingChanged"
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
            sampler.target = null;
            flyingSpy.target = null;
        }

        function cleanupTestCase() {
            const orbits = OrbitAgent.sharedAgent.requestLog, clouds = Clouds.sharedHub.requestLog;
            verify(orbits.length > 0 && clouds.length > 0, "the cases with the server made requests");
            for (const e of orbits.concat(clouds))
                verify(e.url.indexOf("http://127.0.0.1:") === 0, "a request left the loopback interface: " + JSON.stringify(e));
        }

        // --- Helpers ------------------------------------------------------------------

        function fixture(name) {
            return Qt.resolvedUrl("../../build/pacing/fixtures/" + name).toString();
        }

        // An EarthView over Prague at a simulated 3840×2160 in the view issChase on the test's elements, its
        // clock standing still at t0, unless props say otherwise: { view, scheduler, clouds, globe, timer }.
        function create(props) {
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            const view = createTemporaryObject(component, root, Object.assign({
                view: "issChase", width: landscape.iw, height: landscape.ih, pixelWidth: landscape.w, pixelHeight: landscape.h,
                lat: place.lat, lon: place.lon, motion: "fixed", timeScale: 0, clockStart: t0,
                cloudMode: "off", liveCloudsBaseUrl: closedBase + "clouds/", nightSky: false, solarEclipse: false, auroras: false, sunLiveImage: false,
                dayMap: fixture("grey.png"), nightMap: fixture("night-black.png"), normalSpecularMap: fixture("flat.png"),
                bodyMapBase: fixture("set-0/planets/"), skyMoonMap: fixture("moon-view-rate.jpg"),
                issUrl: closedBase + "iss-off", issElementsOverride: elements
            }, props));
            verify(view, "EarthView could not be instantiated");
            const r = {
                view: view,
                scheduler: findChild(view, "redrawScheduler"),
                clouds: findChild(view, "cloudLayer"),
                globe: findChild(view, "earthEffect"),
                timer: findChild(view, "issWaitTimer")
            };
            verify(r.scheduler && r.clouds && r.globe && r.timer, "the view's parts");
            compare(view.Window.window, frameWatch.target, "the view is in the test window");
            return r;
        }

        // Waits until the globe is drawn, in an ISS view with the model, and nothing is left to be drawn.
        function settle(r) {
            tryVerify(() => r.view.ready, 30000, "the globe is not shown");
            tryVerify(() => r.view.shownIssView === r.view.issView, 30000, "the view chosen is not shown");
            if (r.view.issView !== "")
                tryVerify(() => model(r) !== null && model(r).shown, 30000, "the model is not shown");
            if (r.view.earthMoon)
                tryVerify(() => findChild(r.view, "viewMoon").visible, 30000, "the view's Moon is not drawn");
            tryVerify(() => !r.scheduler.flying, 30000, "the flight does not end");
            wait(150);
            drainFrames();
            return r;
        }

        function created(props) {
            return settle(create(props));
        }

        function model(r) {
            return findChild(r.view, "issModel");
        }

        // Requests one frame and waits until a frame synchronised after the request has been swapped
        // (tests/pacing/tst_maxquality.qml): every frame requested before is then delivered.
        function drainFrames() {
            const window = frameWatch.target;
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

        // Starts recording r's updates and frames, once every frame requested before is delivered.
        function record(r) {
            drainFrames();
            sampled = r;
            samples = [];
            sampler.target = r.scheduler;
            flyingSpy.target = r.scheduler;
            flyingSpy.clear();
            framesSeen = 0;
        }

        // The camera of an ISS view on an orbit at the instant.
        function issCamera(viewId, o, t, res) {
            const size = res === undefined ? landscape : res;
            return Iss.issViewParams(viewId, Iss.stationShown(o, t), size.w, size.h);
        }

        function presetCamera(viewId, changes) {
            return Object.assign({}, Camera.viewPreset(viewId), place, changes || {});
        }

        function compareCamera(actual, expected, label) {
            verify(actual !== null, label + ": no camera");
            for (const k of cameraKeys)
                verify(Math.abs(actual[k] - expected[k]) <= 1e-9 * Math.max(1, Math.abs(expected[k])),
                    label + ": " + k + " is " + actual[k] + ", not " + expected[k]);
        }

        // The rule's interval at the instant (pacing.mjs issViewIntervalMs).
        function ruleMs(viewId, o, t, res, timeScale) {
            return Pacing.issViewIntervalMs({ view: viewId, orbit: o, timeMs: t, pixelWidth: res.w, pixelHeight: res.h, maxFps: Pacing.DEFAULT_MAX_FPS,
                maxIntervalMs: Pacing.DEFAULT_MAX_INTERVAL_MS, timeScale: timeScale });
        }

        // --- The loopback server --------------------------------------------------------

        // A request to the server's own addresses; returns the text of the answer.
        function http(method, path, body) {
            const r = { done: false, status: 0, text: "" };
            const xhr = new XMLHttpRequest();
            xhr.onreadystatechange = function () {
                if (xhr.readyState === XMLHttpRequest.DONE) {
                    r.status = xhr.status;
                    r.text = xhr.responseText;
                    r.done = true;
                }
            };
            xhr.open(method, Server.BASE + path);
            if (body !== undefined)
                xhr.setRequestHeader("Content-Type", "application/json");
            xhr.send(body !== undefined ? JSON.stringify(body) : "");
            tryVerify(() => r.done, 5000, method + " " + path + " did not finish");
            compare(r.status, 200, method + " " + path + ": " + r.text);
            return r.text;
        }

        // Sets the prefix's behaviour; returns the whole behaviour now in force.
        function control(prefix, behaviour) {
            return JSON.parse(http("POST", "/_control/" + prefix, behaviour));
        }

        function serverLog(prefix) {
            return JSON.parse(http("GET", "/_log/" + prefix));
        }

        // The view's inputs for the elements served under the prefix, the station itself off.
        function served(prefix) {
            return { issElementsOverride: null, issUrl: Server.BASE + "/" + prefix + orbitPath, iss: false };
        }

        // Has the prefix serve the server's default elements with an epoch of the day before t0; returns them.
        function serveElements(prefix) {
            const text = control(prefix, {}).issText.replace(/\d{4}-\d\d-\d\dT[\d:.]+/, "2026-12-22T06:00:00.000000");
            control(prefix, { issText: text });
            const served = Sgp4.parseCsv(text);
            verify(served !== null, "usable: " + text);
            return served;
        }

        // --- The rates -----------------------------------------------------------------------

        function test_rate_data() {
            return [
                { tag: "issChase landscape", view: "issChase", res: landscape },
                { tag: "issChase portrait", view: "issChase", res: portrait },
                { tag: "issAbove landscape", view: "issAbove", res: landscape }
            ];
        }

        // Real time from t0, for the updates the rule makes in 10 s. They are followed however long they take: a
        // machine too busy to run the GUI thread in time makes them late, and a count over a fixed real time
        // would measure the machine. A sample is taken before its update computes the interval, so it holds the
        // interval and the wait of the update before it, and issViewTermCount rises in the sample after the
        // update that evaluated the ground's speed.
        function test_rate(data) {
            const r = created({ view: data.view, width: data.res.iw, height: data.res.ih, pixelWidth: data.res.w, pixelHeight: data.res.h });
            const count = Math.ceil(10000 / ruleMs(data.view, orbit, t0, data.res, 1));
            record(r);
            const updates = r.scheduler.updateCount, poses = model(r).poseCount;
            // The first update is that of the clock's start, which evaluates the interval.
            r.view.timeScale = 1;
            while (samples.length <= count) {
                const next = Math.min(samples.length + 20, count + 1);
                tryVerify(() => samples.length >= next, 30000, "the view did not make 20 updates");
            }
            sampler.target = null;
            const seen = r.scheduler.updateCount - updates, drawn = model(r).poseCount - poses, frames = framesSeen, run = samples.slice(1);
            const spanMs = run[run.length - 1].real - samples[0].real, waits = run.map(u => u.waitMs);
            const measured = 1000 * run.length / spanMs, start = ruleMs(data.view, orbit, samples[0].t, data.res, 1);
            console.log("iss view rate " + data.tag + ": rule " + (1000 / start).toFixed(2) + " updates a second, measured " + measured.toFixed(2) + " ("
                + seen + " updates in " + spanMs + " ms, " + frames + " frames, " + drawn + " new poses, armed waits " + Math.min(...waits) + " to "
                + Math.max(...waits) + " ms)");
            let rule = NaN;
            run.forEach((u, i) => {
                const at = "update " + (i + 1) + ": ";
                if (u.terms !== samples[i].terms)
                    rule = ruleMs(data.view, orbit, samples[i].t, data.res, 1);
                verify(Math.abs(u.intervalMs / rule - 1) < 1e-3, at + "interval " + u.intervalMs + ", rule " + rule);
                verify(u.waitMs <= Math.ceil(u.intervalMs) && u.waitMs >= Math.floor(u.intervalMs / 2),
                    at + "timer armed with " + u.waitMs + ", interval " + u.intervalMs);
            });
            compare(seen, samples.length, "every update requests one frame");
            verify(measured * start / 1000 - 1 <= 0.05, measured + " updates a second");
            verify(drawn >= 1, "the model's poses are renewed");
            verify(frames <= seen + drawn + 2 && frames >= seen - 2, frames + " frames for " + seen + " updates and " + drawn + " new poses");
        }

        // The counter's period starts again with the update that shows another view, and the frames counted before it are
        // in no line: the next line comes a full period after that update and holds the new view alone, as the line after
        // it does. The switch comes within a period, once ISS Chase has drawn five frames in it. One frame of ISS Chase
        // may have been requested before the switch and be swapped after it. No line is compared with a rate from below: a
        // busy machine makes fewer updates.
        function test_counterAcrossViews() {
            const periodMs = 4000, r = created({ timeScale: 1, debugLogPeriodMs: periodMs });
            const logTimer = Array.from(r.scheduler.resources).find(o => o.repeat === true && o.interval === periodMs);
            verify(logTimer, "the counter's timer");
            const now = () => ({ real: Date.now(), frames: framesSeen, updates: r.scheduler.updateCount, poses: model(r).poseCount });
            const lines = [];
            let from = now(), chase = -1, before = -1;
            // Runs after the scheduler's own handler, which has written the line.
            const onLine = () => {
                const to = now(), realMs = to.real - from.real, ms = Math.max(periodMs, realMs);
                lines.push({ realMs: realMs, ms: ms, counted: r.scheduler.framesPerMinute * ms / 60000, frames: to.frames - from.frames,
                    updates: to.updates - from.updates, poses: to.poses - from.poses });
                from = to;
            };
            // The update that shows Above the ISS, before updateCount counts it.
            const onUpdate = () => {
                if (chase >= 0 || r.scheduler.shownIssView !== "issAbove")
                    return;
                chase = framesSeen - from.frames;
                before = lines.length;
                from = now();
            };
            record(r);
            r.view.debugFrameCounter = true;
            from = now();
            logTimer.triggered.connect(onLine);
            r.scheduler.frameRequested.connect(onUpdate);
            tryVerify(() => framesSeen - from.frames >= 5, 30000, "ISS Chase draws");
            r.view.view = "issAbove";
            tryVerify(() => before >= 0 && lines.length >= before + 2, 30000, "two more lines");
            logTimer.triggered.disconnect(onLine);
            r.scheduler.frameRequested.disconnect(onUpdate);
            r.view.debugFrameCounter = false;
            compare(r.view.shownIssView, "issAbove");
            const waitMs = Math.ceil(ruleMs("issAbove", orbit, r.scheduler.timeMs, landscape, 1));
            const text = line => line.updates + " updates, " + line.frames + " frames (counted " + line.counted.toFixed(1) + "), " + line.poses
                + " new poses in " + line.realMs + " ms";
            console.log("iss counter: " + chase + " frames of ISS Chase before the change; the line after it " + text(lines[before]) + "; the next one "
                + text(lines[before + 1]) + "; at most one update every " + waitMs + " ms");
            // Qt may fire a timer of this length up to 5 % early.
            verify(lines[before].realMs >= 0.95 * periodMs, "a full period after the change: " + text(lines[before]));
            for (const line of [lines[before], lines[before + 1]]) {
                // A frame's signal reaches the counter here and the scheduler's one after the other, so a line can come between.
                verify(Math.abs(line.counted - line.frames) <= 1.1, "the frames since the change or the line before: " + text(line));
                // An update's lateness shortens the next wait, by at most half an interval.
                verify(line.updates <= Math.floor(line.ms / waitMs + 0.5) + 1, "updates: " + text(line));
                verify(line.frames <= line.updates + line.poses + 2, "frames: " + text(line));
            }
        }

        // While an ISS view waits for an orbit, the picture before it stays and its period goes on; the update that
        // shows the view starts the period again. The clock stands still, so the only frames are those asked for here.
        function test_counterWhileWaiting() {
            const prefix = "iss-counter-wait", periodMs = 1000;
            control(prefix, { delayMs: 1500 });
            const r = created(Object.assign(served(prefix), { view: "wholeEarth", debugLogPeriodMs: periodMs }));
            const logTimer = Array.from(r.scheduler.resources).find(o => o.repeat === true && o.interval === periodMs);
            verify(logTimer, "the counter's timer");
            const lines = [];
            const onLine = () => lines.push({ real: Date.now(), counted: r.scheduler.framesPerMinute, shown: r.scheduler.shownIssView });
            record(r);
            r.view.debugFrameCounter = true;
            logTimer.triggered.connect(onLine);
            r.view.boost(0);
            tryVerify(() => framesSeen > 0, 30000, "Whole Earth draws");
            r.view.view = "issChase";
            tryVerify(() => r.view.shownIssView === "issChase", 30000, "the view chosen is not shown");
            const shown = samples.find(u => u.issView === "issChase").real;
            tryVerify(() => lines.some(l => l.shown === "issChase"), 30000, "a line of the view");
            logTimer.triggered.disconnect(onLine);
            r.view.debugFrameCounter = false;
            const waiting = lines.filter(l => l.shown === ""), first = lines.find(l => l.shown === "issChase");
            console.log("iss counter: " + waiting.length + " lines while the view waits, the first line of the view " + (first.real - shown) + " ms after it is shown");
            verify(waiting.length >= 1, "the period of the picture before goes on");
            verify(waiting.some(l => l.counted > 0), "with the frames before the change");
            verify(first.real - shown >= 0.95 * periodMs, "a full period after the update that shows the view: " + (first.real - shown) + " ms");
        }

        // The ground's speed is evaluated on entering, for a new size and a new orbit, and not between.
        function test_evaluatedOnChanges() {
            const r = created({ view: "wholeEarth" });
            compare(r.scheduler.issViewTermCount, 0, "none outside the views");
            r.view.view = "issChase";
            settle(r);
            compare(r.scheduler.issViewTermCount, 1, "entering");
            const again = label => {
                const updates = r.scheduler.updateCount, terms = r.scheduler.issViewTermCount;
                r.view.boost(0);
                tryVerify(() => r.scheduler.updateCount > updates, 5000);
                compare(r.scheduler.issViewTermCount, terms, "another update after " + label);
            };
            again("entering");
            r.view.width = portrait.iw;
            r.view.height = portrait.ih;
            r.view.pixelWidth = portrait.w;
            r.view.pixelHeight = portrait.h;
            settle(r);
            compare(r.scheduler.issViewTermCount, 2, "a new size");
            compareCamera(r.view.cameraParams, issCamera("issChase", orbit, t0, portrait), "the new size");
            again("a new size");
            r.view.issElementsOverride = otherElements;
            settle(r);
            compare(r.scheduler.issViewTermCount, 3, "a new orbit");
            again("a new orbit");
            r.view.view = "issAbove";
            settle(r);
            compare(r.scheduler.issViewTermCount, 4, "the other view");
            r.view.view = "wholeEarth";
            settle(r);
            compare(r.scheduler.issViewTermCount, 4, "leaving");
            r.view.view = "issAbove";
            settle(r);
            compare(r.scheduler.issViewTermCount, 5, "entering again");
        }

        // At 40 times real time: evaluated by the first update a minute of the clock after the last.
        function test_evaluatedOnceAMinute() {
            const r = created({ view: "issAbove" });
            record(r);
            r.view.timeScale = 40;
            tryVerify(() => samples.length > 0 && samples[samples.length - 1].t - samples[0].t > 200000, 30000, "200 s of the clock");
            r.view.timeScale = 0;
            // The change of the time scale is evaluated too. A sample is taken before its update computes the
            // interval, so the next one has the count of it.
            const terms = samples[1].terms;
            let at = samples[0].t, renewed = 0;
            for (let i = 1; i < samples.length - 1; ++i) {
                if (samples[i].t - at >= 60000) {
                    ++renewed;
                    at = samples[i].t;
                }
                compare(samples[i + 1].terms, terms + renewed, "at " + (samples[i].t - samples[0].t) + " ms of the clock");
            }
            compare(renewed, 3);
        }

        // --- What does not enter --------------------------------------------------------------------

        // The elements with the station at the northernmost point of an orbit that shows it the eclipse's
        // shadow at the instant.
        function elementsAtShadow(t) {
            for (let raan = 0; raan < 360; raan += 10) {
                const e = Object.assign({}, elements, { epochMs: t, raan: raan, ma: (450 - elements.argp) % 360 }), o = Sgp4.initOrbit(e);
                const ms = Pacing.eclipseIntervalMs({ timeMs: t, camera: issCamera("issChase", o, t), cameraLater: issCamera("issChase", o, t + Pacing.ECLIPSE_PACING.stepMs),
                    pixelWidth: landscape.w, pixelHeight: landscape.h, maxFps: 30, maxIntervalMs: 60000 });
                if (isFinite(ms))
                    return e;
            }
            return null;
        }

        function test_noOtherTerm_data() {
            const eclipse = Date.UTC(2026, 7, 12, 17, 46);
            return [
                { tag: "stars at night", time: night, props: { nightSky: true } },
                { tag: "Moon by day", time: t0, props: { nightSky: true } },
                { tag: "solar eclipse", time: eclipse, elements: elementsAtShadow(eclipse), props: { solarEclipse: true, nightSky: true } }
            ];
        }

        function test_noOtherTerm(data) {
            verify(data.elements !== null, "an orbit over the shadow");
            const e = data.elements === undefined ? elements : data.elements;
            const r = created(Object.assign({ clockStart: data.time, issElementsOverride: e }, data.props));
            r.view.timeScale = 1;
            tryVerify(() => r.scheduler.timerRunning && r.scheduler.intervalMs < 1000, 5000, "the clock runs");
            const terms = r.scheduler.issViewTermCount, interval = r.scheduler.intervalMs;
            fuzzyCompare(interval, ruleMs("issChase", Sgp4.initOrbit(e), data.time, landscape, 1), 0.01);
            // "Maximum quality" is a frame-rate limit of 60.
            const updates = r.scheduler.updateCount;
            r.view.maxFps = Pacing.MAXIMUM_QUALITY_FPS;
            tryVerify(() => r.scheduler.updateCount > updates + 3, 5000);
            compare(r.scheduler.intervalMs, interval, "with a limit of 60");
            compare(r.scheduler.issViewTermCount, terms);
            compare(r.scheduler.moonTermCount, 0, "the Moon's term");
            compare(r.scheduler.issTermCount, 0, "the marker's term");
            // The same view in Whole Earth asks for the Moon by day.
            r.view.timeScale = 0;
            r.view.view = "wholeEarth";
            r.view.motion = "sun";
            settle(r);
            verify(r.scheduler.moonTermCount > 0, "Whole Earth by day");
        }

        // --- The cut ------------------------------------------------------------------------------------

        function test_cut_data() {
            return [
                { tag: "Close-up to issChase", from: "closeUp", to: "issChase" },
                { tag: "Close-up to issAbove", from: "closeUp", to: "issAbove" },
                { tag: "issChase to issAbove", from: "issChase", to: "issAbove" },
                { tag: "issAbove to issChase", from: "issAbove", to: "issChase" },
                { tag: "Earth & Moon to issChase", from: "earthMoon", to: "issChase" },
                { tag: "issAbove to Earth & Moon", from: "issAbove", to: "earthMoon" },
                { tag: "issChase to Whole Earth", from: "issChase", to: "wholeEarth" },
                { tag: "during a flight", from: "closeUp", to: "issChase", flight: true },
                { tag: "entering, zoom then view", from: "closeUp", to: "issChase", zoom: "first" },
                { tag: "entering, view then zoom", from: "closeUp", to: "issChase", zoom: "last" },
                { tag: "leaving, zoom then view", from: "issChase", to: "closeUp", zoom: "first" },
                { tag: "leaving, view then zoom", from: "issChase", to: "closeUp", zoom: "last" }
            ];
        }

        function test_cut(data) {
            const r = created({ view: data.from });
            if (data.flight) {
                r.view.view = "horizon";
                tryVerify(() => r.view.flying, 5000, "the flight starts");
            }
            const flightMs = r.view.flightDurationMs;
            sampled = r;
            samples = [];
            sampler.target = r.scheduler;
            if (!data.flight) {
                flyingSpy.target = r.scheduler;
                flyingSpy.clear();
            }
            if (data.zoom === "first")
                r.view.zoom = 1.7;
            r.view.view = data.to;
            if (data.zoom === "last")
                r.view.zoom = 1.7;
            settle(r);
            const first = samples[0];
            const expected = Camera.ISS_VIEW_IDS.indexOf(data.to) >= 0 ? issCamera(data.to, orbit, t0)
                : data.to === "earthMoon" ? EarthMoon.earthMoonParams(t0, landscape.w, landscape.h) : presetCamera(data.to, data.zoom ? { zoom: 1.7 } : {});
            compareCamera(first.camera, expected, "the first update");
            compare(first.issView, r.view.issView);
            verify(samples.every(s => !s.flying), "no update of a flight");
            compare(flyingSpy.count, 0, "no flight");
            verify(!r.view.flying);
            compare(r.view.flightDurationMs, flightMs, "no flight started");
            compareCamera(r.view.cameraParams, expected, "at rest");
            // One more update shows the model or the Moon once its picture is loaded.
            const own = v => Camera.placesOwnCamera(v), iss = v => Camera.ISS_VIEW_IDS.indexOf(v) >= 0;
            compare(samples.length, own(data.to) && !(iss(data.from) && iss(data.to)) ? 2 : 1, "updates");
        }

        // --- What has no effect ----------------------------------------------------------------------------

        function test_noEffect_data() {
            return [{ tag: "issChase" }, { tag: "issAbove" }];
        }

        function test_noEffect(data) {
            const r = created({ view: data.tag });
            const updates = r.scheduler.updateCount;
            record(r);
            const changes = [["lat", 40], ["lon", -70], ["motion", "orbit"], ["orbitSpeed", 1.5], ["motion", "sun"], ["sunOffset", 20], ["motion", "fixed"], ["zoom", 1.3],
                ["pitch", 12], ["heading", 30], ["tilt", 5], ["fov", 35], ["shiftX", 0.1], ["shiftY", -0.1]];
            for (const [key, value] of changes) {
                r.view[key] = value;
                wait(60);
            }
            wait(400);
            compare(r.scheduler.updateCount, updates, "updates");
            compare(framesSeen, 0, "frames");
            r.view.view = "wholeEarth";
            settle(r);
            compareCamera(r.view.cameraParams, { lat: 40, lon: -70, zoom: 1.3, pitch: 12, heading: 30, tilt: 5, fov: 35, shiftX: 0.1, shiftY: -0.1 }, "back in Whole Earth");
        }

        // --- Paused --------------------------------------------------------------------------------------------

        function test_paused() {
            const r = created({});
            r.view.timeScale = 1;
            tryVerify(() => r.scheduler.timerRunning, 5000);
            r.view.pauseRequested = true;
            verify(r.view.paused);
            wait(100);
            const updates = r.scheduler.updateCount;
            record(r);
            wait(1000);
            r.view.view = "issAbove";
            wait(1000);
            compare(r.scheduler.updateCount, updates, "updates while paused");
            compare(framesSeen, 0, "frames while paused");
            verify(!r.scheduler.timerRunning && !r.timer.running, "a timer runs while paused");
            compare(r.view.shownIssView, "issChase");
            r.view.timeScale = 0;
            wait(50);
            compare(samples.length, 0);
            r.view.pauseRequested = false;
            compare(samples.length, 1, "the resume's update");
            compare(samples[0].issView, "issAbove");
            compareCamera(samples[0].camera, issCamera("issAbove", orbit, samples[0].t), "the resume's update");
            wait(300);
            compare(samples.length, 1, "exactly one update");
            compare(flyingSpy.count, 0, "no flight");
        }

        // --- What is drawn ----------------------------------------------------------------------------------------

        function test_drawn() {
            const r = created({ iss: true });
            const layer = () => findChild(r.view, "issLayer"), item = name => findChild(r.view, name);
            compare(layer(), null, "no layer in issChase");
            verify(model(r).shown && item("issModelLoader").visible, "the model in issChase");
            r.view.view = "issAbove";
            for (const iss of [true, false]) {
                r.view.iss = iss;
                settle(r);
                verify(model(r).shown, "the model in issAbove");
                verify(item("issPath").visible, "the path");
                verify(!item("issMarker").visible && !item("issLabel").visible, "no marker and no label");
                compare(layer().takenBoxes.length, 0, "no taken box");
                compare(r.scheduler.issTermCount, 0, "no marker's term");
            }
            r.view.issPath = false;
            settle(r);
            verify(!item("issPath").visible, "the path switched off");
            r.view.issPath = true;
            r.view.iss = true;
            r.view.view = "wholeEarth";
            tryVerify(() => model(r) === null, 5000, "the model is destroyed");
            settle(r);
            verify(item("issMarker") !== null, "the marker's layer in Whole Earth");
            r.view.iss = false;
            tryVerify(() => layer() === null, 5000, "nothing of the station");
            verify(r.scheduler.issTermCount > 0, "the marker's term in Whole Earth");
        }

        // 60 changes with a frozen clock: every view looks the same at the end as at first.
        function test_sixtyChanges() {
            const views = ["issChase", "wholeEarth", "issAbove", "closeUp"], first = {};
            const r = created({ view: "closeUp", iss: true });
            let changes = 0;
            const show = v => {
                r.view.view = v;
                ++changes;
                tryVerify(() => r.view.shownIssView === r.view.issView && (r.view.issView === "" ? model(r) === null : model(r) !== null && model(r).shown), 30000, v);
                drainFrames();
            };
            for (const v of views) {
                show(v);
                settle(r);
                first[v] = grabImage(r.view);
            }
            while (changes < 56)
                show(views[changes % 4]);
            for (const v of views) {
                show(v);
                settle(r);
                verify(grabImage(r.view).equals(first[v]), v + " looks as at first");
            }
            compare(changes, 60);
            for (const v of ["wholeEarth", "issAbove", "closeUp"])
                verify(!first.issChase.equals(first[v]), "the views differ");
        }

        // --- The clouds -------------------------------------------------------------------------------------------

        // Qt's warning for each worker, one per request for a cloud map.
        readonly property string workerWarning: "QObject::connect(QJSEngine, QtObject): invalid nullptr parameter"

        // The inputs of live clouds from the server under prefix, whose view makes the given number of requests.
        function liveClouds(prefix, requests) {
            for (let k = 0; k < requests; ++k)
                ignoreWarning(workerWarning);
            return { cloudMode: "live", liveCloudsBaseUrl: Server.BASE + "/" + prefix + "/images/", liveCloudCheckOffsetMs: 0, bundledCloudMap: fixture("grey.png") };
        }

        // The sizes asked for under prefix, in order.
        function mapRequests(prefix) {
            return Clouds.sharedHub.requestLog.filter(e => e.url.indexOf("/" + prefix + "/") >= 0).map(e => e.url.replace(/^.*images\/([0-9x]+)\/.*$/, "$1")).join(", ");
        }

        function showsLive(r, size) {
            return r.view.liveCloudsShown && r.clouds.shownPicture.url.indexOf("/" + size + "/") > 0;
        }

        // Counts the changes of cloudsOn from now on, none of which may be seen: { count, stop }.
        function watchClouds(r) {
            const w = { count: 0 }, onChange = () => { w.count += 1; };
            r.clouds.cloudsOnChanged.connect(onChange);
            w.stop = () => r.clouds.cloudsOnChanged.disconnect(onChange);
            return w;
        }

        function issViews_data() {
            return [{ tag: "issChase", view: "issChase", other: "issAbove" }, { tag: "issAbove", view: "issAbove", other: "issChase" }];
        }

        function test_cloudsFromTheStart_data() {
            return issViews_data();
        }

        function test_cloudsFromTheStart(data) {
            const p = "iss-clouds-start-" + data.view, r = create(Object.assign(liveClouds(p, 1), { view: data.view }));
            tryVerify(() => showsLive(r, "8192x4096"), 15000, "the live map");
            settle(r);
            wait(300);
            const log = serverLog(p);
            compare(log.length, 1, "one request: " + JSON.stringify(log));
            compare(log[0].path, "/" + p + "/images/8192x4096/clouds.jpg");
            verify(r.clouds.shownPicture.packed, "shown packed");
            compare(r.clouds.front.implicitWidth, r.clouds.shownPicture.width, "at its own size");
        }

        function test_cloudsFromCloseUp_data() {
            return issViews_data();
        }

        // From Close-up with its map shown into an ISS view, to the other one and back: always the same picture.
        function test_cloudsFromCloseUp(data) {
            const p = "iss-clouds-held-" + data.view, r = create(Object.assign({ view: "closeUp" }, liveClouds(p, 1)));
            tryVerify(() => showsLive(r, "8192x4096"), 15000, "the live map");
            settle(r);
            const id = r.clouds.shownPicture.id, front = r.clouds.front, watch = watchClouds(r);
            for (const view of [data.view, data.other, "closeUp"]) {
                record(r);
                r.view.view = view;
                tryVerify(() => samples.length > 0, 15000);
                settle(r);
                compare(samples[0].issView, view === "closeUp" ? "" : view);
                verify(samples[0].model || view === "closeUp", view + ": the model with the first update");
                compare(findChild(r.view, "issModel") !== null, view !== "closeUp", view + ": the model afterwards");
                verify(samples.every(s => s.cloudsOn && s.cloudId === id), view + ": the same live map in every update");
            }
            watch.stop();
            compare(watch.count, 0, "no moment without clouds");
            compare(r.clouds.front, front, "nothing was loaded again");
            wait(300);
            compare(mapRequests(p), "8192x4096", "one request");
        }

        function test_cloudsFromWholeEarth_data() {
            return issViews_data();
        }

        // From Whole Earth: its map stays until the larger one replaces it, and that one serves Whole Earth on the way back.
        function test_cloudsFromWholeEarth(data) {
            const p = "iss-clouds-far-" + data.view, r = create(Object.assign({ view: "wholeEarth" }, liveClouds(p, 2)));
            tryVerify(() => showsLive(r, "4096x2048"), 15000, "the live map");
            settle(r);
            control(p, { holdMap: true });
            const watch = watchClouds(r);
            record(r);
            r.view.view = data.view;
            tryVerify(() => serverLog(p).length === 2, 15000, "the larger map is asked for");
            settle(r);
            verify(samples[0].issView === data.view && samples[0].model, "the model comes with the entering update");
            verify(showsLive(r, "4096x2048"), "the map shown stays");
            control(p, { holdMap: false });
            tryVerify(() => showsLive(r, "8192x4096"), 15000, "the 8192×4096 map");
            settle(r);
            r.view.view = "wholeEarth";
            tryVerify(() => r.clouds.shownPicture.decoded === r.clouds.shownPicture.width / 2, 15000, "the same picture at half its size");
            verify(showsLive(r, "8192x4096"));
            settle(r);
            watch.stop();
            compare(watch.count, 0, "no moment without clouds");
            verify(samples.every(s => s.cloudsOn && s.cloudId !== 0), "a live map in every update");
            compare(mapRequests(p), "4096x2048, 8192x4096", "one request more");
        }

        function test_cloudsLoadingOnEntering_data() {
            return [{ tag: "during its transfer", ready: false }, { tag: "ready to be shown", ready: true }];
        }

        // Entering while the 8192×4096 map is on its way: it is shown in the ISS view.
        function test_cloudsLoadingOnEntering(data) {
            const p = "iss-clouds-loading" + (data.ready ? "-ready" : "");
            control(p, { holdMap: true });
            const r = create(Object.assign({ view: "closeUp" }, liveClouds(p, 1)));
            tryVerify(() => serverLog(p).length === 1, 15000, "the map is asked for");
            settle(r);
            verify(!r.view.liveCloudsShown, "still loading");
            const watch = watchClouds(r), enter = () => { r.view.view = "issChase"; };
            record(r);
            if (data.ready) {
                r.clouds.shownChanged.connect(enter);
                control(p, { holdMap: false });
                tryCompare(r.view, "view", "issChase", 15000);
                r.clouds.shownChanged.disconnect(enter);
            } else {
                enter();
                settle(r);
                control(p, { holdMap: false });
            }
            tryVerify(() => showsLive(r, "8192x4096"), 15000, "the 8192×4096 map");
            settle(r);
            watch.stop();
            compare(watch.count, 0, "no moment without clouds");
            verify(samples[0].issView === "issChase" && samples[0].model, "the model comes with the entering update");
            compare(samples[0].cloudId !== 0, data.ready, "a map that is ready is shown by the entering update");
            wait(300);
            compare(mapRequests(p), "8192x4096", "one request");
        }

        // The view chosen while paused: the resume's one update shows it with its clouds and the model.
        function test_cloudsPaused() {
            const p = "iss-clouds-paused", r = create(Object.assign({ view: "closeUp" }, liveClouds(p, 1)));
            tryVerify(() => showsLive(r, "8192x4096"), 15000, "the live map");
            settle(r);
            const id = r.clouds.shownPicture.id;
            r.view.pauseRequested = true;
            record(r);
            const watch = watchClouds(r);
            r.view.view = "issAbove";
            wait(500);
            compare(samples.length, 0, "no update while paused");
            r.view.pauseRequested = false;
            compare(samples.length, 1, "the resume's update");
            verify(samples[0].issView === "issAbove" && samples[0].model && samples[0].cloudId === id, "the view, the model and the clouds");
            settle(r);
            watch.stop();
            compare(watch.count, 0);
            compare(mapRequests(p), "8192x4096", "one request");
        }

        // Back to the Earth in an ISS view that waits for its orbit: the map of the close views is the only one asked for.
        function test_cloudsBackToTheEarthWaiting() {
            const p = "iss-clouds-back";
            control(p, { hang: true });
            const orbits = served(p);
            control(p + "-map", {});
            const r = created(Object.assign({ body: "mars" }, orbits, liveClouds(p + "-map", 1)));
            compare(mapRequests(p + "-map"), "", "no request on Mars");
            r.view.body = "earth";
            tryVerify(() => mapRequests(p + "-map") !== "", 1800, "a map is asked for while the view waits");
            verify(r.timer.running && r.view.shownIssView === "", "the view waits");
            compare(mapRequests(p + "-map"), "8192x4096");
            tryVerify(() => showsLive(r, "8192x4096"), 15000, "the live map");
            settle(r);
            compare(mapRequests(p + "-map"), "8192x4096", "one request");
        }

        // --- The orbit --------------------------------------------------------------------------------------------------

        // Without a server the request fails at once, and the view flies the fallback orbit.
        function test_closedPort() {
            const r = created(Object.assign({ view: "wholeEarth" }, served("iss-view-closed"), { issUrl: closedBase + "iss-view-closed" }));
            compare(OrbitAgent.sharedAgent.state(r.view.issUrl), null, "nothing asked in Whole Earth with iss off");
            record(r);
            const start = Date.now();
            r.view.view = "issChase";
            tryVerify(() => samples.length > 0, waitMs, "the view within 2 s");
            console.log("iss fallback: shown " + (samples[0].real - start) + " ms after entering with a closed port");
            verify(samples[0].real - start < waitMs);
            compareCamera(samples[0].camera, issCamera("issChase", Iss.FALLBACK_ORBIT, t0), "the fallback orbit");
            settle(r);
            verify(!r.view.issLive);
            compare(flyingSpy.count, 0, "no flight");
            compare(r.view.issElements, null);
            // The clock goes on along the same orbit, and entering again waits no more.
            r.view.view = "wholeEarth";
            settle(r);
            r.view.clockStart = t0 + 60000;
            r.view.view = "issAbove";
            settle(r);
            compareCamera(r.view.cameraParams, issCamera("issAbove", Iss.FALLBACK_ORBIT, t0 + 60000), "a minute later");
            verify(!r.view.issLive && !r.timer.running);
        }

        // A server that does not answer: the picture stays for 2 s, then the fallback orbit is flown.
        function test_hangingServer() {
            const p = "iss-view-hang";
            control(p, { hang: true });
            const r = created(Object.assign({ view: "closeUp" }, served(p)));
            const before = r.view.cameraParams, picture = grabImage(r.view), updates = r.scheduler.updateCount;
            record(r);
            const start = Date.now();
            r.view.view = "issChase";
            wait(waitMs - 500);
            compare(samples.length, 0, "an update while waiting");
            compare(r.scheduler.updateCount, updates);
            compare(framesSeen, 0, "a frame while waiting");
            verify(!r.scheduler.timerRunning, "the redraw timer stands still");
            verify(r.timer.running, "the wait runs");
            verify(r.view.cameraParams === before && r.view.shownIssView === "" && !r.view.issLive);
            verify(grabImage(r.view).equals(picture), "the picture before stays");
            tryVerify(() => samples.length > 0, 5000, "the fallback orbit");
            const waited = samples[0].real - start;
            console.log("iss fallback: shown " + waited + " ms after entering without an answer");
            verify(waited >= waitMs * 0.95, "not before 2 s: " + waited);
            compareCamera(samples[0].camera, issCamera("issChase", Iss.FALLBACK_ORBIT, t0), "the fallback orbit");
            settle(r);
            verify(!r.view.issLive && !r.timer.running);
            compare(flyingSpy.count, 0);
        }

        // At start-up the view is black while it waits; a boost asked for meanwhile draws nothing.
        function test_startWaiting() {
            const p = "iss-view-start";
            control(p, { hang: true });
            const r = create(served(p));
            const start = Date.now();
            tryVerify(() => r.view.texturesReady, 1500, "the maps are loaded");
            r.view.boost(300);
            wait(200);
            compare(r.scheduler.updateCount, 0);
            compare(r.view.cameraParams, null);
            verify(!r.view.ready && !r.globe.visible && !r.scheduler.boosting);
            const image = grabImage(r.view);
            for (let y = 0; y < image.height; y += 9)
                for (let x = 0; x < image.width; x += 9)
                    compare(image.red(x, y) + image.green(x, y) + image.blue(x, y), 0, "black at " + x + ", " + y);
            verify(Date.now() - start < waitMs, "looked at before the wait ends");
            tryVerify(() => r.view.shownIssView === "issChase", 5000);
            settle(r);
            compareCamera(r.view.cameraParams, issCamera("issChase", Iss.FALLBACK_ORBIT, t0), "the fallback orbit");
        }

        // Elements that arrive on the fallback orbit: one update changes to them, without a flight.
        function test_lateAnswer() {
            const p = "iss-view-late", live = Sgp4.initOrbit(serveElements(p));
            control(p, { hold: true });
            const r = create(served(p));
            tryVerify(() => r.view.shownIssView === "issChase", 5000, "the fallback orbit");
            settle(r);
            compareCamera(r.view.cameraParams, issCamera("issChase", Iss.FALLBACK_ORBIT, t0), "the fallback orbit");
            record(r);
            control(p, { hold: false });
            tryVerify(() => samples.length > 0, 10000, "the live orbit");
            wait(500);
            compare(samples.length, 1, "exactly one update");
            verify(samples[0].live && r.view.issLive);
            compareCamera(samples[0].camera, issCamera("issChase", live, t0), "the live orbit");
            compare(flyingSpy.count, 0, "no flight");
            compare(serverLog(p).length, 1, "one request, with iss off");
            verify(r.view.issElements !== null);
            r.view.view = "wholeEarth";
            settle(r);
            compare(r.view.issElements, null, "leaving releases the elements");
            verify(!r.view.issLive);
            // Entering again needs no request and no wait.
            record(r);
            r.view.view = "issAbove";
            settle(r);
            verify(samples[0].live, "live with the first update");
            compare(serverLog(p).length, 1);
        }

        // Elements more than 14 days from the instant are not waited for.
        function test_oldElements() {
            const t = elements.epochMs + 14 * day + 1000;
            const r = created({ view: "wholeEarth", clockStart: t });
            record(r);
            r.view.view = "issChase";
            tryVerify(() => samples.length > 0, 1000, "at once");
            compareCamera(samples[0].camera, issCamera("issChase", Iss.FALLBACK_ORBIT, t), "the fallback orbit");
            verify(!samples[0].live && !r.timer.running);
            // Within the 14 days they are flown.
            r.view.clockStart = t - 2000;
            tryVerify(() => r.view.issLive, 5000);
            compareCamera(r.view.cameraParams, issCamera("issChase", orbit, t - 2000), "the live orbit");
        }

        // A pause during the wait: no frame, no timer, and the wait starts from the beginning after it.
        function test_pauseWhileWaiting() {
            const p = "iss-view-wait-pause";
            control(p, { hang: true });
            const r = created(Object.assign({ view: "wholeEarth" }, served(p)));
            record(r);
            r.view.view = "issAbove";
            wait(1000);
            verify(r.timer.running);
            compare(framesSeen, 0, "a frame while waiting");
            // Pausing an EarthView in any view may itself draw one frame.
            r.view.pauseRequested = true;
            wait(100);
            drainFrames();
            framesSeen = 0;
            wait(1400);
            compare(framesSeen, 0, "a frame while paused");
            verify(!r.timer.running && !r.scheduler.timerRunning, "no timer while paused");
            const resumed = Date.now();
            r.view.pauseRequested = false;
            verify(r.timer.running, "the wait starts again");
            wait(waitMs - 500);
            compare(samples.length, 0, "still waiting");
            compare(framesSeen, 0, "a frame while waiting again");
            tryVerify(() => samples.length > 0, 5000);
            verify(samples[0].real - resumed >= waitMs * 0.95, "2 s after the resume: " + (samples[0].real - resumed));
            compare(samples[0].issView, "issAbove");
        }

        // --- Other bodies ------------------------------------------------------------------------------------------------

        function test_otherBody_data() {
            return [{ tag: "mars" }, { tag: "sun" }];
        }

        function test_otherBody(data) {
            const url = closedBase + "iss-view-" + data.tag;
            const props = { body: data.tag, issElementsOverride: null, issUrl: url, timeScale: 1 };
            const r = settle(create(props));
            compare(r.view.issView, "");
            compare(r.view.shownIssView, "");
            verify(!r.view.issLive);
            compare(model(r), null, "no model");
            const plain = settle(create(Object.assign({}, props, { view: "wholeEarth" })));
            compareCamera(r.view.cameraParams, plain.view.cameraParams, "Whole Earth's camera");
            // Mars's Sun moves a little between the two views' updates.
            fuzzyCompare(r.scheduler.intervalMs / plain.scheduler.intervalMs, 1, 1e-6, "Whole Earth's interval");
            compare(OrbitAgent.sharedAgent.state(url), null, "no request");
            compare(r.scheduler.issViewTermCount, 0);
        }

        // Back to the Earth: from the first frame that shows it, it is seen by the ISS view's camera.
        function test_backToTheEarth_data() {
            return [{ tag: "with elements", hang: false }, { tag: "without an answer", hang: true }];
        }

        function test_backToTheEarth(data) {
            const p = "iss-view-back", props = { body: "mars" };
            if (data.hang)
                control(p, { hang: true });
            const r = created(Object.assign(props, data.hang ? served(p) : {}));
            const o = data.hang ? Iss.FALLBACK_ORBIT : orbit, wrong = [];
            let shown = 0;
            const look = () => {
                if (!r.globe.visible)
                    return;
                ++shown;
                const c = r.view.cameraParams, e = issCamera("issChase", o, t0);
                if (!cameraKeys.every(k => Math.abs(c[k] - e[k]) <= 1e-9 * Math.max(1, Math.abs(e[k]))))
                    wrong.push(JSON.stringify(c));
            };
            r.globe.visibleChanged.connect(look);
            frameWatch.target.frameSwapped.connect(look);
            r.view.body = "earth";
            if (data.hang) {
                tryVerify(() => r.view.texturesReady, 1800, "the maps are loaded while the view waits");
                wait(100);
                verify(!r.globe.visible && !r.view.ready, "the Earth is hidden while the view waits");
            }
            settle(r);
            r.globe.visibleChanged.disconnect(look);
            frameWatch.target.frameSwapped.disconnect(look);
            verify(shown > 0);
            compare(wrong.join("; "), "", "the Earth from another camera");
            compare(r.view.issLive, !data.hang);
        }
    }
}
