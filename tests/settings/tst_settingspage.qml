// SPDX-License-Identifier: MIT
// Headless tests of the settings page (build/package/contents/ui/config.qml) loaded through
// SettingsHost.qml, which reproduces the desktop dialog's and the screen locker settings' cfg_
// protocols, under Mesa llvmpipe on Xvfb (tools/settings-test.sh). Any warning fails a test.
// - the page loads in both protocols and has exactly one cfg_ property per main.xml entry;
// - each control changes the entry it is meant to, through real input (desktop: unsaved changes;
//   screen locker: an immediate write into the configuration);
// - the constellations switch is unavailable while the night sky is off and keeps its value;
// - the wallpaper honours what the page wrote (WallpaperView fed with the applied configuration),
//   the night sky and the constellations included;
// - the Earth & Moon view: fine-tuning disabled with its note, the Place and Motion notes, nothing
//   written by a slide attempt, the radio's text with its ampersand;
// - the ISS views: offered for the Earth only, each with its help; fine-tuning and the motion controls
//   disabled with their notes and the stored choices kept, the place enabled with its note, nothing
//   written by clicks on disabled controls; a stored one shows as Whole Globe with another body;
// - the space station: its switch and the path's (usable while the station is on or an ISS view is
//   shown) for the Earth only, their writes in both protocols, the stored choices kept while hidden or
//   disabled, Defaults, the keyboard, and the wallpaper's view honouring them (its orbit's URL on a closed
//   loopback port; every request for the orbit in this test went to 127.0.0.1);
// - the Body section and the sections per body: what each section shows for each body at both
//   widths (no leftover Earth-only item or form label), the band switch for Jupiter and Saturn
//   only, keyboard use, the last place per body across switches, and the wallpaper showing the
//   body, its place, "As seen from the Earth" and the band animation the page wrote;
// - the screen locker's Defaults restores the documented defaults in the page and its controls;
// - place search through the UI, quick places and validated manual coordinates;
// - the Sun's live image: the switch and the interval for the Sun only, their writes in both
//   protocols, the disabled interval with the switch off, a stored invalid interval, Defaults and
//   the keyboard;
// - the auroras: the switch and its help for the Earth only (no form label left for another body),
//   their writes in both protocols, the stored choice kept while hidden, Defaults, the keyboard, and
//   the wallpaper's view honouring the switch (its aurora URL on a closed loopback port; every aurora
//   request of this test went to 127.0.0.1);
// - the detail tiles without a pack (tst_detailpack.qml has the pack's other states): the switch, its help and
//   the button that opens the Releases page for the Earth only, their writes in both protocols, the stored
//   choice kept while hidden, Defaults, the keyboard, the address that a click opens (tools/settings-test.sh puts
//   a stand-in for xdg-open first in PATH, which notes it in a file), and the wallpaper's view honouring the switch;
// - the finest live clouds: the switch below the cloud modes with its help, its writes in both protocols, usable only with
//   live clouds on the Earth and its stored choice kept otherwise, Defaults, the keyboard, and the wallpaper's view
//   honouring it;
// - shipped copy: the EUMETSAT notice, the Earth Now credit, the imagery and water credit (its whole text), the sky data credit, the SDO credit,
//   the aurora forecast credit, the credit of the ISS's orbit and model, the "not affiliated" statement of CREDITS.md and the live-cloud server, in every cloud mode;
// - no horizontal overflow in both protocols at the desktop dialog's minimum width and at 640 px, the About section's
//   texts wrapped within their width and shown whole;
// - screenshots of each section in build/screenshots/.
import QtQuick
import QtQuick.Window
import QtTest
import org.kde.kirigami as Kirigami
import "../../build/package/contents/ui/camera.mjs" as Camera
import "../../build/package/contents/ui/citysearch.mjs" as CitySearch
import "../../build/package/contents/ui/clouds.mjs" as Clouds
import "../../build/package/contents/ui/aurora.mjs" as Aurora
import "../../build/package/contents/ui/issorbit.mjs" as OrbitAgent
import "../../build/package/contents/ui/settingslogic.mjs" as Logic
import "../../build/package/contents/ui/bodylook.mjs" as BodyLook
import "../../build/package/contents/ui/pacing.mjs" as Pacing
import "../../build/package/contents/data/cities.mjs" as Cities

