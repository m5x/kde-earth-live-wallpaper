// SPDX-License-Identifier: MIT
// Checks of package/contents/ui/clouds.mjs: the cloud modes, which live map a view shows and how large it is decoded, and
// the hub's fetch policy with fake views on a simulated clock: one conditional GET per 3-hour window at the window start
// plus the offset, what each answer means, the picture held and when it is dropped, one request for several
// views, the 8192x4096 map alone for views of both sizes, the newer small picture kept until the 8192x4096 map has been
// checked, the backoff sequence and recovery, pause, aborts and time-outs, fencing of stale reports, backwards
// clock jumps, and the worst-case number of requests and bytes per day under adversarial servers with
// frequent changes of the mode and the size. Expected values are derived here from the policy constants.
import { test } from "node:test";
import assert from "node:assert/strict";

import * as clouds from "../../package/contents/ui/clouds.mjs";
import { VIEWS } from "../../package/contents/ui/camera.mjs";
import { windowWanted } from "../../package/contents/ui/detail.mjs";
import { ISS_VIEWS, issViewParams, stationShown } from "../../package/contents/ui/iss.mjs";
import { initOrbit } from "../../package/contents/ui/sgp4.mjs";
import { ELEMENT_SETS } from "./fixtures/iss-reference.mjs";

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
// A map of another server, which has nothing to do with these two.
const OTHER = clouds.liveImageUrl("http://127.0.0.1:1/other/images/", "8192x4096");
const E1 = "\"e1\"", E2 = "\"e2\"", E3 = "\"e3\"";

// --- Fake views ---------------------------------------------------------------------------

// A fake view: records what the hub asks of it. sizes: the widths its pictures are decoded at. offsets: the check offsets
// it gives per URL (default: OFFSET); the first view that wants a URL decides.
function makeAgent(hub, name, offsets) {
    const agent = { name: name, id: 0, offsets: offsets || {}, get: null, aborted: [], shown: [], sizes: [], has: null, requestTimer: null, deadline: NaN };
    agent.id = hub.register({
        startGet(seq, url, ifNoneMatch, known) {
            assert.equal(agent.get, null, name + " still runs a request");
            agent.get = { seq: seq, url: url, ifNoneMatch: ifNoneMatch, known: known };
        },
        abortGet(seq) { agent.aborted.push(seq); },
        show(picture, size) {
            agent.shown.push(picture);
            agent.sizes.push(size.width);
            agent.has = { id: picture.id, url: picture.url, arrived: picture.arrived, decoded: size.width };
        },
        armRequestTimer(seq, ms) { agent.requestTimer = { seq: seq, ms: ms }; },
        stopRequestTimer() { agent.requestTimer = null; },
        armCheckTimer(deadline) { agent.deadline = deadline; },
        changed() {}
    });
    return agent;
}

// The map a view wants, with the other one of the same pair.
const maps = url => ({ url: url, larger: url === URL4K ? URL8K : "", smaller: url === URL8K ? URL4K : "" });

function want(hub, agent, url, now, state) {
    const s = Object.assign({ live: true, paused: false }, state || {});
    hub.update(agent.id, Object.assign({ live: s.live, active: s.live && !s.paused,
        offsetMs: url in agent.offsets ? agent.offsets[url] : OFFSET }, maps(url)), now);
}

const pause = (hub, agent, url, now) => want(hub, agent, url, now, { paused: true });
// The view shows no live clouds: Off, Built-in, or another body.
function leave(hub, agent, url, now) {
    want(hub, agent, url, now, { live: false });
    hub.update(agent.id, { has: null }, now);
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
    const size = agent.get.url === URL8K ? { width: 8192, height: 1040 } : { width: 4096, height: 528 };
    answer(hub, agent, Object.assign({ outcome: outcome || "packed", etag: etag }, outcome === "whole" ? { width: 8192, height: 4096 } : size), now);
    const seq = agent.get.seq;
    agent.get = null;
    hub.pictureDone(seq, text, now);
}

const notModified = (hub, agent, now) => answer(hub, agent, { status: 304, outcome: "unchanged" }, now);
const fail = (hub, agent, now) => answer(hub, agent, { status: 503, outcome: "failed" }, now);
const aborted = (hub, agent, now) => answer(hub, agent, { status: 0, outcome: "aborted" }, now);
const texts = agent => agent.shown.map(p => p.text);
// The pictures shown with the widths they are decoded at.
const pictures = agent => agent.shown.map((p, i) => p.text + " " + agent.sizes[i]);
// The requests as "4K" or "8K" with their condition.
const requests = hub => hub.requestLog.map(e => (e.url === URL8K ? "8K" : e.url === URL4K ? "4K" : e.url) + (e.ifNoneMatch !== "" ? " " + e.ifNoneMatch : ""));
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

test("which live map: 8K above zoom 1, 4K otherwise", () => {
    assert.equal(clouds.CLOUD_FINE_ZOOM, 1);
    for (const zoom of [0.3, VIEWS.farOut.zoom, 0.95, 1])
        assert.equal(clouds.liveResolution({ zoom: zoom }), "4096x2048", "zoom " + zoom);
    for (const zoom of [1 + 1e-9, 1.25, 1.5, 2.2, 4.2])
        assert.equal(clouds.liveResolution({ zoom: zoom }), "8192x4096", "zoom " + zoom);
    const byView = Object.fromEntries(Object.keys(VIEWS).map(v => [v, clouds.liveResolution({ zoom: VIEWS[v].zoom })]));
    for (const v of ["sideView", "sideViewMirrored", "closeUp", "horizon"])
        assert.equal(byView[v], "8192x4096", v);
    for (const v of ["wholeEarth", "farOut"])
        assert.equal(byView[v], "4096x2048", v);
});

test("the finest map switched off: 4K at every zoom; only false switches it off", () => {
    for (const zoom of [0.3, 1, 1 + 1e-9, 1.25, 2.2, 4.2, 8, Infinity]) {
        assert.equal(clouds.liveResolution({ zoom: zoom, fine: false }), "4096x2048", "zoom " + zoom);
        for (const fine of [true, undefined])
            assert.equal(clouds.liveResolution({ zoom: zoom, fine: fine }), zoom > 1 ? "8192x4096" : "4096x2048", "zoom " + zoom + " " + fine);
    }
});

test("both ISS views show the 8K map all day in landscape and portrait, and the 4K map with the finest map switched off", () => {
    const orbit = initOrbit(ELEMENT_SETS[0].elements), start = Date.UTC(2026, 11, 23);
    for (const view of Object.keys(ISS_VIEWS))
        for (const [w, h] of [[3840, 2160], [2160, 3840]])
            for (let t = start; t < start + DAY; t += 10 * MIN) {
                const camera = issViewParams(view, stationShown(orbit, t), w, h);
                assert.equal(clouds.liveResolution({ zoom: camera.zoom, fine: true }), "8192x4096", view + " " + w + "x" + h);
                assert.equal(clouds.liveResolution({ zoom: camera.zoom, fine: false }), "4096x2048", view + " " + w + "x" + h);
            }
});

