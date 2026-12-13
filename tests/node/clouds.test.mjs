// SPDX-License-Identifier: MIT
// Checks of package/contents/ui/clouds.mjs: the cloud modes, the live map URLs and the
// close-view resolution rule, the version URL, and the hub's fetch policy with fake agents
// on a simulated clock: one HEAD per 3-hour window at the window start plus the offset, a
// GET only when the ETag changed, the backoff sequence and recovery, one request in flight,
// one download shared by several agents, pause and resume, aborts, fencing of stale
// reports, backwards clock jumps, and the worst-case number of requests and bytes per day
// under adversarial server behaviour. Expected values are derived here from the policy
// constants.
import { test } from "node:test";
import assert from "node:assert/strict";

import * as clouds from "../../package/contents/ui/clouds.mjs";

const MIN = 60 * 1000;
const HOUR = 60 * MIN;
const DAY = 24 * HOUR;
const W = clouds.WINDOW_MS;
// A window boundary: 2024-06-20 00:00 UTC.
const T0 = Date.UTC(2024, 5, 20, 0, 0, 0);
const OFFSET = 25 * MIN;
const BASE = "http://127.0.0.1:1/test/images/";
const URL2K = clouds.liveImageUrl(BASE, clouds.RESOLUTION_DEFAULT);
const URL4K = clouds.liveImageUrl(BASE, clouds.RESOLUTION_CLOSE);

// --- Fake agents ------------------------------------------------------------------------

// A fake view: records what the hub asks of it. Its "front image" is shownUrl/shownEtag.
function makeAgent(hub, name) {
    const agent = {
        name: name,
        id: 0,
        head: null,         // { seq, url } of the HEAD in progress
        load: null,         // { seq, vurl } of the back image's load in progress
        requestTimer: null, // { seq, ms }
        deadline: NaN,
        aborts: 0,
        drops: 0,
        changes: 0,
        shownUrl: "",
        shownEtag: "",
        url: "",
        active: false
    };
    agent.id = hub.register({
        startHead(seq, url) { agent.head = { seq: seq, url: url }; },
        abortHead() { agent.head = null; agent.aborts++; },
        loadVersion(seq, vurl) { agent.load = { seq: seq, vurl: vurl }; },
        dropLoad() { agent.load = null; agent.drops++; },
        armRequestTimer(seq, ms) { agent.requestTimer = { seq: seq, ms: ms }; },
        stopRequestTimer() { agent.requestTimer = null; },
        armCheckTimer(deadline) { agent.deadline = deadline; },
        changed() { agent.changes++; }
    });
    return agent;
}

function want(hub, agent, url, active, now, extra) {
    agent.url = url;
    agent.active = active;
    hub.update(agent.id, Object.assign({ url: url, active: active, offsetMs: OFFSET }, extra || {}), now);
}

// The server answers the agent's HEAD.
function answerHead(hub, agent, status, etag, now) {
    assert.ok(agent.head, agent.name + " has no HEAD in progress");
    const seq = agent.head.seq;
    agent.head = null;
    hub.headDone(seq, status, etag, now);
}

// The agent's back image finishes: on success it becomes the front (the version in the
// URL's fragment).
function finishLoad(hub, agent, ok, now) {
    assert.ok(agent.load, agent.name + " has no load in progress");
    const { seq, vurl } = agent.load;
    agent.load = null;
    if (ok) {
        const hash = vurl.indexOf("#v=");
        agent.shownUrl = vurl.slice(0, hash);
        agent.shownEtag = decodeURIComponent(vurl.slice(hash + 3));
    }
    hub.loadDone(agent.id, seq, ok, now);
}

function counts(hub) {
    const log = hub.requestLog;
    return {
        head: log.filter(e => e.method === "HEAD").length,
        get: log.filter(e => e.method === "GET").length
    };
}

// --- Modes, URLs, resolution ----------------------------------------------------------------

