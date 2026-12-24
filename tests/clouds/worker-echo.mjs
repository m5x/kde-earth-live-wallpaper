// SPDX-License-Identifier: MIT
// A WorkerScript module that sends every message back. Qt Quick runs every WorkerScript of one QML
// engine in one thread, in the order of their creation, so the reply shows that the workers created
// before it have been set up (tests/clouds/tst_aurorawallpaper.qml).
WorkerScript.onMessage = function (message) {
    WorkerScript.sendMessage(message);
};