test("the decoded size: a packed 8K picture at half its size for a view that wants 4K, a whole map 4096 texels wide at most", () => {
    const packed = { packed: true, width: 8192, height: 1040 };
    assert.deepEqual(clouds.decodeSize(packed, false), { width: 8192, height: 1040 });
    assert.deepEqual(clouds.decodeSize(packed, true), { width: 4096, height: 520 });
    assert.deepEqual(clouds.decodeSize({ packed: true, width: 4096, height: 528 }, false), { width: 4096, height: 528 });
    for (const half of [false, true]) {
        assert.deepEqual(clouds.decodeSize({ packed: false, width: 8192, height: 4096 }, half), { width: 4096, height: 2048 });
        assert.deepEqual(clouds.decodeSize({ packed: false, width: 2048, height: 1024 }, half), { width: 2048, height: 1024 });
    }
});

test("the detail window keeps its own limit, zoom 1.5", () => {
    const view = zoom => ({ tiles: true, base: "file:///tiles/", body: "earth", mapsBody: "earth", earthMoon: false, issView: "", zoom: zoom,
        motion: "fixed", orbitSpeed: 0 });
    assert.equal(clouds.CLOSE_ZOOM, 1.5);
    assert.equal(windowWanted(view(1.5)), false);
    assert.equal(windowWanted(view(1.51)), true);
});

test("live map URLs, the larger map that serves the views of the smaller one, and the smaller one kept in the views of the larger", () => {
    assert.equal(clouds.liveImageUrl(clouds.LIVE_BASE_URL, "4096x2048"), "https://clouds.matteason.co.uk/images/4096x2048/clouds.jpg");
    assert.deepEqual(["", "4096x2048", "8192x4096"].map(clouds.largerResolution), ["", "8192x4096", ""]);
    assert.deepEqual(["", "4096x2048", "8192x4096"].map(clouds.smallerResolution), ["", "", "4096x2048"]);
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
        hub.update(a.id, Object.assign({ live: true, active: true }, maps(url)), T0);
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
    want(hub, b, OTHER, T0);
    assert.equal(hub.requestLog.length, 1);
    assert.ok(isNaN(b.deadline), "waits for the request in flight");
    answer(hub, a, { outcome: "packed", etag: E1, width: 4096, height: 528 }, T0);
    assert.equal(hub.requestLog.length, 1, "the picture has not been handed over yet");
    hub.pictureDone(a.get.seq, "one", T0);
    assert.equal(b.get.url, OTHER);
});

// --- One file for views of both sizes ----------------------------------------------------------------

// A far view that shows the 8K picture "eight" at half its size, and a near view that brought it at T0 + MIN.
function sharing() {
    const hub = clouds.createHub(), near = makeAgent(hub, "near"), far = makeAgent(hub, "far");
    want(hub, near, URL8K, T0 + MIN);
    want(hub, far, URL4K, T0 + MIN);
    deliver(hub, near, E1, "eight", T0 + MIN);
    assert.deepEqual(pictures(near), ["eight 8192"]);
    assert.deepEqual(pictures(far), ["eight 4096"]);
    assert.deepEqual(requests(hub), ["8K"]);
    return { hub, near, far };
}

test("far view first: the 4K transfer is aborted once, neither a check nor a failure, then one GET of the 8K map serves both", () => {
    const hub = clouds.createHub(), far = makeAgent(hub, "far"), near = makeAgent(hub, "near");
    want(hub, far, URL4K, T0);
    const seq = far.get.seq;
    want(hub, near, URL8K, T0 + 1000);
    assert.deepEqual(far.aborted, [seq]);
    assert.equal(far.requestTimer, null);
    hub.evaluate(T0 + 1500);
    assert.deepEqual(requests(hub), ["4K"], "nothing before the worker's answer");
    aborted(hub, far, T0 + 2000);
    assert.deepEqual(requests(hub), ["4K", "8K"]);
    assert.equal(hub.urlState(URL4K).failures, 0);
    assert.ok(isNaN(hub.urlState(URL4K).lastCheckWindow));
    assert.ok(isNaN(far.deadline));
    deliver(hub, near, E1, "eight", T0 + 3000);
    assert.deepEqual(pictures(near), ["eight 8192"]);
    assert.deepEqual(pictures(far), ["eight 4096"]);
    assert.equal(hub.lastCheckMs(far.id), T0 + 3000);
    hub.evaluate(T0 + W - 1);
    assert.deepEqual(far.aborted, [seq]);
    assert.equal(hub.requestLog.length, 2);
});

test("the 4K file had arrived when the near view came: it is kept, and the far view does not change within the window", () => {
    for (const announced of [true, false]) {
        const hub = clouds.createHub(), far = makeAgent(hub, "far"), near = makeAgent(hub, "near");
        want(hub, far, URL4K, T0);
        if (announced)
            answer(hub, far, { outcome: "packed", etag: E1, width: 4096, height: 528 }, T0 + 500);
        want(hub, near, URL8K, T0 + 1000);
        assert.equal(far.aborted.length, announced ? 0 : 1);
        if (announced)
            hub.pictureDone(far.get.seq, "four", T0 + 2000);
        else
            deliver(hub, far, E1, "four", T0 + 2000);
        far.get = null;
        assert.equal(near.shown.length, 0, "the smaller picture does not serve the near view");
        deliver(hub, near, E2, "eight", T0 + 3000);
        assert.deepEqual(pictures(far), ["four 4096"]);
        assert.deepEqual(pictures(near), ["eight 8192"]);
        assert.equal(hub.lastCheckMs(far.id), T0 + 2000, "of the file whose picture it shows");
        // The next window's version, of the only file asked for, reaches both.
        hub.evaluate(T0 + W + OFFSET);
        deliver(hub, near, E3, "eight again", T0 + W + OFFSET);
        assert.deepEqual(pictures(far), ["four 4096", "eight again 4096"]);
        assert.deepEqual(requests(hub), ["4K", "8K", "8K " + E2]);
    }
});

test("near view first, then far views: one GET; the picture held serves them", () => {
    const { hub } = sharing(), third = makeAgent(hub, "third");
    want(hub, third, URL4K, T0 + 2 * MIN);
    assert.deepEqual(pictures(third), ["eight 4096"]);
    assert.equal(hub.requestLog.length, 1);
});

test("near and far across three windows: one GET of the 8K map each, none of the 4K map; a 304 changes nothing", () => {
    const { hub, near, far } = sharing();
    for (let w = 1; w <= 3; ++w) {
        const due = T0 + w * W + OFFSET;
        assert.equal(near.deadline, due);
        assert.ok(isNaN(far.deadline));
        hub.evaluate(due);
        if (w === 2)
            notModified(hub, near, due);
        else
            deliver(hub, near, "\"w" + w + "\"", "version " + w, due);
        assert.equal(hub.lastCheckMs(far.id), due);
    }
    assert.deepEqual(requests(hub), ["8K", "8K " + E1, "8K \"w1\"", "8K \"w1\""]);
    assert.deepEqual(pictures(far), ["eight 4096", "version 1 4096", "version 3 4096"]);
    assert.deepEqual(pictures(near), ["eight 8192", "version 1 8192", "version 3 8192"]);
});