test("cloud modes: live by default, unknown values act as live", () => {
    assert.equal(clouds.DEFAULT_CLOUD_MODE, "live");
    for (const m of ["live", "bundled", "off"])
        assert.equal(clouds.effectiveCloudMode(m), m);
    for (const m of ["", "drift", undefined, null])
        assert.equal(clouds.effectiveCloudMode(m), "live");
});

test("live map URLs and the close-view resolution threshold", () => {
    assert.equal(clouds.liveImageUrl(clouds.LIVE_BASE_URL, "2048x1024"),
        "https://clouds.matteason.co.uk/images/2048x1024/clouds.jpg");
    assert.equal(clouds.liveImageUrl(clouds.LIVE_BASE_URL, "4096x2048"),
        "https://clouds.matteason.co.uk/images/4096x2048/clouds.jpg");
    for (const zoom of [0.3, 0.62, 1.25, 1.5])
        assert.equal(clouds.liveResolutionForZoom(zoom), "2048x1024", "zoom " + zoom);
    for (const zoom of [1.5001, 2.2, 4.2])
        assert.equal(clouds.liveResolutionForZoom(zoom), "4096x2048", "zoom " + zoom);
});

test("the version URL changes only with the ETag and keeps the image path", () => {
    const a = clouds.versionUrl(URL2K, "\"abc\"");
    assert.equal(a, URL2K + "#v=%22abc%22");
    assert.equal(clouds.versionUrl(URL2K, "\"abc\""), a);
    assert.notEqual(clouds.versionUrl(URL2K, "\"abd\""), a);
    assert.equal(a.split("#")[0], URL2K);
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
    hub.update(a.id, { url: URL2K, active: true }, T0);
    assert.equal(hub.urlState(URL2K).offsetMs, W / 4);
    hub.update(a.id, { url: URL4K, active: true }, T0);
    hub.update(a.id, { url: URL2K, active: true }, T0);
    assert.equal(draws, 2, "one draw per URL");
});

// --- Checks per window --------------------------------------------------------------------

test("start-up checks at once; one HEAD per window at its start plus the offset; GET only on a new ETag", () => {
    const hub = clouds.createHub();
    const a = makeAgent(hub, "a");
    const start = T0 + 70 * MIN;
    want(hub, a, URL2K, true, start);
    assert.deepEqual(hub.requestLog, [{ method: "HEAD", url: URL2K }], "immediate HEAD at start-up");
    assert.equal(a.requestTimer.ms, clouds.HEAD_TIMEOUT_MS);
    answerHead(hub, a, 200, "\"e1\"", start);
    assert.equal(hub.requestLog[1].method, "GET");
    assert.equal(hub.requestLog[1].url, clouds.versionUrl(URL2K, "\"e1\""));
    assert.equal(a.requestTimer.ms, clouds.GET_TIMEOUT_MS);
    finishLoad(hub, a, true, start + 1000);
    assert.equal(a.requestTimer, null);
    assert.equal(hub.lastSuccessMs(URL2K), start + 1000);

    // Same ETag for the next windows: one HEAD each at window start + offset, no GET.
    for (let w = 1; w <= 4; ++w) {
        const due = T0 + w * W + OFFSET;
        assert.equal(a.deadline, due, "window " + w + " deadline");
        hub.evaluate(due - 1); // a timer firing early only re-arms
        assert.equal(counts(hub).head, w);
        hub.evaluate(due);
        assert.equal(counts(hub).head, w + 1, "window " + w + " HEAD");
        answerHead(hub, a, 200, "\"e1\"", due);
        assert.equal(counts(hub).get, 1, "no GET for an unchanged ETag");
        assert.equal(hub.lastSuccessMs(URL2K), due);
    }

    // A new ETag: exactly one GET; the next window with the same ETag: none.
    let due = T0 + 5 * W + OFFSET;
    hub.evaluate(due);
    answerHead(hub, a, 200, "\"e2\"", due);
    assert.equal(counts(hub).get, 2);
    finishLoad(hub, a, true, due);
    due = T0 + 6 * W + OFFSET;
    hub.evaluate(due);
    answerHead(hub, a, 200, "\"e2\"", due);
    assert.equal(counts(hub).get, 2);
    assert.equal(counts(hub).head, 7);
});

