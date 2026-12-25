// SPDX-License-Identifier: MIT
// Loopback test server for the live-cloud, live Sun image, aurora and ISS orbit tests
// (tools/clouds-test.sh). It binds to 127.0.0.1 on a free port only, prints "listening <port>", and
// serves a stand-in for the live cloud server, for NASA's SDO image, for NOAA's OVATION aurora
// forecast and for CelesTrak's elements of the ISS under per-test prefixes:
//
//   HEAD|GET /<prefix>/images/<resolution>/clouds.jpg
//            the map, per the prefix's behaviour: 304 without a body when If-None-Match equals its ETag,
//            otherwise the map with its ETag
//   HEAD|GET /<prefix>/assets/img/latest/latest_1024_HMIIC.jpg
//            the Sun's image (SDO's path), per the prefix's behaviour: 304 without a body when
//            If-None-Match equals its ETag or, without If-None-Match, If-Modified-Since equals its
//            Last-Modified; otherwise the image with its ETag, Last-Modified and SDO's
//            Cache-Control
//   HEAD|GET /<prefix>/json/ovation_aurora_latest.json
//            the aurora forecast (NOAA's path), per the prefix's behaviour, with the response
//            headers NOAA sends (Content-Type application/json, Cache-Control max-age=60, Expires,
//            Vary Accept-Encoding, Access-Control-Allow-Origin *, the weak ETag and Last-Modified):
//            304 without a body when If-None-Match equals its ETag or, without If-None-Match,
//            If-Modified-Since equals its Last-Modified; otherwise the file, gzip-encoded when the
//            request's Accept-Encoding has gzip, and always chunked without Content-Length
//   HEAD|GET /<prefix>/NORAD/elements/gp.php?<query>
//            the ISS's elements (CelesTrak's path), per the prefix's behaviour, with the response
//            headers CelesTrak sends (Content-Type text/plain; charset=UTF-8, Vary Accept-Encoding,
//            and no ETag, Last-Modified, Cache-Control or Expires), gzip-encoded when the request's
//            Accept-Encoding has gzip; with issRedirect set, a 301 to that address
//   HEAD|GET /<prefix>/moved/gp.php?<query>
//            the same text without a redirect: a target for issRedirect
//   POST     /_control/<prefix>   JSON merged into the prefix's behaviour:
//            etag (string; "" sends no ETag), status (HTTP status of map and image requests),
//            hang (true: never answer), delayMs (answer after this delay),
//            body ("map1" | "map2" | "whole" | "large" | "truncated" | "garbage": the GET body, from the fixture
//            directory, tests/clouds/cloud-fixtures.mjs), ignoreCondition (true: 200 with the map whatever
//            If-None-Match says), cut (true: the connection is closed after half the map or half the Sun's
//            image), slowMs (the map is sent in ten parts over this time), failSize (a resolution, e.g. "8192x4096", whose map is
//            answered 503; "" for none); for the Sun's image sdoBody ("sun1" | "sun2" | "nodisc" | "garbage"),
//            sdoEtag and sdoLastModified ("" sends none), sdoShort (true: the image's whole
//            Content-Length with a chunked body that ends after half the image, which Qt passes on as a
//            complete 200, as it does only now and then with a connection that is cut); for the aurora forecast noaaFile
//            ("ovation1" | "ovation2" | "garbage", the latter a truncated file), noaaEtag and
//            noaaLastModified ("" sends none); for the ISS's elements issText (the body; by default
//            a CSV answer of CelesTrak), issRedirect ("" for none, or the Location of a 301) and
//            hold (true: a request for them or their redirect's target is logged and its answer,
//            with the behaviour of the request's arrival, kept until a control request after which
//            hold is false; that one sends the prefix's kept answers in order); holdMap does the same
//            for the map's requests, each of the two with its own kept answers
//   POST     /_remove/<folder>    deletes that folder of the fixture directory, a plain name directly below it
//            (tests/pacing/tst_detailtiles.qml, tests/pack/tst_packwallpaper.qml and tests/settings/tst_detailpack.qml:
//            a folder of detail tiles removed while it is in use)
//   GET      /_log/<prefix>       JSON list of the prefix's requests: { method, path, ifNoneMatch, status, sent }
//            for a map (status 0 until it is answered; sent: whether the whole answer has been sent);
//            { method, path, ifNoneMatch, ifModifiedSince, userAgent, acceptLanguage } for the
//            Sun's image; { method, path, ifNoneMatch, ifModifiedSince, acceptEncoding, encoding }
//            for the aurora forecast (encoding: what was served, "gzip", "identity", or "" for a
//            304, an error status or a request not answered); { method, path, ifNoneMatch,
//            ifModifiedSince, acceptEncoding } for the ISS's elements and their redirect's target
//
// Every request line received is printed (method and request target), so the calling script
// can check what reached the server.
//
// Each fixture file is read from the fixture directory on first use and kept; a request whose fixture
// is missing there is answered 500 (the reason printed) and the server keeps running.
//
// Usage: node tests/clouds/server.mjs <fixture directory>
//   The directory may hold only the fixtures the caller's tests request: tools/clouds-test.sh
//   writes all of them, tools/pacing-test.sh only the aurora forecast's, the cloud maps and a folder to
//   remove. For the detail pack's tests it is a folder with only folders to remove.
import http from "node:http";
import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";

