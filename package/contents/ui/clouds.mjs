// SPDX-License-Identifier: MIT
//
// Clouds for Earth Live: the cloud modes, which live map a view shows, and the live-cloud fetch policy. The
// policy decides when a live cloud map is asked for (one conditional GET per 3-hour window), what an answer
// means, how long the picture made from it is kept, which view shows it and at which size, for every view of one
// QML engine together (the hub). While a view needs the 8192x4096 map, the other views show the same picture at half
// its size, so one file serves all of them. A view that comes to need the 8192x4096 map keeps its picture of the 4096x2048
// one while the larger picture held is older, until a check of the larger map has confirmed or replaced that one. The
// module reads no clock, does no I/O and uses no QML globals: CloudLayer.qml passes the scheduler's instant into every
// call and performs the requests the hub asks for in a worker (cloud-worker.mjs). See docs/clouds.md.
//
// The live cloud maps come from https://clouds.matteason.co.uk
// (github.com/matteason/live-cloud-maps). The backoff (1, 2, 4 … at most 60 minutes) and the limit of close
// views (zoom above 1.5) are those of Earth Now's loadLiveClouds and wantedCloudRes
// (https://github.com/Hensobo/earth-now, commit 3688d667ab5c31df7db08966ccb49c839b381006, web/index.html),
// Copyright (c) 2026 Henning Sobota, MIT License; full text in the repository's LICENSE file.
//
// The file is an ECMAScript module that Node imports natively and QML imports with
// `import "clouds.mjs" as Clouds`. It is self-contained: no imports, no top-level await, no
// `import.meta`. QML evaluates a module once per engine, so `sharedHub` is shared by every
// view of the engine.

// --- Cloud modes ----------------------------------------------------------------------

/** Cloud modes: the live map, the bundled map (standing still), or no clouds. */
export const CLOUD_MODES = Object.freeze(["live", "bundled", "off"]);
/** Default cloud mode (docs/decisions.md, Defaults: live clouds on). */
export const DEFAULT_CLOUD_MODE = "live";

/** The mode in effect: any value that is not a cloud mode acts as the default. */
export function effectiveCloudMode(mode) {
    return CLOUD_MODES.indexOf(mode) >= 0 ? mode : DEFAULT_CLOUD_MODE;
}

// --- Live maps --------------------------------------------------------------------------

/** Base URL of the live cloud maps; the image is <base><resolution>/clouds.jpg. */
export const LIVE_BASE_URL = "https://clouds.matteason.co.uk/images/";
/** The live map of the views above CLOUD_FINE_ZOOM, unless the user has switched it off. */
export const RESOLUTION_FINE = "8192x4096";
/** The live map of all other views. */
export const RESOLUTION_DEFAULT = "4096x2048";
/** Zoom above which a view shows the finest live map. */
export const CLOUD_FINE_ZOOM = 1;
/**
 * Zoom above which a view is close (upstream's cfg.zoom > 1.5): the detail tiles (detail.mjs) and the GPU
 * memory budgets (docs/decisions.md) follow it. The live map does not.
 */
export const CLOSE_ZOOM = 1.5;

/** The live cloud map of the given resolution: a three-component JPEG with equal red, green and blue. */
export function liveImageUrl(base, resolution) {
    return String(base) + resolution + "/clouds.jpg";
}

/**
 * The live map for a view. view: { zoom, fine }: the zoom of its target camera, and whether it may show the finest map;
 * only false keeps it to the smaller one at every zoom.
 */
export function liveResolution(view) {
    return view.zoom > CLOUD_FINE_ZOOM && view.fine !== false ? RESOLUTION_FINE : RESOLUTION_DEFAULT;
}

/** The larger map whose picture also serves a view that wants the map of the given resolution, "" for none. */
export function largerResolution(resolution) {
    return resolution === RESOLUTION_DEFAULT ? RESOLUTION_FINE : "";
}

/**
 * The smaller map whose picture a view that wants the map of the given resolution can still show from before, "" for
 * none.
 */
export function smallerResolution(resolution) {
    return resolution === RESOLUTION_FINE ? RESOLUTION_DEFAULT : "";
}

// The widest whole map that is decoded at its own size: a larger one would not fit into the GPU memory budgets.
const WHOLE_WIDTH = 4096;

