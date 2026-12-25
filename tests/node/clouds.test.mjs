// SPDX-License-Identifier: MIT
// Checks of package/contents/ui/clouds.mjs: the cloud modes, which live map a view shows, and the hub's
// fetch policy with fake views on a simulated clock: one conditional GET per 3-hour window at the window start
// plus the offset, what each answer means, the picture held and when it is dropped, one request for several
// views, the backoff sequence and recovery, pause, aborts and time-outs, fencing of stale reports, backwards
// clock jumps, and the worst-case number of requests and bytes per day under adversarial servers with
// frequent changes of the mode and the size. Expected values are derived here from the policy constants.
import { test } from "node:test";
import assert from "node:assert/strict";

import * as clouds from "../../package/contents/ui/clouds.mjs";
import { VIEWS } from "../../package/contents/ui/camera.mjs";
import { windowWanted } from "../../package/contents/ui/detail.mjs";

const MIN = 60 * 1000;
const HOUR = 60 * MIN;
const DAY = 24 * HOUR;
const W = clouds.WINDOW_MS;
// A window boundary: 2024-06-20 00:00 UTC.
const T0 = Date.UTC(2024, 5, 20, 0, 0, 0);
const OFFSET = 25 * MIN;
const BASE = "http://127.0.0.1:1/test/images/";
const URL4K = clouds.liveImageUrl(BASE, "4096x2048");
const URL8K = clouds.liveImageUrl(BASE, "8192x4096");
const URL2K = clouds.liveImageUrl(BASE, "2048x1024");
const E1 = "\"e1\"", E2 = "\"e2\"", E3 = "\"e3\"";

// --- Fake views ---------------------------------------------------------------------------

// A fake view: records what the hub asks of it.
function makeAgent(hub, name) {
    const agent = { name: name, id: 0, get: null, aborted: [], shown: [], requestTimer: null, deadline: NaN };
    agent.id = hub.register({
        startGet(seq, url, ifNoneMatch, known) {
            assert.equal(agent.get, null, name + " still runs a request");
            agent.get = { seq: seq, url: url, ifNoneMatch: ifNoneMatch, known: known };
        },
        abortGet(seq) { agent.aborted.push(seq); },
        show(picture) { agent.shown.push(picture); },
        armRequestTimer(seq, ms) { agent.requestTimer = { seq: seq, ms: ms }; },
        stopRequestTimer() { agent.requestTimer = null; },
        armCheckTimer(deadline) { agent.deadline = deadline; },
        changed() {}
    });
    return agent;
}

function want(hub, agent, url, now, state) {
    const s = Object.assign({ live: true, paused: false }, state || {});
    hub.update(agent.id, { url: url, live: s.live, active: s.live && !s.paused, offsetMs: OFFSET }, now);
}

const pause = (hub, agent, url, now) => want(hub, agent, url, now, { paused: true });
// The view shows no live clouds: Off, Built-in, or another body.
function leave(hub, agent, url, now) {
    want(hub, agent, url, now, { live: false });
    hub.update(agent.id, { has: 0 }, now);
}

// The view's worker answers its request.
function answer(hub, agent, reply, now) {
    assert.ok(agent.get, agent.name + " has no request");
    const seq = agent.get.seq;
    if (reply.outcome !== "packed" && reply.outcome !== "whole")
        agent.get = null;
    hub.getDone(seq, Object.assign({ status: 200, etag: "", width: 0, height: 0 }, reply), now);
}

// A new map arrives: its announcement, then its text.
function deliver(hub, agent, etag, text, now, outcome) {
    answer(hub, agent, { outcome: outcome || "packed", etag: etag, width: 4096, height: 528 }, now);
    const seq = agent.get.seq;
    agent.get = null;
    hub.pictureDone(seq, text, now);
}

const notModified = (hub, agent, now) => answer(hub, agent, { status: 304, outcome: "unchanged" }, now);
const fail = (hub, agent, now) => answer(hub, agent, { status: 503, outcome: "failed" }, now);
const texts = agent => agent.shown.map(p => p.text);
const conditions = hub => hub.requestLog.map(e => e.ifNoneMatch);

// A hub with a view that holds version e1 of URL4K, brought by a check at T0 + MIN.
function checked() {
    const hub = clouds.createHub(), a = makeAgent(hub, "a");
    want(hub, a, URL4K, T0 + MIN);
    deliver(hub, a, E1, "one", T0 + MIN);
    assert.deepEqual(texts(a), ["one"]);
    return { hub, a };
}

// --- Modes and maps -------------------------------------------------------------------------

test("cloud modes: live by default, unknown values act as live", () => {
    assert.equal(clouds.DEFAULT_CLOUD_MODE, "live");
    for (const m of ["live", "bundled", "off"])
        assert.equal(clouds.effectiveCloudMode(m), m);
    for (const m of ["", "drift", undefined, null])
        assert.equal(clouds.effectiveCloudMode(m), "live");
});

