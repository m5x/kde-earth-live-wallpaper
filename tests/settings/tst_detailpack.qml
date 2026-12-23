// SPDX-License-Identifier: MIT
// The settings page with a detail pack in each state but "not installed" (tst_settingspage.qml and
// tst_translation.qml run without one). tools/settings-test.sh calls one function per state in a process of its
// own, with that state's data directory (tests/settings/detail-pack-states.mjs), first in the gate's C locale and
// then, but for the last, in the German one with the pseudo catalog, where every text shows as "⟦<text>⟧".
// The data directories lie below one whose name has characters that mean something in a URL, but for the last.
// No folder makes the real DetailFolder.qml answer "unreadable", so in that state the page's DetailPack gets a
// stand-in for it. What is checked:
// - the switch, its form label and the help for the state, whole; no button; the switch still works; nothing
//   beyond the page's right edge at both widths; in the C locale a screenshot in build/screenshots/;
// - a pack removed while the page is open (by the loopback server, tests/clouds/server.mjs): the page notices when
//   the application becomes active again and when the switch is used, and at no other time.
// Any warning fails a test.
import QtQuick
import QtQuick.Window
import QtTest
import org.kde.kirigami as Kirigami
import "../../build/settings/server.mjs" as Server

Item {
    id: root

    width: 640
    height: 4000

    TestCase {
        id: testCase

        name: "DetailPackPage"
        when: windowShown

        readonly property bool translated: Qt.locale().name === "de_DE"
        readonly property string installed: "In close views, draws the ground from NASA's full-resolution maps. The detail pack is installed. "
            + "Uses about 36 MB more graphics memory per screen in close views."
        readonly property string incomplete: "The detail pack is incomplete (35 of 36 files). Remove it and install it again."
        readonly property string otherFormat: "The installed detail pack belongs to another version of Earth Live. Install the matching one."
        readonly property string unreadable: "The folder of the detail pack cannot be read, so close views show the 8K maps that come with the wallpaper."

        // A DetailFolder that cannot list its folder.
        Component {
            id: unreadableFolder

            QtObject {
                property url folder
                property var files
                property string state: "unreadable"
                property int present: 0
            }
        }

        function init() {
            failOnWarning(/.*/);
        }

        // --- Helpers ------------------------------------------------------------------

        function message(text) {
            return translated ? "⟦" + text + "⟧" : text;
        }

        function createHost(width) {
            const component = Qt.createComponent(Qt.resolvedUrl("SettingsHost.qml"));
            compare(component.status, Component.Ready, "SettingsHost.qml: " + component.errorString());
            const host = createTemporaryObject(component, root, { protocol: "desktop", initialValues: {}, width: width });
            const page = host.load();
            verify(page, "the settings page did not load");
            verify(page.height > 0 && page.height <= root.height, "page height " + page.height);
            waitForRendering(page);
            return host;
        }

        function find(host, name) {
            const object = findChild(host.page, name);
            verify(object, "no item named " + name);
            return object;
        }

        // The visible items of the page, each with its right edge.
        function visibleItems(page) {
            const items = [];
            const walk = item => {
                if (!item.visible)
                    return;
                if (item.width > 0 && item.height > 0)
                    items.push({ item: item, right: item.mapToItem(page, item.width, 0).x });
                for (let i = 0; i < item.children.length; ++i)
                    walk(item.children[i]);
            };
            walk(page);
            return items;
        }

        // The page with the pack in the state that help describes; with folderComponent, its DetailPack creates that
        // in place of DetailFolder.qml.
        function verifyState(name, help, folderComponent) {
            for (const width of [30 * Kirigami.Units.gridUnit, 640]) {
                const host = createHost(width);
                if (folderComponent) {
                    const pack = find(host, "detailPack");
                    pack.folderComponent = folderComponent;
                    pack.look();
                }
                const toggle = find(host, "detailTilesSwitch"), label = find(host, "detailTilesHelp"), button = find(host, "detailPackButton");
                tryCompare(label, "text", message(help));
                verify(label.visible && toggle.visible && !button.visible, "the switch and the help, no button");
                compare(toggle.text, message("Show full-resolution maps in close views"));
                waitForRendering(host.page);
                const items = visibleItems(host.page);
                verify(items.some(i => i.item.text === message("Map detail:")), "the form label");
                compare(items.filter(i => i.right > host.page.width + 1).map(i => i.item.toString()).join(" "), "", "nothing beyond the right edge");
                console.log("settings: detail pack " + name + ": page " + width + " px wide, " + host.page.height.toFixed(0) + " px high");
                if (width === 640 && !translated)
                    grabImage(find(host, "displaySection")).save(decodeURIComponent(
                        Qt.resolvedUrl("../../build/screenshots/settings-display-detail-" + name + ".png").toString().replace(/^file:\/\//, "")));

                verify(toggle.enabled && toggle.checked, "the switch can be used");
                mouseClick(toggle);
                compare(host.page.cfg_DetailTiles, false);
                wait(200);
                compare(label.text, message(help), "the help speaks of the pack, not of the switch");
                verify(!button.visible);
                host.visible = false;
            }
        }

        function remove(folder) {
            const xhr = new XMLHttpRequest();
            xhr.open("POST", Server.BASE + "/_remove/" + folder);
            xhr.send();
            tryVerify(() => xhr.readyState === XMLHttpRequest.DONE, 5000);
            compare(xhr.status, 200, xhr.responseText);
        }

        // --- The states ---------------------------------------------------------------

        function test_complete() {
            verifyState("installed", installed);
        }

        function test_incomplete() {
            verifyState("incomplete", incomplete);
        }

        function test_otherFormat() {
            verifyState("other-format", otherFormat);
        }

        function test_unreadable() {
            verifyState("unreadable", unreadable, unreadableFolder);
        }

        // The user's pack is complete and hides the system's incomplete one.
        function test_removed() {
            const host = createHost(640);
            const label = find(host, "detailTilesHelp"), button = find(host, "detailPackButton");
            compare(label.text, installed);
            wait(300);
            compare(label.text, installed, "every file is there");

            remove("kpackage");
            wait(500);
            compare(label.text, installed, "nothing watches the folder");
            const window = root.Window.window;
            window.hide();
            tryVerify(() => Application.state !== Qt.ApplicationActive, 5000, "the application is not active");
            compare(label.text, installed);
            window.show();
            window.requestActivate();
            tryCompare(label, "text", incomplete, 5000, "noticed when the application is active again");
            verify(!button.visible);

            remove("system");
            wait(500);
            compare(label.text, incomplete);
            mouseClick(find(host, "detailTilesSwitch"));
            tryVerify(() => button.visible, 5000, "noticed when the switch is used");
            verify(label.text.endsWith("which is not installed. The README shows how to install and remove it."), label.text);
        }
    }
}