Item {
    id: root

    width: 640
    height: 4000

    TestCase {
        id: testCase

        name: "SettingsPage"
        when: windowShown

        // The section objectNames, in page order, with their screenshot names.
        readonly property var sections: [
            { objectName: "bodySection", file: "body" },
            { objectName: "viewSection", file: "view" },
            { objectName: "placeSection", file: "place" },
            { objectName: "motionSection", file: "motion" },
            { objectName: "cloudsSection", file: "clouds" },
            { objectName: "displaySection", file: "display" },
            { objectName: "aboutSection", file: "about" }
        ]

        function init() {
            failOnWarning(/.*/);
        }

        // Qt 6.12 logs this once for every WorkerScript it creates: a wallpaper view showing the Earth creates the aurora
        // layer's with the auroras on (AuroraLayer.qml), and the cloud layer's for each request for a live map
        // (CloudLayer.qml).
        function expectWorker() {
            ignoreWarning("QObject::connect(QJSEngine, QtObject): invalid nullptr parameter");
        }

        // --- Helpers ------------------------------------------------------------------

        function createHost(protocol, initialValues, width) {
            const component = Qt.createComponent(Qt.resolvedUrl("SettingsHost.qml"));
            compare(component.status, Component.Ready, "SettingsHost.qml: " + component.errorString());
            const host = createTemporaryObject(component, root,
                { protocol: protocol, initialValues: initialValues ? initialValues : {}, width: width ? width : root.width });
            verify(host);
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

        function click(host, name) {
            const item = find(host, name);
            // A Flow (the body radios, the place buttons) places its children on its polish.
            tryVerify(() => !isPolishScheduled(item.parent), 2000, name + "'s parent is laid out");
            verify(item.visible && item.enabled, name + " is visible and enabled");
            mouseClick(item);
            return item;
        }

        // Clicks a slider at a fraction of its track; returns the slider.
        function slide(host, name, fraction) {
            const slider = find(host, name);
            verify(slider.enabled, name + " is enabled");
            const handleSpace = slider.availableWidth - (slider.handle ? slider.handle.width : 0);
            const x = slider.leftPadding + (slider.handle ? slider.handle.width / 2 : 0) + handleSpace * fraction;
            mouseClick(slider, x, slider.height / 2);
            return slider;
        }

        function typeText(text) {
            for (const ch of text)
                keyClick(ch);
        }

        function cfg(host, key) {
            return host.page["cfg_" + key];
        }

        // Every visible text of the page (Text, Label, button and form-label texts).
        function visibleTexts(item, out) {
            const result = out ? out : [];
            if (!item || !item.visible)
                return result;
            if (typeof item.text === "string" && item.text !== "" && item.opacity > 0
                && item.width > 0 && item.height > 0)
                result.push({ item: item, text: item.text });
            for (let i = 0; i < item.children.length; ++i)
                visibleTexts(item.children[i], result);
            return result;
        }

        function collapse(text) {
            return text.replace(/\s+/g, " ").trim();
        }

        // The "Not affiliated" paragraph of CREDITS.md.
        function notAffiliatedStatement() {
            const xhr = new XMLHttpRequest();
            xhr.open("GET", Qt.resolvedUrl("../../CREDITS.md"), false);
            xhr.send();
            const m = /## Not affiliated\s+([\s\S]*?)\n\n/.exec(xhr.responseText);
            verify(m, "CREDITS.md has a \"Not affiliated\" paragraph");
            return collapse(m[1]);
        }

        function city(name, country) {
            const all = CitySearch.parseCities(Cities.CITIES);
            for (const c of all) {
                if (c.name === name && c.country === country)
                    return c;
            }
            fail("city " + name + " not in the list");
        }

        // The visible items that extend beyond the page's right edge, as a text ("" for none).
        function overflow(page) {
            const offenders = [];
            const walk = item => {
                if (!item.visible)
                    return;
                const right = item.mapToItem(page, item.width, 0).x;
                if (item.width > 0 && right > page.width + 1)
                    offenders.push((item.objectName || item.toString()) + " ends at " + right.toFixed(0));
                for (let i = 0; i < item.children.length; ++i)
                    walk(item.children[i]);
            };
            walk(page);
            return offenders.join("; ");
        }

        // Upstream's order of the bodies on the Body section: the Sun first, the Moon after the Earth.
        readonly property var bodyOrder: ["sun", "mercury", "venus", "earth", "moon", "mars", "jupiter", "saturn", "uranus", "neptune"]

        // The ids of the visible body place buttons, in their order on the page.
        function bodyPlaceButtons(host) {
            const flow = find(host, "bodyPlaces");
            const ids = [];
            if (!flow.visible)
                return ids;
            for (let i = 0; i < flow.children.length; ++i) {
                const child = flow.children[i];
                if (child.visible && String(child.objectName).indexOf("bodyPlace_") === 0)
                    ids.push(child.objectName.slice("bodyPlace_".length));
            }
            return ids;
        }

        // The addresses handed to the browser in this run, one a line (the stand-in for xdg-open).
        function openedAddresses() {
            const xhr = new XMLHttpRequest();
            xhr.open("GET", Qt.resolvedUrl("../../build/settings/opened-addresses.txt"), false);
            xhr.send();
            return xhr.responseText;
        }

        function localPath(relative) {
            return decodeURIComponent(Qt.resolvedUrl(relative).toString().replace(/^file:\/\//, ""));
        }

        // --- Loading --------------------------------------------------------------------

        function test_loads_data() {
            return [{ tag: "desktop" }, { tag: "kcm" }];
        }

        function test_loads(data) {
            const host = createHost(data.tag);
            const page = host.page;
            const keys = [];
            for (const k in page) {
                if (k.indexOf("cfg_") === 0 && typeof page[k] !== "function")
                    keys.push(k.slice(4));
            }
            keys.sort();
            const names = host.entries.map(e => e.name).sort();
            compare(keys.join(","), names.join(","), "one cfg_ property per main.xml entry and no other");
            for (const e of host.entries)
                compare(cfg(host, e.name), e.defaultValue, e.name + " starts at its default");
            verify(page.implicitHeight > 0);
            compare(page.formLayout.length, 7);
            for (const s of sections)
                verify(findChild(page, s.objectName).visible, s.objectName);
            verify(!host.unsavedChanges);
        }

        // --- Each control ------------------------------------------------------------------

        function controlRows() {
            const closeUp = Camera.VIEWS.closeUp;
            return [
                { tag: "view close-up", initial: { FineTuned: true }, click: "viewCloseUp", expect: { View: "closeUp", FineTuned: false } },
                { tag: "view horizon", initial: { FineTuned: true }, click: "viewHorizon", expect: { View: "horizon", FineTuned: false } },
                { tag: "view side", initial: { FineTuned: true }, click: "viewSideView", expect: { View: "sideView", FineTuned: false } },
                { tag: "view far out", initial: { FineTuned: true }, click: "viewFarOut", expect: { View: "farOut", FineTuned: false } },
                { tag: "view iss chase", initial: { FineTuned: true }, click: "viewIssChase", expect: { View: "issChase", FineTuned: false }, only: true },
                { tag: "view iss above", initial: { FineTuned: true }, click: "viewIssAbove", expect: { View: "issAbove", FineTuned: false }, only: true },
                { tag: "view earth moon", initial: { FineTuned: true }, click: "viewEarthMoon", expect: { View: "earthMoon", FineTuned: false } },
                { tag: "view whole earth", initial: { View: "closeUp" }, click: "viewWholeEarth", expect: { View: "wholeEarth" } },
                { tag: "earth left", initial: { View: "sideView" }, click: "earthLeft", expect: { SideViewLeft: true } },
                { tag: "earth right", initial: { View: "sideView", SideViewLeft: true }, click: "earthRight", expect: { SideViewLeft: false } },
                { tag: "zoom", initial: { View: "closeUp" }, slider: "zoomSlider", param: "zoom", fraction: 0.8 },
                { tag: "pitch", initial: { View: "closeUp" }, slider: "pitchSlider", param: "pitch", fraction: 0.6 },
                { tag: "heading", initial: { View: "closeUp" }, slider: "headingSlider", param: "heading", fraction: 0.75 },
                { tag: "rotation", initial: { View: "closeUp" }, slider: "tiltSlider", param: "tilt", fraction: 0.25 },
                { tag: "field of view", initial: { View: "closeUp" }, slider: "fovSlider", param: "fov", fraction: 0.7 },
                { tag: "horizontal", initial: { View: "closeUp" }, slider: "shiftXSlider", param: "shiftX", fraction: 0.8 },
                { tag: "vertical", initial: { View: "closeUp" }, slider: "shiftYSlider", param: "shiftY", fraction: 0.2 },
                { tag: "reset to view", initial: { View: "closeUp", FineTuned: true, Zoom: 5 }, click: "resetToView", expect: { FineTuned: false } },
                { tag: "motion orbit", click: "motionOrbit", expect: { Motion: "orbit" } },
                { tag: "motion sun", click: "motionSun", expect: { Motion: "sun" } },
                { tag: "motion fixed", initial: { Motion: "orbit" }, click: "motionFixed", expect: { Motion: "fixed" } },
                { tag: "orbit speed", initial: { Motion: "orbit" }, slider: "orbitSpeedSlider", fraction: 0.9 },
                { tag: "orbit west", initial: { Motion: "orbit" }, click: "orbitWest", expect: { OrbitSpeed: -0.4 } },
                { tag: "orbit east", initial: { Motion: "orbit", OrbitSpeed: -1 }, click: "orbitEast", expect: { OrbitSpeed: 1 } },
                { tag: "clouds built-in", click: "cloudsBundled", expect: { Clouds: "bundled" } },
                { tag: "clouds off", click: "cloudsOff", expect: { Clouds: "off" } },
                { tag: "clouds live", initial: { Clouds: "off" }, click: "cloudsLive", expect: { Clouds: "live" } },
                { tag: "fine clouds off", click: "fineCloudsSwitch", expect: { FineClouds: false }, only: true },
                { tag: "fine clouds on", initial: { FineClouds: false }, click: "fineCloudsSwitch", expect: { FineClouds: true }, only: true },
                { tag: "info line", click: "infoLineSwitch", expect: { InfoLine: true } },
                { tag: "maximum quality", click: "maximumQualitySwitch", expect: { MaximumQuality: true } },
                { tag: "night sky off", click: "nightSkySwitch", expect: { NightSky: false } },
                { tag: "night sky on", initial: { NightSky: false }, click: "nightSkySwitch", expect: { NightSky: true } },
                { tag: "auroras off", click: "aurorasSwitch", expect: { Auroras: false }, only: true },
                { tag: "auroras on", initial: { Auroras: false }, click: "aurorasSwitch", expect: { Auroras: true }, only: true },
                { tag: "iss off", click: "issSwitch", expect: { Iss: false }, only: true },
                { tag: "iss on", initial: { Iss: false }, click: "issSwitch", expect: { Iss: true }, only: true },
                { tag: "iss path off", click: "issPathSwitch", expect: { IssPath: false }, only: true },
                { tag: "iss path on", initial: { IssPath: false }, click: "issPathSwitch", expect: { IssPath: true }, only: true },
                { tag: "detail tiles off", click: "detailTilesSwitch", expect: { DetailTiles: false }, only: true },
                { tag: "detail tiles on", initial: { DetailTiles: false }, click: "detailTilesSwitch", expect: { DetailTiles: true }, only: true },
                { tag: "sky labels on", click: "skyLabelsSwitch", expect: { SkyLabels: true } },
                { tag: "sky labels off", initial: { SkyLabels: true }, click: "skyLabelsSwitch", expect: { SkyLabels: false } },
                { tag: "frame counter", click: "frameCounterSwitch", expect: { DebugFrameCounter: true } },
                { tag: "default place", initial: { PlaceChosen: true, PlaceName: "Lima", PlaceLatitude: -12.04, PlaceLongitude: -77.03 },
                    click: "useDefaultPlace", expect: { PlaceChosen: false } },
                { tag: "motion from earth", initial: { Body: "mars" }, click: "motionFromEarth", expect: { Motion: "fromEarth" }, only: true },
                { tag: "body place olympus mons", initial: { Body: "mars" }, click: "bodyPlace_olympusMons",
                    expect: { BodyPlaces: '{"mars":{"id":"olympusMons","lat":18.65,"lon":-133.8}}' }, only: true },
                { tag: "bands jupiter", initial: { Body: "jupiter" }, click: "bandAnimationSwitch", expect: { BandAnimation: true }, only: true },
                { tag: "bands saturn", initial: { Body: "saturn", BandAnimation: true }, click: "bandAnimationSwitch",
                    expect: { BandAnimation: false }, only: true },
                { tag: "sun live image off", initial: { Body: "sun" }, click: "sunLiveImageSwitch", expect: { SunLiveImage: false }, only: true },
                { tag: "sun live image on", initial: { Body: "sun", SunLiveImage: false }, click: "sunLiveImageSwitch",
                    expect: { SunLiveImage: true }, only: true }
            ].concat(bodyOrder.map(id => ({
                tag: "body " + id, initial: id === "earth" ? { Body: "mars" } : {}, click: "body_" + id, expect: { Body: id }, only: true
            })));
        }

        function test_control_data() {
            const rows = [];
            for (const protocol of ["desktop", "kcm"]) {
                for (const row of controlRows())
                    rows.push(Object.assign({}, row, { tag: protocol + ": " + row.tag, protocol: protocol }));
            }
            return rows;
        }

        function test_control(data) {
            const host = createHost(data.protocol, data.initial);
            const before = host.values();
            let expect = data.expect;
            if (data.slider) {
                const slider = slide(host, data.slider, data.fraction);
                if (data.param) {
                    // The first move fine-tunes: the view's values, the moved one, FineTuned.
                    const value = data.param === "zoom" ? Logic.zoomFromSlider(slider.value) : slider.value;
                    expect = Logic.fineTune(data.initial, data.param, value);
                    compare(expect.FineTuned, true);
                    compare(Object.keys(expect).length, 8, "the first move writes all seven values and FineTuned");
                } else {
                    expect = { OrbitSpeed: Logic.speedFromSlider(slider.value, true) };
                }
            } else {
                click(host, data.click);
            }
            for (const key in expect) {
                const actual = cfg(host, key);
                if (typeof expect[key] === "number")
                    verify(Math.abs(actual - expect[key]) < 1e-9, key + " = " + actual + ", expected " + expect[key]);
                else
                    compare(actual, expect[key], key);
                if (data.protocol === "kcm")
                    compare(host.map.value(key), actual, key + " written into the configuration at once");
            }
            if (data.protocol === "desktop") {
                verify(host.unsavedChanges, "the desktop dialog sees unsaved changes");
                host.saveConfig();
                for (const key in expect)
                    compare(host.map.value(key), cfg(host, key), key + " applied");
            } else {
                verify(host.configurationChangedCount > 0);
            }
            // Nothing but the expected entries is written.
            if (data.only) {
                const after = host.values();
                for (const key in after) {
                    if (!(key in expect))
                        compare(after[key], before[key], key + " unchanged");
                }
                if (data.protocol === "kcm")
                    compare(host.mapWrites.slice().sort().join(","), Object.keys(expect).sort().join(","), "the entries written");
            }
        }

        // --- The constellations need the night sky -------------------------------------------

        function test_skyLabelsNeedTheNightSky_data() {
            return [{ tag: "desktop" }, { tag: "kcm" }];
        }

        function test_skyLabelsNeedTheNightSky(data) {
            const host = createHost(data.tag, { NightSky: false, SkyLabels: true });
            const labels = find(host, "skyLabelsSwitch");
            const nightSky = find(host, "nightSkySwitch");
            verify(!nightSky.checked, "the night sky switch shows off");
            verify(labels.visible, "the constellations switch stays visible");
            verify(!labels.enabled, "the constellations switch is unavailable with the night sky off");
            verify(labels.checked, "it keeps showing the stored choice");
            mouseClick(labels);
            compare(cfg(host, "SkyLabels"), true, "a click on the unavailable switch writes nothing");
            verify(labels.checked);
            if (data.tag === "kcm")
                compare(host.map.value("SkyLabels"), true);
            else
                verify(!host.unsavedChanges, "no unsaved change from the unavailable switch");

            click(host, "nightSkySwitch");
            compare(cfg(host, "NightSky"), true);
            verify(labels.enabled, "the constellations switch is available with the night sky on");
            verify(labels.checked, "the constellations choice is back");
            compare(cfg(host, "SkyLabels"), true);

            click(host, "nightSkySwitch");
            compare(cfg(host, "NightSky"), false);
            verify(!labels.enabled, "unavailable again with the night sky off");
            verify(labels.checked);
            compare(cfg(host, "SkyLabels"), true, "turning the night sky off keeps the constellations choice");
            if (data.tag === "kcm") {
                compare(host.map.value("NightSky"), false);
                compare(host.map.value("SkyLabels"), true);
                verify(host.mapWrites.indexOf("SkyLabels") < 0, "the night sky switch never writes SkyLabels");

                // A write through the configuration (as the screen locker's Defaults does)
                // switches the availability without user input.
                click(host, "nightSkySwitch");
                verify(labels.enabled);
                host.map.insert("NightSky", false);
                host.map.valueChanged("NightSky", false);
                compare(cfg(host, "NightSky"), false);
                verify(!nightSky.checked);
                verify(!labels.enabled, "an external NightSky false makes the switch unavailable");
                verify(labels.checked);
            } else {
                host.saveConfig();
                compare(host.map.value("NightSky"), false);
                compare(host.map.value("SkyLabels"), true, "the stored constellations choice is kept on Apply");
            }
        }

        // --- The wallpaper honours the page ----------------------------------------------------

        function test_runtimeHonoursThePage() {
            const host = createHost("desktop");
            click(host, "viewSideView");
            click(host, "earthLeft");
            const slider = slide(host, "zoomSlider", 0.7);
            const zoom = Logic.zoomFromSlider(slider.value);
            click(host, "motionOrbit");
            click(host, "orbitWest");
            click(host, "infoLineSwitch");
            click(host, "maximumQualitySwitch");
            click(host, "frameCounterSwitch");
            click(host, "skyLabelsSwitch");
            click(host, "quick_europe");
            host.saveConfig();
            verify(!host.unsavedChanges);
            const values = host.values();
            compare(values.Clouds, "live");
            compare(values.Auroras, true, "the page's default keeps the auroras on");

            // The view starts hidden (paused: no live-cloud request) until its live maps point at a
            // loopback address where nothing listens; its aurora URL is a closed loopback port. One request for a live map
            // follows, whose next attempt would be a minute later.
            expectWorker();
            expectWorker();
            const holder = Qt.createQmlObject("import QtQuick; Item { visible: false; width: 192; height: 108 }", root, "holder");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/WallpaperView.qml"));
            compare(component.status, Component.Ready, component.errorString());
            const wallpaper = createTemporaryObject(component, holder, { width: 192, height: 108, configuration: values,
                sunImageUrl: "http://127.0.0.1:9/no-sdo", auroraUrl: "http://127.0.0.1:9/no-noaa",
                issUrl: "http://127.0.0.1:9/no-celestrak" });
            const view = findChild(wallpaper, "earthView");
            verify(view);
            verify(view.paused);
            view.liveCloudsBaseUrl = "http://127.0.0.1:9/images/";
            holder.visible = true;
            tryVerify(() => !view.paused, 2000);
            const scheduler = findChild(view, "redrawScheduler");
            compare(view.view, "sideViewMirrored");
            verify(Math.abs(scheduler.targetCamera.zoom - zoom) < 1e-9, "zoom " + scheduler.targetCamera.zoom);
            compare(scheduler.targetCamera.pitch, Camera.VIEWS.sideViewMirrored.pitch);
            compare(view.lat, 48);
            compare(view.lon, 12);
            compare(wallpaper.placeName, "Europe");
            compare(view.motion, "orbit");
            compare(view.orbitSpeed, -0.4);
            compare(view.cloudMode, "live");
            compare(view.maxFps, 60);
            verify(view.debugFrameCounter);
            verify(view.nightSky, "the page's default keeps the night sky on");
            verify(view.skyLabels, "the constellations switch reaches the view");
            verify(view.auroras, "the page's default reaches the view");
            compare(view.auroraUrl, "http://127.0.0.1:9/no-noaa");
            verify(view.iss && view.issPath, "the page's defaults keep the station and its path on");
            compare(view.issUrl, "http://127.0.0.1:9/no-celestrak");
            verify(findChild(wallpaper, "infoLineLoader").active);
            wait(300);
            holder.visible = false;
            holder.destroy();
        }

        function test_runtimeHonoursTheNightSkySwitches_data() {
            return [{ tag: "labels on", click: "skyLabelsSwitch", nightSky: true, skyLabels: true },
                { tag: "night sky off", click: "nightSkySwitch", nightSky: false, skyLabels: false }];
        }

        function test_runtimeHonoursTheNightSkySwitches(data) {
            // Clouds off: nothing contacts the live-cloud server.
            const host = createHost("desktop", { Clouds: "off" });
            click(host, data.click);
            host.saveConfig();
            verify(!host.unsavedChanges);
            const values = host.values();
            compare(values.NightSky, data.nightSky);
            compare(values.SkyLabels, data.skyLabels);

            if (values.Auroras)
                expectWorker();
            const holder = Qt.createQmlObject("import QtQuick; Item { visible: false; width: 192; height: 108 }", root, "holder");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/WallpaperView.qml"));
            compare(component.status, Component.Ready, component.errorString());
            const wallpaper = createTemporaryObject(component, holder, { width: 192, height: 108, configuration: values,
                sunImageUrl: "http://127.0.0.1:9/no-sdo", auroraUrl: "http://127.0.0.1:9/no-noaa",
                issUrl: "http://127.0.0.1:9/no-celestrak" });
            const view = findChild(wallpaper, "earthView");
            verify(view);
            compare(view.nightSky, data.nightSky);
            compare(view.skyLabels, data.skyLabels);
            holder.visible = true;
            tryVerify(() => !view.paused, 2000);
            const scheduler = findChild(view, "redrawScheduler");
            tryVerify(() => scheduler.updateCount >= 2 && view.texturesReady, 30000, "the view has updated twice with its textures");
            const loader = findChild(view, "nightSkyLoader");
            if (data.nightSky) {
                tryVerify(() => loader.active && loader.item !== null, 5000, "the night sky is loaded");
                tryVerify(() => findChild(view, "skyLabels") !== null, 5000, "the constellations are loaded");
            } else {
                verify(!loader.active && loader.item === null, "nothing of the night sky is loaded");
                compare(findChild(view, "nightSky"), null, "no NightSky item");
                compare(findChild(view, "skyLabels"), null, "no SkyLabels item");
            }
            wait(300);
            holder.visible = false;
            holder.destroy();
        }

        // The auroras switched off on the page reach the wallpaper's view: its aurora layer takes no part
        // in the checks and makes no request.
        function test_runtimeHonoursTheAurorasSwitch() {
            // Clouds off: nothing contacts the live-cloud server.
            const host = createHost("desktop", { Clouds: "off" });
            click(host, "aurorasSwitch");
            host.saveConfig();
            verify(!host.unsavedChanges);
            const values = host.values();
            compare(values.Auroras, false);

            const requests = Aurora.sharedAgent.requestLog.length;
            const holder = Qt.createQmlObject("import QtQuick; Item { visible: false; width: 192; height: 108 }", root, "holder");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/WallpaperView.qml"));
            compare(component.status, Component.Ready, component.errorString());
            const wallpaper = createTemporaryObject(component, holder, { width: 192, height: 108, configuration: values,
                sunImageUrl: "http://127.0.0.1:9/no-sdo", auroraUrl: "http://127.0.0.1:9/no-noaa",
                issUrl: "http://127.0.0.1:9/no-celestrak" });
            const view = findChild(wallpaper, "earthView");
            verify(view);
            verify(!view.auroras, "the switch reaches the view");
            holder.visible = true;
            tryVerify(() => !view.paused, 2000);
            const scheduler = findChild(view, "redrawScheduler");
            tryVerify(() => scheduler.updateCount >= 2 && view.texturesReady, 30000, "the view has updated twice with its textures");
            wait(300);
            verify(!findChild(view, "auroraLayer").active, "the aurora layer takes no part");
            compare(Aurora.sharedAgent.requestLog.length, requests, "no aurora request");
            holder.visible = false;
            holder.destroy();
        }

        // --- The Earth & Moon view ----------------------------------------------------------

        function test_earthMoonView_data() {
            return [{ tag: "desktop" }, { tag: "kcm" }];
        }

        // The view places its own camera: fine-tuning disabled with its note, the notes in Place and
        // Motion, and nothing written by an attempt to slide; another view brings all back.
        function test_earthMoonView(data) {
            const sliders = ["zoomSlider", "pitchSlider", "headingSlider", "tiltSlider", "fovSlider", "shiftXSlider", "shiftYSlider"];
            const host = createHost(data.tag, { View: "earthMoon", FineTuned: true, Zoom: 3 });
            const radio = find(host, "viewEarthMoon");
            verify(radio.checked);
            compare(radio.text, "Earth & Moon");
            compare(radio.contentItem.text, "Earth & Moon", "the radio shows the ampersand as is");
            for (const name of sliders)
                verify(find(host, name).visible && !find(host, name).enabled, name + " is disabled");
            verify(!find(host, "resetToView").enabled, "the reset is disabled");
            compare(find(host, "fineTunedNote").text, "The Earth & Moon view places its own camera; fine-tuning does not apply to it.");
            const placeNote = find(host, "placeOwnCameraNote"), motionNote = find(host, "motionOwnCameraNote");
            verify(placeNote.visible && placeNote.height > 0, "the Place note is shown");
            verify(motionNote.visible && motionNote.height > 0, "the Motion note is shown");
            compare(placeNote.text, "The Earth & Moon view places its own camera: the place does not move it.");
            compare(motionNote.text, "The Earth & Moon view places its own camera: the motion does not move it.");
            verify(find(host, "placeSearch").enabled && find(host, "motionOrbit").enabled, "the place and the motion stay enabled");

            // A slide attempt on a disabled slider writes nothing.
            const writes = host.mapWrites.length;
            for (const name of sliders) {
                const slider = find(host, name);
                const value = slider.value;
                mouseClick(slider, slider.width * 0.8, slider.height / 2);
                compare(slider.value, value, name + " did not move");
            }
            compare(cfg(host, "FineTuned"), true, "FineTuned unchanged");
            compare(cfg(host, "Zoom"), 3, "Zoom unchanged");
            if (data.tag === "kcm")
                compare(host.mapWrites.length, writes, "no write into the configuration");
            else
                verify(!host.unsavedChanges, "no unsaved change");

            // Another view: fine-tuning back, the notes gone.
            click(host, "viewWholeEarth");
            compare(cfg(host, "View"), "wholeEarth");
            for (const name of sliders)
                verify(find(host, name).enabled, name + " is enabled again");
            verify(!placeNote.visible && !motionNote.visible, "the notes are hidden in Whole Earth");
            compare(find(host, "fineTunedNote").text, "Moving a slider fine-tunes the selected view.");
        }

        function test_earthMoonDefaults() {
            const host = createHost("kcm", { View: "earthMoon" });
            host.defaults(11);
            compare(cfg(host, "View"), "wholeEarth");
            verify(find(host, "viewWholeEarth").checked);
            verify(!find(host, "viewEarthMoon").checked);
            verify(find(host, "zoomSlider").enabled);
            verify(!find(host, "placeOwnCameraNote").visible);
        }

        // --- The ISS views ------------------------------------------------------------------

        function issViewRows() {
            const rows = [];
            for (const protocol of ["desktop", "kcm"]) {
                for (const v of [{ view: "issChase", radio: "viewIssChase", text: "ISS Chase" },
                        { view: "issAbove", radio: "viewIssAbove", text: "Above the ISS" }])
                    rows.push(Object.assign({ tag: protocol + " " + v.view, protocol: protocol }, v));
            }
            return rows;
        }

        function test_issViews_data() {
            return issViewRows();
        }

        // The views place their own camera: fine-tuning and the motion controls disabled with their
        // notes, showing the stored choices; the place enabled with its note; nothing written by clicks
        // on the disabled controls; Whole Earth brings all back.
        function test_issViews(data) {
            const sliders = ["zoomSlider", "pitchSlider", "headingSlider", "tiltSlider", "fovSlider", "shiftXSlider", "shiftYSlider"];
            const motionControls = ["motionFixed", "motionOrbit", "motionSun", "motionFromEarth", "orbitSpeedSlider", "orbitEast", "orbitWest"];
            const stored = { View: data.view, FineTuned: true, Zoom: 3, Motion: "orbit", OrbitSpeed: -1 };
            const host = createHost(data.protocol, stored);
            const radio = find(host, data.radio);
            verify(radio.visible && radio.checked);
            compare(radio.text, data.text);
            for (const name of ["viewIssChaseHelp", "viewIssAboveHelp"]) {
                const help = find(host, name);
                verify(help.visible && help.height > 0, name);
                verify(help.text.endsWith(" Without an orbit from the last 14 days the station flies a typical orbit, not its live position."),
                    help.text);
                compare(help.text.indexOf("lock screen"), -1, "the lock screen has the live orbit too: " + help.text);
            }
            verify(find(host, "viewIssChaseHelp").text.indexOf("The station is shown enlarged.") >= 0);

            for (const name of sliders)
                verify(find(host, name).visible && !find(host, name).enabled, name + " is disabled");
            verify(!find(host, "resetToView").enabled, "the reset is disabled");
            compare(find(host, "fineTunedNote").text, "The ISS views place their own camera; fine-tuning does not apply to them.");

            const motionNote = find(host, "motionOwnCameraNote"), placeNote = find(host, "placeOwnCameraNote");
            verify(motionNote.visible && motionNote.height > 0, "the Motion note is shown");
            compare(motionNote.text, "The ISS views place their own camera: the motion does not move it.");
            for (const name of motionControls)
                verify(!find(host, name).enabled, name + " is disabled");
            verify(find(host, "motionOrbit").checked, "the stored motion stays shown");
            verify(find(host, "orbitWest").checked, "the stored direction stays shown");
            verify(Math.abs(find(host, "orbitSpeedSlider").value - Logic.sliderFromSpeed(-1)) < 1e-9, "the stored speed stays shown");
            verify(placeNote.visible && placeNote.height > 0, "the Place note is shown");
            compare(placeNote.text, "The ISS views place their own camera: the place does not move it.");
            for (const name of ["placeSearch", "quickPlaces", "placeLatitude", "placeLongitude"])
                verify(find(host, name).visible && find(host, name).enabled, name + " stays enabled");

            // Clicks on the disabled controls write nothing.
            const before = JSON.stringify(host.page.values);
            for (const name of sliders.concat(["orbitSpeedSlider"])) {
                const slider = find(host, name);
                const value = slider.value;
                mouseClick(slider, slider.width * 0.8, slider.height / 2);
                compare(slider.value, value, name + " did not move");
            }
            for (const name of ["motionFixed", "motionSun", "orbitEast", "resetToView"])
                mouseClick(find(host, name));
            verify(find(host, "motionOrbit").checked && find(host, "orbitWest").checked);
            compare(JSON.stringify(host.page.values), before, "no entry changed");
            compare(host.mapWrites.length, 0, "no write into the configuration");
            verify(!host.unsavedChanges, "no unsaved change");
            for (const key in stored)
                compare(cfg(host, key), stored[key], key + " kept");

            // The place can be chosen.
            click(host, "quick_europe");
            compare(cfg(host, "PlaceChosen"), true);

            // Another view: the motion and fine-tuning back, the notes gone.
            click(host, "viewWholeEarth");
            compare(cfg(host, "View"), "wholeEarth");
            verify(!radio.checked);
            for (const name of sliders.concat(["motionFixed", "motionOrbit", "motionSun", "orbitSpeedSlider", "orbitEast", "orbitWest"]))
                verify(find(host, name).enabled, name + " is enabled again");
            compare(cfg(host, "Motion"), "orbit");
            compare(cfg(host, "OrbitSpeed"), -1);
            compare(cfg(host, "Zoom"), 3, "the stored fine-tuning value is kept");
            verify(!placeNote.visible && !motionNote.visible, "the notes are hidden in Whole Earth");
            compare(find(host, "fineTunedNote").text, "Moving a slider fine-tunes the selected view.");
        }

        // With another body a stored ISS view shows as Whole Globe, which the wallpaper shows; its radio,
        // help and notes are hidden, fine-tuning and the motion apply, and the Earth brings it back.
        function test_bodyWithIssView(data) {
            const host = createHost(data.protocol, { Body: "venus", View: data.view });
            verify(find(host, "viewWholeEarth").checked);
            for (const name of ["viewIssChase", "viewIssChaseHelp", "viewIssAbove", "viewIssAboveHelp", "placeOwnCameraNote",
                    "motionOwnCameraNote"])
                verify(!find(host, name).visible, name + " is hidden");
            verify(find(host, "motionOrbit").enabled, "the motion applies to Whole Globe");
            verify(find(host, "zoomSlider").enabled, "fine-tuning applies to Whole Globe");
            click(host, "body_earth");
            verify(find(host, data.radio).visible && find(host, data.radio).checked, "back with the Earth");
            verify(!find(host, "motionOrbit").enabled);
            click(host, "body_venus");
            slide(host, "pitchSlider", 0.6);
            compare(cfg(host, "View"), "wholeEarth");
            compare(cfg(host, "FineTuned"), true);
        }

        function test_bodyWithIssView_data() {
            return issViewRows();
        }

        // The keyboard reaches both ISS radios from Far Out's (screen locker protocol: the write lands at
        // once).
        function test_keyboardIssViews() {
            const host = createHost("kcm");
            const start = find(host, "viewFarOut");
            start.forceActiveFocus();
            verify(start.activeFocus);
            for (const v of [{ radio: "viewIssChase", view: "issChase" }, { radio: "viewIssAbove", view: "issAbove" }]) {
                const radio = find(host, v.radio);
                for (let i = 0; i < 4 && !radio.activeFocus; ++i)
                    keyClick(Qt.Key_Tab);
                verify(radio.activeFocus, "Tab reaches " + v.radio);
                keyClick(Qt.Key_Space);
                compare(host.map.value("View"), v.view);
                verify(radio.checked);
            }
        }

        function test_bodyKeptOnApply_data() {
            return [{ tag: "desktop" }, { tag: "kcm" }];
        }

        // A change of another entry and Apply keep the stored body: only the Body section writes it.
        function test_bodyKeptOnApply(data) {
            const host = createHost(data.tag, { Body: "saturn" });
            compare(cfg(host, "Body"), "saturn");
            click(host, "viewCloseUp");
            compare(cfg(host, "View"), "closeUp");
            if (data.tag === "desktop") {
                verify(host.unsavedChanges);
                host.saveConfig();
            }
            compare(host.values().Body, "saturn", "the stored body is kept");
            compare(host.values().View, "closeUp");
            compare(cfg(host, "Body"), "saturn");
            verify(host.mapWrites.indexOf("Body") < 0, "the page wrote nothing to Body");
        }

        // --- Defaults ----------------------------------------------------------------------------

        function test_defaults() {
            const host = createHost("kcm", { Body: "jupiter", BandAnimation: true,
                BodyPlaces: '{"jupiter":{"id":"equator","lat":0,"lon":0}}', View: "horizon", Motion: "sun", Clouds: "off", FineClouds: false, InfoLine: true, PlaceChosen: true,
                PlaceName: "Lima", PlaceLatitude: -12.04, PlaceLongitude: -77.03, NightSky: false, SkyLabels: true, Auroras: false,
                Iss: false, IssPath: false, DetailTiles: false });
            slide(host, "pitchSlider", 0.3);
            click(host, "maximumQualitySwitch");
            click(host, "frameCounterSwitch");
            compare(cfg(host, "FineTuned"), true);
            host.defaults(11);
            for (const e of host.entries)
                compare(cfg(host, e.name), e.defaultValue, e.name + " back at its documented default");
            compare(cfg(host, "View"), "wholeEarth");
            compare(cfg(host, "Motion"), "fixed");
            compare(cfg(host, "PlaceChosen"), false);
            compare(cfg(host, "Clouds"), "live");
            compare(cfg(host, "FineClouds"), true);
            compare(cfg(host, "MaximumQuality"), false);
            compare(cfg(host, "InfoLine"), false);
            compare(cfg(host, "NightSky"), true);
            compare(cfg(host, "SkyLabels"), false);
            compare(cfg(host, "Auroras"), true);
            compare(cfg(host, "Iss"), true);
            compare(cfg(host, "IssPath"), true);
            compare(cfg(host, "DetailTiles"), true);
            verify(find(host, "viewWholeEarth").checked);
            verify(find(host, "motionFixed").checked);
            verify(find(host, "cloudsLive").checked);
            verify(find(host, "fineCloudsSwitch").enabled && find(host, "fineCloudsSwitch").checked, "the finest clouds on and usable");
            const whole = Camera.VIEWS.wholeEarth;
            verify(Math.abs(find(host, "zoomSlider").value - Logic.sliderFromZoom(whole.zoom)) < 1e-9);
            compare(find(host, "pitchSlider").value, whole.pitch);
            compare(find(host, "headingSlider").value, whole.heading);
            compare(find(host, "tiltSlider").value, whole.tilt);
            compare(find(host, "fovSlider").value, whole.fov);
            compare(find(host, "shiftXSlider").value, whole.shiftX);
            compare(find(host, "shiftYSlider").value, whole.shiftY);
            verify(!find(host, "infoLineSwitch").checked);
            verify(!find(host, "maximumQualitySwitch").checked);
            verify(!find(host, "frameCounterSwitch").checked);
            verify(find(host, "nightSkySwitch").checked);
            verify(!find(host, "skyLabelsSwitch").checked);
            verify(find(host, "skyLabelsSwitch").enabled);
            verify(find(host, "aurorasSwitch").visible && find(host, "aurorasSwitch").checked, "the auroras on, with the Earth");
            verify(find(host, "issSwitch").visible && find(host, "issSwitch").checked, "the station on, with the Earth");
            verify(find(host, "issPathSwitch").enabled && find(host, "issPathSwitch").checked, "its path on and usable");
            verify(find(host, "detailTilesSwitch").visible && find(host, "detailTilesSwitch").checked, "the detail tiles on, with the Earth");
            verify(!find(host, "resetToView").enabled);
            verify(!find(host, "useDefaultPlace").visible);
            compare(cfg(host, "Body"), "earth");
            compare(cfg(host, "BandAnimation"), false);
            compare(cfg(host, "BodyPlaces"), "");
            verify(find(host, "body_earth").checked);
            compare(bodyPlaceButtons(host).length, 0, "no body place button");
            verify(!find(host, "bandAnimationSwitch").visible);
            verify(find(host, "placeSearch").visible);
            compare(cfg(host, "SunLiveImage"), true);
            compare(cfg(host, "SunCheckInterval"), 30);
            verify(!find(host, "sunLiveImageSwitch").visible, "the live image only with the Sun");
        }

        // --- Body ----------------------------------------------------------------------------

        function test_sectionsPerBody_data() {
            const rows = [];
            for (const width of [{ tag: "30 grid units", units: 30 }, { tag: "640 px", px: 640 }]) {
                for (const id of bodyOrder)
                    rows.push({ tag: id + ", " + width.tag, body: id, units: width.units, px: width.px });
            }
            return rows;
        }

        // Each section shows what applies to the body: the Earth's place controls, the Earth & Moon
        // view and the Earth-only help texts only for the Earth (their form labels with them), the
        // body's named places in upstream's order, "As seen from the Earth" and the clouds note for
        // another body, the band switch for Jupiter and Saturn only; for the Sun only the Place note,
        // "Stay above the place" and "Orbit" with its help texts, and no follow-the-Sun; nothing
        // overflows.
        function test_sectionsPerBody(data) {
            const width = data.units ? data.units * Kirigami.Units.gridUnit : data.px;
            const host = createHost("desktop", { Body: data.body, View: "sideView", Motion: "fromEarth", PlaceChosen: true,
                PlaceName: "Lima", PlaceLatitude: -12.04, PlaceLongitude: -77.03 }, width);
            const earth = data.body === "earth";
            const sun = data.body === "sun";
            const body = !earth && !sun;
            const bands = data.body === "jupiter" || data.body === "saturn";
            verify(find(host, "body_" + data.body).checked, "the body's radio is checked");
            const texts = visibleTexts(host.page).map(t => t.text);
            const has = text => texts.indexOf(text) >= 0;

            // View.
            compare(find(host, "viewWholeEarth").text, earth ? "Whole Earth" : "Whole Globe");
            compare(has("Earth position:"), earth, "Earth position: label");
            compare(has("Globe position:"), !earth, "Globe position: label");
            compare(find(host, "viewEarthMoon").visible, earth, "the Earth & Moon radio");
            compare(has("Earth & Moon"), earth);
            for (const name of ["viewIssChase", "viewIssChaseHelp", "viewIssAbove", "viewIssAboveHelp"])
                compare(find(host, name).visible, earth, name);
            compare(has("ISS Chase"), earth);
            compare(has("Above the ISS"), earth);

            // Place.
            for (const name of ["useDefaultPlace", "placeSearch", "quickPlaces"])
                compare(find(host, name).visible, earth, name);
            verify(!find(host, "placeResults").visible && !find(host, "placeNoMatch").visible);
            for (const label of ["Search:", "Quick places:", "Use the Default Place", "Europe"])
                compare(has(label), earth, label);
            compare(has("Places:"), body, "Places: label");
            compare(bodyPlaceButtons(host).join(","), body ? BodyLook.BODY_PLACES[data.body].map(p => p.id).join(",") : "",
                "the body's places in upstream's order");
            for (const name of ["placeLatitude", "placeLongitude", "useCoordinates", "activePlace"])
                compare(find(host, name).visible, !sun, name + ": for every body but the Sun");
            for (const label of ["Latitude:", "Longitude:", "Use These Coordinates", "Active place:"])
                compare(has(label), !sun, label);
            verify(!find(host, "coordinatesMessage").visible);
            compare(find(host, "placeSunNote").visible, sun, "the Sun's Place note");
            compare(has("The Sun looks the same from every side, so it has no places."), sun);
            if (!sun) {
                const active = find(host, "activePlace").text;
                const firstId = BodyLook.BODY_PLACES[earth ? "moon" : data.body][0].id;
                verify(active.indexOf(earth ? "Lima · " : find(host, "bodyPlace_" + firstId).text + " · ") === 0, "the active place: " + active);
            }

            // Motion: a stored fromEarth acts as "Stay above your place" with the Earth and the Sun.
            compare(find(host, "motionFromEarth").visible, body);
            compare(find(host, "motionFromEarthHelp").visible, body);
            compare(has("As seen from the Earth"), body);
            compare(find(host, "motionSun").visible, !sun, "Follow the Sun");
            compare(find(host, "motionSunHelp").visible, !sun);
            compare(has("Follow the Sun"), !sun);
            verify(find(host, body ? "motionFromEarth" : "motionFixed").checked, "the effective motion is checked");
            compare(find(host, "motionFixed").text, earth ? "Stay above your place" : "Stay above the place");
            verify(find(host, "motionOrbit").visible);
            compare(has("The camera stays above your place – watch day turn into night there, live."), earth);
            compare(has("The camera stands still in front of the Sun – its surface seethes slowly."), sun);
            compare(has("The camera slowly circles the Sun."), sun);
            verify(!find(host, "orbitSpeedSlider").enabled, "the speed only in orbit");

            // Clouds.
            for (const name of ["cloudsLive", "cloudsBundled", "cloudsOff"])
                compare(find(host, name).enabled, earth, name);
            verify(find(host, "cloudsLive").checked, "the stored choice stays shown");
            compare(find(host, "cloudsEarthOnly").visible, !earth);
            compare(has("Clouds are shown on the Earth only."), !earth);
            const fine = find(host, "fineCloudsSwitch");
            verify(fine.visible && fine.checked, "the finest clouds' switch stays, with its stored choice");
            compare(fine.enabled, earth, "it can be used with the Earth only");
            verify(find(host, "fineCloudsHelp").visible, "its help stays");
            verify(has("Cloud detail:"), "its form label stays");
            verify(find(host, "eumetsatNotice").visible, "the notice stays");

            // Display.
            compare(find(host, "bandAnimationSwitch").visible, bands, "the band switch");
            compare(find(host, "bandAnimationHelp").visible, bands, "the band help");
            compare(has("Bands:"), bands, "the band switch's form label");
            verify(find(host, "infoLineSwitch").visible && find(host, "nightSkySwitch").visible && find(host, "maximumQualitySwitch").visible);
            compare(find(host, "infoLineHelp").text.indexOf("its distance from the Earth") >= 0, !earth);
            compare(find(host, "infoLineHelp").text.indexOf("where the Sun is overhead") >= 0, !sun);
            compare(find(host, "infoLineHelp").text.indexOf("when a solar or lunar eclipse is in progress") >= 0, earth);
            compare(find(host, "infoLineHelp").text.indexOf(
                "while the ISS is switched on, when the station can next be seen from your place") >= 0, earth);

            // The Sun's live image: its switch, interval and help for the Sun only, with their form labels.
            for (const name of ["sunLiveImageSwitch", "sunCheckIntervalCombo", "sunLiveImageHelp"])
                compare(find(host, name).visible, sun, name);
            compare(has("Live image:"), sun, "the live-image switch's form label");
            compare(has("Check for a new picture:"), sun, "the interval's form label");
            compare(has("Show NASA's latest picture of the Sun"), sun);

            // The auroras: the switch and its help for the Earth only, with its form label.
            for (const name of ["aurorasSwitch", "aurorasHelp"])
                compare(find(host, name).visible, earth, name);
            compare(has("Auroras:"), earth, "the auroras switch's form label");
            compare(has("Show auroras (live from NOAA)"), earth);

            // The space station: its switches and their help for the Earth only, with the form label.
            for (const name of ["issSwitch", "issPathSwitch", "issHelp"])
                compare(find(host, name).visible, earth, name);
            compare(has("Space station:"), earth, "the station switch's form label");
            compare(has("Show the ISS (live position)"), earth);
            compare(has("Show its orbit"), earth);

            // The detail tiles: the switch, its help and the button for the Earth only, with the form label.
            for (const name of ["detailTilesSwitch", "detailTilesHelp", "detailPackButton"])
                compare(find(host, name).visible, earth, name);
            compare(has("Map detail:"), earth, "the detail tiles' form label");
            compare(has("Show full-resolution maps in close views"), earth);
            compare(has("Open the Releases Page"), earth);

            // About: the credit lines for every body.
            for (const name of ["earthNowCredit", "imageryCredit", "skyCredit", "citiesCredit", "moonCredit", "sdoCredit", "auroraCredit",
                    "issCredit", "notAffiliated", "licence"])
                verify(find(host, name).visible, name);

            compare(host.page.width, width);
            compare(overflow(host.page), "", "nothing extends beyond the page at " + width + " px");
            console.log("settings: " + data.body + " at " + width + " px: page " + host.page.height.toFixed(0) + " px high");
        }

        function test_sunStoredMotion_data() {
            return [{ tag: "desktop sun", protocol: "desktop", motion: "sun" }, { tag: "kcm sun", protocol: "kcm", motion: "sun" },
                { tag: "desktop fromEarth", protocol: "desktop", motion: "fromEarth" }];
        }

        // With the Sun a stored motion that does not apply shows the motion in effect, and a change of
        // another entry keeps the stored motion; choosing a motion writes it.
        function test_sunStoredMotion(data) {
            const host = createHost(data.protocol, { Body: "sun", Motion: data.motion });
            verify(find(host, "motionFixed").checked, "the fallback, fixed, is shown");
            verify(!find(host, "motionSun").visible && !find(host, "motionFromEarth").visible);
            click(host, "viewCloseUp");
            if (data.protocol === "desktop") {
                verify(host.unsavedChanges);
                host.saveConfig();
            }
            compare(host.values().Motion, data.motion, "the stored motion is kept");
            verify(host.mapWrites.indexOf("Motion") < 0, "the page wrote nothing to Motion");
            click(host, "motionOrbit");
            compare(cfg(host, "Motion"), "orbit");
            verify(find(host, "orbitSpeedSlider").enabled);
        }

        // Selecting the Sun writes Body only: the place, the motion and every other body's place stay.
        function test_selectSun_data() {
            return [{ tag: "desktop" }, { tag: "kcm" }];
        }

        function test_selectSun(data) {
            const places = '{"mars":{"id":"olympusMons","lat":18.65,"lon":-133.8}}';
            const host = createHost(data.tag, { Body: "mars", BodyPlaces: places, Motion: "fromEarth" });
            click(host, "body_sun");
            compare(cfg(host, "Body"), "sun");
            if (data.tag === "desktop") {
                compare(host.map.value("Body"), "mars", "written only on Apply");
                host.saveConfig();
            }
            compare(host.map.value("Body"), "sun");
            compare(host.values().BodyPlaces, places);
            compare(host.values().Motion, "fromEarth");
            verify(find(host, "placeSunNote").visible);
            click(host, "body_mars");
            compare(bodyPlaceButtons(host).join(","), BodyLook.BODY_PLACES.mars.map(p => p.id).join(","));
            verify(find(host, "activePlace").text.indexOf(find(host, "bodyPlace_olympusMons").text + " · ") === 0);
            verify(find(host, "motionFromEarth").checked);
        }

        // --- The Sun's live image --------------------------------------------------------------

        // The defaults show the switch on and every 30 minutes; the interval is chosen with the
        // keyboard (Down on the combo) and written as minutes; with the switch off the combo stays
        // shown, disabled, with its label.
        function test_sunLiveImage_data() {
            return [{ tag: "desktop" }, { tag: "kcm" }];
        }

        function test_sunLiveImage(data) {
            const host = createHost(data.tag, { Body: "sun" });
            const toggle = find(host, "sunLiveImageSwitch");
            const combo = find(host, "sunCheckIntervalCombo");
            verify(toggle.visible && toggle.checked, "on by default");
            verify(combo.visible && combo.enabled);
            compare(combo.currentIndex, 0);
            compare(combo.displayText, "Every 30 minutes");
            compare(combo.count, 3);
            compare(combo.textAt(1), "Every hour");
            compare(combo.textAt(2), "Every 3 hours");
            verify(combo.contentItem.implicitWidth <= combo.contentItem.width + 0.5, "the choice is not cut off");
            verify(find(host, "sunLiveImageHelp").text.indexOf("sdo.gsfc.nasa.gov") >= 0, "the help names the server");
            combo.forceActiveFocus();
            verify(combo.activeFocus);
            keyClick(Qt.Key_Down);
            keyClick(Qt.Key_Down);
            compare(combo.displayText, "Every 3 hours");
            compare(cfg(host, "SunCheckInterval"), 180);
            if (data.tag === "kcm") {
                compare(host.map.value("SunCheckInterval"), 180, "written at once");
            } else {
                verify(host.unsavedChanges);
                host.saveConfig();
                compare(host.map.value("SunCheckInterval"), 180, "written on Apply");
            }
            click(host, "sunLiveImageSwitch");
            compare(cfg(host, "SunLiveImage"), false);
            verify(combo.visible && !combo.enabled, "the interval shown, disabled, with the switch off");
            const texts = visibleTexts(host.page).map(t => t.text);
            verify(texts.indexOf("Check for a new picture:") >= 0, "the disabled combo keeps its form label");
            compare(cfg(host, "SunCheckInterval"), 180, "the interval kept");
        }

        // A stored interval outside the choices shows (and acts as) every 30 minutes and is kept on
        // Apply until another is chosen.
        function test_sunCheckIntervalInvalid() {
            const host = createHost("desktop", { Body: "sun", SunCheckInterval: 45 });
            compare(find(host, "sunCheckIntervalCombo").displayText, "Every 30 minutes");
            click(host, "infoLineSwitch");
            host.saveConfig();
            compare(host.map.value("SunCheckInterval"), 45, "kept unless changed");
        }

        // Defaults in the lock-screen host restore the live image and the 30-minute interval.
        function test_sunLiveImageDefaults() {
            const host = createHost("kcm", { Body: "sun", SunLiveImage: false, SunCheckInterval: 180 });
            verify(!find(host, "sunLiveImageSwitch").checked);
            compare(find(host, "sunCheckIntervalCombo").currentIndex, 2);
            host.defaults(11);
            compare(cfg(host, "SunLiveImage"), true);
            compare(cfg(host, "SunCheckInterval"), 30);
            compare(cfg(host, "Body"), "earth");
            verify(!find(host, "sunLiveImageSwitch").visible);
            click(host, "body_sun");
            verify(find(host, "sunLiveImageSwitch").checked);
            compare(find(host, "sunCheckIntervalCombo").currentIndex, 0);
        }

        // The keyboard reaches the live-image switch and the interval; Space toggles the switch.
        function test_keyboardSunLiveImage() {
            const host = createHost("kcm", { Body: "sun" });
            const start = find(host, "maximumQualitySwitch");
            start.forceActiveFocus();
            verify(start.activeFocus);
            const toggle = find(host, "sunLiveImageSwitch");
            for (let i = 0; i < 6 && !toggle.activeFocus; ++i)
                keyClick(Qt.Key_Tab);
            verify(toggle.activeFocus, "Tab reaches the live-image switch");
            keyClick(Qt.Key_Space);
            compare(host.map.value("SunLiveImage"), false);
            keyClick(Qt.Key_Space);
            compare(host.map.value("SunLiveImage"), true);
            keyClick(Qt.Key_Tab);
            verify(find(host, "sunCheckIntervalCombo").activeFocus, "Tab reaches the interval");
        }

        // --- The finest live clouds --------------------------------------------------------------

        // Clicks a disabled control: the click must reach nothing.
        function clickDisabled(host, name) {
            const item = find(host, name);
            tryVerify(() => !isPolishScheduled(item.parent), 2000, name + "'s parent is laid out");
            verify(item.visible && !item.enabled, name + " is visible and disabled");
            const before = item.checked;
            mouseClick(item);
            compare(item.checked, before, name + " keeps its state");
        }

        function test_fineClouds_data() {
            return [{ tag: "desktop" }, { tag: "kcm" }];
        }

        // The switch with its texts below the radio buttons and the note about other bodies, above the network text; a
        // click writes FineClouds and nothing else. With Built-in or Off, and with another body, it stays visible,
        // disabled and with its stored choice, and a click on it writes nothing; with live clouds on the Earth it can
        // be used again.
        function test_fineClouds(data) {
            const host = createHost(data.tag);
            const toggle = find(host, "fineCloudsSwitch"), help = find(host, "fineCloudsHelp");
            verify(toggle.visible && toggle.enabled && toggle.checked, "on by default and usable");
            compare(toggle.text, "Finest live clouds in close views");
            verify(visibleTexts(host.page).some(t => t.text === "Cloud detail:"), "its form label");
            compare(help.text, "Downloads a larger cloud map (about 5 MB, up to eight times a day) while a close view is shown. "
                + "Switched off, close views use the same map as the other views (about 1.5 MB).");
            const top = name => find(host, name).mapToItem(host.page, 0, 0).y;
            verify(top("cloudsOff") < top("fineCloudsSwitch") && top("fineCloudsSwitch") < top("fineCloudsHelp")
                && top("fineCloudsHelp") < top("liveCloudsNetwork"), "below the radio buttons, above the network text");
            click(host, "fineCloudsSwitch");
            compare(cfg(host, "FineClouds"), false);
            verify(!toggle.checked);
            if (data.tag === "kcm") {
                compare(host.mapWrites.join(","), "FineClouds", "written at once, and nothing else");
            } else {
                compare(host.map.value("FineClouds"), true, "written only on Apply");
                verify(host.unsavedChanges);
                host.saveConfig();
            }
            compare(host.map.value("FineClouds"), false);
            const expectOnly = keys => {
                compare(cfg(host, "FineClouds"), false, "kept while disabled");
                verify(!toggle.checked && help.visible);
                if (data.tag === "kcm")
                    compare(host.mapWrites.join(","), ["FineClouds"].concat(keys).join(","), "the entries written");
            };
            const written = [];
            for (const radio of ["cloudsBundled", "cloudsOff"]) {
                click(host, radio);
                written.push("Clouds");
                clickDisabled(host, "fineCloudsSwitch");
                expectOnly(written);
            }
            click(host, "cloudsLive");
            written.push("Clouds");
            verify(toggle.enabled && !toggle.checked, "usable again with live clouds, off as stored");
            for (const body of ["mars", "sun"]) {
                click(host, "body_" + body);
                written.push("Body");
                clickDisabled(host, "fineCloudsSwitch");
                expectOnly(written);
                verify(top("cloudsEarthOnly") < top("fineCloudsSwitch"), "below the note about other bodies");
            }
            if (data.tag === "desktop")
                host.saveConfig();
            compare(host.map.value("FineClouds"), false, "kept in the configuration");
            click(host, "body_earth");
            click(host, "fineCloudsSwitch");
            compare(cfg(host, "FineClouds"), true, "back with the Earth it can be used");
        }

        // A stored on is kept while the switch is disabled, too, and written by nothing.
        function test_fineCloudsDisabledOn_data() {
            const rows = [];
            for (const protocol of ["desktop", "kcm"])
                for (const values of [{ Clouds: "bundled" }, { Clouds: "off" }, { Body: "mars" }, { Body: "sun" }])
                    rows.push({ tag: protocol + " " + JSON.stringify(values), protocol: protocol, values: values });
            return rows;
        }

        function test_fineCloudsDisabledOn(data) {
            const host = createHost(data.protocol, data.values);
            verify(find(host, "fineCloudsSwitch").checked);
            clickDisabled(host, "fineCloudsSwitch");
            compare(cfg(host, "FineClouds"), true);
            verify(!host.unsavedChanges);
            compare(host.mapWrites.length, 0, "nothing written");
        }

        // Defaults in the lock-screen host switch the finest live clouds on.
        function test_fineCloudsDefaults() {
            const host = createHost("kcm", { FineClouds: false });
            verify(!find(host, "fineCloudsSwitch").checked);
            host.defaults(11);
            compare(cfg(host, "FineClouds"), true);
            verify(find(host, "fineCloudsSwitch").checked);
        }

        // The keyboard reaches the switch from the radio buttons; Space toggles it.
        function test_keyboardFineClouds() {
            const host = createHost("kcm");
            const start = find(host, "cloudsLive"), toggle = find(host, "fineCloudsSwitch");
            start.forceActiveFocus();
            verify(start.activeFocus);
            for (let i = 0; i < 3 && !toggle.activeFocus; ++i)
                keyClick(Qt.Key_Tab);
            verify(toggle.activeFocus, "Tab reaches the switch");
            keyClick(Qt.Key_Space);
            compare(host.map.value("FineClouds"), false);
            keyClick(Qt.Key_Space);
            compare(host.map.value("FineClouds"), true);
            compare(host.mapWrites.join(","), "FineClouds,FineClouds", "Tab writes nothing");
        }

        function test_runtimeHonoursTheFineClouds_data() {
            return [{ tag: "defaults", click: false }, { tag: "switched off", click: true }];
        }

        // The page's switch reaches the wallpaper's view (hidden, so paused: it requests nothing).
        function test_runtimeHonoursTheFineClouds(data) {
            const host = createHost("desktop", { View: "closeUp", Auroras: false, NightSky: false, Iss: false });
            if (data.click)
                click(host, "fineCloudsSwitch");
            host.saveConfig();
            const holder = createTemporaryQmlObject("import QtQuick; Item { visible: false; width: 192; height: 108 }", root, "holder");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/WallpaperView.qml"));
            compare(component.status, Component.Ready, component.errorString());
            const wallpaper = createTemporaryObject(component, holder, { width: 192, height: 108, configuration: host.values(),
                sunImageUrl: "http://127.0.0.1:9/no-sdo", auroraUrl: "http://127.0.0.1:9/no-noaa", issUrl: "http://127.0.0.1:9/no-celestrak" });
            const view = findChild(wallpaper, "earthView");
            verify(view);
            verify(view.paused);
            view.liveCloudsBaseUrl = "http://127.0.0.1:9/no-clouds/";
            compare(view.fineClouds, !data.click);
        }

        // --- The auroras ----------------------------------------------------------------------

        function test_auroras_data() {
            return [{ tag: "desktop" }, { tag: "kcm" }];
        }

        // The switch and its help with the Earth (on by default, the help names NOAA's server); a click
        // writes Auroras; another body hides the switch, its help and its form label and keeps the
        // stored value without writing it; back with the Earth the switch shows the stored choice.
        function test_auroras(data) {
            const host = createHost(data.tag);
            const toggle = find(host, "aurorasSwitch");
            const help = find(host, "aurorasHelp");
            verify(toggle.visible && toggle.checked, "on by default with the Earth");
            verify(help.visible);
            verify(help.text.indexOf("services.swpc.noaa.gov") >= 0, "the help names the server: " + help.text);
            click(host, "aurorasSwitch");
            compare(cfg(host, "Auroras"), false);
            verify(!toggle.checked);
            if (data.tag === "kcm") {
                compare(host.map.value("Auroras"), false, "written at once");
            } else {
                verify(host.unsavedChanges);
                host.saveConfig();
                compare(host.map.value("Auroras"), false, "written on Apply");
            }
            const writes = host.mapWrites.length;
            click(host, "body_mars");
            verify(!toggle.visible && !help.visible, "hidden for another body");
            compare(visibleTexts(host.page).map(t => t.text).indexOf("Auroras:"), -1, "no form label left");
            compare(cfg(host, "Auroras"), false, "kept while hidden");
            if (data.tag === "kcm")
                verify(host.mapWrites.slice(writes).indexOf("Auroras") < 0, "the body change does not write Auroras");
            else
                host.saveConfig();
            compare(host.map.value("Auroras"), false, "kept in the configuration");
            click(host, "body_earth");
            verify(toggle.visible && !toggle.checked, "back with the Earth, off as stored");
            verify(help.visible);
        }

        // Defaults in the lock-screen host restore the auroras.
        function test_aurorasDefaults() {
            const host = createHost("kcm", { Auroras: false });
            verify(!find(host, "aurorasSwitch").checked);
            host.defaults(11);
            compare(cfg(host, "Auroras"), true);
            verify(find(host, "aurorasSwitch").checked);
        }

        // The keyboard reaches the auroras switch from the night sky switch; Space toggles it.
        function test_keyboardAuroras() {
            const host = createHost("kcm");
            const start = find(host, "nightSkySwitch");
            start.forceActiveFocus();
            verify(start.activeFocus);
            const toggle = find(host, "aurorasSwitch");
            for (let i = 0; i < 4 && !toggle.activeFocus; ++i)
                keyClick(Qt.Key_Tab);
            verify(toggle.activeFocus, "Tab reaches the auroras switch");
            keyClick(Qt.Key_Space);
            compare(host.map.value("Auroras"), false);
            keyClick(Qt.Key_Space);
            compare(host.map.value("Auroras"), true);
        }

        // --- The detail tiles ------------------------------------------------------------------

        function test_detailTiles_data() {
            return [{ tag: "desktop" }, { tag: "kcm" }];
        }

        // The switch with the Earth (on by default), the help for no pack and the button; a click writes
        // DetailTiles and nothing else and leaves the help and the button, which speak of the pack; another body
        // hides all three and the form label and keeps the stored value without writing it.
        function test_detailTiles(data) {
            const host = createHost(data.tag);
            const toggle = find(host, "detailTilesSwitch"), help = find(host, "detailTilesHelp"), button = find(host, "detailPackButton");
            verify(toggle.visible && toggle.enabled && toggle.checked, "on by default with the Earth");
            const noPack = "In close views, draws the ground from NASA's full-resolution maps. This needs the optional detail pack "
                + "(about 38 MB to download, 209 MB on disk), which is not installed. The README shows how to install and remove it.";
            verify(help.visible && button.visible);
            compare(help.text, noPack);
            compare(button.text, "Open the Releases Page");
            verify(button.mapToItem(host.page, 0, 0).y >= help.mapToItem(host.page, 0, help.height).y, "the button is below the help");
            click(host, "detailTilesSwitch");
            compare(cfg(host, "DetailTiles"), false);
            verify(!toggle.checked);
            compare(help.text, noPack);
            verify(button.visible, "the button does not depend on the switch");
            if (data.tag === "kcm") {
                compare(host.mapWrites.join(","), "DetailTiles", "written at once, and nothing else");
            } else {
                verify(host.unsavedChanges);
                host.saveConfig();
            }
            compare(host.map.value("DetailTiles"), false);
            const writes = host.mapWrites.length;
            for (const body of ["mars", "sun"]) {
                click(host, "body_" + body);
                verify(!toggle.visible && !help.visible && !button.visible, "hidden for " + body);
                compare(visibleTexts(host.page).map(t => t.text).indexOf("Map detail:"), -1, "no form label left");
                compare(cfg(host, "DetailTiles"), false, "kept while hidden");
            }
            if (data.tag === "kcm")
                verify(host.mapWrites.slice(writes).every(key => key === "Body"), "the body change writes only Body");
            else
                host.saveConfig();
            compare(host.map.value("DetailTiles"), false, "kept in the configuration");
            click(host, "body_earth");
            verify(toggle.visible && !toggle.checked, "back with the Earth, off as stored");
            verify(help.visible && button.visible);
        }

        // Defaults in the lock-screen host switch the detail tiles on.
        function test_detailTilesDefaults() {
            const host = createHost("kcm", { DetailTiles: false });
            verify(!find(host, "detailTilesSwitch").checked);
            host.defaults(11);
            compare(cfg(host, "DetailTiles"), true);
            verify(find(host, "detailTilesSwitch").checked);
        }

        // One click on the button hands the address of the project's Releases page to the browser; loading the page
        // and using the switch hand over nothing.
        function test_releasesButton() {
            const before = openedAddresses();
            const host = createHost("kcm");
            const address = "https://github.com/m5x/kde-earth-live-wallpaper/releases";
            compare(find(host, "detailPackButton").url.toString(), address);
            click(host, "detailTilesSwitch");
            wait(300);
            compare(openedAddresses(), before, "nothing opened without a click on the button");
            click(host, "detailPackButton");
            tryVerify(() => openedAddresses() !== before, 5000, "the click opens an address");
            wait(300);
            compare(openedAddresses(), before + address + "\n");
            compare(host.mapWrites.join(","), "DetailTiles", "the button writes nothing");
        }

        // The keyboard reaches the switch from the station's switches and the button after it; Space toggles the switch.
        function test_keyboardDetailTiles() {
            const host = createHost("kcm");
            const start = find(host, "issPathSwitch"), toggle = find(host, "detailTilesSwitch");
            start.forceActiveFocus();
            verify(start.activeFocus);
            keyClick(Qt.Key_Tab);
            verify(toggle.activeFocus, "Tab reaches the switch");
            keyClick(Qt.Key_Space);
            compare(host.map.value("DetailTiles"), false);
            keyClick(Qt.Key_Space);
            compare(host.map.value("DetailTiles"), true);
            keyClick(Qt.Key_Tab);
            verify(find(host, "detailPackButton").activeFocus, "Tab reaches the button");
        }

        function test_runtimeHonoursTheDetailTiles_data() {
            return [{ tag: "defaults", click: false }, { tag: "switched off", click: true }];
        }

        // The page's switch reaches the wallpaper's view.
        function test_runtimeHonoursTheDetailTiles(data) {
            const host = createHost("desktop", { Clouds: "off", Auroras: false, NightSky: false });
            if (data.click)
                click(host, "detailTilesSwitch");
            host.saveConfig();
            const holder = createTemporaryQmlObject("import QtQuick; Item { visible: false; width: 192; height: 108 }", root, "holder");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/WallpaperView.qml"));
            compare(component.status, Component.Ready, component.errorString());
            const wallpaper = createTemporaryObject(component, holder, { width: 192, height: 108, configuration: host.values(),
                sunImageUrl: "http://127.0.0.1:9/no-sdo", auroraUrl: "http://127.0.0.1:9/no-noaa", issUrl: "http://127.0.0.1:9/no-celestrak" });
            const view = findChild(wallpaper, "earthView");
            verify(view);
            compare(view.detailTiles, !data.click);
        }

        // --- The space station ------------------------------------------------------------------

        function test_iss_data() {
            return [{ tag: "desktop" }, { tag: "kcm" }];
        }

        // The switches and their help with the Earth: by default the station and its path are on and both
        // switches usable, and the help names CelesTrak's server, when it is contacted, and what is shown without a
        // network and on the lock screen. One click on the
        // station's switch writes only its entry and disables the path's switch, still on; a click on the path's
        // switch writes its own entry. Another body hides both, the help and the form label and keeps the stored
        // values without writing them; back with the Earth they show the stored choices.
        function test_iss(data) {
            const host = createHost(data.tag);
            const station = find(host, "issSwitch"), path = find(host, "issPathSwitch"), help = find(host, "issHelp");
            verify(station.visible && station.enabled && station.checked, "the station on by default with the Earth");
            verify(path.visible && path.enabled && path.checked, "the path on by default, its switch usable");
            verify(help.visible && help.text.indexOf(". Loads the orbit from CelesTrak (celestrak.org) about twice a day while the Earth is shown: one small request. ") >= 0,
                "the help names the server and when it is contacted: " + help.text);
            compare(help.text.indexOf("Switched on, or"), -1, help.text);
            verify(help.text.indexOf("With the info line on, it also tells when the station can next be seen from your place.") >= 0, help.text);
            verify(help.text.endsWith(" Without a network and on the lock screen it is shown from the last orbit loaded, for up to 14 days."),
                help.text);
            compare(help.text.indexOf("not shown"), -1, help.text);
            click(host, "issSwitch");
            compare(cfg(host, "Iss"), false);
            compare(cfg(host, "IssPath"), true, "the station's switch writes only its entry");
            verify(!station.checked && !path.enabled && path.checked, "one click: the station off, the path's choice kept");
            if (data.tag === "kcm")
                compare(host.mapWrites.join(","), "Iss", "written at once");
            click(host, "issSwitch");
            verify(station.checked && path.enabled && path.checked, "one click: the station and its path on");
            click(host, "issPathSwitch");
            compare(cfg(host, "IssPath"), false);
            compare(cfg(host, "Iss"), true, "the path's switch writes only its entry");
            verify(station.checked && !path.checked);
            click(host, "issSwitch");
            if (data.tag === "kcm") {
                compare(host.mapWrites.join(","), "Iss,Iss,IssPath,Iss", "written at once");
            } else {
                verify(host.unsavedChanges);
                host.saveConfig();
            }
            compare(host.map.value("Iss"), false);
            compare(host.map.value("IssPath"), false);
            const writes = host.mapWrites.length;
            click(host, "body_mars");
            verify(!station.visible && !path.visible && !help.visible, "hidden for another body");
            compare(visibleTexts(host.page).map(t => t.text).indexOf("Space station:"), -1, "no form label left");
            compare(cfg(host, "Iss"), false, "kept while hidden");
            compare(cfg(host, "IssPath"), false, "kept while hidden");
            if (data.tag === "kcm")
                verify(host.mapWrites.slice(writes).every(key => key === "Body"), "the body change writes only Body");
            else
                host.saveConfig();
            compare(host.map.value("Iss"), false, "kept in the configuration");
            compare(host.map.value("IssPath"), false, "kept in the configuration");
            click(host, "body_earth");
            verify(station.visible && !station.checked && path.visible && !path.checked && !path.enabled, "back with the Earth, as stored");
            verify(help.visible);
        }

        function test_issPathNeedsTheStation_data() {
            const rows = [];
            for (const protocol of ["desktop", "kcm"]) {
                for (const v of [{ view: "wholeEarth", usable: false }, { view: "earthMoon", usable: false },
                        { view: "issChase", usable: true }, { view: "issAbove", usable: true }])
                    rows.push(Object.assign({ tag: protocol + " " + v.view, protocol: protocol }, v));
            }
            return rows;
        }

        // With the station off the path's switch can be used only in an ISS view; disabled it keeps showing
        // its choice and a click writes nothing. The station's switch keeps the path's choice.
        function test_issPathNeedsTheStation(data) {
            for (const chosen of [true, false]) {
                const host = createHost(data.protocol, { View: data.view, Iss: false, IssPath: chosen });
                const path = find(host, "issPathSwitch");
                verify(path.visible);
                compare(path.enabled, data.usable, "usable with the station off");
                compare(path.checked, chosen, "it shows the stored choice");
                if (data.usable) {
                    click(host, "issPathSwitch");
                    compare(cfg(host, "IssPath"), !chosen);
                    click(host, "issPathSwitch");
                } else {
                    mouseClick(path);
                    verify(!host.unsavedChanges);
                    compare(host.mapWrites.length, 0, "nothing written");
                }
                compare(cfg(host, "IssPath"), chosen);
                click(host, "issSwitch");
                verify(path.enabled, "usable with the station on");
                click(host, "issSwitch");
                compare(path.enabled, data.usable);
                compare(path.checked, chosen);
                compare(cfg(host, "IssPath"), chosen, "the station's switch keeps the path's choice");
                host.visible = false;
            }
        }

        // Defaults in the lock-screen host restore the station, its path and Whole Earth.
        function test_issDefaults() {
            const host = createHost("kcm", { Iss: false, IssPath: false, View: "issChase" });
            verify(!find(host, "issSwitch").checked && !find(host, "issPathSwitch").checked);
            verify(!find(host, "motionOrbit").enabled);
            host.defaults(11);
            compare(cfg(host, "Iss"), true);
            compare(cfg(host, "IssPath"), true);
            compare(cfg(host, "View"), "wholeEarth");
            verify(find(host, "issSwitch").checked && find(host, "issPathSwitch").checked);
            verify(find(host, "issPathSwitch").enabled, "usable in Whole Earth with the station on");
            verify(find(host, "viewWholeEarth").checked && !find(host, "viewIssChase").checked);
            verify(find(host, "motionOrbit").enabled && find(host, "zoomSlider").enabled);
        }

        // From the defaults the keyboard reaches the station's switch from the auroras switch, and the path's
        // switch is the next stop; Space toggles that, and back at the station's switch Space switches the
        // station off, which disables the path's switch, and on again.
        function test_keyboardIss() {
            const host = createHost("kcm");
            const start = find(host, "aurorasSwitch"), station = find(host, "issSwitch"), path = find(host, "issPathSwitch");
            start.forceActiveFocus();
            verify(start.activeFocus);
            keyClick(Qt.Key_Tab);
            verify(station.activeFocus, "Tab reaches the station's switch");
            keyClick(Qt.Key_Tab);
            verify(path.activeFocus, "Tab reaches the path's switch");
            keyClick(Qt.Key_Space);
            compare(host.map.value("IssPath"), false);
            keyClick(Qt.Key_Space);
            compare(host.map.value("IssPath"), true);
            keyClick(Qt.Key_Tab, Qt.ShiftModifier);
            verify(station.activeFocus, "Shift+Tab goes back to the station's switch");
            keyClick(Qt.Key_Space);
            compare(host.map.value("Iss"), false);
            verify(!path.enabled && path.checked);
            keyClick(Qt.Key_Space);
            compare(host.map.value("Iss"), true);
            verify(path.enabled && path.checked);
        }

        function test_runtimeHonoursTheStation_data() {
            return [{ tag: "defaults", initial: {}, click: "", iss: true, issView: "", requests: 1 },
                { tag: "station on", initial: { Iss: false }, click: "issSwitch", iss: true, issView: "", requests: 1 },
                { tag: "station off", initial: {}, click: "issSwitch", iss: false, issView: "", requests: 0 },
                { tag: "ISS Chase", initial: {}, click: "viewIssChase", iss: true, issView: "issChase", requests: 1 },
                { tag: "ISS Chase, station off", initial: { Iss: false }, click: "viewIssChase", iss: false, issView: "issChase", requests: 1 }];
        }

        // The page's switch and view reach the wallpaper's view: the untouched defaults and the station
        // switched on make one request for its orbit, the station switched off makes none, and an ISS view
        // makes one whatever the switch says (to a closed loopback port, one URL per row).
        function test_runtimeHonoursTheStation(data) {
            const host = createHost("desktop", Object.assign({ Clouds: "off", Auroras: false, NightSky: false }, data.initial));
            if (data.click !== "")
                click(host, data.click);
            host.saveConfig();
            const url = "http://127.0.0.1:9/no-celestrak-" + data.tag.replace(/[ ,]+/g, "-");
            const holder = Qt.createQmlObject("import QtQuick; Item { visible: false; width: 192; height: 108 }", root, "holder");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/WallpaperView.qml"));
            compare(component.status, Component.Ready, component.errorString());
            const wallpaper = createTemporaryObject(component, holder, { width: 192, height: 108, configuration: host.values(),
                sunImageUrl: "http://127.0.0.1:9/no-sdo", auroraUrl: "http://127.0.0.1:9/no-noaa", issUrl: url });
            const view = findChild(wallpaper, "earthView");
            verify(view);
            compare(view.iss, data.iss);
            compare(view.issView, data.issView);
            holder.visible = true;
            tryVerify(() => !view.paused, 2000);
            tryVerify(() => view.ready, 30000, "the view is ready");
            const requests = () => OrbitAgent.sharedAgent.requestLog.filter(e => e.url === url).length;
            tryVerify(() => requests() >= data.requests, 5000, "the orbit is requested");
            wait(500);
            compare(requests(), data.requests, "requests for the orbit");
            holder.visible = false;
            holder.destroy();
        }

        // Defaults in the lock-screen host restore the Earth from the Sun.
        function test_sunDefaults() {
            const host = createHost("kcm", { Body: "sun", Motion: "orbit" });
            verify(find(host, "body_sun").checked);
            host.defaults(11);
            compare(cfg(host, "Body"), "earth");
            compare(cfg(host, "Motion"), "fixed");
            verify(find(host, "body_earth").checked);
            verify(!find(host, "placeSunNote").visible);
            verify(find(host, "placeSearch").visible);
        }

        // The keyboard reaches the Sun's radio (screen locker protocol: the write lands at once).
        function test_keyboardSun() {
            const host = createHost("kcm");
            const earth = find(host, "body_earth");
            earth.forceActiveFocus();
            verify(earth.activeFocus);
            const sunRadio = find(host, "body_sun");
            for (let i = 0; i < 6 && !sunRadio.activeFocus; ++i)
                keyClick(Qt.Key_Backtab);
            verify(sunRadio.activeFocus, "Shift+Tab reaches the Sun radio");
            keyClick(Qt.Key_Space);
            compare(cfg(host, "Body"), "sun");
            compare(host.map.value("Body"), "sun");
        }

        // With another body a stored Earth & Moon view shows as Whole Globe, which the wallpaper shows.
        function test_bodyWithEarthMoonView() {
            const host = createHost("desktop", { Body: "venus", View: "earthMoon" });
            verify(find(host, "viewWholeEarth").checked);
            verify(!find(host, "viewEarthMoon").visible);
            verify(!find(host, "placeOwnCameraNote").visible && !find(host, "motionOwnCameraNote").visible);
            verify(find(host, "zoomSlider").enabled, "fine-tuning applies to Whole Globe");
            slide(host, "pitchSlider", 0.6);
            compare(cfg(host, "View"), "wholeEarth");
            compare(cfg(host, "FineTuned"), true);
        }

        // The keyboard reaches the body radios, the body's place buttons and the band switch (screen
        // locker protocol: each write lands at once).
        function test_keyboard() {
            const host = createHost("kcm");
            const earth = find(host, "body_earth");
            earth.forceActiveFocus();
            verify(earth.activeFocus);
            const jupiter = find(host, "body_jupiter");
            for (let i = 0; i < 12 && !jupiter.activeFocus; ++i)
                keyClick(Qt.Key_Tab);
            verify(jupiter.activeFocus, "Tab reaches the Jupiter radio");
            keyClick(Qt.Key_Space);
            compare(cfg(host, "Body"), "jupiter");
            compare(host.map.value("Body"), "jupiter");
            waitForRendering(host.page);
            const spot = find(host, "bodyPlace_greatRedSpot");
            for (let i = 0; i < 80 && !spot.activeFocus; ++i)
                keyClick(Qt.Key_Tab);
            verify(spot.activeFocus, "Tab reaches the Great Red Spot");
            keyClick(Qt.Key_Space);
            compare(host.map.value("BodyPlaces"), '{"jupiter":{"id":"greatRedSpot","lat":-20,"lon":-47}}');
            const bands = find(host, "bandAnimationSwitch");
            bands.forceActiveFocus();
            keyClick(Qt.Key_Space);
            compare(host.map.value("BandAnimation"), true);
            keyClick(Qt.Key_Space);
            compare(host.map.value("BandAnimation"), false);
        }

        function test_lastPlacePerBody_data() {
            return [{ tag: "desktop" }, { tag: "kcm" }];
        }

        // Each body keeps its last place, and the Earth its own, across switches on the page.
        function test_lastPlacePerBody(data) {
            const host = createHost(data.tag, { Body: "mars", PlaceChosen: true, PlaceName: "Lima", PlaceLatitude: -12.04,
                PlaceLongitude: -77.03 });
            const olympus = '{"mars":{"id":"olympusMons","lat":18.65,"lon":-133.8}}';
            click(host, "bodyPlace_olympusMons");
            compare(cfg(host, "BodyPlaces"), olympus);
            compare(find(host, "activePlace").text, "Olympus Mons · 18.65° N, 133.80° W");
            click(host, "body_earth");
            compare(cfg(host, "Body"), "earth");
            verify(find(host, "activePlace").text.indexOf("Lima · ") === 0, "the Earth's chosen place");
            verify(find(host, "quick_europe").visible && find(host, "placeSearch").visible);
            compare(cfg(host, "BodyPlaces"), olympus, "BodyPlaces unchanged");
            click(host, "body_mars");
            compare(find(host, "activePlace").text, "Olympus Mons · 18.65° N, 133.80° W");
            click(host, "body_saturn");
            compare(find(host, "activePlace").text, "Ring View · 25.00° S, 0.00° E");
            if (data.tag === "desktop")
                host.saveConfig();
            const values = host.values();
            compare(values.Body, "saturn");
            compare(values.BodyPlaces, olympus);
            compare(values.PlaceChosen, true);
            compare(values.PlaceName, "Lima");
            compare(values.PlaceLatitude, -12.04);
            compare(values.PlaceLongitude, -77.03);
        }

        // Body coordinates are validated as the Earth's and written as the body's entry.
        function test_bodyCoordinates() {
            const host = createHost("kcm", { Body: "moon" });
            mouseClick(find(host, "placeLatitude"));
            typeText("12.5");
            mouseClick(find(host, "placeLongitude"));
            typeText("-170");
            click(host, "useCoordinates");
            compare(host.map.value("BodyPlaces"), '{"moon":{"id":"","lat":12.5,"lon":-170}}');
            compare(find(host, "activePlace").text, "12.50° N, 170.00° W");
            compare(find(host, "placeLatitude").text, "");
            compare(host.map.value("PlaceChosen"), false, "the Earth's place is not written");
        }

        // The wallpaper shows what the page wrote for a body: Jupiter over the Great Red Spot's
        // sub-Earth point as seen from the Earth, with the band animation, and only its own map.
        function test_runtimeHonoursTheBody() {
            const host = createHost("desktop", { Clouds: "off" });
            click(host, "body_jupiter");
            click(host, "bodyPlace_greatRedSpot");
            click(host, "motionFromEarth");
            click(host, "bandAnimationSwitch");
            host.saveConfig();
            verify(!host.unsavedChanges);
            const values = host.values();
            compare(values.Body, "jupiter");

            const holder = Qt.createQmlObject("import QtQuick; Item { visible: false; width: 192; height: 108 }", root, "holder");
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/WallpaperView.qml"));
            compare(component.status, Component.Ready, component.errorString());
            const wallpaper = createTemporaryObject(component, holder, { width: 192, height: 108, configuration: values,
                sunImageUrl: "http://127.0.0.1:9/no-sdo", auroraUrl: "http://127.0.0.1:9/no-noaa",
                issUrl: "http://127.0.0.1:9/no-celestrak" });
            const view = findChild(wallpaper, "earthView");
            verify(view);
            holder.visible = true;
            tryVerify(() => !view.paused, 2000);
            compare(view.body, "jupiter");
            compare(view.motion, "fromEarth");
            verify(view.bandAnimation);
            compare(view.lat, -20);
            compare(view.lon, -47);
            const scheduler = findChild(view, "redrawScheduler");
            tryVerify(() => view.ready && view.shownBody === "jupiter", 30000, "Jupiter is shown");
            compare(scheduler.effectiveMotion, "fromEarth");
            const state = BodyLook.bodyStateForMotion("jupiter", "fromEarth", scheduler.timeMs);
            verify(Math.abs(scheduler.targetCamera.lat - state.earth.lat) < 1e-9, "the sub-Earth latitude");
            verify(Math.abs(Pacing.wrap180(scheduler.targetCamera.lon - state.earth.lon)) < 1e-9, "the sub-Earth longitude");
            for (const name of ["dayMapImage", "nightMapImage", "normalSpecularImage"])
                compare(String(findChild(view, name).source), "", name + " holds no source");
            verify(String(findChild(view, "bodyMapImage").source).endsWith("jupiter.jpg"), "the Jupiter map");
            wait(300);
            holder.visible = false;
            holder.destroy();
        }

        // --- Place ---------------------------------------------------------------------------

        function test_placeSearch() {
            const host = createHost("desktop");
            const field = click(host, "placeSearch");
            verify(field.activeFocus);
            typeText("prag");
            const section = find(host, "placeSection");
            const results = find(host, "placeResults");
            verify(results.visible);
            let index = -1;
            for (let i = 0; i < section.results.length; ++i) {
                if (section.results[i].name === "Prague" && section.results[i].country === "CZ")
                    index = i;
            }
            verify(index >= 0, "Prague is among the results");
            verify(section.results.length <= 8);
            const shown = visibleTexts(results).map(t => t.text).join("\n");
            verify(shown.indexOf("Prague, CZ") >= 0, "the results show the name and the country: " + shown);
            for (let i = 0; i <= index; ++i)
                keyClick(Qt.Key_Down);
            compare(results.currentIndex, index);
            keyClick(Qt.Key_Return);
            const prague = city("Prague", "CZ");
            compare(cfg(host, "PlaceChosen"), true);
            compare(cfg(host, "PlaceName"), "Prague");
            compare(cfg(host, "PlaceLatitude"), prague.lat);
            compare(cfg(host, "PlaceLongitude"), prague.lon);
            compare(field.text, "", "choosing clears the search");
            verify(find(host, "activePlace").text.indexOf("Prague") === 0);

            // A local name finds the city under its main name; Return chooses the first result.
            click(host, "quick_southPole");
            compare(cfg(host, "PlaceName"), "South Pole");
            mouseClick(field);
            typeText("praha");
            verify(section.results.some(c => c.name === "Prague" && c.country === "CZ"), "praha finds Prague");
            const shownLocal = visibleTexts(results).map(t => t.text).join("\n");
            verify(shownLocal.indexOf("Prague, CZ") >= 0, "the result shows the main name: " + shownLocal);
            keyClick(Qt.Key_Return);
            compare(cfg(host, "PlaceName"), "Prague");
            compare(cfg(host, "PlaceLatitude"), prague.lat);
            compare(cfg(host, "PlaceLongitude"), prague.lon);
            compare(field.text, "", "choosing clears the search");

            // Diacritics: typed as ASCII, and as the name itself (inserted like an input method
            // commit: QTest types only Latin-1 characters).
            mouseClick(field);
            typeText("lodz");
            verify(section.results.some(c => c.name === "Łódź"), "lodz finds Łódź");
            keyClick(Qt.Key_Escape);
            compare(field.text, "", "Escape clears the search");
            field.insert(0, "łódź");
            verify(section.results.some(c => c.name === "Łódź"), "łódź finds Łódź");
            keyClick(Qt.Key_Escape);
            field.insert(0, "münchen");
            verify(section.results.some(c => c.name === "Munich" && c.country === "DE"), "münchen finds Munich");
            keyClick(Qt.Key_Escape);

            typeText("zzzzq");
            verify(find(host, "placeNoMatch").visible, "a query without a match says so");
            verify(!results.visible);
            keyClick(Qt.Key_Escape);
            verify(!find(host, "placeNoMatch").visible);

            click(host, "quick_southPole");
            compare(cfg(host, "PlaceLatitude"), -80);
            compare(cfg(host, "PlaceLongitude"), 0);
            compare(cfg(host, "PlaceName"), "South Pole");
        }

        function test_manualCoordinates() {
            const host = createHost("desktop");
            const lat = find(host, "placeLatitude");
            const lon = find(host, "placeLongitude");
            const button = find(host, "useCoordinates");
            const message = find(host, "coordinatesMessage");
            verify(!button.enabled, "empty fields are not valid");
            mouseClick(lat);
            typeText("91");
            mouseClick(lon);
            typeText("10");
            verify(!button.enabled, "latitude 91 is rejected");
            verify(message.visible && message.text.indexOf("Latitude") >= 0 && message.text.indexOf("Longitude") < 0,
                "the message names the latitude: " + message.text);
            lat.clear();
            mouseClick(lat);
            typeText("abc");
            verify(!button.enabled, "abc is rejected");
            verify(message.text.indexOf("Latitude") >= 0);
            lat.clear();
            verify(!button.enabled, "an empty latitude is rejected");
            mouseClick(lat);
            typeText("50,5");
            verify(!button.enabled, "50,5 is not a number under the C locale");
            lat.clear();
            lon.clear();
            mouseClick(lat);
            typeText("-33.87");
            mouseClick(lon);
            typeText("151.21");
            verify(button.enabled, "-33.87, 151.21 is accepted");
            verify(!message.visible);
            mouseClick(button);
            compare(cfg(host, "PlaceChosen"), true);
            compare(cfg(host, "PlaceLatitude"), -33.87);
            compare(cfg(host, "PlaceLongitude"), 151.21);
            compare(cfg(host, "PlaceName"), "33.87° S, 151.21° E");
            compare(lat.text, "");
        }

        // --- Shipped copy --------------------------------------------------------------------

        function test_shippedCopy_data() {
            return [{ tag: "live", mode: "live" }, { tag: "bundled", mode: "bundled" }, { tag: "off", mode: "off" }];
        }

        function test_shippedCopy(data) {
            const host = createHost("desktop", { Clouds: data.mode });
            const all = collapse(visibleTexts(host.page).map(t => t.text).join(" \n "));
            verify(all.indexOf("Contains modified EUMETSAT data") >= 0, "the EUMETSAT notice is shown");
            verify(all.indexOf("Earth Now by Henning Sobota") >= 0, "the Earth Now credit is shown");
            const statement = notAffiliatedStatement();
            verify(all.indexOf(statement) >= 0, "the \"not affiliated\" statement of CREDITS.md is shown: " + statement);
            verify(all.indexOf("clouds.matteason.co.uk") >= 0, "the live-cloud server is named");
            const imagery = find(host, "imageryCredit");
            compare(imagery.text, "Earth imagery: NASA Earth Observatory (Blue Marble: Next Generation, Reto Stöckli) and NASA Earth Observatory / "
                + "Suomi NPP VIIRS (Black Marble 2016). Water: MODIS/Terra Land Water Mask (MOD44W), 2004, NASA LP DAAC, through NASA's Global "
                + "Imagery Browse Services (GIBS), modified. Relief and built-in cloud maps: three.js example textures (MIT).");
            verify(imagery.visible && imagery.height > 0, "the imagery and water credit is visible in mode " + data.mode);
            const notice = find(host, "eumetsatNotice");
            compare(notice.text, "Contains modified EUMETSAT data");
            verify(notice.visible && notice.height > 0, "the notice is visible in mode " + data.mode);
            verify(all.indexOf("Yale Bright Star Catalogue") >= 0, "the star catalogue is credited");
            verify(all.indexOf("d3-celestial") >= 0, "the constellation data is credited");
            verify(all.indexOf("Gaia DR2: ESA/Gaia/DPAC") >= 0, "the Milky Way map is credited");
            const sky = find(host, "skyCredit");
            verify(sky.visible && sky.height > 0, "the sky credit is visible in mode " + data.mode);
            verify(all.indexOf("Moon and planet maps: Solar System Scope (solarsystemscope.com), licensed under CC BY 4.0, modified.") >= 0,
                "the Moon and planet maps are credited");
            const moon = find(host, "moonCredit");
            verify(moon.visible && moon.height > 0, "the Moon map credit is visible in mode " + data.mode);
            verify(all.indexOf("Sun: Courtesy of NASA/SDO and the AIA, EVE, and HMI science teams.") >= 0, "the SDO image is credited");
            const sdo = find(host, "sdoCredit");
            verify(sdo.visible && sdo.height > 0, "the SDO credit is visible in mode " + data.mode);
            verify(all.indexOf("Aurora forecast: NOAA SWPC") >= 0, "the aurora forecast is credited");
            const aurora = find(host, "auroraCredit");
            verify(aurora.visible && aurora.height > 0, "the aurora credit is visible in mode " + data.mode);
            verify(all.indexOf("ISS orbit: CelesTrak (T. S. Kelso). ISS model: NASA, reduced.") >= 0, "the ISS's orbit and model are credited");
            const iss = find(host, "issCredit");
            verify(iss.visible && iss.height > 0, "the ISS credit is visible in mode " + data.mode);
        }

        // --- Layout ---------------------------------------------------------------------------

        function test_noHorizontalOverflow_data() {
            return [{ tag: "desktop 30 grid units", protocol: "desktop", units: 30 }, { tag: "desktop 640 px", protocol: "desktop", px: 640 },
                { tag: "kcm 30 grid units", protocol: "kcm", units: 30 }, { tag: "kcm 640 px", protocol: "kcm", px: 640 }];
        }

        function test_noHorizontalOverflow(data) {
            const width = data.units ? data.units * Kirigami.Units.gridUnit : data.px;
            const host = createHost(data.protocol, { View: "sideView", Motion: "orbit" }, width);
            const page = host.page;
            compare(page.width, width);
            console.log("settings: " + data.protocol + " page " + width + " px wide, " + page.height.toFixed(0) + " px high");
            compare(overflow(page), "", "nothing extends beyond the page at " + width + " px");
            // The About section's texts wrap within the section and are shown whole.
            const about = find(host, "aboutSection");
            for (const name of ["earthNowCredit", "imageryCredit", "skyCredit", "citiesCredit", "moonCredit", "sdoCredit", "auroraCredit",
                    "issCredit", "notAffiliated", "licence"]) {
                const label = find(host, name);
                const right = label.mapToItem(about, label.width, 0).x;
                verify(right <= about.width + 0.5, name + " ends at " + right + " in a section " + about.width + " px wide");
                verify(label.width <= about.textWidth + 0.5, name + " is " + label.width + " px wide, at most " + about.textWidth);
                verify(label.contentWidth <= label.width + 0.5, name + "'s text is " + label.contentWidth + " px wide in " + label.width);
                verify(!label.truncated, name + " is not truncated");
                verify(label.height >= label.contentHeight - 0.5, name + "'s text is " + label.contentHeight + " px high in " + label.height);
            }
            const imagery = find(host, "imageryCredit");
            verify(imagery.lineCount > 1, "the imagery and water credit wraps");
            console.log("settings: the imagery and water credit has " + imagery.lineCount + " lines in " + imagery.width.toFixed(0) + "x"
                + imagery.height.toFixed(0) + " px");
        }

        // --- Screenshots ----------------------------------------------------------------------

        function test_screenshots() {
            const host = createHost("desktop", { View: "closeUp", FineTuned: true, Zoom: 2.6, Pitch: 24, Heading: 0, Tilt: -8,
                Fov: 30, ShiftX: 0.1, ShiftY: -0.2, PlaceChosen: true, PlaceName: "Prague", PlaceLatitude: 50.09,
                PlaceLongitude: 14.42, Motion: "orbit" });
            for (const s of sections) {
                const item = findChild(host.page, s.objectName);
                const image = grabImage(item);
                compare(image.width, Math.round(item.width), s.objectName + " width");
                let differs = false;
                const first = image.pixel(1, 1);
                for (let y = 0; y < image.height && !differs; y += 7) {
                    for (let x = 0; x < image.width && !differs; x += 7) {
                        if (!Qt.colorEqual(image.pixel(x, y), first))
                            differs = true;
                    }
                }
                verify(differs, s.objectName + " screenshot is not uniform");
                image.save(localPath("../../build/screenshots/settings-" + s.file + ".png"));
            }
            // The sections that change with another body, with Jupiter shown (the first page hidden, as
            // a grab shows everything drawn in its area).
            host.visible = false;
            const jupiter = createHost("desktop", { Body: "jupiter", BandAnimation: true, Motion: "fromEarth",
                BodyPlaces: '{"jupiter":{"id":"greatRedSpot","lat":-20,"lon":-47}}' });
            for (const s of [{ objectName: "placeSection", file: "place" }, { objectName: "motionSection", file: "motion" },
                    { objectName: "cloudsSection", file: "clouds" }, { objectName: "displaySection", file: "display" }]) {
                const item = findChild(jupiter.page, s.objectName);
                grabImage(item).save(localPath("../../build/screenshots/settings-" + s.file + "-jupiter.png"));
            }
            // The Clouds section with the built-in clouds, where the switch of the finest live clouds is disabled.
            jupiter.visible = false;
            const builtInHost = createHost("desktop", { Clouds: "bundled" });
            verify(!find(builtInHost, "fineCloudsSwitch").enabled);
            grabImage(findChild(builtInHost.page, "cloudsSection")).save(localPath("../../build/screenshots/settings-clouds-builtin.png"));
            // The sections that change with the Sun.
            builtInHost.visible = false;
            const sunHost = createHost("desktop", { Body: "sun", Motion: "fixed" });
            for (const s of [{ objectName: "placeSection", file: "place" }, { objectName: "motionSection", file: "motion" },
                    { objectName: "displaySection", file: "display" }]) {
                const item = findChild(sunHost.page, s.objectName);
                grabImage(item).save(localPath("../../build/screenshots/settings-" + s.file + "-sun.png"));
            }
            // The sections that change with an ISS view.
            sunHost.visible = false;
            const issHost = createHost("desktop", { View: "issChase", Motion: "orbit", PlaceChosen: true, PlaceName: "Prague",
                PlaceLatitude: 50.09, PlaceLongitude: 14.42 });
            for (const s of [{ objectName: "viewSection", file: "view" }, { objectName: "placeSection", file: "place" },
                    { objectName: "motionSection", file: "motion" }]) {
                const item = findChild(issHost.page, s.objectName);
                grabImage(item).save(localPath("../../build/screenshots/settings-" + s.file + "-iss.png"));
            }
        }

        // Every request of the wallpaper views of this test for the auroras and the ISS's orbit went to 127.0.0.1.
        function cleanupTestCase() {
            for (const e of Aurora.sharedAgent.requestLog)
                verify(e.url.indexOf("http://127.0.0.1") === 0, "an aurora request left the loopback interface: " + JSON.stringify(e));
            for (const e of OrbitAgent.sharedAgent.requestLog)
                verify(e.url.indexOf("http://127.0.0.1") === 0, "a request for the ISS's orbit left the loopback interface: " + JSON.stringify(e));
        }
    }
}