test("which live map: 8K above zoom 1, 4K otherwise, 2K in the ISS views", () => {
    assert.equal(clouds.CLOUD_FINE_ZOOM, 1);
    for (const zoom of [0.3, VIEWS.farOut.zoom, 0.95, 1])
        assert.equal(clouds.liveResolution({ zoom: zoom, issView: false }), "4096x2048", "zoom " + zoom);
    for (const zoom of [1 + 1e-9, 1.25, 1.5, 2.2, 4.2])
        assert.equal(clouds.liveResolution({ zoom: zoom, issView: false }), "8192x4096", "zoom " + zoom);
    for (const zoom of [0.3, 1, 1.25, 2.59, 3.05])
        assert.equal(clouds.liveResolution({ zoom: zoom, issView: true }), "2048x1024", "ISS view, zoom " + zoom);
    const byView = Object.fromEntries(Object.keys(VIEWS).map(v => [v, clouds.liveResolution({ zoom: VIEWS[v].zoom, issView: false })]));
    for (const v of ["sideView", "sideViewMirrored", "closeUp", "horizon"])
        assert.equal(byView[v], "8192x4096", v);
    for (const v of ["wholeEarth", "farOut"])
        assert.equal(byView[v], "4096x2048", v);
});

test("the detail window keeps its own limit, zoom 1.5", () => {
    const view = zoom => ({ tiles: true, base: "file:///tiles/", body: "earth", mapsBody: "earth", earthMoon: false, issView: "", zoom: zoom,
        motion: "fixed", orbitSpeed: 0 });
    assert.equal(clouds.CLOSE_ZOOM, 1.5);
    assert.equal(windowWanted(view(1.5)), false);
    assert.equal(windowWanted(view(1.51)), true);
});

test("live map URLs, which are packed, and which take as much memory as a whole 4096x2048 map", () => {
    assert.equal(clouds.liveImageUrl(clouds.LIVE_BASE_URL, "4096x2048"), "https://clouds.matteason.co.uk/images/4096x2048/clouds.jpg");
    assert.deepEqual([URL2K, URL4K, URL8K].map(clouds.isPackedMap), [false, true, true]);
    assert.deepEqual([URL2K, URL4K, URL8K].map(u => clouds.isLargeMap(u, true)), [false, false, true]);
    assert.deepEqual([URL2K, URL4K, URL8K].map(u => clouds.isLargeMap(u, false)), [false, true, true]);
});

test("window math, backoff and the offset range", () => {
    assert.equal(W, 3 * HOUR);
    assert.equal(clouds.windowIndex(T0) * W, T0, "T0 is a window start");
    assert.equal(clouds.windowIndex(T0 + W - 1), clouds.windowIndex(T0));
    assert.equal(clouds.windowIndex(T0 + W), clouds.windowIndex(T0) + 1);
    const minutes = [1, 2, 3, 4, 5, 6, 7, 8, 9].map(n => clouds.backoffMs(n) / MIN);
    assert.deepEqual(minutes, [1, 2, 4, 8, 16, 32, 60, 60, 60]);
    assert.equal(clouds.checkOffsetMs(() => 0, NaN), 0);
    assert.equal(clouds.checkOffsetMs(() => 0.999999999, NaN), W - 1);
    assert.equal(clouds.checkOffsetMs(() => 0.5, NaN), W / 2);
    assert.equal(clouds.checkOffsetMs(() => 0.5, OFFSET), OFFSET);
});

test("the offset is drawn once per URL from the hub's random source", () => {
    let draws = 0;
    const hub = clouds.createHub({ random: () => { draws++; return 0.25; } });
    const a = makeAgent(hub, "a");
    for (const url of [URL4K, URL8K, URL4K])
        hub.update(a.id, { url: url, live: true, active: true }, T0);
    assert.equal(hub.urlState(URL4K).offsetMs, W / 4);
    assert.equal(draws, 2, "one draw per URL");
});

// --- Checks and answers -----------------------------------------------------------------------

test("start-up asks at once without a condition, then once per window with the last ETag; 304 brings no picture", () => {
    const hub = clouds.createHub(), a = makeAgent(hub, "a"), start = T0 + 70 * MIN;
    want(hub, a, URL4K, start);
    assert.deepEqual(hub.requestLog, [{ method: "GET", url: URL4K, ifNoneMatch: "" }]);
    assert.deepEqual(a.get.known, []);
    assert.equal(a.requestTimer.ms, clouds.GET_TIMEOUT_MS);
    deliver(hub, a, E1, "one", start + 1000);
    assert.equal(a.requestTimer, null);
    assert.equal(hub.lastSuccessMs(URL4K), start + 1000);
    assert.deepEqual(a.shown.map(p => [p.url, p.etag, p.text, p.packed, p.width, p.height]), [[URL4K, E1, "one", true, 4096, 528]]);
    for (let w = 1; w <= 4; ++w) {
        const due = T0 + w * W + OFFSET;
        assert.equal(a.deadline, due, "window " + w);
        hub.evaluate(due - 1); // a timer firing early only re-arms
        assert.equal(hub.requestLog.length, w);
        hub.evaluate(due);
        assert.deepEqual(hub.requestLog[w], { method: "GET", url: URL4K, ifNoneMatch: E1 });
        assert.deepEqual(a.get.known, [E1]);
        assert.ok(isNaN(a.deadline), "no deadline while the request is in flight");
        notModified(hub, a, due);
        assert.equal(hub.lastSuccessMs(URL4K), due);
    }
    assert.equal(a.shown.length, 1);
});

