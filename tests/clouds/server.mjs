// SPDX-License-Identifier: MIT
// Loopback test server for the live-cloud tests (tools/clouds-test.sh). It binds to
// 127.0.0.1 on a free port only, prints "listening <port>", and serves a stand-in for the
// live cloud server under per-test prefixes:
//
//   HEAD|GET /<prefix>/images/<resolution>/clouds.jpg   the map, per the prefix's behaviour
//   POST     /_control/<prefix>   JSON merged into the prefix's behaviour:
//            etag (string; "" sends no ETag), status (HTTP status of map requests),
//            hang (true: never answer), delayMs (answer after this delay),
//            body ("map1" | "map2" | "big" | "garbage": the GET body, from the fixture
//            directory)
//   GET      /_log/<prefix>       JSON list of the prefix's map requests: { method, path }
//
// Every request line received is printed (method and request target), so the calling script
// can check what reached the server.
//
// Usage: node tests/clouds/server.mjs <fixture directory>
import http from "node:http";
import fs from "node:fs";
import path from "node:path";

const fixtureDir = process.argv[2];
if (!fixtureDir) {
    console.error("usage: node tests/clouds/server.mjs <fixture directory>");
    process.exit(2);
}

const bodies = {
    map1: fs.readFileSync(path.join(fixtureDir, "map1.jpg")),
    map2: fs.readFileSync(path.join(fixtureDir, "map2.jpg")),
    big: fs.readFileSync(path.join(fixtureDir, "big.jpg")),
    garbage: fs.readFileSync(path.join(fixtureDir, "garbage.jpg"))
};
const DEFAULT_BEHAVIOUR = { etag: "\"map1\"", status: 200, hang: false, delayMs: 0, body: "map1" };
const behaviours = new Map();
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

function answerMap(req, res, b) {
    if (b.status < 200 || b.status >= 300) {
        res.writeHead(b.status, { "content-type": "text/plain", "content-length": "5" });
        res.end(req.method === "HEAD" ? undefined : "error");
        return;
    }
    const body = bodies[b.body] || bodies.map1;
    const headers = { "content-type": "image/jpeg", "content-length": String(body.length) };
    if (b.etag)
        headers.etag = b.etag;
    res.writeHead(b.status, headers);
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
                res.writeHead(200, { "content-type": "application/json" });
                res.end(JSON.stringify(behaviour(m[1])));
            } catch (e) {
                res.writeHead(400, { "content-type": "text/plain" });
                res.end(String(e));
            }
        });
        return;
    }
    if (req.method === "GET" && (m = /^\/_log\/([A-Za-z0-9_-]+)$/.exec(req.url))) {
        res.writeHead(200, { "content-type": "application/json" });
        res.end(JSON.stringify(log(m[1])));
        return;
    }
    if ((req.method === "HEAD" || req.method === "GET")
        && (m = /^\/([A-Za-z0-9_-]+)\/images\/([0-9]+x[0-9]+)\/clouds\.jpg$/.exec(req.url))) {
        log(m[1]).push({ method: req.method, path: req.url });
        const b = Object.assign({}, behaviour(m[1]));
        if (b.hang)
            return; // never answered; the client aborts or times out
        if (b.delayMs > 0)
            setTimeout(() => answerMap(req, res, b), b.delayMs);
        else
            answerMap(req, res, b);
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