for (const [how, go] of [["pauses", (hub, near, t) => pause(hub, near, URL8K, t)], ["leaves live mode or the Earth", (hub, near, t) => leave(hub, near, URL8K, t)],
    ["wants the 4K map too", (hub, near, t) => want(hub, near, URL4K, t)], ["is destroyed", (hub, near, t) => hub.unregister(near.id, t)]]) {
    test("the near view " + how + ": no request in that window, then only the 4K map at its offset", () => {
        const { hub, near, far } = sharing();
        go(hub, near, T0 + HOUR);
        assert.equal(far.deadline, T0 + W + OFFSET);
        hub.evaluate(T0 + W + OFFSET - 1);
        assert.equal(hub.requestLog.length, 1);
        assert.deepEqual(pictures(far), ["eight 4096"]);
        hub.evaluate(T0 + W + OFFSET);
        assert.deepEqual(requests(hub), ["8K", "4K"]);
        const owner = far.get !== null ? far : near;
        deliver(hub, owner, E2, "four", T0 + W + OFFSET);
        assert.deepEqual(pictures(far), ["eight 4096", "four 4096"], "it arrived in a later window");
        hub.evaluate(T0 + 2 * W + OFFSET);
        assert.deepEqual(requests(hub), ["8K", "4K", "4K " + E2]);
    });
}

test("the near view leaves during the transfer: it ends and serves the far view, with no request of the 4K map", () => {
    const hub = clouds.createHub(), near = makeAgent(hub, "near"), far = makeAgent(hub, "far");
    want(hub, near, URL8K, T0);
    want(hub, far, URL4K, T0);
    leave(hub, near, URL8K, T0 + 1000);
    assert.deepEqual(near.aborted, []);
    deliver(hub, near, E1, "eight", T0 + 2000);
    assert.deepEqual(pictures(far), ["eight 4096"]);
    hub.evaluate(T0 + W - 1);
    assert.deepEqual(requests(hub), ["8K"]);
});

test("one view between the sizes in a window: one GET of the 8K map, the picture full, half and full", () => {
    const hub = clouds.createHub(), a = makeAgent(hub, "a");
    want(hub, a, URL4K, T0);
    want(hub, a, URL8K, T0 + 100);
    aborted(hub, a, T0 + 200);
    deliver(hub, a, E1, "eight", T0 + 300);
    for (const [k, url] of [URL4K, URL8K, URL4K, URL8K].entries())
        want(hub, a, url, T0 + (k + 1) * MIN);
    assert.deepEqual(pictures(a), ["eight 8192", "eight 4096", "eight 8192", "eight 4096", "eight 8192"]);
    assert.deepEqual(requests(hub), ["4K", "8K"]);
    assert.equal(a.aborted.length, 1);
});

// The map a Close-up view wants, with the finest map switched on and off.
const closeUpUrl = fine => clouds.liveImageUrl(BASE, clouds.liveResolution({ zoom: VIEWS.closeUp.zoom, fine: fine }));

test("the finest map switched off in a near view: the picture held at half its size, no request in that window, then only the 4K map; on again: one GET of the 8K map", () => {
    const hub = clouds.createHub(), a = makeAgent(hub, "a");
    want(hub, a, closeUpUrl(true), T0);
    deliver(hub, a, E1, "eight", T0);
    want(hub, a, closeUpUrl(false), T0 + HOUR);
    assert.deepEqual(pictures(a), ["eight 8192", "eight 4096"]);
    hub.evaluate(T0 + W + OFFSET - 1);
    assert.deepEqual(requests(hub), ["8K"]);
    for (const w of [1, 2]) {
        hub.evaluate(T0 + w * W + OFFSET);
        deliver(hub, a, "\"s" + w + "\"", "small " + w, T0 + w * W + OFFSET);
    }
    assert.deepEqual(requests(hub), ["8K", "4K", "4K \"s1\""]);
    assert.deepEqual(pictures(a).slice(2), ["small 1 4096", "small 2 4096"]);
    want(hub, a, closeUpUrl(true), T0 + 2 * W + HOUR);
    assert.equal(requests(hub).length, 4);
    assert.equal(a.get.url, URL8K);
    deliver(hub, a, E2, "eight again", T0 + 2 * W + HOUR);
    assert.equal(pictures(a).at(-1), "eight again 8192");
});

test("two near views, one with the finest map switched off: one GET of the 8K map per window, full in one and at half its size in the other", () => {
    for (const offFirst of [false, true]) {
        const hub = clouds.createHub(), on = makeAgent(hub, "on"), off = makeAgent(hub, "off");
        for (const view of offFirst ? [off, on] : [on, off])
            want(hub, view, closeUpUrl(view === on), T0);
        if (offFirst)
            aborted(hub, off, T0);
        deliver(hub, on, E1, "eight", T0 + 1000);
        assert.deepEqual(pictures(on), ["eight 8192"]);
        assert.deepEqual(pictures(off), ["eight 4096"]);
        hub.evaluate(T0 + W + OFFSET);
        deliver(hub, on, E2, "next", T0 + W + OFFSET);
        assert.deepEqual(pictures(on), ["eight 8192", "next 8192"]);
        assert.deepEqual(pictures(off), ["eight 4096", "next 4096"]);
        assert.deepEqual(requests(hub), offFirst ? ["4K", "8K", "8K " + E1] : ["8K", "8K " + E1]);
    }
});

test("a map that is shown whole is decoded once for both sizes: a change of the size shows nothing anew", () => {
    const hub = clouds.createHub(), a = makeAgent(hub, "a");
    want(hub, a, URL8K, T0);
    deliver(hub, a, E1, "eight", T0, "whole");
    want(hub, a, URL4K, T0 + MIN);
    want(hub, a, URL8K, T0 + 2 * MIN);
    assert.deepEqual(pictures(a), ["eight 4096"]);
});

test("a picture shown changes its size also when its last check is long ago", () => {
    const { hub, near } = sharing();
    pause(hub, near, URL8K, T0 + 2 * MIN);
    pause(hub, near, URL4K, T0 + 5 * W);
    assert.deepEqual(pictures(near), ["eight 8192", "eight 4096"]);
});