test("a 200 with the same ETag, and one without an ETag and with the same text, are the same version", () => {
    const { hub, a } = checked();
    hub.evaluate(T0 + W + OFFSET);
    answer(hub, a, { outcome: "unchanged", etag: E1 }, T0 + W + OFFSET);
    assert.equal(hub.lastSuccessMs(URL4K), T0 + W + OFFSET);
    hub.evaluate(T0 + 2 * W + OFFSET);
    deliver(hub, a, "", "one", T0 + 2 * W + OFFSET);
    assert.equal(hub.lastSuccessMs(URL4K), T0 + 2 * W + OFFSET);
    assert.equal(a.shown.length, 1, "nothing new to show");
    // The server now names no version, so the next request has no condition.
    hub.evaluate(T0 + 3 * W + OFFSET);
    assert.equal(a.get.ifNoneMatch, "");
    deliver(hub, a, "", "two", T0 + 3 * W + OFFSET);
    assert.deepEqual(texts(a), ["one", "two"]);
});

test("a new version is shown once by every view", () => {
    const { hub, a } = checked(), b = makeAgent(hub, "b");
    want(hub, b, URL4K, T0 + 2 * MIN);
    assert.deepEqual(texts(b), ["one"], "the picture held");
    hub.evaluate(T0 + W + OFFSET);
    deliver(hub, a, E2, "two", T0 + W + OFFSET);
    hub.evaluate(T0 + W + OFFSET + MIN);
    for (const x of [a, b])
        assert.deepEqual(texts(x), ["one", "two"], x.name);
    assert.equal(a.shown[1], b.shown[1]);
    assert.notEqual(a.shown[0].id, a.shown[1].id);
    assert.equal(hub.requestLog.length, 2);
});

test("no second request within a checked window, whatever triggers an evaluation", () => {
    const { hub, a } = checked();
    for (let t = T0 + MIN; t < T0 + W; t += 7 * MIN) {
        hub.evaluate(t);
        want(hub, a, URL4K, t);
    }
    assert.equal(hub.requestLog.length, 1);
});

test("an unusable version is transferred once, then only asked for with its ETag; what is shown stays", () => {
    const { hub, a } = checked();
    let t = T0 + W + OFFSET;
    hub.evaluate(t);
    answer(hub, a, { outcome: "unusable", etag: E2 }, t);
    const s = hub.urlState(URL4K);
    assert.equal(s.failures, 0, "no backoff");
    assert.equal(s.lastCheckWindow, clouds.windowIndex(t));
    assert.equal(s.lastSuccessMs, T0 + MIN, "no success");
    assert.equal(s.picture.text, "one");
    assert.equal(a.deadline, T0 + 2 * W + OFFSET);

    // 304 for the unusable version: checked again, and still no success.
    t += W;
    hub.evaluate(t);
    assert.equal(a.get.ifNoneMatch, E2);
    assert.deepEqual(a.get.known, [E2, E1]);
    notModified(hub, a, t);
    assert.equal(hub.urlState(URL4K).failures, 0);
    assert.equal(hub.lastSuccessMs(URL4K), T0 + MIN);
    // A server that ignores the condition: the worker cuts the transfer at the known ETag.
    t += W;
    hub.evaluate(t);
    answer(hub, a, { outcome: "unchanged", etag: E2 }, t);
    assert.equal(hub.urlState(URL4K).lastCheckWindow, clouds.windowIndex(t));
    // The version held is back: a success.
    t += W;
    hub.evaluate(t);
    answer(hub, a, { outcome: "unchanged", etag: E1 }, t);
    assert.equal(hub.lastSuccessMs(URL4K), t);
    hub.evaluate(t + W);
    assert.equal(a.get.ifNoneMatch, E1);
    assert.equal(a.shown.length, 1);
});

test("an unusable first version: nothing is shown, one request per window", () => {
    const hub = clouds.createHub(), a = makeAgent(hub, "a");
    want(hub, a, URL4K, T0);
    answer(hub, a, { outcome: "unusable", etag: E1 }, T0);
    for (let t = T0; t < T0 + W; t += 10 * MIN)
        hub.evaluate(t);
    assert.equal(hub.requestLog.length, 1);
    hub.evaluate(a.deadline);
    assert.deepEqual(conditions(hub), ["", E1]);
    notModified(hub, a, a.deadline);
    assert.equal(a.shown.length, 0);
    assert.ok(isNaN(hub.lastSuccessMs(URL4K)));
});

