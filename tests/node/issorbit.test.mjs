// SPDX-License-Identifier: MIT
// Checks of package/contents/ui/issorbit.mjs, the request agent for the station's orbit, with fake views
// on a simulated clock: when a request is due, what counts as a success, a failure and a refusal, the
// stop after two refusals with its one warning, the views' sharing, pause and leaving, the time limit,
// the record of a URL's state, the processes that start from one and those that share one, the clock moved
// back and forward, the look at the record before a corrected instant is saved,
// and simulations of 30 days, in one process and with restarts on one record, that count the requests
// in any 24 hours against the bounds of docs/decisions.md "ISS". The CSV answers and the stored text are
// kept here; no request leaves the process and no file is written.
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

// A fake view: records what the agent asks of it. store, when given, is the view's { load, save } (makeStore).
function makeView(agent, store) {
    const view = {
        id: 0,
        get: null,          // { seq, url } of the GET in progress
        requestTimer: null, // { seq, ms }
        deadline: NaN,
        aborts: 0,
        shows: [],          // every argument of show()
        shown: null
    };
    view.id = agent.register(Object.assign({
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
    }, store ? { load: store.load, save: store.save } : {}));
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
    assert.equal(orbit.STOP_PAUSE_MS, 7 * DAY);
    assert.equal(orbit.RECORD_VERSION, 1);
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
        [{ status: 403 }, "HTTP status 403"],
        [{ status: 200, text: TEXT_MESSAGE }, "the answer holds no usable orbit"],
        [{ status: 200, text: csv(EPOCH), responseUrl: MOVED }, "the address changed to " + MOVED]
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
        assert.equal(warnings[0], "IssOrbit: no further request to " + URL
            + " from this process; one started later asks again 7 days from now at the earliest: " + reason);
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

// --- The record ------------------------------------------------------------------------------------

const NOW = T0 + 9 * HOUR;
const NINE = ["argp", "bstar", "catalog", "ecc", "epochMs", "incl", "ma", "n", "raan"];

// An element set of the epoch epochMs; changes replace fields.
function elementsOf(epochMs, changes) {
    return Object.assign({
        catalog: 25544, epochMs: epochMs, bstar: 0.00014619, incl: 51.6325, raan: 43.6462, ecc: 0.0006748,
        argp: 284.4745, ma: 75.5495, n: 15.48944864
    }, changes || {});
}

// A record as text: a success an hour ago, with a set of 7 hours; changes replace fields, undefined leaves one out.
function recordText(changes) {
    return JSON.stringify(Object.assign(
        { v: 1, url: URL, ok: NOW - HOUR, refusals: 0, refused: null, elements: elementsOf(NOW - 7 * HOUR) }, changes || {}));
}

const REFUSED = { ok: null, elements: null, refusals: 1, refused: NOW - HOUR };
const NO_ELEMENTS = { ok: null, elements: null };

// Texts that count as nothing stored, by name.
function invalidTexts() {
    const texts = {
        "undefined": undefined, "null": null, "a number": 5, "an object": JSON.parse(recordText()), "an empty text": "",
        "cut JSON": recordText().slice(0, -5), "the text null": "null", "an empty array": "[]", "an empty object": "{}",
        "a number as text": "1", "4097 characters": recordText().padEnd(4097), "no JSON": "ok=5",
        "a later version": recordText({ v: 2 }), "another address": recordText({ url: URL + "&x" })
    };
    const add = (name, changes) => { texts[name] = recordText(changes); };
    // Each field missing or of another type. null is a value of ok, refused and elements, which their
    // partners contradict here.
    const others = { v: ["1", true, [1], {}, null, 0, 1.5, -1], url: [5, true, [URL], {}, null, ""],
        ok: ["5", true, [5], {}, null, -1], refusals: ["0", true, [0], {}, null, -1, 0.5, 1],
        refused: ["5", true, [5], {}, null, -1], elements: ["x", 5, true, [], {}, null] };
    for (const field of Object.keys(others)) {
        const base = field === "refused" ? REFUSED : {};
        add("no " + field, Object.assign({}, base, { [field]: undefined }));
        for (const value of others[field])
            add(field + " " + JSON.stringify(value), Object.assign({}, base, { [field]: value }));
    }
    for (const field of NINE)
        for (const value of [undefined, "15", true, [15], {}, null])
            add("elements." + field + " " + JSON.stringify(value), { elements: elementsOf(EPOCH, { [field]: value }) });
    for (const changes of [{ catalog: 49044 }, { n: 15 }, { n: 16.5 }, { incl: 51 }, { incl: 52.5 }, { ecc: 0.02 }, { ecc: -1e-4 }])
        add("elements " + JSON.stringify(changes), { elements: elementsOf(EPOCH, changes) });
    // Too large for a number: JSON.parse gives Infinity.
    const huge = (text, field) => {
        const changed = text.replace(new RegExp("\"" + field + "\":[^,}]+"), "\"" + field + "\":1e999");
        assert.notEqual(changed, text);
        return changed;
    };
    for (const field of ["v", "ok", "refusals"].concat(NINE))
        texts[field + " 1e999"] = huge(recordText(), field);
    texts["refused 1e999"] = huge(recordText(REFUSED), "refused");
    // The pairs broken in both directions, and neither answer.
    add("ok without elements", { elements: null });
    add("elements without ok", { ok: null });
    add("ok without elements, with a refusal", { elements: null, refusals: 1, refused: NOW });
    add("elements without ok, with a refusal", { ok: null, refusals: 1, refused: NOW });
    add("a count without its refusal", { refusals: 1 });
    add("a refusal without its count", { refused: NOW });
    add("neither a success nor a refusal", NO_ELEMENTS);
    return texts;
}

test("the record gives back every number of the state it was made from", () => {
    const success = orbit.answered(orbit.initialState(), NOW + 0.25, { status: 200, text: csv(EPOCH), moved: false });
    const refusal = orbit.answered(orbit.initialState(), NOW, { status: 403, text: "", moved: false });
    const both = orbit.answered(success, NOW + DAY, { status: 403, text: "", moved: false });
    const negative = Object.assign({}, success, { elements: elementsOf(EPOCH + 957.28, { bstar: -1.2345e-5, raan: -43.6, argp: -0.1, ma: -359.9999, ecc: 0 }) });
    const states = { "a success": success, "a refusal without a set": refusal, "a refusal with a set": both, "negative values": negative };
    for (const [name, state] of Object.entries(states)) {
        const text = orbit.recordOf(URL, state);
        assert.ok(!/[\r\n]/.test(text), "one line");
        const back = orbit.stateOfRecord(text, URL);
        assert.deepEqual(back, state, name);
        if (state.elements !== null) {
            assert.ok(Object.isFrozen(back.elements));
            assert.deepEqual(Object.keys(back.elements).sort(), NINE);
        }
    }
    // A second refusal comes back as its pause of 7 days, and failures do not come back.
    const second = orbit.answered(both, NOW + 2 * DAY, { status: 403, text: "", moved: false });
    assert.equal(second.stopped, true);
    assert.deepEqual(orbit.stateOfRecord(orbit.recordOf(URL, second), URL),
        Object.assign({}, second, { stopped: false, retryAt: NOW + 9 * DAY }));
    const failed = orbit.answered(success, NOW + HOUR, { status: 0, text: "", moved: false });
    assert.equal(failed.failures, 1);
    assert.deepEqual(orbit.stateOfRecord(orbit.recordOf(URL, failed), URL), success);
});

test("the record's format, and what it leaves out", () => {
    const state = orbit.answered(orbit.initialState(), NOW, { status: 200, text: csv(EPOCH), moved: false });
    assert.deepEqual(JSON.parse(orbit.recordOf(URL, state)),
        { v: 1, url: URL, ok: NOW, refusals: 0, refused: null, elements: elementsOf(EPOCH) });
    // Fields nobody asked for are dropped; a count above the stop is the stop.
    const extra = orbit.stateOfRecord(recordText({ more: 1, elements: elementsOf(EPOCH, { name: "ISS" }) }), URL);
    assert.deepEqual(Object.keys(extra).sort(), Object.keys(orbit.initialState()).sort());
    assert.deepEqual(Object.keys(extra.elements).sort(), NINE);
    const often = orbit.stateOfRecord(recordText({ refusals: 5, refused: NOW }), URL);
    assert.deepEqual([often.refusals, often.retryAt, often.stopped], [2, NOW + 7 * DAY, false]);
    // Instants from 0 on, ahead of any clock too.
    for (const instant of [0, 0.5, 8.64e15]) {
        assert.equal(orbit.stateOfRecord(recordText({ ok: instant }), URL).lastSuccessMs, instant);
        assert.equal(orbit.stateOfRecord(recordText(Object.assign({}, REFUSED, { refused: instant })), URL).refusedMs, instant);
    }
    assert.notEqual(orbit.stateOfRecord(recordText().padEnd(4096), URL), null, "4096 characters");
});

test("a text that is not a whole valid record is nothing", () => {
    assert.notEqual(orbit.stateOfRecord(recordText(), URL), null);
    assert.notEqual(orbit.stateOfRecord(recordText(REFUSED), URL), null);
    for (const [name, text] of Object.entries(invalidTexts()))
        assert.equal(orbit.stateOfRecord(text, URL), null, name);
});

test("a set dropped for its age takes its success out of the record, not out of the state", () => {
    const state = Object.assign(orbit.stateOfRecord(recordText({ ok: NOW - 3 * DAY }), URL), { elements: null });
    const refused = orbit.answered(state, NOW, { status: 403, text: "", moved: false });
    assert.equal(refused.lastSuccessMs, NOW - 3 * DAY);
    const back = orbit.stateOfRecord(orbit.recordOf(URL, refused), URL);
    assert.deepEqual([back.elements, back.lastSuccessMs, back.refusals, back.refusedMs, back.retryAt], [null, NaN, 1, NOW, NOW + DAY]);
});

test("a look at the record: only a later answer is news, and the later epoch stays", () => {
    const own = orbit.stateOfRecord(recordText(), URL);
    const recorded = changes => orbit.stateOfRecord(recordText(changes), URL);
    assert.equal(orbit.newerState(own, null), own);
    assert.equal(orbit.newerState(own, recorded()), own, "the same answer");
    assert.equal(orbit.newerState(own, recorded({ ok: NOW - 2 * HOUR, elements: elementsOf(NOW) })), own, "an earlier one");
    assert.equal(orbit.newerState(own, recorded(Object.assign({}, REFUSED, { refused: NOW - 2 * HOUR }))), own, "an earlier refusal");
    const newer = recorded({ ok: NOW, elements: elementsOf(NOW - 2 * HOUR) });
    assert.deepEqual(orbit.newerState(own, newer), newer);
    assert.deepEqual(orbit.newerState(orbit.initialState(), newer), newer);
    // The own set at an equal and at a later epoch: the same object, so that nothing is shown again.
    for (const epoch of [own.elements.epochMs, own.elements.epochMs - HOUR]) {
        const taken = orbit.newerState(own, recorded({ ok: NOW, elements: elementsOf(epoch) }));
        assert.equal(taken.elements, own.elements);
        assert.equal(taken.lastSuccessMs, NOW);
    }
    // Failures of this process are over when another one was answered.
    const failing = orbit.answered(own, NOW - MIN, { status: 0, text: "", moved: false });
    assert.deepEqual(orbit.newerState(failing, newer), newer);
    // A refusal known only from the record, over a success of this process.
    const refused = orbit.newerState(own, recorded(Object.assign({}, REFUSED, { refused: NOW })));
    assert.equal(refused.elements, own.elements);
    assert.deepEqual([refused.lastSuccessMs, refused.refusals, refused.refusedMs, refused.retryAt], [NOW - HOUR, 1, NOW, NOW + DAY]);
    const again = orbit.answered(refused, NOW + DAY, { status: 403, text: "", moved: false });
    const back = orbit.stateOfRecord(orbit.recordOf(URL, again), URL);
    assert.deepEqual([back.lastSuccessMs, back.refusals, back.refusedMs], [NOW - HOUR, 2, NOW + DAY]);
    assert.deepEqual(back.elements, own.elements);
    // The later success of the two, whichever process had it.
    const older = recorded({ ok: NOW - 5 * HOUR, refusals: 1, refused: NOW });
    assert.equal(orbit.newerState(own, older).lastSuccessMs, NOW - HOUR);
});

test("the clock moved back: the last refusal and its pause, a stop's with 7 days", () => {
    for (const [refusals, pause] of [[1, DAY], [2, 7 * DAY]]) {
        const state = orbit.stateOfRecord(recordText({ refusals: refusals, refused: NOW - HOUR }), URL);
        assert.equal(state.retryAt, NOW - HOUR + pause);
        assert.equal(orbit.clockChecked(state, NOW - HOUR), state, "nothing ahead: the same object");
        const back = orbit.clockChecked(state, NOW - 3 * HOUR);
        assert.deepEqual([back.refusedMs, back.retryAt, back.lastSuccessMs], [NOW - 3 * HOUR, NOW - 3 * HOUR + pause, NOW - 3 * HOUR]);
    }
    // A success clears the last refusal, a failure keeps it.
    const refused = orbit.stateOfRecord(recordText(REFUSED), URL);
    assert.equal(orbit.answered(refused, NOW, { status: 0, text: "", moved: false }).refusedMs, NOW - HOUR);
    assert.equal(orbit.answered(refused, NOW, { status: 200, text: csv(EPOCH), moved: false }).refusedMs, NaN);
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

// --- The record in the agent -------------------------------------------------------------------------

// One stored text as the views' load and save: loads counts the looks, saves lists the texts written.
// Every text handed out must be a record that is read again.
function makeStore(text) {
    const store = {
        text: text === undefined ? "" : text,
        loads: 0,
        saves: [],
        load(url) {
            assert.equal(url, URL);
            store.loads++;
            return store.text;
        },
        save(url, saved) {
            assert.equal(url, URL);
            assert.notEqual(orbit.stateOfRecord(saved, url), null, "a valid record: " + saved);
            store.text = saved;
            store.saves.push(JSON.parse(saved));
        }
    };
    return store;
}

const AT_6H = { offsetMs: NaN };    // the process's own offset, with random 0.5

// A process started at now on a store: { agent, warnings, view }.
function startOn(store, now, extra) {
    const { agent, warnings } = newAgent({ random: () => 0.5 });
    const view = makeView(agent, store);
    join(agent, view, now, extra || AT_6H);
    return { agent: agent, warnings: warnings, view: view };
}

// The rows of docs/iss-data.md "The record", read at NOW, 9 hours into a window, with the offset 6 hours:
// [name, stored text, requests, shown, hours to the next request, saved at the start].
const own = changes => recordText(Object.assign({ elements: elementsOf(NOW - 7 * HOUR) }, changes));
const oldSet = elementsOf(NOW - 15 * DAY);
const STARTS = [
    ["nothing stored", "", 1, false, NaN, null],
    ["1 h after a success", own({}), 0, true, 9, null],
    ["same window, 5 h after a success", own({ ok: NOW - 5 * HOUR }), 0, true, 9, null],
    ["a success 10 h ago, in the window before", own({ ok: NOW - 10 * HOUR }), 1, true, NaN, null],
    ["3 days after a success", own({ ok: NOW - 3 * DAY }), 1, true, NaN, null],
    ["23 h after a first refusal, no set", own(Object.assign({}, REFUSED, { refused: NOW - 23 * HOUR })), 0, false, 1, null],
    ["23 h after a first refusal, a set held", own({ ok: NOW - 2 * DAY, refusals: 1, refused: NOW - 23 * HOUR }), 0, true, 1, null],
    ["25 h after a first refusal", own({ ok: NOW - 2 * DAY, refusals: 1, refused: NOW - 25 * HOUR }), 1, true, NaN, null],
    ["6 days after the second refusal", own({ ok: NOW - 9 * DAY, refusals: 2, refused: NOW - 6 * DAY }), 0, true, 24, null],
    ["7 days after the second refusal", own({ ok: NOW - 9 * DAY, refusals: 2, refused: NOW - 7 * DAY }), 1, true, NaN, null],
    ["a set of 15 days, success 1 h ago", own({ elements: oldSet }), 0, true, 9, null],
    ["a set of 15 days ahead, success 1 h ago", own({ elements: elementsOf(NOW + 15 * DAY) }), 0, true, 9, null],
    ["a set of 14 days, a request due", own({ ok: NOW - 3 * DAY, elements: elementsOf(NOW - 14 * DAY) }), 1, true, NaN, null],
    ["a set of 15 days, a request due", own({ ok: NOW - 3 * DAY, elements: oldSet }), 1, false, NaN, null],
    ["a set of 15 days ahead, a request due", own({ ok: NOW - 3 * DAY, elements: elementsOf(NOW + 15 * DAY) }), 1, false, NaN, null],
    ["another address", own({ url: URL + "&x" }), 1, false, NaN, null],
    ["a later version", own({ v: 2 }), 1, false, NaN, null],
    ["a success 10 years ahead", own({ ok: NOW + 3652 * DAY }), 0, true, 9, { ok: NOW }],
    ["a refusal 10 years ahead", own(Object.assign({}, REFUSED, { refused: NOW + 3652 * DAY })), 0, false, 24, { refused: NOW }],
    ["a second refusal 10 years ahead", own({ ok: NOW - DAY, refusals: 2, refused: NOW + 3652 * DAY }), 0, true, 168, { refused: NOW }]
];

test("a restart on a record: requests, the station, the next request, what is saved", () => {
    for (const [name, text, requests, shown, hours, corrected] of STARTS) {
        const store = makeStore(text);
        const { agent, warnings, view } = startOn(store, NOW);
        assert.equal(agent.requestLog.length, requests, name);
        assert.equal(view.get !== null, requests === 1, name);
        assert.equal(view.shown !== null, shown, name);
        assert.equal(view.shows.length, shown ? 1 : 0, name + ": shown once, in the step of the start");
        assert.equal((view.deadline - NOW) / HOUR, hours, name);
        assert.equal(store.loads, 1, name + ": one look");
        assert.deepEqual(store.saves, corrected ? [Object.assign(JSON.parse(text), corrected)] : [], name);
        assert.deepEqual(warnings, []);
        if (corrected) {
            // Not again by this process; the next one reads an instant that no longer moves.
            agent.evaluate(NOW + MIN);
            assert.equal(store.saves.length, 1, name);
            const next = startOn(store, NOW + 20 * MIN);
            assert.equal(next.view.deadline, view.deadline, name);
            assert.equal(store.saves.length, 1, name);
        }
        if (requests === 0)
            continue;
        // Answered with a set: the record is this success alone.
        const now = NOW + SEC;
        answer(agent, view, ok(NOW), now);
        assert.deepEqual(store.saves, [{ v: 1, url: URL, ok: now, refusals: 0, refused: null, elements: elementsOf(NOW) }], name);
        // Answered with 403: the refusal is added to what is held.
        const refusing = makeStore(text);
        const other = startOn(refusing, NOW);
        answer(other.agent, other.view, { status: 403 }, now);
        const before = orbit.stateOfRecord(text, URL) || orbit.initialState();
        assert.deepEqual(refusing.saves, [{
            v: 1, url: URL, ok: shown ? before.lastSuccessMs : null, refusals: before.refusals + 1, refused: now,
            elements: shown ? Object.assign({}, before.elements) : null
        }], name);
    }
});

test("a damaged record, a later version or another address: one request, then the own format", () => {
    for (const [name, text] of Object.entries(invalidTexts())) {
        const store = makeStore(text);
        const { agent, view } = startOn(store, NOW);
        assert.equal(agent.requestLog.length, 1, name);
        assert.deepEqual(view.shows, [], name);
        assert.deepEqual(store.saves, [], name);
        answer(agent, view, ok(EPOCH), NOW + SEC);
        assert.equal(store.saves.length, 1, name);
        assert.equal(store.saves[0].v, 1);
        assert.equal(store.saves[0].url, URL);
        assert.equal(startOn(store, NOW + MIN).view.get, null, name + ": the next start asks nothing");
    }
});

test("an old set dropped for a due request: the refusal is kept, and failures go on backing off", () => {
    const old = own({ ok: NOW - 3 * DAY, elements: oldSet });
    const store = makeStore(old);
    const first = startOn(store, NOW);
    answer(first.agent, first.view, { status: 403 }, NOW);
    const second = startOn(store, NOW + HOUR);
    assert.equal(second.view.get, null, "within 24 hours of the refusal");
    assert.equal(second.view.deadline, NOW + DAY);
    // Without a connection the record stays, and reading it again brings neither the old set nor a new start.
    const kept = makeStore(old);
    const { agent, view } = startOn(kept, NOW);
    let now = NOW;
    for (const minutes of [1, 2, 4, 8]) {
        answer(agent, view, NO_CONNECTION, now);
        assert.equal(view.deadline, now + minutes * MIN);
        now = view.deadline;
        agent.evaluate(now);
        assert.ok(view.get);
    }
    // A clock moved back corrects a success that is not in the record any more: nothing to save.
    answer(agent, view, NO_CONNECTION, now);
    agent.evaluate(NOW - 4 * DAY);
    assert.deepEqual(view.shows, []);
    assert.deepEqual(kept.saves, []);
    assert.equal(kept.text, old);
});

test("failures and time-outs save nothing", () => {
    const store = makeStore();
    const { agent, view } = startOn(store, NOW);
    answer(agent, view, NO_CONNECTION, NOW);
    agent.evaluate(NOW + MIN);
    agent.timedOut(view.get.seq, NOW + MIN + 30 * SEC);
    // The clock moved back corrects the instant of the next attempt alone.
    agent.evaluate(NOW - DAY);
    assert.equal(view.deadline, NOW - DAY + 2 * MIN);
    assert.deepEqual(store.saves, []);
    // After an answer the record stays as it is through failures.
    agent.evaluate(view.deadline);
    answer(agent, view, ok(EPOCH), NOW);
    agent.evaluate(view.deadline);
    answer(agent, view, NO_CONNECTION, NOW + DAY);
    assert.equal(store.saves.length, 1);
    assert.equal(store.saves[0].ok, NOW);
});

test("a paused view saves nothing; a corrected instant is saved once, on the resume", () => {
    // Paused while the request is in flight.
    const store = makeStore();
    const { agent, view } = startOn(store, NOW);
    const seq = view.get.seq;
    agent.update(view.id, { active: false }, NOW + SEC);
    agent.getDone(seq, { status: 200, text: csv(EPOCH), responseUrl: URL }, NOW + 2 * SEC);
    assert.deepEqual(store.saves, []);
    // Paused right after an answer, and over 3 days.
    agent.update(view.id, { active: true }, NOW + MIN);
    answer(agent, view, ok(EPOCH), NOW + MIN);
    assert.equal(store.saves.length, 1);
    agent.update(view.id, { active: false }, NOW + MIN);
    for (let t = NOW; t < NOW + 3 * DAY; t += HOUR)
        agent.evaluate(t);
    // The clock is moved back during the pause.
    const back = NOW - 5 * HOUR;
    agent.evaluate(back);
    agent.evaluate(back + MIN);
    assert.equal(store.saves.length, 1);
    agent.update(view.id, { active: true }, back + 2 * MIN);
    assert.deepEqual(store.saves.slice(1).map(r => r.ok), [back]);
    agent.evaluate(back + 3 * MIN);
    agent.update(view.id, { active: false }, back + 4 * MIN);
    agent.update(view.id, { active: true }, back + 5 * MIN);
    assert.equal(store.saves.length, 2);
    // A process that starts paused reads its record, shows the set and keeps the correction for the resume.
    const ahead = makeStore(own({ ok: NOW + DAY }));
    const paused = startOn(ahead, NOW, { offsetMs: NaN, active: false });
    assert.ok(paused.view.shown !== null);
    assert.deepEqual(ahead.saves, []);
    paused.agent.update(paused.view.id, { active: true }, NOW + HOUR);
    assert.deepEqual(ahead.saves.map(r => r.ok), [NOW]);
    assert.equal(paused.view.get, null);
});

test("two processes on one record: the later one takes over the answer without a request", () => {
    const answers = [
        [ok(EPOCH + DAY), 1, T0 + 3 * WINDOW + 3 * HOUR],
        [{ status: 403 }, 0, T0 + 2 * WINDOW + HOUR + DAY]
    ];
    for (const [a, shows, next] of answers) {
        const store = makeStore(own({ ok: T0 + WINDOW + 5 * HOUR }));
        const start = T0 + WINDOW + 6 * HOUR;
        const first = startOn(store, start, { offsetMs: HOUR }), second = startOn(store, start, { offsetMs: 3 * HOUR });
        assert.equal(first.view.deadline, T0 + 2 * WINDOW + HOUR);
        assert.equal(second.view.deadline, T0 + 2 * WINDOW + 3 * HOUR);
        const held = second.view.shown;
        first.agent.evaluate(first.view.deadline);
        answer(first.agent, first.view, a, T0 + 2 * WINDOW + HOUR);
        assert.equal(store.saves.length, 1);
        assert.equal(second.view.shown, held);
        second.agent.evaluate(second.view.deadline);
        assert.equal(second.agent.requestLog.length, 0);
        assert.equal(second.view.shows.length, 1 + shows);
        assert.deepEqual(second.view.shown, first.view.shown);
        assert.equal(second.view.deadline, next);
        assert.equal(store.saves.length, 1, "nothing new to save");
    }
});

test("a second refusal, then new processes: nothing for 7 days, then one request each time", () => {
    const store = makeStore(own({ ok: NOW - 2 * DAY, refusals: 1, refused: NOW - DAY }));
    const first = startOn(store, NOW);
    answer(first.agent, first.view, { status: 403 }, NOW);
    assert.equal(first.warnings.length, 1);
    // The process that was refused never asks again.
    for (let day = 1; day <= 20; day++)
        first.agent.evaluate(NOW + day * DAY);
    assert.equal(first.agent.requestLog.length, 1);
    for (let t = NOW + HOUR; t < NOW + 7 * DAY; t += 5 * HOUR) {
        const p = startOn(store, t);
        assert.equal(p.view.get, null);
        assert.equal(p.view.deadline, NOW + 7 * DAY);
        assert.ok(p.view.shown !== null);
        assert.deepEqual(p.warnings, []);
    }
    assert.equal(store.saves.length, 1);
    const at = NOW + 7 * DAY, saved = store.text;
    // Refused again: stopped, with its warning, for another 7 days.
    const refused = startOn(store, at - HOUR);
    refused.agent.evaluate(at);
    answer(refused.agent, refused.view, { status: 404 }, at);
    assert.equal(refused.agent.state(URL).stopped, true);
    assert.ok(isNaN(refused.view.deadline));
    assert.deepEqual(refused.warnings, ["IssOrbit: no further request to " + URL
        + " from this process; one started later asks again 7 days from now at the earliest: HTTP status 404"]);
    assert.equal(startOn(store, at + 6 * DAY).view.deadline, at + 7 * DAY);
    // Answered with a set: the usual rhythm.
    store.text = saved;
    const answered = startOn(store, at);
    answer(answered.agent, answered.view, ok(at), at);
    assert.equal(answered.view.deadline, at + 9 * HOUR);
    assert.deepEqual([store.saves[store.saves.length - 1].refusals, store.saves[store.saves.length - 1].refused], [0, null]);
    assert.deepEqual(answered.warnings, []);
});

test("the look before a request ignores a record ahead of the clock", () => {
    for (const changes of [{ ok: NOW + DAY }, { ok: NOW - HOUR, refusals: 1, refused: NOW + DAY }]) {
        const store = makeStore(own({}));
        const { agent, view } = startOn(store, NOW);
        store.text = own(changes);
        agent.evaluate(view.deadline - 1);
        assert.equal(store.loads, 1, "no look before a request is due");
        agent.evaluate(NOW + 9 * HOUR);
        assert.equal(store.loads, 2);
        assert.ok(view.get);
        answer(agent, view, ok(EPOCH), NOW + 9 * HOUR);
        assert.equal(store.saves[0].ok, NOW + 9 * HOUR);
    }
});

test("two views of one process: one look and one save an answer, through a view that is active", () => {
    const store = makeStore();
    const { agent } = newAgent();
    const paused = makeView(agent, store), plain = makeView(agent), a = makeView(agent, store), b = makeView(agent, store);
    join(agent, paused, NOW, { active: false });
    assert.equal(store.loads, 1);
    for (const v of [plain, a, b])
        join(agent, v, NOW);
    assert.equal(store.loads, 1, "the plain view's request went out without a look");
    answer(agent, plain, ok(EPOCH), NOW);
    assert.equal(store.saves.length, 1, "saved through the others");
    agent.evaluate(a.deadline);
    assert.equal(store.loads, 2);
    answer(agent, plain, { status: 403 }, NOW + DAY);
    assert.equal(store.saves.length, 2);
    // Views without the callbacks: as without a record.
    const none = newAgent();
    const v = makeView(none.agent);
    join(none.agent, v, NOW);
    answer(none.agent, v, ok(EPOCH), NOW);
    none.agent.evaluate(NOW - DAY);
    none.agent.evaluate(v.deadline);
    assert.ok(v.get);
});

test("a request handed over to another view: a look first, and no request when another process was answered", () => {
    for (const taken of [false, true]) {
        const store = makeStore();
        const { agent } = newAgent();
        const a = makeView(agent, store), b = makeView(agent, store);
        join(agent, a, NOW);
        join(agent, b, NOW);
        if (taken)
            store.text = own({ ok: NOW + SEC });
        agent.update(a.id, { active: false }, NOW + 2 * SEC);
        assert.equal(store.loads, 2);
        assert.equal(b.get === null, taken);
        assert.equal(b.shown !== null, taken);
        assert.equal(b.deadline, taken ? T0 + WINDOW + OFFSET : NaN);
    }
});

test("of two URLs the more overdue one, asked for by another process, is passed over in the same step", () => {
    const other = URL + "&other";
    const texts = { [URL]: own({}), [other]: own({ url: other }) };
    const looks = [];
    const store = { load: url => { looks.push(url); return texts[url]; }, save: (url, text) => { texts[url] = text; } };
    const { agent } = newAgent();
    const a = makeView(agent, store), b = makeView(agent, store);
    join(agent, a, NOW, { offsetMs: HOUR });
    join(agent, b, NOW, { offsetMs: 3 * HOUR, url: other });
    looks.length = 0;
    const now = T0 + WINDOW + 4 * HOUR;
    texts[URL] = own({ ok: now - HOUR, elements: elementsOf(now - 2 * HOUR) });
    agent.evaluate(now);
    assert.deepEqual(looks, [URL, other], "each is looked at once");
    assert.deepEqual(agent.requestLog, [{ method: "GET", url: other }]);
    assert.equal(a.get, null);
    assert.equal(a.shown.epochMs, now - 2 * HOUR);
    assert.equal(a.deadline, T0 + 2 * WINDOW + HOUR);
    assert.ok(b.get);
});

// --- The look before a correction is saved ------------------------------------------------------------

// The store as one process sees it: its own loads and saves counted, on the text all share.
function countedOn(store) {
    const counted = {
        loads: 0,
        saves: [],
        load(url) { counted.loads++; return store.load(url); },
        save(url, saved) { store.save(url, saved); counted.saves.push(JSON.parse(saved)); }
    };
    return counted;
}

// The clock is moved back by more than the time until the first process looks again, so that what it knows still
// lies ahead then: only so is there anything to correct.
const BACK = NOW - 5 * DAY;

// How the first process comes to see the clock moved back: an evaluation while it is paused, as a test's clock has
// it; the resume, as in the installed wallpaper, whose timer is stopped while paused; or its timer, never paused.
const SEEN = ["while paused", "on the resume", "never paused"];

// Two processes, first and second, on one record of a success, then the clock at BACK. act(second, store) is what the
// second does; it returns the instant of the last thing done. An hour later, at now, the first process looks again.
// Returns { store, first, counts, now }, counts being the store as the first process sees it.
function clockBack(seen, act) {
    const store = makeStore(own({})), counts = countedOn(store);
    const first = startOn(counts, NOW), second = startOn(store, NOW);
    if (seen !== "never paused")
        first.agent.update(first.view.id, { active: false }, NOW + MIN);
    if (seen === "while paused")
        first.agent.evaluate(BACK);
    const now = act(second, store) + HOUR;
    if (seen === "while paused")
        first.agent.evaluate(now - MIN);
    assert.deepEqual([counts.loads, counts.saves.length], [1, 0], seen + ": nothing read or saved before");
    assert.equal(first.view.shows.length, 1);
    if (seen === "never paused")
        first.agent.evaluate(now);
    else
        first.agent.update(first.view.id, { active: true }, now);
    return { store: store, first: first, counts: counts, now: now };
}

test("the clock moved back: another process's answer survives the correction, delayed or at once", () => {
    const rows = [
        ["a success", [ok(NOW - 2 * HOUR)], at => at + WINDOW],
        ["a first refusal", [{ status: 403 }], at => at + DAY],
        ["a second refusal", [{ status: 403 }, { status: 403 }], at => at + 7 * DAY]
    ];
    for (const seen of SEEN) {
        for (const [name, answers, nextAfter] of rows) {
            const label = name + ", seen " + seen;
            let at = NaN, others = null;
            const { store, first, counts, now } = clockBack(seen, (second, shared) => {
                second.agent.evaluate(BACK);
                for (const a of answers) {
                    at = second.view.deadline;
                    second.agent.evaluate(at);
                    answer(second.agent, second.view, a, at);
                }
                others = JSON.parse(shared.text);
                return at;
            });
            const refused = others.refusals > 0;
            // Seen late, the own success counts as no later than the other's refusal.
            const success = refused && seen !== "while paused" ? at : others.ok;
            assert.deepEqual(JSON.parse(store.text), Object.assign({}, others, { ok: success }), label + ": the record");
            assert.equal(counts.loads, 2, label + ": one look");
            assert.equal(counts.saves.length, success === others.ok ? 0 : 1, label + ": saved only when it says something new");
            assert.equal(first.view.shown.epochMs, refused ? NOW - 7 * HOUR : NOW - 2 * HOUR, label);
            assert.equal(first.view.shows.length, refused ? 1 : 2, label + ": a set taken over is shown, in the same step");
            assert.equal(first.view.deadline, nextAfter(at), label);
            assert.deepEqual(first.agent.requestLog, [], label);
            const third = startOn(store, now + MIN);
            assert.equal(third.view.get, null, label);
            assert.equal(third.view.deadline, nextAfter(at), label + ": a process started later");
            // Not looked at or saved again.
            const saves = counts.saves.length;
            first.agent.evaluate(now + 2 * MIN);
            assert.deepEqual([counts.loads, counts.saves.length], [2, saves], label);
        }
    }
});

test("the clock moved back without another answer: the correction is saved once, or the other's is kept", () => {
    for (const seen of SEEN) {
        const alone = clockBack(seen, () => BACK);
        const success = seen === "while paused" ? BACK : alone.now;
        assert.equal(alone.counts.loads, 2, seen);
        assert.deepEqual(alone.counts.saves, [Object.assign(JSON.parse(own({})), { ok: success })], seen);
        // The other process has only corrected the same success.
        const both = clockBack(seen, second => {
            second.agent.evaluate(BACK + MIN);
            return BACK + MIN;
        });
        assert.equal(both.counts.loads, 2, seen);
        assert.deepEqual(both.counts.saves, [], seen);
        assert.equal(JSON.parse(both.store.text).ok, BACK + MIN, seen);
        assert.equal(both.first.agent.lastSuccessMs(URL), BACK + MIN, seen);
        for (const { first } of [alone, both]) {
            assert.equal(first.view.deadline, BACK + 9 * HOUR, seen);
            assert.equal(first.view.shows.length, 1, seen);
            assert.deepEqual(first.agent.requestLog, [], seen);
        }
    }
});

test("a record ahead of the clock that another process wrote is neither taken over nor replaced", () => {
    for (const gone of [false, true]) {
        const store = makeStore(own({})), counts = countedOn(store);
        const refused = startOn(store, NOW), older = startOn(counts, NOW);
        const at = refused.view.deadline;
        refused.agent.evaluate(at);
        answer(refused.agent, refused.view, { status: 403 }, at);
        const text = store.text;
        older.agent.evaluate(BACK);
        older.agent.evaluate(BACK + MIN);
        assert.deepEqual([counts.loads, counts.saves.length], [2, 0]);
        assert.equal(store.text, text, "the refusal stays in the record");
        assert.deepEqual([older.agent.state(URL).refusals, older.view.deadline], [0, BACK + 9 * HOUR]);
        assert.deepEqual(older.agent.requestLog, []);
        // Corrected by the process that was refused, or by the next one started.
        const now = BACK + HOUR;
        if (!gone)
            refused.agent.evaluate(now);
        const p = gone ? startOn(store, now) : refused;
        assert.deepEqual([JSON.parse(store.text).refusals, JSON.parse(store.text).refused], [1, now]);
        assert.equal(p.view.get, null);
        assert.equal(p.view.deadline, now + DAY);
    }
});

test("a stopped process takes over another's set and stays stopped", () => {
    const store = makeStore(own({ ok: NOW - 2 * DAY, refusals: 1, refused: NOW - DAY }));
    const { agent, warnings, view } = startOn(store, NOW);
    answer(agent, view, { status: 403 }, NOW);
    assert.equal(agent.state(URL).stopped, true);
    store.text = own({ ok: BACK, elements: elementsOf(NOW) });
    const text = store.text;
    agent.evaluate(BACK + HOUR);
    assert.equal(view.shown.epochMs, NOW);
    assert.equal(agent.state(URL).stopped, true);
    for (let day = 0; day <= 30; day++) {
        agent.evaluate(BACK + HOUR + day * DAY);
        assert.ok(isNaN(view.deadline));
    }
    assert.equal(agent.requestLog.length, 1);
    assert.equal(store.text, text);
    assert.equal(warnings.length, 1);
});

test("the own set of a later epoch is kept, and saved once with the other's answer", () => {
    const store = makeStore(own({}));
    const { agent, view } = startOn(store, NOW);
    store.text = own({ ok: BACK, elements: elementsOf(NOW - DAY) });
    agent.evaluate(BACK + HOUR);
    agent.evaluate(BACK + 2 * HOUR);
    assert.deepEqual(store.saves, [JSON.parse(own({ ok: BACK }))]);
    assert.equal(view.shows.length, 1);
});

test("a correction with nothing of another process in the record: as if it had not been looked at", () => {
    // Not writable: the text read at the start stays, older than the own refusal.
    const old = own({ ok: NOW - 20 * HOUR }), readOnly = makeStore(old);
    readOnly.save = () => {};
    const { agent, view } = startOn(readOnly, NOW);
    answer(agent, view, { status: 403 }, NOW);
    agent.evaluate(NOW - HOUR);
    const state = agent.state(URL);
    assert.deepEqual([state.refusals, state.refusedMs, view.deadline], [1, NOW - HOUR, NOW - HOUR + DAY]);
    // Missing, damaged, of another address or version.
    for (const text of ["", own({}).slice(0, 80), own({ url: URL + "&x" }), own({ v: 2 })]) {
        const store = makeStore(own({}));
        const p = startOn(store, NOW);
        store.text = text;
        p.agent.evaluate(BACK);
        assert.equal(store.loads, 2, text);
        assert.deepEqual(store.saves, [JSON.parse(own({ ok: BACK }))], text);
        assert.equal(p.view.deadline, BACK + 9 * HOUR, text);
    }
});

test("the correction's look is the step's only one: a request follows when it is due by the merged state", () => {
    // The other process's answer was long enough ago for the next request.
    const store = makeStore(own({}));
    const { agent, view } = startOn(store, NOW);
    store.text = own({ ok: BACK - 10 * HOUR, elements: elementsOf(NOW) });
    agent.evaluate(BACK);
    assert.equal(store.loads, 2);
    assert.ok(view.get);
    assert.equal(view.shown.epochMs, NOW);
    // The owner of a request pauses in the step of the correction: the second view asks only when due.
    for (const [ago, due] of [[HOUR, false], [10 * HOUR, true]]) {
        const shared = makeStore(own({}));
        const p = newAgent();
        const a = makeView(p.agent, shared), b = makeView(p.agent, shared);
        join(p.agent, a, NOW);
        join(p.agent, b, NOW);
        p.agent.evaluate(a.deadline);
        assert.ok(a.get);
        const loads = shared.loads;
        shared.text = own({ ok: BACK - ago });
        p.agent.update(a.id, { active: false }, BACK);
        assert.equal(shared.loads, loads + 1);
        assert.equal(a.get, null);
        assert.equal(b.get !== null, due);
    }
});

test("an answer that arrives in the step of a correction is saved without a look", () => {
    const store = makeStore(own({}));
    const { agent, view } = startOn(store, NOW);
    agent.evaluate(view.deadline);
    assert.equal(store.loads, 2);
    store.text = own({ ok: BACK - HOUR });
    answer(agent, view, { status: 403 }, BACK);
    assert.equal(store.loads, 2);
    assert.deepEqual(store.saves, [JSON.parse(own({ ok: BACK, refusals: 1, refused: BACK }))]);
});

test("the correction is read and saved through one active view; one without load saves it as it is", () => {
    const store = makeStore(own({}));
    const paused = countedOn(store), a = countedOn(store), b = countedOn(store);
    const { agent } = newAgent();
    const views = [paused, null, a, b].map(s => makeView(agent, s));
    for (const v of views)
        join(agent, v, NOW, { active: v !== views[0] });
    agent.evaluate(BACK);
    assert.deepEqual([paused, a, b].map(s => [s.loads, s.saves.length]), [[1, 0], [1, 1], [0, 0]]);
    const others = makeStore(own({}));
    const writer = newAgent(), v = makeView(writer.agent, { save: others.save });
    join(writer.agent, v, NOW);
    answer(writer.agent, v, ok(EPOCH), NOW);
    others.text = own({ ok: BACK - HOUR });
    writer.agent.evaluate(BACK);
    assert.deepEqual([others.loads, others.saves.map(r => r.ok)], [0, [NOW, BACK]]);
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
    const text = csv(EPOCH), ahead = own({ ok: NOW + DAY });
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
        // A record ahead of the clock is read and corrected, one is looked at again, answers are saved.
        const store = makeStore(ahead);
        const b = startOn(store, NOW);
        b.agent.evaluate(b.view.deadline);
        answer(b.agent, b.view, { status: 200, text: text }, NOW + DAY);
        b.agent.evaluate(NOW - DAY);
        b.agent.evaluate(NOW + DAY);
        answer(b.agent, b.view, { status: 403 }, NOW + DAY);
        assert.equal(store.saves.length, 4);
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

// --- Requests in 24 hours with restarts --------------------------------------------------------------

// Draws in [0, 1), the same ones for the same seed.
function drawsOf(seed) {
    let x = seed;
    return () => {
        x = (x * 1664525 + 1013904223) >>> 0;
        return x / 4294967296;
    };
}

// What the server answers to a request at the real instant t; made anew for each run.
const always = a => () => () => a;
const fresh = t => ok(t - 6 * HOUR);
const nthOf = n => () => {
    let k = 0;
    return t => ++k % n === 0 ? fresh(t) : NO_CONNECTION;
};
const SERVERS = {
    "always a new set": () => fresh,
    "never a new set": always(ok(EPOCH)),
    "always 403": always({ status: 403 }),
    "always 404": always({ status: 404 }),
    "always 503": always({ status: 503 }),
    "always a text message": always({ status: 200, text: TEXT_MESSAGE }),
    "always a changed address": always({ status: 200, text: csv(EPOCH), responseUrl: MOVED }),
    "403 for 3 days, then sets": () => t => t < T0 + 3 * DAY ? { status: 403 } : fresh(t),
    "no connection": always(NO_CONNECTION),
    "three failures before each success": nthOf(4),
    "connection lost and back": nthOf(11)
};
// How long the next process runs, ms.
const LIVES = {
    "every 5 minutes": () => 5 * MIN,
    "hourly": () => HOUR,
    "every 3 hours": () => 3 * HOUR,
    "daily": () => DAY,
    "at random": draw => -4 * HOUR * Math.log(1 - draw())
};
// What the clock shows more than the real time, at the real instant t.
const CLOCKS = {
    "right": () => 0,
    "10 years ahead for an hour": t => t < T0 + HOUR ? 3652 * DAY : 0,
    "moved back 6 hours on day 10": t => t < T0 + 10 * DAY ? 0 : -6 * HOUR
};
const LATENCY = 120;

// 30 days of processes that follow one another on one stored text. Real time runs in t; the agents see
// the clock. With told, a running agent evaluates when the clock is set, as IssOrbit.qml has it do;
// without, its check timer runs on in real time and nothing else happens. Returns { requests, saves },
// the requests as simulate does, in real time.
function simulateRestarts(server, life, clock, seed, told) {
    const draw = drawsOf(seed), store = makeStore(), requests = [];
    const end = T0 + 30 * DAY, clockSet = told ? [T0 + HOUR, T0 + 10 * DAY].filter(at => clock(at) !== clock(at - 1)) : [];
    let t = T0;
    const now = () => t + clock(t);
    while (t < end) {
        const stop = Math.min(end, t + life(draw));
        const { agent } = newAgent({ random: draw });
        const view = makeView(agent, store);
        let sent = NaN, timer = Infinity;     // real instants of the request in flight and of the check timer
        const sync = () => {
            sent = view.get === null ? NaN : isNaN(sent) ? t : sent;
            timer = isNaN(view.deadline) ? Infinity : t + Math.max(1, view.deadline - now());
        };
        join(agent, view, now(), { offsetMs: NaN });
        sync();
        for (;;) {
            const done = isNaN(sent) ? Infinity : sent + LATENCY;
            const next = Math.min(done, timer, ...clockSet.filter(at => at > t));
            if (!(next < stop))
                break;
            t = next;
            if (t === done) {
                const before = agent.state(URL);
                answer(agent, view, server(t), now());
                const after = agent.state(URL);
                requests.push({
                    sent: sent, done: t,
                    kind: after.failures > before.failures ? "failure" : after.refusals > before.refusals ? "refusal" : "success"
                });
                sent = NaN;
            } else {
                agent.evaluate(now());
            }
            sync();
        }
        t = stop;
    }
    return { requests: requests, saves: store.saves.length };
}

for (const [clockName, clock] of Object.entries(CLOCKS))
    test("30 days with restarts on one record, the clock " + clockName + ": the same limits as without", t => {
        const most = { answered: 0, attempts: 0, refusals: 0, saves: 0, withoutSet: 0 };
        let gap = Infinity, pause = Infinity;
        for (const [serverName, makeServer] of Object.entries(SERVERS)) {
            let attempts = 0;
            for (const [lifeName, life] of Object.entries(LIVES))
                for (const seed of [1, 2, 3, 4]) {
                    const label = [serverName, lifeName, "seed " + seed].join(", ");
                    const r = simulateRestarts(makeServer(), life, clock, seed * 7919, seed % 2 === 0);
                    const answers = reached(r.requests), day = mostInADay(answers);
                    assert.ok(day <= 3, label + ": " + day + " answered requests in 24 hours");
                    let success = NaN, refusal = NaN, longest = 0;
                    for (const q of r.requests) {
                        assert.ok(!(q.sent - refusal < DAY), label + ": a request within 24 hours after a refusal");
                        if (q.kind === "refusal") {
                            pause = Math.min(pause, isNaN(refusal) ? Infinity : q.sent - refusal);
                            refusal = q.done;
                        } else if (q.kind === "success") {
                            assert.ok(!(q.sent - success < 2 * HOUR), label + ": successes " + (q.sent - success) / MIN + " minutes apart");
                            gap = Math.min(gap, isNaN(success) ? Infinity : q.sent - success);
                            longest = Math.max(longest, q.done - (isNaN(success) ? T0 : success));
                            success = q.done;
                        }
                    }
                    if (serverName === "always a new set") {
                        longest = Math.max(longest, T0 + 30 * DAY - success);
                        assert.ok(longest <= 48 * HOUR, label + ": " + longest / HOUR + " hours without a new set");
                        most.withoutSet = Math.max(most.withoutSet, longest);
                    }
                    if (clockName === "right")
                        assert.equal(r.saves, answers.length, label);
                    assert.ok(r.saves <= answers.length + 1, label + ": " + r.saves + " saves for " + answers.length + " answers");
                    most.answered = Math.max(most.answered, day);
                    attempts = Math.max(attempts, mostInADay(r.requests));
                    most.refusals = Math.max(most.refusals, r.requests.filter(q => q.kind === "refusal").length);
                    most.saves = Math.max(most.saves, r.saves);
                }
            t.diagnostic(serverName + ": most attempts in any 24 hours " + attempts);
        }
        t.diagnostic("most answered in any 24 hours " + most.answered + ", successes at least " + (gap / HOUR).toFixed(3)
            + " h apart, refusals at least " + (pause / HOUR).toFixed(3) + " h, at most " + most.refusals
            + " in 30 days; without a new set at most " + (most.withoutSet / HOUR).toFixed(1) + " h; at most " + most.saves + " saves");
    });
