// SPDX-License-Identifier: MIT
//
// Clouds for Earth Live: the cloud modes and the live-cloud fetch policy. The policy decides
// when the live cloud map is checked (a HEAD request for its ETag), when a new version is
// loaded, and when the current window's version is loaded again for a view that holds no
// live map (a reload), for every view of one QML engine together (the hub). It reads no clock, does no
// I/O and uses no QML globals: CloudLayer.qml passes the scheduler's instant into every call
// and performs the requests the hub asks for through the callbacks it registered. See
// docs/clouds.md.
//
// The live cloud maps come from https://clouds.matteason.co.uk
// (github.com/matteason/live-cloud-maps). The resolution rule for close views (zoom above
// 1.5) and the backoff (1, 2, 4 … at most 60 minutes) are those of Earth Now's
// wantedCloudRes and loadLiveClouds (https://github.com/Hensobo/earth-now, commit
// 3688d667ab5c31df7db08966ccb49c839b381006, web/index.html), Copyright (c) 2026 Henning
// Sobota, MIT License; full text in the repository's LICENSE file.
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

// --- Live map URLs --------------------------------------------------------------------

/** Base URL of the live cloud maps; the image is <base><resolution>/clouds.jpg. */
export const LIVE_BASE_URL = "https://clouds.matteason.co.uk/images/";
/** Resolution of the live map for most views. */
export const RESOLUTION_DEFAULT = "2048x1024";
/** Resolution of the live map for close views. */
export const RESOLUTION_CLOSE = "4096x2048";
/** Zoom above which a view is close (upstream's cfg.zoom > 1.5). */
export const CLOSE_ZOOM = 1.5;

/** The live cloud map of the given resolution: a three-component JPEG with equal red, green and blue. */
export function liveImageUrl(base, resolution) {
    return String(base) + resolution + "/clouds.jpg";
}

/** The live map resolution for a view's zoom. */
export function liveResolutionForZoom(zoom) {
    return zoom > CLOSE_ZOOM ? RESOLUTION_CLOSE : RESOLUTION_DEFAULT;
}

/**
 * The URL an Image loads for one version of a live map: the image URL with the ETag in the
 * fragment. HTTP never sends the fragment, so the server sees the plain image path, while
 * Qt Quick's pixmap cache (keyed by the full URL) shares one load among all Images that
 * show the same version and starts a new load only when the ETag changes.
 */
export function versionUrl(imageUrl, etag) {
    return imageUrl + "#v=" + encodeURIComponent(etag);
}

// --- Policy constants -----------------------------------------------------------------

const MINUTE_MS = 60 * 1000;

/** The live maps change every three hours: at most one scheduled check per window. */
export const WINDOW_MS = 3 * 60 * MINUTE_MS;
/** First retry delay after a failure (upstream: 1 minute). */
export const BACKOFF_BASE_MS = MINUTE_MS;
/** Longest retry delay (upstream: 60 minutes). */
export const BACKOFF_MAX_MS = 60 * MINUTE_MS;
/** Real-time limit of a HEAD request. */
export const HEAD_TIMEOUT_MS = 30 * 1000;
/** Real-time limit of loading a map (GET). */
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
 * When the map with state s is due for its next check, at the instant now, for a URL that
 * at least one active view wants. shown tells whether any view shows a live version of it.
 * - after n > 0 consecutive failures: s.retryAt;
 * - else, when no check of it has happened in the current window and no view shows a live
 *   version of it: now;
 * - else the offset into the window after the last checked one. A window the clock has moved
 *   back into (lastCheckWindow above the current one) counts as unchecked.
 * s: { offsetMs, failures, retryAt, lastCheckWindow (NaN before the first check) }.
 * For a view that holds no live map at all, a reload (reloadDue) takes precedence over the
 * last rule.
 */
export function dueTime(s, now, shown) {
    if (s.failures > 0)
        return s.retryAt;
    const current = windowIndex(now);
    const checkedNow = isFinite(s.lastCheckWindow) && s.lastCheckWindow === current;
    if (!checkedNow && !shown)
        return now;
    const base = isFinite(s.lastCheckWindow) && s.lastCheckWindow <= current ? s.lastCheckWindow : current - 1;
    return windowStart(base + 1) + s.offsetMs;
}

/**
 * Whether the map with state s is due for a reload at the instant now: one GET of the version
 * the current window's check found (s.etag), without a HEAD. True exactly when no failure
 * backoff runs, the current window had its successful check (the same equality rule as in
 * dueTime, so a window the clock has moved back into stays unchecked), bare is true (an
 * active view that wants the URL holds no live map at all and loads none: a view switched
 * back to live clouds, or resumed while it shows the bundled map) and shown is false (no
 * view shows a live version of the URL; otherwise that version is shared with no request).
 * s: { failures, etag ("" before a successful HEAD), lastCheckWindow }.
 */
