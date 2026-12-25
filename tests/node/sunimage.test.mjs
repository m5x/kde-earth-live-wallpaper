// SPDX-License-Identifier: MIT
// Checks of package/contents/ui/sunimage.mjs: the check intervals, the windows and the offset, when
// a check is due, the conditional headers, the limb rule, the caption-safe sample limit, base64, the
// texture's height and the JPEG completed to it, and the agent's fetch policy with fake views on a
// simulated clock: one GET per window at the offset (conditional once validators are held), 304
// handling, a new image, an implausible image, the backoff sequence and recovery, a body shorter than its Content-Length, two views sharing one request, different intervals, pause and
// resume, aborts on leaving, the release and the return, backwards clock jumps, no clock read, and
// the requests and bytes per day per interval under adversarial server behaviour. Expected values are
// derived here from the policy constants.
import { test } from "node:test";
import assert from "node:assert/strict";

import * as sun from "../../package/contents/ui/sunimage.mjs";
import { backoffMs } from "../../package/contents/ui/clouds.mjs";

const MIN = 60 * 1000;
const HOUR = 60 * MIN;
const DAY = 24 * HOUR;
// A 3-hour window boundary: 2026-12-14 00:00 UTC.
const T0 = Date.UTC(2026, 11, 14, 0, 0, 0);
const OFFSET = 10 * MIN;
const URL = "http://127.0.0.1:1/test/assets/img/latest/latest_1024_HMIIC.jpg";
const ETAG = "\"319ed-6629680d69b83\"";
const LAST_MODIFIED = "Mon, 14 Dec 2026 11:40:06 GMT";
const BYTES = new Uint8Array([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3]);
const PLAUSIBLE = { center: [0.49951171875, 0.5], radius: 0.47119140625, maxV: 994.5 / 1024, plausible: true, width: 1024, height: 1024 };
const IMPLAUSIBLE = { center: [0.5, 0.5], radius: 0.1, maxV: 0.6, plausible: false, width: 1024, height: 1024 };

// --- Fake views -----------------------------------------------------------------------------

// A fake view: records what the agent asks of it.
function makeView(agent, name) {
    const view = {
        name: name,
        id: 0,
        get: null,          // { seq, url, headers } of the GET in progress
        find: null,         // { seq, dataUrl } of the decode in progress
        requestTimer: null, // { seq, ms }
        deadline: NaN,
        aborts: 0,
        cancels: 0,
        shows: [],          // every version passed to show()
        shown: null
    };
    view.id = agent.register({
        startGet(seq, url, headers) { view.get = { seq: seq, url: url, headers: headers }; },
        abortGet() { view.get = null; view.aborts++; },
        findDisc(seq, dataUrl) { view.find = { seq: seq, dataUrl: dataUrl }; },
        cancelFind() { view.find = null; view.cancels++; },
        show(version) { view.shows.push(version); view.shown = version; },
        armRequestTimer(seq, ms) { view.requestTimer = { seq: seq, ms: ms }; },
        stopRequestTimer() { view.requestTimer = null; },
        armCheckTimer(deadline) { view.deadline = deadline; },
        changed() {}
    });
    return view;
}

function join(agent, view, now, extra) {
    agent.update(view.id, Object.assign({ url: URL, joined: true, active: true, intervalMin: 30, offsetMs: OFFSET }, extra || {}), now);
}

// The server answers the view's GET; for 200 the view then decodes the image with the given disc
// (null: it does not decode).
function answer(agent, view, status, now, opts) {
    assert.ok(view.get, view.name + " has no GET in progress");
    const seq = view.get.seq;
    view.get = null;
    const o = opts || {};
    agent.getDone(seq, status, status === 200 ? {
        bytes: o.bytes || BYTES,
        contentLength: o.contentLength,
        etag: o.etag === undefined ? ETAG : o.etag,
        lastModified: o.lastModified === undefined ? LAST_MODIFIED : o.lastModified
    } : null, now);
    if (status === 200 && view.find && o.disc !== "pending") {
        const find = view.find;
        view.find = null;
        const disc = o.disc === undefined ? PLAUSIBLE : o.disc;
        agent.loadDone(find.seq, disc !== null, disc, now);
    }
}

function gets(agent) {
    return agent.requestLog.filter(e => e.method === "GET").length;
}

// --- Settings, windows, offset ---------------------------------------------------------------

test("check intervals: 30, 60 or 180 minutes, anything else acts as 30", () => {
    assert.deepEqual(Array.from(sun.CHECK_INTERVALS_MIN), [30, 60, 180]);
    assert.equal(sun.DEFAULT_CHECK_INTERVAL_MIN, 30);
    for (const v of [30, 60, 180])
        assert.equal(sun.effectiveCheckIntervalMin(v), v);
    for (const v of [45, 0, -30, NaN, null, undefined, "60", "abc", 30.5, Infinity])
        assert.equal(sun.effectiveCheckIntervalMin(v), 30, String(v));
    assert.equal(sun.IMAGE_URL, "https://sdo.gsfc.nasa.gov/assets/img/latest/latest_1024_HMIIC.jpg");
    assert.equal(sun.REQUEST_TIMEOUT_MS, 120 * 1000);
});

