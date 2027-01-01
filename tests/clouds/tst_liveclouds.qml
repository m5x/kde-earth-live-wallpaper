// SPDX-License-Identifier: MIT
// Live-cloud tests of the assembled EarthView (build/package) against the loopback server
// started by tools/clouds-test.sh (tests/clouds/server.mjs; its address comes from the
// generated build/clouds/server.mjs; its maps are those of tests/clouds/cloud-fixtures.mjs). Each case uses its
// own server prefix, so its live map URLs (and the hub's state for them) are its own. The views' clocks stand still
// (timeScale 0) and the cases move them by setting clockStart; two cases run the clock. Cases:
// - one conditional GET per window at its start plus the offset; one update and one frame per new map, none for a
//   304, for a server that ignores the condition (its transfer is cut short) and for one without an ETag;
// - which map each view asks for; a camera flight asks only for the one it ends on;
// - nothing while paused, no timer running; the check after resume only when due; a pause
//   aborts a transfer without counting it, and one new GET follows on resume;
// - the backoff sequence, a time-out and a transfer cut off as failures, and recovery; a closed port;
// - the bundled map shown before the first live map and while live clouds fail from the
//   start; a shown live map kept through later failures and unusable files, which are transferred once;
// - a map that cannot be packed is shown whole, decoded at 4096x2048 at most;
// - each transferred map that cannot be packed, held whole or unusable, logs one warning with its address, its fate and the
//   reason, also with two views; a packed map, a 304 and a refused connection log none;
// - the swap: the shader's cloud map is always a ready image, the old map is released;
// - several views, one request and one download; a view left during a download, whose picture is kept;
// - a near and a far view: one completed download, of the 8192x4096 map, in either order; the far view shows it decoded at
//   half its size; the near view gone, the 4096x2048 map only in the next window; one view between the sizes; a map
//   that cannot be packed; the 8192x4096 map failing; two near views, one with the finest map switched off;
// - a close view entered, or the finest map switched on, while a newer 4096x2048 map is shown than the 8192x4096 one held:
//   it stays, with no request, until the larger map's own check has brought a new version or confirmed the held one, also
//   after a failure, beside a second view and while paused; a larger map from the same or a later window at once;
// - mode switching: off holds no cloud texture, bundled makes no request; back to live mode, from another body and
//   to a map shown before: the picture held, with no request and without the bundled map between; back to live before
//   the bundled map has loaded: the live map kept; during a backoff, nothing until the retry time;
// - another body shown instead of the Earth: no request, no cloud map, also across a window's check;
// - the Sun shown (its live image off): no request in three windows and no cloud map, every image of
//   the view a local file;
// - back to the Earth from Mars with a delayed bundled cloud map, also when the return is
//   made before the switch's second phase: the Earth is never drawn or shown without clouds, and the
//   three Earth maps were Ready before the cloud map; in mode off it is shown without a cloud map;
// - a cloud mode change bundled → off → bundled while the Earth is shown never hides the globe, and the
//   clouds stay off until the requested map, held back by the server, has been answered;
// - paused: a live or bundled map that arrives and a change of the mode make no update, draw no frame and change no
//   pixel until the resume, whose one update shows them; going back to the former mode loads nothing;
// - during an orbit the two steps of a new picture follow a frame each;
// - every request of the hub went to 127.0.0.1, and none was a HEAD.
// No case may log a warning that holds a picture's data: URL.
import QtQuick
import QtQuick.Window
import QtTest
import "../../build/package/contents/ui/clouds.mjs" as Clouds
import "../../build/clouds/server.mjs" as Server