test("no second check within a window, whatever triggers an evaluation", () => {
    const hub = clouds.createHub();
    const a = makeAgent(hub, "a");
    want(hub, a, URL2K, true, T0 + MIN);
    answerHead(hub, a, 200, "\"e1\"", T0 + MIN);
    finishLoad(hub, a, true, T0 + MIN);
    for (let t = T0 + MIN; t < T0 + W; t += 7 * MIN) {
        hub.evaluate(t);
        want(hub, a, URL2K, true, t);
    }
    assert.equal(counts(hub).head, 1);
});

// --- Backoff -------------------------------------------------------------------------------

test("failures back off 1, 2, 4 … 60 minutes and recovery returns to the window schedule", () => {
    const hub = clouds.createHub();
    const a = makeAgent(hub, "a");
    const start = T0 + 10 * MIN;
    want(hub, a, URL2K, true, start);
    const attempts = [start];
    let t = start;
    answerHead(hub, a, 503, "", t);
    for (let i = 0; i < 8; ++i) {
        const next = a.deadline;
        hub.evaluate(next - 1);
        assert.equal(a.head, null, "no attempt just before the retry time");
        hub.evaluate(next);
        assert.ok(a.head, "attempt at the retry time");
        attempts.push(next);
        t = next;
        answerHead(hub, a, 0, "", t);
    }
    assert.deepEqual(attempts.map(x => (x - start) / MIN), [0, 1, 3, 7, 15, 31, 63, 123, 183]);
    assert.equal(hub.urlState(URL2K).failures, 9);
    assert.ok(isNaN(hub.lastSuccessMs(URL2K)));

    // Recovery.
    t = a.deadline;
    hub.evaluate(t);
    answerHead(hub, a, 200, "\"e1\"", t);
    finishLoad(hub, a, true, t);
    assert.equal(hub.urlState(URL2K).failures, 0);
    assert.equal(a.deadline, (clouds.windowIndex(t) + 1) * W + OFFSET);
});

test("a 2xx HEAD without an ETag and a GET that fails count as failures; the shown version stays", () => {
    const hub = clouds.createHub();
    const a = makeAgent(hub, "a");
    want(hub, a, URL2K, true, T0);
    answerHead(hub, a, 200, "", T0);
    assert.equal(hub.urlState(URL2K).failures, 1);
    let t = a.deadline;
    assert.equal(t, T0 + MIN);
    hub.evaluate(t);
    answerHead(hub, a, 200, "\"e1\"", t);
    finishLoad(hub, a, true, t);
    assert.equal(a.shownEtag, "\"e1\"");

    t = T0 + W + OFFSET;
    hub.evaluate(t);
    answerHead(hub, a, 200, "\"e2\"", t);
    finishLoad(hub, a, false, t); // undecodable image or HTTP error
    assert.equal(a.shownEtag, "\"e1\"", "the shown map stays");
    assert.equal(hub.urlState(URL2K).failures, 1);
    assert.equal(a.deadline, t + MIN);
    hub.evaluate(t + MIN);
    answerHead(hub, a, 200, "\"e2\"", t + MIN);
    finishLoad(hub, a, false, t + MIN);
    assert.equal(a.deadline, t + 3 * MIN, "GET failures back off like HEAD failures");
});

test("a request that exceeds its time limit is aborted and counts as a failure", () => {
    const hub = clouds.createHub();
    const a = makeAgent(hub, "a");
    want(hub, a, URL2K, true, T0, { headTimeoutMs: 5000 });
    assert.equal(a.requestTimer.ms, 5000);
    hub.timedOut(a.requestTimer.seq, T0 + 5000);
    assert.equal(a.aborts, 1);
    assert.equal(hub.urlState(URL2K).failures, 1);
    hub.evaluate(a.deadline);
    answerHead(hub, a, 200, "\"e1\"", a.deadline);
    hub.timedOut(a.requestTimer.seq, a.deadline + 1);
    assert.equal(a.drops, 1, "a timed-out GET clears the back image");
    assert.equal(hub.urlState(URL2K).failures, 2);
});