test("a picture that did not decode is an unusable version", () => {
    const { hub, a } = checked();
    const t = T0 + W + OFFSET;
    hub.evaluate(t);
    deliver(hub, a, E2, "two", t);
    hub.undecodable(a.shown[1].id, t + 1000);
    const s = hub.urlState(URL4K);
    assert.equal(s.picture, null);
    assert.equal(s.failures, 0);
    assert.equal(s.lastSuccessMs, T0 + MIN);
    assert.equal(a.deadline, T0 + 2 * W + OFFSET);
    hub.undecodable(a.shown[0].id, t + 2000); // a picture replaced long ago: no change
    hub.evaluate(T0 + 2 * W + OFFSET);
    assert.equal(a.get.ifNoneMatch, E2);
});

test("a 304 to a request without a condition is a failure", () => {
    const hub = clouds.createHub(), a = makeAgent(hub, "a");
    want(hub, a, URL4K, T0);
    notModified(hub, a, T0);
    assert.equal(hub.urlState(URL4K).failures, 1);
    assert.equal(a.deadline, T0 + MIN);
});

// --- Backoff --------------------------------------------------------------------------------------

test("failures back off 1, 2, 4 … 60 minutes and recovery returns to the window schedule", () => {
    const hub = clouds.createHub(), a = makeAgent(hub, "a"), start = T0 + 10 * MIN;
    want(hub, a, URL4K, start);
    const attempts = [start];
    fail(hub, a, start);
    for (let i = 0; i < 8; ++i) {
        const next = a.deadline;
        hub.evaluate(next - 1);
        assert.equal(a.get, null, "no attempt just before the retry time");
        hub.evaluate(next);
        attempts.push(next);
        answer(hub, a, { status: 0, outcome: "failed" }, next); // a refused connection, or a transfer cut off
    }
    assert.deepEqual(attempts.map(x => (x - start) / MIN), [0, 1, 3, 7, 15, 31, 63, 123, 183]);
    assert.equal(hub.urlState(URL4K).failures, 9);
    assert.ok(isNaN(hub.lastSuccessMs(URL4K)));
    const t = a.deadline;
    hub.evaluate(t);
    deliver(hub, a, E1, "one", t);
    assert.equal(hub.urlState(URL4K).failures, 0);
    assert.equal(a.deadline, (clouds.windowIndex(t) + 1) * W + OFFSET);
});

test("a time-out is a failure; the retry waits for the worker's answer and its own time", () => {
    const hub = clouds.createHub(), a = makeAgent(hub, "a");
    hub.update(a.id, { url: URL4K, live: true, active: true, timeoutMs: 5000, offsetMs: OFFSET }, T0);
    assert.equal(a.requestTimer.ms, 5000);
    const seq = a.get.seq;
    hub.timedOut(seq, T0 + 5000);
    assert.deepEqual(a.aborted, [seq]);
    assert.equal(hub.urlState(URL4K).failures, 1);
    hub.timedOut(seq, T0 + 6000);
    assert.equal(hub.urlState(URL4K).failures, 1, "counted once");
    hub.evaluate(T0 + 5000 + MIN);
    assert.equal(hub.requestLog.length, 1, "the worker has not answered yet");
    answer(hub, a, { status: 0, outcome: "aborted" }, T0 + 6000 + MIN);
    assert.equal(hub.requestLog.length, 2);
    assert.equal(hub.urlState(URL4K).failures, 1);
});

// --- Several views, one picture ----------------------------------------------------------------------

test("two views, one GET, both shown; a third joins without a request", () => {
    const hub = clouds.createHub(), a = makeAgent(hub, "a"), b = makeAgent(hub, "b"), c = makeAgent(hub, "c");
    want(hub, a, URL4K, T0);
    want(hub, b, URL4K, T0);
    deliver(hub, a, E1, "one", T0);
    want(hub, c, URL4K, T0 + MIN);
    for (const x of [a, b, c])
        assert.deepEqual(texts(x), ["one"], x.name);
    assert.equal(hub.requestLog.length, 1);
});

test("two URLs due together: one request at a time", () => {
    const hub = clouds.createHub(), a = makeAgent(hub, "a"), b = makeAgent(hub, "b");
    want(hub, a, URL4K, T0);
    want(hub, b, URL8K, T0);
    assert.equal(hub.requestLog.length, 1);
    assert.ok(isNaN(b.deadline), "waits for the request in flight");
    answer(hub, a, { outcome: "packed", etag: E1, width: 4096, height: 528 }, T0);
    assert.equal(hub.requestLog.length, 1, "the picture has not been handed over yet");
    hub.pictureDone(a.get.seq, "one", T0);
    assert.equal(b.get.url, URL8K);
});

// --- The picture held -------------------------------------------------------------------------------