/**
 * The size at which a picture { packed, width, height } is decoded, { width, height }; half: for a view that wants the
 * smaller map. A packed picture of the larger map is half as wide and high there. A whole map is 4096 texels wide at
 * most in every view, so that all views share one decoded picture.
 */
export function decodeSize(picture, half) {
    const scale = picture.packed ? half ? 2 : 1 : Math.max(1, picture.width / WHOLE_WIDTH);
    return { width: picture.width / scale, height: picture.height / scale };
}

// --- Policy constants -----------------------------------------------------------------

const MINUTE_MS = 60 * 1000;

/** The live maps change every three hours: at most one completed check per window. */
export const WINDOW_MS = 3 * 60 * MINUTE_MS;
/** First retry delay after a failure (upstream: 1 minute). */
export const BACKOFF_BASE_MS = MINUTE_MS;
/** Longest retry delay (upstream: 60 minutes). */
export const BACKOFF_MAX_MS = 60 * MINUTE_MS;
/** Real-time limit of a request with its transfer. */
export const GET_TIMEOUT_MS = 120 * 1000;

/** Index of the 3-hour window containing t (ms since the Unix epoch; UTC-aligned). */
export function windowIndex(t) {
    return Math.floor(t / WINDOW_MS);
}

/** Start of window i, ms since the Unix epoch. */
export function windowStart(i) {
    return i * WINDOW_MS;
}

/** Retry delay after n consecutive failures (n ≥ 1): min(60, 2^(n−1)) minutes. */
export function backoffMs(n) {
    return Math.min(BACKOFF_MAX_MS, BACKOFF_BASE_MS * Math.pow(2, Math.max(0, n - 1)));
}

/**
 * The check offset within each window, uniform in [0, WINDOW_MS): random() is a function
 * returning a number in [0, 1) (Math.random), or offsetMs, when finite, replaces the draw
 * (tests).
 */
export function checkOffsetMs(random, offsetMs) {
    if (isFinite(offsetMs))
        return ((offsetMs % WINDOW_MS) + WINDOW_MS) % WINDOW_MS;
    return Math.min(WINDOW_MS - 1, Math.floor(random() * WINDOW_MS));
}

/**
 * When the map with state s is due for its next check, at the instant now, for a URL that at least one active
 * view wants. held tells whether a picture is held that can be shown for it; servedWindow (NaN for none) is the
 * window of the last successful check of the larger map, which counts as a check of this one.
 * - after n > 0 consecutive failures: s.retryAt, but not before the next window's offset when the current window's
 *   check was that of the larger map;
 * - else, when no check was completed in the current window and no picture is held: now;
 * - else the offset into the window after the last checked one. A window the clock has moved back into
 *   (a checked window above the current one) counts as unchecked.
 * s: { offsetMs, failures, retryAt, lastCheckWindow (NaN before the first check) }.
 */
export function dueTime(s, now, held, servedWindow) {
    const current = windowIndex(now);
    if (s.failures > 0)
        return servedWindow === current ? Math.max(s.retryAt, windowStart(current + 1) + s.offsetMs) : s.retryAt;
    let last = -Infinity;
    for (const w of [s.lastCheckWindow, servedWindow])
        if (w <= current && w > last)       // false for NaN
            last = w;
    if (last !== current && !held)
        return now;
    return windowStart((last === -Infinity ? current - 1 : last) + 1) + s.offsetMs;
}

/**
 * Whether a held picture may be shown at the instant now without a check before: its URL's last completed check
 * lies in the current window or the one before it.
 */
export function recentlyChecked(s, now) {
    return isFinite(s.lastCheckWindow) && s.lastCheckWindow >= windowIndex(now) - 1;
}

// --- Hub ------------------------------------------------------------------------------