const fixtureDir = process.argv[2];
if (!fixtureDir) {
    console.error("usage: node tests/clouds/server.mjs <fixture directory>");
    process.exit(2);
}

// The fixture files of each body name. Each file is read on first use and kept; a request for a
// fixture missing from the directory is answered 500 and its reason printed, and the server keeps
// running, so a caller's directory needs only the fixtures its tests request.
const BODY_FILES = {
    map1: "map1.jpg",
    map2: "map2.jpg",
    whole: "whole.jpg",
    large: "large.jpg",
    truncated: "truncated.jpg",
    garbage: "garbage.jpg",
    sun1: "sun1.jpg",
    sun2: "sun2.jpg",
    nodisc: "nodisc.jpg"
};
// The aurora forecast's files (tests/clouds/aurora-fixtures.mjs), served as is or gzip-encoded.
const NOAA_FILES = {
    ovation1: "ovation1.json",
    ovation2: "ovation2.json",
    garbage: "ovation-garbage.json"
};
const fixtureCache = new Map();

// The bytes of the fixture file name (gzip-encoded with gzip true), read on first use; null when it
// cannot be read, after printing why.
function fixture(name, gzip) {
    const key = (gzip ? "gzip:" : "") + name;
    if (fixtureCache.has(key))
        return fixtureCache.get(key);
    let bytes;
    try {
        bytes = fs.readFileSync(path.join(fixtureDir, name));
        if (gzip)
            bytes = zlib.gzipSync(bytes);
    } catch (e) {
        console.log("fixture " + name + " unavailable: " + e.message);
        return null;
    }
    fixtureCache.set(key, bytes);
    return bytes;
}

function answerMissing(req, res) {
    res.writeHead(500, { "content-type": "text/plain", "content-length": "15" });
    res.end(req.method === "HEAD" ? undefined : "missing fixture");
}

function has(table, name) {
    return Object.prototype.hasOwnProperty.call(table, name);
}

// An answer of CelesTrak for the ISS as archived on the web (docs/iss-data.md "The file").
const ISS_CSV = "OBJECT_NAME,OBJECT_ID,EPOCH,MEAN_MOTION,ECCENTRICITY,INCLINATION,RA_OF_ASC_NODE,ARG_OF_PERICENTER,"
    + "MEAN_ANOMALY,EPHEMERIS_TYPE,CLASSIFICATION_TYPE,NORAD_CAT_ID,ELEMENT_SET_NO,REV_AT_EPOCH,BSTAR,MEAN_MOTION_DOT,"
    + "MEAN_MOTION_DDOT\r\nISS (ZARYA),1998-067A,2026-10-19T18:10:53.957280,15.48944864,.0006748,51.6325,43.6462,284.4745,"
    + "75.5495,0,U,25544,999,59106,.14619E-3,.76E-4,0\r\n";

const DEFAULT_BEHAVIOUR = { etag: "\"map1\"", status: 200, hang: false, delayMs: 0, body: "map1",
    ignoreCondition: false, cut: false, slowMs: 0, failSize: "",
    sdoBody: "sun1", sdoEtag: "\"319ed-6629680d69b83\"", sdoLastModified: "Mon, 14 Dec 2026 11:40:06 GMT",
    sdoShort: false,
    noaaFile: "ovation1", noaaEtag: "W/\"e089e-6632efcbfd897\"", noaaLastModified: "Tue, 22 Dec 2026 01:35:20 GMT",
    issText: ISS_CSV, issRedirect: "", hold: false, holdMap: false };