test("windows are UTC multiples of the interval; the offset scales with the interval and stays inside it", () => {
    for (const I of [30, 60, 180]) {
        const w = I * MIN;
        assert.equal(sun.windowIndex(T0, I), T0 / w);
        assert.equal(sun.windowStart(sun.windowIndex(T0 + w - 1, I), I), T0);
        assert.equal(sun.windowStart(sun.windowIndex(T0 + w, I), I), T0 + w);
        assert.equal(sun.checkOffsetMs(0, I), 0);
        assert.equal(sun.checkOffsetMs(0.5, I), w / 2);
        const last = sun.checkOffsetMs(0.9999999999, I);
        assert.ok(last >= 0 && last < w, "offset " + last + " inside [0, " + w + ")");
        assert.equal(sun.checkOffsetMs(0.25, I) / w, 0.25, "the same fraction keeps its relative place");
        // An explicit offset replaces the fraction, modulo the interval.
        assert.equal(sun.checkOffsetMs(0.9, I, OFFSET), OFFSET);
        assert.equal(sun.checkOffsetMs(0.9, I, w + 5), 5);
        assert.equal(sun.checkOffsetMs(0.9, I, -5), w - 5);
    }
});

test("dueTime: start-up at once, then one check per window at the offset; a clock moved back reopens a window", () => {
    const I = 30, w = I * MIN;
    const none = { failures: 0, retryAt: NaN, lastCheckMs: NaN, held: false };
    assert.equal(sun.dueTime(none, T0 + 5 * MIN, I, OFFSET), T0 + 5 * MIN);
    const checked = { failures: 0, retryAt: NaN, lastCheckMs: T0 + 5 * MIN, held: true };
    assert.equal(sun.dueTime(checked, T0 + 6 * MIN, I, OFFSET), T0 + w + OFFSET);
    assert.equal(sun.dueTime(checked, T0 + w + OFFSET + MIN, I, OFFSET), T0 + w + OFFSET);
    // Held but never checked in this process cannot happen; treated as the previous window checked.
    assert.equal(sun.dueTime({ failures: 0, retryAt: NaN, lastCheckMs: NaN, held: true }, T0 + MIN, I, OFFSET), T0 + OFFSET);
    // The clock moved back into an earlier window: that window counts as unchecked.
    const later = { failures: 0, retryAt: NaN, lastCheckMs: T0 + 3 * w, held: true };
    assert.equal(sun.dueTime(later, T0 + MIN, I, OFFSET), T0 + OFFSET);
    // After failures: the retry time.
    assert.equal(sun.dueTime({ failures: 2, retryAt: T0 + 7 * MIN, lastCheckMs: NaN, held: false }, T0, I, OFFSET), T0 + 7 * MIN);
});

test("conditional headers: each validator only when known", () => {
    assert.deepEqual(sun.conditionalHeaders({ etag: "", lastModified: "" }), {});
    assert.deepEqual(sun.conditionalHeaders(null), {});
    assert.deepEqual(sun.conditionalHeaders({ etag: ETAG, lastModified: LAST_MODIFIED }),
        { "If-None-Match": ETAG, "If-Modified-Since": LAST_MODIFIED });
    assert.deepEqual(sun.conditionalHeaders({ etag: ETAG, lastModified: "" }), { "If-None-Match": ETAG });
    assert.deepEqual(sun.conditionalHeaders({ etag: "", lastModified: LAST_MODIFIED }), { "If-Modified-Since": LAST_MODIFIED });
});

// --- The disc ---------------------------------------------------------------------------------

// An RGBA row of width pixels: black, with [from, to] set to rgb.
function row(width, from, to, rgb) {
    const r = new Uint8Array(width * 4);
    for (let x = 0; x < width; x++) {
        const on = x >= from && x <= to;
        r[x * 4] = on ? rgb[0] : 0;
        r[x * 4 + 1] = on ? rgb[1] : 0;
        r[x * 4 + 2] = on ? rgb[2] : 0;
        r[x * 4 + 3] = 255;
    }
    return r;
}

test("the limb rule: SDO's measured disc, black rows, spans at and below 40 %, a 64-pixel row", () => {
    // The real image's middle row (the design's sdo-limb.json): the disc from x 29 to 994.
    const sdo = row(1024, 29, 994, [200, 120, 40]);
    assert.deepEqual(sun.findLimb(sdo, 1024), { l: 29, r: 994 });
    const disc = sun.discFromLimb(29, 994, 1024);
    assert.deepEqual(disc, { center: [0.49951171875, 0.5], radius: 0.47119140625, plausible: true });
    const full = sun.discOfRow(sdo, 1024, 1024);
    assert.equal(full.maxV, 994.5 / 1024, "the centre of row 994, the disc's last row");
    assert.ok(full.plausible);

    // The threshold: R + G ≥ 60 is on the disc, blue does not count.
    assert.deepEqual(sun.findLimb(row(1024, 100, 900, [30, 29, 255]), 1024), { l: 512, r: 512 });
    assert.deepEqual(sun.findLimb(row(1024, 100, 900, [30, 30, 0]), 1024), { l: 100, r: 900 });

    const black = sun.findLimb(row(1024, 0, -1, [0, 0, 0]), 1024);
    assert.equal(sun.discFromLimb(black.l, black.r, 1024).plausible, false);

    const narrow = sun.findLimb(row(1000, 350, 650, [255, 255, 255]), 1000);
    assert.equal(narrow.r - narrow.l, 300);
    assert.equal(sun.discFromLimb(narrow.l, narrow.r, 1000).plausible, false, "30 % span");
    const exact = sun.findLimb(row(1000, 300, 700, [255, 255, 255]), 1000);
    assert.equal(exact.r - exact.l, 400);
    assert.equal(sun.discFromLimb(exact.l, exact.r, 1000).plausible, false, "exactly 40 % is not above it");
    const above = sun.findLimb(row(1000, 300, 701, [255, 255, 255]), 1000);
    assert.equal(sun.discFromLimb(above.l, above.r, 1000).plausible, true);

    // A 64-pixel row (KELW-035's 64×64 fixture, a disc of radius 0.4).
    const small = sun.findLimb(row(64, 7, 56, [32, 192, 64]), 64);
    assert.deepEqual(small, { l: 7, r: 56 });
    const smallDisc = sun.discOfRow(row(64, 7, 56, [32, 192, 64]), 64, 64);
    assert.equal(smallDisc.radius, 49 / 2 / 64);
    assert.ok(smallDisc.plausible);
});