// --- One request in flight ----------------------------------------------------------------

test("two URLs due together: the second request starts only after the first completes", () => {
    const hub = clouds.createHub();
    const a = makeAgent(hub, "a"), b = makeAgent(hub, "b");
    want(hub, a, URL2K, true, T0);
    want(hub, b, URL4K, true, T0);
    assert.equal(counts(hub).head, 1);
    assert.equal(b.head, null);
    answerHead(hub, a, 200, "\"e1\"", T0);
    assert.equal(counts(hub).head, 1, "the GET of the first URL is still in flight");
    finishLoad(hub, a, true, T0);
    assert.ok(b.head, "the second URL is checked once the first is done");
    assert.equal(hub.requestLog[2].url, URL4K);
});

// --- Sharing --------------------------------------------------------------------------------

test("two agents, one URL: one HEAD and one GET dispatched to both; a third joins without a request", () => {
    const hub = clouds.createHub();
    const a = makeAgent(hub, "a"), b = makeAgent(hub, "b");
    want(hub, a, URL2K, true, T0);
    want(hub, b, URL2K, true, T0);
    assert.equal(counts(hub).head, 1);
    answerHead(hub, a, 200, "\"e1\"", T0);
    assert.equal(counts(hub).get, 1);
    assert.ok(a.load && b.load, "the version is loaded by both");
    assert.equal(a.load.vurl, b.load.vurl);
    finishLoad(hub, a, true, T0);
    finishLoad(hub, b, true, T0);
    assert.equal(b.shownEtag, "\"e1\"");

    const c = makeAgent(hub, "c");
    want(hub, c, URL2K, true, T0 + MIN);
    assert.equal(c.load.vurl, clouds.versionUrl(URL2K, "\"e1\""), "the third loads the shown version");
    assert.equal(hub.requestLog.length, 2, "no request for the third");
    finishLoad(hub, c, true, T0 + MIN);
    assert.equal(c.shownEtag, "\"e1\"");
});

test("an agent that joins during a GET loads the same version without another request", () => {
    const hub = clouds.createHub();
    const a = makeAgent(hub, "a"), b = makeAgent(hub, "b");
    want(hub, a, URL2K, true, T0);
    answerHead(hub, a, 200, "\"e1\"", T0);
    want(hub, b, URL2K, true, T0);
    assert.equal(b.load.vurl, clouds.versionUrl(URL2K, "\"e1\""));
    assert.deepEqual(counts(hub), { head: 1, get: 1 });
});

// --- Pause and resume -----------------------------------------------------------------------

test("inactive agents: no dispatch, no deadline", () => {
    const hub = clouds.createHub();
    const a = makeAgent(hub, "a");
    want(hub, a, URL2K, false, T0);
    hub.evaluate(T0 + DAY);
    assert.equal(hub.requestLog.length, 0);
    assert.ok(isNaN(a.deadline));
});

