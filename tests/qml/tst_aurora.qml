// SPDX-License-Identifier: MIT
// Proof that Qt Quick imports the package's aurora module (the same file the Node tests import, with
// its imports of sunimage.mjs and clouds.mjs) and evaluates it to the same answers, that its picture
// URL decodes in an Image, and that the worker module loads in a WorkerScript's own engine and
// answers. The expected values are what the module returns under Node for the same inputs. The
// worker is asked only for a refused loopback port (127.0.0.1:9, where nothing listens).
import QtQuick
import QtTest
import "../../package/contents/ui/aurora.mjs" as Aurora
import "../node/aurora-fixtures.mjs" as Fixtures

Item {
    id: root

    property var reply: null

    Image {
        id: picture
        asynchronous: true
        cache: false
        visible: false
    }

    WorkerScript {
        id: worker
        source: "../../package/contents/ui/aurora-worker.mjs"
        onMessage: message => root.reply = message
    }

    TestCase {
        name: "Aurora"

        function test_textureOfTheK7File() {
            const t = Aurora.textureFromText(Fixtures.noaaText(Fixtures.synthJson(7)));
            // Node: 2026-12-22T01:28:00Z and 02:45:00Z, the maximum 100 %, the cap bound and the URL
            // length of a 233526-byte BMP.
            compare(t.observationMs, 1797902880000);
            compare(t.forecastMs, 1797907500000);
            compare(t.max, 100);
            verify(Math.abs(t.capCos - 0.7885038715377816) <= 1e-9, "capCos " + t.capCos);
            compare(t.url.length, 311390);
            compare(t.url.indexOf("data:image/bmp;base64,"), 0);
            compare(Object.keys(t).sort().join(","), "capCos,forecastMs,max,observationMs,url");

            picture.source = t.url;
            tryCompare(picture, "status", Image.Ready, 10000);
            compare(picture.sourceSize.width, Aurora.TEX_W);
            compare(picture.sourceSize.height, Aurora.TEX_H);
            // At least half of a 4K window's 4096×4096 texture atlas on one side keeps a picture out of it.
            verify(picture.sourceSize.width >= 2048);
        }

        function test_parseFailures() {
            const json = Fixtures.synthJson(3);
            verify(Aurora.parseOvation(Fixtures.noaaText(json)).max > 0);
            let failed = false;
            try {
                Aurora.parseOvation(Fixtures.noaaText(Fixtures.withoutTriple(json, 100)));
            } catch (e) {
                failed = true;
            }
            verify(failed, "a missing cell fails");
            compare(Aurora.fresh(1797907500000, 1797907500000 + 30 * 60000), true);
            compare(Aurora.fresh(1797907500000, 1797907500000 + 30 * 60000 + 1), false);
        }

        function test_workerAnswersARefusedRequest() {
            tryCompare(worker, "ready", true, 10000);
            root.reply = null;
            worker.sendMessage({ seq: 1, url: "http://127.0.0.1:9/json/ovation_aurora_latest.json", headers: {} });
            tryVerify(() => root.reply !== null, 10000, "the worker replies");
            compare(root.reply.seq, 1);
            compare(root.reply.status, 0);
            compare(root.reply.texture, null);
        }
    }
}