test("maxV: the centre of the last texel row inside the disc, at most 1", () => {
    // A disc reaching y = 994.5 px: row 994's centre.
    assert.equal(sun.maxV({ radius: 482.5 / 1024 }, 1024, 1024), 994.5 / 1024);
    // A disc reaching y = 995.2 px: row 994's centre still (row 995's centre at 995.5 lies outside).
    assert.equal(sun.maxV({ radius: 483.2 / 1024 }, 1024, 1024), 994.5 / 1024);
    // A disc ending exactly at a row centre includes that row.
    assert.equal(sun.maxV({ radius: 483.5 / 1024 }, 1024, 1024), 995.5 / 1024);
    // A non-square image: the radius is in units of the width.
    assert.equal(sun.maxV({ radius: 0.25 }, 1000, 500), (Math.floor(250 + 250 - 0.5) + 0.5) / 500);
    // A disc beyond the image: clamped to 1.
    assert.equal(sun.maxV({ radius: 0.7 }, 64, 64), 1);
});

// --- Base64 -----------------------------------------------------------------------------------

test("base64 equals Node's for every padding case and the image's size", () => {
    let seed = 12345;
    const rnd = () => (seed = (seed * 1103515245 + 12345) & 0x7fffffff) & 255;
    for (const n of [0, 1, 2, 3, 8191, 8192, 8193, 203245]) {
        const bytes = new Uint8Array(n);
        for (let i = 0; i < n; i++)
            bytes[i] = rnd();
        assert.equal(sun.base64(bytes), Buffer.from(bytes).toString("base64"), "length " + n);
    }
    assert.equal(sun.dataUrl(new Uint8Array([1, 2, 3]), "image/jpeg"), "data:image/jpeg;base64,AQID");
});

// --- The agent --------------------------------------------------------------------------------

test("the texture is 2048 rows high unless the picture reaches 2048 on a side", () => {
    assert.equal(sun.textureHeight(1024, 1024), 2048);
    assert.equal(sun.textureHeight(64, 64), 2048);
    assert.equal(sun.textureHeight(2048, 1024), 1024);
    assert.equal(sun.textureHeight(1024, 4096), 4096);
});

// A baseline JPEG 32 × height pixels, three components with halved chroma (units of 16 × 16 pixels:
// four luma blocks, one of each chroma), as bytes. Table 0 codes a DC difference of 0 as 00 and an end
// of block as 10, table 1 as 0 and 0000. o changes it: comment (bytes of a comment that move the rest
// against base64's groups of three), sof (the frame's marker), interval (segments before the scan),
// coded (the scan's data), end (the last bytes), restart (a restart interval's segment).
function jpeg(height, o) {
    o = Object.assign({ comment: 0, sof: 0xc0, restart: [], coded: [0x12, 0x34, 0x56, 0xff, 0x00, 0x78, 0x9a], end: [0xff, 0xd9] }, o || {});
    const counts = lengths => Array.from({ length: 16 }, (_, i) => lengths[i + 1] || 0);
    const table = (id, lengths, symbols) => [id, ...counts(lengths), ...symbols];
    const tables = [...table(0x00, { 2: 2 }, [0, 5]), ...table(0x10, { 1: 1, 2: 1 }, [1, 0]),
        ...table(0x01, { 1: 1 }, [0]), ...table(0x11, { 4: 2 }, [0, 0x11])];
    return [0xff, 0xd8, 0xff, 0xfe, 0, 2 + o.comment, ...new Array(o.comment).fill(0x20),
        0xff, 0xc4, 0, 2 + tables.length, ...tables, ...o.restart,
        0xff, o.sof, 0, 17, 8, height >> 8, height & 255, 0, 32, 3, 1, 0x22, 0, 2, 0x11, 1, 3, 0x11, 1,
        0xff, 0xda, 0, 12, 3, 1, 0x00, 2, 0x11, 3, 0x11, 0, 63, 0, ...o.coded, ...o.end];
}