for (const [how, breakIt] of [["fails", fail], ["is unusable", (hub, a, t) => answer(hub, a, { outcome: "unusable", etag: E3 }, t)]]) {
    test("the 8K map " + how + ": the far view uses its own file without an abort, and shares again after a success", () => {
        const { hub, near, far } = sharing(), t = T0 + W + OFFSET;
        hub.evaluate(t);
        breakIt(hub, near, t);
        assert.deepEqual(requests(hub), ["8K", "8K " + E1, "4K"], "its own file is due at the offset too");
        // The near view's next request comes due during the transfer.
        hub.evaluate(t + 5 * MIN);
        assert.deepEqual(far.aborted, []);
        deliver(hub, far, E2, "four", t + 5 * MIN);
        assert.deepEqual(pictures(far), ["eight 4096", "four 4096"]);
        assert.deepEqual(pictures(near), ["eight 8192"]);
        let now = t + 5 * MIN;
        if (near.get === null) {
            now = near.deadline;
            hub.evaluate(now);
        }
        deliver(hub, near, "\"good\"", "good", now);
        const count = hub.requestLog.length;
        assert.equal(hub.requestLog[count - 1].url, URL8K);
        const next = near.deadline;
        assert.ok(isNaN(far.deadline));
        hub.evaluate(next);
        assert.equal(hub.requestLog.length, count + 1);
        assert.equal(near.get.url, URL8K);
        deliver(hub, near, "\"better\"", "better", next);
        assert.equal(far.shown.at(-1).text, "better");
    });
}

test("the 8K map fails from the start: the far view's own file at once, with its own backoff", () => {
    const hub = clouds.createHub(), near = makeAgent(hub, "near"), far = makeAgent(hub, "far");
    want(hub, near, URL8K, T0);
    want(hub, far, URL4K, T0);
    fail(hub, near, T0 + 1000);
    assert.equal(far.get.url, URL4K);
    fail(hub, far, T0 + 2000);
    assert.equal(near.deadline, T0 + 1000 + MIN);
    assert.equal(far.deadline, T0 + 2000 + MIN);
    hub.evaluate(T0 + 1000 + MIN);
    deliver(hub, near, E1, "eight", T0 + 1000 + MIN);
    assert.deepEqual(pictures(far), ["eight 4096"]);
    // That check counts for the 4K map, whose failures stay counted.
    leave(hub, near, URL8K, T0 + 2 * MIN);
    assert.equal(far.deadline, T0 + W + OFFSET);
    hub.evaluate(T0 + W + OFFSET);
    fail(hub, far, T0 + W + OFFSET);
    assert.equal(hub.urlState(URL4K).failures, 2);
});

test("an 8K picture that does not decode: the far view asks for its own file", () => {
    const { hub, near, far } = sharing();
    hub.undecodable(near.shown[0].id, T0 + 2 * MIN);
    assert.deepEqual(requests(hub), ["8K", "4K"]);
    assert.equal(far.get.url, URL4K);
});

test("at most one 4K transfer gives way to each request of the 8K map", () => {
    const hub = clouds.createHub(), far = makeAgent(hub, "far"), near = makeAgent(hub, "near");
    want(hub, far, URL4K, T0);
    want(hub, near, URL8K, T0 + 1000);
    leave(hub, near, URL8K, T0 + 2000);
    aborted(hub, far, T0 + 3000);
    assert.deepEqual(requests(hub), ["4K", "4K"]);
    want(hub, near, URL8K, T0 + 4000);
    assert.equal(far.aborted.length, 1, "the second one runs to its end");
    deliver(hub, far, E1, "four", T0 + 5000);
    assert.deepEqual(requests(hub), ["4K", "4K", "8K"]);
});

test("a paused near view does not decide the file; after its resume both may be loaded", () => {
    const hub = clouds.createHub(), near = makeAgent(hub, "near"), far = makeAgent(hub, "far");
    pause(hub, near, URL8K, T0);
    want(hub, far, URL4K, T0);
    deliver(hub, far, E1, "four", T0);
    want(hub, near, URL8K, T0 + MIN);
    deliver(hub, near, E2, "eight", T0 + MIN);
    assert.deepEqual(requests(hub), ["4K", "8K"]);
    assert.deepEqual(pictures(far), ["four 4096"]);
});

test("a far view without a picture shows the one that arrived last, in a tie its own", () => {
    const { hub, near, far } = sharing();
    // Two windows: the 4K map arrives in the first, the 8K map in both.
    leave(hub, near, URL8K, T0 + HOUR);
    hub.evaluate(T0 + W + OFFSET);
    deliver(hub, far, E2, "four", T0 + W + OFFSET);
    const own = makeAgent(hub, "own");
    want(hub, own, URL4K, T0 + W + OFFSET + 1);
    assert.deepEqual(pictures(own), ["four 4096"]);
    want(hub, near, URL8K, T0 + W + OFFSET + MIN);
    deliver(hub, near, E3, "eight two", T0 + W + OFFSET + MIN);
    const tie = makeAgent(hub, "tie");
    want(hub, tie, URL4K, T0 + W + HOUR);
    assert.deepEqual(pictures(tie), ["four 4096"]);
    hub.evaluate(T0 + 2 * W + OFFSET);
    deliver(hub, near, "\"three\"", "eight three", T0 + 2 * W + OFFSET);
    const last = makeAgent(hub, "last");
    want(hub, last, URL4K, T0 + 2 * W + HOUR);
    assert.deepEqual(pictures(last), ["eight three 4096"]);
});

test("a picture is dropped only when no view is served from it", () => {
    const { hub, near, far } = sharing();
    leave(hub, near, URL8K, T0 + 2 * MIN);
    // The far view's own file fails: it goes on showing the 8K picture.
    for (let t = far.deadline; t < T0 + 4 * W; t = far.deadline) {
        hub.evaluate(t);
        fail(hub, far, t);
    }
    assert.equal(hub.urlState(URL8K).picture.text, "eight");
    const t = far.deadline;
    hub.evaluate(t);
    deliver(hub, far, E2, "four", t);
    hub.evaluate(t + 1);
    assert.equal(hub.urlState(URL8K).picture, null, "nobody is served from it");
    // And the 4K picture goes while the far view is served by the 8K map.
    want(hub, near, URL8K, t + 2);
    deliver(hub, near, E1, "eight", t + 2);
    for (let k = 1; k <= 3; ++k) {
        const due = near.deadline;
        hub.evaluate(due);
        deliver(hub, near, "\"n" + k + "\"", "eight " + k, due);
    }
    assert.equal(hub.urlState(URL4K).picture, null);
    assert.equal(hub.urlState(URL4K).etag, "");
});

test("a clock moved back: the 8K map's later check does not count, its next version is shown", () => {
    const hub = clouds.createHub(), near = makeAgent(hub, "near"), far = makeAgent(hub, "far");
    want(hub, near, URL8K, T0 + 5 * W + MIN);
    want(hub, far, URL4K, T0 + 5 * W + MIN);
    deliver(hub, near, E1, "eight", T0 + 5 * W + MIN);
    hub.evaluate(T0 + 3 * W + MIN);
    assert.equal(near.deadline, T0 + 3 * W + OFFSET);
    leave(hub, near, URL8K, T0 + 3 * W + 2 * MIN);
    assert.equal(far.deadline, T0 + 3 * W + OFFSET);
    want(hub, near, URL8K, T0 + 3 * W + 3 * MIN);
    hub.evaluate(T0 + 3 * W + OFFSET);
    deliver(hub, near, E2, "eight two", T0 + 3 * W + OFFSET);
    assert.deepEqual(pictures(far), ["eight 4096", "eight two 4096"]);
    assert.deepEqual(requests(hub), ["8K", "8K " + E1]);
});

