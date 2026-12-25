// SPDX-License-Identifier: MIT
//
// The orbit of the ISS for Earth Live: the fetch policy for CelesTrak's current elements of the
// station, and the agent that decides every request for all views of one QML engine. It reads no
// clock, does no I/O and uses no QML globals: IssOrbit.qml passes the scheduler's instant into every
// call and performs the requests the agent asks for through the callbacks it registered. The answer is
// parsed by sgp4.mjs parseCsv. The agent can start from a record of a URL's state and hands one out
// after every change worth keeping, through callbacks a view may leave out; it stores nothing itself: the
// wallpaper keeps the record in a file (IssStore.qml). See docs/iss-data.md.
//
// The elements are published by CelesTrak (https://celestrak.org). Its usage policy
// (https://celestrak.org/usage-policy.php) asks for one download per update, says that software shall
// stop querying at once on any answer other than HTTP 200, and blocks addresses that go on. So:
//
//   - one plain GET per 12-hour window aligned to UTC, at an offset drawn once per process, and never
//     sooner than 2 hours after a success; no HEAD and no conditional headers, because the server
//     offers no validators;
//   - an attempt nobody answered (no connection, or the time limit) is a failure: the next one follows
//     after 1, 2, 4 … 60 minutes;
//   - every other answer without usable elements is a refusal: nothing for 24 hours, and after a
//     second refusal in a row nothing more from this process, with one warning. A process started
//     from the record of that refusal asks again 7 days after it, once.
//
// An answer is tested in this order (answered): a changed address first, whatever the status, because
// XMLHttpRequest follows a redirect silently and reports status 0 with the changed address when the
// redirect's target cannot be reached, which would otherwise be retried as a lost connection; then
// status 0; then a 200 with usable elements; anything else is a refusal.
//
// The clock may be moved back: at each evaluation (clockChecked), before anything is due, a last
// success that lies ahead of the clock is stored as now, and a retry instant further ahead than its own
// pause as now plus that pause. The instants are stored, not limited on the fly, because a limit that
// is recomputed from now moves along with it and never falls due. For the same reason a corrected
// success or refusal is recorded again, after a look at the record: a later answer of another process is
// taken over, not overwritten.
//
// The file is an ECMAScript module that Node imports natively and QML imports with
// `import "issorbit.mjs" as IssOrbitAgent`. No top-level await, no `import.meta`. QML evaluates a
// module once per engine, so `sharedAgent` is shared by every view of the engine.

import { checkedElements, parseCsv } from "./sgp4.mjs";
import { MAX_ELEMENTS_AGE_MS } from "./iss.mjs";
import { checkOffsetMs, windowIndex, windowStart } from "./sunimage.mjs";
import { backoffMs } from "./clouds.mjs";

const freeze = Object.freeze;

/** CelesTrak's current elements of the ISS (NORAD catalogue number 25544) as CSV. */
export const ORBIT_URL = "https://celestrak.org/NORAD/elements/gp.php?CATNR=25544&FORMAT=CSV";
/** The check interval, minutes: UTC-aligned windows of 12 hours. */
export const CHECK_INTERVAL_MIN = 720;
/** The least time between a success and the next request, ms: CelesTrak updates every 2 hours. */
export const MIN_GAP_MS = 7200000;
/** No request for this long after a refusal, ms. */
export const REFUSAL_PAUSE_MS = 86400000;
/** This many refusals in a row end the requests of the process. */
export const MAX_REFUSALS = 2;
/** After MAX_REFUSALS refusals in a row a process started later sends no request for this long, ms. */
export const STOP_PAUSE_MS = 7 * 86400000;
/** The format version of the record. */
export const RECORD_VERSION = 1;
/** A longer text is no record, characters. */
const MAX_RECORD_LENGTH = 4096;
/** Real-time limit of a request, ms. */
export const REQUEST_TIMEOUT_MS = 30000;

// --- The policy ------------------------------------------------------------------------------

/**
 * The state of a URL never requested: { elements (null: none held), lastSuccessMs (NaN: none),
 * failures and refusals (each in a row), refusedMs (the last refusal since the last success; NaN:
 * none), retryAt (the earliest next request after a failure or a refusal; NaN otherwise), stopped }.
 */
export function initialState() {
    return {
        elements: null, lastSuccessMs: NaN, failures: 0, refusals: 0, refusedMs: NaN, retryAt: NaN, stopped: false
    };
}