test("tallPictureUrl completes a baseline JPEG: the height, a restart interval of the picture's units, empty units", () => {
    // 32 × 16 pixels are 2 units, 48 rows 6: two more intervals of 2 units of the 26 bits
    // 4 × (00 10) 2 × (0 0000), filled up with 1 bits.
    const empty = [0x22, 0x22, 0x00, 0x08, 0x88, 0x80, 0x0f];
    const coded = [0x12, 0x34, 0x56, 0xff, 0x00, 0x78, 0x9a];
    for (let comment = 0; comment < 3; comment++)
        for (let extra = 0; extra < 3; extra++) {
            const scan = coded.concat(new Array(extra).fill(0x55));
            const url = sun.dataUrl(jpeg(16, { comment: comment, coded: scan }), sun.IMAGE_MIME);
            const expected = jpeg(48, { comment: comment, restart: [0xff, 0xdd, 0, 4, 0, 2],
                coded: scan.concat([0xff, 0xd0], empty, [0xff, 0xd1], empty) });
            assert.equal(sun.tallPictureUrl(url, 48), sun.dataUrl(expected, sun.IMAGE_MIME), comment + ", " + extra);
        }
});

test("tallPictureUrl: a grey picture, a 0 byte after every FF, a shorter last interval", () => {
    // 24 × height pixels, one component (one block per unit whatever its factors); the DC difference 0
    // is 11 and the end of block 111. 16 rows are 6 units, 40 rows 15: intervals of 6 and 3 empty units.
    const grey = (height, restart, coded) => [0xff, 0xd8,
        0xff, 0xc4, 0, 43, 0x00, 1, 2, ...new Array(14).fill(0), 1, 2, 0, 0x10, 1, 1, 2, ...new Array(13).fill(0), 1, 2, 3, 0, ...restart,
        0xff, 0xc1, 0, 11, 8, 0, height, 0, 24, 1, 1, 0x22, 0, 0xff, 0xda, 0, 8, 1, 1, 0x00, 0, 63, 0, ...coded, 0xff, 0xd9];
    const ones = n => new Array(n).fill([0xff, 0x00]).flat();
    assert.equal(sun.tallPictureUrl(sun.dataUrl(grey(16, [], [0x5a, 1, 2, 3]), sun.IMAGE_MIME), 40),
        sun.dataUrl(grey(40, [0xff, 0xdd, 0, 4, 0, 6], [0x5a, 1, 2, 3, 0xff, 0xd0, ...ones(4), 0xff, 0xd1, ...ones(2)]), sun.IMAGE_MIME));
});

test("tallPictureUrl leaves other URLs, other pictures and high enough pictures unchanged", () => {
    const picture = bytes => sun.dataUrl(bytes, sun.IMAGE_MIME);
    for (const [what, url] of [
        ["no URL", ""], ["a file", "file:///sun.jpg"], ["another type", sun.dataUrl(jpeg(16), "image/png")],
        ["a PNG", picture([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])], ["a stub", picture(BYTES)], ["no bytes", picture([])],
        ["progressive", picture(jpeg(16, { sof: 0xc2 }))], ["high enough", picture(jpeg(48))], ["no height", picture(jpeg(0))],
        ["with restart markers", picture(jpeg(16, { restart: [0xff, 0xdd, 0, 4, 0, 1] }))],
        ["cut off", picture(jpeg(16, { end: [] }))], ["cut in the header", picture(jpeg(16).slice(0, 100))]
    ])
        assert.equal(sun.tallPictureUrl(url, 48), url, what);
});

test("start-up: one unconditional GET at once; the image is shown; then one conditional GET per window at the offset", () => {
    const agent = sun.createAgent({ random: () => 0.37 });
    const a = makeView(agent, "a");
    let now = T0 + 3 * MIN;
    join(agent, a, now);
    assert.ok(a.get, "a GET at once");
    assert.deepEqual(a.get.headers, {});
    assert.equal(a.requestTimer.ms, sun.REQUEST_TIMEOUT_MS);
    answer(agent, a, 200, now);
    assert.equal(a.requestTimer, null);
    assert.ok(a.shown && a.shown.disc.plausible);
    assert.ok(a.shown.dataUrl.startsWith("data:image/jpeg;base64,"));
    assert.equal(a.shows.length, 1);
    assert.equal(agent.lastSuccessMs(URL), now);
    // The window of the start-up check is checked: the next check is at the next window's offset.
    assert.equal(a.deadline, T0 + 30 * MIN + OFFSET);
    agent.evaluate(T0 + 29 * MIN);
    assert.equal(a.get, null);
    now = a.deadline;
    agent.evaluate(now);
    assert.deepEqual(a.get.headers, { "If-None-Match": ETAG, "If-Modified-Since": LAST_MODIFIED });
    // 304: a success that shows nothing new.
    answer(agent, a, 304, now);
    assert.equal(a.shows.length, 1);
    assert.equal(agent.lastSuccessMs(URL), now);
    assert.equal(a.deadline, T0 + 60 * MIN + OFFSET);
    // A second evaluation in the same window sends nothing.
    agent.evaluate(now + 5 * MIN);
    assert.equal(a.get, null);
    assert.equal(gets(agent), 2);
    assert.ok(agent.requestLog.every(e => e.method === "GET" && e.url === URL));
});

