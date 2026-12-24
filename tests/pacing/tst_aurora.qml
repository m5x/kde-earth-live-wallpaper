// SPDX-License-Identifier: MIT
// Headless pacing tests of the auroras (EarthView.auroras, AuroraLayer.qml, the globe's aurora term)
// under Mesa llvmpipe on Xvfb (tools/pacing-test.sh). The auroras stand still between data updates:
// no scheduler term, one update per committed file, one per stale-forecast removal, nothing while
// paused (docs/decisions.md "Auroras", docs/pacing.md "Auroras"). Cases:
// - the rate: every view of Camera.VIEWS in every motion mode of Pacing.MOTIONS and the Earth & Moon
//   view, at a simulated 3840×2160 and 2160×3840, Prague at 2026-12-22 01:30 UTC (night there): with
//   the strong grid committed and the aurora term on, 20 scheduler updates, however long they take
//   (followUpdates), each have the rule's interval (which has no aurora input) and a frame, and come no
//   faster than it allows (checkRate); with the auroras then switched off on the same view, the same. The
//   time warp makes the rule's interval 100 ms; each warped window starts from a frozen clock;
// - zero updates and frames while paused with a grid committed, no aurora timer running;
// - a picture arriving during the pause: ready while paused, nothing drawn or committed until the
//   resume, whose single update commits it;
// - exactly one update and one frame per committed file (also for a grid without a cell of at least
//   4 %, which switches the term off), the old picture released, nothing between files;
// - the stale-forecast removal: a grid fetched through the agent from the loopback server is removed
//   at its Forecast Time + 30 min with one update and one frame, then nothing, no further request;
// - every request of the agent went to the loopback server, none to NOAA, and no live-cloud request.
// Fixtures (tools/pacing-test.sh, build/pacing/fixtures/aurora/): aurora-strong.bmp (the render
// tests' strong synthetic oval, shared by the rate cases, which do not count its load) and
// aurora-grid-<n>.bmp, each loaded by one case only, so none is in Qt's pixmap cache when its case
// requests it; their expected cap bounds from the generated aurora-fixtures.mjs modules. The loopback
// server (tests/clouds/server.mjs, 127.0.0.1 only) is started by tools/pacing-test.sh for this file;
// its address comes from the generated build/pacing/server.mjs. Every view with auroras: true either
// has auroraGridImage set together with the closed loopback port
// auroraUrl "http://127.0.0.1:9/aurora-off/json/ovation_aurora_latest.json" (a local picture makes no
// request), or the loopback server's Server.BASE URL. Every counted or zero-frame window starts after
// drainFrames (docs/pacing.md "Tests"). The night sky, the clouds, the eclipse and the live Sun image
// are off.
import QtQuick
import QtQuick.Window
import QtTest
import "../../build/package/contents/ui/pacing.mjs" as Pacing
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/earthmoon.mjs" as EarthMoon
import "../../build/package/contents/ui/sky.mjs" as Sky
import "../../build/package/contents/ui/clouds.mjs" as Clouds
import "../../build/package/contents/ui/aurora.mjs" as Aurora
import "../../build/pacing/server.mjs" as Server
import "../../build/pacing/fixtures/aurora/aurora-fixtures.mjs" as Expected
import "../../build/pacing/fixtures/aurora/strong/aurora-fixtures.mjs" as Strong

