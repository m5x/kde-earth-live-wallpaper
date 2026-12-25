// SPDX-License-Identifier: MIT
//
// Clouds for Earth Live: the cloud modes, which live map a view shows, and the live-cloud fetch policy. The
// policy decides when a live cloud map is asked for (one conditional GET per 3-hour window), what an answer
// means, how long the picture made from it is kept, and which view shows it, for every view of one QML engine
// together (the hub). It reads no clock, does no I/O and uses no QML globals: CloudLayer.qml passes the
// scheduler's instant into every call and performs the requests the hub asks for in a worker
// (cloud-worker.mjs). See docs/clouds.md.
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
/** The live map of the views above CLOUD_FINE_ZOOM. */
export const RESOLUTION_FINE = "8192x4096";
/** The live map of all other views but the ISS views. */
export const RESOLUTION_DEFAULT = "4096x2048";
/** The live map of the ISS views. */
export const RESOLUTION_ISS = "2048x1024";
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

/** The live map for a view. view: { zoom, issView }, the zoom of its target camera and whether it is an ISS view. */
export function liveResolution(view) {
    return view.issView ? RESOLUTION_ISS : view.zoom > CLOUD_FINE_ZOOM ? RESOLUTION_FINE : RESOLUTION_DEFAULT;
}

/** Whether the live map at url is packed (cloudpack.mjs) before it is shown: every map but that of the ISS views. */
export function isPackedMap(url) {
    return !url.endsWith(liveImageUrl("/", RESOLUTION_ISS));
}

/**
 * Whether the live map at url, packed or not, takes about as much graphics memory as a whole 4096x2048 map: the
 * packed 8192x4096 map, and any map of that size or the next one down that is shown unpacked.
 */
export function isLargeMap(url, packed) {
    return url.endsWith(liveImageUrl("/", RESOLUTION_FINE)) || !packed && url.endsWith(liveImageUrl("/", RESOLUTION_DEFAULT));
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
 * view wants. held tells whether a picture of it is held.
 * - after n > 0 consecutive failures: s.retryAt;
 * - else, when no check of it was completed in the current window and no picture of it is held: now;
 * - else the offset into the window after the last checked one. A window the clock has moved back into
 *   (lastCheckWindow above the current one) counts as unchecked.
 * s: { offsetMs, failures, retryAt, lastCheckWindow (NaN before the first check) }.
 */
export function dueTime(s, now, held) {
    if (s.failures > 0)
        return s.retryAt;
    const current = windowIndex(now);
    const checkedNow = isFinite(s.lastCheckWindow) && s.lastCheckWindow === current;
    if (!checkedNow && !held)
        return now;
    const base = isFinite(s.lastCheckWindow) && s.lastCheckWindow <= current ? s.lastCheckWindow : current - 1;
    return windowStart(base + 1) + s.offsetMs;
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
 *   show(picture)              show the picture { id, url, etag, text, packed, width, height }
 *   armRequestTimer(seq, ms)   real-time limit of the request seq; report timedOut(seq, …)
 *   stopRequestTimer()
 *   armCheckTimer(deadline)    evaluate(…) again at the scheduler instant deadline; NaN stops
 *   changed()                  the hub's state for the agent changed (lastSuccessMs)
 *
 * An agent is live while its view shows the Earth with live clouds, and active while it is live and not paused.
 * At most one request is in flight per hub, performed by one agent, its owner; it goes on as long as any agent is
 * active, whatever that agent wants, and its owner may have left live mode. The picture of each URL is held until no
 * live agent wants it and its last check is more than a window old, or until the last agent is gone. Every request
 * carries a sequence id; reports with a stale id are ignored. options.random replaces Math.random for the offset
 * draws.
 */
export function createHub(options) {
    const random = options && options.random ? options.random : Math.random;
    const urls = new Map();       // image URL → per-URL state
    const agents = new Map();     // agent id → agent record (insertion order = id order)
    const requestLog = [];        // { method, url, ifNoneMatch } of every request made
    const queue = [];
    let busy = false;
    let nextAgentId = 1;
    let nextSeq = 1;
    let nextPictureId = 1;
    // The request in flight: { seq, url, ifNoneMatch, owner, timer (the agent whose timer limits it, 0 for none),
    // stage: "transfer", "aborting" (until the owner answers) or "arrived" (until the picture's text is there),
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

    function wantedLive(url) {
        for (const a of agents.values())
            if (a.live && a.url === url)
                return true;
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
    }

    function failure(s, now) {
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

    function start(s) {
        const owner = firstActive(s.url), known = [];
        if (s.etag !== "")
            known.push(s.etag);
        if (s.picture !== null && s.picture.etag !== "" && s.picture.etag !== s.etag)
            known.push(s.picture.etag);
        const f = { seq: nextSeq++, url: s.url, ifNoneMatch: s.etag, owner: owner.id, timer: 0, stage: "transfer", reply: null };
        inflight = f;
        requestLog.push({ method: "GET", url: f.url, ifNoneMatch: f.ifNoneMatch });
        armTimer(f, owner);
        owner.cb.startGet(f.seq, f.url, f.ifNoneMatch, known);
    }

    function abort(f) {
        stopTimer(f);
        f.stage = "aborting";
        agents.get(f.owner).cb.abortGet(f.seq);
    }

    // Aborts a transfer once no agent is active, and keeps its time limit with an active one.
    function reconcile(f) {
        if (f.stage !== "transfer")
            return;
        const next = firstActive();
        if (next === null) {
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
            reconcile(inflight);

        for (const s of urls.values())
            if (s.picture !== null && !recentlyChecked(s, now) && !wantedLive(s.url) && !(inflight !== null && inflight.url === s.url))
                dropPicture(s);

        // Paused views too: they load the picture now and show it with the update of the resume.
        for (const a of agents.values()) {
            const s = a.live ? urls.get(a.url) : undefined;
            if (s && s.picture !== null && a.has !== s.picture.id && recentlyChecked(s, now)) {
                a.has = s.picture.id;
                a.cb.show(s.picture);
            }
        }

        if (inflight === null) {
            let best = null, bestDue = Infinity;
            for (const s of urls.values()) {
                if (firstActive(s.url) === null)
                    continue;
                const due = dueTime(s, now, s.picture !== null);
                if (due <= now && due < bestDue) {
                    best = s;
                    bestDue = due;
                }
            }
            if (best !== null)
                start(best);
        }

        for (const a of agents.values()) {
            let deadline = NaN;
            // Without a deadline a URL that is due waits for the request in flight, whose end evaluates again.
            if (a.active && a.url !== "" && !(inflight !== null && inflight.url === a.url)) {
                const s = stateOf(a.url, a.offsetMs), due = dueTime(s, now, s.picture !== null);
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
                live: false,
                active: false,
                offsetMs: NaN,
                timeoutMs: GET_TIMEOUT_MS,
                has: 0
            });
            return id;
        },

        /**
         * Updates what an agent wants and shows, then evaluates at now. fields (any subset): url (the live map it
         * wants, "" for none), live, active (live and not paused), offsetMs (check offset for a URL state it
         * creates; NaN = random), timeoutMs (time limit of a request), has (the id of the live picture it shows or
         * loads, 0 for none).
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