test("back from Off, Built-in or another body, and from another size, within the window: the picture held, no request", () => {
    const { hub, a } = checked();
    leave(hub, a, URL4K, T0 + 2 * MIN);
    want(hub, a, URL4K, T0 + HOUR);
    assert.deepEqual(texts(a), ["one", "one"]);
    want(hub, a, URL8K, T0 + HOUR + MIN);
    deliver(hub, a, E2, "eight", T0 + HOUR + MIN);
    want(hub, a, URL4K, T0 + HOUR + 2 * MIN);
    want(hub, a, URL8K, T0 + HOUR + 3 * MIN);
    assert.deepEqual(texts(a), ["one", "one", "eight", "one", "eight"]);
    assert.equal(hub.requestLog.length, 2);
    // A view that still shows the picture is not told again.
    want(hub, a, URL8K, T0 + HOUR + 4 * MIN, { live: false });
    want(hub, a, URL8K, T0 + HOUR + 5 * MIN);
    assert.equal(a.shown.length, 5);
});

test("a picture of the window before is shown at once and checked at the offset", () => {
    const { hub, a } = checked();
    leave(hub, a, URL4K, T0 + 2 * MIN);
    want(hub, a, URL4K, T0 + W + MIN);
    assert.deepEqual(texts(a), ["one", "one"]);
    assert.equal(hub.requestLog.length, 1);
    assert.equal(a.deadline, T0 + W + OFFSET);
});

test("two windows later a picture still held is checked before it is shown", () => {
    const { hub, a } = checked();
    leave(hub, a, URL4K, T0 + 2 * MIN);
    const t = T0 + 2 * W + MIN;
    want(hub, a, URL4K, t);
    assert.deepEqual(conditions(hub), ["", E1]);
    assert.equal(a.shown.length, 1);
    notModified(hub, a, t);
    assert.deepEqual(texts(a), ["one", "one"], "confirmed without a transfer");
});

test("a picture is dropped once no live view wants it and its check is older than the window before; its ETag goes too", () => {
    const { hub, a } = checked();
    want(hub, a, URL8K, T0 + 2 * MIN);
    deliver(hub, a, E2, "eight", T0 + 2 * MIN);
    hub.evaluate(T0 + W + OFFSET);
    notModified(hub, a, T0 + W + OFFSET);
    assert.equal(hub.urlState(URL4K).picture.text, "one");
    hub.evaluate(T0 + 2 * W);
    assert.equal(hub.urlState(URL4K).picture, null);
    assert.equal(hub.urlState(URL4K).etag, "");
    assert.equal(hub.urlState(URL8K).picture.text, "eight");
    // A failing server: the picture a live view wants is kept however old, also while that view is paused.
    pause(hub, a, URL8K, T0 + 9 * W);
    hub.evaluate(T0 + 9 * W);
    assert.equal(hub.urlState(URL8K).picture.text, "eight");
});

test("the last view of the engine takes the pictures along; a view made later asks again", () => {
    const { hub, a } = checked(), b = makeAgent(hub, "b");
    hub.unregister(a.id, T0 + 2 * MIN);
    want(hub, b, URL4K, T0 + 3 * MIN);
    assert.deepEqual(texts(b), ["one"], "another view keeps them");
    hub.unregister(b.id, T0 + 4 * MIN);
    assert.equal(hub.urlState(URL4K).picture, null);
    const c = makeAgent(hub, "c");
    want(hub, c, URL4K, T0 + 5 * MIN);
    assert.deepEqual(conditions(hub), ["", ""]);
    // An unusable version stays known.
    answer(hub, c, { outcome: "unusable", etag: E3 }, T0 + 5 * MIN);
    hub.unregister(c.id, T0 + 6 * MIN);
    const d = makeAgent(hub, "d");
    want(hub, d, URL4K, T0 + 7 * MIN);
    assert.equal(hub.requestLog.length, 2);
    hub.evaluate(T0 + W + OFFSET);
    assert.equal(d.get.ifNoneMatch, E3);
});

// --- Leaving, pausing and aborting ---------------------------------------------------------------------

test("views without live clouds and paused ones: no request, no deadline", () => {
    const hub = clouds.createHub(), a = makeAgent(hub, "a"), b = makeAgent(hub, "b");
    leave(hub, a, URL4K, T0);
    pause(hub, b, URL4K, T0);
    want(hub, makeAgent(hub, "c"), "", T0);
    hub.evaluate(T0 + DAY);
    assert.equal(hub.requestLog.length, 0);
    assert.ok(isNaN(a.deadline) && isNaN(b.deadline));
});

test("a view that wants another size during a transfer: the transfer ends, its picture is held, then the other is asked for", () => {
    const hub = clouds.createHub(), a = makeAgent(hub, "a");
    want(hub, a, URL8K, T0);
    want(hub, a, URL4K, T0 + 1000);
    assert.deepEqual(a.aborted, []);
    assert.equal(hub.requestLog.length, 1);
    deliver(hub, a, E1, "eight", T0 + 2000);
    assert.equal(a.shown.length, 0, "not shown by a view that wants the other");
    assert.equal(hub.requestLog[1].url, URL4K);
    deliver(hub, a, E2, "four", T0 + 3000);
    want(hub, a, URL8K, T0 + 4000);
    assert.deepEqual(texts(a), ["four", "eight"]);
    assert.equal(hub.requestLog.length, 2);
});

