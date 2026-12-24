// SPDX-License-Identifier: MIT
// Aurora forecast tests of the assembled EarthView (build/package) against the loopback server
// started by tools/clouds-test.sh (tests/clouds/server.mjs, NOAA's OVATION path under a per-case
// prefix, with NOAA's response headers: gzip, a weak ETag, Last-Modified, 304; its address comes from
// the generated build/clouds/server.mjs). The fixtures and their expected facts come from
// tests/clouds/aurora-fixtures.mjs (build/clouds/fixtures). Each case uses its own prefix, so its URL
// (and the agent's state for it) is its own. The views show the Earth with the auroras on; their
// clocks stand still (timeScale 0) and the cases move them by setting clockStart. They keep the
// product's request time limit, except in the hung request's case: the limit also covers the worker's
// parse, whose duration depends on the machine's load. Every counted or zero-frame window starts
// after drainFrames (docs/pacing.md "Tests"). Cases:
// - the first check: one unconditional GET, gzip requested and served; the grid committed with the
//   file's cap bound and Observation Time; the next window's check at the offset, not before, with
//   If-None-Match (the weak ETag verbatim) and If-Modified-Since; never a HEAD;
// - a 304: no frame and no update; a new file: exactly one update and one frame, the old picture
//   released and not held in Qt Quick's pixmap cache;
// - two views: one GET, both committed; a view joining later makes no request; the owner destroyed
//   while its GET is in flight: the GET is handed to another view, no failure;
// - failures back off 1, 2 and 4 minutes, no grid; recovery is unconditional; a failure while a grid
//   is shown keeps it (aurora.mjs: the forecast stays until it is stale) and redraws nothing; an
//   unparsable file is one failure;
// - a hung request past a short time limit is one failure, no grid; the request timer stops;
// - a refused connection (127.0.0.1:9, as on the lock screen or offline) commits nothing, no warning;
// - a pause aborts the GET in flight (no failure, no check); zero frames and zero updates while
//   paused; after the resume one check and one commit;
// - a local grid picture: its cap bound read back, no Observation Time; a picture ready while paused
//   is committed by the resume's update; the empty grid has the "no cell of at least 4 %" bound;
// - a new file with the same grid while a paused view holds the picture uncommitted: committed on the
//   resume;
// - staleness with every check answered 304: the removal at Forecast Time + 30 min is one update;
// - another body, the auroras off, paused at creation or a local picture: no request;
// - the auroras off releases the grid, which is not held in Qt Quick's pixmap cache, and the
//   validators; a body change aborts a GET in flight;
//   back to the Earth one unconditional GET;
// - every request of the agent went to 127.0.0.1.
import QtQuick
import QtTest
import "../../build/package/contents/ui/aurora.mjs" as Aurora
import "../../build/clouds/server.mjs" as Server
import "../../build/clouds/fixtures/aurora-fixtures.mjs" as Expected