export function reloadDue(s, now, bare, shown) {
    return s.failures === 0 && s.etag !== "" && isFinite(s.lastCheckWindow)
        && s.lastCheckWindow === windowIndex(now) && bare && !shown;
}

// --- Hub ------------------------------------------------------------------------------

/**
 * The live-cloud state machine for all views of one engine. Each view (agent) registers
 * callbacks and keeps the hub informed of what it wants; the hub decides every request:
 *
 *   startHead(seq, url)        send a HEAD request for url; report headDone(seq, …)
 *   abortHead()                abort the agent's HEAD request
 *   loadVersion(seq, vurl, url, etag)
 *                              load vurl (version etag of the map url) into the back image;
 *                              report loadDone(id, seq, ok, …)
 *   dropLoad()                 clear the back image (cancels its load)
 *   armRequestTimer(seq, ms)   real-time limit of the request seq; report timedOut(seq, …)
 *   stopRequestTimer()
 *   armCheckTimer(deadline)    evaluate(…) again at the scheduler instant deadline; NaN stops
 *   changed()                  the hub's state for the agent changed (lastSuccessMs)
 *
 * A request is a check (HEAD, then a GET when the ETag names a version some active agent
 * does not show) or a reload (a GET of the current window's version for agents that hold no
 * live map; see reloadDue). Every dispatch carries a sequence id; reports with a stale id are
 * ignored. At most one request is in flight per hub. options.random replaces Math.random for
 * the offset draws.
 */
