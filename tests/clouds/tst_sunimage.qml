// SPDX-License-Identifier: MIT
// Live Sun image tests of the assembled EarthView (build/package) against the loopback server
// started by tools/clouds-test.sh (tests/clouds/server.mjs, SDO's image path under a per-case
// prefix; its address comes from the generated build/clouds/server.mjs). Each case uses its own
// prefix, so its image URL (and the agent's state for it) is its own. The views show the Sun with
// the live image on; their clocks stand still (timeScale 0) and the cases move them by setting
// clockStart. Cases:
// - the first check: one GET without conditional headers; the image shown with its disc found
//   (SDO's geometry, x 29 to 994 on the middle row), one redraw for it;
// - the next window's check: one GET with If-None-Match and If-Modified-Since as the server sent
//   them; 304 keeps the image with no redraw; a new image is shown with one redraw, the old one
//   released; never a HEAD;
// - the three intervals (30 min, 1 h, 3 h): one GET per window at the offset, none before it and
//   none at a second visit;
// - failures (HTTP error, connection refused as on the lock screen or offline, the time limit, an
//   undecodable body) back off 1, 2, 4 … minutes with the procedural Sun and no warning; a failure
//   while an image is shown releases it; recovery is an unconditional GET;
// - a transfer cut in the middle is such a failure, both as a connection that is closed and as an
//   answer shorter than its Content-Length; the latter is there because a closed connection reaches
//   QML as a complete 200 only now and then, and as status 0 otherwise;
// - an image without a plausible disc: the procedural Sun, no retry within the window, the next
//   check conditional;
// - two views: one GET, both shown; a view joining later makes no request;
// - paused at creation, paused with the image shown, paused during a request (aborted, no
//   failure, its late answer ignored); zero frames and zero requests while paused;
// - the setting off, another body shown: no request, no image held; switching off or changing the
//   body releases the image at once and aborts a request in flight; back to the Sun one
//   unconditional GET;
// - every request of the agent went to 127.0.0.1.
import QtQuick
import QtTest
import "../../build/package/contents/ui/sunimage.mjs" as SunImage
import "../../build/clouds/server.mjs" as Server

