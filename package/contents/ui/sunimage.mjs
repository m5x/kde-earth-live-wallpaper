// SPDX-License-Identifier: MIT
//
// The live image of the Sun for Earth Live: the fetch policy for NASA's latest SDO picture of the
// Sun's disc (the HMI continuum image, 1024 × 1024), the limb rule that finds the disc in it, and
// the agent that decides every request for all views of one QML engine. One conditional GET per
// check interval (If-None-Match and If-Modified-Since; the server answers 304 without a body when
// nothing changed), a random offset per process inside each interval, failures back off from 1 to
// 60 minutes, no disk cache. It reads no clock, does no I/O and uses no QML globals:
// SunImageLayer.qml passes the scheduler's instant into every call and performs the requests and
// the readback of the image's middle row that the agent asks for, through the callbacks it
// registered. See docs/sun-image.md.
//
// The image is published by NASA's Solar Dynamics Observatory
// (https://sdo.gsfc.nasa.gov/assets/img/latest/latest_1024_HMIIC.jpg). Credit requested by SDO:
// "Courtesy of NASA/SDO and the AIA, EVE, and HMI science teams."
//
// The limb rule (the first pixel with R + G ≥ 60 from either side of the middle row; the image is
// used only when that span exceeds 40 % of the width) and the disc's centre and radius are those of
// Earth Now's loadSdo (https://github.com/Hensobo/earth-now, commit
// 3688d667ab5c31df7db08966ccb49c839b381006, web/index.html), Copyright (c) 2026 Henning Sobota,
// MIT License; full text in the repository's LICENSE file. The backoff and the GET time limit are
// the live clouds' (clouds.mjs).
//
// The file is an ECMAScript module that Node imports natively and QML imports with
// `import "sunimage.mjs" as SunImage`. No top-level await, no `import.meta`. QML evaluates a module
// once per engine, so `sharedAgent` is shared by every view of the engine.

import { backoffMs, BACKOFF_MAX_MS, GET_TIMEOUT_MS } from "./clouds.mjs";

const freeze = Object.freeze;
const MINUTE_MS = 60 * 1000;

// --- The image --------------------------------------------------------------------------

/** NASA's latest SDO HMI continuum image of the Sun, 1024 × 1024 JPEG. */
export const IMAGE_URL = "https://sdo.gsfc.nasa.gov/assets/img/latest/latest_1024_HMIIC.jpg";
/** The MIME type of the image, for its data: URL. */
export const IMAGE_MIME = "image/jpeg";

// --- Settings -----------------------------------------------------------------------------

/** The check intervals the settings offer, minutes. */
export const CHECK_INTERVALS_MIN = freeze([30, 60, 180]);
/** The default check interval, minutes (SDO publishes a new image every 30 minutes). */
export const DEFAULT_CHECK_INTERVAL_MIN = 30;

/** The interval in effect: a member of CHECK_INTERVALS_MIN, anything else acts as the default. */
export function effectiveCheckIntervalMin(value) {
    return typeof value === "number" && CHECK_INTERVALS_MIN.indexOf(value) >= 0 ? value : DEFAULT_CHECK_INTERVAL_MIN;
}

// --- Policy constants ---------------------------------------------------------------------

/** Real-time limit of a GET, ms: the live clouds' GET limit (clouds.mjs GET_TIMEOUT_MS). */
export const REQUEST_TIMEOUT_MS = GET_TIMEOUT_MS;

/** Index of the window of intervalMin minutes containing t (ms since the Unix epoch; UTC-aligned). */
export function windowIndex(t, intervalMin) {
    return Math.floor(t / (intervalMin * MINUTE_MS));
}

/** Start of window i of intervalMin minutes, ms since the Unix epoch. */
export function windowStart(i, intervalMin) {
    return i * intervalMin * MINUTE_MS;
}

/**
 * The check offset within each window of intervalMin minutes, in [0, interval): floor(fraction ·
 * interval) for the process's fraction in [0, 1), so a changed interval keeps the offset's
 * relative place; offsetMs, when finite, replaces it (tests), taken modulo the interval.
 */