// --- A newer small picture and an older large one -----------------------------------------------------

// The 4K map is checked early in the window and the 8K map late.
const LATE = 120 * MIN;
const OFFSETS = { [URL4K]: OFFSET, [URL8K]: LATE };
const HELD = ["eight 8192", "eight 4096", "four 4096"];

// A view that got the 8K picture "eight" in window 0, has wanted the 4K map since, and got its picture "four" in window 1.
// near and far: the URLs it wants for that. base: the start of window 0.
function newerSmall(near, far, base) {
    const hub = clouds.createHub(), a = makeAgent(hub, "a", OFFSETS), t0 = base === undefined ? T0 : base;
    want(hub, a, near || URL8K, t0 + 5 * MIN);
    deliver(hub, a, E1, "eight", t0 + 5 * MIN);
    want(hub, a, far || URL4K, t0 + HOUR);
    hub.evaluate(t0 + W + OFFSET);
    deliver(hub, a, E2, "four", t0 + W + OFFSET);
    assert.deepEqual(pictures(a), HELD);
    assert.deepEqual(requests(hub), ["8K", "4K"]);
    return { hub, a };
}

// The same view, wanting the 8K map again from minute 30 of window 1.
function waiting(near, far) {
    const { hub, a } = newerSmall(near, far);
    want(hub, a, near || URL8K, T0 + W + 30 * MIN);
    return { hub, a };
}

// The later pictures a view was given.
const since = a => pictures(a).slice(HELD.length);

for (const [how, near, far] of [["a view that comes close", URL8K, URL4K], ["the finest map switched on", closeUpUrl(true), closeUpUrl(false)]]) {
    const due = T0 + W + LATE;
    // The one request at the 8K map's own time, with the picture "four" kept until its answer.
    const asked = () => {
        const { hub, a } = waiting(near, far);
        assert.deepEqual(requests(hub), ["8K", "4K"], "no request because of the wait");
        assert.deepEqual(since(a), []);
        assert.equal(a.deadline, due);
        assert.equal(hub.lastCheckMs(a.id), T0 + W + OFFSET, "of the file whose picture it shows");
        for (let t = T0 + W + 31 * MIN; t < due; t += 7 * MIN)
            hub.evaluate(t);
        hub.evaluate(due - 1);
        assert.deepEqual(requests(hub), ["8K", "4K"]);
        hub.evaluate(due);
        assert.deepEqual(requests(hub), ["8K", "4K", "8K " + E1]);
        assert.deepEqual(since(a), []);
        return { hub, a };
    };

    test(how + ": the newer small picture stays until the 8K map's own check, whose new version is shown; the older one never", () => {
        const { hub, a } = asked();
        deliver(hub, a, E3, "eight new", due);
        hub.evaluate(due + MIN);
        assert.deepEqual(since(a), ["eight new 8192"]);
        assert.equal(a.deadline, T0 + 2 * W + LATE);
        assert.equal(requests(hub).length, 3);
    });

    for (const [answered, reply] of [["304", { status: 304, outcome: "unchanged" }], ["200 with the known ETag", { outcome: "unchanged", etag: E1 }]])
        test(how + ": " + answered + " ends the wait with the 8K picture held, and it need not wait again in that window", () => {
            const { hub, a } = asked();
            answer(hub, a, reply, due);
            hub.evaluate(due + MIN);
            assert.deepEqual(since(a), ["eight 8192"]);
            want(hub, a, far, due + 2 * MIN);
            assert.deepEqual(since(a), ["eight 8192", "four 4096"]);
            want(hub, a, near, due + 3 * MIN);
            assert.deepEqual(since(a), ["eight 8192", "four 4096", "eight 8192"]);
            hub.evaluate(T0 + 2 * W - 1);
            assert.equal(requests(hub).length, 3);
        });

    for (const [answered, reply, last] of [["a new version", (hub, a, t) => deliver(hub, a, E3, "eight new", t), "eight new 8192"], ["304", notModified, "eight 8192"]])
        test(how + ": a failed check leaves the small picture, the retry's success (" + answered + ") ends the wait", () => {
            const { hub, a } = asked();
            fail(hub, a, due);
            assert.deepEqual(since(a), []);
            assert.equal(a.deadline, due + MIN);
            hub.evaluate(due + MIN);
            assert.deepEqual(requests(hub).slice(3), ["8K " + E1]);
            assert.deepEqual(since(a), []);
            reply(hub, a, due + MIN);
            assert.deepEqual(since(a), [last]);
        });

    test(how + ": an unusable version leaves the small picture until the next success", () => {
        const { hub, a } = asked();
        answer(hub, a, { outcome: "unusable", etag: E3 }, due);
        hub.evaluate(T0 + 2 * W - 1);
        assert.equal(requests(hub).length, 3);
        assert.deepEqual(since(a), []);
        assert.equal(a.deadline, T0 + 2 * W + LATE);
        hub.evaluate(T0 + 2 * W + LATE);
        notModified(hub, a, T0 + 2 * W + LATE);
        assert.deepEqual(since(a), [], "a 304 for the unusable version confirms nothing");
        hub.evaluate(T0 + 3 * W + LATE);
        deliver(hub, a, "\"e4\"", "eight new", T0 + 3 * W + LATE);
        assert.deepEqual(since(a), ["eight new 8192"]);
    });
}

test("a new version of the 8K map that does not decode: the small picture stays", () => {
    const { hub, a } = waiting(), four = a.has, due = T0 + W + LATE;
    hub.evaluate(due);
    deliver(hub, a, E3, "broken", due);
    hub.undecodable(a.has.id, due + 1000);
    hub.update(a.id, { has: four }, due + 1000);
    hub.evaluate(T0 + 2 * W - 1);
    assert.deepEqual(since(a), ["broken 8192"]);
    assert.equal(requests(hub).length, 3);
});

test("the 8K map is due already when the view comes to want it: asked for at once, the small picture stays until the answer", () => {
    const { hub, a } = newerSmall(), t = T0 + W + LATE + 10 * MIN;
    want(hub, a, URL8K, t);
    assert.deepEqual(requests(hub), ["8K", "4K", "8K " + E1]);
    assert.deepEqual(since(a), []);
    notModified(hub, a, t);
    assert.deepEqual(since(a), ["eight 8192"]);
});