Item {
    id: root

    width: 192
    height: 108

    TestCase {
        id: testCase

        name: "SunImage"
        when: windowShown

        readonly property real minute: 60 * 1000
        // A start of a window of every interval: 2026-12-14 00:00 UTC.
        readonly property real t0: Date.UTC(2026, 11, 14, 0, 0, 0)
        readonly property real offset: 10 * 60 * 1000
        readonly property string sunPath: "/assets/img/latest/latest_1024_HMIIC.jpg"
        readonly property string etag1: "\"319ed-6629680d69b83\""
        readonly property string lastModified1: "Mon, 14 Dec 2026 11:40:06 GMT"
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

        function sunUrl(prefix) {
            return Server.BASE + "/" + prefix + sunPath;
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

        // The image requests the server received for the prefix.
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

        // A view showing the Sun with the live image from the prefix's URL at the instant t, its clock
        // standing still.
        function create(prefix, t, props, parentItem) {
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/EarthView.qml"));
            compare(component.status, Component.Ready, "EarthView.qml failed to load: " + component.errorString());
            const parent = parentItem ? parentItem : root;
            const view = createTemporaryObject(component, parent, Object.assign({
                width: parent.width,
                height: parent.height,
                body: "sun",
                motion: "fixed",
                timeScale: 0,
                clockStart: t,
                cloudMode: "off",
                nightSky: false,
                sunLiveImage: true,
                sunImageUrl: sunUrl(prefix),
                sunImageCheckOffsetMs: offset,
                sunImageRequestTimeoutMs: 2000
            }, props || {}));
            verify(view, "EarthView could not be instantiated");
            return {
                view: view,
                layer: findChild(view, "sunImageLayer"),
                scheduler: findChild(view, "redrawScheduler"),
                effect: findChild(view, "sunEffect"),
                imageA: findChild(view, "sunImageA"),
                imageB: findChild(view, "sunImageB")
            };
        }

        function setTime(r, t) {
            r.view.clockStart = t;
        }

        function state(prefix) {
            return SunImage.sharedAgent.state(sunUrl(prefix));
        }

        function failures(prefix) {
            const s = state(prefix);
            return s ? s.failures : -1;
        }

        // The live image is shown and drawn: the disc found, the shader reading the image.
        function shown(r) {
            return r.view.sunLiveImageShown && r.layer.front.status === Image.Ready && r.effect.hasImage === 1 && r.view.ready;
        }

        // The procedural Sun: no image held, the shader drawing the procedural disc.
        function procedural(r) {
            return !r.view.sunLiveImageShown && r.imageA.status === Image.Null && r.imageB.status === Image.Null
                && r.effect.hasImage === 0;
        }

        // The disc of the fixtures: SDO's geometry (x 29 to 994 on the middle row of 1024), within a
        // pixel.
        function verifyDisc(r) {
            const disc = r.view.sunImageDisc;
            verify(disc.plausible, "a plausible disc");
            compare(disc.width, 1024);
            compare(disc.height, 1024);
            verify(Math.abs(disc.center[0] * 1024 - 511.5) <= 1, "centre " + disc.center[0] * 1024 + " px");
            compare(disc.center[1], 0.5);
            verify(Math.abs(disc.radius * 1024 - 482.5) <= 1, "radius " + disc.radius * 1024 + " px");
            verify(disc.maxV * 1024 <= 995, "never below row 994: maxV " + disc.maxV * 1024 + " px");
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

        // --- The first check, 304 and a new image -------------------------------------------

        function test_checksAndConditionalGet() {
            const p = "sun-checks";
            control(p, { sdoBody: "sun1", sdoEtag: etag1, sdoLastModified: lastModified1 });
            const start = t0 + 5 * minute;
            const r = create(p, start);
            expectRequests(p, 1, "start-up");
            const first = serverLog(p)[0];
            compare(first.method, "GET");
            compare(first.path, "/" + p + sunPath);
            compare(first.ifNoneMatch, "", "no If-None-Match on the first GET");
            compare(first.ifModifiedSince, "", "no If-Modified-Since on the first GET");
            console.log("sunimage: headers sent: User-Agent \"" + first.userAgent + "\", Accept-Language \"" + first.acceptLanguage + "\"");
            tryVerify(() => shown(r), 10000, "the live image is shown");
            verifyDisc(r);
            compare(r.view.sunLiveImageLastCheckMs, start);
            verify(r.layer.front.source.toString().indexOf("data:image/jpeg;base64,") === 0, "the image comes from the GET's bytes");
            // The texture goes on below the picture: 2048 rows, half of a 4K window's 4096×4096 texture
            // atlas, keep it out of the atlas.
            compare(r.layer.front.sourceSize, Qt.size(1024, 2048));
            compare(r.effect.imageShare, 0.5);
            compare(r.layer.back.status, Image.Null, "the back image is empty");

            setTime(r, t0 + 25 * minute);
            expectRequests(p, 1, "later in the same window");
            setTime(r, t0 + 30 * minute + offset - minute);
            expectRequests(p, 1, "next window before the offset");

            // Unchanged: one conditional GET, 304, the image kept, only the clock change redraws.
            wait(200);
            let updates = r.scheduler.updateCount;
            const front = r.layer.front;
            const due = t0 + 30 * minute + offset;
            setTime(r, due);
            expectRequests(p, 2, "next window at the offset");
            const second = serverLog(p)[1];
            compare(second.method, "GET");
            compare(second.ifNoneMatch, etag1);
            compare(second.ifModifiedSince, lastModified1);
            tryVerify(() => r.view.sunLiveImageLastCheckMs === due, 5000, "the check succeeded");
            wait(200);
            compare(r.scheduler.updateCount, updates + 1, "a 304 causes no redraw");
            verify(shown(r) && r.layer.front === front, "the image is kept");

            // A new image: one GET, exactly one redraw for the swap, the old image released.
            control(p, { sdoBody: "sun2", sdoEtag: "\"sun2\"", sdoLastModified: "Mon, 14 Dec 2026 12:10:06 GMT" });
            updates = r.scheduler.updateCount;
            setTime(r, t0 + 60 * minute + offset);
            expectRequests(p, 3, "the window after the image changed");
            compare(serverLog(p)[2].ifNoneMatch, etag1);
            tryVerify(() => r.layer.front !== front && shown(r), 5000, "the new image is shown");
            wait(200);
            compare(r.scheduler.updateCount, updates + 2, "the clock change and the swap redraw once each");
            compare(r.layer.back.status, Image.Null, "the old image is released");
            verifyDisc(r);
            for (const e of serverLog(p))
                compare(e.method, "GET", "never a HEAD");

            // The next check sends the new validators.
            setTime(r, t0 + 90 * minute + offset);
            expectRequests(p, 4, "the next window");
            compare(serverLog(p)[3].ifNoneMatch, "\"sun2\"");
            compare(serverLog(p)[3].ifModifiedSince, "Mon, 14 Dec 2026 12:10:06 GMT");
        }

        // --- The three intervals ----------------------------------------------------------------

        function test_intervals_data() {
            return [{ tag: "30 min", interval: 30 }, { tag: "1 h", interval: 60 }, { tag: "3 h", interval: 180 }];
        }

        function test_intervals(data) {
            const p = "sun-interval" + data.interval;
            const w = data.interval * minute;
            const r = create(p, t0 + minute, { sunCheckIntervalMin: data.interval });
            expectRequests(p, 1, "start-up");
            tryVerify(() => shown(r), 10000, "the live image is shown");
            for (let k = 1; k <= 3; ++k) {
                setTime(r, t0 + k * w + offset - 30 * 1000);
                expectRequests(p, k, "window " + k + " just before the offset");
                setTime(r, t0 + k * w + offset);
                expectRequests(p, k + 1, "window " + k + " at the offset");
                compare(serverLog(p)[k].ifNoneMatch, etag1, "conditional");
                tryVerify(() => r.view.sunLiveImageLastCheckMs === t0 + k * w + offset, 5000, "the check succeeded");
                setTime(r, t0 + k * w + offset + 5 * minute);
                expectRequests(p, k + 1, "window " + k + " a second visit");
            }
            verify(shown(r), "the image is kept through the 304s");
        }

        // --- Failures ---------------------------------------------------------------------------

        function test_backoff() {
            const p = "sun-backoff";
            control(p, { status: 503 });
            const start = t0 + 2 * minute;
            const r = create(p, start);
            expectRequests(p, 1, "start-up");
            tryVerify(() => failures(p) === 1, 5000, "the first failure");
            tryVerify(() => r.view.ready, 10000, "the procedural Sun is shown");
            verify(procedural(r), "the procedural Sun");
            // Retries 1, 2 and 4 minutes after each failure.
            const retries = [1, 3, 7];
            for (let k = 0; k < retries.length; ++k) {
                setTime(r, start + retries[k] * minute - 1000);
                expectRequests(p, k + 1, "before retry " + (k + 1));
                setTime(r, start + retries[k] * minute);
                expectRequests(p, k + 2, "retry " + (k + 1));
                tryVerify(() => failures(p) === k + 2, 5000, "failure " + (k + 2));
                verify(procedural(r));
            }
            // Recovery: the next retry gets the image.
            control(p, { status: 200 });
            setTime(r, start + 15 * minute);
            expectRequests(p, 5, "the recovering retry");
            compare(serverLog(p)[4].ifNoneMatch, "", "nothing held: unconditional");
            tryVerify(() => shown(r), 10000, "the image after recovery");
            compare(failures(p), 0);

            // A failure while the image is shown releases it; the next success is unconditional.
            control(p, { status: 503 });
            const due = t0 + 30 * minute + offset;
            setTime(r, due);
            expectRequests(p, 6, "the next window's check");
            compare(serverLog(p)[5].ifNoneMatch, etag1, "conditional while the image was held");
            tryVerify(() => procedural(r), 5000, "both images released, the procedural Sun");
            control(p, { status: 200 });
            setTime(r, due + minute);
            expectRequests(p, 7, "the retry");
            compare(serverLog(p)[6].ifNoneMatch, "", "after a failure the GET is unconditional");
            compare(serverLog(p)[6].ifModifiedSince, "");
            tryVerify(() => shown(r), 10000, "the image is shown again");
        }

        // Connection refused (status 0), as on the lock screen and without a network: the procedural
        // Sun, the backoff, no warning.
        function test_noNetwork() {
            const url = closedBase + "/sun-nonet" + sunPath;
            const r = create("sun-nonet", t0 + 2 * minute, { sunImageUrl: url });
            tryVerify(() => SunImage.sharedAgent.state(url) !== null && SunImage.sharedAgent.state(url).failures === 1, 10000,
                "a refused connection is a failure");
            tryVerify(() => r.view.ready, 10000);
            verify(procedural(r));
            compare(SunImage.sharedAgent.state(url).retryAt, t0 + 3 * minute);
            setTime(r, t0 + 3 * minute);
            tryVerify(() => SunImage.sharedAgent.state(url).failures === 2, 10000, "the retry is refused too");
            verify(procedural(r));
        }

        function test_timeLimit() {
            const p = "sun-timelimit";
            control(p, { hang: true });
            const r = create(p, t0 + 2 * minute, { sunImageRequestTimeoutMs: 500 });
            expectRequests(p, 1, "start-up");
            tryVerify(() => failures(p) === 1, 5000, "the time limit is a failure");
            verify(!r.layer.requestTimerRunning);
            verify(procedural(r));
        }

        function test_garbage() {
            const p = "sun-garbage";
            control(p, { sdoBody: "garbage" });
            const r = create(p, t0 + 2 * minute);
            expectRequests(p, 1, "start-up");
            tryVerify(() => failures(p) === 1, 5000, "an undecodable image is a failure");
            tryVerify(() => r.view.ready, 10000);
            verify(procedural(r));
        }

        function test_cutTransfer_data() {
            return [
                { tag: "connection cut", prefix: "sun-cut", on: { cut: true } },
                { tag: "short answer", prefix: "sun-short", on: { sdoShort: true } }
            ];
        }

        // Half of a new image arrives while one is shown: a failure, and nothing of the answer is kept.
        function test_cutTransfer(data) {
            const p = data.prefix;
            const r = create(p, t0 + 2 * minute);
            tryVerify(() => shown(r), 10000, "the first image");
            control(p, Object.assign({ sdoBody: "sun2", sdoEtag: "\"sun2\"" }, data.on));
            const due = t0 + 30 * minute + offset;
            setTime(r, due);
            tryVerify(() => failures(p) === 1, 5000, "the cut transfer is a failure");
            compare(state(p).retryAt, due + minute);
            compare(state(p).held, false, "neither image nor validators held");
            tryVerify(() => procedural(r), 5000, "the procedural Sun");

            control(p, { cut: false, sdoShort: false });
            setTime(r, due + minute);
            tryVerify(() => shown(r), 10000, "the retry brings the whole image");
            verifyDisc(r);
            compare(failures(p), 0);
            compare(state(p).validators.etag, "\"sun2\"");
            compare(state(p).validators.lastModified, lastModified1);
            // The agent's own requests: Qt can send one of them again by itself when its connection closes.
            const conditions = SunImage.sharedAgent.requestLog.filter(e => e.url === sunUrl(p)).map(e => e.headers["If-None-Match"] || "");
            compare(conditions.join(), "," + etag1 + ",");
        }

        // An image without a plausible disc: a successful check that shows the procedural Sun.
        function test_noDisc() {
            const p = "sun-nodisc";
            control(p, { sdoBody: "nodisc", sdoEtag: "\"nodisc\"" });
            const start = t0 + 2 * minute;
            const r = create(p, start);
            expectRequests(p, 1, "start-up");
            tryVerify(() => r.view.sunLiveImageLastCheckMs === start, 5000, "the check succeeded");
            compare(failures(p), 0, "no failure");
            tryVerify(() => r.view.ready, 10000);
            verify(procedural(r), "the procedural Sun");
            verify(!r.view.sunImageDisc.plausible);
            setTime(r, t0 + 20 * minute);
            expectRequests(p, 1, "no retry within the window");
            setTime(r, t0 + 30 * minute + offset);
            expectRequests(p, 2, "the next window");
            compare(serverLog(p)[1].ifNoneMatch, "\"nodisc\"", "the next check is conditional");
        }

        // --- Two views ------------------------------------------------------------------------------

        function test_twoViews() {
            const p = "sun-twoviews";
            const t = t0 + 2 * minute;
            const a = create(p, t);
            const b = create(p, t);
            expectRequests(p, 1, "one GET for both views");
            tryVerify(() => shown(a) && shown(b), 10000, "both views show the image");
            const c = create(p, t + minute);
            tryVerify(() => shown(c), 10000, "a view joining later shows the image");
            expectRequests(p, 1, "no request for the joining view");
        }

        // --- Pause ----------------------------------------------------------------------------------

        function test_pausedAtCreation() {
            const p = "sun-pausedcreation";
            const r = create(p, t0 + 2 * minute, { pauseRequested: true });
            for (let k = 0; k < 3; ++k) {
                setTime(r, t0 + k * 30 * minute + offset + minute);
                wait(200);
            }
            expectRequests(p, 0, "paused from the start");
            verify(!r.layer.checkTimerRunning && !r.layer.requestTimerRunning, "no timer runs");
        }

        function test_paused() {
            const p = "sun-paused";
            const r = create(p, t0 + 2 * minute);
            expectRequests(p, 1, "start-up");
            tryVerify(() => shown(r), 10000);
            const front = r.layer.front;

            r.view.pauseRequested = true;
            verify(r.view.paused);
            setTime(r, t0 + 30 * minute + offset + minute);
            setTime(r, t0 + 60 * minute + offset + minute);
            expectRequests(p, 1, "nothing across windows while paused");
            verify(r.view.sunLiveImageShown && r.layer.front === front, "the image is kept while paused");
            verify(!r.layer.checkTimerRunning && !r.layer.requestTimerRunning);

            // Resume after a due window: exactly one check.
            r.view.pauseRequested = false;
            expectRequests(p, 2, "resume after a due window");
            tryVerify(() => r.view.sunLiveImageLastCheckMs === t0 + 60 * minute + offset + minute, 5000);

            // Pause and resume within the checked window: nothing.
            r.view.pauseRequested = true;
            setTime(r, t0 + 80 * minute);
            r.view.pauseRequested = false;
            expectRequests(p, 2, "resume within a checked window");

            // A pause during a slow GET aborts it without counting a failure; its late answer (a new
            // image) is ignored.
            control(p, { delayMs: 1000, sdoBody: "sun2", sdoEtag: "\"sun2\"" });
            setTime(r, t0 + 90 * minute + offset);
            expectRequests(p, 3, "the slow check");
            verify(r.layer.requestTimerRunning, "the time limit runs while the GET is in flight");
            const lastCheck = r.view.sunLiveImageLastCheckMs;
            const kept = r.layer.front;
            r.view.pauseRequested = true;
            compare(SunImage.sharedAgent.inFlight(), null, "the request was aborted");
            verify(!r.layer.requestTimerRunning);
            wait(1500);
            compare(failures(p), 0, "an abort is not a failure");
            compare(r.view.sunLiveImageLastCheckMs, lastCheck, "an abort is not a check");
            verify(r.view.sunLiveImageShown && r.layer.front === kept, "the image is kept, the late answer ignored");
            control(p, { delayMs: 0 });
            r.view.pauseRequested = false;
            expectRequests(p, 4, "the check after resume");
            tryVerify(() => r.layer.front !== kept && shown(r), 5000, "the new image after resume");
        }

        // Zero frames and zero requests while paused, also when a check falls due; on resume at most one
        // request and one redraw for the new image.
        function test_zeroWhilePaused() {
            const p = "sun-zeropaused";
            const r = create(p, t0 + 2 * minute);
            expectRequests(p, 1, "start-up");
            tryVerify(() => shown(r), 10000);
            const window = r.view.Window.window;
            frameSpy.target = window;
            r.view.pauseRequested = true;
            wait(300);
            drainFrames(window);
            const updates = r.scheduler.updateCount;
            frameSpy.clear();
            control(p, { sdoBody: "sun2", sdoEtag: "\"sun2\"" });
            setTime(r, t0 + 30 * minute + offset + minute);
            wait(1000);
            compare(frameSpy.count, 0, "no frame while paused");
            compare(r.scheduler.updateCount, updates, "no update while paused");
            expectRequests(p, 1, "no request while paused");
            const front = r.layer.front;
            wait(300);
            r.view.pauseRequested = false;
            expectRequests(p, 2, "one check on resume");
            tryVerify(() => r.layer.front !== front && shown(r), 5000, "the new image is shown");
            wait(300);
            compare(r.scheduler.updateCount, updates + 2, "the resume and the new image redraw once each");
        }

        // --- The setting off, other bodies, aborts and the return --------------------------------

        function test_settingOff() {
            const p = "sun-settingoff";
            const off = create(p, t0 + 2 * minute, { sunLiveImage: false });
            for (let k = 0; k < 3; ++k) {
                setTime(off, t0 + k * 30 * minute + offset + minute);
                wait(200);
            }
            expectRequests(p, 0, "the setting off");
            tryVerify(() => off.view.ready, 10000);
            verify(procedural(off));
            verify(!off.layer.checkTimerRunning && !off.layer.requestTimerRunning);

            const q = "sun-switchoff";
            const r = create(q, t0 + 2 * minute);
            expectRequests(q, 1, "start-up");
            tryVerify(() => shown(r), 10000);
            r.view.sunLiveImage = false;
            tryVerify(() => procedural(r), 2000, "released with the next update");
            compare(state(q).held, false, "the agent holds nothing");
            setTime(r, t0 + 30 * minute + offset);
            expectRequests(q, 1, "no request with the setting off");
        }

        function test_otherBodies_data() {
            return [{ tag: "earth", body: "earth" }, { tag: "mars", body: "mars" }];
        }

        function test_otherBodies(data) {
            const p = "sun-other" + data.body;
            const r = create(p, t0 + 2 * minute, { body: data.body });
            for (let k = 0; k < 3; ++k) {
                setTime(r, t0 + k * 30 * minute + offset + minute);
                wait(200);
            }
            expectRequests(p, 0, data.body + " with the live image on");
            compare(r.imageA.status, Image.Null);
            compare(r.imageB.status, Image.Null);
            verify(!r.layer.checkTimerRunning && !r.layer.requestTimerRunning);
        }

        // A body change aborts the request in flight: its late answer is ignored, no failure, no retry.
        function test_abortOnBodyChange() {
            const p = "sun-abortbody";
            control(p, { delayMs: 1500 });
            const r = create(p, t0 + 2 * minute);
            expectRequests(p, 1, "start-up");
            verify(SunImage.sharedAgent.inFlight() !== null, "the GET is in flight");
            r.view.body = "earth";
            tryVerify(() => r.view.shownBody === "earth", 10000, "the Earth is shown");
            compare(SunImage.sharedAgent.inFlight(), null, "the request was aborted");
            verify(!r.layer.requestTimerRunning);
            wait(2000);
            compare(failures(p), 0, "an abort is not a failure");
            verify(isNaN(r.view.sunLiveImageLastCheckMs), "an abort is not a check");
            compare(state(p).held, false, "the late answer is ignored");
            compare(r.imageA.status, Image.Null);
            compare(r.imageB.status, Image.Null);
            setTime(r, t0 + 4 * minute);
            expectRequests(p, 1, "no retry");
        }

        function test_returnToTheSun() {
            const p = "sun-return";
            const r = create(p, t0 + 2 * minute);
            expectRequests(p, 1, "start-up");
            tryVerify(() => shown(r), 10000);
            r.view.body = "earth";
            tryVerify(() => r.view.shownBody === "earth" && r.imageA.status === Image.Null && r.imageB.status === Image.Null, 10000,
                "the Earth shown, the Sun's images released");
            compare(state(p).held, false, "image and validators released");
            setTime(r, t0 + 5 * minute);
            expectRequests(p, 1, "nothing with the Earth");
            r.view.body = "sun";
            expectRequests(p, 2, "back to the Sun in the checked window");
            compare(serverLog(p)[1].ifNoneMatch, "", "one unconditional GET");
            tryVerify(() => shown(r), 10000, "the image is shown again");
        }

        function cleanupTestCase() {
            const log = SunImage.sharedAgent.requestLog;
            verify(log.length > 0, "the agent made no request");
            for (const e of log) {
                compare(e.method, "GET");
                verify(e.url.indexOf("http://127.0.0.1:") === 0, "a request left the loopback interface: " + JSON.stringify(e));
            }
        }
    }
}
