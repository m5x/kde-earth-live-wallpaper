// SPDX-License-Identifier: MIT
//
// The orbit of the ISS for Earth Live: the fetch policy for CelesTrak's current elements of the
// station, and the agent that decides every request for all views of one QML engine. It reads no
// clock, does no I/O and uses no QML globals: IssOrbit.qml passes the scheduler's instant into every
// call and performs the requests the agent asks for through the callbacks it registered. The answer is
// parsed by sgp4.mjs parseCsv. See docs/iss-data.md.
//
// The elements are published by CelesTrak (https://celestrak.org). Its usage policy
// (https://celestrak.org/usage-policy.php) asks for one download per update, says that software shall
// stop querying at once on any answer other than HTTP 200, and blocks addresses that go on. So:
//
//   - one plain GET per 12-hour window aligned to UTC, at an offset drawn once per process, and never
//     sooner than 2 hours after a success; no HEAD and no conditional headers, because the server
//     offers no validators; no disk cache;
//   - an attempt nobody answered (no connection, or the time limit) is a failure: the next one follows
//     after 1, 2, 4 … 60 minutes;
//   - every other answer without usable elements is a refusal: nothing for 24 hours, and after a
//     second refusal in a row nothing more until the process restarts, with one warning.
//
// An answer is tested in this order (answered): a changed address first, whatever the status, because
// XMLHttpRequest follows a redirect silently and reports status 0 with the changed address when the
// redirect's target cannot be reached, which would otherwise be retried as a lost connection; then
// status 0; then a 200 with usable elements; anything else is a refusal.
//
// The clock may be moved back: at each evaluation (clockChecked), before anything is due, a last
// success that lies ahead of the clock is stored as now, and a retry instant further ahead than its own
// pause as now plus that pause. The instants are stored, not limited on the fly, because a limit that
// is recomputed from now moves along with it and never falls due.
//
// The file is an ECMAScript module that Node imports natively and QML imports with
// `import "issorbit.mjs" as IssOrbitAgent`. No top-level await, no `import.meta`. QML evaluates a
// module once per engine, so `sharedAgent` is shared by every view of the engine.

import { parseCsv } from "./sgp4.mjs";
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
/** Real-time limit of a request, ms. */
export const REQUEST_TIMEOUT_MS = 30000;

// --- The policy ------------------------------------------------------------------------------

/**
 * The state of a URL never requested: { elements (null: none held), lastSuccessMs (NaN: none),
 * failures and refusals (each in a row), retryAt (the earliest next request after a failure or a
 * refusal; NaN otherwise), stopped }.
 */
export function initialState() {
    return { elements: null, lastSuccessMs: NaN, failures: 0, refusals: 0, retryAt: NaN, stopped: false };
}

/**
 * The state with its instants pulled back after the clock was moved back to now (the same object when
 * there is nothing to pull): the last success at most now, the retry instant at most now plus its own
 * pause (the backoff after a failure, REFUSAL_PAUSE_MS after a refusal).
 */
export function clockChecked(state, now) {
    const lastSuccessMs = state.lastSuccessMs > now ? now : state.lastSuccessMs;
    const latestRetry = now + (state.failures > 0 ? backoffMs(state.failures) : REFUSAL_PAUSE_MS);
    const retryAt = state.retryAt > latestRetry ? latestRetry : state.retryAt;
    if (Object.is(lastSuccessMs, state.lastSuccessMs) && Object.is(retryAt, state.retryAt))
        return state;
    return Object.assign({}, state, { lastSuccessMs: lastSuccessMs, retryAt: retryAt });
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
            retryAt: NaN,
            stopped: false
        };
    }
    const refusals = state.refusals + 1;
    return Object.assign({}, state, {
        failures: 0,
        refusals: refusals,
        retryAt: now + REFUSAL_PAUSE_MS,
        stopped: refusals >= MAX_REFUSALS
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
    const urls = new Map();       // URL → { url, offsetMs, policy }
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

    function stateOf(url, offsetMs) {
        let s = urls.get(url);
        if (!s) {
            s = { url: url, offsetMs: isFinite(offsetMs) ? offsetMs : NaN, policy: initialState() };
            urls.set(url, s);
        }
        return s;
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

    // Keeps the request in flight consistent with the views: aborted when no active view wants its
    // URL; when its owner paused or left while another active view wants it, aborted and sent again
    // for that view.
    function reconcile() {
        const f = inflight;
        const wanters = activeWanters(f.url);
        if (wanters.length === 0) {
            abortInflight();
            return;
        }
        if (wanters.some(v => v.id === f.owner))
            return;
        abortInflight();
        startGet(f.url, wanters[0]);
    }

    // One evaluation at the instant now: take a clock moved back into account, reconcile the request in
    // flight, show what is held, start the most overdue request, re-arm the views' timers.
    function step(now) {
        for (const s of urls.values())
            s.policy = clockChecked(s.policy, now);

        if (inflight)
            reconcile();

        dispatchShown();

        if (!inflight) {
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
            if (best)
                startGet(best.url, activeWanters(best.url)[0]);
        }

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
        const s = stateOf(url);
        s.policy = answered(s.policy, now, answer);
        if (s.policy.stopped)
            warn("IssOrbit: no further request to " + url + " until the process restarts: " + reason);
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
                    stateOf(v.url, v.offsetMs);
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
         * lastSuccessMs, failures, refusals, retryAt, stopped }.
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
