// SPDX-License-Identifier: MIT
// Checks of package/contents/ui/issorbit.mjs, the request agent for the station's orbit, with fake views
// on a simulated clock: when a request is due, what counts as a success, a failure and a refusal, the
// stop after two refusals with its one warning, the views' sharing, pause and leaving, the time limit,
// the clock moved back and forward, and simulations of 30 days that count the requests in any 24 hours
// against the bounds of docs/decisions.md "ISS". The CSV answers are built here; no request leaves the
// process.
import { test } from "node:test";
import assert from "node:assert/strict";

import * as orbit from "../../package/contents/ui/issorbit.mjs";
import { parseCsv } from "../../package/contents/ui/sgp4.mjs";
import { backoffMs } from "../../package/contents/ui/clouds.mjs";

const SEC = 1000;
const MIN = 60 * SEC;
const HOUR = 60 * MIN;
const DAY = 24 * HOUR;
const WINDOW = 12 * HOUR;

// The start of a 12-hour UTC window.
const T0 = Date.UTC(2026, 11, 22, 0, 0, 0);
const OFFSET = 3 * HOUR;
const URL = "http://127.0.0.1:1/agent/NORAD/elements/gp.php?CATNR=25544&FORMAT=CSV";
const MOVED = "http://127.0.0.1:1/moved";
const EPOCH = Date.UTC(2026, 11, 21, 18, 0, 0);

const HEADER = "OBJECT_NAME,OBJECT_ID,EPOCH,MEAN_MOTION,ECCENTRICITY,INCLINATION,RA_OF_ASC_NODE,ARG_OF_PERICENTER,"
    + "MEAN_ANOMALY,EPHEMERIS_TYPE,CLASSIFICATION_TYPE,NORAD_CAT_ID,ELEMENT_SET_NO,REV_AT_EPOCH,BSTAR,MEAN_MOTION_DOT,"
    + "MEAN_MOTION_DDOT";

// CelesTrak's answer for a set of the epoch epochMs.
function csv(epochMs) {
    const epoch = new Date(epochMs).toISOString().replace("Z", "000");
    return HEADER + "\r\nISS (ZARYA),1998-067A," + epoch
        + ",15.48944864,.0006748,51.6325,43.6462,284.4745,75.5495,0,U,25544,999,59106,.14619E-3,.76E-4,0\r\n";
}

const TEXT_MESSAGE = "GP data has not updated since your last successful download.";

function newAgent(options) {
    const warnings = [];
    const agent = orbit.createAgent(Object.assign({ random: () => 0.37, warn: m => warnings.push(m) }, options || {}));
    return { agent: agent, warnings: warnings };
}

// A fake view: records what the agent asks of it.
function makeView(agent) {
    const view = {
        id: 0,
        get: null,          // { seq, url } of the GET in progress
        requestTimer: null, // { seq, ms }
        deadline: NaN,
        aborts: 0,
        shows: [],          // every argument of show()
        shown: null
    };
    view.id = agent.register({
        startGet(seq, url, ...rest) {
            assert.equal(rest.length, 0, "no headers");
            assert.equal(view.get, null, "one request at a time");
            view.get = { seq: seq, url: url };
        },
        abortGet() { view.get = null; view.aborts++; },
        show(elements) { view.shows.push(elements); view.shown = elements; },
        armRequestTimer(seq, ms) { view.requestTimer = { seq: seq, ms: ms }; },
        stopRequestTimer() { view.requestTimer = null; },
        armCheckTimer(deadline) { view.deadline = deadline; },
        changed() {}
    });
    return view;
}

function join(agent, view, now, extra) {
    agent.update(view.id, Object.assign({ url: URL, joined: true, active: true, offsetMs: OFFSET }, extra || {}), now);
}

function leave(agent, view, now) {
    agent.update(view.id, { joined: false, active: false }, now);
}

// The view's GET is answered. a: { status, text, responseUrl }, the address the requested one by default.
function answer(agent, view, a, now) {
    assert.ok(view.get, "the view has a GET in progress");
    const get = view.get;
    view.get = null;
    agent.getDone(get.seq, Object.assign({ status: 200, text: "", responseUrl: get.url }, a), now);
}

const ok = epochMs => ({ status: 200, text: csv(epochMs) });
const NO_CONNECTION = { status: 0, text: "" };

