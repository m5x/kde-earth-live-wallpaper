// SPDX-License-Identifier: MIT
// Checks of package/contents/ui/cloud-worker.mjs, the WorkerScript module that asks for a live cloud map and makes
// the picture from it: its message protocol with a fake WorkerScript and a fake XMLHttpRequest installed as
// globals before the module is imported (the module assigns WorkerScript.onMessage when it is evaluated). The maps
// are generated (tests/node/cloud-map-fixtures.mjs, ImageMagick). No request leaves the process.
import { test } from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";

import { packCloudMap } from "../../package/contents/ui/cloudpack.mjs";
import { blocks, FORMS, greyMap, jpeg, waves } from "./cloud-map-fixtures.mjs";

const sent = [];
const requests = [];

class FakeXMLHttpRequest {
    static HEADERS_RECEIVED = 2;
    static LOADING = 3;
    static DONE = 4;
    constructor() {
        this.readyState = 0;
        this.status = 0;
        this.response = null;
        this.responseType = "";
        this.responseHeaders = {};
        this.headers = {};
        this.abortedAt = 0;     // the ready state in which abort() came
        this.onreadystatechange = null;
        requests.push(this);
    }
    open(method, url) {
        this.method = method;
        this.url = url;
        this.readyState = 1;
    }
    setRequestHeader(name, value) { this.headers[name] = value; }
    send() { this.sent = true; }
    abort() {
        this.abortedAt = this.readyState;
        // Qt's XMLHttpRequest reports DONE with status 0 on abort.
        this.status = 0;
        this.response = null;
        this.go(FakeXMLHttpRequest.DONE);
    }
    getResponseHeader(name) {
        const v = this.responseHeaders[name];
        return v === undefined ? null : v;
    }
    go(state) {
        this.readyState = state;
        this.onreadystatechange();
    }
    // The fake server's answer, in Qt's order: the headers, the body in parts, the end.
    answer(status, headers, bytes) {
        this.status = status;
        this.responseHeaders = headers;
        this.go(FakeXMLHttpRequest.HEADERS_RECEIVED);
        assert.notEqual(this.abortedAt, FakeXMLHttpRequest.HEADERS_RECEIVED, "aborted in that handler, which crashes Qt");
        for (let i = 0; i < 2 && bytes && !this.abortedAt; ++i)
            this.go(FakeXMLHttpRequest.LOADING);
        if (this.abortedAt)
            return;
        this.response = bytes ? bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.length) : new ArrayBuffer(0);
        this.go(FakeXMLHttpRequest.DONE);
    }
    // A refused connection, or one cut in the middle.
    cut() {
        this.status = 0;
        this.response = new ArrayBuffer(0);
        this.go(FakeXMLHttpRequest.DONE);
    }
}

globalThis.WorkerScript = { onMessage: null, sendMessage(m) { sent.push(m); } };
globalThis.XMLHttpRequest = FakeXMLHttpRequest;
await import("../../package/contents/ui/cloud-worker.mjs");
const post = msg => globalThis.WorkerScript.onMessage(msg);

const URL = "http://127.0.0.1:1/worker/images/4096x2048/clouds.jpg";
const E1 = "\"e1\"", E2 = "\"e2\"";
const W = 1024, H = 512;
const MAP = jpeg(greyMap(waves, W), W, H, FORMS.colour);
let nextSeq = 1;

// Starts a request; returns { seq, x }.
function get(fields) {
    const seq = nextSeq++;
    sent.length = 0;
    post(Object.assign({ seq: seq, url: URL, ifNoneMatch: "", known: [] }, fields || {}));
    return { seq: seq, x: requests.at(-1) };
}

// The bytes of the picture handed over for seq.
function takeBytes(seq) {
    sent.length = 0;
    post({ take: seq });
    assert.equal(sent.length, 1);
    assert.deepEqual(Object.keys(sent[0]).sort(), ["seq", "text"]);
    assert.equal(sent[0].seq, seq);
    const prefix = "data:image/jpeg;base64,";
    assert.ok(sent[0].text.startsWith(prefix));
    return new Uint8Array(Buffer.from(sent[0].text.slice(prefix.length), "base64"));
}

// The one reply to the request, answered with a 200 and the bytes.
function replyTo(bytes, fields) {
    const r = get(fields);
    r.x.answer(200, { ETag: E1 }, bytes);
    assert.equal(sent.length, 1);
    return sent[0];
}

// The reply gives the packer's reason for refusing the bytes.
function checkReason(reply, bytes, name) {
    assert.equal(typeof reply.reason, "string", name);
    assert.notEqual(reply.reason, "", name);
    assert.equal(reply.reason, packCloudMap(bytes).reason, name);
}

function convert(args) {
    return new Uint8Array(execFileSync("magick", ["-", ...args, "jpg:-"], { input: MAP, maxBuffer: 1 << 28 }));
}