test("a new image replaces the shown one; validators follow the last 200, a missing one is not sent", () => {
    const agent = sun.createAgent({ random: () => 0.37 });
    const a = makeView(agent, "a");
    let now = T0;
    join(agent, a, now);
    answer(agent, a, 200, now);
    const first = a.shown;
    now = T0 + 30 * MIN + OFFSET;
    agent.evaluate(now);
    answer(agent, a, 200, now, { etag: "\"new\"", lastModified: "" });
    assert.notEqual(a.shown, first);
    assert.equal(a.shows.length, 2);
    now = T0 + 60 * MIN + OFFSET;
    agent.evaluate(now);
    assert.deepEqual(a.get.headers, { "If-None-Match": "\"new\"" });
    answer(agent, a, 200, now, { etag: "", lastModified: "Tue, 15 Dec 2026 00:10:00 GMT" });
    now = T0 + 90 * MIN + OFFSET;
    agent.evaluate(now);
    assert.deepEqual(a.get.headers, { "If-Modified-Since": "Tue, 15 Dec 2026 00:10:00 GMT" });
});

test("an implausible image: a successful check, the procedural Sun, no retry before the next window, conditional next", () => {
    const agent = sun.createAgent({ random: () => 0.37 });
    const a = makeView(agent, "a");
    let now = T0;
    join(agent, a, now);
    answer(agent, a, 200, now);
    now = T0 + 30 * MIN + OFFSET;
    agent.evaluate(now);
    answer(agent, a, 200, now, { disc: IMPLAUSIBLE, etag: "\"nodisc\"" });
    assert.equal(a.shown, null, "the procedural Sun");
    assert.equal(agent.state(URL).failures, 0);
    assert.equal(a.deadline, T0 + 60 * MIN + OFFSET);
    agent.evaluate(T0 + 59 * MIN);
    assert.equal(a.get, null);
    agent.evaluate(T0 + 60 * MIN + OFFSET);
    assert.deepEqual(a.get.headers, { "If-None-Match": "\"nodisc\"", "If-Modified-Since": LAST_MODIFIED });
});

test("an implausible image without validators: no further GET before the next window, then an unconditional one", () => {
    const agent = sun.createAgent({ random: () => 0.37 });
    const a = makeView(agent, "a");
    const now = T0;
    join(agent, a, now);
    answer(agent, a, 200, now, { disc: IMPLAUSIBLE, etag: "", lastModified: "" });
    assert.equal(a.shown, null, "the procedural Sun");
    assert.equal(gets(agent), 1, "one GET, not a loop");
    assert.equal(a.get, null);
    assert.equal(a.deadline, T0 + 30 * MIN + OFFSET);
    agent.evaluate(T0 + 30 * MIN + OFFSET);
    assert.equal(gets(agent), 2);
    assert.deepEqual(a.get.headers, {});
});

test("failures back off 1, 2, 4 … 60 minutes with the procedural Sun; recovery is unconditional and resets", () => {
    const agent = sun.createAgent({ random: () => 0.37 });
    const a = makeView(agent, "a");
    let now = T0;
    join(agent, a, now);
    answer(agent, a, 200, now);
    assert.ok(a.shown);
    now = T0 + 30 * MIN + OFFSET;
    agent.evaluate(now);
    const kinds = [
        () => answer(agent, a, 503, now),
        () => answer(agent, a, 0, now),
        () => answer(agent, a, 200, now, { disc: null }),     // undecodable
        () => { agent.timedOut(a.get.seq, now); a.get = null; },
        () => answer(agent, a, 404, now),
        () => answer(agent, a, 200, now, { bytes: new Uint8Array(0) }),
        () => answer(agent, a, 304, now),                      // 304 with nothing held
        () => answer(agent, a, 500, now),
        () => answer(agent, a, 200, now, { contentLength: String(2 * BYTES.length) }) // cut in the middle
    ];
    const delays = [];
    for (let k = 0; k < kinds.length; k++) {
        assert.ok(a.get, "attempt " + k);
        kinds[k]();
        assert.equal(a.shown, null, "the procedural Sun after a failure");
        assert.equal(agent.state(URL).held, false, "image and validators released");
        assert.equal(agent.state(URL).failures, k + 1);
        delays.push((a.deadline - now) / MIN);
        agent.evaluate(a.deadline - 1);
        assert.equal(a.get, null, "nothing before the retry time");
        now = a.deadline;
        agent.evaluate(now);
    }
    assert.deepEqual(delays, [1, 2, 4, 8, 16, 32, 60, 60, 60]);
    assert.deepEqual(a.get.headers, {}, "the retry after a failure is unconditional");
    answer(agent, a, 200, now);
    assert.ok(a.shown);
    assert.equal(agent.state(URL).failures, 0);
    const next = a.deadline;
    assert.equal(next, sun.windowStart(sun.windowIndex(now, 30) + 1, 30) + OFFSET);
});