/**
 * The live-cloud state machine for all views of one engine. Each view (agent) registers callbacks and keeps the
 * hub informed of what it wants; the hub decides every request and what every view shows:
 *
 *   startGet(seq, url, ifNoneMatch, known)
 *                              GET url, with If-None-Match when ifNoneMatch is not ""; an answer whose ETag is in
 *                              the list known may be cut short. Report getDone(seq, …) and, for a file that can be
 *                              shown, pictureDone(seq, …)
 *   abortGet(seq)              abort the request seq; report getDone(seq, …) in any case
 *   show(picture, size)        show the picture { id, url, etag, text, packed, width, height, arrived }, decoded at
 *                              size, { width, height }
 *   armRequestTimer(seq, ms)   real-time limit of the request seq; report timedOut(seq, …)
 *   stopRequestTimer()
 *   armCheckTimer(deadline)    evaluate(…) again at the scheduler instant deadline; NaN stops
 *   changed()                  the hub's state for the agent changed (lastCheckMs)
 *
 * An agent is live while its view shows the Earth with live clouds, and active while it is live and not paused.
 * At most one request is in flight per hub, performed by one agent, its owner; it goes on as long as any agent is
 * active, whatever that agent wants, and its owner may have left live mode. An agent may name a larger map besides its
 * own: while an active agent wants that one, it is the only one of the two asked for, unless its last completed request
 * failed or brought a version that cannot be shown; its picture, held, serves both. An agent that wants the larger map
 * and shows a picture of the smaller one keeps it while the last successful check of the larger map lies in an earlier
 * window than the one that picture arrived in; this changes no request. The picture of each URL is held until no live
 * agent is served from it or keeps a smaller one in its place, and its last check is more than a window old, or until the
 * last agent is gone. Every request carries a sequence id; reports with a stale id are ignored. options.random replaces
 * Math.random for the offset draws.
 */