Item {
    id: root

    width: 192
    height: 108

    TestCase {
        id: testCase

        name: "Aurora"
        when: windowShown

        readonly property real minute: 60 * 1000
        // A start of a 30-minute window: 2026-12-22 02:00 UTC. ovation1's Forecast Time is 02:45, so
        // it is shown until 03:15; ovation2's is 03:15, shown until 03:45.
        readonly property real t0: Date.UTC(2026, 11, 22, 2, 0, 0)
        readonly property real offset: 1 * 60 * 1000
        readonly property string noaaPath: "/json/ovation_aurora_latest.json"
        // The server's default validators (NOAA's, as recorded for the design).
        readonly property string etag1: "W/\"e089e-6632efcbfd897\""
        readonly property string lastModified1: "Tue, 22 Dec 2026 01:35:20 GMT"
        // ovation2's validators, as a new file would have them.
        readonly property var file2: ({ noaaFile: "ovation2", noaaEtag: "W/\"e1a2b-6632f3c0d7e11\"",
                noaaLastModified: "Tue, 22 Dec 2026 02:05:20 GMT" })
        // Qt 6.12 logs this once for every WorkerScript it creates, also for an empty worker script; the
        // layer creates its worker when the view wants the forecast.
        readonly property string workerWarning: "QObject::connect(QJSEngine, QtObject): invalid nullptr parameter"
        // A loopback port where nothing listens: the request is refused (status 0), as the lock
        // screen's greeter refuses non-local requests and as without a network.
        readonly property string closedBase: "http://127.0.0.1:9"

        SignalSpy {
            id: frameSpy
            signalName: "frameSwapped"
        }

        function init() {
            failOnWarning(/./);
        }

        // --- Helpers ------------------------------------------------------------------

        function auroraUrl(prefix) {
            return Server.BASE + "/" + prefix + noaaPath;
        }

        // The view is to create its worker (the forecast is wanted): Qt's warning for it is expected.
        function expectWorker() {
            ignoreWarning(workerWarning);
        }

        function fixture(name) {
            return Qt.resolvedUrl("../../build/clouds/fixtures/" + name).toString();
        }

        // A control request to the loopback server; returns { status, text }.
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
            return r;
        }

        function control(prefix, behaviour) {
            http("POST", "/_control/" + prefix, behaviour);
        }

        // The forecast requests the server received for the prefix.
        function serverLog(prefix) {
            return JSON.parse(http("GET", "/_log/" + prefix).text);
        }

        // Waits until the server has received count requests for the prefix, then a little longer,
        // and checks that no more arrived.
        function expectRequests(prefix, count, label) {
            tryVerify(() => serverLog(prefix).length >= count, 5000, label + ": expected " + count + " requests, got "
                + JSON.stringify(serverLog(prefix)));
            wait(250);
            compare(serverLog(prefix).length, count, label + ": " + JSON.stringify(serverLog(prefix)));
        }

        // A view showing the Earth (the clouds' fixture maps) with the auroras from the prefix's URL at
        // the instant t, its clock standing still.
        function create(prefix, t, props) {
            const p = props || {};
            if (p.auroras !== false && !p.auroraGridImage && (p.body === undefined || p.body === "earth"))
                expectWorker();
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            const view = createTemporaryObject(component, root, Object.assign({
                width: root.width,
                height: root.height,
                motion: "fixed",
                timeScale: 0,
                clockStart: t,
                cloudMode: "off",
                nightSky: false,
                solarEclipse: false,
                sunLiveImage: false,
                dayMap: fixture("grey.png"),
                nightMap: fixture("night-black.png"),
                normalSpecularMap: fixture("flat.png"),
                auroras: true,
                auroraUrl: auroraUrl(prefix),
                auroraCheckOffsetMs: offset
            }, props || {}));
            verify(view, "EarthView could not be instantiated");
            return {
                view: view,
                layer: findChild(view, "auroraLayer"),
                scheduler: findChild(view, "redrawScheduler"),
                imageA: findChild(view, "auroraImageA"),
                imageB: findChild(view, "auroraImageB"),
                window: view.Window.window
            };
        }

        function setTime(r, t) {
            r.view.clockStart = t;
        }

        function state(url) {
            return Aurora.sharedAgent.state(url);
        }

        function failures(url) {
            const s = state(url);
            return s ? s.failures : -1;
        }

        // A grid is committed and its picture loaded.
        function shown(r) {
            return r.view.auroraGridShown && r.layer.front.status === Image.Ready;
        }

        // No grid committed and no picture held.
        function empty(r) {
            return !r.view.auroraGridShown && r.imageA.status === Image.Null && r.imageB.status === Image.Null
                && String(r.view.auroraGridSource) === "";
        }

        Component {
            id: probeComponent

            Image {
                visible: false
                asynchronous: true
                cache: true
            }
        }

        // The status an Image that uses Qt Quick's pixmap cache has right after it is given source, with
        // the cache key of the layer's Images (their default sourceSize): Image.Ready when the picture
        // is in the cache, Image.Loading when it is not. The load is given up in the same turn, so the
        // probe itself leaves nothing in the cache.
        function cacheProbe(source) {
            const probe = probeComponent.createObject(root);
            verify(probe, "the probe could not be instantiated");
            probe.source = source;
            const status = probe.status;
            probe.source = "";
            probe.destroy();
            return status;
        }

        // The cap bounds come from Node (V8) and from QML (V4); their trigonometry may differ in the
        // last place.
        function compareBound(actual, expected, label) {
            verify(Math.abs(actual - expected) <= 1e-12, label + ": cap bound " + actual + ", expected " + expected);
        }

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

        // --- The first check, 304 and a new file -------------------------------------------------

        function test_firstCheckAndConditionalGet() {
            const p = "aurora-first";
            const start = t0 + 5 * minute;
            const r = create(p, start);
            expectRequests(p, 1, "start-up");
            tryVerify(() => shown(r), 10000, "the grid is committed");
            const first = serverLog(p)[0];
            compare(first.method, "GET");
            compare(first.path, "/" + p + noaaPath);
            compare(first.ifNoneMatch, "", "no If-None-Match on the first GET");
            compare(first.ifModifiedSince, "", "no If-Modified-Since on the first GET");
            verify(/\bgzip\b/.test(first.acceptEncoding), "gzip accepted: \"" + first.acceptEncoding + "\"");
            compare(first.encoding, "gzip", "served gzip");
            console.log("aurora: Accept-Encoding sent: \"" + first.acceptEncoding + "\"");
            verify(String(r.view.auroraGridSource).indexOf("data:image/bmp;base64,") === 0, "the picture comes from the worker");
            compareBound(r.view.auroraCapBound, Expected.OVATION1.capCos, "ovation1");
            compare(r.view.auroraObservationMs, Expected.OVATION1.observationMs);
            compare(r.layer.forecastMs, Expected.OVATION1.forecastMs);
            compare(r.layer.commits, 1);
            compare(r.layer.back.status, Image.Null, "the back image is empty");
            compare(r.layer.lastCheckMs, start);

            setTime(r, t0 + 25 * minute);
            expectRequests(p, 1, "later in the same window");
            setTime(r, t0 + 30 * minute + offset - 1000);
            expectRequests(p, 1, "next window a second before the offset");
            const due = t0 + 30 * minute + offset;
            setTime(r, due);
            expectRequests(p, 2, "next window at the offset");
            const second = serverLog(p)[1];
            compare(second.method, "GET");
            compare(second.ifNoneMatch, etag1, "the weak ETag verbatim");
            compare(second.ifModifiedSince, lastModified1);
            tryVerify(() => r.layer.lastCheckMs === due, 5000, "the check succeeded");
            compare(serverLog(p)[1].encoding, "", "304");
            for (const e of serverLog(p))
                compare(e.method, "GET", "never a HEAD");
        }

        // A 304 causes no frame: the answer is delayed so that the clock change's own update is
        // drained first.
        function test_notModifiedNoFrame() {
            const p = "aurora-notmodified";
            const r = create(p, t0 + 5 * minute);
            expectRequests(p, 1, "start-up");
            tryVerify(() => shown(r), 10000);
            const front = r.layer.front;
            const commits = r.layer.commits;
            frameSpy.target = r.window;
            control(p, { delayMs: 1500 });
            const due = t0 + 30 * minute + offset;
            setTime(r, due);
            drainFrames(r.window);
            const updates = r.scheduler.updateCount;
            frameSpy.clear();
            expectRequests(p, 2, "the check");
            tryVerify(() => r.layer.lastCheckMs === due, 5000, "the 304 arrived");
            wait(300);
            compare(serverLog(p)[1].encoding, "", "answered 304");
            compare(frameSpy.count, 0, "a 304 draws no frame");
            compare(r.scheduler.updateCount, updates, "a 304 causes no update");
            compare(r.layer.commits, commits);
            verify(shown(r) && r.layer.front === front, "the grid is kept");
            compare(failures(auroraUrl(p)), 0, "the check is a success");
        }

        function test_newFileOneUpdate() {
            const p = "aurora-newfile";
            const r = create(p, t0 + 5 * minute);
            expectRequests(p, 1, "start-up");
            tryVerify(() => shown(r), 10000);
            const front = r.layer.front;
            const oldSource = String(front.source);
            const commits = r.layer.commits;
            frameSpy.target = r.window;
            control(p, Object.assign({ delayMs: 1500 }, file2));
            setTime(r, t0 + 30 * minute + offset);
            drainFrames(r.window);
            const updates = r.scheduler.updateCount;
            frameSpy.clear();
            expectRequests(p, 2, "the check");
            compare(serverLog(p)[1].ifNoneMatch, etag1);
            tryVerify(() => r.layer.commits === commits + 1, 10000, "the new grid is committed");
            wait(300);
            compare(r.scheduler.updateCount, updates + 1, "one update for the new grid");
            compare(frameSpy.count, 1, "one frame for the new grid");
            verify(shown(r) && r.layer.front !== front, "the other buffer is shown");
            compare(r.view.auroraObservationMs, Expected.OVATION2.observationMs);
            compareBound(r.view.auroraCapBound, Expected.OVATION2.capCos, "ovation2");
            compare(r.layer.back.status, Image.Null, "the old picture is released");
            compare(cacheProbe(oldSource), Image.Loading, "the released grid is not held in Qt Quick's pixmap cache");

            // The next check sends the new validators.
            setTime(r, t0 + 60 * minute + offset);
            expectRequests(p, 3, "the next window");
            compare(serverLog(p)[2].ifNoneMatch, file2.noaaEtag);
            compare(serverLog(p)[2].ifModifiedSince, file2.noaaLastModified);
        }

        // --- Two views ------------------------------------------------------------------------------

        function test_twoViewsShareOneGet() {
            const p = "aurora-twoviews";
            const url = auroraUrl(p);
            const t = t0 + 2 * minute;
            const a = create(p, t);
            const b = create(p, t);
            expectRequests(p, 1, "one GET for both views");
            tryVerify(() => shown(a) && shown(b), 10000, "both views commit the grid");
            const c = create(p, t + minute);
            tryVerify(() => shown(c), 10000, "a view joining later shows the grid");
            expectRequests(p, 1, "no request for the joining view");
            compare(String(c.view.auroraGridSource), String(a.view.auroraGridSource), "the same picture");

            // The owner of a GET in flight is destroyed: the agent hands the GET to another view.
            control(p, Object.assign({ delayMs: 1500 }, file2));
            const due = t0 + 30 * minute + offset;
            for (const r of [a, b, c])
                setTime(r, due);
            expectRequests(p, 2, "the next window's check");
            const inflight = Aurora.sharedAgent.inFlight();
            verify(inflight !== null && inflight.url === url, "the GET is in flight");
            const owners = [a, b, c].filter(r => r.layer.requestTimerRunning);
            compare(owners.length, 1, "one view owns the GET");
            const others = [a, b, c].filter(r => r !== owners[0]);
            owners[0].view.destroy();
            tryVerify(() => Aurora.sharedAgent.inFlight() !== null && Aurora.sharedAgent.inFlight().owner !== inflight.owner, 5000,
                "the GET is handed over");
            expectRequests(p, 3, "the handed-over GET");
            compare(serverLog(p)[2].ifNoneMatch, etag1, "conditional");
            tryVerify(() => others.every(r => r.view.auroraObservationMs === Expected.OVATION2.observationMs), 10000,
                "both remaining views commit the new grid");
            compare(failures(url), 0, "an abort is not a failure");
        }

        // --- Failures ---------------------------------------------------------------------------

        function test_failureBacksOff() {
            const p = "aurora-backoff";
            const url = auroraUrl(p);
            control(p, { status: 503 });
            const start = t0 + 2 * minute;
            const r = create(p, start);
            expectRequests(p, 1, "start-up");
            tryVerify(() => failures(url) === 1, 5000, "the first failure");
            verify(empty(r), "no grid");
            // Retries 1, 2 and 4 minutes after each failure, none a second earlier.
            const retries = [1, 3, 7];
            for (let k = 0; k < retries.length; ++k) {
                setTime(r, start + retries[k] * minute - 1000);
                expectRequests(p, k + 1, "a second before retry " + (k + 1));
                setTime(r, start + retries[k] * minute);
                expectRequests(p, k + 2, "retry " + (k + 1));
                tryVerify(() => failures(url) === k + 2, 5000, "failure " + (k + 2));
                verify(empty(r), "no grid");
            }
            compare(r.layer.commits, 0);
            // Recovery: an unconditional GET.
            control(p, { status: 200 });
            setTime(r, start + 15 * minute);
            expectRequests(p, 5, "the recovering retry");
            compare(serverLog(p)[4].ifNoneMatch, "", "nothing held: unconditional");
            compare(serverLog(p)[4].ifModifiedSince, "");
            tryVerify(() => shown(r), 10000, "the grid after recovery");
            compare(failures(url), 0);

            // A failure while a grid is shown keeps it (until it is stale) and redraws nothing; the
            // retry is conditional.
            const front = r.layer.front;
            const commits = r.layer.commits;
            frameSpy.target = r.window;
            control(p, { status: 503, delayMs: 1000 });
            const due = t0 + 30 * minute + offset;
            setTime(r, due);
            drainFrames(r.window);
            let updates = r.scheduler.updateCount;
            frameSpy.clear();
            expectRequests(p, 6, "the next window's check");
            compare(serverLog(p)[5].ifNoneMatch, etag1, "conditional while the grid is held");
            tryVerify(() => failures(url) === 1, 5000, "the failure");
            wait(300);
            compare(r.scheduler.updateCount, updates, "a failure with the grid shown causes no update");
            compare(frameSpy.count, 0, "no frame");
            verify(shown(r) && r.layer.front === front && r.layer.commits === commits, "the grid is kept");
            control(p, { status: 200, delayMs: 0 });
            setTime(r, due + minute);
            expectRequests(p, 7, "the retry");
            compare(serverLog(p)[6].ifNoneMatch, etag1, "the retry is conditional");
            tryVerify(() => failures(url) === 0, 5000, "a 304 recovers");

            // An unparsable file is one failure.
            control(p, { noaaFile: "garbage", noaaEtag: "W/\"garbage\"" });
            setTime(r, t0 + 60 * minute + offset);
            expectRequests(p, 8, "the garbage check");
            tryVerify(() => failures(url) === 1, 5000, "an unparsable file is a failure");
            verify(shown(r) && r.layer.front === front, "the grid is kept");
        }

        // A hung request past the time limit is one failure and the request timer stops. The view's only
        // GET is never answered, so nothing is parsed under the short limit; the view is paused until its
        // worker is ready, so the GET starts with the resume.
        function test_hungRequestTimesOut() {
            const p = "aurora-hung";
            const url = auroraUrl(p);
            control(p, { hang: true });
            const start = t0 + 2 * minute;
            const r = create(p, start, { auroraRequestTimeoutMs: 2000, pauseRequested: true });
            tryVerify(() => state(url) !== null, 30000, "the paused view joins the agent");
            expectRequests(p, 0, "paused");
            r.view.pauseRequested = false;
            // Checked without a wait in between: the short limit is running.
            const inflight = Aurora.sharedAgent.inFlight();
            verify(inflight !== null && inflight.url === url, "the GET is in flight");
            verify(r.layer.requestTimerRunning, "the time limit runs");
            compare(failures(url), 0, "no failure yet");
            tryVerify(() => failures(url) === 1, 10000, "the time limit is a failure");
            verify(!r.layer.requestTimerRunning, "the request timer is stopped");
            compare(Aurora.sharedAgent.inFlight(), null);
            compare(state(url).retryAt, start + minute, "the retry is a minute later");
            expectRequests(p, 1, "the hung GET");
            compare(failures(url), 1, "one failure");
            verify(empty(r), "no grid");
        }

        // Connection refused (status 0), as on the lock screen and without a network: nothing
        // committed, the backoff, no warning.
        function test_refusedCommitsNothing() {
            const url = closedBase + "/aurora-refused" + noaaPath;
            const start = t0 + 2 * minute;
            const r = create("aurora-refused", start, { auroraUrl: url });
            tryVerify(() => failures(url) === 1, 10000, "a refused connection is a failure");
            compare(r.layer.commits, 0);
            verify(!r.view.auroraGridShown);
            compare(state(url).retryAt, start + minute);
            setTime(r, start + minute);
            tryVerify(() => failures(url) === 2, 10000, "the retry a minute later is refused too");
            compare(r.layer.commits, 0);
            verify(empty(r));
        }

        // --- Pause ----------------------------------------------------------------------------------

        function test_pauseAbortsInFlight() {
            const p = "aurora-pause";
            const url = auroraUrl(p);
            const r = create(p, t0 + 5 * minute);
            expectRequests(p, 1, "start-up");
            tryVerify(() => shown(r), 10000);
            const commits = r.layer.commits;
            const lastCheck = r.layer.lastCheckMs;
            frameSpy.target = r.window;
            control(p, Object.assign({ delayMs: 1500 }, file2));
            setTime(r, t0 + 30 * minute + offset);
            expectRequests(p, 2, "the slow check");
            verify(Aurora.sharedAgent.inFlight() !== null, "the GET is in flight");
            verify(r.layer.requestTimerRunning, "the time limit runs while the GET is in flight");

            r.view.pauseRequested = true;
            verify(r.view.paused);
            compare(Aurora.sharedAgent.inFlight(), null, "the GET was aborted");
            verify(!r.layer.requestTimerRunning && !r.layer.checkTimerRunning, "no timer runs");
            drainFrames(r.window);
            const updates = r.scheduler.updateCount;
            frameSpy.clear();
            wait(2500);
            compare(frameSpy.count, 0, "no frame while paused");
            compare(r.scheduler.updateCount, updates, "no update while paused");
            compare(r.layer.commits, commits, "the late answer is ignored");
            compare(failures(url), 0, "an abort is not a failure");
            compare(r.layer.lastCheckMs, lastCheck, "an abort is not a check");
            expectRequests(p, 2, "no request while paused");

            control(p, { delayMs: 0 });
            r.view.pauseRequested = false;
            expectRequests(p, 3, "one check after the resume");
            tryVerify(() => r.layer.commits === commits + 1, 10000, "one commit after the resume");
            wait(300);
            compare(r.scheduler.updateCount, updates + 2, "the resume and the commit update once each");
            compare(r.view.auroraObservationMs, Expected.OVATION2.observationMs);
        }

        // A local picture: read back, no request; a picture ready while paused is committed by the
        // resume's update.
        function test_readyWhilePausedCommitsOnResume() {
            const url = closedBase + "/aurora-local" + noaaPath;
            const r = create("aurora-local", t0 + 2 * minute, { auroraUrl: url, auroraGridImage: fixture("grid-a.bmp") });
            tryVerify(() => shown(r), 10000, "the local picture is committed");
            compareBound(r.view.auroraCapBound, Expected.OVATION1.capCos, "grid-a");
            verify(isNaN(r.view.auroraObservationMs), "no Observation Time for a local picture");
            verify(isNaN(r.layer.forecastMs), "no Forecast Time for a local picture");
            compare(String(r.view.auroraGridSource), fixture("grid-a.bmp"));

            frameSpy.target = r.window;
            r.view.pauseRequested = true;
            // The first drain waits for the frame of the update that committed grid-a, the second for the one a pause
            // draws of its own (docs/pacing.md "Following updates").
            drainFrames(r.window);
            drainFrames(r.window);
            const updates = r.scheduler.updateCount;
            frameSpy.clear();
            r.view.auroraGridImage = fixture("grid-b.bmp");
            tryVerify(() => r.layer.back.status === Image.Ready, 5000, "grid-b loads while paused");
            wait(1500);
            compare(frameSpy.count, 0, "no frame while paused");
            compare(r.scheduler.updateCount, updates, "no update while paused");
            compare(String(r.view.auroraGridSource), fixture("grid-a.bmp"), "grid-a stays committed");

            r.view.pauseRequested = false;
            compare(String(r.view.auroraGridSource), fixture("grid-b.bmp"), "the resume's update commits grid-b");
            compare(r.scheduler.updateCount, updates + 1);
            wait(300);
            compare(r.scheduler.updateCount, updates + 1, "exactly one update");
            compareBound(r.view.auroraCapBound, Expected.OVATION2.capCos, "grid-b");
            compare(r.layer.back.status, Image.Null, "grid-a released");

            r.view.auroraGridImage = fixture("grid-empty.bmp");
            tryVerify(() => String(r.view.auroraGridSource) === fixture("grid-empty.bmp"), 5000, "grid-empty is committed");
            compare(r.view.auroraCapBound, Expected.EMPTY.capCos, "no cell of at least 4 %");
            compare(Expected.EMPTY.capCos, -2);

            compare(state(url), null, "no request for a local picture");
            for (const e of Aurora.sharedAgent.requestLog)
                verify(e.url !== url, "no request for a local picture");
        }

        // A paused view holds a loaded, uncommitted picture when another view's check brings a new file
        // with the same grid: the picture's URL is the same, and the resume's update commits it.
        function test_samePictureWhilePausedCommitsOnResume() {
            const p = "aurora-samepicture";
            const a = create(p, t0 + 5 * minute);
            expectRequests(p, 1, "start-up");
            tryVerify(() => shown(a), 10000);
            const b = create(p, t0 + 5 * minute, { pauseRequested: true });
            tryVerify(() => b.imageA.status === Image.Ready, 10000, "the picture loads while paused");
            compare(b.layer.commits, 0, "nothing is committed while paused");

            control(p, { noaaEtag: file2.noaaEtag, noaaLastModified: file2.noaaLastModified });
            const commits = a.layer.commits;
            setTime(b, t0 + 30 * minute + offset);
            setTime(a, t0 + 30 * minute + offset);
            expectRequests(p, 2, "the next window's check");
            // The answer passes through the worker's thread, which Qt runs at the lowest priority; the
            // commit's time starts when the layer has it.
            tryVerify(() => a.layer.lastCheckMs === t0 + 30 * minute + offset, 30000, "the answer has reached the layer");
            tryVerify(() => a.layer.commits === commits + 1, 5000, "the active view commits the new file");
            compare(b.layer.commits, 0, "nothing is committed while paused");

            b.view.pauseRequested = false;
            tryVerify(() => shown(b), 5000, "the resumed view commits the picture");
            compare(b.layer.commits, 1);
            compare(String(b.view.auroraGridSource), String(a.view.auroraGridSource), "the same picture");
        }

        // --- Staleness --------------------------------------------------------------------------

        // A stalled NOAA pipeline: every check is answered 304; the grid is removed at Forecast Time +
        // 30 minutes with one update.
        function test_stalenessOneUpdate() {
            const p = "aurora-stale";
            const r = create(p, t0 + 5 * minute);
            expectRequests(p, 1, "start-up");
            tryVerify(() => shown(r), 10000);
            compare(r.layer.forecastMs, Date.UTC(2026, 11, 22, 2, 45, 0));
            setTime(r, t0 + 30 * minute + offset);
            expectRequests(p, 2, "the 02:31 check");
            setTime(r, t0 + 60 * minute + offset);
            expectRequests(p, 3, "the 03:01 check");
            tryVerify(() => r.layer.lastCheckMs === t0 + 60 * minute + offset, 5000, "a 304");
            compare(serverLog(p)[1].encoding, "");
            compare(serverLog(p)[2].encoding, "");
            const front = r.layer.front;
            setTime(r, Date.UTC(2026, 11, 22, 3, 14, 58));
            wait(300);
            verify(shown(r) && r.layer.front === front, "still shown two seconds before the staleness instant");

            frameSpy.target = r.window;
            drainFrames(r.window);
            r.view.timeScale = 1;
            drainFrames(r.window);
            const updates = r.scheduler.updateCount;
            verify(r.layer.checkTimerRunning, "the check timer runs for the staleness instant");
            tryVerify(() => !r.view.auroraGridShown, 10000, "the grid is removed at Forecast Time + 30 min");
            verify(r.scheduler.now() > Date.UTC(2026, 11, 22, 3, 15, 0), "not before the staleness instant");
            wait(500);
            compare(r.scheduler.updateCount, updates + 1, "one update for the removal");
            compare(String(r.view.auroraGridSource), "");
            compare(r.imageA.status, Image.Null);
            compare(r.imageB.status, Image.Null);
            expectRequests(p, 3, "no further request");
        }

        // --- No request ---------------------------------------------------------------------------

        function test_noRequest_data() {
            return [
                { tag: "mars", prefix: "aurora-none-mars", props: { body: "mars" } },
                { tag: "sun", prefix: "aurora-none-sun", props: { body: "sun" } },
                { tag: "auroras off", prefix: "aurora-none-off", props: { auroras: false } },
                { tag: "paused at creation", prefix: "aurora-none-paused", props: { pauseRequested: true } },
                { tag: "local picture", prefix: "aurora-none-local", props: { auroraGridImage: fixture("grid-a.bmp") }, local: true }
            ];
        }

        function test_noRequest(data) {
            const p = data.prefix;
            const r = create(p, t0 + 2 * minute, data.props);
            for (let k = 0; k < 3; ++k) {
                setTime(r, t0 + k * 30 * minute + offset + minute);
                wait(200);
            }
            expectRequests(p, 0, data.tag);
            if (data.local) {
                tryVerify(() => shown(r), 10000, "the local picture is shown");
            } else {
                compare(r.imageA.status, Image.Null);
                compare(r.imageB.status, Image.Null);
                verify(!r.view.auroraGridShown);
            }
            verify(!r.layer.checkTimerRunning && !r.layer.requestTimerRunning, "no timer runs");
            verify(!r.layer.active, "the layer is inactive");
            if (!data.props.pauseRequested)
                compare(state(auroraUrl(p)), null, "the agent holds no state for the URL");
        }

        // --- Leaving and the return ----------------------------------------------------------------

        function test_leaveReleasesAndReturn() {
            const p = "aurora-leave";
            const url = auroraUrl(p);
            const r = create(p, t0 + 2 * minute);
            expectRequests(p, 1, "start-up");
            tryVerify(() => shown(r), 10000);

            // The auroras off: released with the next update, the validators too.
            const oldSource = String(r.layer.front.source);
            r.view.auroras = false;
            tryVerify(() => empty(r), 2000, "released with the next update");
            compare(cacheProbe(oldSource), Image.Loading, "the released grid is not held in Qt Quick's pixmap cache");
            compare(state(url).held, false, "picture and validators released");
            setTime(r, t0 + 30 * minute + offset);
            expectRequests(p, 1, "no request with the auroras off");

            // The auroras on again with a slow server, then another body: the GET in flight is aborted.
            control(p, { delayMs: 1500 });
            expectWorker();
            r.view.auroras = true;
            expectRequests(p, 2, "the auroras on: one GET");
            compare(serverLog(p)[1].ifNoneMatch, "", "unconditional");
            verify(Aurora.sharedAgent.inFlight() !== null, "the GET is in flight");
            r.view.body = "mars";
            tryVerify(() => r.view.shownBody === "mars", 10000, "Mars is shown");
            compare(Aurora.sharedAgent.inFlight(), null, "the GET was aborted");
            verify(!r.layer.requestTimerRunning);
            wait(2000);
            compare(failures(url), 0, "an abort is not a failure");
            compare(state(url).held, false, "the late answer is ignored");
            verify(empty(r));

            // Back to the Earth: one unconditional GET, the grid shown again.
            control(p, { delayMs: 0 });
            expectWorker();
            r.view.body = "earth";
            expectRequests(p, 3, "back to the Earth");
            compare(serverLog(p)[2].ifNoneMatch, "", "one unconditional GET");
            compare(serverLog(p)[2].ifModifiedSince, "");
            tryVerify(() => shown(r), 10000, "the grid is shown again");
        }

        function cleanupTestCase() {
            const log = Aurora.sharedAgent.requestLog;
            verify(log.length > 0, "the agent made no request");
            for (const e of log) {
                compare(e.method, "GET");
                verify(e.url.indexOf("http://127.0.0.1:") === 0, "a request left the loopback interface: " + JSON.stringify(e));
            }
        }
    }
}
