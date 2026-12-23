// SPDX-License-Identifier: MIT
// One look into the folder of the detail tiles (DetailTiles.qml): are all its files there? Image prints
// a warning for every file it cannot open, so the folder is asked first. DetailTiles creates this item
// before it requests the files of a window and destroys it once state has the answer, so no file watcher
// stays behind and a folder removed in between is noticed. It is the only file that imports Qt's
// FolderListModel, and it is created dynamically: on a system without that module the view still loads.
// The path may hold any character. FolderListModel turns the folder's URL into a local path and parses this
// path as a URL again (resolvePath() in Qt's qquickfolderlistmodel.cpp): there "#" and "?" end it, and "%"
// before two hexadecimal digits is decoded once more. The model then lists nothing and says nothing, or
// lists another folder. An address whose percent signs are encoded once more survives the second parse, so
// it is the one that counts wherever it leads to a folder.
import QtQuick
import Qt.labs.folderlistmodel

QtObject {
    id: root

    // The folder's URL and the names of the files it must hold.
    required property url folder
    required property var files

    // "" until the folder has been read, then "missing" (there is no such folder), "incomplete", "complete" or
    // "unreadable" (it is there, but the model cannot list it).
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

    // The model has been given the address whose percent signs are encoded once more.
    property bool rewritten: false

    // Whether the model finds a folder at this address and so would list it: it takes only such a rootFolder.
    function resolves(address: string): bool {
        root.model.rootFolder = address;
        return root.model.rootFolder.toString() === address;
    }

    // Gives the model the address with its percent signs encoded once more, if that differs and leads to a folder.
    function rewrite(): bool {
        const address = root.folder.toString(), again = address.replace(/%/g, "%25");
        if (again === address || !root.resolves(again))
            return false;
        // Before the assignment, which can change the model's status.
        root.rewritten = true;
        root.model.folder = again;
        return true;
    }

    // A folder that does not exist when the model is complete is replaced by the process's working
    // directory, without a warning; the model makes that check on the right path. An existing one is Loading, then
    // Ready with its entries, if the model finds it.
    function look() {
        const address = root.folder.toString();
        if (root.model.folder.toString() !== address)
            root.state = "missing";
        else if (root.resolves(address))
            root.read();
        else if (!root.rewrite())
            root.state = "unreadable";
    }

    function read() {
        if (root.state !== "" || root.model.status !== FolderListModel.Ready)
            return;
        // This listing may be of another folder. It is complete, so none of its signals is still to come and can be
        // taken for one of the next listing.
        if (!root.rewritten && root.rewrite())
            return;
        const names = {};
        for (let i = 0; i < root.model.count; ++i)
            names[root.model.get(i, "fileName")] = true;
        root.present = root.files.filter(name => names[name] === true).length;
        root.state = root.present === root.files.length ? "complete" : "incomplete";
    }

    Component.onCompleted: root.look()
}
