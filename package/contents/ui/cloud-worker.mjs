// SPDX-License-Identifier: MIT
//
// One request for a live cloud map with everything that follows from the file, off the GUI thread: the
// WorkerScript module the cloud layer runs (`WorkerScript { source: "cloud-worker.mjs" }`). It performs the GET
// that clouds.mjs's hub decided on, packs the map (cloudpack.mjs), and holds the picture as a base64 data: URL until
// the layer asks for it, so that the layer chooses the moment at which several million characters are copied on the GUI
// thread. See docs/clouds.md.
//
// Protocol, one request per worker at a time:
//   { seq, url, ifNoneMatch, known }
//                     GET url, with the header If-None-Match unless ifNoneMatch is "", and no other header of its own.
//                     known: ETags whose bodies are not wanted. A map that cannot be packed is passed on whole. The
//                     reply is { seq, status, etag, outcome, width, height, reason }: status is the HTTP status (0 for a
//                     refused, failed or cut connection), etag the answer's ("" when absent), and outcome
//                       "unchanged"  a 304, or an answer with a known ETag, whose transfer is cut short
//                       "packed"     a packed picture of width × height texels waits
//                       "whole"      the file itself waits, a picture of width × height texels
//                       "unusable"   a complete answer that is neither
//                       "failed"     anything else, also a body shorter than its Content-Length
//                     reason says in a short English text why the file of a "whole" or "unusable" outcome was not packed;
//                     it is "" with every other outcome.
//   { take: seq }     hand the waiting picture over: { seq, text }. The worker keeps nothing of it.
//   { abort: seq }    end the request. It always gets a reply: { …, outcome: "aborted" }, or, when a picture waits already,
//                     that picture's reply once more.
//
// The worker's XMLHttpRequest uses the network access manager factory of the engine that created
// the WorkerScript, so a refusal there (the lock screen's greeter) applies here as well.

import { packCloudMap } from "./cloudpack.mjs";

let current = null; // { seq, xhr, known } of the request in flight
let waiting = null; // { reply, text } of the picture not yet handed over

// --- The picture's text -------------------------------------------------------------------------

const PREFIX = "data:image/jpeg;base64,";
// The longest string Qt passes in a worker's message; a longer one arrives as undefined.
const MAX_TEXT = 0xffffff;
const TEXT_TOO_LONG = "the packed picture is longer than a worker's message can carry";

const ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

function textRun(bytes, i, end, pairs) {
    const out = [];
    for (; i < end; i += 3) {
        const v = (bytes[i] << 16) | (bytes[i + 1] << 8) | bytes[i + 2];
        out.push(pairs[v >> 12], pairs[v & 4095]);
    }
    return out.join("");
}

// The bytes as a data: URL, or "" when it would be too long. Two characters per look-up: for a packed 8192x4096 map
// in Qt's engine faster than base64() of sunimage.mjs, which a small picture suits better.
function textOf(bytes) {
    const n = bytes.length, full = n - n % 3;
    if (PREFIX.length + 4 * Math.ceil(n / 3) > MAX_TEXT)
        return "";
    const pairs = [], parts = [PREFIX];
    for (let i = 0; i < 4096; i++)
        pairs.push(ALPHABET.charAt(i >> 6) + ALPHABET.charAt(i & 63));
    for (let i = 0; i < full; i += 12288)
        parts.push(textRun(bytes, i, Math.min(full, i + 12288), pairs));
    if (n - full === 1)
        parts.push(pairs[bytes[full] << 4] + "==");
    else if (n - full === 2)
        parts.push(pairs[(bytes[full] << 4) | (bytes[full + 1] >> 4)] + ALPHABET.charAt((bytes[full + 1] & 15) << 2) + "=");
    return parts.join("");
}

// --- The whole file -------------------------------------------------------------------------------

/**
 * { width, height } of a complete JPEG that Qt can decode and that is a map: twice as wide as high and at most 8192
 * texels wide; null for anything else. An Image that fails to decode logs its whole URL, here the picture, so what
 * cannot be decoded has to be told before: a readable header up to the scan with the tables that the scan needs,
 * and the marker that ends a picture at the end of the file.
 */
