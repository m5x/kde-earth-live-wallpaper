// SPDX-License-Identifier: MIT
// The file that keeps the record of the ISS's orbit (issorbit.mjs recordOf, one line of JSON) between two starts
// of Plasma, and between the desktop and the lock screen: an ini file with the one key "record", through QtCore's
// Settings, which makes missing folders, writes under a lock file and replaces the file in one step. A file that
// cannot be read or parsed gives "", and one that cannot be written is left as it is; neither function throws.
// Nothing happens unless one of them is called: the caller decides when to read and to write, and never writes
// while the wallpaper is paused.
//
// - The Settings object declares no property: a declared one is written by a timer of its own, 500 ms later, also
//   while the wallpaper is paused and with nothing to store. value() and setValue() with sync() act at once.
// - One object is made at the first use and kept: after a write that failed, every new one prints a warning.
//
// See docs/iss-data.md "The record".
import QtCore
import QtQml

QtObject {
    id: root

    // The file's URL; set before the first use and not changed after it.
    property url file

    // The Settings object, null before the first use.
    property Settings settings: null

    readonly property Component component: Component {
        Settings {}
    }

    // Makes the Settings object; false when it exists already.
    function open(): bool {
        if (root.settings !== null)
            return false;
        root.settings = root.component.createObject(root, { location: root.file }) as Settings;
        return true;
    }

    // The text save() was last given, by whatever process; "" for none.
    function load(): string {
        // An object made just now has read the file; an older one reads what another process wrote meanwhile.
        if (!root.open())
            root.settings.sync();
        const text = root.settings.value("record", "");
        return typeof text === "string" ? text : "";
    }

    // Writes text to the file before it returns.
    function save(text: string) {
        root.open();
        root.settings.setValue("record", text);
        root.settings.sync();
    }
}