test("pause aborts the request in flight without counting it; resume checks only when due", () => {
    const hub = clouds.createHub();
    const a = makeAgent(hub, "a");
    want(hub, a, URL2K, true, T0);
    want(hub, a, URL2K, false, T0 + 1000); // paused during the HEAD
    assert.equal(a.aborts, 1);
    assert.equal(a.requestTimer, null);
    assert.ok(isNaN(a.deadline));
    const s = hub.urlState(URL2K);
    assert.equal(s.failures, 0, "an abort is not a failure");
    assert.ok(isNaN(s.lastCheckWindow), "an abort is not a check");
    want(hub, a, URL2K, true, T0 + 2000);
    assert.equal(counts(hub).head, 2, "resume in the unchecked window: one check");
    answerHead(hub, a, 200, "\"e1\"", T0 + 2000);
    finishLoad(hub, a, true, T0 + 2000);

    // Paused during a GET: the back image is cleared.
    hub.evaluate(T0 + W + OFFSET);
    answerHead(hub, a, 200, "\"e2\"", T0 + W + OFFSET);
    want(hub, a, URL2K, false, T0 + W + OFFSET + 1);
    assert.equal(a.drops, 1);
    assert.equal(a.load, null);

    // Resume before the next due time: nothing until it; after it: one check.
    const before = hub.requestLog.length;
    want(hub, a, URL2K, true, T0 + W + OFFSET + 2);
    assert.equal(hub.requestLog.length, before + 1, "the aborted window is still unchecked: one check");
    answerHead(hub, a, 200, "\"e2\"", T0 + W + OFFSET + 2);
    finishLoad(hub, a, true, T0 + W + OFFSET + 2);
    want(hub, a, URL2K, false, T0 + W + OFFSET + 3);
    const n = hub.requestLog.length;
    want(hub, a, URL2K, true, T0 + 2 * W);
    assert.equal(hub.requestLog.length, n, "resume before the due time");
    assert.equal(a.deadline, T0 + 2 * W + OFFSET);
    want(hub, a, URL2K, false, T0 + 2 * W + 1);
    want(hub, a, URL2K, true, T0 + 2 * W + OFFSET + 5 * MIN);
    assert.equal(hub.requestLog.length, n + 1, "resume after the due time: one check");
});

test("the owner of a HEAD pauses while another agent is active: abort and re-dispatch to the other", () => {
    const hub = clouds.createHub();
    const a = makeAgent(hub, "a"), b = makeAgent(hub, "b");
    want(hub, a, URL2K, true, T0);
    want(hub, b, URL2K, true, T0);
    assert.ok(a.head);
    want(hub, a, URL2K, false, T0 + 1);
    assert.equal(a.aborts, 1);
    assert.ok(b.head, "re-dispatched to the active agent");
    assert.ok(b.requestTimer);
    answerHead(hub, b, 200, "\"e1\"", T0 + 2);
    assert.ok(b.load && !a.load, "only the active agent loads");
});

test("the owner of a GET leaves while another agent loads it: the load continues without a new request", () => {
    const hub = clouds.createHub();
    const a = makeAgent(hub, "a"), b = makeAgent(hub, "b");
    want(hub, a, URL2K, true, T0);
    want(hub, b, URL2K, true, T0);
    answerHead(hub, a, 200, "\"e1\"", T0);
    hub.unregister(a.id, T0 + 1);
    assert.ok(b.load, "b keeps loading");
    assert.ok(b.requestTimer, "b takes over the time limit");
    finishLoad(hub, b, true, T0 + 2);
    assert.deepEqual(counts(hub), { head: 1, get: 1 });
    assert.equal(hub.lastSuccessMs(URL2K), T0 + 2);
});

// --- Fencing --------------------------------------------------------------------------------

test("stale reports are ignored: a HEAD after its abort, a load after a newer dispatch", () => {
    const hub = clouds.createHub();
    const a = makeAgent(hub, "a");
    want(hub, a, URL2K, true, T0);
    const staleHead = a.head.seq;
    want(hub, a, URL2K, false, T0 + 1);
    hub.headDone(staleHead, 200, "\"e1\"", T0 + 2);
    assert.equal(hub.requestLog.length, 1, "no GET from an aborted HEAD");
    assert.equal(hub.urlState(URL2K).failures, 0);

    want(hub, a, URL2K, true, T0 + 3);
    answerHead(hub, a, 200, "\"e1\"", T0 + 3);
    const staleLoad = a.load.seq;
    hub.timedOut(a.requestTimer.seq, T0 + 4); // GET aborted and failed
    hub.evaluate(a.deadline);
    answerHead(hub, a, 200, "\"e1\"", a.deadline);
    hub.loadDone(a.id, staleLoad, true, a.deadline);
    assert.equal(hub.inFlight().kind, "get", "the stale Ready did not complete the newer GET");
    assert.equal(hub.urlState(URL2K).failures, 1);
    hub.timedOut(staleHead, a.deadline);
    assert.equal(hub.inFlight().kind, "get", "a stale time-out is ignored");
});

// --- Clock ----------------------------------------------------------------------------------