test("a body shorter than its Content-Length is a failure that is not decoded; without a length it is shown", () => {
    const whole = [{ contentLength: String(BYTES.length) }, { contentLength: "" }, {}];
    for (const holding of [false, true]) {
        for (const opts of [{ contentLength: String(BYTES.length + 1) }, ...whole]) {
            const label = JSON.stringify(opts) + (holding ? ", an image held" : ", the first check");
            const agent = sun.createAgent({ random: () => 0.37 });
            const a = makeView(agent, "a");
            let now = T0;
            join(agent, a, now);
            if (holding) {
                answer(agent, a, 200, now);
                now = T0 + 30 * MIN + OFFSET;
                agent.evaluate(now);
            }
            const before = a.shown;
            answer(agent, a, 200, now, Object.assign({ etag: "\"new\"", disc: "pending" }, opts));
            if (whole.includes(opts)) {
                assert.ok(a.find, "decoded: " + label);
                agent.loadDone(a.find.seq, true, PLAUSIBLE, now);
                assert.ok(a.shown && a.shown !== before, "shown: " + label);
                assert.equal(agent.state(URL).failures, 0, label);
                assert.equal(agent.state(URL).validators.etag, "\"new\"", label);
                continue;
            }
            assert.equal(a.find, null, "no decode: " + label);
            assert.equal(a.requestTimer, null, label);
            assert.equal(a.shown, null, "the procedural Sun: " + label);
            assert.equal(agent.state(URL).failures, 1, label);
            assert.equal(agent.state(URL).held, false, label);
            assert.deepEqual(agent.state(URL).validators, { etag: "", lastModified: "" }, label);
            assert.equal(a.deadline, now + MIN, label);
            agent.evaluate(now + MIN);
            assert.deepEqual(a.get.headers, {}, "an unconditional retry: " + label);
        }
    }
});

test("two views: one GET, both shown; a view joining later gets the held image without a request", () => {
    const agent = sun.createAgent({ random: () => 0.37 });
    const a = makeView(agent, "a");
    const b = makeView(agent, "b");
    const now = T0;
    join(agent, a, now);
    join(agent, b, now);
    assert.ok(a.get);
    assert.equal(b.get, null);
    answer(agent, a, 200, now);
    assert.equal(a.shown, b.shown);
    assert.ok(a.shown);
    const c = makeView(agent, "c");
    join(agent, c, now + MIN);
    assert.equal(c.shown, a.shown);
    assert.equal(c.get, null);
    assert.equal(gets(agent), 1);
});

test("different intervals: the shortest active one wins; without it the longer one applies", () => {
    const agent = sun.createAgent({ random: () => 0.37 });
    const a = makeView(agent, "a");
    const b = makeView(agent, "b");
    let now = T0;
    join(agent, a, now, { intervalMin: 30 });
    join(agent, b, now, { intervalMin: 180 });
    answer(agent, a, 200, now);
    const times = [];
    for (let i = 0; i < 3; i++) {
        now = a.deadline;
        times.push((now - T0) / MIN);
        agent.evaluate(now);
        answer(agent, a.get ? a : b, 304, now);
    }
    assert.deepEqual(times, [40, 70, 100]);
    agent.update(a.id, { joined: false, active: false }, now);
    assert.equal(b.deadline, T0 + 180 * MIN + OFFSET);
    // The random offset: one fraction per process, scaled by the interval in effect.
    const r = sun.createAgent({ random: () => 0.5 });
    const v = makeView(r, "v");
    join(r, v, T0, { offsetMs: NaN, intervalMin: 60 });
    answer(r, v, 200, T0);
    assert.equal(v.deadline, T0 + 60 * MIN + 30 * MIN);
    r.update(v.id, { intervalMin: 180 }, T0 + MIN);
    assert.equal(v.deadline, T0 + 180 * MIN + 90 * MIN);
});

test("pause: no request while every view is paused, the image kept; on resume a check only when due", () => {
    const agent = sun.createAgent({ random: () => 0.37 });
    const a = makeView(agent, "a");
    let now = T0;
    join(agent, a, now);
    answer(agent, a, 200, now);
    const shown = a.shown;
    agent.update(a.id, { active: false }, now);
    assert.ok(isNaN(a.deadline));
    for (let t = now; t < T0 + 3 * HOUR; t += 7 * MIN)
        agent.evaluate(t);
    assert.equal(gets(agent), 1);
    assert.equal(a.shown, shown, "a paused view keeps its image");
    // Resume within a checked window: nothing.
    const b = sun.createAgent({ random: () => 0.37 });
    const v = makeView(b, "v");
    join(b, v, T0);
    answer(b, v, 200, T0);
    b.update(v.id, { active: false }, T0 + MIN);
    b.update(v.id, { active: true }, T0 + 20 * MIN);
    assert.equal(v.get, null);
    // Resume after a due window: one check at once.
    agent.update(a.id, { active: true }, T0 + 3 * HOUR);
    assert.ok(a.get);
    assert.equal(gets(agent), 2);
});

test("aborts: the only active view leaves or pauses mid-request; the owner leaves while another view is active", () => {
    const agent = sun.createAgent({ random: () => 0.37 });
    const a = makeView(agent, "a");
    let now = T0;
    join(agent, a, now);
    assert.ok(a.get);
    agent.update(a.id, { joined: false, active: false }, now);
    assert.equal(a.aborts, 1);
    assert.equal(agent.inFlight(), null);
    assert.equal(agent.state(URL).failures, 0, "an abort is no failure");
    assert.ok(isNaN(a.deadline));
    // Paused mid-request.
    join(agent, a, now);
    agent.update(a.id, { active: false }, now);
    assert.equal(a.aborts, 2);
    assert.equal(agent.state(URL).failures, 0);
    agent.update(a.id, { active: true }, now + MIN);
    assert.ok(a.get, "resuming with nothing held: a GET at once");
    // The owner leaves while another view is active: abort and re-dispatch to the other.
    const b = makeView(agent, "b");
    join(agent, b, now + MIN);
    agent.update(a.id, { joined: false, active: false }, now + MIN);
    assert.equal(a.aborts, 3);
    assert.ok(b.get);
    assert.deepEqual(b.get.headers, {});
    // The owner of a decode leaves: the decode is handed over without a new request.
    answer(agent, b, 200, now + MIN, { disc: "pending" });
    join(agent, a, now + MIN);
    agent.update(b.id, { joined: false, active: false }, now + MIN);
    assert.equal(b.cancels, 1);
    assert.ok(a.find);
    const n = gets(agent);
    agent.loadDone(a.find.seq, true, PLAUSIBLE, now + MIN);
    assert.ok(a.shown);
    assert.equal(gets(agent), n);
    // Stale reports are ignored.
    agent.getDone(1, 200, { bytes: BYTES, etag: "x", lastModified: "" }, now + MIN);
    agent.loadDone(1, false, null, now + MIN);
    agent.timedOut(1, now + MIN);
    assert.equal(agent.state(URL).failures, 0);
    assert.ok(a.shown);
});

