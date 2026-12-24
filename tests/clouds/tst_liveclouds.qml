// SPDX-License-Identifier: MIT
// Live-cloud tests of the assembled EarthView (build/package) against the loopback server
// started by tools/clouds-test.sh (tests/clouds/server.mjs; its address comes from the
// generated build/clouds/server.mjs). Each case uses its own server prefix, so its live map
// URLs (and the hub's state for them) are its own. The views' clocks stand still
// (timeScale 0) and the cases move them by setting clockStart; one case runs the clock fast
// to exercise the check timer. Cases:
// - one HEAD per window at its start plus the offset, a GET only when the ETag changed, one
//   redraw per new map and none for an unchanged one;
// - nothing while paused, no timer running; the check after resume only when due; a pause
//   aborts a hanging HEAD without counting it;
// - the backoff sequence, a time-out as failure, and recovery;
// - the bundled map shown before the first live map and while live clouds fail from the
//   start; a shown live map kept through later failures (HTTP error, undecodable image);
// - the swap: the shader's cloud map is always a ready image, the old map is released;
// - two views, one HEAD and one download; a close view loads the 4096x2048 map;
// - mode switching: off holds no cloud texture, bundled makes no request;
// - back to live mode from off or bundled in a checked window: one GET of the window's
//   version, the live map shown again; back to live before the bundled map has loaded: the live
//   map kept, no request; during a backoff, nothing until the retry time;
// - another body shown instead of the Earth: no request, no cloud map, also across a window's check;
//   back to the Earth, the requests resume;
// - the Sun shown (its live image off): no request in three windows and no cloud map, every image of
//   the view a local file; a live Earth switched to the Sun makes no request, and back to the Earth
//   the requests resume;
// - back to the Earth from Mars with a delayed bundled (and live) cloud map, also when the return is
//   made before the switch's second phase: the Earth is never drawn or shown without clouds, and the
//   three Earth maps were Ready before the cloud map; in mode off it is shown without a cloud map;
// - a cloud mode change bundled → off → bundled while the Earth is shown never hides the globe, and the
//   clouds stay off until the requested map, held back by the server, has been answered;
// - every request of the hub went to the loopback server.
import QtQuick
import QtQuick.Window
import QtTest
import "../../build/package/contents/ui/clouds.mjs" as Clouds
import "../../build/clouds/server.mjs" as Server