export function checkOffsetMs(fraction, intervalMin, offsetMs) {
    const w = intervalMin * MINUTE_MS;
    if (isFinite(offsetMs))
        return ((offsetMs % w) + w) % w;
    return Math.min(w - 1, Math.max(0, Math.floor(fraction * w)));
}

/**
 * When the image is due for its next check at the instant now, for windows of intervalMin minutes
 * and the offset offsetMs into each window:
 * 1. after n > 0 consecutive failures: s.retryAt;
 * 2. else, when nothing is held (no image and no validators: at start-up, after a failure, after
 *    the last view left): now, an unconditional GET;
 * 3. else the offset into the window after the last checked one (the window of s.lastCheckMs). A
 *    window the clock has moved back into (the last check lies in a later window) counts as
 *    unchecked.
 * s: { failures, retryAt, lastCheckMs (NaN before the first check), held }.
 */
export function dueTime(s, now, intervalMin, offsetMs) {
    if (s.failures > 0)
        return s.retryAt;
    if (!s.held)
        return now;
    const current = windowIndex(now, intervalMin);
    const last = isFinite(s.lastCheckMs) ? windowIndex(s.lastCheckMs, intervalMin) : current - 1;
    const base = last <= current ? last : current - 1;
    return windowStart(base + 1, intervalMin) + offsetMs;
}

/**
 * The conditional headers for the validators of the image held ({ etag, lastModified }; "" for
 * one the server did not send): If-None-Match and If-Modified-Since, each only when known.
 */
export function conditionalHeaders(validators) {
    const headers = {};
    if (validators && validators.etag)
        headers["If-None-Match"] = validators.etag;
    if (validators && validators.lastModified)
        headers["If-Modified-Since"] = validators.lastModified;
    return headers;
}

// --- The disc -------------------------------------------------------------------------------

/** A pixel is on the disc when its red plus green reaches this (upstream's 60). */
export const LIMB_THRESHOLD = 60;
/** The disc is plausible when its span on the middle row exceeds this share of the width (upstream's 0.4). */
export const PLAUSIBLE_SPAN = 0.4;

/**
 * The limb on one RGBA row (array-like, 4 bytes per pixel, width pixels), by upstream's rule: l
 * runs from the left while l < width / 2 and the pixel's R + G < 60, r from the right while
 * r > width / 2 and R + G < 60. Returns { l, r }.
 */
export function findLimb(rgba, width) {
    const half = width / 2;
    let l = 0;
    while (l < half && rgba[l * 4] + rgba[l * 4 + 1] < LIMB_THRESHOLD)
        l++;
    let r = width - 1;
    while (r > half && rgba[r * 4] + rgba[r * 4 + 1] < LIMB_THRESHOLD)
        r--;
    return { l: l, r: r };
}

/**
 * The disc of an image width pixels wide whose middle row has the limb at l and r (upstream's
 * sdoCenter, sdoRadius, hasSdo): { center: [u, v], radius (uv of the width), plausible }. The
 * centre's v is the middle row, 0.5.
 */
export function discFromLimb(l, r, width) {
    return {
        center: [(l + r) / 2 / width, 0.5],
        radius: (r - l) / 2 / width,
        plausible: r - l > PLAUSIBLE_SPAN * width
    };
}

/**
 * The largest v the disc of an image width × height may be sampled at: the centre of the last
 * texel row inside the disc, so that bilinear filtering never reaches the row below it (where SDO
 * burns its caption). The disc reaches down to y = (0.5 + radius · width / height) · height pixels
 * from the top; the last row whose centre lies inside is floor(y − 0.5), its centre v
 * (floor(y − 0.5) + 0.5) / height. At most 1.
 */
export function maxV(disc, width, height) {
    const y = (0.5 + disc.radius * width / height) * height;
    return Math.min(1, (Math.floor(y - 0.5) + 0.5) / height);
}

/**
 * The disc of one image from its middle row: { center, radius, maxV, plausible, width, height }.
 * rgba is the row at y = height >> 1 (as upstream reads it).
 */
export function discOfRow(rgba, width, height) {
    const limb = findLimb(rgba, width);
    const disc = discFromLimb(limb.l, limb.r, width);
    return {
        center: disc.center,
        radius: disc.radius,
        maxV: maxV(disc, width, height),
        plausible: disc.plausible,
        width: width,
        height: height
    };
}