test("the last view leaves: image and validators released; a return costs one unconditional GET, none during a backoff", () => {
    const agent = sun.createAgent({ random: () => 0.37 });
    const a = makeView(agent, "a");
    let now = T0;
    join(agent, a, now);
    answer(agent, a, 200, now);
    agent.update(a.id, { joined: false, active: false }, now + MIN);
    assert.equal(a.shown, null);
    assert.equal(agent.state(URL).version, null);
    assert.deepEqual(agent.state(URL).validators, { etag: "", lastModified: "" });
    assert.equal(agent.state(URL).lastCheckMs, now, "the last check stays");
    join(agent, a, now + 2 * MIN);
    assert.deepEqual(a.get.headers, {});
    answer(agent, a, 200, now + 2 * MIN);
    assert.ok(a.shown);
    // A return during a backoff: nothing before the retry time.
    now = T0 + 30 * MIN + OFFSET;
    agent.evaluate(now);
    answer(agent, a, 503, now);
    agent.update(a.id, { joined: false, active: false }, now + 10 * 1000);
    join(agent, a, now + 20 * 1000);
    assert.equal(a.get, null);
    assert.equal(a.deadline, now + MIN);
    // Unregistering the last view releases too.
    agent.evaluate(now + MIN);
    answer(agent, a, 200, now + MIN);
    agent.unregister(a.id, now + 2 * MIN);
    assert.equal(agent.state(URL).held, false);
});

test("a clock moved back reopens its window; a far retry time is clamped", () => {
    const agent = sun.createAgent({ random: () => 0.37 });
    const a = makeView(agent, "a");
    join(agent, a, T0 + 5 * HOUR);
    answer(agent, a, 200, T0 + 5 * HOUR);
    // Back to an earlier window: that window is unchecked, due at its offset.
    agent.evaluate(T0 + MIN);
    assert.equal(a.deadline, T0 + OFFSET);
    agent.evaluate(T0 + OFFSET);
    assert.ok(a.get);
    answer(agent, a, 503, T0 + OFFSET);
    assert.equal(a.deadline, T0 + OFFSET + MIN);
    // Back by a day during the backoff: the retry is clamped to now plus the backoff.
    agent.evaluate(T0 - DAY);
    assert.equal(a.deadline, T0 - DAY + MIN);
});

test("inactive and unjoined views: no request, no deadline; the setting off releases the image at once", () => {
    const agent = sun.createAgent({ random: () => 0.37 });
    const a = makeView(agent, "a");
    agent.update(a.id, { url: URL, joined: false, active: false, intervalMin: 30, offsetMs: OFFSET }, T0);
    agent.update(a.id, { joined: true, active: false }, T0);
    for (let t = T0; t < T0 + 3 * HOUR; t += 7 * MIN)
        agent.evaluate(t);
    assert.equal(gets(agent), 0);
    assert.ok(isNaN(a.deadline));
    agent.update(a.id, { active: true }, T0 + 3 * HOUR);
    answer(agent, a, 200, T0 + 3 * HOUR);
    assert.ok(a.shown);
    agent.update(a.id, { joined: false, active: false }, T0 + 3 * HOUR + MIN);
    assert.equal(a.shown, null);
});

test("no clock is read: Date.now and argument-less Date throw while the agent runs", () => {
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
        const agent = sun.createAgent({ random: () => 0.37 });
        const a = makeView(agent, "a");
        join(agent, a, T0);
        answer(agent, a, 200, T0);
        agent.evaluate(a.deadline);
        answer(agent, a, 503, a.deadline);
        agent.timedOut(99, T0);
        sun.discOfRow(row(64, 7, 56, [255, 255, 0]), 64, 64);
    } finally {
        globalThis.Date = RealDate;
        RealDate.now = realNow;
    }
});

// --- Requests and bytes per day ------------------------------------------------------------------

// Size of one image download, bytes (a test input; docs/sun-image.md states the measured size).
const IMAGE_BYTES = 203245;

// The most attempts one URL can make within one window of intervalMin minutes: attempts follow
// each other at the backoff delays 1, 2, 4 … 60 minutes until one succeeds; after a success the next
// waits for the next window. So the attempts within a window are at most the backoff offsets
// 0, b(1), b(1) + b(2), … that fit into it.
function attemptsPerWindow(intervalMin) {
    let n = 0;
    for (let t = 0; t < intervalMin * MIN; t += backoffMs(n))
        n++;
    return n;
}