Item {
    id: root

    width: 192
    height: 192

    TestCase {
        id: testCase

        name: "AuroraPacing"
        when: windowShown

        // The rate instant: night at Prague.
        readonly property real t0: Date.parse("2026-12-22T01:30:00Z")
        readonly property var place: ({ lat: 50.09, lon: 14.40 })
        readonly property var landscape4k: ({ name: "3840x2160", w: 3840, h: 2160, iw: 192, ih: 108 })
        readonly property var portrait4k: ({ name: "2160x3840", w: 2160, h: 3840, iw: 108, ih: 192 })
        // The rate cases: the time warp makes the interval targetInterval real ms, and they follow the
        // updates the rule makes in period real ms (also the length of the paused window). bandHigh: how
        // far the updates may exceed the rule's rate over the time that passed (checkRate).
        readonly property int period: 2000
        readonly property real targetInterval: 100
        readonly property real bandHigh: 0.1
        readonly property string noaaPath: "/json/ovation_aurora_latest.json"
        // A loopback port where nothing listens; with a local picture set no request is made.
        readonly property string closedUrl: "http://127.0.0.1:9/aurora-off" + noaaPath
        // Qt logs this once for every WorkerScript it creates; the layer creates its worker when the
        // view wants the live forecast (no local picture).
        readonly property string workerWarning: "QObject::connect(QJSEngine, QtObject): invalid nullptr parameter"

        // Frames swapped, counted by a Connections connected before any view's.
        property int framesSeen: 0

        Connections {
            id: frameWatch
            target: null
            function onFrameSwapped() {
                testCase.framesSeen += 1;
            }
        }

        function initTestCase() {
            frameWatch.target = root.Window.window;
            verify(frameWatch.target, "the test window");
        }

        function init() {
            failOnWarning(/./);
        }

        // No live-cloud request; every request of the aurora agent was a GET to the loopback server.
        function cleanupTestCase() {
            compare(JSON.stringify(Clouds.sharedHub.requestLog), "[]", "live-cloud requests were made");
            const log = Aurora.sharedAgent.requestLog;
            const noaaHost = Aurora.OVATION_URL.split("/")[2];
            verify(log.length > 0, "the agent made no request (the stale case fetches)");
            for (const e of log) {
                compare(e.method, "GET");
                verify(e.url.indexOf(Server.BASE + "/") === 0, "a request did not go to the loopback server: " + JSON.stringify(e));
                verify(e.url.indexOf(noaaHost) < 0, "a request to NOAA: " + JSON.stringify(e));
            }
        }

        // --- Helpers ------------------------------------------------------------------

        function fixture(name) {
            return Qt.resolvedUrl("../../build/pacing/fixtures/aurora/" + name).toString();
        }

        // An EarthView over Prague, motion "fixed", the clock standing still at t0, the auroras on with
        // the closed loopback URL, at a simulated 3840×2160 unless props say otherwise:
        // { view, scheduler, layer, effect, window }.
        function create(props) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            const view = createTemporaryObject(component, root, Object.assign({
                width: landscape4k.iw,
                height: landscape4k.ih,
                pixelWidth: landscape4k.w,
                pixelHeight: landscape4k.h,
                cloudMode: "off",
                nightSky: false,
                solarEclipse: false,
                sunLiveImage: false,
                lat: place.lat,
                lon: place.lon,
                motion: "fixed",
                timeScale: 0,
                clockStart: t0,
                auroras: true,
                auroraUrl: closedUrl,
                dayMap: fixture("../grey.png"),
                nightMap: fixture("../night-black.png"),
                normalSpecularMap: fixture("../flat.png")
            }, props));
            verify(view, "EarthView could not be instantiated");
            const r = {
                view: view,
                scheduler: findChild(view, "redrawScheduler"),
                layer: findChild(view, "auroraLayer"),
                effect: findChild(view, "earthEffect"),
                window: view.Window.window
            };
            verify(r.scheduler && r.layer && r.effect, "the view's scheduler, aurora layer and globe effect");
            compare(r.window, frameWatch.target, "the view is in the test window");
            return r;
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

        // Follows a running view, drained before, for count scheduler updates, however long they take: a
        // machine too busy to run the GUI thread in time makes them late, and a count over a fixed real
        // time would measure the machine. Returns the updates recorded (in each one's frameRequested: the
        // instant of the update before it and the interval and wait that one armed) and, over the whole
        // window, the updates and frames counted and the real time that passed.
        function followUpdates(r, count) {
            const records = [];
            const updates = r.scheduler.updateCount;
            let armedAt = r.scheduler.timeMs;
            const onUpdate = () => {
                records.push({ armedAt: armedAt, intervalMs: r.scheduler.intervalMs, waitMs: r.scheduler.timerIntervalMs });
                armedAt = r.scheduler.timeMs;
            };
            r.scheduler.frameRequested.connect(onUpdate);
            framesSeen = 0;
            const start = Date.now();
            tryVerify(() => records.length >= count, 30000, "the view did not make " + count + " updates");
            r.scheduler.frameRequested.disconnect(onUpdate);
            return { records: records, updates: r.scheduler.updateCount - updates, frames: framesSeen,
                elapsedMs: Date.now() - start };
        }

        // Checks a run of followUpdates against the rule: ruleAt(t) is the interval, real ms, of an update
        // that shows the instant t, within a relative 1e-6. Every update armed the timer with the rule's
        // interval at its own instant, whole ms rounded up and shortened by its lateness (by at most half),
        // requested one frame and has it, within 2: one may be in flight at each end of the run. No more
        // updates came than the rule allows in the time that passed. A late machine makes them fewer, never
        // more.
        function checkRate(run, label, ruleAt) {
            run.records.forEach((u, i) => {
                const at = label + ": update " + (i + 1) + ": ", rule = ruleAt(u.armedAt);
                verify(Math.abs(u.intervalMs - rule) <= 1e-6 * rule, at + "interval " + u.intervalMs + ", rule " + rule);
                verify(u.waitMs <= Math.ceil(u.intervalMs) && u.waitMs >= Math.floor(u.intervalMs / 2),
                    at + "timer armed with " + u.waitMs + ", interval " + u.intervalMs);
            });
            compare(run.updates, run.records.length, label + ": every update requests one frame");
            const most = run.elapsedMs / Math.min(...run.records.map(u => u.intervalMs)) * (1 + bandHigh) + 1;
            verify(run.updates <= most, label + ": " + run.updates + " updates in " + run.elapsedMs + " ms, at most " + most.toFixed(1));
            verify(Math.abs(run.frames - run.updates) <= 2, label + ": " + run.frames + " frames, " + run.updates + " updates");
        }

        function runText(run) {
            const waits = run.records.map(u => u.waitMs);
            return run.updates + " updates and " + run.frames + " frames in " + run.elapsedMs + " ms, armed waits " + Math.min(...waits)
                + " to " + Math.max(...waits) + " ms";
        }

        // The cap bounds come from Node (V8) and from the QML readback (V4); their trigonometry may
        // differ in the last place.
        function sameBound(actual, expected) {
            return Math.abs(actual - expected) <= 1e-12;
        }

        // Waits until the view is ready with the grid of the expected cap bound committed and the
        // aurora term on (expectedOn 1, the default) or off (0, a grid without a cell of at least 4 %).
        function waitGrid(r, expectedCapBound, expectedOn) {
            const on = expectedOn === undefined ? 1 : expectedOn;
            tryVerify(() => r.view.ready && r.view.auroraGridShown && sameBound(r.view.auroraCapBound, expectedCapBound)
                && r.layer.front.status === Image.Ready && r.effect.auroraOn === on, 30000,
                "the grid with cap bound " + expectedCapBound + " is committed, the term " + (on ? "on" : "off") + " (cap bound "
                + r.view.auroraCapBound + ", term " + r.effect.auroraOn + ")");
            verify(r.effect.status !== ShaderEffect.Error, "shader error: " + r.effect.log);
        }

        // The Earth views' rule (pacing.mjs redrawIntervalMs, no aurora input) for a view, motion and
        // simulated size at timeScale: the default clamps, or with raw true none (maxFps 1e6,
        // maxIntervalMs 1e12).
        function earthRule(viewId, motion, res, timeScale, raw) {
            const v = Camera.VIEWS[viewId];
            return Pacing.redrawIntervalMs({
                motion: motion,
                speed: Pacing.DEFAULT_ORBIT_SPEED,
                zoom: v.zoom,
                pitch: v.pitch,
                pixelWidth: res.w,
                pixelHeight: res.h,
                maxFps: raw ? 1e6 : Pacing.DEFAULT_MAX_FPS,
                maxIntervalMs: raw ? 1e12 : Pacing.DEFAULT_MAX_INTERVAL_MS,
                timeScale: timeScale
            });
        }

        // The Earth & Moon view's rule inputs (tests/pacing/tst_earthmoon.qml, the night sky off).
        function ruleInputs(res, t) {
            return {
                timeMs: t,
                camera: EarthMoon.earthMoonParams(t, res.w, res.h),
                cameraLater: EarthMoon.earthMoonParams(t + Pacing.EARTH_MOON_PACING.stepMs, res.w, res.h),
                pixelWidth: res.w,
                pixelHeight: res.h,
                skyTerm: false
            };
        }

        // The Earth & Moon view's image speed (pacing.mjs earthMoonPxPerSec), device pixels per
        // simulated second.
        function speed(res, t) {
            return Pacing.earthMoonPxPerSec(ruleInputs(res, t));
        }

        // The scheduler's rule in the Earth & Moon view (pacing.mjs earthMoonIntervalMs), with the
        // default clamps or with raw true none.
        function rule(res, t, timeScale, raw) {
            return Pacing.earthMoonIntervalMs(Object.assign(ruleInputs(res, t), {
                maxFps: raw ? 1e6 : Pacing.DEFAULT_MAX_FPS,
                maxIntervalMs: raw ? 1e12 : Pacing.DEFAULT_MAX_INTERVAL_MS,
                timeScale: timeScale
            }));
        }

        // The time warp that makes the Earth & Moon view's interval targetInterval (neither clamp
        // binding).
        function warpFor(res, t) {
            const pxPerSec = speed(res, t);
            verify(pxPerSec > 0, "the view moves");
            const timeScale = 1000 * Pacing.EARTH_MOON_PACING.thresholdPx / pxPerSec / targetInterval;
            verify(Math.abs(rule(res, t, timeScale) - targetInterval) < 1e-6, "neither clamp binds");
            return timeScale;
        }

        // --- The rate -------------------------------------------------------------------------

        function test_rate_data() {
            const rows = [];
            for (const viewId of Object.keys(Camera.VIEWS)) {
                for (const motion of Pacing.MOTIONS) {
                    for (const res of [landscape4k, portrait4k])
                        rows.push({ tag: viewId + "/" + motion + "/" + res.name, view: viewId, motion: motion, res: res });
                }
            }
            for (const res of [landscape4k, portrait4k])
                rows.push({ tag: Camera.EARTH_MOON_VIEW + "/" + res.name, view: Camera.EARTH_MOON_VIEW, motion: "fixed", res: res });
            return rows;
        }

        // With the strong grid committed and the aurora term on, the updates follow the rule
        // (checkRate); switched off on the same view, the same.
        function test_rate(data) {
            const earthMoon = data.view === Camera.EARTH_MOON_VIEW;
            // The unclamped real-time interval and the warp that makes the rule's interval 100 ms.
            const raw = earthMoon ? rule(data.res, t0, 1, true) : earthRule(data.view, data.motion, data.res, 1, true);
            const timeScale = earthMoon ? warpFor(data.res, t0) : raw / targetInterval;
            if (!earthMoon) {
                const interval = earthRule(data.view, data.motion, data.res, timeScale);
                verify(Math.abs(interval - targetInterval) < 1e-6, "neither clamp binds: " + interval);
            }
            const ruleAt = t => earthMoon ? rule(data.res, t, timeScale) : earthRule(data.view, data.motion, data.res, timeScale);

            // Created with the clock standing still; the warped window starts from it.
            const r = create({ view: data.view, motion: data.motion, width: data.res.iw, height: data.res.ih, pixelWidth: data.res.w,
                pixelHeight: data.res.h, auroraGridImage: fixture("aurora-strong.bmp"),
                skyMoonMap: Qt.resolvedUrl("../../build/pacing/fixtures/moon-view-rate.jpg") });
            waitGrid(r, Strong.K7_CAP_COS);
            if (earthMoon)
                tryVerify(() => findChild(r.view, "viewMoon").visible, 30000, "the view's Moon is not drawn");
            drainFrames(r.window);
            r.view.timeScale = timeScale;
            drainFrames(r.window);
            const on = followUpdates(r, period / targetInterval);

            r.view.auroras = false;
            tryVerify(() => !r.view.auroraGridShown && r.effect.auroraOn === 0, 5000, "the grid is released, the term off");
            drainFrames(r.window);
            const off = followUpdates(r, period / targetInterval);

            const fpm = run => (run.updates / (run.elapsedMs * timeScale / 60000)).toFixed(3) + " fpm: " + runText(run);
            console.log("aurora: rate " + data.tag + ": computed " + Pacing.framesPerMinute(raw).toFixed(3) + " fpm ("
                + raw.toFixed(1) + " ms), on " + fpm(on) + "; off " + fpm(off) + "; warp " + timeScale.toFixed(4));
            checkRate(on, "auroras on", ruleAt);
            checkRate(off, "auroras off", ruleAt);
        }

        // --- Pause -----------------------------------------------------------------------------

        // With a grid committed and the view paused: zero updates and frames over 2 s (unpaused this
        // view would draw about 6), nothing committed, no aurora timer running.
        function test_pausedWithGrid() {
            const r = create({ timeScale: 1, maxIntervalMs: 300, auroraGridImage: fixture("aurora-grid-0.bmp") });
            waitGrid(r, Strong.K7_CAP_COS);
            r.view.pauseRequested = true;
            verify(r.view.paused);
            wait(300);
            drainFrames(r.window);
            const updates = r.scheduler.updateCount;
            const source = String(r.view.auroraGridSource);
            const commits = r.layer.commits;
            framesSeen = 0;
            wait(period);
            compare(framesSeen, 0, "no frame while paused");
            compare(r.scheduler.updateCount, updates, "no update while paused");
            compare(String(r.view.auroraGridSource), source, "the grid stays committed");
            compare(r.layer.commits, commits, "nothing committed while paused");
            verify(!r.layer.checkTimerRunning && !r.layer.requestTimerRunning, "no aurora timer runs");
        }

        // A picture arriving during the pause becomes ready while paused; nothing is drawn or
        // committed until the resume, whose single update commits it.
        function test_pictureDuringPause() {
            const r = create({ maxIntervalMs: 600000, auroraGridImage: fixture("aurora-grid-1.bmp") });
            waitGrid(r, Expected.OVATION1.capCos);
            r.view.pauseRequested = true;
            verify(r.view.paused);
            wait(300);
            drainFrames(r.window);
            const updates = r.scheduler.updateCount;
            const source = String(r.view.auroraGridSource);
            const capBound = r.view.auroraCapBound;
            const commits = r.layer.commits;
            const shown = r.layer.front;
            framesSeen = 0;
            const changed = Date.now();
            r.view.auroraGridImage = fixture("aurora-grid-2.bmp");
            tryVerify(() => r.layer.back.status === Image.Ready, 5000, "the new picture is ready while paused");
            wait(Math.max(0, 1500 - (Date.now() - changed)));
            compare(framesSeen, 0, "no frame while paused");
            compare(r.scheduler.updateCount, updates, "no update while paused");
            compare(String(r.view.auroraGridSource), source, "the shown grid is kept while paused");
            compare(r.view.auroraCapBound, capBound);
            compare(r.layer.commits, commits, "nothing committed while paused");

            r.view.pauseRequested = false;
            wait(1500);
            compare(r.scheduler.updateCount, updates + 1, "exactly one update on resume");
            compare(framesSeen, 1, "exactly one frame on resume");
            compare(String(r.view.auroraGridSource), fixture("aurora-grid-2.bmp"), "the resume's update commits the new picture");
            verify(sameBound(r.view.auroraCapBound, Expected.OVATION2.capCos), "grid-b's cap bound: " + r.view.auroraCapBound);
            compare(r.layer.commits, commits + 1);
            verify(r.layer.back === shown, "the old picture's buffer is the one not shown");
            compare(r.layer.back.status, Image.Null, "the old picture is released");
        }

        // --- Commits ---------------------------------------------------------------------------

        // A frozen clock: each new picture costs exactly one update and one frame (also a grid without
        // a cell of at least 4 %, which switches the term off), the old picture released; nothing
        // after the last one.
        function test_oneUpdatePerCommittedFile() {
            const r = create({ maxIntervalMs: 600000, auroraGridImage: fixture("aurora-grid-3.bmp") });
            waitGrid(r, Strong.K7_CAP_COS);
            drainFrames(r.window);
            wait(300);
            const pictures = [
                { name: "aurora-grid-4.bmp", capBound: Expected.OVATION2.capCos, on: 1 },
                { name: "aurora-grid-5.bmp", capBound: Expected.EMPTY.capCos, on: 0 },
                { name: "aurora-grid-6.bmp", capBound: Strong.K7_CAP_COS, on: 1 }
            ];
            compare(Expected.EMPTY.capCos, -2, "the empty grid has no cell of at least 4 %");
            for (const p of pictures) {
                drainFrames(r.window);
                const updates = r.scheduler.updateCount;
                const commits = r.layer.commits;
                framesSeen = 0;
                r.view.auroraGridImage = fixture(p.name);
                tryVerify(() => String(r.view.auroraGridSource) === fixture(p.name), 5000, p.name + " is committed");
                wait(500);
                compare(r.scheduler.updateCount, updates + 1, p.name + ": one update");
                compare(framesSeen, 1, p.name + ": one frame");
                compare(r.layer.commits, commits + 1, p.name + ": one commit");
                compare(r.layer.back.status, Image.Null, p.name + ": the previous picture is released");
                verify(sameBound(r.view.auroraCapBound, p.capBound), p.name + ": cap bound " + r.view.auroraCapBound);
                compare(r.effect.auroraOn, p.on, p.name + ": the aurora term");
            }
            drainFrames(r.window);
            const updates = r.scheduler.updateCount;
            framesSeen = 0;
            wait(1000);
            compare(r.scheduler.updateCount, updates, "no update after the last picture");
            compare(framesSeen, 0, "no frame after the last picture");
        }

        // --- The stale-forecast removal (loopback) --------------------------------------------

        // A control or log request to the loopback server; returns its response text.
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

        function control(prefix, behaviour) {
            http("POST", "/_control/" + prefix, behaviour);
        }

        // The forecast requests the server received for the prefix.
        function serverLog(prefix) {
            return JSON.parse(http("GET", "/_log/" + prefix));
        }

        // A grid fetched through the agent: one update and one frame for the fetched file; with every
        // later check answered 304, the removal at Forecast Time + 30 min is one update and one frame,
        // then nothing and no further request.
        function test_staleRemovalOneUpdate() {
            const p = "aurora-stale";
            control(p, { noaaFile: "ovation1", delayMs: 0 });
            // ovation1's Forecast Time is 02:45 (shown until 03:15), ovation2's 03:15 (until 03:45).
            const start = Date.parse("2026-12-22T01:40:00Z");
            verify(Aurora.fresh(Expected.OVATION1.forecastMs, start), "ovation1 is fresh at the start");
            ignoreWarning(workerWarning);
            const r = create({ auroraUrl: Server.BASE + "/" + p + noaaPath, clockStart: start, auroraCheckOffsetMs: 60000 });
            tryVerify(() => r.view.ready && r.view.auroraObservationMs === Expected.OVATION1.observationMs
                && r.layer.front.status === Image.Ready && r.effect.auroraOn === 1, 30000, "ovation1 is committed");
            compare(serverLog(p).length, 1, "the start-up GET");

            // The next window's check fetches ovation2: one update for the clock's move, one for the file.
            control(p, { noaaFile: "ovation2", noaaEtag: "W/\"e1a2b-6632f3c0d7e11\"", noaaLastModified: "Tue, 22 Dec 2026 02:05:20 GMT",
                delayMs: 1500 });
            r.view.clockStart = Date.parse("2026-12-22T02:01:00Z");
            drainFrames(r.window);
            let updates = r.scheduler.updateCount;
            framesSeen = 0;
            tryVerify(() => r.view.auroraObservationMs === Expected.OVATION2.observationMs, 10000, "ovation2 is committed");
            wait(500);
            compare(r.scheduler.updateCount, updates + 1, "one update for the fetched file");
            compare(framesSeen, 1, "one frame for the fetched file");
            compare(serverLog(p).length, 2, "the 02:01 check");

            // Every later check is a 304 (the same ETag); two seconds before ovation2's staleness instant
            // the window's check is a 304 and the grid stays shown.
            control(p, { delayMs: 0 });
            const staleAt = Aurora.staleAt(Expected.OVATION2.forecastMs);
            compare(staleAt, Date.parse("2026-12-22T03:45:00Z"));
            r.view.clockStart = staleAt - 2000;
            tryVerify(() => r.layer.lastCheckMs === staleAt - 2000, 10000, "the 03:30 window's check");
            compare(serverLog(p).length, 3);
            compare(serverLog(p)[2].encoding, "", "a 304");
            verify(r.view.auroraGridShown && r.effect.auroraOn === 1, "still shown two seconds before the staleness instant");

            // The clock runs from here; the removal is one update and one frame, then nothing.
            drainFrames(r.window);
            r.view.timeScale = 1;
            drainFrames(r.window);
            updates = r.scheduler.updateCount;
            framesSeen = 0;
            const requests = serverLog(p).length;
            verify(r.layer.checkTimerRunning, "the check timer runs for the staleness instant");
            tryVerify(() => !r.view.auroraGridShown, 10000, "the grid is removed at Forecast Time + 30 min");
            verify(r.scheduler.timeMs > staleAt, "not before the staleness instant");
            wait(3000);
            compare(r.scheduler.updateCount, updates + 1, "one update for the removal");
            compare(framesSeen, 1, "one frame for the removal");
            compare(String(r.view.auroraGridSource), "");
            compare(r.effect.auroraOn, 0, "the aurora term is off");
            compare(findChild(r.view, "auroraImageA").status, Image.Null);
            compare(findChild(r.view, "auroraImageB").status, Image.Null);
            compare(serverLog(p).length, requests, "no further request");
            const expected = earthRule("wholeEarth", "fixed", landscape4k, 1);
            verify(Math.abs(r.scheduler.intervalMs - expected) < 1e-6 * expected, "the interval without auroras: "
                + r.scheduler.intervalMs + ", rule " + expected);
        }
    }
}