Item {
    id: root

    width: 192
    height: 108

    TestCase {
        id: testCase

        name: "LiveClouds"
        when: windowShown

        readonly property real minute: 60 * 1000
        readonly property real windowMs: Clouds.WINDOW_MS
        // A window start: 2024-06-20 00:00 UTC.
        readonly property real t0: Date.UTC(2024, 5, 20, 0, 0, 0)
        readonly property real offset: 25 * 60 * 1000
        readonly property string path2k: "/images/2048x1024/clouds.jpg"
        readonly property string path4k: "/images/4096x2048/clouds.jpg"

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
            return Server.BASE + "/" + prefix + (path || path2k);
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

        // The map requests the server received for the prefix: [{ method, path }].
        function serverLog(prefix) {
            return JSON.parse(http("GET", "/_log/" + prefix).text);
        }

        function methods(prefix) {
            return serverLog(prefix).map(e => e.method).join(",");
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

        function showsVersion(r, etag) {
            return r.view.liveCloudsShown && frontSource(r).indexOf("#v=" + encodeURIComponent(etag)) >= 0
                && r.layer.front.status === Image.Ready;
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

        // --- One HEAD per window, GET only on change -----------------------------------------

        function test_checksPerWindow() {
            const p = "window";
            control(p, { etag: "\"a\"", body: "map1" });
            const start = t0 + 10 * minute;
            const r = create(p, start);
            expectRequests(p, 2, "start-up");
            compare(methods(p), "HEAD,GET");
            compare(serverLog(p)[0].path, "/" + p + path2k, "the 2048x1024 map for Whole Earth");
            tryVerify(() => showsVersion(r, "\"a\"") && r.view.ready, 10000, "the live map is shown");
            compare(r.view.liveCloudsLastCheckMs, start);

            setTime(r, t0 + 100 * minute);
            expectRequests(p, 2, "later in the same window");
            setTime(r, t0 + windowMs + offset - minute);
            expectRequests(p, 2, "next window before the offset");

            // Same ETag: one HEAD, no GET, and only the redraw of the clock change itself.
            let updates = r.scheduler.updateCount;
            const due = t0 + windowMs + offset;
            setTime(r, due);
            expectRequests(p, 3, "next window at the offset");
            compare(serverLog(p)[2].method, "HEAD");
            tryVerify(() => r.view.liveCloudsLastCheckMs === due, 5000, "the check succeeded");
            wait(200);
            compare(r.scheduler.updateCount, updates + 1, "an unchanged map causes no redraw");

            // A new ETag: one HEAD and one GET, and exactly one redraw for the swap.
            control(p, { etag: "\"b\"", body: "map2" });
            updates = r.scheduler.updateCount;
            setTime(r, t0 + 2 * windowMs + offset);
            expectRequests(p, 5, "the window after the map changed");
            compare(methods(p), "HEAD,GET,HEAD,HEAD,GET");
            tryVerify(() => showsVersion(r, "\"b\""), 5000, "the new map is shown");
            wait(200);
            compare(r.scheduler.updateCount, updates + 2, "the clock change and the swap redraw once each");
        }

        // --- Pause ------------------------------------------------------------------------------

        function test_pause() {
            const p = "pause";
            control(p, { etag: "\"a\"" });
            const r = create(p, t0 + 5 * minute);
            expectRequests(p, 2, "start-up");
            tryVerify(() => showsVersion(r, "\"a\""), 10000);

            r.view.pauseRequested = true;
            verify(r.view.paused);
            setTime(r, t0 + windowMs + offset + 5 * minute);
            expectRequests(p, 2, "past the due time while paused");
            verify(!r.layer.checkTimerRunning, "check timer runs while paused");
            verify(!r.layer.requestTimerRunning, "request timer runs while paused");

            // Resume before the due time: nothing.
            setTime(r, t0 + windowMs + offset - 10 * minute);
            r.view.pauseRequested = false;
            expectRequests(p, 2, "resume before the due time");

            // Resume after the due time: exactly one check.
            r.view.pauseRequested = true;
            setTime(r, t0 + windowMs + offset + 10 * minute);
            r.view.pauseRequested = false;
            expectRequests(p, 3, "resume after the due time");
            compare(serverLog(p)[2].method, "HEAD");

            // A pause during a hanging HEAD aborts it without counting a failure or a check.
            control(p, { hang: true });
            setTime(r, t0 + 2 * windowMs + offset);
            expectRequests(p, 4, "the hanging check");
            verify(r.layer.requestTimerRunning, "the request timer runs while the HEAD is in flight");
            r.view.pauseRequested = true;
            compare(Clouds.sharedHub.inFlight(), null, "the request was aborted");
            verify(!r.layer.requestTimerRunning);
            compare(failures(p), 0, "an abort is not a failure");
            const lastCheck = r.view.liveCloudsLastCheckMs;
            control(p, { hang: false });
            r.view.pauseRequested = false;
            expectRequests(p, 5, "the check after resume");
            tryVerify(() => r.view.liveCloudsLastCheckMs === t0 + 2 * windowMs + offset && lastCheck < r.view.liveCloudsLastCheckMs,
                5000, "the check after resume succeeded");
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

            // A HEAD that does not answer within the time limit is a failure too.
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
            count += 2;
            expectRequests(p, count, "the successful retry (HEAD and GET)");
            tryVerify(() => showsVersion(r, "\"a\"") && r.view.liveCloudsLastCheckMs === t, 5000);
            compare(failures(p), 0);
            const next = (Math.floor(t / windowMs) + 1) * windowMs + offset;
            setTime(r, next - 1000);
            expectRequests(p, count, "before the next window's check");
            setTime(r, next);
            expectRequests(p, count + 1, "the next window's check");
        }

        // --- Bundled map as stand-in, live map kept ------------------------------------------

        function test_bundledBeforeFirstLiveMap() {
            const p = "slow";
            control(p, { delayMs: 1500 });
            const r = create(p, t0 + 5 * minute);
            tryVerify(() => r.layer.front.status === Image.Ready && r.view.ready, 10000, "the globe is shown with the bundled map");
            compare(frontSource(r), r.view.bundledCloudMap.toString());
            verify(!r.view.liveCloudsShown);
            compare(r.effect.cloudsOn, 1);
            tryVerify(() => showsVersion(r, "\"map1\""), 10000, "the live map follows");
        }

        function test_bundledWhileFailingFromTheStart() {
            const p = "failing";
            control(p, { status: 503 });
            const r = create(p, t0 + 5 * minute);
            expectRequests(p, 1, "the failing check");
            tryVerify(() => failures(p) === 1 && r.layer.front.status === Image.Ready, 5000);
            compare(frontSource(r), r.view.bundledCloudMap.toString());
            verify(!r.view.liveCloudsShown);
            compare(r.effect.cloudsOn, 1);
        }

        function test_liveMapKeptThroughFailures() {
            const p = "kept";
            control(p, { etag: "\"a\"" });
            const r = create(p, t0 + 5 * minute);
            tryVerify(() => showsVersion(r, "\"a\""), 10000);
            const shown = frontSource(r);

            control(p, { status: 500 });
            const due = t0 + windowMs + offset;
            setTime(r, due);
            expectRequests(p, 3, "the failing check");
            tryVerify(() => failures(p) === 1, 5000);
            verify(r.view.liveCloudsShown, "the live map stays after an HTTP error");
            compare(frontSource(r), shown);

            // HEAD with a new ETag, GET with an undecodable body.
            control(p, { status: 200, etag: "\"b\"", body: "garbage" });
            setTime(r, due + minute);
            expectRequests(p, 5, "the retry with an undecodable map");
            tryVerify(() => failures(p) === 2, 5000, "the undecodable map counts as a failure");
            verify(r.view.liveCloudsShown, "the live map stays after an undecodable map");
            compare(frontSource(r), shown);
            compare(r.layer.front.status, Image.Ready);
            compare(r.layer.back.source.toString(), "", "the failed map is not held");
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

        function test_twoInstancesOneDownload() {
            const p = "two";
            control(p, { etag: "\"a\"" });
            pair.parent = root;
            const a = create(p, t0 + 5 * minute, null, left);
            const b = create(p, t0 + 5 * minute, null, right);
            tryVerify(() => showsVersion(a, "\"a\"") && showsVersion(b, "\"a\""), 10000, "both views show the live map");
            expectRequests(p, 2, "two views");
            compare(methods(p), "HEAD,GET");

            const c = create(p, t0 + 5 * minute, { view: "closeUp" });
            tryVerify(() => showsVersion(c, "\"a\""), 10000, "the close view shows the live map");
            expectRequests(p, 4, "the close view");
            const log = serverLog(p);
            compare(log[2].path, "/" + p + path4k, "the close view checks the 4096x2048 map");
            compare(log[3].path, "/" + p + path4k, "the close view loads the 4096x2048 map");
            pair.parent = null;
        }

        // --- Modes ------------------------------------------------------------------------------

        function test_modes() {
            const p = "modes";
            const r = create(p, t0 + 5 * minute);
            tryVerify(() => showsVersion(r, "\"map1\""), 10000);
            expectRequests(p, 2, "live");

            r.view.cloudMode = "off";
            const a = findChild(r.view, "cloudMapImageA"), b = findChild(r.view, "cloudMapImageB");
            compare(a.source.toString(), "");
            compare(b.source.toString(), "");
            compare(a.status, Image.Null, "off holds no cloud texture");
            compare(b.status, Image.Null, "off holds no cloud texture");
            compare(r.effect.cloudsOn, 0);
            verify(r.view.ready, "the globe stays shown");
            verify(!r.view.liveCloudsShown);
            setTime(r, t0 + 3 * windowMs);
            expectRequests(p, 2, "off");
            verify(!r.layer.checkTimerRunning && !r.layer.requestTimerRunning);

            r.view.cloudMode = "bundled";
            tryVerify(() => r.layer.front.status === Image.Ready, 5000);
            compare(frontSource(r), r.view.bundledCloudMap.toString());
            compare(r.effect.cloudsOn, 1);
            setTime(r, t0 + 6 * windowMs);
            expectRequests(p, 2, "bundled");
            verify(!r.layer.checkTimerRunning && !r.layer.requestTimerRunning);

            const q = "bundledonly";
            const s = create(q, t0 + 5 * minute, { cloudMode: "bundled" });
            tryVerify(() => s.layer.front.status === Image.Ready && s.view.ready, 10000);
            setTime(s, t0 + 4 * windowMs);
            expectRequests(q, 0, "a bundled view");
        }

        // --- Return to live mode ------------------------------------------------------------
        // The big fixture is larger than Qt's cache of unreferenced pixmaps, so a released map
        // is not kept in memory (as the real maps), and a reload reaches the server.

        function test_returnFromOff() {
            const p = "returnoff";
            control(p, { etag: "\"a\"", body: "big" });
            const r = create(p, t0 + 5 * minute);
            expectRequests(p, 2, "start-up");
            compare(methods(p), "HEAD,GET");
            tryVerify(() => showsVersion(r, "\"a\""), 10000, "the live map is shown");

            r.view.cloudMode = "off";
            const a = findChild(r.view, "cloudMapImageA"), b = findChild(r.view, "cloudMapImageB");
            compare(a.status, Image.Null);
            compare(b.status, Image.Null);
            verify(!r.view.liveCloudsShown);
            setTime(r, t0 + 100 * minute);
            expectRequests(p, 2, "off later in the same window");

            r.view.cloudMode = "live";
            expectRequests(p, 3, "back to live in the checked window");
            compare(methods(p), "HEAD,GET,GET", "one GET, no HEAD");
            compare(serverLog(p)[2].path, "/" + p + path2k, "the 2048x1024 map");
            tryVerify(() => showsVersion(r, "\"a\""), 10000, "the live map is shown again");
            verify(r.view.liveCloudsShown);
            compare(failures(p), 0);

            // The scheduled check is unchanged: a HEAD at the next window's offset, no GET.
            setTime(r, t0 + windowMs + offset);
            expectRequests(p, 4, "the next window's check");
            compare(methods(p), "HEAD,GET,GET,HEAD");
            verify(showsVersion(r, "\"a\""));
        }

        // A live-cloud view showing Mars makes no request and holds no cloud map, also past a window's
        // check; a live Earth view switched to Mars stops, and back to the Earth it resumes.
        function test_otherBody() {
            const p = "otherbody";
            control(p, { etag: "\"a\"", body: "big" });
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
            control(q, { etag: "\"a\"", body: "big" });
            const r = create(q, t0 + 5 * minute);
            expectRequests(q, 2, "start-up");
            compare(methods(q), "HEAD,GET");
            tryVerify(() => showsVersion(r, "\"a\"") && r.view.ready, 10000, "the live map is shown");
            r.view.body = "mars";
            tryVerify(() => r.view.ready && r.view.shownBody === "mars", 10000, "Mars is shown");
            compare(findChild(r.view, "cloudMapImageA").status, Image.Null);
            compare(findChild(r.view, "cloudMapImageB").status, Image.Null);
            verify(!r.view.liveCloudsShown);
            setTime(r, t0 + 100 * minute);
            expectRequests(q, 2, "Mars later in the same window");

            r.view.body = "earth";
            tryVerify(() => r.view.shownBody === "earth", 10000, "the Earth is shown again");
            expectRequests(q, 3, "back to the Earth in the checked window");
            compare(methods(q), "HEAD,GET,GET", "one GET, no HEAD");
            tryVerify(() => showsVersion(r, "\"a\"") && r.view.ready, 10000, "the live map is shown again");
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
            control(p, { etag: "\"a\"", body: "big" });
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
            compare(sun.layer.mode, "off");
            const all = images(sun.view);
            verify(all.length >= 8, all.length + " images in the view");
            for (const image of all)
                verify(image.source === "" || /^(file|qrc):/.test(image.source), image.name + " loads " + image.source);
            const loaded = all.filter(i => i.source !== "").map(i => i.name);
            console.log("clouds: the Sun's view holds " + all.length + " images, with a source: "
                + (loaded.length > 0 ? loaded.join(",") : "none"));

            const q = "sunswitch";
            control(q, { etag: "\"a\"", body: "big" });
            const r = create(q, t0 + 5 * minute);
            expectRequests(q, 2, "start-up");
            compare(methods(q), "HEAD,GET");
            tryVerify(() => showsVersion(r, "\"a\"") && r.view.ready, 10000, "the live map is shown");
            r.view.body = "sun";
            tryVerify(() => r.view.ready && r.view.shownBody === "sun", 10000, "the Sun is shown");
            compare(findChild(r.view, "cloudMapImageA").status, Image.Null);
            compare(findChild(r.view, "cloudMapImageB").status, Image.Null);
            verify(!r.view.liveCloudsShown);
            setTime(r, t0 + 100 * minute);
            expectRequests(q, 2, "the Sun later in the same window");

            r.view.body = "earth";
            tryVerify(() => r.view.shownBody === "earth", 10000, "the Earth is shown again");
            expectRequests(q, 3, "back to the Earth in the checked window");
            compare(methods(q), "HEAD,GET,GET", "one GET, no HEAD");
            tryVerify(() => showsVersion(r, "\"a\"") && r.view.ready, 10000, "the live map is shown again");
        }

        // --- Return to the Earth: the globe waits for its cloud map -----------------------------
        // The bundled map comes from the loopback server (the big fixture, so a released map is not
        // kept in Qt's pixmap cache and its reload reaches the server). On the return from Mars it is
        // delayed, so it finishes loading after the three (small, local) Earth maps.

        function test_returnToEarthWaitsForClouds_data() {
            return [{ tag: "bundled", mode: "bundled" }, { tag: "live", mode: "live" }, { tag: "off", mode: "off" }];
        }

        function test_returnToEarthWaitsForClouds(data) {
            const p = "returnwait" + data.mode;
            const pb = p + "-bundled";
            control(p, { etag: "\"a\"", body: "big" });
            control(pb, { body: "big" });
            const r = create(p, t0 + 5 * minute, { cloudMode: data.mode, bundledCloudMap: liveUrl(pb) });
            const clouds = data.mode !== "off";
            tryVerify(() => r.view.ready && (!clouds || r.layer.front.status === Image.Ready), 10000, "the Earth is shown");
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
            tryVerify(() => serverLog(pb).length === bundledGets + 1, 5000, "the bundled map is requested again: "
                + JSON.stringify(serverLog(pb)));
            tryVerify(() => r.view.ready && r.view.shownBody === "earth" && r.effect.cloudsOn === 1, 10000,
                "the Earth is shown again with clouds");
            if (data.mode === "live")
                tryVerify(() => showsVersion(r, "\"a\""), 10000, "the live map is shown again");
            rec.stop();
            console.log("clouds: return to the Earth (" + data.mode + "): " + rec.frames + " frames watched");
            verify(rec.mapsReady !== null, "the three Earth maps became Ready");
            verify(!rec.mapsReady.cloudReady, "the three Earth maps were Ready before the cloud map");
            compare(JSON.stringify(rec.events), "[]", "the Earth was drawn or shown without clouds");
        }

        // Earth → Mars → Earth issued before the switch's second phase: only the body drawn changes,
        // and the Earth still appears only with its (delayed) cloud map.
        function test_pendingReturnWaitsForClouds() {
            const pb = "pendingreturn";
            control(pb, { body: "big" });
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

        // A cloud mode change while the Earth is shown never hides the globe: off drops the clouds at
        // once, back to bundled the globe stays shown without clouds until the (delayed) map is loaded.
        function test_modeChangeKeepsGlobe() {
            const pb = "modekeepsglobe";
            control(pb, { body: "big" });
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
            compare(r.effect.cloudsOn, 0);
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

        function test_returnFromBuiltIn() {
            const p = "returnbundled";
            control(p, { etag: "\"a\"", body: "big" });
            const r = create(p, t0 + 5 * minute);
            expectRequests(p, 2, "start-up");
            tryVerify(() => showsVersion(r, "\"a\""), 10000, "the live map is shown");
            const liveImage = r.layer.front;

            r.view.cloudMode = "bundled";
            tryVerify(() => frontSource(r) === r.view.bundledCloudMap.toString() && r.layer.front.status === Image.Ready
                && !r.view.liveCloudsShown && liveImage.source.toString() === "", 5000, "the bundled map replaces the live one");
            setTime(r, t0 + 100 * minute);
            expectRequests(p, 2, "built-in later in the same window");

            r.view.cloudMode = "live";
            expectRequests(p, 3, "back to live in the checked window");
            compare(methods(p), "HEAD,GET,GET", "one GET, no HEAD");
            compare(serverLog(p)[2].path, "/" + p + path2k);
            tryVerify(() => showsVersion(r, "\"a\""), 10000, "the live map is shown again");
            verify(r.view.liveCloudsShown);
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
            control(p, { etag: "\"a\"", body: "big" });
            const r = create(p, t0 + 5 * minute);
            expectRequests(p, 2, "start-up");
            tryVerify(() => showsVersion(r, "\"a\"") && r.view.ready, 10000, "the live map is shown");
            const liveImage = r.layer.front;
            const liveSource = frontSource(r);

            // Built-in and back to live in one turn, while the bundled map is still loading.
            bundledProbe.source = r.view.bundledCloudMap;
            r.view.cloudMode = "bundled";
            compare(r.layer.back.source.toString(), r.view.bundledCloudMap.toString());
            compare(r.layer.back.status, Image.Loading, "the bundled map is still loading");
            verify(!r.view.liveCloudsShown);
            r.view.cloudMode = "live";

            compare(r.layer.front, liveImage, "the live map stays in front");
            compare(frontSource(r), liveSource);
            compare(r.layer.back.source.toString(), "");
            compare(r.layer.back.status, Image.Null, "the pending bundled load is cancelled");
            verify(r.view.liveCloudsShown);

            tryVerify(() => bundledProbe.status === Image.Ready, 10000, "the bundled map has been decoded");
            expectRequests(p, 2, "back to live before the bundled map loaded");
            compare(methods(p), "HEAD,GET");
            verify(showsVersion(r, "\"a\""));
            compare(r.layer.front, liveImage);
            compare(r.layer.back.status, Image.Null);

            // The hub still knows the view shows version "a": the next window's check is a HEAD.
            setTime(r, t0 + windowMs + offset);
            expectRequests(p, 3, "the next window's check");
            compare(methods(p), "HEAD,GET,HEAD");
            verify(showsVersion(r, "\"a\""));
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

            control(p, { status: 200, etag: "\"a\"", body: "big" });
            setTime(r, start + minute);
            expectRequests(p, 3, "the retry at its time");
            compare(methods(p), "HEAD,HEAD,GET", "the retry is a check");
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
            compare(methods(p), "HEAD,GET");
            verify(r.layer.checkTimerRunning, "the check timer is armed");
            tryVerify(() => serverLog(p).length === 3, 5000, "the timer made the next window's check");
            compare(serverLog(p)[2].method, "HEAD");
            r.view.pauseRequested = true;
            verify(!r.layer.checkTimerRunning, "no timer while paused");
        }

        // --- Hosts ------------------------------------------------------------------------------

        function cleanupTestCase() {
            const log = Clouds.sharedHub.requestLog;
            verify(log.length > 0, "the hub made no request");
            for (const e of log)
                verify(e.url.indexOf(Server.BASE + "/") === 0, "a request left the loopback server: " + JSON.stringify(e));
        }
    }
}