function mapSize(b) {
    if (b.length < 4 || b[0] !== 0xff || b[1] !== 0xd8 || b[b.length - 2] !== 0xff || b[b.length - 1] !== 0xd9)
        return null;
    const tables = [false, false, false, false];
    let frame = null, i = 2;
    for (;;) {
        while (i + 1 < b.length && b[i] === 0xff && b[i + 1] === 0xff)
            i++;                                    // fill bytes before a marker
        if (i + 4 > b.length || b[i] !== 0xff)
            return null;
        const marker = b[i + 1], from = i + 4, end = i + 2 + b[i + 2] * 256 + b[i + 3];
        if (marker < 0xc0 || (marker >= 0xd0 && marker <= 0xd9) || end < from || end > b.length)
            return null;
        if (marker === 0xdb) {
            for (let k = from; k < end; k += b[k] < 16 ? 65 : 129) {
                if ((b[k] & 15) > 3 || k + (b[k] < 16 ? 65 : 129) > end)
                    return null;
                tables[b[k] & 15] = true;
            }
        } else if (marker === 0xc0 || marker === 0xc1 || marker === 0xc2) {
            // Baseline, extended and progressive, 8 bits, grey or colour.
            const n = b[from + 5];
            if (frame !== null || end - from !== 6 + 3 * n || b[from] !== 8 || (n !== 1 && n !== 3))
                return null;
            frame = { height: b[from + 1] * 256 + b[from + 2], width: b[from + 3] * 256 + b[from + 4], components: {} };
            for (let k = from + 6; k < end; k += 3) {
                const across = b[k + 1] >> 4, down = b[k + 1] & 15;
                if (across < 1 || across > 4 || down < 1 || down > 4)
                    return null;
                frame.components[b[k]] = b[k + 2];
            }
        } else if (marker > 0xc2 && marker <= 0xcf && marker !== 0xc4) {
            return null;                            // a coding Qt's reader does not know
        } else if (marker === 0xda) {
            const n = b[from];
            if (frame === null || n < 1 || end - from !== 4 + 2 * n)
                return null;
            for (let k = 0; k < n; k++)
                if (!tables[frame.components[b[from + 1 + 2 * k]]])
                    return null;
            return frame.height > 0 && frame.width === 2 * frame.height && frame.width <= 8192
                ? { width: frame.width, height: frame.height } : null;
        }
        i = end;
    }
}

// --- The request ------------------------------------------------------------------------------------

// The picture made from the file: { outcome, width, height, text, reason }.
function pictureOf(bytes) {
    let reason = "";
    try {
        const packed = packCloudMap(bytes);
        if (packed.reason === undefined) {
            const text = textOf(packed.bytes);
            if (text !== "")
                return { outcome: "packed", width: packed.width, height: packed.height, text: text, reason: "" };
            reason = TEXT_TOO_LONG;
        } else {
            reason = packed.reason;
        }
    } catch (e) {
        // A fault of the packer is a file it cannot pack.
        reason = "the packer failed: " + e;
    }
    const size = mapSize(bytes), text = size !== null ? textOf(bytes) : "";
    return text !== "" ? { outcome: "whole", width: size.width, height: size.height, text: text, reason: reason }
        : { outcome: "unusable", width: 0, height: 0, text: "", reason: reason };
}

function send(seq, status, etag, outcome) {
    WorkerScript.sendMessage({ seq: seq, status: status, etag: etag, outcome: outcome, width: 0, height: 0, reason: "" });
}

function finish(request) {
    const x = request.xhr, status = x.status, etag = x.getResponseHeader("ETag") || "";
    if (status === 304 || status === 200 && etag !== "" && request.known.indexOf(etag) >= 0) {
        send(request.seq, status, etag, "unchanged");
        return;
    }
    if (status !== 200) {
        send(request.seq, status, etag, "failed");
        return;
    }
    const bytes = new Uint8Array(x.response);
    // A connection cut in the middle ends with status 0 as a rule, but at times Qt passes on what has arrived as a
    // complete answer (qtbase QHttpProtocolHandler::_q_receiveReply(), a closed socket without bytes to read).
    if (bytes.length < Number(x.getResponseHeader("Content-Length"))) {
        send(request.seq, status, etag, "failed");
        return;
    }
    const picture = pictureOf(bytes);
    const reply = { seq: request.seq, status: status, etag: etag, outcome: picture.outcome, width: picture.width, height: picture.height,
        reason: picture.reason };
    if (picture.text !== "")
        waiting = { reply: reply, text: picture.text };
    WorkerScript.sendMessage(reply);
}

function start(msg) {
    const x = new XMLHttpRequest();
    const request = { seq: msg.seq, xhr: x, known: msg.known };
    current = request;
    waiting = null;
    x.onreadystatechange = function () {
        if (current !== request)
            return;
        if (x.readyState === XMLHttpRequest.LOADING) {
            // A server that ignores the condition: the body is not needed. Not at HEADERS_RECEIVED, whose callback Qt's
            // readyRead() follows by reading from the connection that abort() has just deleted; the callback for
            // LOADING is its last statement.
            const etag = x.getResponseHeader("ETag") || "", status = x.status;
            if (status === 200 && etag !== "" && request.known.indexOf(etag) >= 0) {
                current = null;
                x.abort();
                send(request.seq, status, etag, "unchanged");
            }
        } else if (x.readyState === XMLHttpRequest.DONE) {
            current = null;
            finish(request);
        }
    };
    x.open("GET", msg.url);
    x.responseType = "arraybuffer";
    if (msg.ifNoneMatch !== "")
        x.setRequestHeader("If-None-Match", msg.ifNoneMatch);
    x.send();
}

function abort(seq) {
    if (waiting !== null && waiting.reply.seq === seq) {
        WorkerScript.sendMessage(waiting.reply);
        return;
    }
    if (current !== null && current.seq === seq) {
        const x = current.xhr;
        current = null;         // abort() calls the handler once more
        x.abort();
    }
    send(seq, 0, "", "aborted");
}

function take(seq) {
    if (waiting === null || waiting.reply.seq !== seq)
        return;
    const text = waiting.text;
    waiting = null;
    WorkerScript.sendMessage({ seq: seq, text: text });
}

WorkerScript.onMessage = function (msg) {
    if (msg.abort !== undefined)
        abort(msg.abort);
    else if (msg.take !== undefined)
        take(msg.take);
    else
        start(msg);
};