for (const [how, go] of [["pausing", pause], ["leaving", leave]]) {
    test("the last active view " + how + " aborts the transfer: neither a check nor a failure, and one new GET after the worker's answer", () => {
        const hub = clouds.createHub(), a = makeAgent(hub, "a");
        want(hub, a, URL4K, T0);
        const seq = a.get.seq;
        go(hub, a, URL4K, T0 + 1000);
        assert.deepEqual(a.aborted, [seq]);
        assert.equal(a.requestTimer, null);
        assert.ok(isNaN(a.deadline));
        want(hub, a, URL4K, T0 + 2000);
        hub.evaluate(T0 + 3000);
        assert.equal(hub.requestLog.length, 1, "nothing before the answer");
        answer(hub, a, { status: 0, outcome: "aborted" }, T0 + 4000);
        assert.equal(hub.requestLog.length, 2);
        assert.deepEqual(a.aborted, [seq]);
        const s = hub.urlState(URL4K);
        assert.equal(s.failures, 0);
        assert.ok(isNaN(s.lastCheckWindow));
    });
}

test("a file that had arrived before the abort is kept; a paused view gets its picture at once", () => {
    const hub = clouds.createHub(), a = makeAgent(hub, "a");
    want(hub, a, URL4K, T0);
    pause(hub, a, URL4K, T0 + 1000);
    deliver(hub, a, E1, "one", T0 + 2000);
    assert.deepEqual(texts(a), ["one"]);
    want(hub, a, URL4K, T0 + 3000);
    assert.equal(hub.requestLog.length, 1);
    assert.equal(a.shown.length, 1);

    // Announced before the pause: no abort at all.
    hub.evaluate(T0 + W + OFFSET);
    answer(hub, a, { outcome: "packed", etag: E2, width: 4096, height: 528 }, T0 + W + OFFSET);
    const seq = a.get.seq;
    pause(hub, a, URL4K, T0 + W + OFFSET + 1);
    assert.equal(a.aborted.length, 1);
    hub.pictureDone(seq, "two", T0 + W + OFFSET + 2);
    assert.deepEqual(texts(a), ["one", "two"]);
});

test("the view that runs the transfer pauses or leaves while another is active: it goes on, its time limit moves", () => {
    for (const go of [pause, leave]) {
        const hub = clouds.createHub(), a = makeAgent(hub, "a"), b = makeAgent(hub, "b");
        want(hub, a, URL4K, T0);
        want(hub, b, URL8K, T0);
        const seq = a.get.seq;
        go(hub, a, URL4K, T0 + 1000);
        assert.deepEqual(a.aborted, []);
        assert.equal(a.requestTimer, null);
        assert.equal(b.requestTimer.seq, seq);
        deliver(hub, a, E1, "one", T0 + 2000);
        assert.equal(b.get.url, URL8K);
        assert.equal(b.requestTimer.seq, b.get.seq);
    }
});

test("the view that runs the transfer is destroyed: its request ends, and another view that wants the map asks again", () => {
    const hub = clouds.createHub(), a = makeAgent(hub, "a"), b = makeAgent(hub, "b");
    want(hub, a, URL4K, T0);
    want(hub, b, URL4K, T0);
    const seq = a.get.seq;
    hub.unregister(a.id, T0 + 1000);
    assert.equal(b.get.url, URL4K);
    assert.equal(hub.urlState(URL4K).failures, 0);
    hub.getDone(seq, { status: 200, etag: E1, outcome: "packed", width: 1, height: 1 }, T0 + 2000);
    hub.pictureDone(seq, "stale", T0 + 2000);
    assert.equal(b.shown.length, 0, "the old request's reports are ignored");
    hub.unregister(b.id, T0 + 3000);
    assert.equal(hub.inFlight(), null);
});

test("stale reports are ignored", () => {
    const { hub, a } = checked();
    hub.evaluate(T0 + W + OFFSET);
    const seq = a.get.seq;
    hub.getDone(seq - 1, { status: 503, etag: "", outcome: "failed" }, T0 + W + OFFSET);
    hub.pictureDone(seq, "not announced", T0 + W + OFFSET);
    hub.timedOut(seq - 1, T0 + W + OFFSET);
    assert.equal(hub.inFlight().seq, seq);
    assert.equal(hub.inFlight().stage, "transfer");
    assert.equal(hub.urlState(URL4K).failures, 0);
    assert.equal(a.shown.length, 1);
});

// --- Clock ----------------------------------------------------------------------------------