// --- Constants and the first requests -----------------------------------------------------------

test("the constants", () => {
    assert.equal(orbit.ORBIT_URL, "https://celestrak.org/NORAD/elements/gp.php?CATNR=25544&FORMAT=CSV");
    assert.equal(orbit.CHECK_INTERVAL_MIN, 720);
    assert.equal(orbit.MIN_GAP_MS, 2 * HOUR);
    assert.equal(orbit.REFUSAL_PAUSE_MS, DAY);
    assert.equal(orbit.MAX_REFUSALS, 2);
    assert.equal(orbit.REQUEST_TIMEOUT_MS, 30 * SEC);
});

test("start-up: one GET at once, then one per window at the offset, not a millisecond earlier", () => {
    const { agent, warnings } = newAgent();
    const a = makeView(agent);
    let now = T0 + 5 * HOUR;
    join(agent, a, now);
    assert.equal(a.get.url, URL);
    assert.equal(a.requestTimer.ms, 30 * SEC);
    assert.equal(agent.inFlight().url, URL);
    assert.ok(isNaN(a.deadline), "no check timer while the request is in flight");
    answer(agent, a, ok(EPOCH), now);
    assert.equal(a.requestTimer, null);
    assert.equal(agent.inFlight(), null);
    assert.deepEqual(Object.assign({}, a.shown), parseCsv(csv(EPOCH)));
    assert.ok(Object.isFrozen(a.shown));
    assert.equal(agent.lastSuccessMs(URL), now);
    for (let window = 1; window <= 4; window++) {
        assert.equal(a.deadline, T0 + window * WINDOW + OFFSET);
        agent.evaluate(a.deadline - 1);
        assert.equal(a.get, null);
        now = a.deadline;
        agent.evaluate(now);
        assert.ok(a.get);
        answer(agent, a, ok(EPOCH), now + 400);
    }
    assert.deepEqual(agent.requestLog, Array(5).fill({ method: "GET", url: URL }));
    assert.deepEqual(warnings, []);
});

test("never sooner than 2 hours after a success, when the next window's offset comes sooner", () => {
    const { agent } = newAgent();
    const a = makeView(agent);
    const now = T0 + 11 * HOUR + 30 * MIN;
    join(agent, a, now, { offsetMs: 10 * MIN });
    answer(agent, a, ok(EPOCH), now);
    assert.equal(a.deadline, now + 2 * HOUR);
    agent.evaluate(now + 2 * HOUR - 1);
    assert.equal(a.get, null);
    agent.evaluate(now + 2 * HOUR);
    answer(agent, a, ok(EPOCH), now + 2 * HOUR);
    assert.equal(a.deadline, T0 + DAY + 10 * MIN, "the following window's offset again");
});

test("the offset is a fraction of the window, drawn once for the process", () => {
    let draws = 0;
    const { agent } = newAgent({ random: () => { draws++; return 0.25; } });
    const a = makeView(agent), b = makeView(agent);
    join(agent, a, T0, { offsetMs: NaN });
    answer(agent, a, ok(EPOCH), T0);
    assert.equal(a.deadline, T0 + WINDOW + 3 * HOUR);
    agent.evaluate(a.deadline);
    answer(agent, a, ok(EPOCH), T0 + WINDOW + 3 * HOUR);
    join(agent, b, T0 + 20 * HOUR, { offsetMs: NaN, url: URL + "&other" });
    answer(agent, b, ok(EPOCH), T0 + 20 * HOUR);
    assert.equal(b.deadline, T0 + DAY + 3 * HOUR);
    assert.equal(draws, 1);
});

// --- What an answer is ----------------------------------------------------------------------------