const behaviours = new Map();
// The answers kept by hold and by holdMap: prefix → functions that send them, in the order of the requests.
const kept = new Map();
const keptMaps = new Map();
const logs = new Map();
const sockets = new Set();

function behaviour(prefix) {
    if (!behaviours.has(prefix))
        behaviours.set(prefix, Object.assign({}, DEFAULT_BEHAVIOUR));
    return behaviours.get(prefix);
}

function log(prefix) {
    if (!logs.has(prefix))
        logs.set(prefix, []);
    return logs.get(prefix);
}

function keep(store, prefix, answer) {
    if (!store.has(prefix))
        store.set(prefix, []);
    store.get(prefix).push(answer);
}

function sendKept(store, prefix) {
    const answers = store.get(prefix) || [];
    store.delete(prefix);
    for (const answer of answers)
        answer();
}

// Answers a map and records in entry what was sent.
function answerMap(req, res, b, entry) {
    entry.status = b.status;
    res.on("finish", () => { entry.sent = true; });
    if (b.status < 200 || b.status >= 300) {
        res.writeHead(b.status, { "content-type": "text/plain", "content-length": "5" });
        res.end(req.method === "HEAD" ? undefined : "error");
        return;
    }
    const validators = b.etag ? { etag: b.etag } : {};
    if (b.etag && entry.ifNoneMatch === b.etag && !b.ignoreCondition) {
        entry.status = 304;
        res.writeHead(304, validators);
        res.end();
        return;
    }
    const body = fixture(BODY_FILES[has(BODY_FILES, b.body) ? b.body : "map1"]);
    if (body === null) {
        entry.status = 500;
        answerMissing(req, res);
        return;
    }
    res.writeHead(b.status, Object.assign({ "content-type": "image/jpeg", "content-length": String(body.length) }, validators));
    if (req.method === "HEAD")
        res.end();
    else if (b.cut)
        res.write(body.subarray(0, body.length >> 1), () => res.destroy());
    else if (b.slowMs > 0)
        sendSlowly(res, body, b.slowMs, 0);
    else
        res.end(body);
}

// Sends part n of ten, then the rest.
function sendSlowly(res, body, slowMs, n) {
    if (res.destroyed)
        return;
    const part = body.subarray(Math.floor(body.length * n / 10), Math.floor(body.length * (n + 1) / 10));
    if (n === 9) {
        res.end(part);
        return;
    }
    res.write(part);
    setTimeout(() => sendSlowly(res, body, slowMs, n + 1), slowMs / 10);
}

function answerSun(req, res, b) {
    if (b.status < 200 || b.status >= 300) {
        res.writeHead(b.status, { "content-type": "text/plain", "content-length": "5" });
        res.end(req.method === "HEAD" ? undefined : "error");
        return;
    }
    const validators = {};
    if (b.sdoEtag)
        validators.etag = b.sdoEtag;
    if (b.sdoLastModified)
        validators["last-modified"] = b.sdoLastModified;
    const noneMatch = req.headers["if-none-match"];
    const modifiedSince = req.headers["if-modified-since"];
    const unchanged = noneMatch !== undefined ? b.sdoEtag !== "" && noneMatch === b.sdoEtag
        : modifiedSince !== undefined && b.sdoLastModified !== "" && modifiedSince === b.sdoLastModified;
    const cacheControl = { "cache-control": "no-cache, no-store, must-revalidate" };
    if (unchanged) {
        res.writeHead(304, Object.assign({}, validators, cacheControl));
        res.end();
        return;
    }
    const body = fixture(BODY_FILES[has(BODY_FILES, b.sdoBody) ? b.sdoBody : "sun1"]);
    if (body === null) {
        answerMissing(req, res);
        return;
    }
    const headers = Object.assign({ "content-type": "image/jpeg", "content-length": String(body.length) }, validators, cacheControl);
    const half = body.subarray(0, body.length >> 1);
    if (req.method === "HEAD") {
        res.writeHead(200, headers);
        res.end();
    } else if (b.cut) {
        res.writeHead(200, headers);
        res.write(half, () => res.destroy());
    } else if (b.sdoShort) {
        res.writeHead(200, Object.assign(headers, { "transfer-encoding": "chunked" }));
        res.end(half);
    } else {
        res.writeHead(200, headers);
        res.end(body);
    }
}

