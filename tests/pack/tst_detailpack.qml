// SPDX-License-Identifier: MIT
// Whether the wallpaper would find an installed detail pack: the lookup with StandardPaths and the look into
// the folder with the package's own DetailFolder.qml. Not a test of its own: tools/check-detail-pack.sh
// installs, upgrades and removes the pack in a scratch data directory and calls one of the functions after
// each step, the one whose state it expects.
import QtCore
import QtQuick
import QtTest
import "../../build/package/contents/ui"
import "../../build/package/contents/ui/detail.mjs" as Detail

TestCase {
    id: testCase

    name: "DetailPack"

    readonly property string tiles: "kpackage/generic/io.github.m5x.earthlive.detail/contents/tiles-1"

    Component {
        id: folderComponent

        DetailFolder {}
    }

    function locateFile() {
        return StandardPaths.locate(StandardPaths.GenericDataLocation, tiles + "/day-0-0.ktx").toString();
    }

    function locateFolder() {
        return StandardPaths.locate(StandardPaths.GenericDataLocation, tiles, StandardPaths.LocateDirectory).toString();
    }

    // The pack is found below the data directory base, and all its files are there.
    function verifyFoundIn(base) {
        compare(locateFile(), base + "/" + tiles + "/day-0-0.ktx");
        compare(locateFolder(), base + "/" + tiles);
        const folder = createTemporaryObject(folderComponent, testCase, { folder: locateFolder(), files: Detail.folderFiles() });
        verify(folder !== null);
        tryVerify(() => folder.state !== "");
        compare(folder.state, "complete");
    }

    // Installed by kpackagetool6 for the user.
    function test_foundForTheUser() {
        verifyFoundIn(StandardPaths.writableLocation(StandardPaths.GenericDataLocation).toString());
    }

    // In the first folder of XDG_DATA_DIRS and not in the user's.
    function test_foundInTheSystem() {
        verifyFoundIn(StandardPaths.standardLocations(StandardPaths.GenericDataLocation)[1].toString());
    }

    function test_absent() {
        compare(locateFile(), "");
        compare(locateFolder(), "");
    }
}