export function createHub(options) {
    const random = options && options.random ? options.random : Math.random;
    const urls = new Map();       // image URL → per-URL state
    const agents = new Map();     // agent id → agent record (insertion order = id order)
    const requestLog = [];        // { method, url } of every request dispatched
    const queue = [];
    let busy = false;
    let nextAgentId = 1;
    let nextSeq = 1;
    let inflight = null;          // { seq, kind: "head" | "get", url, etag, owner, pending, reload }

    // Callbacks may report synchronously (a cached image is ready at once); such reports
    // are queued and handled after the current step.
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
                failTime: NaN,
                retryAt: NaN,
                lastCheckWindow: NaN,
                lastSuccessMs: NaN,
                etag: ""
            };
            urls.set(url, s);
        }
        return s;
    }

    function activeWanters(url) {
        const result = [];
        for (const a of agents.values())
            if (a.active && a.url === url)
                result.push(a);
        return result;
    }

    function shows(a, url, etag) {
        return a.shownUrl === url && a.shownEtag !== "" && (etag === undefined || a.shownEtag === etag);
    }

    function shownByAny(url, etag) {
        for (const a of agents.values())
            if (shows(a, url, etag))
                return true;
        return false;
    }

    // A successful check or reload marks the window it ends in as checked.
    function success(s, now) {
        s.failures = 0;
        s.failTime = NaN;
        s.retryAt = NaN;
        s.lastSuccessMs = now;
        s.lastCheckWindow = windowIndex(now);
    }

    function failure(s, now) {
        s.failures += 1;
        s.failTime = now;
        s.retryAt = now + backoffMs(s.failures);
    }

    function dispatchLoad(a, seq, url, etag) {
        a.pendingSeq = seq;
        a.pendingUrl = url;
        a.pendingEtag = etag;
        a.cb.loadVersion(seq, versionUrl(url, etag), url, etag);
    }

    function dropPending(a) {
        a.pendingSeq = 0;
        a.cb.dropLoad();
    }

    // Aborts the request in flight; an aborted attempt is neither a check nor a failure.
    function abortInflight() {
        const f = inflight;
        inflight = null;
        const owner = agents.get(f.owner);
        if (owner)
            owner.cb.stopRequestTimer();
        if (f.kind === "head") {
            if (owner)
                owner.cb.abortHead();
        } else {
            for (const id of f.pending) {
                const a = agents.get(id);
                if (a && a.pendingSeq === f.seq)
                    dropPending(a);
            }
        }
    }

    function startCheck(url) {
        const wanters = activeWanters(url);
        if (wanters.length === 0)
            return;
        const owner = wanters[0];
        const seq = nextSeq++;
        inflight = { seq: seq, kind: "head", url: url, etag: "", owner: owner.id, pending: null, reload: false };
        requestLog.push({ method: "HEAD", url: url });
        owner.cb.armRequestTimer(seq, owner.headTimeoutMs);
        owner.cb.startHead(seq, url);
    }

    function startGet(url, etag, need, reload) {
        const seq = nextSeq++;
        const owner = need[0];
        inflight = { seq: seq, kind: "get", url: url, etag: etag, owner: owner.id, pending: new Set(need.map(a => a.id)),
            reload: !!reload };
        requestLog.push({ method: "GET", url: versionUrl(url, etag) });
        owner.cb.armRequestTimer(seq, owner.getTimeoutMs);
        for (const a of need)
            dispatchLoad(a, seq, url, etag);
    }

    // Keeps the request in flight consistent with the agents: aborted when no active agent
    // wants its URL; a HEAD whose owner paused or left is aborted and sent again for an
    // active agent; a GET drops agents that paused or left, joins active agents that want
    // the version and moves its time limit to an agent that still loads it.
    function reconcile(now) {
        const f = inflight;
        const wanters = activeWanters(f.url);
        if (wanters.length === 0) {
            abortInflight();
            return;
        }
        if (f.kind === "head") {
            const owner = agents.get(f.owner);
            if (!owner || !owner.active || owner.url !== f.url) {
                abortInflight();
                startCheck(f.url);
            }
            return;
        }
        for (const id of Array.from(f.pending)) {
            const a = agents.get(id);
            if (!a || !a.active || a.url !== f.url || a.pendingSeq !== f.seq) {
                if (a && a.pendingSeq === f.seq)
                    dropPending(a);
                f.pending.delete(id);
            }
        }
        for (const a of wanters) {
            if (!f.pending.has(a.id) && !shows(a, f.url, f.etag)) {
                f.pending.add(a.id);
                dispatchLoad(a, f.seq, f.url, f.etag);
            }
        }
        if (f.pending.size === 0) {
            // Every active agent that wants the URL shows the version already.
            const owner = agents.get(f.owner);
            if (owner)
                owner.cb.stopRequestTimer();
            inflight = null;
            success(stateOf(f.url), now);
            return;
        }
        if (!f.pending.has(f.owner)) {
            const old = agents.get(f.owner);
            if (old)
                old.cb.stopRequestTimer();
            const owner = agents.get(f.pending.values().next().value);
            f.owner = owner.id;
            owner.cb.armRequestTimer(f.seq, owner.getTimeoutMs);
        }
    }

    // Whether an active agent that wants url holds no live map at all and loads none.
    function bareWanter(url) {
        for (const a of agents.values())
            if (a.active && a.url === url && a.shownEtag === "" && a.pendingSeq === 0)
                return true;
        return false;
    }

    // One evaluation at the instant now: reconcile the request in flight, drop loads nobody
    // needs, share shown versions, start the most overdue check or a reload (due at now),
    // re-arm the agents' timers.
    function step(now) {
        for (const s of urls.values())
            if (s.failures > 0 && s.retryAt > now + BACKOFF_MAX_MS)
                s.retryAt = now + backoffMs(s.failures);

        if (inflight)
            reconcile(now);

        for (const a of agents.values()) {
            const inFlightLoad = inflight && inflight.kind === "get" && a.pendingSeq === inflight.seq;
            if (a.pendingSeq !== 0 && !inFlightLoad && (!a.active || a.pendingUrl !== a.url))
                dropPending(a);
        }

        // Sharing: an active agent that does not show the newest shown version of its URL
        // loads the version another agent shows; the image is then a cache hit, no request.
        for (const a of agents.values()) {
            if (!a.active || a.url === "" || a.pendingSeq !== 0)
                continue;
            if (inflight && inflight.url === a.url)
                continue;
            const s = stateOf(a.url, a.offsetMs);
            let etag = "";
            if (s.etag !== "" && shownByAny(a.url, s.etag))
                etag = s.etag;
            else if (!shows(a, a.url))
                for (const other of agents.values())
                    if (shows(other, a.url)) {
                        etag = other.shownEtag;
                        break;
                    }
            if (etag !== "" && !shows(a, a.url, etag) && a.shareFailed !== versionUrl(a.url, etag))
                dispatchLoad(a, nextSeq++, a.url, etag);
        }

        if (!inflight) {
            let best = null, bestDue = Infinity, bestReload = false;
            for (const s of urls.values()) {
                if (activeWanters(s.url).length === 0)
                    continue;
                const shown = shownByAny(s.url);
                const reload = reloadDue(s, now, bareWanter(s.url), shown);
                const due = reload ? now : dueTime(s, now, shown);
                if (due <= now && due < bestDue) {
                    best = s;
                    bestDue = due;
                    bestReload = reload;
                }
            }
            if (best && bestReload)
                startGet(best.url, best.etag, activeWanters(best.url).filter(a => !shows(a, best.url, best.etag)), true);
            else if (best)
                startCheck(best.url);
        }

        for (const a of agents.values()) {
            let deadline = NaN;
            if (a.active && a.url !== "" && !(inflight && inflight.url === a.url)) {
                // A URL due by reload waits for the request in flight, whose end evaluates again.
                const s = stateOf(a.url, a.offsetMs);
                const shown = shownByAny(a.url);
                const due = dueTime(s, now, shown);
                if (due > now && !reloadDue(s, now, bareWanter(a.url), shown))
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
                active: false,
                offsetMs: NaN,
                headTimeoutMs: HEAD_TIMEOUT_MS,
                getTimeoutMs: GET_TIMEOUT_MS,
                shownUrl: "",
                shownEtag: "",
                pendingSeq: 0,
                pendingUrl: "",
                pendingEtag: "",
                shareFailed: ""
            });
            return id;
        },

        /**
         * Updates what an agent wants and shows, then evaluates at now. fields (any subset):
         * url (the live map it wants, "" for none), active (live mode and not paused),
         * offsetMs (check offset for a URL state it creates; NaN = random), headTimeoutMs,
         * getTimeoutMs, shownUrl and shownEtag (its front image; "" when not live).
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

        /** Removes an agent (the agent has stopped its own request and timers). */
        unregister(id, now) {
            run(() => {
                if (!agents.delete(id))
                    return;
                if (inflight || agents.size > 0)
                    step(now);
            });
        },

        /** Evaluates at now: the check timer fired, or the clock was re-based. */
        evaluate(now) {
            run(() => step(now));
        },

        /** A HEAD request finished: HTTP status (0 = network error) and its ETag header. */
        headDone(seq, status, etag, now) {
            run(() => {
                if (!inflight || inflight.seq !== seq || inflight.kind !== "head")
                    return;
                const f = inflight;
                inflight = null;
                const owner = agents.get(f.owner);
                if (owner)
                    owner.cb.stopRequestTimer();
                const s = stateOf(f.url);
                const tag = etag ? String(etag) : "";
                if (status >= 200 && status < 300 && tag !== "") {
                    s.etag = tag;
                    const need = activeWanters(f.url).filter(a => !shows(a, f.url, tag));
                    if (need.length === 0)
                        success(s, now);
                    else
                        startGet(f.url, tag, need);
                } else {
                    failure(s, now);
                }
                step(now);
            });
        },

        /** The agent's back image finished loading the version seq: ok = Ready, else Error. */
        loadDone(id, seq, ok, now) {
            run(() => {
                const a = agents.get(id);
                if (!a || a.pendingSeq !== seq || seq === 0)
                    return;
                a.pendingSeq = 0;
                if (ok) {
                    a.shownUrl = a.pendingUrl;
                    a.shownEtag = a.pendingEtag;
                    a.shareFailed = "";
                }
                if (inflight && inflight.seq === seq) {
                    const f = inflight;
                    f.pending.delete(id);
                    inflight = null;
                    const owner = agents.get(f.owner);
                    if (owner)
                        owner.cb.stopRequestTimer();
                    if (ok) {
                        // The other agents load the same cached image; their reports follow.
                        success(stateOf(f.url), now);
                    } else {
                        for (const other of f.pending) {
                            const b = agents.get(other);
                            if (b && b.pendingSeq === seq)
                                dropPending(b);
                        }
                        failure(stateOf(f.url), now);
                    }
                } else if (!ok) {
                    a.shareFailed = versionUrl(a.pendingUrl, a.pendingEtag);
                }
                step(now);
            });
        },

        /** The real-time limit of the request seq passed. */
        timedOut(seq, now) {
            run(() => {
                if (!inflight || inflight.seq !== seq)
                    return;
                const url = inflight.url;
                abortInflight();
                failure(stateOf(url), now);
                step(now);
            });
        },

        /** Scheduler time of the last successful check of url; NaN before. */
        lastSuccessMs(url) {
            const s = urls.get(url);
            return s ? s.lastSuccessMs : NaN;
        },

        /** A copy of the per-URL state (tests, diagnostics), or null. */
        urlState(url) {
            const s = urls.get(url);
            return s ? Object.assign({}, s) : null;
        },

        /** The request in flight: { seq, kind, url, etag, owner, reload }, or null. */
        inFlight() {
            return inflight ? { seq: inflight.seq, kind: inflight.kind, url: inflight.url, etag: inflight.etag, owner: inflight.owner,
                reload: inflight.reload } : null;
        },

        /** Every request dispatched by this hub, in order: { method, url }. */
        requestLog: requestLog
    };
}

/** The engine-wide hub every CloudLayer uses. */
export const sharedHub = createHub();