test("a request is one GET for bytes whose only header is If-None-Match, sent only with an ETag", () => {
    const { x } = get();
    assert.equal(x.method, "GET");
    assert.equal(x.url, URL);
    assert.equal(x.responseType, "arraybuffer");
    assert.deepEqual(x.headers, {});
    assert.ok(x.sent);
    x.cut();
    const second = get({ ifNoneMatch: E1, known: [E1] }).x;
    assert.deepEqual(second.headers, { "If-None-Match": E1 });
    second.cut();
});

test("a map in the server's form: announced as packed, handed over once as the packer's bytes", () => {
    for (const n of [0, 1, 2]) {
        // Files whose packed lengths leave every remainder of 3 for the text's end.
        const map = [MAP, jpeg(greyMap(blocks, W), W, H, FORMS.colour), jpeg(greyMap(waves, 512), 512, 256, FORMS.colour)][n];
        const packed = packCloudMap(map), { seq, x } = get();
        x.answer(200, { ETag: E1 }, map);
        assert.deepEqual(sent, [{ seq: seq, status: 200, etag: E1, outcome: "packed", width: packed.width, height: packed.height, reason: "" }]);
        assert.deepEqual(takeBytes(seq), packed.bytes);
        sent.length = 0;
        post({ take: seq });
        assert.equal(sent.length, 0, "nothing is left");
    }
});

test("files that cannot be packed are passed on as they are, with the packer's reason", () => {
    const unmirrored = Buffer.alloc(W * H, 0);
    for (let y = 0; y < H; ++y)
        unmirrored.fill(Math.floor(y / 2), y * W, (y + 1) * W);
    const files = {
        progressive: convert(["-interlace", "JPEG"]),
        "4:2:0": convert(["-sampling-factor", "2x2", "-modulate", "100,300,100", "-type", "TrueColor"]),
        unmirrored: jpeg(unmirrored, W, H, FORMS.colour),
        small: convert(["-resize", "64x32!"])
    };
    for (const [name, bytes] of Object.entries(files)) {
        const reply = replyTo(bytes);
        assert.equal(reply.outcome, "whole", name);
        assert.deepEqual([reply.width, reply.height], name === "small" ? [64, 32] : [W, H], name);
        checkReason(reply, bytes, name);
        assert.deepEqual(takeBytes(reply.seq), bytes, name);
    }
});

test("what cannot be shown is unusable: cut files, other files, other shapes, files too long for a message", () => {
    // A map whose header names a quantisation table that the file does not have.
    const noTable = MAP.slice(), at = noTable.findIndex((v, i) => v === 0xff && noTable[i + 1] === 0xdb);
    noTable[at + 1] = 0xfe;     // the first table becomes a comment
    const long = new Uint8Array(12582900);
    long.set(MAP.subarray(0, MAP.length - 2));
    long.set([0xff, 0xd9], long.length - 2);
    const files = {
        "cut in the picture": MAP.subarray(0, Math.floor(MAP.length / 2)),
        "cut in the header": MAP.subarray(0, 100),
        "no JPEG": new TextEncoder().encode("not a JPEG image. ".repeat(64)),
        empty: new Uint8Array(0),
        square: convert(["-resize", "512x512!"]),
        "wider than 8192": convert(["-resize", "8200x4100!"]),
        "without a table": noTable,
        "too long": long
    };
    for (const [name, bytes] of Object.entries(files)) {
        const reply = replyTo(bytes);
        assert.deepEqual(reply, { seq: reply.seq, status: 200, etag: E1, outcome: "unusable", width: 0, height: 0, reason: reply.reason }, name);
        checkReason(reply, bytes, name);
        sent.length = 0;
        post({ take: reply.seq });
        assert.equal(sent.length, 0, name);
    }
});

test("the longest text is the longest string Qt passes on", () => {
    // 12582894 bytes give 16777192 characters and with the prefix 16777215, one byte more is too long.
    // The file cannot be packed.
    const map = convert(["-interlace", "JPEG"]);
    for (const [length, outcome] of [[12582894, "whole"], [12582895, "unusable"]]) {
        const bytes = new Uint8Array(length);
        bytes.set(map.subarray(0, map.length - 2));
        bytes.set([0xff, 0xd9], length - 2);
        const reply = replyTo(bytes);
        assert.equal(reply.outcome, outcome);
        if (outcome === "whole") {
            sent.length = 0;
            post({ take: reply.seq });
            assert.equal(sent[0].text.length, 0xffffff);
        }
    }
});

