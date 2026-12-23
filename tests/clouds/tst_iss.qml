// SPDX-License-Identifier: MIT
// ISS orbit tests of the assembled EarthView (build/package) against the loopback server started by
// tools/clouds-test.sh (tests/clouds/server.mjs, CelesTrak's path under a per-case prefix, with
// CelesTrak's response headers: gzip and no validators; its address comes from the generated
// build/clouds/server.mjs). Each case uses its own prefix, so its URL (and the agent's state for it) is
// its own. The views show the Earth with iss on; their clocks stand still (timeScale 0) and the cases
// move them by setting clockStart. Every counted or zero-frame window starts after drainFrames
// (docs/pacing.md "Tests"). A case that checks the state before an answer has the server hold the
// answer (hold) until it has checked it. Cases:
// - joining: one GET of CelesTrak's path and query without conditional headers, gzip accepted; the
//   elements are parseCsv's of the text served; the next GET at the next window's offset, not a second
//   before; never a HEAD;
// - a new element set: exactly one update and one frame; the same and an older epoch: neither, the same
//   object;
// - created paused: no request, no timer; a pause aborts the GET in flight (no failure), nothing is
//   updated or drawn while paused, one request and one commit after the resume;
// - elements that arrive through another view while a view is paused: committed by the resume's update;
// - two views: one GET; a later view gets the elements held without a request; the owner destroyed
//   during its GET: handed to the other view;
// - a 403: nothing for 24 hours, one more request, then none, with one warning; a malformed answer and a
//   text message: refusals that change nothing;
// - a redirect to another path and one to an address out of reach: one refusal each;
// - a refused connection: a failure, silent, the retry a minute later; a hung request past a short time
//   limit: one failure;
// - iss off, Mars or the Sun shown: no request; issWanted alone and the Earth & Moon view: a request;
//   iss switched off or Mars shown during a request: aborted and the elements released; back to the
//   Earth: committed again without a request;
// - elements set by hand: committed without a request, a change while paused by the resume's update;
// - the check timer with a running clock sends the next request;
// - CelesTrak's address is the form XMLHttpRequest reports, so that it does not count as changed;
// - every request of the agent went to 127.0.0.1.
import QtQuick
import QtTest
import "../../build/package/contents/ui/issorbit.mjs" as OrbitAgent
import "../../build/package/contents/ui/sgp4.mjs" as Sgp4
import "../../build/clouds/server.mjs" as Server