// Answers the aurora forecast and records in entry.encoding what was served.
function answerNoaa(req, res, b, entry) {
    if (b.status < 200 || b.status >= 300) {
        res.writeHead(b.status, { "content-type": "text/plain", "content-length": "5" });
        res.end(req.method === "HEAD" ? undefined : "error");
        return;
    }
    const common = {
        "cache-control": "max-age=60",
        "expires": new Date(Date.now() + 60000).toUTCString(),
        "vary": "Accept-Encoding",
        "access-control-allow-origin": "*"
    };
    if (b.noaaEtag)
        common.etag = b.noaaEtag;
    const noneMatch = req.headers["if-none-match"];
    const modifiedSince = req.headers["if-modified-since"];
    const unchanged = noneMatch !== undefined ? b.noaaEtag !== "" && noneMatch === b.noaaEtag
        : modifiedSince !== undefined && b.noaaLastModified !== "" && modifiedSince === b.noaaLastModified;
    if (unchanged) {
        res.writeHead(304, common);
        res.end();
        return;
    }
    const gzip = /\bgzip\b/.test(req.headers["accept-encoding"] || "");
    const file = fixture(NOAA_FILES[has(NOAA_FILES, b.noaaFile) ? b.noaaFile : "ovation1"], gzip);
    if (file === null) {
        answerMissing(req, res);
        return;
    }
    const headers = Object.assign({ "content-type": "application/json" }, common);
    if (b.noaaLastModified)
        headers["last-modified"] = b.noaaLastModified;
    if (gzip)
        headers["content-encoding"] = "gzip";
    // No Content-Length: Node sends the body chunked, as NOAA's server does.
    res.writeHead(200, headers);
    entry.encoding = gzip ? "gzip" : "identity";
    if (req.method !== "HEAD")
        res.write(file);
    res.end();
}

// Answers the ISS's elements; the redirect's target (moved true) never redirects.
function answerIss(req, res, b, moved) {
    if (b.issRedirect && !moved) {
        res.writeHead(301, { "location": b.issRedirect, "content-type": "text/html", "content-length": "5" });
        res.end(req.method === "HEAD" ? undefined : "moved");
        return;
    }
    if (b.status !== 200) {
        res.writeHead(b.status, { "content-type": "text/plain", "content-length": "5" });
        res.end(req.method === "HEAD" ? undefined : "error");
        return;
    }
    const gzip = /\bgzip\b/.test(req.headers["accept-encoding"] || "");
    const body = gzip ? zlib.gzipSync(b.issText) : Buffer.from(b.issText);
    const headers = { "content-type": "text/plain; charset=UTF-8", "vary": "Accept-Encoding", "content-length": String(body.length) };
    if (gzip)
        headers["content-encoding"] = "gzip";
    res.writeHead(200, headers);
    res.end(req.method === "HEAD" ? undefined : body);
}

