// SPDX-License-Identifier: MIT
// Checks of package/contents/ui/aurora-worker.mjs, the WorkerScript module that requests, parses and
// encodes the aurora forecast: its message protocol with a fake WorkerScript and a fake
// XMLHttpRequest installed as globals before the module is imported (the module assigns
// WorkerScript.onMessage when it is evaluated). No request leaves the process.
import { test } from "node:test";
import assert from "node:assert/strict";

import { textureFromText } from "../../package/contents/ui/aurora.mjs";
import * as fx from "./aurora-fixtures.mjs";

const sent = [];
const requests = [];

class FakeXMLHttpRequest {
    static DONE = 4;
    constructor() {
        this.readyState = 0;
        this.status = 0;
        this.responseText = "";
        this.responseHeaders = {};
        this.method = "";
        this.url = "";
        this.headers = {};
        this.sent = false;
        this.aborted = false;
        this.onreadystatechange = null;
        requests.push(this);
    }
    open(method, url) {
        this.method = method;
        this.url = url;
        this.readyState = 1;
    }
    setRequestHeader(name, value) {
        this.headers[name] = value;
    }
    send() {
        this.sent = true;
    }
    abort() {
        this.aborted = true;
        // Qt's XMLHttpRequest reports DONE with status 0 on abort.
        this.finish(0, "", {});
    }
    getResponseHeader(name) {
        const v = this.responseHeaders[name];
        return v === undefined ? null : v;
    }
    // The fake server's answer.
    finish(status, text, headers) {
        this.status = status;
        this.responseText = text;
        this.responseHeaders = headers;
        this.readyState = FakeXMLHttpRequest.DONE;
        if (this.onreadystatechange)
            this.onreadystatechange();
    }
}

globalThis.WorkerScript = { onMessage: null, sendMessage(m) { sent.push(m); } };
globalThis.XMLHttpRequest = FakeXMLHttpRequest;
await import("../../package/contents/ui/aurora-worker.mjs");
const post = msg => globalThis.WorkerScript.onMessage(msg);

const URL = "http://127.0.0.1:1/worker/json/ovation_aurora_latest.json";
const ETAG = "W/\"e089e-6632efcbfd897\"";
const LAST_MODIFIED = "Tue, 22 Dec 2026 01:35:20 GMT";
const K7_TEXT = fx.noaaText(fx.synthJson(7));

function last() {
    return requests[requests.length - 1];
}

test("a request is one GET with exactly the given headers", () => {
    post({ seq: 1, url: URL, headers: { "If-None-Match": ETAG, "If-Modified-Since": LAST_MODIFIED } });
    const x = last();
    assert.equal(x.method, "GET");
    assert.equal(x.url, URL);
    assert.deepEqual(x.headers, { "If-None-Match": ETAG, "If-Modified-Since": LAST_MODIFIED });
    assert.ok(x.sent);
    post({ seq: 2, url: URL, headers: {} });
    assert.deepEqual(last().headers, {});
    assert.ok(last().sent);
});

test("a 200 with a forecast replies with the texture textureFromText gives and the validators", () => {
    sent.length = 0;
    post({ seq: 3, url: URL, headers: {} });
    last().finish(200, K7_TEXT, { ETag: ETAG, "Last-Modified": LAST_MODIFIED });
    assert.equal(sent.length, 1);
    assert.deepEqual(sent[0], { seq: 3, status: 200, etag: ETAG, lastModified: LAST_MODIFIED, texture: textureFromText(K7_TEXT) });
    assert.deepEqual(Object.keys(sent[0].texture).sort(), ["capCos", "forecastMs", "max", "observationMs", "url"]);
});

test("a 304, garbage and a refused connection reply without a texture", () => {
    sent.length = 0;
    post({ seq: 4, url: URL, headers: { "If-None-Match": ETAG } });
    last().finish(304, "", { ETag: ETAG });
    post({ seq: 5, url: URL, headers: {} });
    last().finish(200, "<html>garbage</html>", {});
    post({ seq: 6, url: URL, headers: {} });
    last().finish(200, fx.truncated(K7_TEXT, 0.9), { ETag: ETAG });
    post({ seq: 7, url: URL, headers: {} });
    last().finish(0, "", {});
    post({ seq: 8, url: URL, headers: {} });
    last().finish(503, "busy", {});
    assert.deepEqual(sent, [
        { seq: 4, status: 304, etag: ETAG, lastModified: "", texture: null },
        { seq: 5, status: 200, etag: "", lastModified: "", texture: null },
        { seq: 6, status: 200, etag: ETAG, lastModified: "", texture: null },
        { seq: 7, status: 0, etag: "", lastModified: "", texture: null },
        { seq: 8, status: 503, etag: "", lastModified: "", texture: null }
    ]);
});

test("an abort of the current request aborts it and sends no reply; an abort of another seq does nothing", () => {
    sent.length = 0;
    post({ seq: 9, url: URL, headers: {} });
    const x = last();
    post({ abort: 8 });
    assert.equal(x.aborted, false);
    post({ abort: 9 });
    assert.equal(x.aborted, true);
    assert.equal(sent.length, 0, "no reply for the aborted request");
    // A late answer of the aborted request sends nothing either.
    x.finish(200, K7_TEXT, {});
    assert.equal(sent.length, 0);
    post({ abort: 9 });
    // The next request works.
    post({ seq: 10, url: URL, headers: {} });
    last().finish(304, "", {});
    assert.deepEqual(sent, [{ seq: 10, status: 304, etag: "", lastModified: "", texture: null }]);
});
