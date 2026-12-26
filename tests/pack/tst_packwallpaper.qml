// SPDX-License-Identifier: MIT
// The assembled WallpaperView (build/package) with the detail pack in each of its states, under Mesa llvmpipe on
// Xvfb. Not a test of its own: tools/detail-pack-test.sh fills one scratch data directory per state with the pack
// of generated single-colour tiles (tests/render/detail-fixtures.mjs, colours/) and calls one function for each,
// in a process of its own, because the state lies in files that QML can neither write nor delete:
// - complete, in the user's folder (whose path has a space, a letter outside ASCII and "#", "?" and "%", which mean
//   something in a URL) or in a system folder only: the wallpaper finds the tiles and draws the ground in their
//   colour; with DetailTiles false the picture is that of the 8K maps;
// - no pack, or one of another format: the picture of the 8K maps, without a message;
// - an incomplete one: the same picture and one warning, which only switching off and on repeats;
// - one removed while it is shown (by the loopback server, tests/clouds/server.mjs): the window drawn stays, the
//   next one falls back to the 8K maps without a message, and after off and on no pack is found.
// The clock is stopped on a June morning on which both places are in daylight. The view is fine-tuned so close that the
// 264-texel tiles have full weight. Clouds, night sky, auroras, station and the Sun's image are off.
import QtCore
import QtQuick
import QtQuick.Window
import QtTest
import "../../build/detail-pack/wallpaper/server.mjs" as Server

