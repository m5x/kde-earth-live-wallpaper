// SPDX-License-Identifier: MIT
//
// The aurora forecast's request, parsing and encoding off the GUI thread: the WorkerScript module
// the aurora layer runs (`WorkerScript { source: "aurora-worker.mjs" }`). It performs the GET that
// aurora.mjs's agent decided on, parses NOAA's file and encodes the picture with textureFromText, and
// sends back a small plain object, so that none of that work runs on the GUI thread. See
// docs/aurora-data.md.
//
// Protocol, one request at a time:
//   { seq, url, headers }  GET url with the headers (the conditional headers of the agent); the
//                          reply is { seq, status, etag, lastModified, texture }: status is the HTTP
//                          status (0 for a refused or failed connection), etag and lastModified the
//                          response's validators ("" when absent), texture textureFromText's
//                          { url, observationMs, forecastMs, capCos, max } for a 200 whose body
//                          parses, null otherwise.
//   { abort: seq }         abort the request seq if it is the current one; an aborted request sends
//                          no reply. Any other seq is ignored.
//
// The worker's XMLHttpRequest uses the network access manager factory of the engine that created
// the WorkerScript, so a refusal there (the lock screen's greeter) applies here as well.

import { textureFromText } from "./aurora.mjs";

let current = null; // { seq, xhr } of the request in flight

function textureOf(x) {
    if (x.status !== 200)
        return null;
    try {
        return textureFromText(x.responseText);
    } catch (e) {
        return null;
    }
}

function start(msg) {
    const seq = msg.seq;
    const x = new XMLHttpRequest();
    const request = { seq: seq, xhr: x };
    current = request;
    x.onreadystatechange = function () {
        if (x.readyState !== XMLHttpRequest.DONE || current !== request)
            return;
        current = null;
        WorkerScript.sendMessage({
            seq: seq,
            status: x.status,
            etag: x.getResponseHeader("ETag") || "",
            lastModified: x.getResponseHeader("Last-Modified") || "",
            texture: textureOf(x)
        });
    };
    x.open("GET", msg.url);
    const headers = msg.headers || {};
    for (const name in headers)
        x.setRequestHeader(name, headers[name]);
    x.send();
}

WorkerScript.onMessage = function (msg) {
    if (msg.abort !== undefined) {
        if (current !== null && current.seq === msg.abort) {
            const x = current.xhr;
            current = null;
            x.abort();
        }
        return;
    }
    start(msg);
};