/** The pause after a refusal, the refusals-th in a row. */
function refusalPause(refusals) {
    return refusals >= MAX_REFUSALS ? STOP_PAUSE_MS : REFUSAL_PAUSE_MS;
}

/**
 * The state with its instants pulled back after the clock was moved back to now (the same object when
 * there is nothing to pull): the last success and the last refusal at most now, the retry instant at
 * most now plus its own pause (the backoff after a failure, else the pause of the last refusal).
 */
export function clockChecked(state, now) {
    const lastSuccessMs = state.lastSuccessMs > now ? now : state.lastSuccessMs;
    const refusedMs = state.refusedMs > now ? now : state.refusedMs;
    const latestRetry = now + (state.failures > 0 ? backoffMs(state.failures) : refusalPause(state.refusals));
    const retryAt = state.retryAt > latestRetry ? latestRetry : state.retryAt;
    if (Object.is(lastSuccessMs, state.lastSuccessMs) && Object.is(refusedMs, state.refusedMs)
        && Object.is(retryAt, state.retryAt))
        return state;
    return Object.assign({}, state, { lastSuccessMs: lastSuccessMs, refusedMs: refusedMs, retryAt: retryAt });
}

/**
 * When the next request is due at the instant now, for the offset offsetMs into each window:
 * Infinity when stopped; the retry instant after a failure or a refusal; now while no elements are
 * held; else the offset into the window after the last success's, or MIN_GAP_MS after the last
 * success when that is later.
 */
export function dueTime(state, now, offsetMs) {
    if (state.stopped)
        return Infinity;
    if (state.failures > 0 || state.refusals > 0)
        return state.retryAt;
    if (state.elements === null)
        return now;
    const next = windowStart(windowIndex(state.lastSuccessMs, CHECK_INTERVAL_MIN) + 1, CHECK_INTERVAL_MIN) + offsetMs;
    return Math.max(next, state.lastSuccessMs + MIN_GAP_MS);
}

/**
 * The state after an answer at the instant now. answer: { status, text, moved }, status 0 for no
 * connection and for the time limit, moved true when the answer came from another address than the
 * one requested. Tested in this order:
 * 1. moved: a refusal, whatever the status;
 * 2. status 0: a failure; it leaves the refusals counted, because nothing was answered in between;
 * 3. status 200 with a text parseCsv accepts: a success, which resets both counts. The elements replace
 *    those held only when their epoch is later; otherwise the held object stays;
 * 4. anything else: a refusal.
 * The elements held stay in every failure and refusal.
 */
export function answered(state, now, answer) {
    if (!answer.moved && answer.status === 0) {
        const failures = state.failures + 1;
        return Object.assign({}, state, { failures: failures, retryAt: now + backoffMs(failures) });
    }
    const elements = !answer.moved && answer.status === 200 ? parseCsv(answer.text) : null;
    if (elements !== null) {
        const newer = state.elements === null || elements.epochMs > state.elements.epochMs;
        return {
            elements: newer ? freeze(elements) : state.elements,
            lastSuccessMs: now,
            failures: 0,
            refusals: 0,
            refusedMs: NaN,
            retryAt: NaN,
            stopped: false
        };
    }
    const refusals = state.refusals + 1;
    return Object.assign({}, state, {
        failures: 0,
        refusals: refusals,
        refusedMs: now,
        retryAt: now + refusalPause(refusals),
        stopped: refusals >= MAX_REFUSALS
    });
}

// --- The record ------------------------------------------------------------------------------

/**
 * What is kept of the state of url beyond the process, one line of JSON: { v: RECORD_VERSION, url, ok
 * (the last success, Unix ms), refusals, refused (the last refusal, Unix ms), elements }, null for what
 * there is none of. ok goes with the elements: without them it is null, whatever lastSuccessMs says.
 * Failures are left out, because nobody answered, and so are stopped and retryAt, which follow from the
 * refusals.
 */
export function recordOf(url, state) {
    const instant = ms => isFinite(ms) ? ms : null;
    return JSON.stringify({
        v: RECORD_VERSION,
        url: url,
        ok: state.elements !== null ? instant(state.lastSuccessMs) : null,
        refusals: state.refusals,
        refused: instant(state.refusedMs),
        elements: state.elements
    });
}