// Simulates one process for 24 hours with one view against a server whose answers come from
// behaviour(attempt, t, conditional) → { status, disc } (disc: the decoded disc for 200, null when it
// does not decode). Requests are answered after latencyMs. returns, when given, are the times
// (offsets from the start) the view leaves and returns at once (Sun → another body → Sun).
function simulateDay(intervalMin, behaviour, startOffset, latencyMs, returns) {
    const agent = sun.createAgent({ random: () => 0.37 });
    let view = makeView(agent, "v");
    const start = T0 + startOffset;
    const end = start + DAY;
    let now = start;
    let attempt = 0;
    const switches = (returns || []).map(t => start + t).filter(t => t < end);
    let downloads = 0;
    let switchesDone = 0;
    join(agent, view, now, { intervalMin: intervalMin, offsetMs: NaN });
    for (let guard = 0; guard < 1000000; ++guard) {
        if (view.get) {
            now += latencyMs;
            if (now >= end)
                break;
            const conditional = Object.keys(view.get.headers).length > 0;
            const r = behaviour(attempt++, now, conditional);
            if (r.status === 200)
                downloads++;
            answer(agent, view, r.status, now, { disc: r.disc, etag: "\"e" + attempt + "\"" });
            continue;
        }
        const nextSwitch = switches.length > 0 ? switches[0] : Infinity;
        const nextCheck = isNaN(view.deadline) ? Infinity : view.deadline;
        const next = Math.min(nextSwitch, nextCheck);
        if (!(next < end))
            break;
        now = Math.max(now, next);
        if (nextSwitch <= nextCheck) {
            switches.shift();
            switchesDone++;
            agent.update(view.id, { joined: false, active: false }, now);
            join(agent, view, now, { intervalMin: intervalMin, offsetMs: NaN });
        } else {
            agent.evaluate(now);
        }
    }
    return { gets: gets(agent), downloads: downloads, switches: switchesDone };
}

test("requests and bytes per day per interval stay within the bound derived from the constants", () => {
    const expectedPerWindow = { 30: 5, 60: 6, 180: 8 };
    const behaviours = {
        "a new image at every check": () => ({ status: 200, disc: PLAUSIBLE }),
        "always 304 after the first": (n, t, conditional) => conditional ? { status: 304 } : { status: 200, disc: PLAUSIBLE },
        "always failing": () => ({ status: 503 }),
        "always undecodable": () => ({ status: 200, disc: null }),
        "always implausible": () => ({ status: 200, disc: IMPLAUSIBLE })
    };
    for (const I of [30, 60, 180]) {
        const perWindow = attemptsPerWindow(I);
        assert.equal(perWindow, expectedPerWindow[I]);
        const windows = Math.ceil(DAY / (I * MIN)) + 1;
        // Per window at most one chain that is not started by a return plus one per return.
        const bound = S => perWindow * (windows + S);
        // Fail k times, then succeed, in every window.
        const all = Object.assign({}, behaviours);
        for (let k = 0; k <= perWindow; ++k) {
            all["fail " + k + " times per window"] = (() => {
                const seen = {};
                return (n, t) => {
                    const key = sun.windowIndex(t, I);
                    seen[key] = (seen[key] || 0) + 1;
                    return seen[key] <= k ? { status: 500 } : { status: 200, disc: PLAUSIBLE };
                };
            })();
        }
        const schedules = { "no returns": null, "a return every 13 minutes": [] };
        for (let t = 13 * MIN; t < DAY; t += 13 * MIN)
            schedules["a return every 13 minutes"].push(t);
        let worst = { gets: 0, downloads: 0 };
        for (const [scheduleName, returns] of Object.entries(schedules)) {
            for (const [name, behaviour] of Object.entries(all)) {
                for (const startOffset of [0, 7 * MIN, I * MIN - MIN]) {
                    for (const latency of [200, 20 * 1000]) {
                        const r = simulateDay(I, behaviour, startOffset, latency, returns);
                        const label = I + " min, " + name + ", " + scheduleName + ", start +" + startOffset / MIN + " min, latency " + latency;
                        assert.ok(r.gets <= bound(r.switches), label + ": " + r.gets + " GETs with " + r.switches + " returns");
                        assert.ok(r.downloads <= r.gets, label);
                        if (!returns) {
                            worst = { gets: Math.max(worst.gets, r.gets), downloads: Math.max(worst.downloads, r.downloads) };
                            if (name === "a new image at every check" || name === "always 304 after the first")
                                assert.ok(r.gets <= windows, label + ": one check per window");
                        }
                    }
                }
            }
        }
        // The typical case: SDO publishes every 30 minutes, so each check downloads a new image.
        const typical = simulateDay(I, behaviours["a new image at every check"], 7 * MIN, 200, null);
        assert.equal(typical.gets, DAY / (I * MIN), "one check per window, the start-up GET being its window's");
        console.log("interval " + I + " min: typical " + typical.gets + " checks and " + typical.downloads + " downloads a day ("
            + typical.downloads * IMAGE_BYTES + " bytes at " + IMAGE_BYTES + " bytes per image); worst without returns "
            + worst.gets + " GETs, " + worst.downloads * IMAGE_BYTES + " bytes; bound " + bound(0) + " GETs, "
            + bound(0) * IMAGE_BYTES + " bytes, plus " + perWindow + " GETs per return to the Sun");
    }
});