export function createHub(options) {
    const random = options && options.random ? options.random : Math.random;
    const urls = new Map();       // image URL → per-URL state
    // agent id → agent record (insertion order = id order): the fields of register(). awaited: the id of the larger
    // picture in whose place the agent keeps the smaller map's (waits()), also after it has turned to the smaller map
    // again, until a picture of its own map with a recent check serves it; 0 for none. That larger picture stays held, so
    // that the wait moves no request: without a picture held a map is due at once.
    const agents = new Map();
    const requestLog = [];        // { method, url, ifNoneMatch } of every request made
    const queue = [];
    let busy = false;
    let nextAgentId = 1;
    let nextSeq = 1;
    let nextPictureId = 1;
    // The request in flight: { seq, url, larger (its owner's), ifNoneMatch, owner, timer (the agent whose timer limits
    // it, 0 for none), stage: "transfer", "aborting" (until the owner answers) or "arrived" (until the picture's text is there),
    // reply (the owner's getDone report once arrived) }.
    let inflight = null;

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

    function stateOf(url, offsetMs) {
        let s = urls.get(url);
        if (!s) {
            s = {
                url: url,
                offsetMs: checkOffsetMs(random, offsetMs),
                failures: 0,
                retryAt: NaN,
                lastCheckWindow: NaN,
                lastSuccessMs: NaN,
                etag: "",           // the last ETag seen
                bad: false,         // the last completed request failed or brought a version that cannot be shown
                gaveWay: false,     // a transfer of the smaller map was aborted in favour of the next request
                picture: null
            };
            urls.set(url, s);
        }
        return s;
    }

    function firstActive(url) {
        for (const a of agents.values())
            if (a.active && (url === undefined || a.url === url))
                return a;
        return null;
    }

    // Whether the map at url is the only one asked for, also for the agents that want the smaller one.
    function shared(url) {
        return url !== "" && firstActive(url) !== null && !urls.get(url).bad;
    }

    // The URL asked for on behalf of the agent.
    function requestedUrl(a) {
        return shared(a.larger) ? a.larger : a.url;
    }

    // When the agent's own map is due for its next check.
    function dueFor(a, now) {
        const s = urls.get(a.url), larger = urls.get(a.larger);
        const served = larger !== undefined && larger.picture !== null;
        return dueTime(s, now, s.picture !== null || served, served ? windowIndex(larger.lastSuccessMs) : NaN);
    }

    // Whether the picture p arrived after q, in another window.
    function later(p, q) {
        return p.id > q.id && p.arrived !== q.arrived;
    }

    // Whether the agent keeps the picture of the smaller map it shows instead of an older one of its own map: that map's
    // last successful check lies in a window before the one in which the picture shown arrived. A success in the current
    // window ends the wait also when the clock was moved back to before that arrival.
    function waits(a, now) {
        const s = urls.get(a.url);
        if (s === undefined || a.has === null || a.smaller === "" || a.has.url !== a.smaller)
            return false;
        const success = windowIndex(s.lastSuccessMs);
        return success !== windowIndex(now) && a.has.arrived > success;
    }

    // The picture held that the agent is to show, or null when what it shows stays. A picture it shows already is given
    // again as long as it is held, because the size it is wanted at may have changed. An agent that shows a picture of
    // one of its two maps changes to the other's only when that one arrived in a later window; one that shows a picture of
    // the smaller map and wants the larger one changes to that as soon as it need not wait (waits()).
    function pictureFor(a, now) {
        if (waits(a, now))
            return null;
        const own = urls.get(a.url), larger = urls.get(a.larger), has = a.has;
        let best = null;
        for (const s of [own, larger])
            if (s !== undefined && s.picture !== null && recentlyChecked(s, now) && (best === null || later(s.picture, best)))
                best = s.picture;
        const shown = has === null ? undefined : has.url === a.url ? own : has.url === a.larger ? larger : undefined;
        if (shown === undefined || best !== null && (later(best, has) || best.url === has.url && best.id > has.id))
            return best;
        return shown.picture !== null && shown.picture.id === has.id ? shown.picture : null;
    }

    // Whether a live agent is served from the picture of s or would be, waits or has waited with a picture of the smaller
    // map instead (agent.awaited), or has it checked under its own URL.
    function wanted(s, now) {
        for (const a of agents.values()) {
            if (!a.live)
                continue;
            const kept = a.has !== null && (a.has.id === s.picture.id || a.awaited === s.picture.id);
            if (kept || a.url === s.url && !shared(a.larger) || pictureFor(a, now) === s.picture)
                return true;
        }
        return false;
    }

    // --- What an answer means ---

    // The window in which it ends is checked, and a backoff is over.
    function checked(s, now) {
        s.failures = 0;
        s.retryAt = NaN;
        s.lastCheckWindow = windowIndex(now);
    }

    // The version held is the server's current one.
    function success(s, now) {
        checked(s, now);
        s.lastSuccessMs = now;
        s.bad = false;
    }

    function failure(s, now) {
        s.bad = true;
        s.failures += 1;
        s.retryAt = now + backoffMs(s.failures);
    }

    // The server has the version etag, which it need not have sent: the one held, or one that cannot be shown.
    function unchanged(s, etag, now) {
        if (s.picture !== null && s.picture.etag === etag) {
            s.etag = etag;
            success(s, now);
        } else if (etag === s.etag) {
            checked(s, now);
        } else {
            failure(s, now);
        }
    }

    // The version cannot be shown: its ETag is remembered, so that it is not transferred again.
    function unusable(s, etag, now) {
        if (etag !== "")
            s.etag = etag;
        s.bad = true;
        checked(s, now);
    }

    function keep(s, reply, text, now) {
        s.etag = reply.etag;
        if (s.picture !== null && s.picture.text === text) {
            s.picture.etag = reply.etag;
        } else {
            s.picture = {
                id: nextPictureId++,
                url: s.url,
                etag: reply.etag,
                text: text,
                packed: reply.outcome === "packed",
                width: reply.width,
                height: reply.height,
                arrived: windowIndex(now),
                successBefore: s.lastSuccessMs
            };
        }
        success(s, now);
    }

    // Drops the picture held; the ETag stays when it is that of a later version that cannot be shown.
    function dropPicture(s) {
        if (s.etag === s.picture.etag)
            s.etag = "";
        s.picture = null;
    }

    // --- The request in flight ---

    function stopTimer(f) {
        const a = agents.get(f.timer);
        f.timer = 0;
        if (a)
            a.cb.stopRequestTimer();
    }

    function armTimer(f, agent) {
        f.timer = agent.id;
        agent.cb.armRequestTimer(f.seq, agent.timeoutMs);
    }

    function start(owner) {
        const s = urls.get(owner.url), known = [];
        if (s.etag !== "")
            known.push(s.etag);
        if (s.picture !== null && s.picture.etag !== "" && s.picture.etag !== s.etag)
            known.push(s.picture.etag);
        const f = { seq: nextSeq++, url: s.url, larger: owner.larger, ifNoneMatch: s.etag, owner: owner.id, timer: 0,
            stage: "transfer", reply: null };
        inflight = f;
        s.gaveWay = false;
        requestLog.push({ method: "GET", url: f.url, ifNoneMatch: f.ifNoneMatch });
        armTimer(f, owner);
        owner.cb.startGet(f.seq, f.url, f.ifNoneMatch, known);
    }

    function abort(f) {
        stopTimer(f);
        f.stage = "aborting";
        agents.get(f.owner).cb.abortGet(f.seq);
    }

    // Whether the transfer f gives way to the larger map, which is asked for in its place: at most once per request of
    // that map.
    function givesWay(f, now) {
        if (!shared(f.larger))
            return false;
        const s = urls.get(f.larger);
        if (s.gaveWay || dueFor(firstActive(f.larger), now) > now)
            return false;
        s.gaveWay = true;
        return true;
    }

    // Aborts a transfer once no agent is active or a larger map is asked for instead, and keeps its time limit with an
    // active one.
    function reconcile(f, now) {
        if (f.stage !== "transfer")
            return;
        const next = firstActive();
        if (next === null || givesWay(f, now)) {
            abort(f);
            return;
        }
        const timer = agents.get(f.timer);
        if (!timer || !timer.active) {
            stopTimer(f);
            armTimer(f, next);
        }
    }

    // One evaluation at the instant now: reconcile the request in flight, drop pictures nobody needs, show the
    // held ones, start the most overdue check, re-arm the agents' timers.
    function step(now) {
        for (const s of urls.values())
            if (s.failures > 0 && s.retryAt > now + BACKOFF_MAX_MS)
                s.retryAt = now + backoffMs(s.failures);

        if (inflight !== null)
            reconcile(inflight, now);

        for (const s of urls.values())
            if (s.picture !== null && !recentlyChecked(s, now) && !(inflight !== null && inflight.url === s.url) && !wanted(s, now))
                dropPicture(s);

        // Paused views too: they load the picture now and show it with the update of the resume.
        for (const a of agents.values()) {
            const own = urls.get(a.url);
            if (a.live && own !== undefined && own.picture !== null && recentlyChecked(own, now))
                a.awaited = waits(a, now) ? own.picture.id : 0;
            const picture = a.live ? pictureFor(a, now) : null;
            if (picture === null)
                continue;
            const size = decodeSize(picture, picture.url === a.larger);
            if (a.has === null || a.has.id !== picture.id || a.has.decoded !== size.width) {
                a.has = { id: picture.id, url: picture.url, arrived: picture.arrived, decoded: size.width };
                a.cb.show(picture, size);
            }
        }

        if (inflight === null) {
            let best = null, bestDue = Infinity;
            for (const a of agents.values()) {
                if (!a.active || a.url === "" || shared(a.larger))
                    continue;
                const due = dueFor(a, now);
                if (due <= now && due < bestDue) {
                    best = a;
                    bestDue = due;
                }
            }
            if (best !== null)
                start(best);
        }

        for (const a of agents.values()) {
            let deadline = NaN;
            // Without a deadline a URL that is due waits for the request in flight, whose end evaluates again; one in
            // whose place the larger map is asked for has none either.
            if (a.active && a.url !== "" && !shared(a.larger) && !(inflight !== null && inflight.url === a.url)) {
                const due = dueFor(a, now);
                if (due > now)
                    deadline = due;
            }
            a.cb.armCheckTimer(deadline);
        }
        for (const a of agents.values())
            a.cb.changed();
    }

    return {
        /** Registers an agent with its callbacks; returns its id. */
        register(callbacks) {
            const id = nextAgentId++;
            agents.set(id, {
                id: id,
                cb: callbacks,
                url: "",
                larger: "",
                smaller: "",
                live: false,
                active: false,
                offsetMs: NaN,
                timeoutMs: GET_TIMEOUT_MS,
                has: null,
                awaited: 0
            });
            return id;
        },

        /**
         * Updates what an agent wants and shows, then evaluates at now. fields (any subset): url (the live map it
         * wants, "" for none), larger (the larger map whose picture serves it as well, "" for none; the same for all
         * agents with one url), smaller (the smaller map whose newer picture it keeps until its own map has been checked, ""
         * for none), live, active (live and not paused), offsetMs (check offset for a URL state it creates;
         * NaN = random), timeoutMs (time limit of a request), has (the live picture it shows or loads: { id, url,
         * arrived } as in show() and decoded, the width it is decoded at; null for none).
         */
        update(id, fields, now) {
            run(() => {
                const a = agents.get(id);
                if (!a)
                    return;
                Object.assign(a, fields);
                if (a.active && a.url !== "")
                    stateOf(a.url, a.offsetMs);
                step(now);
            });
        },

        /**
         * Removes an agent whose view is gone, and its request with it. The last one takes every picture along; the
         * window of a picture dropped is then unchecked, so that a view made later asks again.
         */
        unregister(id, now) {
            run(() => {
                if (!agents.delete(id))
                    return;
                if (inflight !== null && inflight.owner === id) {
                    stopTimer(inflight);
                    inflight = null;
                }
                if (agents.size > 0) {
                    step(now);
                    return;
                }
                for (const s of urls.values()) {
                    if (s.picture !== null) {
                        dropPicture(s);
                        s.lastCheckWindow = NaN;
                    }
                }
            });
        },

        /** Evaluates at now: the check timer fired, or the clock was re-based. */
        evaluate(now) {
            run(() => step(now));
        },

        /**
         * The owner's report on the request seq: { status (HTTP, 0 for none), etag ("" for none), outcome, width,
         * height }. outcome: "unchanged" (304, or the answer was one of the known versions), "packed" or "whole" (a
         * picture of width × height texels waits; pictureDone follows), "unusable" (a complete answer that cannot be
         * shown), "failed" or "aborted".
         */
        getDone(seq, reply, now) {
            run(() => {
                const f = inflight;
                if (f === null || f.seq !== seq || f.stage === "arrived")
                    return;
                stopTimer(f);
                if (reply.outcome === "packed" || reply.outcome === "whole") {
                    f.stage = "arrived";
                    f.reply = reply;
                    return;
                }
                inflight = null;
                const s = stateOf(f.url);
                if (reply.outcome === "unchanged") {
                    const etag = reply.status === 304 ? f.ifNoneMatch : reply.etag;
                    if (etag !== "")
                        unchanged(s, etag, now);
                    else
                        failure(s, now);
                } else if (reply.outcome === "unusable") {
                    unusable(s, reply.etag, now);
                } else if (f.stage === "transfer") {
                    failure(s, now);
                }
                step(now);
            });
        },

        /** The text (a data: URL) of the picture that getDone(seq, …) announced. */
        pictureDone(seq, text, now) {
            run(() => {
                const f = inflight;
                if (f === null || f.seq !== seq || f.stage !== "arrived")
                    return;
                inflight = null;
                keep(stateOf(f.url), f.reply, text, now);
                step(now);
            });
        },

        /** The picture id did not decode: its version cannot be shown. */
        undecodable(id, now) {
            run(() => {
                for (const s of urls.values()) {
                    if (s.picture !== null && s.picture.id === id) {
                        s.lastSuccessMs = s.picture.successBefore;
                        s.picture = null;
                        s.bad = true;
                    }
                }
                step(now);
            });
        },

        /** The real-time limit of the request seq passed: a failure, whatever its owner still answers. */
        timedOut(seq, now) {
            run(() => {
                if (inflight === null || inflight.seq !== seq || inflight.stage !== "transfer")
                    return;
                abort(inflight);
                failure(stateOf(inflight.url), now);
                step(now);
            });
        },

        /** Scheduler time of the last check of url that found the version held, or brought it; NaN before. */
        lastSuccessMs(url) {
            const s = urls.get(url);
            return s ? s.lastSuccessMs : NaN;
        },

        /**
         * Scheduler time of the last success of the map whose picture the agent shows or loads, or, while it has none, of
         * the one asked for on its behalf; NaN before, and for an unknown agent.
         */
        lastCheckMs(id) {
            const a = agents.get(id), s = a ? urls.get(a.has !== null ? a.has.url : requestedUrl(a)) : undefined;
            return s ? s.lastSuccessMs : NaN;
        },

        /** A copy of the per-URL state (tests, diagnostics), or null. */
        urlState(url) {
            const s = urls.get(url);
            return s ? Object.assign({}, s) : null;
        },

        /** The request in flight: { seq, url, owner, stage }, or null. */
        inFlight() {
            return inflight ? { seq: inflight.seq, url: inflight.url, owner: inflight.owner, stage: inflight.stage } : null;
        },

        /** Every request made by this hub, in order: { method, url, ifNoneMatch }. */
        requestLog: requestLog
    };
}

/** The engine-wide hub every CloudLayer uses. */
export const sharedHub = createHub();