test("a clock moved back into another window counts that window as unchecked; retry times are clamped", () => {
    const hub = clouds.createHub(), a = makeAgent(hub, "a");
    want(hub, a, URL4K, T0 + 5 * W + MIN);
    deliver(hub, a, E1, "one", T0 + 5 * W + MIN);
    hub.evaluate(T0 + 3 * W + MIN);
    assert.equal(hub.requestLog.length, 1);
    assert.equal(a.deadline, T0 + 3 * W + OFFSET, "a picture is held: due at the offset of that window");
    hub.evaluate(T0 + 3 * W + OFFSET);
    notModified(hub, a, T0 + 3 * W + OFFSET);
    hub.evaluate(T0 + 3 * W + OFFSET + HOUR);
    assert.equal(hub.requestLog.length, 2, "one check in that window");
    hub.evaluate(T0 + 4 * W + OFFSET);
    fail(hub, a, T0 + 4 * W + OFFSET);
    hub.evaluate(T0 + 2 * W);
    assert.equal(a.deadline, T0 + 2 * W + MIN);
});

// --- Worst case per day -----------------------------------------------------------------------

// The most attempts one URL can make within one window: they follow each other at the backoff delays until one
// completes a check, and then the next waits for the next window.
function attemptsPerWindow() {
    let n = 0;
    for (let t = 0; t < W; t += clouds.backoffMs(n))
        n++;
    return n;
}

// A 24-hour interval touches at most ceil(DAY / W) + 1 windows.
const WINDOWS_PER_DAY = Math.ceil(DAY / W) + 1;
// Sizes of one saved set of the server's maps, bytes (docs/clouds.md).
const SIZES = { [URL2K]: 413826, [URL4K]: 1451108, [URL8K]: 5002651 };

// Simulates one process for 24 hours. server(url, attempt in its window, t) gives { status, etag, usable, cut };
// honest: the server answers 304 to a matching condition. views: how many views; plan(view, t) gives what the view
// wants at t, { url, live }, asked every minute; a view that leaves waits until nothing is in flight, because
// an aborted transfer is asked for again. Requests are answered after latencyMs. Returns per URL the requests and
// downloads (complete bodies sent), those of unusable files, and the bytes.
function simulateDay(server, startOffset, latencyMs, plan, views, honest) {
    const hub = clouds.createHub({ random: () => 0.37 }), start = T0 + startOffset;
    const agents = [];
    for (let i = 0; i < views; ++i)
        agents.push(makeAgent(hub, "view " + i));
    const seen = {}, out = {};
    for (const url of [URL2K, URL4K, URL8K])
        out[url] = { requests: 0, downloads: 0, unusable: 0, most: 0 };
    let now = start, minute = start;
    const apply = () => {
        agents.forEach((a, i) => {
            const p = plan(i, now - start);
            if (!p.live && a.live && hub.inFlight() !== null)
                return;
            if (p.url === a.url && p.live === a.live)
                return;
            a.url = p.url;
            a.live = p.live;
            hub.update(a.id, { url: p.url, live: p.live, active: p.live, has: p.live ? a.has || 0 : 0 }, now);
        });
    };
    apply();
    while (now < start + DAY) {
        const a = agents.find(x => x.get !== null);
        if (a) {
            now += latencyMs;
            const { url, ifNoneMatch, known } = a.get, key = url + clouds.windowIndex(now), o = out[url];
            seen[key] = (seen[key] || 0) + 1;
            o.requests++;
            o.most = Math.max(o.most, seen[key]);
            const r = server(url, seen[key], now);
            if (r.status !== 200) {
                answer(hub, a, { status: r.status, outcome: "failed" }, now);
            } else if (r.cut) {
                o.downloads++;
                answer(hub, a, { status: 0, outcome: "failed" }, now);
            } else if (honest && ifNoneMatch !== "" && ifNoneMatch === r.etag) {
                notModified(hub, a, now);
            } else if (known.indexOf(r.etag) >= 0) {
                answer(hub, a, { outcome: "unchanged", etag: r.etag }, now);
            } else {
                o.downloads++;
                if (r.usable) {
                    deliver(hub, a, r.etag, url + r.etag, now);
                } else {
                    o.unusable++;
                    answer(hub, a, { outcome: "unusable", etag: r.etag }, now);
                }
            }
            continue;
        }
        const check = Math.min(...agents.map(x => isNaN(x.deadline) ? Infinity : x.deadline));
        if (check <= minute + MIN) {
            now = Math.max(now, check);
            hub.evaluate(now);
        } else {
            minute += MIN;
            now = Math.max(now, minute);
            apply();
        }
    }
    out.bytes = [URL2K, URL4K, URL8K].reduce((sum, url) => sum + out[url].downloads * SIZES[url], 0);
    return out;
}