/**
 * The state that recordOf wrote for url as text, or null unless every field is valid (docs/iss-data.md
 * "The record"): nothing of a text is used when a part of it is damaged, of another version or of
 * another address. Never throws. Instants ahead of the clock are left to the caller, which knows the
 * clock. The state is not stopped: a recorded stop is a pause of STOP_PAUSE_MS after the refusal.
 */
export function stateOfRecord(text, url) {
    if (typeof text !== "string" || text.length > MAX_RECORD_LENGTH)
        return null;
    let r;
    try {
        r = JSON.parse(text);
    } catch (e) {
        return null;
    }
    if (typeof r !== "object" || r === null || r.v !== RECORD_VERSION || r.url !== url)
        return null;
    const instant = ms => ms === null || (Number.isFinite(ms) && ms >= 0);
    if (!instant(r.ok) || !instant(r.refused) || !Number.isInteger(r.refusals) || r.refusals < 0)
        return null;
    if ((r.ok !== null) !== (r.elements !== null) || (r.refused !== null) !== (r.refusals > 0))
        return null;
    if (r.ok === null && r.refused === null)
        return null;
    const e = r.elements;
    if (e !== null && checkedElements(e) === null)
        return null;
    const refusals = Math.min(r.refusals, MAX_REFUSALS);
    return {
        elements: e === null ? null : freeze({
            catalog: e.catalog, epochMs: e.epochMs, bstar: e.bstar, incl: e.incl, raan: e.raan, ecc: e.ecc,
            argp: e.argp, ma: e.ma, n: e.n
        }),
        lastSuccessMs: r.ok === null ? NaN : r.ok,
        failures: 0,
        refusals: refusals,
        refusedMs: r.refused === null ? NaN : r.refused,
        retryAt: r.refused === null ? NaN : r.refused + refusalPause(refusals),
        stopped: false
    };
}

/** The later of two instants, NaN standing for none. */
function later(a, b) {
    return isNaN(a) || b > a ? b : a;
}

/** The instant of the last answer, a success or a refusal; NaN for none. */
function lastAnswerMs(state) {
    return later(state.lastSuccessMs, state.refusedMs);
}

/**
 * The state after a look at the record, recorded being stateOfRecord's: state itself when there is no
 * record or it knows no later answer, else the recorded state, which another process wrote, with the
 * elements of the later epoch (the object held at an equal one) and the later success of the two.
 */
export function newerState(state, recorded) {
    return recorded === null || lastAnswerMs(recorded) <= lastAnswerMs(state) ? state : takenOver(state, recorded);
}

// The recorded state of a later answer, with what state adds to it (newerState).
function takenOver(state, recorded) {
    const keep = state.elements !== null
        && (recorded.elements === null || state.elements.epochMs >= recorded.elements.epochMs);
    return Object.assign({}, recorded, {
        elements: keep ? state.elements : recorded.elements,
        lastSuccessMs: later(state.lastSuccessMs, recorded.lastSuccessMs)
    });
}

// --- Agent -----------------------------------------------------------------------------------

/**
 * The orbit's state machine for all views of one engine. Each view registers callbacks and keeps the
 * agent informed of what it wants; the agent decides every request:
 *
 *   startGet(seq, url)           send a plain GET of url; report getDone(seq, …)
 *   abortGet()                   abort the view's GET
 *   show(elements)               the elements held for the view's URL are these (sgp4.mjs parseCsv's
 *                                object, frozen), or none for null
 *   armRequestTimer(seq, ms)     real-time limit of the request seq; report timedOut(seq, …)
 *   stopRequestTimer()
 *   armCheckTimer(deadline)      evaluate(…) again at the scheduler instant deadline; NaN stops
 *   changed()                    the agent's state for the view may have changed (lastSuccessMs)
 *   load(url)                    optional: returns the text save was last given for url, by whatever
 *                                process, or ""
 *   save(url, text)              optional: keeps text (recordOf) for url in place of the last one
 *
 * load and save are synchronous and do not throw. The record is read when a joined view first names a
 * URL, paused or not, and again before each request and before a corrected instant is saved, through an active
 * view and at most once a step, because another process may have asked meanwhile. It is saved at the end of
 * the step after a success, a refusal, or a correction of the instant of one of them, once and through one
 * active view; while there is none, the save, and the look before a correction, wait for the step that has
 * one. A correction is not saved when the record holds the merged state already, or another process's answer
 * from ahead of the clock. An agent whose views have neither starts from nothing and keeps nothing.
 *
 * A view reports { url, joined, active, offsetMs, timeoutMs }: joined while it wants the orbit, active
 * while joined and not paused (only then is a request sent for it). At most one request is in flight;
 * every dispatch carries a sequence id and reports with a stale id are ignored. A request nobody
 * active wants any more is aborted; when its owner pauses or leaves while another active view wants the
 * URL, it is aborted and sent again for that view. An aborted attempt is neither a success nor a
 * failure. The state of a URL stays for the life of the agent, also when its last view leaves, so that
 * leaving and returning adds no request. When a URL becomes stopped, one warning names the URL and the
 * reason. The elements are not filtered by their age (iss.mjs usableOrbit does that).
 *
 * options (tests): random replaces Math.random for the process's offset fraction, warn replaces
 * console.warn.
 */