test("the 8K map was last checked more than a window ago: asked for at once, held or not", () => {
    for (const held of [true, false]) {
        const { hub, a } = newerSmall(), t = T0 + 2 * W + 30 * MIN;
        // A paused view that wants the 8K map keeps its picture.
        if (held)
            pause(hub, makeAgent(hub, "paused"), URL8K, T0 + W + HOUR);
        hub.evaluate(T0 + 2 * W + OFFSET);
        deliver(hub, a, E3, "four two", T0 + 2 * W + OFFSET);
        assert.equal(hub.urlState(URL8K).picture !== null, held);
        want(hub, a, URL8K, t);
        assert.deepEqual(requests(hub).slice(3), [held ? "8K " + E1 : "8K"]);
        assert.deepEqual(since(a), ["four two 4096"]);
        deliver(hub, a, "\"e4\"", "eight new", t);
        assert.deepEqual(since(a), ["four two 4096", "eight new 8192"]);
    }
});

test("an 8K picture from the same window as the small one, or confirmed in it, is shown at once with no request", () => {
    // Another view brings the 8K map later in the same window.
    const hub = clouds.createHub(), a = makeAgent(hub, "a", OFFSETS), near = makeAgent(hub, "near", OFFSETS);
    want(hub, a, URL4K, T0 + W + OFFSET);
    deliver(hub, a, E1, "four", T0 + W + OFFSET);
    want(hub, near, URL8K, T0 + W + 30 * MIN);
    deliver(hub, near, E2, "eight", T0 + W + 30 * MIN);
    assert.deepEqual(pictures(a), ["four 4096"]);
    want(hub, a, URL8K, T0 + W + 40 * MIN);
    assert.deepEqual(pictures(a), ["four 4096", "eight 8192"]);
    assert.deepEqual(requests(hub), ["4K", "8K"]);

    // Another view has an older one confirmed in the window.
    const old = newerSmall(), other = makeAgent(old.hub, "other", OFFSETS);
    want(old.hub, other, URL8K, T0 + W + 30 * MIN);
    assert.deepEqual(pictures(other), ["eight 8192"], "it shows no live picture yet");
    old.hub.evaluate(T0 + W + LATE);
    notModified(old.hub, other, T0 + W + LATE);
    assert.deepEqual(since(old.a), []);
    want(old.hub, old.a, URL8K, T0 + W + LATE + MIN);
    assert.deepEqual(since(old.a), ["eight 8192"]);
    assert.deepEqual(requests(old.hub), ["8K", "4K", "8K " + E1]);
});

test("an 8K picture from a later window than the small one is shown at once with no request", () => {
    const { hub, a } = newerSmall(), near = makeAgent(hub, "near", OFFSETS), four = a.has;
    want(hub, near, URL8K, T0 + W + 30 * MIN);
    hub.evaluate(T0 + W + LATE);
    notModified(hub, near, T0 + W + LATE);
    hub.evaluate(T0 + 2 * W + LATE);
    deliver(hub, near, E3, "eight new", T0 + 2 * W + LATE);
    assert.deepEqual(since(a), ["eight new 4096"]);
    const count = requests(hub).length;
    want(hub, a, URL8K, T0 + 2 * W + LATE + MIN);
    assert.deepEqual(since(a), ["eight new 4096", "eight new 8192"]);
    // A view still showing the small one, because its load was dropped.
    const late = makeAgent(hub, "late", OFFSETS);
    hub.update(late.id, Object.assign({ live: true, active: true, has: four }, maps(URL8K)), T0 + 2 * W + LATE + 2 * MIN);
    assert.deepEqual(pictures(late), ["eight new 8192"]);
    assert.equal(requests(hub).length, count);
});

test("a view that shows no live picture gets the older 8K picture at once, with no request", () => {
    const { hub, a } = newerSmall();
    leave(hub, a, URL4K, T0 + W + 28 * MIN);
    want(hub, a, URL8K, T0 + W + 30 * MIN);
    assert.deepEqual(since(a), ["eight 8192"]);
    // One created beside a waiting view.
    const b = waiting(), fresh = makeAgent(b.hub, "fresh", OFFSETS);
    want(b.hub, fresh, URL8K, T0 + W + 31 * MIN);
    assert.deepEqual(pictures(fresh), ["eight 8192"]);
    assert.deepEqual(since(b.a), []);
    for (const h of [hub, b.hub])
        assert.deepEqual(requests(h), ["8K", "4K"]);
});

test("a view paused while it waits, or that comes to want the 8K map while paused: nothing is shown or asked for until the resume", () => {
    for (const { hub, a } of [newerSmall(), waiting()]) {
        pause(hub, a, URL8K, T0 + W + 40 * MIN);
        hub.evaluate(T0 + W + 50 * MIN);
        assert.ok(isNaN(a.deadline));
        want(hub, a, URL8K, T0 + W + HOUR);
        assert.equal(a.deadline, T0 + W + LATE);
        pause(hub, a, URL8K, T0 + W + 61 * MIN);
        hub.evaluate(T0 + W + LATE + MIN);
        assert.deepEqual(requests(hub), ["8K", "4K"]);
        assert.deepEqual(since(a), []);
        // Due meanwhile: the resume asks, and the answer ends the wait.
        const t = T0 + W + LATE + 10 * MIN;
        want(hub, a, URL8K, t);
        assert.deepEqual(requests(hub), ["8K", "4K", "8K " + E1]);
        assert.deepEqual(since(a), []);
        notModified(hub, a, t);
        assert.deepEqual(since(a), ["eight 8192"]);
    }
});

test("a pause during the request that would end the wait: neither a check nor a failure, the resume asks again", () => {
    const { hub, a } = waiting(), due = T0 + W + LATE;
    hub.evaluate(due);
    pause(hub, a, URL8K, due + 1000);
    assert.equal(a.aborted.length, 1);
    aborted(hub, a, due + 2000);
    const s = hub.urlState(URL8K);
    assert.equal(s.failures, 0);
    assert.equal(s.lastCheckWindow, clouds.windowIndex(T0));
    want(hub, a, URL8K, due + 10 * MIN);
    assert.deepEqual(requests(hub).slice(2), ["8K " + E1, "8K " + E1]);
    assert.deepEqual(since(a), []);
    deliver(hub, a, E3, "eight new", due + 10 * MIN);
    assert.deepEqual(since(a), ["eight new 8192"]);
});

test("another active view's check ends the wait of a paused view, which gets the picture to prepare", () => {
    for (const [reply, last] of [[notModified, "eight 8192"], [(hub, x, t) => deliver(hub, x, E3, "eight new", t), "eight new 8192"]]) {
        const { hub, a } = waiting(), b = makeAgent(hub, "b", OFFSETS);
        pause(hub, a, URL8K, T0 + W + 40 * MIN);
        want(hub, b, URL8K, T0 + W + 41 * MIN);
        assert.deepEqual(since(a), []);
        hub.evaluate(T0 + W + LATE);
        reply(hub, b, T0 + W + LATE);
        assert.deepEqual(since(a), [last]);
        want(hub, a, URL8K, T0 + W + LATE + MIN);
        assert.deepEqual(since(a), [last]);
        assert.equal(requests(hub).length, 3);
    }
});