test("the classes of an answer, in their order", () => {
    const now = T0;
    const fresh = orbit.initialState();
    const kind = (state, a) => {
        const next = orbit.answered(state, now, Object.assign({ status: 200, text: "", moved: false }, a));
        if (next.failures === state.failures + 1 && next.refusals === state.refusals && next.retryAt === now + backoffMs(next.failures))
            return "failure";
        if (next.refusals === state.refusals + 1 && next.failures === 0 && next.retryAt === now + DAY)
            return "refusal";
        if (next.failures === 0 && next.refusals === 0 && next.lastSuccessMs === now && isNaN(next.retryAt) && !next.stopped)
            return "success";
        return JSON.stringify(next);
    };
    assert.equal(kind(fresh, { text: csv(EPOCH) }), "success");
    assert.equal(kind(fresh, { status: 0 }), "failure");
    for (const status of [204, 206, 301, 304, 400, 403, 404, 429, 500, 503])
        assert.equal(kind(fresh, { status: status, text: csv(EPOCH) }), "refusal", String(status));
    for (const text of ["", TEXT_MESSAGE, "<html></html>", HEADER, csv(EPOCH).replace("25544", "25545"), csv(EPOCH).slice(0, -60), undefined])
        assert.equal(kind(fresh, { text: text }), "refusal", String(text));
    // A changed address counts whatever the status: Qt reports a redirect whose target is unreachable as 0.
    for (const status of [200, 301, 0])
        assert.equal(kind(fresh, { status: status, text: csv(EPOCH), moved: true }), "refusal", "moved, " + status);
    // The input state is not changed.
    assert.deepEqual(fresh, orbit.initialState());
});

test("the address that answered decides moved; none reported counts as unchanged", () => {
    const cases = [
        [{ status: 200, text: csv(EPOCH), responseUrl: "" }, [0, 0]],
        [{ status: 200, text: csv(EPOCH), responseUrl: undefined }, [0, 0]],
        [{ status: 200, text: csv(EPOCH), responseUrl: MOVED }, [0, 1]],
        [{ status: 301, text: "", responseUrl: MOVED }, [0, 1]],
        [{ status: 0, text: "", responseUrl: MOVED }, [0, 1]],
        [{ status: 0, text: "", responseUrl: URL }, [1, 0]],
        [{ status: 0, text: "", responseUrl: "" }, [1, 0]]
    ];
    for (const [a, expected] of cases) {
        const { agent } = newAgent();
        const v = makeView(agent);
        join(agent, v, T0);
        answer(agent, v, a, T0);
        const s = agent.state(URL);
        assert.deepEqual([s.failures, s.refusals], expected, JSON.stringify(a));
        assert.equal(v.shown !== null, expected[0] + expected[1] === 0);
    }
});

test("failures back off 1, 2, 4 … 60 minutes; a success resets them", () => {
    const { agent, warnings } = newAgent();
    const a = makeView(agent);
    let now = T0;
    join(agent, a, now);
    for (const minutes of [1, 2, 4, 8, 16, 32, 60, 60, 60]) {
        answer(agent, a, NO_CONNECTION, now);
        assert.equal(a.deadline, now + minutes * MIN);
        agent.evaluate(a.deadline - 1);
        assert.equal(a.get, null);
        now = a.deadline;
        agent.evaluate(now);
    }
    answer(agent, a, ok(EPOCH), now);
    assert.equal(agent.state(URL).failures, 0);
    now = a.deadline;
    agent.evaluate(now);
    answer(agent, a, NO_CONNECTION, now);
    assert.equal(a.deadline, now + MIN);
    assert.deepEqual(warnings, []);
});

test("a refusal pauses for 24 hours; a failure between two refusals does not separate them, a success does", () => {
    const { agent, warnings } = newAgent();
    const a = makeView(agent);
    join(agent, a, T0);
    answer(agent, a, { status: 403 }, T0);
    assert.equal(a.deadline, T0 + DAY);
    agent.evaluate(T0 + DAY - 1);
    assert.equal(a.get, null);
    // A success in between resets the count.
    let now = T0 + DAY;
    agent.evaluate(now);
    answer(agent, a, ok(EPOCH), now);
    assert.equal(agent.state(URL).refusals, 0);
    now = a.deadline;
    agent.evaluate(now);
    answer(agent, a, { status: 503 }, now);
    assert.equal(agent.state(URL).stopped, false);
    // Refusal, failure, refusal: stopped.
    now = a.deadline;
    agent.evaluate(now);
    answer(agent, a, NO_CONNECTION, now);
    assert.equal(a.deadline, now + MIN);
    assert.deepEqual(warnings, []);
    now += MIN;
    agent.evaluate(now);
    answer(agent, a, { status: 404 }, now);
    assert.equal(agent.state(URL).stopped, true);
    assert.equal(warnings.length, 1);
    assert.ok(a.shown !== null, "the elements stay held");
});