/** The disc of no image: radius 0, not plausible. */
export const NO_DISC = freeze({ center: freeze([0.5, 0.5]), radius: 0, maxV: 1, plausible: false, width: 0, height: 0 });

// --- Base64 ----------------------------------------------------------------------------------

const ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
const PAD = 61; // "="
const CHUNK = 8192;

/**
 * Base64 of bytes (a Uint8Array or array-like of byte values): character codes collected in an
 * array and turned into text 8192 at a time with String.fromCharCode.apply (in Qt's V4 engine about
 * four times as fast as joining per-group strings; a typed array as apply's argument does not work
 * there).
 */
export function base64(bytes) {
    const codes = [];
    for (let k = 0; k < 64; k++)
        codes.push(ALPHABET.charCodeAt(k));
    const n = bytes.length;
    const parts = [];
    let out = [];
    let i = 0;
    for (; i + 2 < n; i += 3) {
        const v = (bytes[i] << 16) | (bytes[i + 1] << 8) | bytes[i + 2];
        out.push(codes[(v >> 18) & 63], codes[(v >> 12) & 63], codes[(v >> 6) & 63], codes[v & 63]);
        if (out.length >= CHUNK) {
            parts.push(String.fromCharCode.apply(null, out));
            out = [];
        }
    }
    if (i < n) {
        const two = i + 1 < n;
        const v = (bytes[i] << 16) | ((two ? bytes[i + 1] : 0) << 8);
        out.push(codes[(v >> 18) & 63], codes[(v >> 12) & 63], two ? codes[(v >> 6) & 63] : PAD, PAD);
    }
    if (out.length > 0)
        parts.push(String.fromCharCode.apply(null, out));
    return parts.join("");
}

/** A data: URL of bytes with the MIME type mime. */
export function dataUrl(bytes, mime) {
    return "data:" + mime + ";base64," + base64(bytes);
}

// --- Agent -----------------------------------------------------------------------------------

/**
 * The live-image state machine for all views of one engine. Each view registers callbacks and keeps
 * the agent informed of what it wants; the agent decides every request:
 *
 *   startGet(seq, url, headers)  send a GET of url with the headers; report getDone(seq, …)
 *   abortGet()                   abort the view's GET
 *   findDisc(seq, dataUrl)       decode the image and read its disc; report loadDone(seq, …)
 *   cancelFind()                 forget the decode in progress
 *   show(version)                show version { dataUrl, disc }, or the procedural Sun for null
 *   armRequestTimer(seq, ms)     real-time limit of the request seq; report timedOut(seq, …)
 *   stopRequestTimer()
 *   armCheckTimer(deadline)      evaluate(…) again at the scheduler instant deadline; NaN stops
 *   changed()                    the agent's state for the view changed (lastSuccessMs, shown)
 *
 * A view reports { url, joined, active, intervalMin, offsetMs, timeoutMs }: joined while the Sun is
 * shown with the live image on (it wants the image and shows it), active while joined and not
 * paused (only then is a request sent for it). Per URL the agent holds the image (version), its
 * validators, the failures and the last check; the interval in effect is the shortest of the active
 * views wanting the URL. At most one request is in flight; every dispatch carries a sequence id and
 * reports with a stale id are ignored. A request nobody active wants any more is aborted; an
 * aborted attempt is neither a check nor a failure. When the last joined view of a URL leaves, its
 * image and validators are released. options.random replaces Math.random for the process's offset
 * fraction.
 */
