// SPDX-License-Identifier: MIT
// The installed detail pack (docs/settings.md "Map detail"): a package of its own with NASA's full-resolution
// maps as tiles (detail.mjs PACK_ID), looked up in the user's data folder first and then in the system's
// (XDG_DATA_DIRS). The wallpaper asks for the folder of its tiles (WallpaperView.qml), the settings page for
// its state too (DisplaySection.qml). Nothing is looked up unless one of the functions is called: no timer, no
// file watcher, no network.
import QtCore
import QtQuick
import "detail.mjs" as Detail

QtObject {
    id: root

    // The pack's state as of the last look(): "" before the first one, then
    // - "missing": no pack is installed;
    // - "otherFormat": one is, but without tiles in the format this version draws (detail.mjs TILES_FOLDER);
    // - "installed": its folder is there, and holds every tile unless the answer is still to come;
    // - "incomplete": files are missing; present says how many are there;
    // - "unreadable": its folder is there but cannot be listed, so the wallpaper shows the 8K maps.
    // Only the names are looked at, so a tile that cannot be read counts as there.
    property string state: ""
    property int present: 0

    // The listing in progress (a DetailFolder), or null; and its component, made on first use.
    property var folder: null
    property Component folderComponent: null

    readonly property string packFolder: "kpackage/generic/" + Detail.PACK_ID + "/"

    // The URL of the folder of the installed tiles, ending in "/", or "". The folder is asked for, not one of its
    // files, so that a pack without some of them is found and reported as incomplete.
    function tileBase(): string {
        const found = StandardPaths.locate(StandardPaths.GenericDataLocation, root.packFolder + Detail.TILES_FOLDER,
            StandardPaths.LocateDirectory).toString();
        return found === "" ? "" : found + "/";
    }

    // Looks for the pack and counts its files. The count follows a moment later; until then a pack that was
    // not known to be incomplete or unreadable is "installed".
    function look() {
        root.drop();
        const base = root.tileBase();
        if (base === "") {
            root.state = root.stateWithoutTiles();
            return;
        }
        if (root.state !== "incomplete" && root.state !== "unreadable")
            root.state = "installed";
        if (root.folderComponent === null)
            root.folderComponent = Qt.createComponent("DetailFolder.qml");
        // Without Qt's FolderListModel module nothing can be counted.
        if (root.folderComponent.status !== Component.Ready)
            return;
        root.folder = root.folderComponent.createObject(root, { folder: base, files: Detail.folderFiles() });
        root.folderStateChanged();
    }

    function stateWithoutTiles(): string {
        const metadata = StandardPaths.locate(StandardPaths.GenericDataLocation, root.packFolder + "metadata.json").toString();
        return metadata === "" ? "missing" : "otherFormat";
    }

    readonly property Connections answer: Connections {
        target: root.folder
        function onStateChanged() {
            root.folderStateChanged();
        }
    }

    function folderStateChanged() {
        if (root.folder === null || root.folder.state === "")
            return;
        const answer = root.folder.state;
        root.present = root.folder.present;
        root.drop();
        root.state = answer === "complete" ? "installed" : answer === "missing" ? root.stateWithoutTiles() : answer;
    }

    function drop() {
        const folder = root.folder;
        root.folder = null;
        if (folder !== null)
            folder.destroy();
    }
}