test("stopped: no deadline and no request ever, one warning for all views", () => {
    const reasons = [
        [{ status: 403 }, "403"],
        [{ status: 200, text: TEXT_MESSAGE }, "no usable orbit"],
        [{ status: 200, text: csv(EPOCH), responseUrl: MOVED }, MOVED]
    ];
    for (const [refusal, reason] of reasons) {
        const { agent, warnings } = newAgent();
        const a = makeView(agent), b = makeView(agent);
        join(agent, a, T0);
        join(agent, b, T0);
        answer(agent, a, refusal, T0);
        assert.deepEqual(warnings, []);
        agent.evaluate(T0 + DAY);
        answer(agent, a, refusal, T0 + DAY);
        assert.equal(warnings.length, 1);
        assert.ok(warnings[0].includes(URL) && warnings[0].includes(reason) && warnings[0].includes("until the process restarts"), warnings[0]);
        for (let day = 2; day < 60; day++) {
            agent.evaluate(T0 + day * DAY);
            assert.ok(isNaN(a.deadline) && isNaN(b.deadline));
        }
        // Neither a new view nor a clock moved back opens it again.
        const c = makeView(agent);
        join(agent, c, T0 - 90 * DAY);
        assert.equal(c.get, null);
        assert.equal(agent.requestLog.length, 2);
        assert.equal(warnings.length, 1);
    }
});

test("only a later epoch replaces the elements held; refusals and failures keep them", () => {
    const { agent } = newAgent();
    const a = makeView(agent);
    let now = T0;
    join(agent, a, now);
    const next = r => {
        answer(agent, a, r, now);
        now = a.deadline;
        agent.evaluate(now);
    };
    next(ok(EPOCH));
    const first = a.shown;
    for (const epoch of [EPOCH, EPOCH - 6 * HOUR]) {
        const at = now;
        next(ok(epoch));
        assert.equal(a.shown, first, "the same object");
        assert.equal(agent.lastSuccessMs(URL), at, "a success all the same");
    }
    next({ status: 503 });
    next(NO_CONNECTION);
    assert.equal(a.shown, first);
    assert.deepEqual(a.shows, [first], "one show");
    next(ok(EPOCH + 6 * HOUR));
    assert.equal(a.shows.length, 2);
    assert.equal(a.shown.epochMs, EPOCH + 6 * HOUR);
});

// --- Views -----------------------------------------------------------------------------------------

test("a pause aborts and sends nothing; the resume requests only when due", () => {
    const { agent } = newAgent();
    const a = makeView(agent);
    join(agent, a, T0);
    const seq = a.get.seq;
    agent.update(a.id, { active: false }, T0 + SEC);
    assert.equal(a.aborts, 1);
    assert.equal(a.requestTimer, null);
    assert.equal(agent.inFlight(), null);
    assert.ok(isNaN(a.deadline));
    // Late reports of the aborted request.
    agent.getDone(seq, { status: 200, text: csv(EPOCH), responseUrl: URL }, T0 + 2 * SEC);
    agent.timedOut(seq, T0 + 31 * SEC);
    assert.deepEqual(agent.state(URL), Object.assign({ url: URL, offsetMs: OFFSET }, orbit.initialState()));
    for (let t = T0; t < T0 + 3 * DAY; t += HOUR)
        agent.evaluate(t);
    assert.equal(agent.requestLog.length, 1);
    const now = T0 + 3 * DAY;
    agent.update(a.id, { active: true }, now);
    assert.equal(agent.requestLog.length, 2);
    answer(agent, a, ok(EPOCH), now);
    // Paused and resumed before the next request is due: none; after it: one.
    agent.update(a.id, { active: false }, now + HOUR);
    agent.update(a.id, { active: true }, now + 2 * HOUR);
    assert.equal(a.get, null);
    agent.update(a.id, { active: false }, now + 3 * HOUR);
    agent.update(a.id, { active: true }, now + 5 * DAY);
    assert.ok(a.get);
    assert.equal(agent.requestLog.length, 3);
});

