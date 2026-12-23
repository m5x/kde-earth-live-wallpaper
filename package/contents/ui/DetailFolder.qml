// SPDX-License-Identifier: MIT
// One look into the folder of the detail tiles (DetailTiles.qml): are all its files there? Image prints
// a warning for every file it cannot open, so the folder is asked first. DetailTiles creates this item
// before it requests the files of a window and destroys it once state has the answer, so no file watcher
// stays behind and a folder removed in between is noticed. It is the only file that imports Qt's
// FolderListModel, and it is created dynamically: on a system without that module the view still loads.
import QtQuick
import Qt.labs.folderlistmodel

QtObject {
    id: root

    // The folder's URL and the names of the files it must hold.
    required property url folder
    required property var files

    // "" until the folder has been read, then "missing" (there is no such folder), "incomplete" or "complete".
    property string state: ""
    // How many of the files are there, once state is set.
    property int present: 0

    readonly property FolderListModel model: FolderListModel {
        folder: root.folder
        showDirs: false
        nameFilters: ["*.ktx"]
        sortField: FolderListModel.Unsorted
        onStatusChanged: root.read()
    }

    // A folder that does not exist when the model is complete is replaced by the process's working
    // directory, without a warning. An existing one is Loading, then Ready with its entries.
    function read() {
        if (root.state !== "")
            return;
        if (root.model.folder.toString() !== root.folder.toString()) {
            root.state = "missing";
        } else if (root.model.status === FolderListModel.Ready) {
            const names = {};
            for (let i = 0; i < root.model.count; ++i)
                names[root.model.get(i, "fileName")] = true;
            root.present = root.files.filter(name => names[name] === true).length;
            root.state = root.present === root.files.length ? "complete" : "incomplete";
        }
    }

    Component.onCompleted: root.read()
}