test("a clock moved back into another window counts that window as unchecked; retry times are clamped", () => {
    const hub = clouds.createHub();
    const a = makeAgent(hub, "a");
    const late = T0 + 5 * W + MIN;
    want(hub, a, URL2K, true, late);
    answerHead(hub, a, 200, "\"e1\"", late);
    finishLoad(hub, a, true, late);
    // Back by two windows, a live map shown: due at the offset of that window.
    const back = T0 + 3 * W + MIN;
    hub.evaluate(back);
    assert.equal(counts(hub).head, 1);
    assert.equal(a.deadline, T0 + 3 * W + OFFSET);
    hub.evaluate(T0 + 3 * W + OFFSET);
    assert.equal(counts(hub).head, 2, "one check in that window");
    answerHead(hub, a, 200, "\"e1\"", T0 + 3 * W + OFFSET);
    hub.evaluate(T0 + 3 * W + OFFSET + HOUR);
    assert.equal(counts(hub).head, 2);

    // A retry time far ahead after a backward jump is clamped to now + the current backoff.
    hub.evaluate(T0 + 4 * W + OFFSET);
    answerHead(hub, a, 500, "", T0 + 4 * W + OFFSET);
    const jump = T0 + 2 * W;
    hub.evaluate(jump);
    assert.equal(a.deadline, jump + MIN);
});

test("off → live within a checked window makes no request until the next due time", () => {
    const hub = clouds.createHub();
    const a = makeAgent(hub, "a");
    want(hub, a, URL2K, true, T0 + MIN);
    answerHead(hub, a, 200, "\"e1\"", T0 + MIN);
    finishLoad(hub, a, true, T0 + MIN);
    // Off: the agent leaves and its front is cleared.
    hub.unregister(a.id, T0 + 2 * MIN);
    const b = makeAgent(hub, "a again");
    want(hub, b, URL2K, true, T0 + 3 * MIN);
    assert.equal(hub.requestLog.length, 2);
    assert.equal(b.load, null, "nobody shows the version: no share");
    assert.equal(b.deadline, T0 + W + OFFSET);
});

// --- Worst case per day -----------------------------------------------------------------------

// The most attempts (HEAD requests) one URL can make within one window: attempts follow each
// other at the backoff delays 1, 2, 4 … 60 minutes until one succeeds, and after a success
// the next attempt waits for the next window. So the attempts within a window are at most
// the backoff offsets 0, b(1), b(1) + b(2), … that fit into WINDOW_MS.
function attemptsPerWindow() {
    let n = 0;
    for (let t = 0; t < W; t += clouds.backoffMs(n))
        n++;
    return n;
}

// A 24-hour interval touches at most ceil(DAY / W) + 1 windows.
const WINDOWS_PER_DAY = Math.ceil(DAY / W) + 1;
// Content-Length of each resolution (test inputs; docs/clouds.md states the measured values).
const SIZES = { [clouds.RESOLUTION_DEFAULT]: 408948, [clouds.RESOLUTION_CLOSE]: 1431405 };

// Simulates one process for 24 hours with one agent per resolution against a server whose
// answers come from behaviour(url, attempt, t), returning { head, get } where get = true means
// the GET also gets an image that decodes. Requests are answered after latencyMs.
function simulateDay(behaviour, startOffset, latencyMs) {
    const hub = clouds.createHub({ random: () => 0.37 });
    const a = makeAgent(hub, "2K"), b = makeAgent(hub, "4K");
    const start = T0 + startOffset;
    let now = start;
    const attempt = { [URL2K]: 0, [URL4K]: 0 };
    want(hub, a, URL2K, true, now, { offsetMs: NaN });
    want(hub, b, URL4K, true, now, { offsetMs: NaN });
    const end = start + DAY;
    for (let guard = 0; guard < 100000; ++guard) {
        const busyAgent = [a, b].find(x => x.head || (x.load && hub.inFlight()));
        if (busyAgent) {
            now += latencyMs;
            if (now >= end)
                break;
            if (busyAgent.head) {
                const url = busyAgent.head.url;
                const r = behaviour(url, attempt[url]++, now);
                answerHead(hub, busyAgent, r.status, r.etag, now);
                busyAgent.lastBehaviour = r;
            } else {
                finishLoad(hub, busyAgent, busyAgent.lastBehaviour.get, now);
            }
            continue;
        }
        const next = Math.min(...[a, b].map(x => isNaN(x.deadline) ? Infinity : x.deadline));
        if (!(next < end))
            break;
        now = Math.max(now, next);
        hub.evaluate(now);
    }
    const byUrl = (method, url) => hub.requestLog.filter(e => e.method === method && e.url.split("#")[0] === url).length;
    return {
        head: { [URL2K]: byUrl("HEAD", URL2K), [URL4K]: byUrl("HEAD", URL4K) },
        get: { [URL2K]: byUrl("GET", URL2K), [URL4K]: byUrl("GET", URL4K) }
    };
}