test("two views share one request; a later view is shown what is held", () => {
    const { agent } = newAgent();
    const a = makeView(agent), b = makeView(agent), c = makeView(agent);
    join(agent, a, T0);
    join(agent, b, T0);
    assert.equal(b.get, null);
    answer(agent, a, ok(EPOCH), T0);
    assert.equal(a.shown, b.shown);
    assert.equal(a.deadline, b.deadline);
    join(agent, c, T0 + HOUR);
    assert.equal(c.shown, a.shown);
    assert.equal(agent.requestLog.length, 1);
    // A paused view is shown new elements too; its view commits them on the resume.
    agent.update(b.id, { active: false }, T0 + 2 * HOUR);
    agent.evaluate(a.deadline);
    answer(agent, a, ok(EPOCH + DAY), T0 + WINDOW + OFFSET);
    assert.equal(b.shown, a.shown);
    assert.equal(b.shown.epochMs, EPOCH + DAY);
});

test("the owner pausing, leaving or destroyed hands its request to another active view", () => {
    const ways = {
        paused: (agent, a) => agent.update(a.id, { active: false }, T0 + SEC),
        left: (agent, a) => leave(agent, a, T0 + SEC),
        destroyed: (agent, a) => agent.unregister(a.id, T0 + SEC)
    };
    for (const [name, way] of Object.entries(ways)) {
        const { agent } = newAgent();
        const a = makeView(agent), b = makeView(agent);
        join(agent, a, T0);
        join(agent, b, T0);
        const seq = a.get.seq;
        way(agent, a);
        assert.ok(b.get, name);
        assert.notEqual(b.get.seq, seq);
        agent.getDone(seq, { status: 403, text: "", responseUrl: URL }, T0 + 2 * SEC);
        assert.equal(agent.state(URL).refusals, 0, "the late answer is ignored");
        answer(agent, b, ok(EPOCH), T0 + 2 * SEC);
        assert.equal(b.shown.epochMs, EPOCH);
        assert.equal(agent.state(URL).failures, 0);
        assert.equal(agent.requestLog.length, 2);
    }
});

test("leaving releases the view's elements; returning adds no request, however often", () => {
    const { agent } = newAgent();
    const a = makeView(agent);
    join(agent, a, T0);
    answer(agent, a, ok(EPOCH), T0);
    const held = a.shown;
    for (let k = 1; k <= 30; k++) {
        leave(agent, a, T0 + k * 2 * MIN);
        assert.equal(a.shown, null);
        assert.ok(isNaN(a.deadline));
        join(agent, a, T0 + k * 2 * MIN + MIN);
        assert.equal(a.shown, held);
        assert.equal(a.get, null);
    }
    assert.equal(agent.requestLog.length, 1);
    // The same after a failure and after a refusal: the pause goes on.
    for (const [refusal, pause] of [[NO_CONNECTION, MIN], [{ status: 403 }, DAY]]) {
        const other = newAgent().agent;
        const b = makeView(other);
        join(other, b, T0);
        answer(other, b, refusal, T0);
        leave(other, b, T0 + SEC);
        join(other, b, T0 + 2 * SEC);
        assert.equal(b.get, null);
        assert.equal(b.deadline, T0 + pause);
    }
});

test("the time limit is a failure; a stale one is ignored; a view may shorten it", () => {
    const { agent, warnings } = newAgent();
    const a = makeView(agent);
    join(agent, a, T0, { timeoutMs: 5000 });
    assert.equal(a.requestTimer.ms, 5000);
    const seq = a.requestTimer.seq;
    agent.timedOut(seq, T0 + 5000);
    assert.equal(a.aborts, 1);
    assert.equal(agent.state(URL).failures, 1);
    assert.equal(a.deadline, T0 + 5000 + MIN);
    agent.evaluate(a.deadline);
    agent.timedOut(seq, T0 + 2 * MIN);
    assert.equal(agent.state(URL).failures, 1);
    assert.ok(a.get);
    assert.deepEqual(warnings, []);
});

// --- The clock ------------------------------------------------------------------------------------

// Drives the view's requests with one kind of answer until count more have been sent; returns the
// instants they were sent.
function drive(agent, view, from, count, a) {
    const sent = [];
    let now = from;
    while (sent.length < count) {
        if (!view.get) {
            assert.ok(isFinite(view.deadline), "a next request is planned");
            now = Math.max(now, view.deadline);
            agent.evaluate(now);
            continue;
        }
        sent.push(now);
        answer(agent, view, a, now);
    }
    return sent;
}