// The waiting view beside a far one that shows the same small picture.
function waitingBesideFar() {
    const { hub, a } = newerSmall(), far = makeAgent(hub, "far", OFFSETS);
    want(hub, far, URL4K, T0 + W + 28 * MIN);
    want(hub, a, URL8K, T0 + W + 30 * MIN);
    assert.deepEqual(pictures(far), ["four 4096"]);
    assert.ok(isNaN(far.deadline), "only the 8K map is asked for");
    assert.equal(a.deadline, T0 + W + LATE);
    return { hub, a, far };
}

test("a waiting view beside a far one: one request, of the 8K map at its own time; the far view changes in the next window", () => {
    const { hub, a, far } = waitingBesideFar();
    hub.evaluate(T0 + W + LATE);
    deliver(hub, a, E3, "eight new", T0 + W + LATE);
    assert.deepEqual(since(a), ["eight new 8192"]);
    assert.deepEqual(pictures(far), ["four 4096"], "it arrived in the same window");
    hub.evaluate(T0 + 2 * W + LATE);
    deliver(hub, a, "\"e4\"", "eight next", T0 + 2 * W + LATE);
    assert.deepEqual(pictures(far), ["four 4096", "eight next 4096"]);
    assert.deepEqual(requests(hub), ["8K", "4K", "8K " + E1, "8K " + E3]);
});

test("two waiting views: one request ends both waits", () => {
    const { hub, a, far } = waitingBesideFar();
    want(hub, far, URL8K, T0 + W + 40 * MIN);
    assert.deepEqual(pictures(far), ["four 4096"]);
    hub.evaluate(T0 + W + LATE);
    notModified(hub, a.get !== null ? a : far, T0 + W + LATE);
    assert.deepEqual(since(a), ["eight 8192"]);
    assert.deepEqual(pictures(far), ["four 4096", "eight 8192"]);
    assert.deepEqual(requests(hub), ["8K", "4K", "8K " + E1]);
});

test("the 8K map fails during the wait: the far view asks for its own file at its time, and the waiting view keeps its picture", () => {
    const { hub, a, far } = waitingBesideFar(), own = T0 + 2 * W + OFFSET;
    for (let t = a.deadline; t < own; t = a.deadline) {
        hub.evaluate(t);
        fail(hub, a, t);
        assert.equal(far.deadline, own);
    }
    hub.evaluate(own);
    assert.equal(far.get.url, URL4K);
    deliver(hub, far, E3, "four two", own);
    assert.deepEqual(pictures(far), ["four 4096", "four two 4096"]);
    assert.deepEqual(since(a), [], "a view above zoom 1 takes no new picture of the smaller file");
    const t = a.deadline;
    hub.evaluate(t);
    deliver(hub, a, "\"e4\"", "eight new", t);
    assert.deepEqual(since(a), ["eight new 8192"]);
    assert.deepEqual(pictures(far), ["four 4096", "four two 4096"]);
});

test("the larger picture waited for stays held through a long failure, also in the views of the smaller map, until that one has been checked", () => {
    const { hub, a } = waiting();
    const failUntil = end => {
        for (let t = a.deadline; t < end; t = a.deadline) {
            hub.evaluate(t);
            fail(hub, a, t);
        }
    };
    failUntil(T0 + 3 * W + HOUR);
    want(hub, a, URL4K, T0 + 3 * W + HOUR);
    fail(hub, a, T0 + 3 * W + HOUR);
    failUntil(T0 + 4 * W);
    assert.equal(hub.urlState(URL8K).picture.text, "eight");
    assert.deepEqual(since(a), []);
    // Close again: asked for with its condition, and confirmed without a transfer.
    want(hub, a, URL8K, T0 + 4 * W);
    const t = a.get !== null ? T0 + 4 * W : a.deadline;
    hub.evaluate(t);
    assert.equal(requests(hub).at(-1), "8K " + E1);
    notModified(hub, a, t);
    assert.deepEqual(since(a), ["eight 8192"]);

    const far = waiting();
    want(far.hub, far.a, URL4K, T0 + W + HOUR);
    far.hub.evaluate(T0 + 2 * W + OFFSET);
    notModified(far.hub, far.a, T0 + 2 * W + OFFSET);
    assert.equal(far.hub.urlState(URL8K).picture, null, "not held for a view that shows a checked picture of its own map");
});