const windowTag = t => "\"w" + clouds.windowIndex(t) + "\"";
const SERVERS = {
    "a new map every window": (url, n, t) => ({ status: 200, etag: windowTag(t), usable: true }),
    "always failing": () => ({ status: 503 }),
    "every transfer cut off": () => ({ status: 200, etag: E1, cut: true }),
    "always the same unusable map": () => ({ status: 200, etag: E1, usable: false }),
    "a new unusable map every time": (url, n, t) => ({ status: 200, etag: "\"" + t + "\"", usable: false }),
    "a new map every time": (url, n, t) => ({ status: 200, etag: "\"" + t + "\"", usable: true })
};
for (let k = 1; k <= 8; ++k) {
    SERVERS["failing " + k + " times per window"] = (url, n, t) => n <= k ? { status: 500 } : { status: 200, etag: windowTag(t), usable: true };
    SERVERS["cut off " + k + " times per window"] = (url, n, t) => ({ status: 200, etag: windowTag(t), usable: true, cut: n <= k });
}

// What the views want: always the same, or changing all the time.
const PLANS = {
    "one view, 4K": { views: 1, plan: () => ({ url: URL4K, live: true }) },
    "one view, 8K": { views: 1, plan: () => ({ url: URL8K, live: true }) },
    "one view, 2K": { views: 1, plan: () => ({ url: URL2K, live: true }) },
    "two views, 4K and 8K": { views: 2, plan: i => ({ url: i ? URL8K : URL4K, live: true }) },
    "another size every 7 minutes": { views: 1, plan: (i, t) => ({ url: [URL4K, URL8K, URL2K][Math.floor(t / (7 * MIN)) % 3], live: true }) },
    "Off and back every 5 minutes, another size every 13": {
        views: 1,
        plan: (i, t) => ({ url: [URL4K, URL8K][Math.floor(t / (13 * MIN)) % 2], live: Math.floor(t / (5 * MIN)) % 2 === 0 })
    },
    "two views changing all the time": {
        views: 2,
        plan: (i, t) => ({ url: [URL4K, URL8K, URL2K][Math.floor(t / ((3 + i) * MIN)) % 3], live: Math.floor(t / ((4 + 7 * i) * MIN)) % 3 !== 0 })
    }
};

test("worst case per day and process: requests and downloads stay within the bounds derived from the constants", () => {
    const perWindow = attemptsPerWindow(), requests = perWindow * WINDOWS_PER_DAY;
    assert.equal(perWindow, 8, "offsets 0, 1, 3, 7, 15, 31, 63, 123 minutes fit into a window");
    assert.equal(WINDOWS_PER_DAY, 9);
    assert.equal(requests, 72);
    const largest = {};
    for (const [planName, p] of Object.entries(PLANS)) {
        const worst = { requests: 0, downloads: 0, unusable: 0, bytes: 0 };
        for (const [name, server] of Object.entries(SERVERS)) {
            for (const honest of [true, false]) {
                for (const startOffset of [0, 37 * MIN, W - MIN]) {
                    for (const latency of [200, 20 * 1000]) {
                        const r = simulateDay(server, startOffset, latency, p.plan, p.views, honest);
                        const label = planName + ", " + name + ", start +" + startOffset / MIN + " min, latency " + latency + " ms";
                        for (const url of [URL2K, URL4K, URL8K]) {
                            const o = r[url];
                            assert.ok(o.most <= perWindow, label + ": " + o.most + " requests in a window for " + url);
                            assert.ok(o.requests <= requests, label + ": " + o.requests + " requests for " + url);
                            assert.ok(o.unusable <= (name === "always the same unusable map" ? 1 : WINDOWS_PER_DAY),
                                label + ": " + o.unusable + " unusable files for " + url);
                            if (server(url, 1, T0).status === 200 && !server(url, 1, T0).cut)
                                assert.ok(o.requests <= WINDOWS_PER_DAY, label + ": " + o.requests + " requests of a working server for " + url);
                            worst.requests = Math.max(worst.requests, o.requests);
                            worst.downloads = Math.max(worst.downloads, o.downloads);
                            worst.unusable = Math.max(worst.unusable, o.unusable);
                        }
                        worst.bytes = Math.max(worst.bytes, r.bytes);
                    }
                }
            }
        }
        largest[planName] = worst;
        const typical = simulateDay(SERVERS["a new map every window"], 37 * MIN, 200, p.plan, p.views, true);
        const sum = key => [URL2K, URL4K, URL8K].reduce((n, url) => n + typical[url][key], 0);
        console.log(planName + ": a new map every window: " + sum("requests") + " requests, " + sum("downloads") + " downloads, " + typical.bytes
            + " bytes; largest simulated per URL " + JSON.stringify(worst));
    }
    for (const url of [URL2K, URL4K, URL8K])
        console.log("bound for " + url.split("/").at(-2) + ": " + requests + " requests, " + requests * SIZES[url] + " bytes a day; "
            + WINDOWS_PER_DAY * SIZES[url] + " bytes of unusable files");
    // Changing the mode and the size adds nothing to what a view that stays makes of each URL.
    for (const key of ["requests", "downloads", "unusable"])
        for (const name of ["another size every 7 minutes", "Off and back every 5 minutes, another size every 13"])
            assert.ok(largest[name][key] <= largest["one view, 4K"][key], name + ": " + key + " " + largest[name][key]);
});