Item {
    id: root

    width: 320
    height: 180

    TestCase {
        id: testCase

        name: "PackWallpaper"
        when: windowShown

        readonly property real t0: Date.UTC(2026, 5, 21, 7, 0, 0)
        readonly property string tiles: "/kpackage/generic/io.github.m5x.earthlive.detail/contents/tiles-1/"
        readonly property var none: Qt.vector4d(0, 0, 0, 0)
        // Bohemia, on the tile of column 3 and row 0, in the window of the columns 2 and 3; and a place in the
        // Taklamakan, two windows on.
        readonly property var europe: ({ PlaceLatitude: 49.5, PlaceLongitude: 15.5 })
        readonly property var asia: ({ PlaceLatitude: 39, PlaceLongitude: 100 })

        SignalSpy {
            id: frameSpy
            signalName: "frameSwapped"
        }

        function init() {
            failOnWarning(/./);
        }

        // --- Helpers ------------------------------------------------------------------

        function config(entries) {
            return Object.assign({ Clouds: "off", SunLiveImage: false, NightSky: false, Auroras: false, Iss: false,
                PlaceChosen: true, PlaceName: "Test", View: "closeUp", FineTuned: true, Zoom: 8, Pitch: 0, Heading: 0, Tilt: 0,
                Fov: 30, ShiftX: 0, ShiftY: 0 }, europe, entries);
        }

        function create(entries) {
            compare(GraphicsInfo.api, GraphicsInfo.OpenGL, "scene graph is not using the OpenGL RHI");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/WallpaperView.qml"));
            compare(component.status, Component.Ready, "WallpaperView.qml failed to load: " + component.errorString());
            const holder = createTemporaryQmlObject("import QtQuick; Item { visible: false; width: 320; height: 180 }", root, "holder");
            const wallpaper = createTemporaryObject(component, holder, { width: 320, height: 180, configuration: config(entries) });
            verify(wallpaper, "WallpaperView could not be instantiated");
            const view = findChild(wallpaper, "earthView");
            verify(view, "EarthView 'earthView' not found");
            view.timeScale = 0;
            view.clockStart = t0;
            holder.visible = true;
            return { wallpaper: wallpaper, view: view, layer: findChild(view, "detailTiles") };
        }

        // Applies the entries and waits until the camera has arrived.
        function configure(r, entries) {
            r.wallpaper.configuration = config(entries);
            tryVerify(() => !r.view.flying && Math.abs(r.view.cameraParams.lon - r.wallpaper.settings.place.lon) < 1e-9
                && Math.abs(r.view.cameraParams.lat - r.wallpaper.settings.place.lat) < 1e-9, 20000, "the camera arrives");
        }

        function grab(r) {
            tryVerify(() => r.view.ready, 30000, "the view is not ready");
            for (let i = 0; i < 2; ++i) {
                frameSpy.target = root.Window.window;
                frameSpy.clear();
                r.view.boost(0);
                root.Window.window.update();
                frameSpy.wait(30000);
            }
            return grabImage(r.view);
        }

        // Waits until the globe is drawn with the fine relief picture, which comes back once the tiles are gone.
        function waitFinePicture(r) {
            const fine = findChild(r.view, "normalSpecularImage"), effect = findChild(r.view, "earthEffect");
            tryVerify(() => r.view.ready && fine.status === Image.Ready && effect.normalSpecularMap === fine, 30000, "the fine relief picture is drawn");
        }

        // Points spread over dry ground, the view's middle included.
        function points() {
            const list = [];
            for (let y = 30; y < 180; y += 30)
                for (let x = 40; x < 280; x += 40)
                    list.push([x, y]);
            return list;
        }

        // Whether every point shows the ground of the tile 3/0, whose colour is 132, 130, 0: bright, red and green alike
        // and no blue. The 8K map is darker there, and different from point to point.
        function showsTile(image) {
            const pixels = points().map(p => [image.red(p[0], p[1]), image.green(p[0], p[1]), image.blue(p[0], p[1])]);
            return pixels.every(c => c[1] > 60 && Math.abs(c[0] - c[1]) <= 4 && c[2] <= 4);
        }

        function base(r) {
            return r.view.detailTileBase.toString();
        }

        // --- Complete ---------------------------------------------------------------------

        function verifyComplete(folder) {
            const r = create({});
            compare(base(r), folder);
            tryVerify(() => r.view.detailShown, 30000, "the tiles are shown");
            compare(r.view.detailWindow, Qt.vector4d(2, 2, 0, 1));
            const tiled = grab(r);
            verify(showsTile(tiled), "the ground has the tile's colour");

            configure(r, { DetailTiles: false });
            tryVerify(() => !r.view.detailShown, 5000, "switched off");
            compare(base(r), "");
            waitFinePicture(r);
            const plain = grab(r);
            verify(!showsTile(plain), "the ground of the 8K maps");
            const other = create({ DetailTiles: false });
            verify(grab(other).equals(plain), "the picture of a wallpaper that never had tiles");
            compare(other.layer.filesRequested, 0);
            other.wallpaper.parent.visible = false;

            configure(r, { DetailTiles: true });
            tryVerify(() => r.view.detailShown, 30000, "switched on again");
            compare(base(r), folder);
            verify(grab(r).equals(tiled), "the tiles again");
        }

        function test_completeForTheUser() {
            verifyComplete(StandardPaths.writableLocation(StandardPaths.GenericDataLocation).toString() + tiles);
        }

        function test_completeInTheSystem() {
            verifyComplete(StandardPaths.standardLocations(StandardPaths.GenericDataLocation)[1].toString() + tiles);
        }

        // --- No tiles to draw -----------------------------------------------------------------

        // The picture with the entry on is the one with it off, and no file is requested.
        function verifyPlain(r) {
            waitFinePicture(r);
            const on = grab(r);
            verify(!r.view.detailShown);
            compare(r.view.detailWindow, none);
            compare(r.layer.filesRequested, 0);
            configure(r, { DetailTiles: false });
            verify(grab(r).equals(on), "the picture without tiles");
        }

        function test_absent() {
            const r = create({});
            compare(r.view.detailTiles, true);
            compare(base(r), "");
            tryVerify(() => r.view.ready, 30000);
            wait(500);
            verifyPlain(r);
        }

        function test_incomplete() {
            const warning = /DetailTiles: only 35 of the 36 tiles are in .*; the 8K maps are shown instead/;
            // Each ignoreWarning takes one message; any further one fails.
            ignoreWarning(warning);
            const r = create({});
            compare(base(r), StandardPaths.writableLocation(StandardPaths.GenericDataLocation).toString() + tiles);
            tryVerify(() => r.layer.failed, 30000, "the folder is refused");
            // Another entry and another window bring no second look.
            configure(r, { OrbitSpeed: 1 });
            configure(r, asia);
            configure(r, {});
            wait(500);
            verify(r.layer.failed);
            verifyPlain(r);
            // Off and on brings exactly one.
            ignoreWarning(warning);
            configure(r, {});
            tryVerify(() => r.layer.failed, 30000, "the folder is refused again");
            wait(500);
        }

        // --- Removed while in use ----------------------------------------------------------------

        function test_removed() {
            const r = create({});
            tryVerify(() => r.view.detailShown, 30000, "the tiles are shown");
            const tiled = grab(r), folder = base(r);
            const xhr = new XMLHttpRequest();
            xhr.open("POST", Server.BASE + "/_remove/tiles-1");
            xhr.send();
            tryVerify(() => xhr.readyState === XMLHttpRequest.DONE, 5000);
            compare(xhr.status, 200, xhr.responseText);

            verify(grab(r).equals(tiled), "the window stays");
            configure(r, { OrbitSpeed: 1 });
            wait(500);
            compare(base(r), folder, "another entry brings no new lookup");
            verify(grab(r).equals(tiled), "the window stays after a change of another entry");

            configure(r, asia);
            tryVerify(() => !r.view.detailShown && r.layer.failed, 30000, "the next window falls back");
            compare(r.view.detailWindow, none);
            const on = grab(r);
            configure(r, Object.assign({ DetailTiles: false }, asia));
            verify(grab(r).equals(on), "the picture without tiles");
            configure(r, asia);
            compare(base(r), "", "no pack is found any more");
        }
    }
}