test("a clock moved back to before the small picture's arrival: a success in the current window ends the wait, with no second request", () => {
    for (const [reply, last] of [[notModified, "eight 8192"], [(hub, a, t) => deliver(hub, a, E3, "eight new", t), "eight new 8192"]]) {
        const { hub, a } = newerSmall(URL8K, URL4K, T0 + 4 * W), due = T0 + 2 * W + LATE;
        want(hub, a, URL8K, T0 + 2 * W + 30 * MIN);
        assert.deepEqual(since(a), []);
        assert.equal(a.deadline, due);
        hub.evaluate(due);
        assert.equal(requests(hub).length, 3);
        reply(hub, a, due);
        assert.deepEqual(since(a), [last]);
        for (const url of [URL4K, URL8K])
            want(hub, a, url, due + MIN);
        hub.evaluate(T0 + 3 * W - 1);
        assert.equal(pictures(a).at(-1), last);
        assert.equal(requests(hub).length, 3);
    }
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
    assert.deepEqual(pictures(a), ["one 4096", "one 4096", "eight 8192", "eight 4096", "eight 8192"]);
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

test("a view that wants the smaller map during the transfer of the larger one: the transfer ends and serves it", () => {
    const hub = clouds.createHub(), a = makeAgent(hub, "a");
    want(hub, a, URL8K, T0);
    want(hub, a, URL4K, T0 + 1000);
    assert.deepEqual(a.aborted, []);
    deliver(hub, a, E1, "eight", T0 + 2000);
    want(hub, a, URL8K, T0 + 4000);
    assert.deepEqual(pictures(a), ["eight 4096", "eight 8192"]);
    assert.deepEqual(requests(hub), ["8K"]);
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
        want(hub, b, OTHER, T0);
        const seq = a.get.seq;
        go(hub, a, URL4K, T0 + 1000);
        assert.deepEqual(a.aborted, []);
        assert.equal(a.requestTimer, null);
        assert.equal(b.requestTimer.seq, seq);
        deliver(hub, a, E1, "one", T0 + 2000);
        assert.equal(b.get.url, OTHER);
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
const SIZES = { [URL4K]: 1451108, [URL8K]: 5002651 };

// Simulates one process for 24 hours. server(url, attempt in its window, t) gives { status, etag, usable, cut };
// honest: the server answers 304 to a matching condition. views: how many views; plan(view, t) gives what the view
// wants at t, { url, live }, asked every minute, also while a request is in flight; a view that leaves waits until
// nothing is, because a transfer aborted when no view is active is asked for again. Requests are answered after
// latencyMs, an abort at once. offsets: the check offset of each URL. Returns per URL the requests and downloads (complete bodies sent) without those aborted in
// favour of the 8K map, these aborts, the downloads of unusable files, and the bytes.
function simulateDay(server, startOffset, latencyMs, plan, views, honest, offsets) {
    const hub = clouds.createHub(), start = T0 + startOffset;
    const agents = [];
    for (let i = 0; i < views; ++i)
        agents.push(makeAgent(hub, "view " + i));
    const seen = {}, out = {};
    for (const url of [URL4K, URL8K])
        out[url] = { requests: 0, downloads: 0, unusable: 0, most: 0, aborts: 0 };
    let now = start, minute = start, asked = NaN, askedSeq = 0, gaveWay = false;
    const apply = () => {
        agents.forEach((a, i) => {
            const p = plan(i, now - start);
            if (!p.live && a.live && hub.inFlight() !== null)
                return;
            if (p.url === a.url && p.live === a.live)
                return;
            a.url = p.url;
            a.live = p.live;
            if (!p.live)
                a.has = null;
            hub.update(a.id, Object.assign({ live: p.live, active: p.live, has: a.has, offsetMs: offsets[p.url] }, maps(p.url)), now);
        });
    };
    apply();
    while (now < start + DAY) {
        const a = agents.find(x => x.get !== null);
        if (a && a.get.seq !== askedSeq) {
            askedSeq = a.get.seq;
            asked = now;
            if (a.get.url === URL8K)
                gaveWay = false;
        }
        if (a && a.aborted.at(-1) === a.get.seq) {
            assert.equal(a.get.url, URL4K, "only the 4K map gives way");
            assert.ok(!gaveWay, "one abort per request of the 8K map");
            gaveWay = true;
            out[URL4K].aborts++;
            aborted(hub, a, now);
            continue;
        }
        const check = Math.min(...agents.map(x => isNaN(x.deadline) ? Infinity : x.deadline));
        const done = a ? asked + latencyMs : Infinity;
        if (Math.min(check, done) > minute + MIN) {
            minute += MIN;
            now = Math.max(now, minute);
            apply();
        } else if (check < done) {
            now = Math.max(now, check);
            hub.evaluate(now);
        } else {
            now = done;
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
        }
    }
    out.bytes = [URL4K, URL8K].reduce((sum, url) => sum + out[url].downloads * SIZES[url], 0);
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
    "two views, 8K and 4K": { views: 2, plan: i => ({ url: i ? URL4K : URL8K, live: true }) },
    "another size every 7 minutes": { views: 1, plan: (i, t) => ({ url: [URL4K, URL8K][Math.floor(t / (7 * MIN)) % 2], live: true }) },
    "another size every minute": { views: 1, plan: (i, t) => ({ url: [URL4K, URL8K][Math.floor(t / MIN) % 2], live: true }) },
    "a 4K view, and another one that changes its size every minute": {
        views: 2,
        plan: (i, t) => ({ url: i && Math.floor(t / MIN) % 2 ? URL8K : URL4K, live: true })
    },
    "Off and back every 5 minutes, another size every 13": {
        views: 1,
        plan: (i, t) => ({ url: [URL4K, URL8K][Math.floor(t / (13 * MIN)) % 2], live: Math.floor(t / (5 * MIN)) % 2 === 0 })
    },
    "two views changing all the time": {
        views: 2,
        plan: (i, t) => ({ url: [URL4K, URL8K][Math.floor(t / ((3 + i) * MIN)) % 2], live: Math.floor(t / ((4 + 7 * i) * MIN)) % 3 !== 0 })
    },
    "two close views, one with its switch changed every 5 minutes": {
        views: 2,
        plan: (i, t) => ({ url: closeUpUrl(i === 0 || Math.floor(t / (5 * MIN)) % 2 === 0), live: true })
    }
};

// The check offsets of the two maps, minutes: the same, the 4K map early and the 8K map late in the window, and the reverse.
const OFFSET_PAIRS = [[66.6, 66.6], [10, 170], [170, 10]];

test("worst case per day and process: requests and downloads stay within the bounds derived from the constants", () => {
    const perWindow = attemptsPerWindow(), requests = perWindow * WINDOWS_PER_DAY;
    assert.equal(perWindow, 8, "offsets 0, 1, 3, 7, 15, 31, 63, 123 minutes fit into a window");
    assert.equal(WINDOWS_PER_DAY, 9);
    assert.equal(requests, 72);
    for (const pair of OFFSET_PAIRS) {
        const offsets = { [URL4K]: pair[0] * MIN, [URL8K]: pair[1] * MIN }, largest = {};
        console.log("check offsets: 4K at " + pair[0] + " min, 8K at " + pair[1] + " min");
        for (const [planName, p] of Object.entries(PLANS)) {
            const worst = { requests: 0, downloads: 0, unusable: 0, aborts: 0, bytes: 0 };
            for (const [name, server] of Object.entries(SERVERS)) {
                for (const honest of [true, false]) {
                    for (const startOffset of [0, 37 * MIN, W - MIN]) {
                        for (const latency of [200, 20 * 1000, 90 * 1000]) {
                            const r = simulateDay(server, startOffset, latency, p.plan, p.views, honest, offsets);
                            const label = planName + ", " + name + ", offsets " + pair + ", start +" + startOffset / MIN + " min, latency " + latency + " ms";
                            for (const url of [URL4K, URL8K]) {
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
                                worst.aborts = Math.max(worst.aborts, o.aborts);
                            }
                            if (planName === "two views, 8K and 4K" && (name === "a new map every window" || name === "a new map every time"))
                                assert.equal(r[URL4K].requests + r[URL4K].aborts, 0, label + ": requests of the 4K map");
                            worst.bytes = Math.max(worst.bytes, r.bytes);
                        }
                    }
                }
            }
            largest[planName] = worst;
            const typical = simulateDay(SERVERS["a new map every window"], 37 * MIN, 200, p.plan, p.views, true, offsets);
            const sum = key => [URL4K, URL8K].reduce((n, url) => n + typical[url][key], 0);
            console.log("  " + planName + ": a new map every window: " + sum("requests") + " requests, " + sum("downloads") + " downloads, "
                + typical.bytes + " bytes; largest simulated per URL " + JSON.stringify(worst));
        }
        // Changing the mode and the size adds nothing to what a view that stays with one map makes of its URL.
        for (const key of ["requests", "downloads", "unusable"]) {
            const stays = Math.max(largest["one view, 4K"][key], largest["one view, 8K"][key]);
            for (const name of ["another size every 7 minutes", "another size every minute", "Off and back every 5 minutes, another size every 13"])
                assert.ok(largest[name][key] <= stays, "offsets " + pair + ", " + name + ": " + key + " " + largest[name][key]);
        }
    }
    for (const url of [URL4K, URL8K])
        console.log("bound for " + url.split("/").at(-2) + ": " + requests + " requests, " + requests * SIZES[url] + " bytes a day; "
            + WINDOWS_PER_DAY * SIZES[url] + " bytes of unusable files");
});