test("the clock moved back: the pause is kept, the next request comes, the rhythm goes on", () => {
    const answers = {
        success: [ok(EPOCH), 2 * HOUR],
        failure: [NO_CONNECTION, MIN],
        refusal: [{ status: 503 }, DAY]
    };
    for (const [name, [a, pause]] of Object.entries(answers)) {
        for (const back of [SEC, 3 * HOUR, 90 * DAY]) {
            for (const offset of [0, OFFSET, WINDOW - 1]) {
                const label = name + ", back by " + back + " ms, offset " + offset;
                const { agent } = newAgent();
                const v = makeView(agent);
                const at = T0 + 5 * HOUR;
                join(agent, v, at, { offsetMs: offset });
                answer(agent, v, a, at);
                const moved = at + 10 * SEC - back;
                agent.evaluate(moved);
                assert.equal(v.get, null, label);
                // What is left of the pause: all of it when the clock went back behind the answer.
                const left = pause - Math.max(0, moved - at);
                const sent = drive(agent, v, moved, 3, ok(EPOCH));
                assert.ok(sent[0] >= moved + left, label + ": sent after " + (sent[0] - moved) + " ms");
                assert.ok(sent[0] <= moved + DAY, label + ": sent after " + (sent[0] - moved) + " ms");
                for (let i = 1; i < sent.length; i++) {
                    assert.ok(sent[i] - sent[i - 1] >= 2 * HOUR, label);
                    assert.ok(sent[i] - sent[i - 1] <= DAY, label);
                    assert.ok((sent[i] - T0 - offset) % WINDOW === 0 || sent[i] - sent[i - 1] === 2 * HOUR, label);
                }
            }
        }
    }
});

test("the clock moved forward by a year: one request", () => {
    const { agent } = newAgent();
    const a = makeView(agent);
    join(agent, a, T0);
    answer(agent, a, ok(EPOCH), T0);
    const now = T0 + 365 * DAY;
    agent.evaluate(now);
    answer(agent, a, ok(EPOCH), now);
    agent.evaluate(now + SEC);
    assert.equal(a.get, null);
    assert.equal(agent.requestLog.length, 2);
    assert.ok(a.deadline >= now + 2 * HOUR && a.deadline <= now + DAY);
});

test("no clock is read: Date.now and argument-less Date throw while the agent runs", () => {
    const text = csv(EPOCH);
    const RealDate = globalThis.Date;
    const realNow = RealDate.now;
    class ClocklessDate extends RealDate {
        constructor(...args) {
            if (args.length === 0)
                throw new Error("the clock was read (new Date())");
            super(...args);
        }
        static now() {
            throw new Error("the clock was read (Date.now())");
        }
    }
    try {
        globalThis.Date = ClocklessDate;
        RealDate.now = ClocklessDate.now;
        const { agent } = newAgent();
        const a = makeView(agent);
        join(agent, a, T0);
        answer(agent, a, { status: 200, text: text }, T0);
        agent.evaluate(T0 + DAY);
        agent.timedOut(a.get.seq, T0 + DAY + 30 * SEC);
        agent.evaluate(T0 - DAY);
        agent.evaluate(T0 + 2 * DAY);
        answer(agent, a, { status: 403 }, T0 + 2 * DAY);
        leave(agent, a, T0 + 3 * DAY);
        agent.unregister(a.id, T0 + 3 * DAY);
    } finally {
        globalThis.Date = RealDate;
        RealDate.now = realNow;
    }
});

// --- Requests in 24 hours ------------------------------------------------------------------------