test("a map whose packed picture is too long for a message is unusable, and the reply says so", () => {
    // Noise, which JPEG hardly compresses.
    const noise = (x, row) => {
        let v = Math.imul(x, 0x9e3779b1) ^ Math.imul(row, 0x85ebca6b);
        v = Math.imul(v ^ (v >>> 15), 0x2c1b3c6d);
        v = Math.imul(v ^ (v >>> 12), 0x297a2d39);
        return (v ^ (v >>> 15)) & 255;
    };
    const map = jpeg(greyMap(noise, 8192), 8192, 4096, FORMS.colour), packed = packCloudMap(map);
    assert.equal(packed.reason, undefined);
    assert.ok(packed.bytes.length > 12582894, packed.bytes.length + " bytes");
    const reply = replyTo(map);
    assert.deepEqual(reply, { seq: reply.seq, status: 200, etag: E1, outcome: "unusable", width: 0, height: 0,
        reason: "the packed picture is longer than a worker's message can carry" });
});

test("a 304 is unchanged; other statuses and a cut connection have failed", () => {
    let r = get({ ifNoneMatch: E1, known: [E1] });
    r.x.answer(304, { ETag: E1 }, null);
    assert.deepEqual(sent, [{ seq: r.seq, status: 304, etag: E1, outcome: "unchanged", width: 0, height: 0, reason: "" }]);
    for (const status of [204, 404, 500, 503]) {
        r = get();
        r.x.answer(status, {}, null);
        assert.deepEqual(sent, [{ seq: r.seq, status: status, etag: "", outcome: "failed", width: 0, height: 0, reason: "" }]);
    }
    r = get();
    r.x.status = 200;
    r.x.responseHeaders = { ETag: E2 };
    r.x.go(FakeXMLHttpRequest.LOADING);
    r.x.responseHeaders = {};
    r.x.cut();
    assert.deepEqual(sent, [{ seq: r.seq, status: 0, etag: "", outcome: "failed", width: 0, height: 0, reason: "" }]);
});

test("a 200 whose body is shorter than its Content-Length was cut off: it has failed", () => {
    for (const [bytes, outcome] of [[MAP.subarray(0, MAP.length / 2), "failed"], [MAP, "packed"]]) {
        const r = get();
        r.x.answer(200, { ETag: E1, "Content-Length": String(MAP.length) }, bytes);
        assert.equal(sent.length, 1);
        assert.equal(sent[0].outcome, outcome);
    }
});

test("a 200 with a known ETag is cut short at LOADING, one with another ETag is not", () => {
    for (const etag of [E1, E2]) {
        const r = get({ ifNoneMatch: E1, known: [E1, E2] });
        r.x.answer(200, { ETag: etag }, MAP);
        assert.equal(r.x.abortedAt, FakeXMLHttpRequest.LOADING);
        assert.deepEqual(sent, [{ seq: r.seq, status: 200, etag: etag, outcome: "unchanged", width: 0, height: 0, reason: "" }]);
    }
    const r = get({ ifNoneMatch: E1, known: [E1, E2] });
    r.x.answer(200, { ETag: "\"e3\"" }, MAP);
    assert.equal(r.x.abortedAt, 0);
    assert.equal(sent[0].outcome, "packed");
});

test("an abort always gets a reply: before, during and after the transfer, and for a request not known", () => {
    const aborted = seq => ({ seq: seq, status: 0, etag: "", outcome: "aborted", width: 0, height: 0, reason: "" });
    let r = get();
    post({ abort: r.seq });
    assert.equal(r.x.abortedAt, 1);
    assert.deepEqual(sent, [aborted(r.seq)]);

    r = get();
    r.x.status = 200;
    r.x.go(FakeXMLHttpRequest.LOADING);
    post({ abort: r.seq });
    assert.deepEqual(sent, [aborted(r.seq)]);
    // A late answer of the aborted request sends nothing.
    r.x.go(FakeXMLHttpRequest.DONE);
    assert.equal(sent.length, 1);

    // A picture that waits is announced again and handed over all the same.
    r = get();
    r.x.answer(200, { ETag: E1 }, MAP);
    post({ abort: r.seq });
    assert.equal(sent.length, 2);
    assert.deepEqual(sent[1], sent[0]);
    assert.equal(sent[1].outcome, "packed");
    assert.deepEqual(takeBytes(r.seq), packCloudMap(MAP).bytes);

    // The same for a whole picture, whose reason is repeated too.
    const progressive = convert(["-interlace", "JPEG"]);
    r = get();
    r.x.answer(200, { ETag: E1 }, progressive);
    post({ abort: r.seq });
    assert.equal(sent.length, 2);
    assert.deepEqual(sent[1], sent[0]);
    assert.equal(sent[1].outcome, "whole");
    checkReason(sent[1], progressive, "whole");
    sent.length = 0;
    post({ take: r.seq });
    sent.length = 0;
    post({ abort: r.seq });
    post({ abort: 12345 });
    assert.deepEqual(sent, [aborted(r.seq), aborted(12345)]);
});