export function createAgent(options) {
    const random = options && options.random ? options.random : Math.random;
    const warn = options && options.warn ? options.warn : message => console.warn(message);
    const urls = new Map();       // URL → URL state (join)
    const views = new Map();      // view id → view record (insertion order = id order)
    const requestLog = [];        // { method, url } of every request dispatched
    const queue = [];
    let busy = false;
    let nextViewId = 1;
    let nextSeq = 1;
    let fraction = NaN;
    let inflight = null;          // { seq, url, owner }

    // Callbacks may report synchronously; such reports are queued and handled after the current step.
    function run(step) {
        queue.push(step);
        if (busy)
            return;
        busy = true;
        try {
            while (queue.length > 0)
                queue.shift()();
        } finally {
            busy = false;
        }
    }

    function processFraction() {
        if (!isFinite(fraction))
            fraction = random();
        return fraction;
    }

    // Joins a URL: creates its state, from its record as far as the view v can read one.
    function join(v, now) {
        if (urls.has(v.url))
            return;
        const s = {
            url: v.url,
            offsetMs: isFinite(v.offsetMs) ? v.offsetMs : NaN,
            policy: initialState(),
            looked: true,         // the record was looked at in this step
            tookOver: false,      // that look took over an answer another process got
            unsaved: false,       // an answer of this process is to be saved
            corrected: false,     // a corrected instant is to be saved
            readText: "",         // the record last read and taken into account
            savedText: ""         // the record last saved, whether or not the store could keep it
        };
        urls.set(s.url, s);
        const record = readRecord(s, v);
        if (record === null)
            return;
        s.readText = record.text;
        // Instants ahead of the clock count here, corrected to now: a clock that was wrong when they
        // were written must not cost a request at every start.
        s.policy = record.state;
        checkClock(s, now);
        // Elements out of age draw nothing; without them an ISS view waits for the request that is due
        // instead of flying the fallback orbit. lastSuccessMs stays, so the same record read again is
        // not taken for a later answer.
        const e = s.policy.elements;
        if (e !== null && Math.abs(now - e.epochMs) > MAX_ELEMENTS_AGE_MS && due(s, now) <= now)
            s.policy = Object.assign({}, s.policy, { elements: null });
    }

    // The record of a URL as the view v reads it: { text, state }, or null when there is none.
    function readRecord(s, v) {
        if (!v.cb.load)
            return null;
        const text = v.cb.load(s.url), state = stateOfRecord(text, s.url);
        return state === null ? null : { text: text, state: state };
    }

    // The look before a request: looks at the record again, once a step, and takes over an answer another
    // process got. True when this look, or the one before a correction earlier in the step, took one over: the
    // request may no longer be due. A record ahead of the clock is ignored: corrected to now at each look, it
    // would never let a request fall due.
    function lookAgain(s, now) {
        if (s.looked)
            return s.tookOver;
        s.looked = true;
        const reader = activeWanters(s.url).find(v => v.cb.load);
        const record = reader ? readRecord(s, reader) : null;
        if (record === null || lastAnswerMs(record.state) > now)
            return false;
        s.readText = record.text;
        const policy = newerState(s.policy, record.state);
        if (policy === s.policy)
            return false;
        s.policy = policy;
        s.unsaved = false;
        s.corrected = false;
        s.tookOver = true;
        dispatchShown();
        return true;
    }

    // The look before a corrected instant is saved, through the view that saves it; without an active one the
    // correction waits. An answer of this process that is still to be saved is the latest there is and needs no
    // look. A text this process neither read nor saved last was written by another one since, so it is the later
    // answer whatever the instants say: a corrected instant is not the instant of an answer. The own instants count
    // as no later than it when it is taken over, and the merged state is saved only when it differs from the text.
    // A process that stopped stays stopped. Such a text ahead of the clock is left as it is, neither taken over nor
    // replaced by the older own state.
    function lookBeforeCorrection(s, now) {
        if (!s.corrected || s.unsaved || s.looked)
            return;
        const writer = writerFor(s);
        if (!writer || !writer.cb.load)
            return;
        s.looked = true;
        const record = readRecord(s, writer);
        if (record === null || record.text === s.readText || record.text === s.savedText)
            return;
        const at = lastAnswerMs(record.state);
        if (at > now) {
            s.corrected = false;
            return;
        }
        s.readText = record.text;
        s.policy = Object.assign(takenOver(clockChecked(s.policy, at), record.state), { stopped: s.policy.stopped });
        s.corrected = recordOf(s.url, s.policy) !== record.text;
        s.tookOver = true;
    }

    // Takes a clock moved back into account. A corrected instant that the record holds is to be saved again;
    // the last success is in it only together with the elements (recordOf).
    function checkClock(s, now) {
        const before = s.policy;
        s.policy = clockChecked(before, now);
        if (s.policy.refusedMs < before.refusedMs
            || (s.policy.elements !== null && s.policy.lastSuccessMs < before.lastSuccessMs))
            s.corrected = true;
    }

    // The view that saves the record of a URL, or undefined while no active one can.
    function writerFor(s) {
        return activeWanters(s.url).find(v => v.cb.save);
    }

    function saveRecords() {
        for (const s of urls.values()) {
            const writer = s.unsaved || s.corrected ? writerFor(s) : undefined;
            if (writer) {
                s.unsaved = false;
                s.corrected = false;
                s.savedText = recordOf(s.url, s.policy);
                writer.cb.save(s.url, s.savedText);
            }
        }
    }

    function wantsRequest(v, url) {
        return v.active && v.joined && v.url === url;
    }

    function activeWanters(url) {
        return Array.from(views.values()).filter(v => wantsRequest(v, url));
    }

    function due(s, now) {
        return dueTime(s.policy, now, checkOffsetMs(processFraction(), CHECK_INTERVAL_MIN, s.offsetMs));
    }

    function dispatchShown() {
        for (const v of views.values()) {
            const s = v.joined ? urls.get(v.url) : undefined;
            const elements = s ? s.policy.elements : null;
            if (v.shown !== elements) {
                v.shown = elements;
                v.cb.show(elements);
            }
        }
    }

    function abortInflight() {
        const f = inflight;
        inflight = null;
        const owner = views.get(f.owner);
        if (!owner)
            return;
        owner.cb.stopRequestTimer();
        owner.cb.abortGet();
    }

    function startGet(url, owner) {
        const seq = nextSeq++;
        inflight = { seq: seq, url: url, owner: owner.id };
        requestLog.push({ method: "GET", url: url });
        owner.cb.armRequestTimer(seq, owner.timeoutMs);
        owner.cb.startGet(seq, url);
    }

    // Sends the request that is due for a URL, for the first active view that wants it, unless another
    // process has been answered meanwhile.
    function request(s, now) {
        if (!lookAgain(s, now) || due(s, now) <= now)
            startGet(s.url, activeWanters(s.url)[0]);
    }

    // Keeps the request in flight consistent with the views: aborted when no active view wants its
    // URL; when its owner paused or left while another active view wants it, aborted and sent again
    // for that view.
    function reconcile(now) {
        const f = inflight;
        const wanters = activeWanters(f.url);
        if (wanters.length === 0) {
            abortInflight();
            return;
        }
        if (wanters.some(v => v.id === f.owner))
            return;
        abortInflight();
        request(urls.get(f.url), now);
    }

    // The URL with the most overdue request that an active view wants, or null.
    function mostOverdue(now) {
        let best = null, bestDue = Infinity;
        for (const s of urls.values()) {
            if (activeWanters(s.url).length === 0)
                continue;
            const d = due(s, now);
            if (d <= now && d < bestDue) {
                best = s;
                bestDue = d;
            }
        }
        return best;
    }

    // One evaluation at the instant now: take a clock moved back into account, look at the record of each
    // corrected instant that can be saved, reconcile the request in flight, show what is held, start the most
    // overdue request that is still due after a look at its record (one look a step), save what is to be kept,
    // re-arm the views' timers.
    function step(now) {
        for (const s of urls.values())
            checkClock(s, now);
        for (const s of urls.values())
            lookBeforeCorrection(s, now);

        if (inflight)
            reconcile(now);

        dispatchShown();

        while (!inflight) {
            const s = mostOverdue(now);
            if (s === null)
                break;
            request(s, now);
        }
        for (const s of urls.values())
            s.looked = s.tookOver = false;
        saveRecords();

        for (const v of views.values()) {
            let deadline = NaN;
            if (v.url !== "" && wantsRequest(v, v.url) && !(inflight && inflight.url === v.url)) {
                const d = due(urls.get(v.url), now);
                if (d > now && isFinite(d))
                    deadline = d;
            }
            v.cb.armCheckTimer(deadline);
        }
        for (const v of views.values())
            v.cb.changed();
    }

    // Applies an answer to a URL; the one that stops it warns.
    function apply(url, now, answer, reason) {
        const s = urls.get(url);
        s.policy = answered(s.policy, now, answer);
        if (s.policy.failures === 0)
            s.unsaved = true;
        if (s.policy.stopped)
            warn("IssOrbit: no further request to " + url + " from this process; one started later asks again "
                + STOP_PAUSE_MS / 86400000 + " days from now at the earliest: " + reason);
    }

    return {
        /** Registers a view with its callbacks; returns its id. */
        register(callbacks) {
            const id = nextViewId++;
            views.set(id, {
                id: id,
                cb: callbacks,
                url: "",
                joined: false,
                active: false,
                offsetMs: NaN,
                timeoutMs: REQUEST_TIMEOUT_MS,
                shown: null
            });
            return id;
        },

        /**
         * Updates what a view wants, then evaluates at now. fields (any subset): url, joined, active,
         * offsetMs (the offset for a URL state it creates; NaN = the process's random fraction),
         * timeoutMs.
         */
        update(id, fields, now) {
            run(() => {
                const v = views.get(id);
                if (!v)
                    return;
                Object.assign(v, fields);
                if (v.joined && v.url !== "")
                    join(v, now);
                step(now);
            });
        },

        /** Removes a view (the view has stopped its own request and timers). */
        unregister(id, now) {
            run(() => {
                if (!views.delete(id))
                    return;
                step(now);
            });
        },

        /** Evaluates at now: the check timer fired, or the clock was re-based. */
        evaluate(now) {
            run(() => step(now));
        },

        /**
         * A GET finished: { status (0 = no connection), text, responseUrl (the address that answered, ""
         * when the request reports none) }.
         */
        getDone(seq, response, now) {
            run(() => {
                if (!inflight || inflight.seq !== seq)
                    return;
                const f = inflight;
                inflight = null;
                const owner = views.get(f.owner);
                if (owner)
                    owner.cb.stopRequestTimer();
                const from = response.responseUrl ? String(response.responseUrl) : "";
                const moved = from !== "" && from !== f.url;
                apply(f.url, now, { status: response.status, text: response.text, moved: moved },
                    moved ? "the address changed to " + from
                        : response.status !== 200 ? "HTTP status " + response.status
                        : "the answer holds no usable orbit");
                step(now);
            });
        },

        /** The real-time limit of the request seq passed: aborted, a failure. */
        timedOut(seq, now) {
            run(() => {
                if (!inflight || inflight.seq !== seq)
                    return;
                const url = inflight.url;
                abortInflight();
                apply(url, now, { status: 0, text: "", moved: false }, "");
                step(now);
            });
        },

        /** Scheduler time of the last success for url; NaN before. */
        lastSuccessMs(url) {
            const s = urls.get(url);
            return s ? s.policy.lastSuccessMs : NaN;
        },

        /**
         * A copy of the per-URL state (tests, diagnostics), or null: { url, offsetMs, elements,
         * lastSuccessMs, failures, refusals, refusedMs, retryAt, stopped }.
         */
        state(url) {
            const s = urls.get(url);
            return s ? Object.assign({ url: s.url, offsetMs: s.offsetMs }, s.policy) : null;
        },

        /** The request in flight: { seq, url, owner }, or null. */
        inFlight() {
            return inflight ? Object.assign({}, inflight) : null;
        },

        /** { method, url } of every request dispatched, oldest first. */
        requestLog: requestLog
    };
}

/** The agent of this engine: QML evaluates the module once per engine. */
export const sharedAgent = createAgent();