// Simulates one process for days days from the instant start with views views. server(k, now) answers
// the k-th request ({ status, text, responseUrl }); a request takes latency ms. active(now), when given,
// tells whether the views are not paused, looked at every ten minutes. Returns every request as
// { sent, done, kind }, kind "success", "failure" or "refusal" from the agent's state.
function simulate({ server, start, offset, latency, views = 1, days = 30, active = null }) {
    const { agent, warnings } = newAgent();
    const all = [];
    const end = start + days * DAY;
    const requests = [];
    let now = start, running = !active || active(now);
    for (let i = 0; i < views; i++) {
        all.push(makeView(agent));
        join(agent, all[i], now, { offsetMs: offset, active: running });
    }
    while (now < end) {
        const owner = all.find(v => v.get);
        if (owner) {
            const sent = now;
            now += latency;
            const before = agent.state(URL);
            answer(agent, owner, server(requests.length, now), now);
            const after = agent.state(URL);
            requests.push({
                sent: sent, done: now,
                kind: after.failures > before.failures ? "failure" : after.refusals > before.refusals ? "refusal" : "success"
            });
            continue;
        }
        const next = Math.min(...all.map(v => isNaN(v.deadline) ? Infinity : v.deadline), active ? now + 10 * MIN : Infinity);
        if (!(next < end))
            break;
        now = next;
        if (active && active(now) !== running) {
            running = !running;
            for (const v of all)
                agent.update(v.id, { active: running }, now);
        } else {
            agent.evaluate(now);
        }
    }
    assert.equal(agent.requestLog.length, requests.length + all.reduce((n, v) => n + v.aborts, 0));
    return { requests: requests, warnings: warnings, state: agent.state(URL) };
}

// The most requests of the list within any 24 hours, both ends included.
function mostInADay(requests) {
    let most = 0;
    for (let i = 0, j = 0; j < requests.length; j++) {
        while (requests[j].sent - requests[i].sent > DAY)
            i++;
        most = Math.max(most, j - i + 1);
    }
    return most;
}

const reached = requests => requests.filter(r => r.kind !== "failure");

// Every gap: at least 2 hours after a success, a day after a refusal, the backoff after a failure.
function checkGaps(requests, label) {
    let failures = 0;
    for (let i = 0; i + 1 < requests.length; i++) {
        failures = requests[i].kind === "failure" ? failures + 1 : 0;
        const least = { success: 2 * HOUR, refusal: DAY, failure: backoffMs(failures) }[requests[i].kind];
        assert.ok(requests[i + 1].sent - requests[i].done >= least, label + ": request " + (i + 1) + " after a " + requests[i].kind);
    }
}

// Runs a server's behaviour over every offset, start, latency and number of views; server is made anew
// for each run by makeServer(). check(result, label, offset, latency) follows each run. Two views make the requests of one.
function overAll(makeServer, check) {
    for (const offset of [0, 1, 3 * HOUR, 6 * HOUR, WINDOW - 1])
        for (const inWindow of [0, 5 * HOUR, 11.9 * HOUR])
            for (const latency of [120, 20 * SEC]) {
                const label = "offset " + offset + ", start " + inWindow / HOUR + " h, latency " + latency;
                const run = views => simulate({ server: makeServer(), start: T0 + inWindow, offset: offset, latency: latency, views: views });
                const one = run(1), two = run(2);
                assert.deepEqual(two.requests, one.requests, label + ": two views as many as one");
                assert.deepEqual(two.warnings, one.warnings);
                checkGaps(one.requests, label);
                check(one, label, offset, latency);
            }
}

test("30 days of new and of unchanged elements: at most 3 requests in any 24 hours, 2 hours apart", t => {
    for (const [name, makeServer] of [["always new", () => (k, now) => ok(now - HOUR)], ["never new", () => () => ok(EPOCH)]]) {
        let most = 0, gap = Infinity;
        overAll(makeServer, (r, label, offset, latency) => {
            assert.ok(r.requests.every(q => q.kind === "success"));
            // One a window. An answer that arrives just after its window's end counts for the next
            // window, so an offset closer to the end than the latency gives one every other window.
            const windows = offset + latency < WINDOW ? 1 : 2;
            assert.ok(r.requests.length >= 60 / windows - 1, label + ": the rhythm goes on, " + r.requests.length);
            assert.ok(mostInADay(r.requests) <= 3, label);
            assert.deepEqual(r.warnings, []);
            most = Math.max(most, mostInADay(r.requests));
            for (let i = 1; i < r.requests.length; i++)
                gap = Math.min(gap, r.requests[i].sent - r.requests[i - 1].done);
        });
        t.diagnostic(name + ": most requests in any 24 hours " + most + ", smallest gap " + gap / MIN + " min");
    }
});