test("worst case per day and process: requests and bytes stay within the bound derived from the constants", () => {
    const perWindow = attemptsPerWindow();
    assert.equal(perWindow, 8, "offsets 0, 1, 3, 7, 15, 31, 63, 123 minutes fit into a window");
    const boundPerUrl = WINDOWS_PER_DAY * perWindow;
    assert.equal(WINDOWS_PER_DAY, 9);
    const boundBytes = boundPerUrl * (SIZES[clouds.RESOLUTION_DEFAULT] + SIZES[clouds.RESOLUTION_CLOSE]);

    const behaviours = {
        "always fail on HEAD": () => ({ status: 503, etag: "", get: false }),
        "HEAD ok, GET always undecodable": () => ({ status: 200, etag: "\"x\"", get: false }),
        "ETag changes every window": (url, n, t) => ({ status: 200, etag: "\"w" + clouds.windowIndex(t) + "\"", get: true })
    };
    // Fail k times, then succeed, in every window (a new ETag every window).
    for (let k = 0; k <= 8; ++k) {
        behaviours["fail " + k + " times per window"] = (() => {
            const seen = {};
            return (url, n, t) => {
                const key = url + clouds.windowIndex(t);
                seen[key] = (seen[key] || 0) + 1;
                return seen[key] <= k ? { status: 500, etag: "", get: false }
                    : { status: 200, etag: "\"w" + clouds.windowIndex(t) + "\"", get: true };
            };
        })();
    }
    let worst = { head: 0, get: 0, bytes: 0 };
    for (const [name, behaviour] of Object.entries(behaviours)) {
        for (const startOffset of [0, 37 * MIN, W - MIN]) {
            for (const latency of [200, 20 * 1000]) {
                const r = simulateDay(behaviour, startOffset, latency);
                const label = name + ", start +" + startOffset / MIN + " min, latency " + latency + " ms";
                const bytes = r.get[URL2K] * SIZES[clouds.RESOLUTION_DEFAULT] + r.get[URL4K] * SIZES[clouds.RESOLUTION_CLOSE];
                for (const url of [URL2K, URL4K]) {
                    assert.ok(r.head[url] <= boundPerUrl, label + ": " + r.head[url] + " HEADs for " + url);
                    assert.ok(r.get[url] <= r.head[url], label + ": more GETs than HEADs for " + url);
                }
                assert.ok(bytes <= boundBytes, label + ": " + bytes + " bytes");
                worst = {
                    head: Math.max(worst.head, r.head[URL2K] + r.head[URL4K]),
                    get: Math.max(worst.get, r.get[URL2K] + r.get[URL4K]),
                    bytes: Math.max(worst.bytes, bytes)
                };
            }
        }
    }
    console.log("bound per URL and day: " + boundPerUrl + " HEADs, " + boundPerUrl + " GETs; both resolutions "
        + boundBytes + " bytes; worst simulated: " + JSON.stringify(worst));

    // The typical case: the map changes every window, one resolution, no failures.
    const typical = simulateDay(behaviours["ETag changes every window"], 37 * MIN, 200);
    assert.ok(typical.head[URL2K] <= WINDOWS_PER_DAY && typical.get[URL2K] <= WINDOWS_PER_DAY);
});