export function createAgent(options) {
    const random = options && options.random ? options.random : Math.random;
    const urls = new Map();       // URL → per-URL state
    const views = new Map();      // view id → view record (insertion order = id order)
    const requestLog = [];        // { method, url, headers } of every request dispatched
    const queue = [];
    let busy = false;
    let nextViewId = 1;
    let nextSeq = 1;
    let fraction = NaN;
    // { seq, url, owner, stage: "get" | "decode", dataUrl, validators }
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

    function processFraction() {
        if (!isFinite(fraction))
            fraction = random();
        return fraction;
    }

    function stateOf(url, offsetMs) {
        let s = urls.get(url);
        if (!s) {
            s = {
                url: url,
                offsetMs: isFinite(offsetMs) ? offsetMs : NaN,
                failures: 0,
                retryAt: NaN,
                lastCheckMs: NaN,
                lastSuccessMs: NaN,
                validators: { etag: "", lastModified: "" },
                version: null,
                // The last check answered with a picture without a plausible disc (held like an image,
                // so that a server sending no validators is not asked again before the next window).
                noDisc: false
            };
            urls.set(url, s);
        }
        return s;
    }

    function held(s) {
        return s.version !== null || s.noDisc || s.validators.etag !== "" || s.validators.lastModified !== "";
    }

    function activeWanters(url) {
        const result = [];
        for (const v of views.values())
            if (v.active && v.joined && v.url === url)
                result.push(v);
        return result;
    }

    function joinedViews(url) {
        const result = [];
        for (const v of views.values())
            if (v.joined && v.url === url)
                result.push(v);
        return result;
    }

    // The interval in effect for url: the shortest of its active views (the default without one).
    function intervalOf(url) {
        let min = Infinity;
        for (const v of activeWanters(url))
            min = Math.min(min, effectiveCheckIntervalMin(v.intervalMin));
        return isFinite(min) ? min : DEFAULT_CHECK_INTERVAL_MIN;
    }

    function offsetOf(s, intervalMin) {
        return checkOffsetMs(processFraction(), intervalMin, s.offsetMs);
    }

    function due(s, now) {
        const interval = intervalOf(s.url);
        return dueTime({ failures: s.failures, retryAt: s.retryAt, lastCheckMs: s.lastCheckMs, held: held(s) }, now,
            interval, offsetOf(s, interval));
    }

    function success(s, now) {
        s.failures = 0;
        s.retryAt = NaN;
        s.lastCheckMs = now;
        s.lastSuccessMs = now;
    }

    function release(s) {
        s.version = null;
        s.noDisc = false;
        s.validators = { etag: "", lastModified: "" };
    }

    function failure(s, now) {
        s.failures += 1;
        s.retryAt = now + backoffMs(s.failures);
        release(s);
    }

    // Every view shows what its URL holds while joined, the procedural Sun otherwise.
    function dispatchShown() {
        for (const v of views.values()) {
            const s = v.joined && v.url !== "" ? urls.get(v.url) : null;
            const version = s ? s.version : null;
            if (v.shown !== version) {
                v.shown = version;
                v.cb.show(version);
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
        if (f.stage === "get")
            owner.cb.abortGet();
        else
            owner.cb.cancelFind();
    }

    function startGet(url, owner) {
        const s = stateOf(url);
        const seq = nextSeq++;
        const headers = conditionalHeaders(s.validators);
        inflight = { seq: seq, url: url, owner: owner.id, stage: "get", dataUrl: "", validators: null };
        requestLog.push({ method: "GET", url: url, headers: Object.assign({}, headers) });
        owner.cb.armRequestTimer(seq, owner.timeoutMs);
        owner.cb.startGet(seq, url, headers);
    }

    // Keeps the request in flight consistent with the views: aborted when no active view wants its
    // URL; when its owner paused or left, a GET is sent again and a decode handed to an active view.
    function reconcile() {
        const f = inflight;
        const wanters = activeWanters(f.url);
        if (wanters.length === 0) {
            abortInflight();
            return;
        }
        const owner = views.get(f.owner);
        if (owner && owner.active && owner.joined && owner.url === f.url)
            return;
        const next = wanters[0];
        if (f.stage === "get") {
            abortInflight();
            startGet(f.url, next);
        } else {
            if (owner) {
                owner.cb.stopRequestTimer();
                owner.cb.cancelFind();
            }
            f.owner = next.id;
            next.cb.armRequestTimer(f.seq, next.timeoutMs);
            next.cb.findDisc(f.seq, f.dataUrl);
        }
    }

    // One evaluation at the instant now: reconcile the request in flight, release images nobody
    // shows, show what is held, start the most overdue check, re-arm the views' timers.
    function step(now) {
        for (const s of urls.values())
            if (s.failures > 0 && s.retryAt > now + BACKOFF_MAX_MS)
                s.retryAt = now + backoffMs(s.failures);

        if (inflight)
            reconcile();

        for (const s of urls.values())
            if (joinedViews(s.url).length === 0)
                release(s);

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
            if (v.active && v.joined && v.url !== "" && !(inflight && inflight.url === v.url)) {
                const d = due(stateOf(v.url, v.offsetMs), now);
                if (d > now)
                    deadline = d;
            }
            v.cb.armCheckTimer(deadline);
        }
        for (const v of views.values())
            v.cb.changed();
    }

    // Ends the request in flight (its owner's time limit stops); returns it, or null for a stale seq.
    function finish(seq, stage) {
        if (!inflight || inflight.seq !== seq || inflight.stage !== stage)
            return null;
        const f = inflight;
        inflight = null;
        const owner = views.get(f.owner);
        if (owner)
            owner.cb.stopRequestTimer();
        return f;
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
                intervalMin: DEFAULT_CHECK_INTERVAL_MIN,
                offsetMs: NaN,
                timeoutMs: REQUEST_TIMEOUT_MS,
                shown: null
            });
            return id;
        },

        /**
         * Updates what a view wants, then evaluates at now. fields (any subset): url, joined, active,
         * intervalMin, offsetMs (check offset for a URL state it creates; NaN = the process's random
         * fraction), timeoutMs.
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

        /** Removes a view (the view has stopped its own request, decode and timers). */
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
         * A GET finished: HTTP status (0 = network error or refused), and for 200 the response
         * { bytes (Uint8Array), etag, lastModified }. 304 is a successful check that changes nothing
         * shown; 200 with a body hands the image to the owner's decode; anything else is a failure.
         */
        getDone(seq, status, response, now) {
            run(() => {
                const f = inflight;
                if (!f || f.seq !== seq || f.stage !== "get")
                    return;
                const s = stateOf(f.url);
                const bytes = response && response.bytes ? response.bytes : null;
                if (status === 304 && held(s)) {
                    finish(seq, "get");
                    success(s, now);
                } else if (status === 200 && bytes !== null && bytes.length > 0) {
                    f.stage = "decode";
                    f.validators = {
                        etag: response.etag ? String(response.etag) : "",
                        lastModified: response.lastModified ? String(response.lastModified) : ""
                    };
                    f.dataUrl = dataUrl(bytes, IMAGE_MIME);
                    const owner = views.get(f.owner);
                    owner.cb.findDisc(seq, f.dataUrl);
                    return;
                } else {
                    finish(seq, "get");
                    failure(s, now);
                }
                step(now);
            });
        },

        /**
         * The owner's decode of the image seq finished: ok = the image decoded, disc its disc
         * (discOfRow). A plausible disc becomes the version every joined view shows; an implausible
         * one is a successful check that shows the procedural Sun; an image that does not decode is a
         * failure.
         */
        loadDone(seq, ok, disc, now) {
            run(() => {
                const f = finish(seq, "decode");
                if (f === null)
                    return;
                const s = stateOf(f.url);
                if (!ok || !disc) {
                    failure(s, now);
                } else {
                    s.validators = f.validators;
                    s.version = disc.plausible ? freeze({ dataUrl: f.dataUrl, disc: freeze(Object.assign({}, disc)) }) : null;
                    s.noDisc = !disc.plausible;
                    success(s, now);
                }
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
                failure(stateOf(url), now);
                step(now);
            });
        },

        /** Scheduler time of the last successful check of url; NaN before. */
        lastSuccessMs(url) {
            const s = urls.get(url);
            return s ? s.lastSuccessMs : NaN;
        },

        /**
         * A copy of the per-URL state (tests, diagnostics), or null: { url, offsetMs, failures,
         * retryAt, lastCheckMs, lastSuccessMs, validators, version, held }.
         */
        state(url) {
            const s = urls.get(url);
            if (!s)
                return null;
            const copy = Object.assign({}, s);
            copy.validators = Object.assign({}, s.validators);
            copy.held = held(s);
            return copy;
        },

        /** The request in flight: { seq, url, owner, stage }, or null. */
        inFlight() {
            return inflight ? { seq: inflight.seq, url: inflight.url, owner: inflight.owner, stage: inflight.stage } : null;
        },

        /** { method, url, headers } of every request dispatched, oldest first. */
        requestLog: requestLog
    };
}

/** The agent of this engine: QML evaluates the module once per engine. */
export const sharedAgent = createAgent();