const server = http.createServer((req, res) => {
    console.log(req.method + " " + req.url);
    let m;
    if (req.method === "POST" && (m = /^\/_control\/([A-Za-z0-9_-]+)$/.exec(req.url))) {
        let text = "";
        req.setEncoding("utf8");
        req.on("data", chunk => { text += chunk; });
        req.on("end", () => {
            try {
                Object.assign(behaviour(m[1]), text ? JSON.parse(text) : {});
                if (!behaviour(m[1]).hold)
                    sendKept(kept, m[1]);
                if (!behaviour(m[1]).holdMap)
                    sendKept(keptMaps, m[1]);
                res.writeHead(200, { "content-type": "application/json" });
                res.end(JSON.stringify(behaviour(m[1])));
            } catch (e) {
                res.writeHead(400, { "content-type": "text/plain" });
                res.end(String(e));
            }
        });
        return;
    }
    if (req.method === "POST" && (m = /^\/_remove\/([A-Za-z0-9_-]+)$/.exec(req.url))) {
        const folder = path.join(fixtureDir, m[1]);
        const found = fs.existsSync(folder) && fs.lstatSync(folder).isDirectory();
        if (found)
            fs.rmSync(folder, { recursive: true });
        res.writeHead(found ? 200 : 404, { "content-type": "text/plain" });
        res.end(found ? "removed" : "no such folder");
        return;
    }
    if (req.method === "GET" && (m = /^\/_log\/([A-Za-z0-9_-]+)$/.exec(req.url))) {
        res.writeHead(200, { "content-type": "application/json" });
        res.end(JSON.stringify(log(m[1])));
        return;
    }
    if ((req.method === "HEAD" || req.method === "GET")
        && (m = /^\/([A-Za-z0-9_-]+)\/images\/([0-9]+x[0-9]+)\/clouds\.jpg$/.exec(req.url))) {
        const entry = { method: req.method, path: req.url, ifNoneMatch: req.headers["if-none-match"] || "", status: 0, sent: false };
        log(m[1]).push(entry);
        const b = Object.assign({}, behaviour(m[1]));
        if (b.failSize === m[2])
            b.status = 503;
        if (b.hang)
            return; // never answered; the client aborts or times out
        if (b.holdMap)
            keep(keptMaps, m[1], () => answerMap(req, res, b, entry));
        else if (b.delayMs > 0)
            setTimeout(() => answerMap(req, res, b, entry), b.delayMs);
        else
            answerMap(req, res, b, entry);
        return;
    }
    if ((req.method === "HEAD" || req.method === "GET")
        && (m = /^\/([A-Za-z0-9_-]+)\/assets\/img\/latest\/latest_1024_HMIIC\.jpg$/.exec(req.url))) {
        const entry = {
            method: req.method,
            path: req.url,
            ifNoneMatch: req.headers["if-none-match"] || "",
            ifModifiedSince: req.headers["if-modified-since"] || "",
            userAgent: req.headers["user-agent"] || "",
            acceptLanguage: req.headers["accept-language"] || ""
        };
        log(m[1]).push(entry);
        const b = Object.assign({}, behaviour(m[1]));
        if (b.hang)
            return; // never answered; the client aborts or times out
        if (b.delayMs > 0)
            setTimeout(() => answerSun(req, res, b), b.delayMs);
        else
            answerSun(req, res, b);
        return;
    }
    if ((req.method === "HEAD" || req.method === "GET")
        && (m = /^\/([A-Za-z0-9_-]+)\/json\/ovation_aurora_latest\.json$/.exec(req.url))) {
        const entry = {
            method: req.method,
            path: req.url,
            ifNoneMatch: req.headers["if-none-match"] || "",
            ifModifiedSince: req.headers["if-modified-since"] || "",
            acceptEncoding: req.headers["accept-encoding"] || "",
            encoding: ""
        };
        log(m[1]).push(entry);
        const b = Object.assign({}, behaviour(m[1]));
        if (b.hang)
            return; // never answered; the client aborts or times out
        if (b.delayMs > 0)
            setTimeout(() => answerNoaa(req, res, b, entry), b.delayMs);
        else
            answerNoaa(req, res, b, entry);
        return;
    }
    if ((req.method === "HEAD" || req.method === "GET")
        && (m = /^\/([A-Za-z0-9_-]+)\/(NORAD\/elements|moved)\/gp\.php(\?.*)?$/.exec(req.url))) {
        log(m[1]).push({
            method: req.method,
            path: req.url,
            ifNoneMatch: req.headers["if-none-match"] || "",
            ifModifiedSince: req.headers["if-modified-since"] || "",
            acceptEncoding: req.headers["accept-encoding"] || ""
        });
        const b = Object.assign({}, behaviour(m[1]));
        const moved = m[2] === "moved";
        if (b.hang)
            return; // never answered; the client aborts or times out
        if (b.hold) {
            keep(kept, m[1], () => answerIss(req, res, b, moved));
            return;
        }
        if (b.delayMs > 0)
            setTimeout(() => answerIss(req, res, b, moved), b.delayMs);
        else
            answerIss(req, res, b, moved);
        return;
    }
    // Anything else, including a request target with a fragment, is logged above and refused.
    res.writeHead(404, { "content-type": "text/plain" });
    res.end("not found");
});

server.on("connection", socket => {
    sockets.add(socket);
    socket.on("close", () => sockets.delete(socket));
    socket.on("error", () => {});
});
server.on("clientError", (err, socket) => socket.destroy());

function stop() {
    server.close();
    for (const socket of sockets)
        socket.destroy();
    process.exit(0);
}
process.on("SIGTERM", stop);
process.on("SIGINT", stop);

server.listen(0, "127.0.0.1", () => {
    const address = server.address();
    if (!address || address.address !== "127.0.0.1") {
        console.error("refusing to serve on " + JSON.stringify(address) + ": loopback only");
        process.exit(1);
    }
    console.log("listening " + address.port);
});