Item {
    id: root

    width: 192
    height: 108

    TestCase {
        id: testCase

        name: "IssOrbit"
        when: windowShown

        readonly property real minute: 60 * 1000
        readonly property real hour: 60 * minute
        readonly property real day: 24 * hour
        // The start of a 12-hour window, the offset within each window, and the start of most cases.
        readonly property real t0: Date.UTC(2026, 11, 22, 0, 0, 0)
        readonly property real offset: 1 * hour
        readonly property real start: t0 + 5 * hour
        readonly property real nextDue: t0 + 12 * hour + offset
        readonly property string orbitPath: "/NORAD/elements/gp.php?CATNR=25544&FORMAT=CSV"
        // A loopback port where nothing listens: the request is refused (status 0), as the lock
        // screen's greeter refuses non-local requests and as without a network.
        readonly property string closedBase: "http://127.0.0.1:9"
        // The epoch in the server's default answer, as written there.
        readonly property string servedEpoch: "2026-10-19T18:10:53.957280"

        SignalSpy {
            id: frameSpy
            signalName: "frameSwapped"
        }

        function init() {
            failOnWarning(/./);
        }

        // --- Helpers ------------------------------------------------------------------

        function orbitUrl(prefix) {
            return Server.BASE + "/" + prefix + orbitPath;
        }

        function fixture(name) {
            return Qt.resolvedUrl("../../build/clouds/fixtures/" + name).toString();
        }

        // A control request to the loopback server; returns the text of the answer.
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

        // Sends the answers the server has held for the prefix, and holds none from then on.
        function release(prefix) {
            control(prefix, { hold: false });
        }

        // The server's default answer with another epoch.
        function textOfEpoch(prefix, epoch) {
            const text = control(prefix, {}).issText.replace(/\d{4}-\d\d-\d\dT[\d:.]+/, epoch);
            verify(Sgp4.parseCsv(text) !== null, "usable: " + text);
            return text;
        }

        function serverLog(prefix) {
            return JSON.parse(http("GET", "/_log/" + prefix));
        }

        // Waits until the server has received count requests for the prefix, then a little longer,
        // and checks that no more arrived.
        function expectRequests(prefix, count, label) {
            tryVerify(() => serverLog(prefix).length >= count, 5000, label + ": expected " + count + " requests, got "
                + JSON.stringify(serverLog(prefix)));
            wait(250);
            compare(serverLog(prefix).length, count, label + ": " + JSON.stringify(serverLog(prefix)));
        }

        // A view showing the Earth (the clouds' fixture maps) with the station on and its orbit from the
        // prefix's URL at the instant t, its clock standing still.
        function create(prefix, t, props) {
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
                auroras: false,
                dayMap: fixture("grey.png"),
                nightMap: fixture("night-black.png"),
                normalSpecularMap: fixture("flat.png"),
                iss: true,
                issUrl: orbitUrl(prefix),
                issCheckOffsetMs: offset
            }, props || {}));
            verify(view, "EarthView could not be instantiated");
            return {
                view: view,
                orbit: findChild(view, "issOrbit"),
                scheduler: findChild(view, "redrawScheduler"),
                window: view.Window.window
            };
        }

        // A view at the case's start whose first request has been answered and committed.
        function createWithElements(prefix, props) {
            const r = create(prefix, start, props);
            tryVerify(() => r.view.issElements !== null, 10000, "the elements are committed");
            expectRequests(prefix, 1, "start-up");
            tryVerify(() => r.view.ready, 30000, "the globe is drawn");
            return r;
        }

        function setTime(r, t) {
            r.view.clockStart = t;
        }

        function state(url) {
            return OrbitAgent.sharedAgent.state(url);
        }

        function failures(url) {
            const s = state(url);
            return s ? s.failures : -1;
        }

        function refusals(url) {
            const s = state(url);
            return s ? s.refusals : -1;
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

        // --- Joining and new elements --------------------------------------------------------------

        function test_joiningAndNextWindow() {
            const p = "iss-first";
            const served = control(p, {}).issText;
            const r = createWithElements(p);
            const first = serverLog(p)[0];
            compare(first.method, "GET");
            compare(first.path, "/" + p + orbitPath);
            compare(first.ifNoneMatch, "", "no If-None-Match");
            compare(first.ifModifiedSince, "", "no If-Modified-Since");
            verify(/\bgzip\b/.test(first.acceptEncoding), "gzip accepted: \"" + first.acceptEncoding + "\"");
            compare(JSON.stringify(r.view.issElements), JSON.stringify(Sgp4.parseCsv(served)));
            compare(r.orbit.commits, 1);
            compare(r.orbit.lastCheckMs, start);
            verify(!r.orbit.requestTimerRunning, "the time limit is stopped");

            setTime(r, t0 + 12 * hour);
            expectRequests(p, 1, "the next window before its offset");
            setTime(r, nextDue - 1000);
            expectRequests(p, 1, "a second before the offset");
            setTime(r, nextDue);
            expectRequests(p, 2, "the next window at the offset");
            tryVerify(() => r.orbit.lastCheckMs === nextDue, 5000, "the check succeeded");
            for (const e of serverLog(p)) {
                compare(e.method, "GET", "never a HEAD");
                compare(e.ifNoneMatch + e.ifModifiedSince, "", "never conditional");
            }
        }

        function test_newElements_data() {
            return [
                { tag: "a later epoch", prefix: "iss-later", epoch: "2026-12-22T06:00:00.000000", commits: 1 },
                { tag: "the same epoch", prefix: "iss-same", epoch: servedEpoch, commits: 0 },
                { tag: "an older epoch", prefix: "iss-older", epoch: "2026-10-19T06:00:00.000000", commits: 0 }
            ];
        }

        // The answer is held until the clock change's own update has been drained before the window.
        function test_newElements(data) {
            const p = data.prefix;
            const r = createWithElements(p);
            const held = r.view.issElements;
            const commits = r.orbit.commits;
            control(p, { issText: textOfEpoch(p, data.epoch), hold: true });
            frameSpy.target = r.window;
            setTime(r, nextDue);
            drainFrames(r.window);
            const updates = r.scheduler.updateCount;
            frameSpy.clear();
            verify(OrbitAgent.sharedAgent.inFlight() !== null, "not answered yet");
            release(p);
            tryVerify(() => r.orbit.lastCheckMs === nextDue, 10000, "answered: a success");
            tryCompare(r.orbit, "commits", commits + data.commits);
            tryVerify(() => frameSpy.count >= data.commits, 30000, "the frame of the new elements");
            wait(500);
            expectRequests(p, 2, "one check");
            compare(r.scheduler.updateCount, updates + data.commits, "updates");
            compare(frameSpy.count, data.commits, "frames");
            compare(r.orbit.commits, commits + data.commits);
            if (data.commits === 0)
                verify(r.view.issElements === held, "the same object");
            else
                compare(r.view.issElements.epochMs, Sgp4.parseEpoch(data.epoch));
            compare(refusals(orbitUrl(p)), 0);
        }

        // --- Pause ----------------------------------------------------------------------------------

        function test_createdPaused() {
            const p = "iss-created-paused";
            const r = create(p, start, { pauseRequested: true });
            for (let k = 0; k < 3; ++k) {
                setTime(r, t0 + k * 12 * hour + offset);
                wait(150);
            }
            expectRequests(p, 0, "paused");
            verify(!r.orbit.active && !r.orbit.checkTimerRunning && !r.orbit.requestTimerRunning, "no timer runs");
            compare(r.view.issElements, null);
            r.view.pauseRequested = false;
            expectRequests(p, 1, "the resume");
            tryVerify(() => r.view.issElements !== null, 5000);
        }

        function test_pauseAbortsInFlight() {
            const p = "iss-pause";
            const url = orbitUrl(p);
            const r = createWithElements(p);
            const held = r.view.issElements;
            control(p, { issText: textOfEpoch(p, "2026-12-22T06:00:00.000000"), hold: true });
            setTime(r, nextDue);
            expectRequests(p, 2, "the check held by the server");
            verify(OrbitAgent.sharedAgent.inFlight() !== null, "the GET is in flight");
            verify(r.orbit.requestTimerRunning, "the time limit runs");

            r.view.pauseRequested = true;
            verify(r.view.paused);
            compare(OrbitAgent.sharedAgent.inFlight(), null, "the GET was aborted");
            verify(!r.orbit.requestTimerRunning && !r.orbit.checkTimerRunning, "no timer runs");
            frameSpy.target = r.window;
            drainFrames(r.window);
            const updates = r.scheduler.updateCount;
            frameSpy.clear();
            release(p);
            wait(1000);
            compare(frameSpy.count, 0, "no frame while paused");
            compare(r.scheduler.updateCount, updates, "no update while paused");
            verify(r.view.issElements === held, "the late answer is ignored");
            compare(failures(url), 0, "an abort is not a failure");
            compare(refusals(url), 0, "nor a refusal");
            compare(r.orbit.lastCheckMs, start, "nor a success");
            expectRequests(p, 2, "no request while paused");

            control(p, { delayMs: 500 });
            r.view.pauseRequested = false;
            expectRequests(p, 3, "one request after the resume");
            tryCompare(r.orbit, "commits", 2, 10000);
            wait(300);
            compare(r.scheduler.updateCount, updates + 2, "the resume and the commit update once each");
        }

        function test_arrivedWhilePausedCommitsOnResume() {
            const p = "iss-arrive-paused";
            const a = createWithElements(p);
            const b = create(p, start);
            tryVerify(() => b.view.issElements !== null, 10000);
            const held = b.view.issElements;
            tryVerify(() => b.view.ready, 30000);
            b.view.pauseRequested = true;
            wait(300);
            const updates = b.scheduler.updateCount;
            control(p, { issText: textOfEpoch(p, "2026-12-22T06:00:00.000000") });
            setTime(b, nextDue);
            setTime(a, nextDue);
            tryCompare(a.orbit, "commits", 2, 10000);
            wait(500);
            verify(b.view.issElements === held, "not committed while paused");
            compare(b.scheduler.updateCount, updates, "no update while paused");
            b.view.pauseRequested = false;
            verify(b.view.issElements === a.view.issElements, "committed by the resume's update");
            compare(b.scheduler.updateCount, updates + 1);
            wait(300);
            compare(b.scheduler.updateCount, updates + 1, "exactly one update");
            expectRequests(p, 2, "one GET for both");
        }

        // --- Several views ---------------------------------------------------------------------------

        function test_twoViewsShareOneGet() {
            const p = "iss-two";
            control(p, { delayMs: 500 });
            const a = create(p, start);
            const b = create(p, start);
            tryVerify(() => a.view.issElements !== null && b.view.issElements !== null, 10000, "both commit");
            verify(a.view.issElements === b.view.issElements, "the same object");
            expectRequests(p, 1, "one GET for both");
            const c = create(p, start + hour);
            tryVerify(() => c.view.issElements !== null, 10000, "a later view gets the elements held");
            expectRequests(p, 1, "without a request");
        }

        function test_ownerDestroyedHandsOver() {
            const p = "iss-owner";
            control(p, { hold: true });
            const a = create(p, start);
            tryVerify(() => OrbitAgent.sharedAgent.inFlight() !== null, 5000, "the first view's GET");
            const seq = OrbitAgent.sharedAgent.inFlight().seq;
            const b = create(p, start);
            expectRequests(p, 1, "one GET");
            a.view.destroy();
            tryVerify(() => {
                const f = OrbitAgent.sharedAgent.inFlight();
                return f !== null && f.seq !== seq;
            }, 10000, "handed over");
            release(p);
            tryVerify(() => b.view.issElements !== null, 10000, "the other view commits");
            expectRequests(p, 2, "the aborted GET and the second view's");
            compare(failures(orbitUrl(p)), 0);
        }

        // --- Refusals and failures ----------------------------------------------------------------

        function test_refusalStops() {
            const p = "iss-403";
            const url = orbitUrl(p);
            const r = createWithElements(p);
            const held = r.view.issElements;
            control(p, { status: 403 });
            setTime(r, nextDue);
            tryVerify(() => refusals(url) === 1, 5000, "a refusal");
            verify(r.view.issElements === held, "the elements stay");
            r.view.timeScale = 1;
            verify(r.orbit.checkTimerRunning, "the next attempt is planned");
            r.view.timeScale = 0;
            setTime(r, nextDue + day - 1000);
            expectRequests(p, 2, "a second before 24 hours have passed");
            ignoreWarning(/^IssOrbit: no further request to http:\/\/127\.0\.0\.1:.*HTTP status 403$/);
            setTime(r, nextDue + day);
            tryVerify(() => state(url).stopped, 5000, "stopped by the second refusal");
            expectRequests(p, 3, "one more request");
            control(p, { status: 200 });
            for (const days of [1, 2, 7, 30]) {
                setTime(r, nextDue + day + days * day);
                wait(100);
            }
            expectRequests(p, 3, "none after it");
            r.view.timeScale = 1;
            verify(!r.orbit.checkTimerRunning && !r.orbit.requestTimerRunning, "no timer runs");
            verify(r.view.issElements === held, "the elements stay");
        }

        function test_unusableAnswerChangesNothing_data() {
            return [
                { tag: "a malformed row", prefix: "iss-malformed", malformed: true },
                { tag: "a text message", prefix: "iss-message", malformed: false }
            ];
        }

        function test_unusableAnswerChangesNothing(data) {
            const p = data.prefix;
            const url = orbitUrl(p);
            const r = createWithElements(p);
            const held = r.view.issElements;
            const text = data.malformed ? textOfEpoch(p, "2026-12-22T06:00:00.000000").replace("51.6325", "")
                : "GP data has not updated since your last successful download.";
            control(p, { issText: text, hold: true });
            frameSpy.target = r.window;
            setTime(r, nextDue);
            drainFrames(r.window);
            const updates = r.scheduler.updateCount;
            frameSpy.clear();
            verify(OrbitAgent.sharedAgent.inFlight() !== null, "not answered yet");
            release(p);
            tryVerify(() => refusals(url) === 1, 10000, "a refusal");
            wait(500);
            compare(r.scheduler.updateCount, updates, "no update");
            compare(frameSpy.count, 0, "no frame");
            verify(r.view.issElements === held, "the elements stay");
            compare(state(url).retryAt, nextDue + day);
            expectRequests(p, 2, "no retry");
        }

        function test_redirectIsRefusal_data() {
            return [
                { tag: "to another path", prefix: "iss-moved", target: Server.BASE + "/iss-moved/moved/gp.php", requests: 2 },
                { tag: "to an address out of reach", prefix: "iss-moved-closed", target: closedBase + "/gp.php", requests: 1 }
            ];
        }

        // XMLHttpRequest follows the redirect by itself; the second one ends with status 0.
        function test_redirectIsRefusal(data) {
            const p = data.prefix;
            const url = orbitUrl(p);
            control(p, { issRedirect: data.target });
            const r = create(p, start);
            tryVerify(() => refusals(url) === 1, 10000, "a refusal");
            compare(failures(url), 0, "not a failure");
            compare(state(url).retryAt, start + day);
            compare(r.view.issElements, null, "no elements");
            setTime(r, start + 12 * hour);
            expectRequests(p, data.requests, "the redirect followed once");
        }

        function test_noConnection() {
            const url = closedBase + "/iss-refused" + orbitPath;
            const r = create("iss-refused", start, { issUrl: url });
            tryVerify(() => failures(url) === 1, 10000, "a refused connection is a failure");
            compare(state(url).retryAt, start + minute);
            compare(refusals(url), 0);
            setTime(r, start + minute);
            tryVerify(() => failures(url) === 2, 10000, "the retry a minute later");
            compare(state(url).retryAt, start + 3 * minute);
            compare(r.view.issElements, null);
        }

        // The view is paused until it has joined the agent, so the GET starts with the resume.
        function test_hungRequestTimesOut() {
            const p = "iss-hung";
            const url = orbitUrl(p);
            control(p, { hang: true });
            const r = create(p, start, { issRequestTimeoutMs: 1500, pauseRequested: true });
            tryVerify(() => state(url) !== null, 30000, "the paused view joins the agent");
            expectRequests(p, 0, "paused");
            r.view.pauseRequested = false;
            // Checked without a wait in between: the short limit is running.
            const inFlight = OrbitAgent.sharedAgent.inFlight();
            verify(inFlight !== null && inFlight.url === url, "the GET is in flight");
            verify(r.orbit.requestTimerRunning, "the time limit runs");
            compare(failures(url), 0, "no failure yet");
            tryVerify(() => failures(url) === 1, 10000, "the time limit is a failure");
            verify(!r.orbit.requestTimerRunning);
            compare(OrbitAgent.sharedAgent.inFlight(), null);
            compare(state(url).retryAt, start + minute);
            expectRequests(p, 1, "the hung GET");
            compare(failures(url), 1, "one failure");
        }

        // --- Who requests ---------------------------------------------------------------------------

        function test_noRequest_data() {
            return [
                { tag: "iss off", prefix: "iss-none-off", props: { iss: false } },
                { tag: "mars", prefix: "iss-none-mars", props: { body: "mars" } },
                { tag: "sun", prefix: "iss-none-sun", props: { body: "sun", issWanted: true } }
            ];
        }

        function test_noRequest(data) {
            const p = data.prefix;
            const r = create(p, start, data.props);
            for (let k = 0; k < 3; ++k) {
                setTime(r, t0 + k * 12 * hour + offset);
                wait(150);
            }
            expectRequests(p, 0, data.tag);
            compare(state(orbitUrl(p)), null, "the agent holds no state for the URL");
            compare(r.view.issElements, null);
            verify(!r.orbit.active && !r.orbit.checkTimerRunning && !r.orbit.requestTimerRunning);
        }

        function test_requests_data() {
            return [
                { tag: "issWanted alone", prefix: "iss-wanted", props: { iss: false, issWanted: true } },
                { tag: "the Earth & Moon view", prefix: "iss-earthmoon", props: { view: "earthMoon" } }
            ];
        }

        function test_requests(data) {
            const r = create(data.prefix, start, data.props);
            tryVerify(() => r.view.issElements !== null, 10000, "the elements are committed");
            expectRequests(data.prefix, 1, data.tag);
        }

        function test_leavingReleasesAndReturning_data() {
            return [
                { tag: "iss off", prefix: "iss-leave-off", away: { iss: false }, back: { iss: true } },
                { tag: "mars", prefix: "iss-leave-mars", away: { body: "mars" }, back: { body: "earth" } }
            ];
        }

        function test_leavingReleasesAndReturning(data) {
            const p = data.prefix;
            const url = orbitUrl(p);
            const r = createWithElements(p);
            const held = r.view.issElements;
            Object.assign(r.view, data.away);
            tryVerify(() => r.view.issElements === null, 5000, "released");
            tryVerify(() => !r.view.bodySwitchPending, 10000);
            setTime(r, start + hour);
            Object.assign(r.view, data.back);
            tryVerify(() => r.view.issElements === held, 10000, "committed again");
            expectRequests(p, 1, "without a request");
            tryVerify(() => !r.view.bodySwitchPending, 10000);

            // The same during a request.
            control(p, { hold: true });
            setTime(r, nextDue);
            expectRequests(p, 2, "the check held by the server");
            verify(OrbitAgent.sharedAgent.inFlight() !== null, "the GET is in flight");
            Object.assign(r.view, data.away);
            tryVerify(() => r.view.issElements === null, 10000, "released");
            compare(OrbitAgent.sharedAgent.inFlight(), null, "the GET was aborted");
            verify(!r.orbit.requestTimerRunning);
            release(p);
            wait(1000);
            compare(failures(url), 0, "an abort is not a failure");
            compare(state(url).lastSuccessMs, start, "the late answer is ignored");
            setTime(r, nextDue + day);
            expectRequests(p, 2, "none while away");
        }

        // --- Elements set by hand ----------------------------------------------------------------------

        function test_elementsOverride() {
            const p = "iss-override";
            const one = Sgp4.parseCsv(textOfEpoch(p, "2026-12-22T01:00:00.000000"));
            const two = Sgp4.parseCsv(textOfEpoch(p, "2026-12-22T02:00:00.000000"));
            const r = create(p, start, { issElementsOverride: one });
            tryVerify(() => r.view.issElements !== null, 10000, "committed");
            compare(r.view.issElements.epochMs, one.epochMs);
            setTime(r, nextDue);
            r.view.pauseRequested = true;
            wait(300);
            const updates = r.scheduler.updateCount;
            r.view.issElementsOverride = two;
            wait(300);
            compare(r.view.issElements.epochMs, one.epochMs, "not committed while paused");
            r.view.pauseRequested = false;
            compare(r.view.issElements.epochMs, two.epochMs, "committed by the resume's update");
            compare(r.scheduler.updateCount, updates + 1);
            expectRequests(p, 0, "no request");
            compare(state(orbitUrl(p)), null);
            r.view.issElementsOverride = null;
            expectRequests(p, 1, "without it the orbit is requested");
        }

        // --- The check timer and CelesTrak's address -----------------------------------------------------

        function test_checkTimer() {
            const p = "iss-timer";
            const r = createWithElements(p);
            setTime(r, nextDue - 2000);
            r.view.timeScale = 1;
            verify(r.orbit.checkTimerRunning, "armed for the next request");
            tryVerify(() => r.orbit.lastCheckMs > start, 20000, "the timer sends the request");
            verify(r.orbit.lastCheckMs >= nextDue, "not before it is due");
            expectRequests(p, 2, "one request");
            verify(r.orbit.checkTimerRunning, "armed for the one after it");
        }

        function test_celestrakAddress() {
            compare(Qt.url(OrbitAgent.ORBIT_URL).toString(), OrbitAgent.ORBIT_URL);
        }

        function cleanupTestCase() {
            const log = OrbitAgent.sharedAgent.requestLog;
            verify(log.length > 0, "the agent made no request");
            for (const e of log) {
                compare(e.method, "GET");
                verify(e.url.indexOf("http://127.0.0.1:") === 0, "a request left the loopback interface: " + JSON.stringify(e));
            }
        }
    }
}