Item {
    id: root

    width: 192
    height: 108

    // Qt Quick's render loop draws one frame when the last running timer of the process stops. This one keeps running,
    // so that a pause, which stops the view's timers, draws none and the frames of a paused view can be counted.
    Timer {
        interval: 3600000
        running: true
    }

    TestCase {
        id: testCase

        name: "LiveClouds"
        when: windowShown

        readonly property real minute: 60 * 1000
        readonly property real windowMs: Clouds.WINDOW_MS
        // A window start: 2024-06-20 00:00 UTC.
        readonly property real t0: Date.UTC(2024, 5, 20, 0, 0, 0)
        readonly property real offset: 25 * 60 * 1000
        readonly property string path4k: "/images/4096x2048/clouds.jpg"
        readonly property string path8k: "/images/8192x4096/clouds.jpg"

        // Frames swapped in the test window, counted by a Connections connected before any view's; inFrame is true
        // while the handlers of one swap run.
        property int framesSeen: 0
        property bool inFrame: false
        Connections {
            id: frameWatch
            target: null
            function onFrameSwapped() {
                testCase.framesSeen += 1;
                testCase.inFrame = true;
                Qt.callLater(() => { testCase.inFrame = false; });
            }
        }

        SignalSpy {
            id: frameSpy
            signalName: "frameSwapped"
        }

        SignalSpy {
            id: cloudsOnSpy
            signalName: "cloudsOnChanged"
        }

        // Called with "frame" at each afterAnimating of the watched window (GUI thread, right before a
        // frame is synchronised); set by watchEarthWithoutClouds.
        property var frameCheck: null
        Connections {
            id: animatingWatch
            target: null
            function onAfterAnimating() {
                if (testCase.frameCheck)
                    testCase.frameCheck("frame");
            }
        }

        function initTestCase() {
            frameWatch.target = root.Window.window;
            verify(frameWatch.target, "the test window");
        }

        function init() {
            failOnWarning(/data:image/);
        }

        function cleanup() {
            bundledProbe.source = "";
            animatingWatch.target = null;
            testCase.frameCheck = null;
        }

        // --- Helpers ------------------------------------------------------------------

        function fixture(name) {
            return Qt.resolvedUrl("../../build/clouds/fixtures/" + name).toString();
        }

        function base(prefix) {
            return Server.BASE + "/" + prefix + "/images/";
        }

        function liveUrl(prefix, path) {
            return Server.BASE + "/" + prefix + (path || path4k);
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

        // The map requests the server received for the prefix: [{ method, path, ifNoneMatch, status, sent }].
        function serverLog(prefix) {
            return JSON.parse(http("GET", "/_log/" + prefix).text);
        }

        // The prefix's requests as "<resolution> <If-None-Match or -> <status>", comma-separated.
        function requests(prefix) {
            return serverLog(prefix).map(e => e.path.replace(/^.*images\/([0-9x]+)\/.*$/, "$1") + " " + (e.ifNoneMatch.replace(/"/g, "") || "-")
                + " " + e.status).join(", ");
        }

        // Waits until the server has received count map requests for the prefix, then a
        // little longer, and checks that no more arrived.
        function expectRequests(prefix, count, label) {
            tryVerify(() => serverLog(prefix).length >= count, 5000, label + ": expected " + count + " requests, got "
                + JSON.stringify(serverLog(prefix)));
            wait(250);
            compare(serverLog(prefix).length, count, label + ": " + JSON.stringify(serverLog(prefix)));
        }

        // A live-cloud view on the prefix's server URLs at the instant t, clock standing still.
        function create(prefix, t, props, parentItem) {
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            const parent = parentItem ? parentItem : root;
            const view = createTemporaryObject(component, parent, Object.assign({
                width: parent.width,
                height: parent.height,
                motion: "fixed",
                timeScale: 0,
                clockStart: t,
                cloudMode: "live",
                nightSky: false,
                liveCloudsBaseUrl: base(prefix),
                liveCloudCheckOffsetMs: offset,
                bundledCloudMap: Qt.resolvedUrl("../../build/package/contents/textures/clouds.jpg"),
                // Small fixture textures for the globe, so views become ready quickly.
                dayMap: fixture("grey.png"),
                nightMap: fixture("night-black.png"),
                normalSpecularMap: fixture("flat.png")
            }, props || {}));
            verify(view, "EarthView could not be instantiated");
            return {
                view: view,
                layer: findChild(view, "cloudLayer"),
                scheduler: findChild(view, "redrawScheduler"),
                effect: findChild(view, "earthEffect")
            };
        }

        // Waits until the scene graph has drawn everything requested so far: requests one more frame and
        // waits for a swap that follows a synchronisation made after the request.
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

        function setTime(r, t) {
            r.view.clockStart = t;
        }

        function frontSource(r) {
            return r.layer.front.source.toString();
        }

        // Of the bundled map only: a live map's source is the picture itself, megabytes of text.
        function showsBundled(r) {
            return r.layer.cloudsOn && !r.view.liveCloudsShown && r.layer.front.status === Image.Ready
                && frontSource(r) === r.view.bundledCloudMap.toString();
        }

        function showsVersion(r, etag, path) {
            const shown = r.layer.shownPicture;
            return r.view.liveCloudsShown && shown !== null && shown.etag === etag && r.layer.front.status === Image.Ready
                && (path === undefined || shown.url.endsWith(path));
        }

        // Counts of updates and frames from here on, after everything requested has been drawn.
        function begin(r) {
            drainFrames(r.view.Window.window);
            wait(50);
            const updates = r.scheduler.updateCount, frames = framesSeen;
            return { updates: () => r.scheduler.updateCount - updates, frames: () => framesSeen - frames };
        }

        // The case has to log the line about the map that cannot be packed exactly once: ignoreWarning consumes the first and
        // fails without one, failOnWarning fails on any further one.
        function expectOneRefusal(url, fate) {
            ignoreWarning("CloudLayer: the live cloud map " + url + " cannot be packed and is " + fate);
            failOnWarning(/CloudLayer: the live cloud map/);
        }

        function failures(prefix, path) {
            const s = Clouds.sharedHub.urlState(liveUrl(prefix, path));
            return s ? s.failures : -1;
        }

        // Records every moment the Earth is drawn or shown without clouds although the cloud mode has
        // some: each frame about to be synchronised (afterAnimating), each change of the globe item's
        // visibility and of the view's ready. Also notes, when the three Earth maps have all become
        // Ready, whether the cloud map shown was Ready then. Returns { events, mapsReady, frames, stop }.
        function watchEarthWithoutClouds(r) {
            const rec = { events: [], mapsReady: null, frames: 0 };
            const maps = ["dayMapImage", "nightMapImage", "normalSpecularImage"].map(n => findChild(r.view, n));
            const check = kind => {
                if (kind === "frame")
                    rec.frames += 1;
                if (r.effect.visible && r.effect.cloudsOn === 0 && r.layer.effectiveMode !== "off")
                    rec.events.push(kind + " (ready " + r.view.ready + ", cloud map status " + r.layer.front.status + ")");
            };
            const onVisible = () => check("visibleChanged");
            const onReady = () => check("readyChanged");
            const onMapStatus = () => {
                if (rec.mapsReady === null && maps.every(m => m.status === Image.Ready))
                    rec.mapsReady = { cloudReady: r.layer.front.status === Image.Ready };
            };
            r.effect.visibleChanged.connect(onVisible);
            r.view.readyChanged.connect(onReady);
            for (const m of maps)
                m.statusChanged.connect(onMapStatus);
            testCase.frameCheck = check;
            animatingWatch.target = r.view.Window.window;
            rec.stop = () => {
                animatingWatch.target = null;
                testCase.frameCheck = null;
                r.effect.visibleChanged.disconnect(onVisible);
                r.view.readyChanged.disconnect(onReady);
                for (const m of maps)
                    m.statusChanged.disconnect(onMapStatus);
            };
            return rec;
        }

        // --- One conditional GET per window ---------------------------------------------------------

        function test_checksPerWindow() {
            const p = "window";
            control(p, { etag: "\"a\"", body: "map1" });
            const start = t0 + 10 * minute;
            const r = create(p, start);
            expectRequests(p, 1, "start-up");
            compare(requests(p), "4096x2048 - 200", "one GET without a condition");
            tryVerify(() => showsVersion(r, "\"a\"") && r.view.ready, 10000, "the live map is shown");
            compare(r.view.liveCloudsLastCheckMs, start);
            verify(r.layer.shownPicture.packed);
            compare(r.layer.front.sourceSize, Qt.size(1024, 144), "the packed picture");
            compare(r.effect.cloudTexSize, Qt.vector2d(1024, 512), "the whole map's size");
            compare(r.effect.cloudPack.w, 1);

            setTime(r, t0 + 100 * minute);
            expectRequests(p, 1, "later in the same window");
            setTime(r, t0 + windowMs + offset - minute);
            expectRequests(p, 1, "next window before the offset");

            // The same version: 304, and only the redraw of the clock change itself.
            let count = begin(r);
            const due = t0 + windowMs + offset;
            setTime(r, due);
            expectRequests(p, 2, "next window at the offset");
            compare(serverLog(p)[1].status, 304);
            compare(serverLog(p)[1].ifNoneMatch, "\"a\"");
            tryVerify(() => r.view.liveCloudsLastCheckMs === due, 5000, "the check succeeded");
            wait(200);
            compare(count.updates(), 1, "an unchanged map causes no redraw");

            // A new version: one GET, answered after the clock change's frame, then exactly one update and one frame.
            control(p, { etag: "\"b\"", body: "map2", holdMap: true });
            setTime(r, t0 + 2 * windowMs + offset);
            tryVerify(() => serverLog(p).length === 3, 5000);
            count = begin(r);
            control(p, { holdMap: false });
            tryVerify(() => showsVersion(r, "\"b\""), 5000, "the new map is shown");
            // First its own frame: the drain's request would otherwise join it on a busy machine.
            tryVerify(() => count.frames() > 0, 30000, "the new map's frame");
            drainFrames(r.view.Window.window);
            wait(200);
            compare(count.updates(), 1, "one update per new map");
            compare(count.frames(), 2, "its frame and the drain's");
            compare(requests(p), "4096x2048 - 200, 4096x2048 a 304, 4096x2048 a 200");
        }

        function test_conditionIgnored_data() {
            return [{ tag: "with an ETag", etag: "\"a\"" }, { tag: "without an ETag", etag: "" }];
        }

        // A server that sends the same version again: nothing changes, and with an ETag the client cuts the transfer short.
        function test_conditionIgnored(data) {
            const p = data.etag ? "ignores" : "ignoresnotag";
            control(p, { etag: data.etag, ignoreCondition: true });
            const r = create(p, t0 + 5 * minute);
            tryVerify(() => showsVersion(r, data.etag) && r.view.ready, 10000, "the live map is shown");
            const front = r.layer.front, id = r.layer.shownPicture.id, due = t0 + windowMs + offset;
            control(p, { holdMap: true, slowMs: data.etag ? 1000 : 0 });
            setTime(r, due);
            tryVerify(() => serverLog(p).length === 2, 5000);
            const count = begin(r);
            control(p, { holdMap: false });
            tryVerify(() => r.view.liveCloudsLastCheckMs === due, 5000, "the check succeeded");
            wait(1300);
            compare(count.updates(), 0, "no update");
            compare(count.frames(), 0, "no frame");
            compare(r.layer.front, front);
            compare(r.layer.shownPicture.id, id);
            const last = serverLog(p)[1];
            compare(last.status, 200);
            compare(last.sent, !data.etag, "the whole map was sent only without an ETag");
            compare(failures(p), 0);
        }

        // --- Which map -----------------------------------------------------------------------------------

        function test_mapPerView_data() {
            return [
                { tag: "wholeEarth", map: "4096x2048" }, { tag: "farOut", map: "4096x2048" }, { tag: "earthMoon", map: "4096x2048" },
                { tag: "sideView", map: "8192x4096" }, { tag: "sideViewMirrored", map: "8192x4096" }, { tag: "closeUp", map: "8192x4096" },
                { tag: "horizon", map: "8192x4096" }
            ];
        }

        function test_mapPerView(data) {
            const p = "map" + data.tag;
            const r = create(p, t0 + 5 * minute, { view: data.tag });
            tryVerify(() => showsVersion(r, "\"map1\""), 10000);
            expectRequests(p, 1, data.tag);
            compare(requests(p), data.map + " - 200");
        }

        // A flight asks at its start for the map it ends on, and for nothing on the way.
        function test_flight() {
            const p = "flight";
            const r = create(p, t0 + 5 * minute, { view: "farOut" });
            tryVerify(() => showsVersion(r, "\"map1\"") && r.view.ready, 10000);
            for (const [view, count] of [["wholeEarth", 1], ["closeUp", 2], ["horizon", 2], ["farOut", 2], ["sideView", 2]]) {
                r.view.view = view;
                tryVerify(() => r.view.flying, 5000, "the flight to " + view);
                tryVerify(() => !r.view.flying, 30000, "the flight ends");
                expectRequests(p, count, view);
                tryVerify(() => showsVersion(r, "\"map1\"", count > 1 ? path8k : path4k), 5000, view + "'s map");
            }
            compare(requests(p), "4096x2048 - 200, 8192x4096 - 200");
        }

        // --- Pause ------------------------------------------------------------------------------

        function test_pause() {
            const p = "pause";
            control(p, { etag: "\"a\"" });
            const r = create(p, t0 + 5 * minute);
            expectRequests(p, 1, "start-up");
            tryVerify(() => showsVersion(r, "\"a\""), 10000);

            r.view.pauseRequested = true;
            verify(r.view.paused);
            setTime(r, t0 + windowMs + offset + 5 * minute);
            expectRequests(p, 1, "past the due time while paused");
            verify(!r.layer.checkTimerRunning, "check timer runs while paused");
            verify(!r.layer.requestTimerRunning, "request timer runs while paused");

            // Resume before the due time: nothing.
            setTime(r, t0 + windowMs + offset - 10 * minute);
            r.view.pauseRequested = false;
            expectRequests(p, 1, "resume before the due time");

            // Resume after the due time: exactly one check.
            r.view.pauseRequested = true;
            setTime(r, t0 + windowMs + offset + 10 * minute);
            r.view.pauseRequested = false;
            expectRequests(p, 2, "resume after the due time");

            // A pause during a transfer aborts it without counting a failure or a check.
            control(p, { etag: "\"b\"", body: "map2", slowMs: 10000 });
            setTime(r, t0 + 2 * windowMs + offset);
            tryVerify(() => serverLog(p).length === 3 && serverLog(p)[2].status === 200, 5000, "the transfer has begun");
            verify(r.layer.requestTimerRunning, "the request timer runs while the request is in flight");
            r.view.pauseRequested = true;
            verify(!r.layer.requestTimerRunning);
            tryVerify(() => Clouds.sharedHub.inFlight() === null, 5000, "the worker has answered the abort");
            compare(failures(p), 0, "an abort is not a failure");
            verify(showsVersion(r, "\"a\""));
            const lastCheck = r.view.liveCloudsLastCheckMs;
            control(p, { slowMs: 0 });
            r.view.pauseRequested = false;
            expectRequests(p, 4, "one new request after the resume");
            verify(!serverLog(p)[2].sent, "the transfer ended at the abort");
            tryVerify(() => showsVersion(r, "\"b\""), 5000, "the new map");
            compare(r.view.liveCloudsLastCheckMs, t0 + 2 * windowMs + offset);
            verify(lastCheck < r.view.liveCloudsLastCheckMs);
        }

        // --- Backoff ----------------------------------------------------------------------------

        function test_backoff() {
            const p = "backoff";
            control(p, { status: 500 });
            const start = t0 + 5 * minute;
            const r = create(p, start, { liveCloudRequestTimeoutMs: 1000 });
            expectRequests(p, 1, "first attempt");
            tryVerify(() => failures(p) === 1, 5000);
            let t = start;
            let count = 1;
            for (const gap of [1, 2, 4, 8, 16, 32, 60, 60]) {
                t += gap * minute;
                setTime(r, t - 1000);
                expectRequests(p, count, "just before the retry after " + gap + " min");
                setTime(r, t);
                count++;
                expectRequests(p, count, "the retry after " + gap + " min");
                tryVerify(() => failures(p) === count, 5000, "failure " + count + " recorded");
            }
            verify(!r.view.liveCloudsShown);
            verify(isNaN(r.view.liveCloudsLastCheckMs));

            // A request that is not answered within the time limit is a failure too.
            control(p, { status: 200, hang: true });
            t += 60 * minute;
            setTime(r, t);
            count++;
            expectRequests(p, count, "the hanging retry");
            tryVerify(() => failures(p) === count, 5000, "the time-out counts as a failure");

            // Recovery: success, then the window schedule.
            control(p, { hang: false, etag: "\"a\"" });
            t += 60 * minute;
            setTime(r, t);
            count++;
            expectRequests(p, count, "the successful retry");
            tryVerify(() => showsVersion(r, "\"a\"") && r.view.liveCloudsLastCheckMs === t, 5000);
            compare(failures(p), 0);
            const next = (Math.floor(t / windowMs) + 1) * windowMs + offset;
            setTime(r, next - 1000);
            expectRequests(p, count, "before the next window's check");
            setTime(r, next);
            expectRequests(p, count + 1, "the next window's check");
        }

        function test_cutTransfer() {
            const p = "cut";
            control(p, { etag: "\"a\"" });
            const r = create(p, t0 + 5 * minute);
            tryVerify(() => showsVersion(r, "\"a\""), 10000);
            control(p, { etag: "\"b\"", body: "map2", cut: true });
            const due = t0 + windowMs + offset;
            setTime(r, due);
            tryVerify(() => failures(p) === 1, 5000, "the cut transfer is a failure");
            verify(showsVersion(r, "\"a\""), "the live map stays");
            control(p, { cut: false });
            setTime(r, due + minute);
            tryVerify(() => showsVersion(r, "\"b\""), 5000, "the retry brings the map");
            // The hub's own requests: Qt can send one of them again by itself when its connection closes.
            compare(Clouds.sharedHub.requestLog.filter(e => e.url === liveUrl(p)).map(e => e.ifNoneMatch).join(), ",\"a\",\"a\"");
            compare(failures(p), 0);
        }

        // Nothing listens there, as on the lock screen, whose requests are all refused.
        function test_refusedPort() {
            failOnWarning(/CloudLayer|clouds|worker/);
            const url = "http://127.0.0.1:9/images/";
            const r = create("refused", t0 + 5 * minute, { liveCloudsBaseUrl: url });
            tryVerify(() => {
                const s = Clouds.sharedHub.urlState(Clouds.liveImageUrl(url, "4096x2048"));
                return s !== null && s.failures === 1;
            }, 10000, "the request failed");
            tryVerify(() => showsBundled(r) && r.view.ready, 10000, "the bundled map is shown");
        }

        // --- Bundled map as stand-in, live map kept ------------------------------------------

        function test_bundledBeforeFirstLiveMap() {
            const p = "slow";
            control(p, { delayMs: 1500 });
            const r = create(p, t0 + 5 * minute);
            tryVerify(() => showsBundled(r) && r.view.ready, 10000, "the globe is shown with the bundled map");
            compare(r.effect.cloudsOn, 1);
            tryVerify(() => showsVersion(r, "\"map1\""), 10000, "the live map follows");
        }

        function test_bundledWhileFailingFromTheStart() {
            const p = "failing";
            control(p, { status: 503 });
            const r = create(p, t0 + 5 * minute);
            expectRequests(p, 1, "the failing check");
            tryVerify(() => failures(p) === 1 && showsBundled(r), 5000);
            compare(r.effect.cloudsOn, 1);
        }

        function test_liveMapKeptThroughFailures() {
            const p = "kept";
            control(p, { etag: "\"a\"" });
            const r = create(p, t0 + 5 * minute);
            tryVerify(() => showsVersion(r, "\"a\""), 10000);
            const front = r.layer.front;

            control(p, { status: 500 });
            const due = t0 + windowMs + offset;
            setTime(r, due);
            expectRequests(p, 2, "the failing check");
            tryVerify(() => failures(p) === 1, 5000);
            verify(showsVersion(r, "\"a\""), "the live map stays after an HTTP error");
            compare(r.layer.front, front);
        }

        // --- Files that cannot be packed or shown ---------------------------------------------------------

        function test_unusable_data() {
            return [
                { tag: "no JPEG, first", body: "garbage", first: true, reason: "not a JPEG file" },
                { tag: "truncated, first", body: "truncated", first: true, reason: "the JPEG is cut off" },
                { tag: "no JPEG, later", body: "garbage", first: false, reason: "not a JPEG file" },
                { tag: "truncated, later", body: "truncated", first: false, reason: "the JPEG is cut off" }
            ];
        }

        // An unusable file is transferred once in three windows; what was shown before stays.
        function test_unusable(data) {
            const p = "unusable" + data.body + data.first;
            expectOneRefusal(liveUrl(p), "not used: " + data.reason);
            if (!data.first)
                control(p, { etag: "\"a\"" });
            else
                control(p, { etag: "\"bad\"", body: data.body });
            const r = create(p, t0 + 5 * minute);
            const stays = () => data.first ? showsBundled(r) : showsVersion(r, "\"a\"");
            tryVerify(() => stays() && r.view.ready, 10000);
            expectRequests(p, 1, "start-up");
            control(p, { etag: "\"bad\"", body: data.body });
            const count = begin(r);
            for (let k = 1; k <= 3; ++k) {
                setTime(r, t0 + k * windowMs + offset);
                expectRequests(p, k + 1, "window " + k);
                verify(stays(), "window " + k);
            }
            compare(count.updates(), 3, "only the clock changes redraw");
            compare(requests(p), (data.first ? "4096x2048 - 200, 4096x2048 bad 304" : "4096x2048 - 200, 4096x2048 a 200")
                + ", 4096x2048 bad 304, 4096x2048 bad 304");
            compare(failures(p), 0, "no backoff");
            if (data.first)
                verify(isNaN(r.view.liveCloudsLastCheckMs));
            else
                compare(r.view.liveCloudsLastCheckMs, t0 + 5 * minute);
            compare(r.layer.back.status, Image.Null, "the file is not held");
        }

        function test_wholeMap_data() {
            return [{ tag: "2048x1024", body: "whole", width: 2048 }, { tag: "8192x4096", body: "large", width: 4096 }];
        }

        // A map that cannot be packed is shown whole, at most as 4096x2048 texels.
        function test_wholeMap(data) {
            const p = "whole" + data.width;
            expectOneRefusal(liveUrl(p, path8k), "held whole: not a baseline JPEG of 8 bits in one scan");
            control(p, { etag: "\"a\"", body: data.body });
            const r = create(p, t0 + 5 * minute, { view: "closeUp" });
            tryVerify(() => showsVersion(r, "\"a\"", path8k) && r.view.ready, 20000, "the live map is shown");
            verify(!r.layer.shownPicture.packed);
            compare(r.layer.front.sourceSize, Qt.size(data.width, data.width / 2));
            compare(r.layer.front.implicitWidth, data.width, "the decoded picture");
            compare(r.effect.cloudTexSize, Qt.vector2d(data.width, data.width / 2));
            compare(r.effect.cloudPack.w, 0);
            compare(r.effect.cloudsOn, 1);
            // A map that can be packed again uses its own size.
            control(p, { etag: "\"b\"", body: "map1" });
            for (const k of [1, 2]) {
                control(p, { etag: "\"b" + k + "\"", body: "map" + k });
                setTime(r, t0 + k * windowMs + offset);
                tryVerify(() => showsVersion(r, "\"b" + k + "\""), 5000);
                compare(r.layer.front.sourceSize, Qt.size(1024, 144));
            }
        }

        // --- Swap -------------------------------------------------------------------------------

        function test_swap() {
            const p = "swap";
            control(p, { etag: "\"a\"", body: "map1" });
            const r = create(p, t0 + 5 * minute);
            tryVerify(() => showsVersion(r, "\"a\"") && r.view.ready, 10000);
            const before = r.layer.front;
            const fronts = [];
            const recordFront = () => fronts.push(r.layer.front.status);
            r.layer.frontChanged.connect(recordFront);
            frameSpy.target = r.view.Window.window;
            frameSpy.clear();
            cloudsOnSpy.target = r.effect;
            cloudsOnSpy.clear();

            control(p, { etag: "\"b\"", body: "map2" });
            setTime(r, t0 + windowMs + offset);
            tryVerify(() => showsVersion(r, "\"b\""), 5000);
            tryVerify(() => frameSpy.count > 0, 5000, "frames were rendered across the swap");
            compare(cloudsOnSpy.count, 0, "the shader's cloud map was never missing");
            compare(r.effect.cloudsOn, 1);
            verify(fronts.length > 0 && fronts.every(s => s === Image.Ready), "the front image changed to a non-ready image: "
                + JSON.stringify(fronts));
            verify(r.layer.front !== before, "the images swapped");
            compare(before.source.toString(), "", "the previous map's image is released");
            compare(before.status, Image.Null);
            compare(before.parent, null, "and out of the window");
            r.layer.frontChanged.disconnect(recordFront);
        }

        // --- Two instances ----------------------------------------------------------------------

        Item {
            id: pair
            width: 192
            height: 108
            Item { id: left; width: 96; height: 108 }
            Item { id: right; x: 96; width: 96; height: 108 }
        }

        function test_severalViewsOneDownload() {
            const p = "two";
            control(p, { etag: "\"a\"" });
            pair.parent = root;
            const a = create(p, t0 + 5 * minute, null, left);
            const b = create(p, t0 + 5 * minute, null, right);
            tryVerify(() => showsVersion(a, "\"a\"") && showsVersion(b, "\"a\""), 10000, "both views show the live map");
            expectRequests(p, 1, "two views");
            const c = create(p, t0 + 5 * minute, null, right);
            tryVerify(() => showsVersion(c, "\"a\""), 10000, "a third view shows the live map");
            compare(c.layer.shownPicture.id, a.layer.shownPicture.id);
            expectRequests(p, 1, "a third view");

            const d = create(p, t0 + 5 * minute, { view: "closeUp" });
            tryVerify(() => showsVersion(d, "\"a\""), 10000, "the close view shows the live map");
            expectRequests(p, 2, "the close view");
            compare(requests(p), "4096x2048 - 200, 8192x4096 - 200");
            pair.parent = null;
        }

        // --- One file for both sizes -----------------------------------------------------------------

        // The requests whose answer was sent completely, as "<resolution> <status>", comma-separated.
        function completed(prefix) {
            return serverLog(prefix).filter(e => e.sent).map(e => e.path.replace(/^.*images\/([0-9x]+)\/.*$/, "$1") + " " + e.status).join(", ");
        }

        // The view shows the 8192x4096 map's version, decoded at its own size or at half of it.
        function showsLarge(r, etag, half) {
            const p = r.layer.shownPicture, scale = half ? 2 : 1;
            return showsVersion(r, etag, path8k) && r.layer.front.implicitWidth === p.width / scale && r.layer.front.implicitHeight === p.height / scale;
        }

        function test_nearAndFar_data() {
            return [{ tag: "near first", first: "closeUp", second: "wholeEarth" }, { tag: "far first", first: "wholeEarth", second: "closeUp" }];
        }

        function test_nearAndFar(data) {
            const p = "mixed" + data.first, start = t0 + 5 * minute;
            control(p, { etag: "\"a\"", slowMs: 1000 });
            pair.parent = root;
            const views = {};
            views[data.first] = create(p, start, { view: data.first }, left);
            tryVerify(() => serverLog(p).length === 1 && serverLog(p)[0].status === 200, 5000, "the first transfer has begun");
            views[data.second] = create(p, start, { view: data.second }, right);
            const near = views.closeUp, far = views.wholeEarth;
            tryVerify(() => showsLarge(near, "\"a\"", false) && showsLarge(far, "\"a\"", true), 15000, "both show the one file");
            compare(far.effect.cloudTexSize, Qt.vector2d(512, 256), "the whole map's size as it is decoded");
            compare(far.effect.cloudPack, Qt.vector4d(32, 72, 60, 1));
            compare(completed(p), "8192x4096 200");
            expectRequests(p, data.first === "closeUp" ? 1 : 2, "no other request");
            compare(failures(p, path4k) <= 0 && failures(p, path8k) === 0, true, "no failure");

            // The next window's version: one request, and one update for each view.
            control(p, { etag: "\"b\"", body: "map2", slowMs: 0, holdMap: true });
            const requested = serverLog(p).length;
            for (const r of [far, near])
                setTime(r, t0 + windowMs + offset);
            tryVerify(() => serverLog(p).length === requested + 1, 5000);
            const counts = [begin(near), begin(far)];
            control(p, { holdMap: false });
            tryVerify(() => showsLarge(near, "\"b\"", false) && showsLarge(far, "\"b\"", true), 10000, "both show the new version");
            wait(300);
            compare(counts.map(c => c.updates()), [1, 1], "one update for each view");
            compare(completed(p), "8192x4096 200, 8192x4096 200");

            // The near view goes: nothing more in this window, then only the smaller map.
            near.view.cloudMode = "off";
            setTime(far, t0 + 2 * windowMs - minute);
            expectRequests(p, requested + 1, "the rest of the window");
            verify(showsLarge(far, "\"b\"", true));
            control(p, { etag: "\"c\"", body: "map1" });
            setTime(far, t0 + 2 * windowMs + offset);
            tryVerify(() => showsVersion(far, "\"c\"", path4k), 5000, "the smaller map");
            compare(completed(p), "8192x4096 200, 8192x4096 200, 4096x2048 200");
            compare(far.layer.front.implicitWidth, 1024, "at its own size");
            pair.parent = null;
        }

        // Two close views, one with the finest map switched off: one download, of the 8192x4096 map; that view shows it at
        // half its size.
        function test_nearWithoutTheFinestMap() {
            const p = "mixedoff";
            control(p, { etag: "\"a\"" });
            pair.parent = root;
            const on = create(p, t0 + 5 * minute, { view: "closeUp" }, left);
            const off = create(p, t0 + 5 * minute, { view: "closeUp", fineClouds: false }, right);
            tryVerify(() => showsLarge(on, "\"a\"", false) && showsLarge(off, "\"a\"", true), 15000, "both show the one file");
            compare(on.layer.front.implicitWidth, 2 * off.layer.front.implicitWidth);
            compare(on.layer.front.implicitHeight, 2 * off.layer.front.implicitHeight);
            wait(250);
            compare(completed(p), "8192x4096 200", "one download");
            verify(on.view.ready && off.view.ready);
            pair.parent = null;
        }

        // Whole Earth, Close-up and back, again and again: the 8192x4096 map serves both.
        function test_farAndNearInOneView() {
            const p = "tofro", r = create(p, t0 + 5 * minute);
            tryVerify(() => showsVersion(r, "\"map1\"", path4k) && r.view.ready, 10000);
            const rec = watchEarthWithoutClouds(r);
            for (const view of ["closeUp", "wholeEarth", "closeUp", "wholeEarth"]) {
                r.view.view = view;
                tryVerify(() => showsLarge(r, "\"map1\"", view === "wholeEarth"), 10000, view);
                tryVerify(() => !r.view.flying, 30000, "the flight ends");
            }
            rec.stop();
            compare(JSON.stringify(rec.events), "[]", "never without clouds");
            expectRequests(p, 2, "one request for each map");
            compare(completed(p), "4096x2048 200, 8192x4096 200");
        }

        // A map that cannot be packed: one decoded picture for both views.
        function test_nearAndFarWholeMap() {
            const p = "mixedwhole";
            expectOneRefusal(liveUrl(p, path8k), "held whole: not a baseline JPEG of 8 bits in one scan");
            control(p, { body: "large" });
            pair.parent = root;
            const near = create(p, t0 + 5 * minute, { view: "closeUp" }, left), far = create(p, t0 + 5 * minute, null, right);
            for (const r of [near, far]) {
                tryVerify(() => showsVersion(r, "\"map1\"", path8k), 20000, "the map is shown");
                compare(r.layer.front.sourceSize, Qt.size(4096, 2048));
                compare(r.effect.cloudPack.w, 0);
            }
            expectRequests(p, 1, "one request");
            pair.parent = null;
        }

        // The larger map fails: the far view has its own, and shares the larger one's new version after the recovery.
        function test_nearAndFarFailing() {
            const p = "mixedfailing";
            control(p, { failSize: "8192x4096" });
            pair.parent = root;
            const near = create(p, t0 + 5 * minute, { view: "closeUp" }, left), far = create(p, t0 + 5 * minute, null, right);
            tryVerify(() => showsVersion(far, "\"map1\"", path4k), 10000, "its own map");
            verify(showsBundled(near));
            compare(completed(p), "8192x4096 503, 4096x2048 200");
            control(p, { failSize: "" });
            for (const r of [far, near])
                setTime(r, t0 + 6 * minute);
            tryVerify(() => showsLarge(near, "\"map1\"", false), 10000, "the retry");
            expectRequests(p, 3, "the retry only");
            verify(showsVersion(far, "\"map1\"", path4k), "no change within the window");
            control(p, { etag: "\"b\"", body: "map2" });
            for (const r of [far, near])
                setTime(r, t0 + windowMs + offset);
            tryVerify(() => showsLarge(near, "\"b\"", false) && showsLarge(far, "\"b\"", true), 10000, "the next version");
            expectRequests(p, 4, "one request for both");
            pair.parent = null;
        }

        // --- A newer smaller map and an older larger one -----------------------------------------------

        // The 8192x4096 map is checked late in the window, the 4096x2048 one at offset.
        readonly property real lateOffset: 120 * minute
        readonly property real due: t0 + windowMs + lateOffset

        // The two ways into a view that wants the larger map: large(r) and small(r) turn to either map.
        readonly property var waysIn: ({
                "close view": {
                    large: r => { r.view.view = "closeUp"; },
                    small: r => { r.view.view = "wholeEarth"; }
                },
                "switch": {
                    large: r => { r.view.fineClouds = true; },
                    small: r => { r.view.fineClouds = false; }
                }
            })

        // A view that got the larger map "a" in window 0 and, wanting the smaller one, that map's "b" in window 1, both with
        // their own check offsets. The clock stands at the smaller map's check. A new version needs another body: the hub
        // takes the same one for the version held.
        function newerSmall(p, way, props, parentItem) {
            control(p, { etag: "\"a\"", body: "map1" });
            const r = create(p, t0 + 5 * minute, Object.assign({ view: "closeUp", liveCloudCheckOffsetMs: lateOffset }, props || {}), parentItem);
            tryVerify(() => showsLarge(r, "\"a\"", false) && r.view.ready, 10000, "the larger map");
            r.view.liveCloudCheckOffsetMs = offset;
            waysIn[way].small(r);
            tryVerify(() => showsLarge(r, "\"a\"", true) && !r.view.flying, 30000, "the same at half its size");
            control(p, { etag: "\"b\"" });
            setTime(r, t0 + windowMs + offset);
            tryVerify(() => showsVersion(r, "\"b\"", path4k), 10000, "the newer smaller map");
            compare(requests(p), "8192x4096 - 200, 4096x2048 - 200");
            return r;
        }

        // Records every live map the view shows from here on, as "<resolution> <etag> <width decoded>".
        function recordShown(r) {
            const list = [];
            r.layer.shownPictureChanged.connect(() => {
                const s = r.layer.shownPicture;
                list.push(s === null ? "none" : s.url.replace(/^.*images\/([0-9x]+)\/.*$/, "$1") + " " + s.etag.replace(/"/g, "") + " " + s.decoded);
            });
            return list;
        }

        function test_olderLargerMap_data() {
            const rows = [];
            for (const way of ["close view", "switch"])
                for (const answer of ["new version", "unchanged", "failure"])
                    rows.push({ tag: way + ", " + answer, way: way, answer: answer });
            return rows;
        }

        function test_olderLargerMap(data) {
            const p = "older" + (data.way === "switch" ? "switch" : "view") + data.answer.replace(" ", "");
            const r = newerSmall(p, data.way), held = Clouds.sharedHub.urlState(liveUrl(p, path8k)).picture.id, stays = () => showsVersion(r, "\"b\"", path4k);
            const shown = recordShown(r), rec = watchEarthWithoutClouds(r);
            setTime(r, t0 + windowMs + 30 * minute);
            waysIn[data.way].large(r);
            if (data.way === "close view")
                tryVerify(() => r.view.flying, 5000, "the flight");
            tryVerify(() => !r.view.flying, 30000, "the flight ends");
            expectRequests(p, 2, "no request because of the wait");
            verify(stays(), "the newer smaller map stays");
            setTime(r, due - minute);
            expectRequests(p, 2, "before the larger map's own check");

            const large = r.layer.shownPicture.decoded;
            control(p, Object.assign({ holdMap: true }, { "new version": { etag: "\"c\"", body: "map2" }, unchanged: { etag: "\"a\"" },
                failure: { failSize: "8192x4096" } }[data.answer]));
            setTime(r, due);
            tryVerify(() => serverLog(p).length === 3, 5000, "the larger map's check");
            compare(serverLog(p)[2].path.endsWith(path8k), true);
            compare(serverLog(p)[2].ifNoneMatch, "\"a\"");
            const count = begin(r);
            verify(stays(), "until the answer");
            control(p, { holdMap: false });
            if (data.answer === "failure") {
                tryVerify(() => failures(p, path8k) === 1, 5000, "the check failed");
                wait(300);
                verify(stays(), "a failure leaves it");
                compare(count.updates(), 0);
                compare(count.frames(), 0);
                compare(shown.length, 0);
                control(p, { failSize: "", etag: "\"c\"", body: "map2" });
                setTime(r, due + minute);
            }
            const etag = data.answer === "unchanged" ? "a" : "c";
            tryVerify(() => showsLarge(r, "\"" + etag + "\"", false), 10000, "the larger map");
            compare(r.layer.shownPicture.id === held, data.answer === "unchanged", "the one held only when it is confirmed");
            if (data.answer !== "failure") {
                tryVerify(() => count.frames() > 0, 30000, "its frame");
                drainFrames(r.view.Window.window);
                wait(200);
                compare(count.updates(), 1, "one update");
                compare(count.frames(), 2, "its frame and the drain's");
            }
            rec.stop();
            compare(JSON.stringify(rec.events), "[]", "never without clouds");
            compare(shown.join(), "8192x4096 " + etag + " " + large, "shown from the wait on");
            expectRequests(p, data.answer === "failure" ? 4 : 3, "no other request");
        }

        function test_currentLargerMap_data() {
            const rows = [];
            for (const way of ["close view", "switch"])
                for (const held of ["same window", "later window"])
                    rows.push({ tag: way + ", " + held, way: way, held: held });
            return rows;
        }

        // The larger map held, which another view brought, comes from the window of the smaller one shown or from a later one.
        function test_currentLargerMap(data) {
            const p = "current" + (data.way === "switch" ? "switch" : "view") + data.held.replace(" ", ""), start = t0 + 5 * minute;
            control(p, { etag: "\"a\"", body: "map1" });
            pair.parent = root;
            const r = create(p, start, data.way === "switch" ? { view: "closeUp", fineClouds: false } : { view: "wholeEarth" }, left);
            tryVerify(() => showsVersion(r, "\"a\"", path4k) && r.view.ready, 10000, "the smaller map");
            control(p, { etag: "\"b\"", body: "map2" });
            const other = create(p, start, { view: "closeUp" }, right);
            tryVerify(() => showsLarge(other, "\"b\"", false), 10000, "the larger map of the same window");
            verify(showsVersion(r, "\"a\"", path4k));
            let etag = "\"b\"", count = 2;
            if (data.held === "later window") {
                etag = "\"c\"";
                count = 3;
                control(p, { etag: etag, body: "map1" });
                for (const x of [r, other])
                    setTime(x, t0 + windowMs + offset);
                tryVerify(() => showsLarge(other, etag, false) && showsLarge(r, etag, true), 10000, "the next window's larger map");
            }
            const shown = recordShown(r);
            waysIn[data.way].large(r);
            tryVerify(() => showsLarge(r, etag, false), 5000, "at once");
            tryVerify(() => !r.view.flying, 30000, "the flight ends");
            compare(shown.length, 1);
            expectRequests(p, count, "no request");
            pair.parent = null;
        }

        // A far view beside the waiting one: one request ends the wait, with one update of the waiting view only.
        function test_olderLargerMapBesideFarView() {
            const p = "olderbeside";
            pair.parent = root;
            const r = newerSmall(p, "close view", null, left), far = create(p, t0 + windowMs + offset, null, right);
            tryVerify(() => showsVersion(far, "\"b\"", path4k) && far.view.ready, 10000);
            r.view.view = "closeUp";
            tryVerify(() => r.view.flying, 5000);
            tryVerify(() => !r.view.flying, 30000, "the flight ends");
            for (const x of [far, r])
                setTime(x, due - minute);
            expectRequests(p, 2, "no request because of the wait");
            verify(showsVersion(r, "\"b\"", path4k));
            control(p, { etag: "\"c\"", body: "map2", holdMap: true });
            for (const x of [far, r])
                setTime(x, due);
            tryVerify(() => serverLog(p).length === 3, 5000);
            const counts = [begin(r), begin(far)];
            control(p, { holdMap: false });
            tryVerify(() => showsLarge(r, "\"c\"", false), 10000, "the wait ends");
            wait(300);
            compare(counts.map(c => c.updates()), [1, 0]);
            verify(showsVersion(far, "\"b\"", path4k), "no change within the window");
            expectRequests(p, 3, "one request for both");
            compare(requests(p).split(", ")[2], "8192x4096 a 200");
            pair.parent = null;
        }

        // The view that performs the transfer goes: another one that wants the map asks for it.
        function test_viewDestroyedDuringTransfer() {
            const p = "destroyed";
            control(p, { slowMs: 10000 });
            const a = create(p, t0 + 5 * minute);
            tryVerify(() => serverLog(p).length === 1 && serverLog(p)[0].status === 200, 5000);
            const b = create(p, t0 + 5 * minute);
            tryVerify(() => showsBundled(b), 10000);
            control(p, { slowMs: 0 });
            a.view.destroy();
            tryVerify(() => showsVersion(b, "\"map1\""), 10000, "the other view's map");
            compare(requests(p), "4096x2048 - 200, 4096x2048 - 200");
            verify(!serverLog(p)[0].sent);
        }

        // A view left during the download: the download ends, and its picture is there on the way back.
        function test_viewLeftDuringDownload() {
            const p = "left";
            const r = create(p, t0 + 5 * minute);
            tryVerify(() => showsVersion(r, "\"map1\"", path4k) && r.view.ready, 10000);
            control(p, { slowMs: 1500 });
            r.view.view = "closeUp";
            tryVerify(() => serverLog(p).length === 2 && serverLog(p)[1].status === 200, 5000, "the download has begun");
            r.view.view = "wholeEarth";
            tryVerify(() => serverLog(p)[1].sent && Clouds.sharedHub.inFlight() === null, 10000, "the download has ended");
            verify(showsVersion(r, "\"map1\"", path4k), "Whole Earth keeps its map");
            r.view.view = "closeUp";
            tryVerify(() => showsVersion(r, "\"map1\"", path8k), 5000, "the picture held");
            expectRequests(p, 2, "back in Close-up");
        }

        // --- Modes ------------------------------------------------------------------------------

        function test_modes() {
            const p = "modes";
            const r = create(p, t0 + 5 * minute);
            tryVerify(() => showsVersion(r, "\"map1\""), 10000);
            expectRequests(p, 1, "live");

            r.view.cloudMode = "off";
            compare(r.effect.cloudsOn, 1, "the picture changes only with the next update");
            verify(r.view.liveCloudsShown);
            tryCompare(r.effect, "cloudsOn", 0);
            const a = findChild(r.view, "cloudMapImageA"), b = findChild(r.view, "cloudMapImageB");
            compare(a.source.toString(), "");
            compare(b.source.toString(), "");
            compare(a.status, Image.Null, "off holds no cloud texture");
            compare(b.status, Image.Null, "off holds no cloud texture");
            verify(r.view.ready, "the globe stays shown");
            verify(!r.view.liveCloudsShown);
            setTime(r, t0 + 3 * windowMs);
            expectRequests(p, 1, "off");
            verify(!r.layer.checkTimerRunning && !r.layer.requestTimerRunning);

            r.view.cloudMode = "bundled";
            tryVerify(() => showsBundled(r), 5000);
            compare(r.effect.cloudsOn, 1);
            setTime(r, t0 + 6 * windowMs);
            expectRequests(p, 1, "bundled");
            verify(!r.layer.checkTimerRunning && !r.layer.requestTimerRunning);

            const q = "bundledonly";
            const s = create(q, t0 + 5 * minute, { cloudMode: "bundled" });
            tryVerify(() => s.layer.front.status === Image.Ready && s.view.ready, 10000);
            setTime(s, t0 + 4 * windowMs);
            expectRequests(q, 0, "a bundled view");
        }

        // --- Return to live clouds ------------------------------------------------------------
        // The whole fixture is larger than Qt's cache of unreferenced pictures, so a released map is not kept there (as
        // the real maps), and what is shown again comes from the hub.

        // Off or Built-in and back in the checked window: no request, and the live map without the bundled one between.
        function test_returnToLive_data() {
            return [{ tag: "off", mode: "off" }, { tag: "bundled", mode: "bundled" }];
        }

        function test_returnToLive(data) {
            const p = "return" + data.mode;
            control(p, { etag: "\"a\"", body: "whole" });
            const r = create(p, t0 + 5 * minute);
            tryVerify(() => showsVersion(r, "\"a\"") && r.view.ready, 10000, "the live map is shown");
            const id = r.layer.shownPicture.id;
            r.view.cloudMode = data.mode;
            tryVerify(() => data.mode === "off" ? !r.layer.cloudsOn : showsBundled(r), 5000, "the mode's map");
            setTime(r, t0 + 100 * minute);
            expectRequests(p, 1, data.mode + " later in the same window");

            const maps = [];
            const record = () => maps.push(r.view.liveCloudsShown ? "live" : r.layer.cloudsOn ? "bundled" : "none");
            r.layer.frontChanged.connect(record);
            r.view.cloudMode = "live";
            tryVerify(() => showsVersion(r, "\"a\""), 10000, "the live map is shown again");
            wait(200);
            r.layer.frontChanged.disconnect(record);
            compare(JSON.stringify(maps), "[\"live\"]", "no other map between");
            compare(r.layer.shownPicture.id, id);
            expectRequests(p, 1, "back to live in the checked window");
            compare(failures(p), 0);

            // The scheduled check is unchanged.
            setTime(r, t0 + windowMs + offset);
            expectRequests(p, 2, "the next window's check");
            compare(serverLog(p)[1].status, 304);
            verify(showsVersion(r, "\"a\""));

            // Two windows later the picture is no longer held, and the bundled map stands in until the live one is there.
            r.view.cloudMode = "off";
            tryCompare(r.effect, "cloudsOn", 0);
            setTime(r, t0 + 3 * windowMs + minute);
            control(p, { holdMap: true });
            r.view.cloudMode = "live";
            tryVerify(() => showsBundled(r), 5000);
            tryVerify(() => serverLog(p).length === 3, 5000);
            control(p, { holdMap: false });
            tryVerify(() => showsVersion(r, "\"a\""), 5000);
            compare(requests(p), "4096x2048 - 200, 4096x2048 a 304, 4096x2048 - 200");
        }

        // A live-cloud view showing Mars makes no request and holds no cloud map, also past a window's
        // check; a live Earth view switched to Mars stops, and back to the Earth it resumes.
        function test_otherBody() {
            const p = "otherbody";
            control(p, { etag: "\"a\"", body: "whole" });
            const mars = create(p, t0 + 5 * minute, { body: "mars" });
            tryVerify(() => mars.view.ready && mars.view.shownBody === "mars", 10000, "Mars is shown");
            setTime(mars, t0 + offset + minute);
            setTime(mars, t0 + windowMs + offset + minute);
            wait(500);
            compare(JSON.stringify(serverLog(p)), "[]", "no request for Mars");
            compare(findChild(mars.view, "cloudMapImageA").status, Image.Null);
            compare(findChild(mars.view, "cloudMapImageB").status, Image.Null);
            verify(!mars.layer.active, "Mars's cloud layer is out of the live-cloud hub");

            const q = "otherbodyswitch";
            control(q, { etag: "\"a\"", body: "whole" });
            const r = create(q, t0 + 5 * minute);
            expectRequests(q, 1, "start-up");
            tryVerify(() => showsVersion(r, "\"a\"") && r.view.ready, 10000, "the live map is shown");
            r.view.body = "mars";
            tryVerify(() => r.view.ready && r.view.shownBody === "mars", 10000, "Mars is shown");
            compare(findChild(r.view, "cloudMapImageA").status, Image.Null);
            compare(findChild(r.view, "cloudMapImageB").status, Image.Null);
            verify(!r.view.liveCloudsShown);
            setTime(r, t0 + 100 * minute);
            expectRequests(q, 1, "Mars later in the same window");

            // The picture held comes back at once, without the bundled map between and with no moment without clouds.
            const rec = watchEarthWithoutClouds(r), maps = [];
            const record = () => maps.push(r.view.liveCloudsShown);
            r.layer.frontChanged.connect(record);
            r.view.body = "earth";
            tryVerify(() => showsVersion(r, "\"a\"") && r.view.ready, 10000, "the live map is shown again");
            wait(200);
            r.layer.frontChanged.disconnect(record);
            rec.stop();
            compare(JSON.stringify(rec.events), "[]", "the Earth was drawn or shown without clouds");
            compare(JSON.stringify(maps), "[true]", "no other map between");
            expectRequests(q, 1, "back to the Earth in the checked window");
        }

        // Every Image in the object tree under item (children and resources): [{ name, source }].
        function images(item, out) {
            const result = out ? out : [];
            if (!item)
                return result;
            if (item.source !== undefined && item.status !== undefined && item.sourceSize !== undefined)
                result.push({ name: String(item.objectName), source: String(item.source) });
            const kids = [];
            if (item.children)
                for (let i = 0; i < item.children.length; ++i)
                    kids.push(item.children[i]);
            if (item.resources)
                for (let i = 0; i < item.resources.length; ++i)
                    kids.push(item.resources[i]);
            for (const kid of kids)
                images(kid, result);
            return result;
        }

        // The Sun shown with live clouds and the Sun's live image off (EarthView's default; its requests
        // are tested in tst_sunimage.qml): no request in three windows, no cloud map, out of the hub, and
        // every image of the view a local file. A live Earth switched to the Sun makes no request; back to
        // the Earth the requests resume.
        function test_sun() {
            const p = "sun";
            control(p, { etag: "\"a\"", body: "whole" });
            const hubBefore = Clouds.sharedHub.requestLog.length;
            const sun = create(p, t0 + 5 * minute, { body: "sun" });
            verify(!sun.view.sunLiveImage, "the Sun's live image is off by default");
            tryVerify(() => sun.view.ready && sun.view.shownBody === "sun", 10000, "the Sun is shown");
            for (let k = 0; k < 3; ++k) {
                setTime(sun, t0 + k * windowMs + offset + minute);
                wait(300);
            }
            compare(JSON.stringify(serverLog(p)), "[]", "no request for the Sun");
            compare(Clouds.sharedHub.requestLog.length, hubBefore, "the hub made no request of any URL");
            compare(findChild(sun.view, "cloudMapImageA").status, Image.Null);
            compare(findChild(sun.view, "cloudMapImageB").status, Image.Null);
            verify(!sun.layer.active, "the Sun's cloud layer is out of the live-cloud hub");
            compare(sun.layer.effectiveMode, "off");
            const all = images(sun.view);
            verify(all.length >= 8, all.length + " images in the view");
            for (const image of all)
                verify(image.source === "" || /^(file|qrc):/.test(image.source), image.name + " loads " + image.source);
            const loaded = all.filter(i => i.source !== "").map(i => i.name);
            console.log("clouds: the Sun's view holds " + all.length + " images, with a source: "
                + (loaded.length > 0 ? loaded.join(",") : "none"));

            const q = "sunswitch";
            control(q, { etag: "\"a\"", body: "whole" });
            const r = create(q, t0 + 5 * minute);
            expectRequests(q, 1, "start-up");
            tryVerify(() => showsVersion(r, "\"a\"") && r.view.ready, 10000, "the live map is shown");
            r.view.body = "sun";
            tryVerify(() => r.view.ready && r.view.shownBody === "sun", 10000, "the Sun is shown");
            compare(findChild(r.view, "cloudMapImageA").status, Image.Null);
            compare(findChild(r.view, "cloudMapImageB").status, Image.Null);
            verify(!r.view.liveCloudsShown);
            setTime(r, t0 + 100 * minute);
            expectRequests(q, 1, "the Sun later in the same window");

            // The picture held comes back at once, without the bundled map between and with no moment without clouds.
            const rec = watchEarthWithoutClouds(r), maps = [];
            const record = () => maps.push(r.view.liveCloudsShown);
            r.layer.frontChanged.connect(record);
            r.view.body = "earth";
            tryVerify(() => showsVersion(r, "\"a\"") && r.view.ready, 10000, "the live map is shown again");
            wait(200);
            r.layer.frontChanged.disconnect(record);
            rec.stop();
            compare(JSON.stringify(rec.events), "[]", "the Earth was drawn or shown without clouds");
            compare(JSON.stringify(maps), "[true]", "no other map between");
            expectRequests(q, 1, "back to the Earth in the checked window");
        }

        // --- Return to the Earth: the globe waits for its cloud map -----------------------------
        // The bundled map comes from the loopback server (the whole fixture, so a released map is not
        // kept in Qt's pixmap cache and its reload reaches the server). On the return from Mars it is
        // delayed, so it finishes loading after the three (small, local) Earth maps. With live clouds the picture held
        // is shown instead.

        function test_returnToEarthWaitsForClouds_data() {
            return [{ tag: "bundled", mode: "bundled" }, { tag: "live", mode: "live" }, { tag: "off", mode: "off" }];
        }

        function test_returnToEarthWaitsForClouds(data) {
            const p = "returnwait" + data.mode;
            const pb = p + "-bundled";
            control(p, { etag: "\"a\"", body: "whole" });
            control(pb, { body: "whole" });
            const r = create(p, t0 + 5 * minute, { cloudMode: data.mode, bundledCloudMap: liveUrl(pb) });
            const clouds = data.mode !== "off";
            tryVerify(() => r.view.ready && (!clouds || r.layer.front.status === Image.Ready), 10000, "the Earth is shown");
            const live = data.mode === "live";
            if (data.mode === "live")
                tryVerify(() => showsVersion(r, "\"a\""), 10000, "the live map is shown");

            r.view.body = "mars";
            tryVerify(() => r.view.ready && r.view.shownBody === "mars" && !r.view.bodySwitchPending, 10000, "Mars is shown");
            const a = findChild(r.view, "cloudMapImageA"), b = findChild(r.view, "cloudMapImageB");
            compare(a.status, Image.Null);
            compare(b.status, Image.Null);
            const bundledGets = serverLog(pb).length;
            compare(bundledGets, clouds ? 1 : 0, "the bundled map's requests at start-up");

            control(pb, { delayMs: 2000 });
            control(p, { delayMs: 2000 });
            const rec = watchEarthWithoutClouds(r);
            r.view.body = "earth";
            if (!clouds) {
                tryVerify(() => r.view.ready && r.view.shownBody === "earth" && !r.view.bodySwitchPending, 10000,
                    "the Earth is shown again");
                compare(r.effect.cloudsOn, 0);
                compare(a.status, Image.Null);
                compare(b.status, Image.Null);
                wait(300);
                compare(serverLog(pb).length, 0, "mode off requests no cloud map");
                rec.stop();
                return;
            }
            if (!live)
                tryVerify(() => serverLog(pb).length === bundledGets + 1, 5000, "the bundled map is requested again: "
                    + JSON.stringify(serverLog(pb)));
            tryVerify(() => r.view.ready && r.view.shownBody === "earth" && r.effect.cloudsOn === 1, 10000,
                "the Earth is shown again with clouds");
            if (live) {
                verify(showsVersion(r, "\"a\""), "with the live map held");
                compare(serverLog(pb).length, bundledGets, "the bundled map is not needed");
                compare(serverLog(p).length, 1, "nor a request");
            }
            rec.stop();
            console.log("clouds: return to the Earth (" + data.mode + "): " + rec.frames + " frames watched");
            verify(rec.mapsReady !== null, "the three Earth maps became Ready");
            if (!live)
                verify(!rec.mapsReady.cloudReady, "the three Earth maps were Ready before the cloud map");
            compare(JSON.stringify(rec.events), "[]", "the Earth was drawn or shown without clouds");
        }

        // Earth → Mars → Earth issued before the switch's second phase: only the body drawn changes,
        // and the Earth still appears only with its (delayed) cloud map.
        function test_pendingReturnWaitsForClouds() {
            const pb = "pendingreturn";
            control(pb, { body: "whole" });
            const r = create(pb, t0 + 5 * minute, { cloudMode: "bundled", bundledCloudMap: liveUrl(pb) });
            tryVerify(() => r.view.ready && r.layer.front.status === Image.Ready, 10000, "the Earth is shown with clouds");
            compare(serverLog(pb).length, 1);

            control(pb, { delayMs: 2000 });
            const rec = watchEarthWithoutClouds(r);
            // Two scheduler updates in one event-loop turn: no frame, so no second phase, in between.
            r.view.body = "mars";
            r.scheduler.update();
            verify(r.view.bodySwitchPending && r.view.shownBody === "mars", "the switch to Mars is pending");
            r.view.body = "earth";
            r.scheduler.update();
            verify(r.view.bodySwitchPending && r.view.shownBody === "earth", "the return was made before the second phase");
            verify(!r.view.ready);

            tryVerify(() => !r.view.bodySwitchPending, 10000, "the switch ends");
            tryVerify(() => serverLog(pb).length === 2, 5000, "the bundled map is requested again: " + JSON.stringify(serverLog(pb)));
            tryVerify(() => r.view.ready && r.effect.cloudsOn === 1, 10000, "the Earth is shown again with clouds");
            rec.stop();
            verify(rec.mapsReady !== null && !rec.mapsReady.cloudReady, "the three Earth maps were Ready before the cloud map");
            compare(JSON.stringify(rec.events), "[]", "the Earth was drawn or shown without clouds");
        }

        // A cloud mode change while the Earth is shown never hides the globe: off drops the clouds with one
        // update, back to bundled the globe stays shown without clouds until the (delayed) map is loaded.
        function test_modeChangeKeepsGlobe() {
            const pb = "modekeepsglobe";
            control(pb, { body: "whole" });
            const r = create(pb, t0 + 5 * minute, { cloudMode: "bundled", bundledCloudMap: liveUrl(pb) });
            tryVerify(() => r.view.ready && r.layer.front.status === Image.Ready, 10000, "the Earth is shown with clouds");
            compare(serverLog(pb).length, 1);
            compare(r.effect.cloudsOn, 1);

            control(pb, { holdMap: true });
            const hidden = [];
            const check = kind => {
                if (!r.view.ready || !r.effect.visible)
                    hidden.push(kind);
            };
            const onVisible = () => check("visibleChanged");
            const onReady = () => check("readyChanged");
            r.effect.visibleChanged.connect(onVisible);
            r.view.readyChanged.connect(onReady);
            const values = [];
            const onCloudsOn = () => values.push(r.effect.cloudsOn);
            r.effect.cloudsOnChanged.connect(onCloudsOn);

            r.view.cloudMode = "off";
            tryCompare(r.effect, "cloudsOn", 0);
            verify(r.view.ready, "the globe stays shown with the clouds off");
            wait(200);
            r.view.cloudMode = "bundled";
            tryVerify(() => serverLog(pb).length === 2, 5000, "the bundled map is requested again: " + JSON.stringify(serverLog(pb)));
            verify(r.view.ready && r.effect.visible, "the globe stays shown while the map loads");
            compare(r.effect.cloudsOn, 0);
            drainFrames(r.view.Window.window);
            verify(r.view.ready && r.effect.visible, "the globe is drawn while the map loads");
            compare(r.effect.cloudsOn, 0, "no clouds before the map has been answered");
            control(pb, { holdMap: false });
            tryVerify(() => r.effect.cloudsOn === 1, 10000, "the clouds are shown again");
            r.effect.visibleChanged.disconnect(onVisible);
            r.view.readyChanged.disconnect(onReady);
            r.effect.cloudsOnChanged.disconnect(onCloudsOn);
            compare(JSON.stringify(values), "[0,1]", "the clouds went 1 → 0 → 1");
            compare(JSON.stringify(hidden), "[]", "the globe was hidden");
            verify(r.view.ready);
        }

        // Loads the bundled map alongside a view's back image: Qt Quick shares one pixmap request per
        // URL and options, so this image becomes Ready when the view's bundled load would have.
        Image {
            id: bundledProbe
            visible: false
            asynchronous: true
            cache: true
        }

        function test_returnFromBuiltInBeforeBundledLoaded() {
            const p = "returnbundledearly";
            control(p, { etag: "\"a\"", body: "whole" });
            const r = create(p, t0 + 5 * minute);
            tryVerify(() => showsVersion(r, "\"a\"") && r.view.ready, 10000, "the live map is shown");
            const liveImage = r.layer.front, id = r.layer.shownPicture.id;

            // Built-in and back to live in one turn, while the bundled map is still loading.
            bundledProbe.source = r.view.bundledCloudMap;
            r.view.cloudMode = "bundled";
            compare(r.layer.back.source.toString(), r.view.bundledCloudMap.toString());
            compare(r.layer.back.status, Image.Loading, "the bundled map is still loading");
            verify(r.view.liveCloudsShown, "the live map is shown until then");
            r.view.cloudMode = "live";

            compare(r.layer.front, liveImage, "the live map stays in front");
            compare(r.layer.back.source.toString(), "");
            compare(r.layer.back.status, Image.Null, "the pending bundled load is cancelled");

            tryVerify(() => bundledProbe.status === Image.Ready, 10000, "the bundled map has been decoded");
            expectRequests(p, 1, "back to live before the bundled map loaded");
            compare(r.layer.shownPicture.id, id);
            compare(r.layer.front, liveImage);
            compare(r.layer.back.status, Image.Null);

            setTime(r, t0 + windowMs + offset);
            expectRequests(p, 2, "the next window's check");
            compare(serverLog(p)[1].status, 304);
        }

        function test_returnDuringBackoff() {
            const p = "returnbackoff";
            control(p, { status: 503 });
            const start = t0 + 5 * minute;
            const r = create(p, start);
            expectRequests(p, 1, "the failing check");
            tryVerify(() => failures(p) === 1, 5000);

            r.view.cloudMode = "off";
            setTime(r, start + 30 * 1000);
            r.view.cloudMode = "live";
            expectRequests(p, 1, "back to live before the retry time");

            control(p, { status: 200, etag: "\"a\"", body: "whole" });
            setTime(r, start + minute);
            expectRequests(p, 2, "the retry at its time");
            tryVerify(() => showsVersion(r, "\"a\""), 10000);
        }

        // --- The check timer on a running clock ---------------------------------------------

        function test_checkTimer() {
            const p = "timer";
            control(p, { etag: "\"a\"" });
            // Half a simulated hour per real second; the next window's check is due one
            // simulated hour (two real seconds) after the start-up check.
            const r = create(p, t0 + windowMs + offset - 60 * minute, { timeScale: 1800 });
            tryVerify(() => r.view.liveCloudsShown, 5000, "the start-up check");
            compare(serverLog(p).length, 1);
            verify(r.layer.checkTimerRunning, "the check timer is armed");
            tryVerify(() => serverLog(p).length === 2, 5000, "the timer made the next window's check");
            r.view.pauseRequested = true;
            verify(!r.layer.checkTimerRunning, "no timer while paused");
        }

        // --- Nothing on screen changes while paused ------------------------------------------------------

        // A view over the lit side, its bundled map from the server's prefix <p>-bundled.
        function createLit(p, props) {
            control(p + "-bundled", { body: "map2" });
            return create(p, t0 + 5 * minute, Object.assign({ lat: 10, lon: 180, bundledCloudMap: liveUrl(p + "-bundled") }, props || {}));
        }

        // Asserts that nothing is updated or drawn in half a second and that the picture is still before.
        function expectStill(r, count, before, label) {
            wait(500);
            compare(count.updates(), 0, label + ": no update while paused");
            compare(count.frames(), 0, label + ": no frame while paused");
            verify(grabImage(r.view).equals(before), label + ": the picture is as before");
        }

        // Resumes and checks that one update shows the change.
        function expectResumeShows(r, before, shown, label) {
            const updates = r.scheduler.updateCount;
            r.view.pauseRequested = false;
            compare(r.scheduler.updateCount, updates + 1, label + ": the resume's update");
            verify(shown(), label + ": shown by that update");
            wait(300);
            compare(r.scheduler.updateCount, updates + 1, label + ": no other update");
            verify(!grabImage(r.view).equals(before), label + ": the picture has changed");
        }

        function test_liveMapWhilePaused_data() {
            return [{ tag: "paused when the file has arrived", when: "arrived" }, { tag: "paused when the picture is ready", when: "ready" }];
        }

        // A new live map whose file had arrived when the view was paused: prepared meanwhile, shown by the resume.
        function test_liveMapWhilePaused(data) {
            const p = "pausedlive" + data.when, r = createLit(p);
            tryVerify(() => showsVersion(r, "\"map1\"") && r.view.ready, 10000);
            control(p, { etag: "\"b\"", body: "map2", holdMap: true });
            setTime(r, t0 + windowMs + offset);
            tryVerify(() => serverLog(p).length === 2, 5000);
            drainFrames(r.view.Window.window);
            const before = grabImage(r.view);
            // The time limit ends when the worker has the whole file.
            const pause = () => {
                if (data.when === "ready" || !r.layer.requestTimerRunning)
                    r.view.pauseRequested = true;
            };
            const signal = data.when === "ready" ? r.layer.shownChanged : r.layer.requestTimerRunningChanged;
            signal.connect(pause);
            const count = begin(r);
            control(p, { holdMap: false });
            tryVerify(() => r.view.paused, 5000, "paused");
            signal.disconnect(pause);
            tryVerify(() => r.layer.back.status === Image.Ready, 5000, "the picture is prepared while paused");
            expectStill(r, count, before, data.tag);
            verify(showsVersion(r, "\"map1\""));
            expectResumeShows(r, before, () => showsVersion(r, "\"b\""), data.tag);
            expectRequests(p, 2, "no other request");
        }

        function test_olderLargerMapWantedWhilePaused_data() {
            return [{ tag: "close view", way: "close view" }, { tag: "switch", way: "switch" }];
        }

        // The larger map wanted while paused: nothing until the resume, after which the newer smaller one stays.
        function test_olderLargerMapWantedWhilePaused(data) {
            const p = "pausedolder" + (data.way === "switch" ? "switch" : "view"), r = newerSmall(p, data.way, { lat: 10, lon: 180 });
            setTime(r, t0 + windowMs + 30 * minute);
            drainFrames(r.view.Window.window);
            r.view.pauseRequested = true;
            const before = grabImage(r.view), count = begin(r), shown = recordShown(r);
            waysIn[data.way].large(r);
            expectStill(r, count, before, data.tag);
            r.view.pauseRequested = false;
            tryVerify(() => !r.view.flying, 30000, "the flight ends");
            wait(300);
            if (data.way === "switch")
                compare(count.updates(), 1, "the resume's update");
            verify(showsVersion(r, "\"b\"", path4k), "the newer smaller map stays");
            compare(shown.length, 0);
            expectRequests(p, 2, "no request because of the wait");
            control(p, { etag: "\"c\"", body: "map2" });
            setTime(r, due);
            tryVerify(() => showsLarge(r, "\"c\"", false), 10000, "the larger map's own check");
            compare(shown.length, 1);
        }

        // Another view's check ends the wait of a paused one: prepared meanwhile, shown by the resume.
        function test_waitEndsWhilePaused() {
            const p = "pausedwait";
            pair.parent = root;
            const r = newerSmall(p, "switch", { lat: 10, lon: 180 }, left);
            setTime(r, t0 + windowMs + 30 * minute);
            r.view.fineClouds = true;
            wait(300);
            verify(showsVersion(r, "\"b\"", path4k));
            r.view.pauseRequested = true;
            const other = create(p, t0 + windowMs + 30 * minute, { view: "closeUp" }, right);
            tryVerify(() => showsLarge(other, "\"a\"", false) && other.view.ready, 10000, "a view without a live map shows the one held");
            control(p, { etag: "\"c\"", body: "map2", holdMap: true });
            setTime(other, due);
            tryVerify(() => serverLog(p).length === 3, 5000);
            const before = grabImage(r.view), counts = [begin(r), begin(other)];
            control(p, { holdMap: false });
            tryVerify(() => showsLarge(other, "\"c\"", false) && r.layer.back.status === Image.Ready, 10000, "the check, and the picture prepared");
            wait(500);
            compare(counts.map(c => c.updates()), [0, 1]);
            compare(counts[1].frames(), 1, "the other view's frame only");
            verify(grabImage(r.view).equals(before), "the picture is as before");
            verify(showsVersion(r, "\"b\"", path4k));
            expectStill(r, begin(r), before, "paused");
            expectResumeShows(r, before, () => showsLarge(r, "\"c\"", false), "the end of the wait");
            expectRequests(p, 3, "one request");
            pair.parent = null;
        }

        // The bundled map as the first of a view that is paused before it arrives.
        function test_firstMapWhilePaused() {
            const p = "pausedfirst";
            control(p + "-bundled", { holdMap: true });
            const r = createLit(p, { cloudMode: "bundled" });
            tryVerify(() => serverLog(p + "-bundled").length === 1 && findChild(r.view, "dayMapImage").status === Image.Ready, 10000);
            wait(200);
            verify(!r.view.ready, "no globe without its clouds");
            r.view.pauseRequested = true;
            const before = grabImage(r.view), count = begin(r);
            control(p + "-bundled", { holdMap: false });
            tryVerify(() => r.layer.back.status === Image.Ready, 5000, "the map has arrived");
            wait(500);
            compare(count.updates(), 0);
            compare(count.frames(), 0, "no frame while paused");
            verify(!r.view.ready);
            verify(grabImage(r.view).equals(before));
            expectResumeShows(r, before, () => r.view.ready && r.effect.cloudsOn === 1, "the first map");
        }

        function test_modeWhilePaused_data() {
            return [
                { tag: "live to off", from: "live", to: "off" },
                { tag: "bundled to off", from: "bundled", to: "off" },
                { tag: "live to bundled", from: "live", to: "bundled" },
                { tag: "bundled to live", from: "bundled", to: "live" },
                { tag: "off to live", from: "off", to: "live" }
            ];
        }

        // The mode changed while paused: the picture and the info line's "Live clouds" follow with the resume. The live map
        // comes from the hub, which holds it from before.
        function test_modeWhilePaused(data) {
            const p = "pausedmode" + data.from + data.to, r = createLit(p);
            const shows = { live: () => showsVersion(r, "\"map1\""), bundled: () => showsBundled(r), off: () => !r.layer.cloudsOn && !r.view.liveCloudsShown };
            tryVerify(() => shows.live() && r.view.ready, 10000);
            r.view.cloudMode = data.from;
            tryVerify(shows[data.from], 5000);
            drainFrames(r.view.Window.window);
            r.view.pauseRequested = true;
            const before = grabImage(r.view), live = r.view.liveCloudsShown, on = r.effect.cloudsOn;
            const count = begin(r);
            r.view.cloudMode = data.to;
            if (data.to !== "off")
                tryVerify(() => r.layer.back.status === Image.Ready, 5000, "the map is prepared while paused");
            expectStill(r, count, before, data.tag);
            compare(r.view.liveCloudsShown, live);
            compare(r.effect.cloudsOn, on);
            verify(shows[data.from]());
            expectResumeShows(r, before, shows[data.to], data.tag);
            expectRequests(p, 1, "no request");
        }

        function test_modeAndBackWhilePaused_data() {
            return [{ tag: "live, off", from: "live", over: "off" }, { tag: "live, bundled", from: "live", over: "bundled" },
                { tag: "bundled, off", from: "bundled", over: "off" }];
        }

        // Another mode and back while paused: the same image, nothing loaded, no request.
        function test_modeAndBackWhilePaused(data) {
            const p = "pausedback" + data.from + data.over, r = createLit(p, { cloudMode: data.from });
            const shows = () => data.from === "live" ? showsVersion(r, "\"map1\"") : showsBundled(r);
            tryVerify(() => shows() && r.view.ready, 10000);
            const bundledGets = serverLog(p + "-bundled").length, gets = serverLog(p).length;
            r.view.pauseRequested = true;
            const before = grabImage(r.view), front = r.layer.front, count = begin(r), loads = [];
            const onStatus = () => loads.push(front.status);
            front.statusChanged.connect(onStatus);
            r.view.cloudMode = data.over;
            wait(100);
            r.view.cloudMode = data.from;
            compare(r.layer.back.status, Image.Null, "nothing is left loading");
            expectStill(r, count, before, data.tag);
            const updates = r.scheduler.updateCount;
            r.view.pauseRequested = false;
            wait(300);
            compare(r.scheduler.updateCount, updates + 1, "the resume's update only");
            front.statusChanged.disconnect(onStatus);
            compare(JSON.stringify(loads), "[]", "the image was not touched");
            compare(r.layer.front, front);
            verify(shows());
            verify(grabImage(r.view).equals(before));
            compare(serverLog(p).length, gets);
            verify(serverLog(p + "-bundled").length <= bundledGets + (data.over === "bundled" ? 1 : 0));
        }

        // --- The two steps of a new picture -------------------------------------------------------------------

        // While the view draws in quick succession a new picture is taken from the worker and given to its image right
        // after a frame each.
        function test_stepsFollowFrames() {
            const p = "steps", r = create(p, t0 + 5 * minute, { motion: "orbit", orbitSpeed: 20, timeScale: 1, maxFps: 20, pixelWidth: 3840, pixelHeight: 2160 });
            tryVerify(() => showsVersion(r, "\"map1\"") && r.view.ready, 10000);
            tryVerify(() => r.scheduler.intervalMs <= 100 && r.layer.framesSoon, 5000, "quick updates");
            control(p, { etag: "\"b\"", body: "map2" });
            const events = [], back = r.layer.back;
            const onTimer = () => { if (!r.layer.requestTimerRunning) events.push({ what: "arrived", frames: framesSeen }); };
            const onCheck = () => events.push({ what: "taken", frames: framesSeen });
            const onStatus = () => { if (back.status === Image.Loading) events.push({ what: "assigned", frames: framesSeen, inFrame: inFrame }); };
            r.layer.requestTimerRunningChanged.connect(onTimer);
            r.view.liveCloudsLastCheckMsChanged.connect(onCheck);
            back.statusChanged.connect(onStatus);
            setTime(r, t0 + windowMs + offset);
            tryVerify(() => showsVersion(r, "\"b\""), 10000);
            r.layer.requestTimerRunningChanged.disconnect(onTimer);
            r.view.liveCloudsLastCheckMsChanged.disconnect(onCheck);
            back.statusChanged.disconnect(onStatus);
            compare(events.map(e => e.what).join(), "arrived,taken,assigned", JSON.stringify(events));
            verify(events[1].frames > events[0].frames, "a frame before the picture is taken: " + JSON.stringify(events));
            verify(events[2].frames > events[1].frames && events[2].inFrame, "assigned right after a frame: " + JSON.stringify(events));
        }

        // --- Hosts ------------------------------------------------------------------------------

        function cleanupTestCase() {
            const log = Clouds.sharedHub.requestLog;
            verify(log.length > 0, "the hub made no request");
            for (const e of log) {
                compare(e.method, "GET");
                // Port 9 of the case without a server.
                verify(/^http:\/\/127\.0\.0\.1:/.test(e.url), "a request left the loopback interface: " + JSON.stringify(e));
            }
        }
    }
}