test("30 days of refusals: two requests in all, a day apart, one warning", t => {
    const refusals = {
        "403": { status: 403 },
        "404": { status: 404 },
        "503": { status: 503 },
        "a text message": { status: 200, text: TEXT_MESSAGE },
        "a changed address": { status: 200, text: csv(EPOCH), responseUrl: MOVED },
        "a changed address out of reach": { status: 0, text: "", responseUrl: MOVED }
    };
    for (const [name, a] of Object.entries(refusals)) {
        let gap = Infinity;
        overAll(() => () => a, (r, label) => {
            assert.equal(r.requests.length, 2, name + ", " + label);
            assert.equal(r.warnings.length, 1);
            assert.equal(r.state.stopped, true);
            gap = Math.min(gap, r.requests[1].sent - r.requests[0].done);
        });
        t.diagnostic(name + ": 2 requests, " + gap / HOUR + " h apart");
    }
});

test("30 days without a connection: at most 29 attempts in any 24 hours", t => {
    let most = 0;
    overAll(() => () => NO_CONNECTION, (r, label) => {
        assert.ok(mostInADay(r.requests) <= 29, label + ": " + mostInADay(r.requests));
        assert.equal(reached(r.requests).length, 0);
        assert.deepEqual(r.warnings, []);
        most = Math.max(most, mostInADay(r.requests));
    });
    t.diagnostic("no connection: most attempts in any 24 hours " + most);
});

test("30 days with three failures before each success: at most 12 attempts in any 24 hours", t => {
    let most = 0;
    overAll(() => k => k % 4 === 3 ? ok(EPOCH) : NO_CONNECTION, (r, label) => {
        assert.ok(mostInADay(r.requests) <= 12, label + ": " + mostInADay(r.requests));
        assert.ok(mostInADay(reached(r.requests)) <= 3, label);
        most = Math.max(most, mostInADay(r.requests));
    });
    t.diagnostic("three failures before each success: most attempts in any 24 hours " + most);
});

// A connection lost and back around successes. A success resets the backoff, so its quick first retries
// come again and the attempts of a day may exceed those of a day without any connection; the requests
// that reach the server stay at 3, and every gap keeps its rule.
test("30 days of a connection lost and back: at most 3 answered requests in any 24 hours", t => {
    let most = 0, mostAnswered = 0;
    const check = (r, label) => {
        assert.ok(mostInADay(reached(r.requests)) <= 3, label);
        mostAnswered = Math.max(mostAnswered, mostInADay(reached(r.requests)));
        most = Math.max(most, mostInADay(r.requests));
    };
    // k failures, a success, l failures, a success …, then no connection for the rest.
    for (const k of [0, 2, 5, 7, 10])
        for (const l of [0, 2, 5, 7, 10])
            for (const repeats of [1, 2, Infinity])
                overAll(() => i => {
                    const cycle = k + l + 2, at = i % cycle;
                    return i < repeats * cycle && (at === k || at === cycle - 1) ? ok(EPOCH) : NO_CONNECTION;
                }, check);
    // Two failures, a success, then no connection.
    overAll(() => i => i === 2 ? ok(EPOCH) : NO_CONNECTION, check);
    // Drawn mixes (a multiplicative congruential generator, so that a failing run can be repeated).
    for (let seed = 1; seed <= 20; seed++)
        overAll(() => {
            let x = seed * 7919;
            return () => {
                x = x * 48271 % 2147483647;
                return x / 2147483647 < seed / 21 ? ok(EPOCH) : NO_CONNECTION;
            };
        }, check);
    t.diagnostic("mixed: most answered requests in any 24 hours " + mostAnswered + ", most attempts " + most);
});

test("paused: no request for 30 days; paused by night: at most one request on each resume", () => {
    const asleep = simulate({ server: () => ok(EPOCH), start: T0, offset: OFFSET, latency: 120, active: () => false });
    assert.equal(asleep.requests.length, 0);
    for (const offset of [0, OFFSET, WINDOW - 1]) {
        const isActive = now => now % DAY >= 8 * HOUR;
        const r = simulate({ server: () => ok(EPOCH), start: T0, offset: offset, latency: 120, active: isActive, views: 2 });
        assert.ok(r.requests.every(q => isActive(q.sent)), "none while paused");
        for (let d = T0; d < T0 + 30 * DAY; d += DAY)
            assert.ok(r.requests.filter(q => q.sent >= d + 8 * HOUR && q.sent < d + 9 * HOUR).length <= 1, "the resume");
        assert.ok(mostInADay(r.requests) <= 3);
        checkGaps(r.requests, "paused by night, offset " + offset);
    }
});
