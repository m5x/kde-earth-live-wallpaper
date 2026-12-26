// SPDX-License-Identifier: MIT
// The translation pass of tools/settings-test.sh: LANG=de_DE.UTF-8, LANGUAGE=de and a pseudo
// catalog that translates every message of the package's template to "⟦<message>⟧", installed
// under the package's translation domain in a standard locale directory (XDG_DATA_DIRS). Proves in
// one run that every visible text of the settings page and of the info line goes through the
// domain, that the template extraction finds the qualified tr.i18nc(...) calls, and that numbers,
// dates and coordinates follow the system locale; and that every constellation name and common
// name of the night sky (SkyNames.qml) and the label of the space station's marker (IssLayer.qml) go
// through the domain while designations do not; with
// another body shown, the page's body texts and the info line's body items too. Any
// warning fails a test.
import QtQuick
import QtTest
import "../../build/package/contents/data/sky-labels.mjs" as SkyData

Item {
    id: root

    width: 640
    height: 4000

    TestCase {
        id: testCase

        name: "Translation"
        when: windowShown

        function init() {
            failOnWarning(/.*/);
        }

        function createHost(initialValues) {
            const component = Qt.createComponent(Qt.resolvedUrl("SettingsHost.qml"));
            compare(component.status, Component.Ready, "SettingsHost.qml: " + component.errorString());
            const host = createTemporaryObject(component, root, { protocol: "desktop", initialValues: initialValues, width: root.width });
            verify(host.load(), "the settings page did not load");
            return host;
        }

        function visibleTexts(item, out) {
            const result = out ? out : [];
            if (!item || !item.visible)
                return result;
            if (typeof item.text === "string" && item.text !== "" && item.opacity > 0 && item.width > 0 && item.height > 0)
                result.push({ item: item, text: item.text });
            for (let i = 0; i < item.children.length; ++i)
                visibleTexts(item.children[i], result);
            return result;
        }

        function test_locale() {
            console.log("translation: locale " + Qt.locale().name + ", decimal point \"" + Qt.locale().decimalPoint
                + "\", short date and time format \"" + Qt.locale().dateTimeFormat(Locale.ShortFormat) + "\"");
            compare(Qt.locale().name, "de_DE");
        }

        function test_everyPageTextIsTranslated_data() {
            return [{ tag: "earth", values: {} },
                { tag: "earth, ISS Chase", values: { View: "issChase" } },
                { tag: "earth, Above the ISS", values: { View: "issAbove" } },
                { tag: "jupiter", values: { Body: "jupiter", View: "sideView", Motion: "fromEarth", BandAnimation: true } },
                { tag: "moon", values: { Body: "moon", View: "sideView", Motion: "sun",
                    BodyPlaces: '{"moon":{"id":"apollo11","lat":0.67,"lon":23.47}}' } },
                { tag: "sun fixed", values: { Body: "sun", View: "sideView", Motion: "fixed" } },
                { tag: "sun orbit", values: { Body: "sun", Motion: "orbit" } }];
        }

        // Every visible text of the page, with the Earth and with another body shown (the body radios,
        // the body's place buttons, "Whole Globe", "Globe position:", the Motion texts for a body, the
        // clouds note and the band switch with its help).
        function test_everyPageTextIsTranslated(data) {
            const host = createHost(Object.assign({ PlaceChosen: true, PlaceName: "Prague", PlaceLatitude: 50.09, PlaceLongitude: 14.42 },
                data.values));
            const texts = visibleTexts(host.page);
            verify(texts.length > 50, texts.length + " visible texts");
            const untranslated = [];
            for (const t of texts) {
                // Locale-formatted numbers (slider values without a unit) are not messages.
                if (/^[-+−]?[\d.,\s]+$/.test(t.text))
                    continue;
                if (t.text.indexOf("⟦") < 0)
                    untranslated.push(t.text);
            }
            compare(untranslated.join(" | "), "", "every visible text comes from the catalog");
            // The finest live clouds: the switch, its form label and its help, with every body.
            compare(findChild(host.page, "fineCloudsSwitch").text, "⟦Finest live clouds in close views⟧");
            verify(texts.some(t => t.text === "⟦Cloud detail:⟧"), "the form label Cloud detail: is translated");
            verify(findChild(host.page, "fineCloudsHelp").visible);
            compare(findChild(host.page, "fineCloudsHelp").text,
                "⟦Downloads a larger cloud map (about 5 MB, up to eight times a day) while a close view is shown. Switched off, close views use the same map as the other views (about 1.5 MB).⟧");
            compare(findChild(host.page, "body_saturn").text, "⟦Saturn⟧");
            compare(findChild(host.page, "body_sun").text, "⟦Sun⟧");
            const active = findChild(host.page, "activePlace").text;
            if (data.tag.indexOf("earth") === 0) {
                verify(active.indexOf("50,09° N") >= 0 && active.indexOf("14,42° E") >= 0,
                    "coordinates in the German number format: " + active);
                compare(findChild(host.page, "viewWholeEarth").text, "⟦Whole Earth⟧");
                // The auroras: the switch, its form label and its help.
                compare(findChild(host.page, "aurorasSwitch").text, "⟦Show auroras (live from NOAA)⟧");
                const aurorasHelp = findChild(host.page, "aurorasHelp").text;
                verify(aurorasHelp.indexOf("⟦Northern and southern lights") === 0 && aurorasHelp.endsWith("no auroras are shown.⟧"),
                    aurorasHelp);
                verify(texts.some(t => t.text === "⟦Auroras:⟧"), "the form label Auroras: is translated");
                // The detail tiles without a pack (tst_detailpack.qml has the other states): the switch, its form
                // label, its help and the button.
                compare(findChild(host.page, "detailTilesSwitch").text, "⟦Show full-resolution maps in close views⟧");
                verify(texts.some(t => t.text === "⟦Map detail:⟧"), "the form label Map detail: is translated");
                compare(findChild(host.page, "detailTilesHelp").text,
                    "⟦In close views, draws the ground from NASA's full-resolution maps. This needs the optional detail pack (about 38 MB to download, 209 MB on disk), which is not installed. The README shows how to install and remove it.⟧");
                verify(findChild(host.page, "detailPackButton").visible);
                compare(findChild(host.page, "detailPackButton").text, "⟦Open the Releases Page⟧");
                compare(findChild(host.page, "infoLineHelp").text,
                    "⟦Shows your place, the date and time, where the Sun is overhead and whether the clouds are live, at the bottom left of the wallpaper. It also tells when a solar or lunar eclipse is in progress and, while the ISS is switched on, when the station can next be seen from your place. It changes once a minute, so a still camera then redraws at least once a minute.⟧");
            } else {
                verify(!findChild(host.page, "issSwitch").visible, "the station's switch only with the Earth");
                verify(!findChild(host.page, "aurorasSwitch").visible, "the auroras switch only with the Earth");
                compare(findChild(host.page, "viewWholeEarth").text, "⟦Whole Globe⟧");
                compare(findChild(host.page, "motionFromEarth").text, "⟦As seen from the Earth⟧");
                compare(findChild(host.page, "cloudsEarthOnly").text, "⟦Clouds are shown on the Earth only.⟧");
            }
            if (data.values.View === "sideView")
                verify(visibleTexts(host.page).some(t => t.text === "⟦Globe position:⟧"), "the Side View row's label");
            if (data.tag.indexOf("sun") === 0) {
                compare(findChild(host.page, "placeSunNote").text, "⟦The Sun looks the same from every side, so it has no places.⟧");
                verify(findChild(host.page, "placeSunNote").visible);
                compare(findChild(host.page, "motionFixedHelp").text,
                    "⟦The camera stands still in front of the Sun – its surface seethes slowly.⟧");
                compare(findChild(host.page, "motionOrbitHelp").text, "⟦The camera slowly circles the Sun.⟧");
                compare(findChild(host.page, "infoLineHelp").text,
                    "⟦Shows the Sun, the date and time and its distance from the Earth, at the bottom left of the wallpaper. It changes once a minute, so a still camera then redraws at least once a minute.⟧");
                // The live image: the switch, its label, the interval and its items, the help.
                compare(findChild(host.page, "sunLiveImageSwitch").text, "⟦Show NASA's latest picture of the Sun⟧");
                const combo = findChild(host.page, "sunCheckIntervalCombo");
                compare(combo.displayText, "⟦Every 30 minutes⟧");
                compare(combo.textAt(1), "⟦Every hour⟧");
                compare(combo.textAt(2), "⟦Every 3 hours⟧");
                const help = findChild(host.page, "sunLiveImageHelp").text;
                verify(help.indexOf("⟦While the Sun is shown, loads the newest picture") === 0 && help.endsWith("the drawn Sun is shown.⟧"), help);
                for (const label of ["Live image:", "Check for a new picture:"])
                    verify(visibleTexts(host.page).some(t => t.text === "⟦" + label + "⟧"), "the form label " + label + " is translated");
            }
            compare(findChild(host.page, "sdoCredit").text, "⟦Sun: Courtesy of NASA/SDO and the AIA, EVE, and HMI science teams.⟧");
            compare(findChild(host.page, "imageryCredit").text,
                "⟦Earth imagery: NASA Earth Observatory (Blue Marble: Next Generation, Reto Stöckli) and NASA Earth Observatory / "
                + "Suomi NPP VIIRS (Black Marble 2016). Water: MODIS/Terra Land Water Mask (MOD44W), 2004, NASA LP DAAC, through NASA's Global "
                + "Imagery Browse Services (GIBS), modified. Relief and built-in cloud maps: three.js example textures (MIT).⟧");
            compare(findChild(host.page, "auroraCredit").text,
                "⟦Aurora forecast: NOAA SWPC (NOAA Space Weather Prediction Center), public domain.⟧");
            if (data.tag === "jupiter") {
                compare(findChild(host.page, "bodyPlace_greatRedSpot").text, "⟦Great Red Spot⟧");
                compare(findChild(host.page, "bandAnimationSwitch").text, "⟦Let the cloud bands flow⟧");
                verify(findChild(host.page, "bandAnimationHelp").visible);
                verify(active.indexOf("⟦Great Red Spot⟧") >= 0 && active.indexOf("20,00° S") >= 0, active);
            }
            if (data.tag === "moon") {
                compare(findChild(host.page, "bodyPlace_apollo11").text, "⟦Apollo 11⟧");
                verify(active.indexOf("⟦Apollo 11⟧") >= 0 && active.indexOf("0,67° N") >= 0, active);
            }
            const notice = findChild(host.page, "eumetsatNotice").text;
            compare(notice, "⟦Contains modified EUMETSAT data⟧");
        }

        // The Earth & Moon view: its radio, the fine-tuning note and the notes of Place and Motion. The
        // pseudo catalog is built from the extracted template, so a translated text is an extracted one.
        function test_earthMoonTextsAreTranslated() {
            const host = createHost({ View: "earthMoon" });
            const untranslated = visibleTexts(host.page).filter(t => !/^[-+−]?[\d.,\s]+$/.test(t.text) && t.text.indexOf("⟦") < 0);
            compare(untranslated.map(t => t.text).join(" | "), "", "every visible text comes from the catalog");
            compare(findChild(host.page, "viewEarthMoon").text, "⟦Earth & Moon⟧");
            compare(findChild(host.page, "fineTunedNote").text,
                "⟦The Earth & Moon view places its own camera; fine-tuning does not apply to it.⟧");
            compare(findChild(host.page, "placeOwnCameraNote").text,
                "⟦The Earth & Moon view places its own camera: the place does not move it.⟧");
            compare(findChild(host.page, "motionOwnCameraNote").text,
                "⟦The Earth & Moon view places its own camera: the motion does not move it.⟧");
        }

        // The ISS views: their radios and help, the fine-tuning note and the notes of Place and Motion; and
        // the station's switches with their form label and help, and the credit.
        function test_issTextsAreTranslated_data() {
            return [{ tag: "issChase" }, { tag: "issAbove" }];
        }

        function test_issTextsAreTranslated(data) {
            const host = createHost({ View: data.tag });
            const expected = {
                viewIssChase: "ISS Chase",
                viewIssChaseHelp: "The camera flies behind the space station along its real orbit, the horizon ahead. The station is shown enlarged. The ground moves all the time, so this view redraws up to about 11 times a second on a landscape and 18 times on a portrait 4K screen. Without an orbit from the last 14 days the station flies a typical orbit, not its live position.",
                viewIssAbove: "Above the ISS",
                viewIssAboveHelp: "The camera floats high above the space station and follows it around the Earth. The station is shown enlarged. This view redraws about 7 times a second on a 4K screen. Without an orbit from the last 14 days the station flies a typical orbit, not its live position.",
                fineTunedNote: "The ISS views place their own camera; fine-tuning does not apply to them.",
                placeOwnCameraNote: "The ISS views place their own camera: the place does not move it.",
                motionOwnCameraNote: "The ISS views place their own camera: the motion does not move it.",
                issSwitch: "Show the ISS (live position)",
                issPathSwitch: "Show its orbit",
                issHelp: "Marks where the International Space Station is right now, with its path 45 minutes back and 95 minutes ahead. Loads the orbit from CelesTrak (celestrak.org) about twice a day while the Earth is shown: one small request. With the info line on, it also tells when the station can next be seen from your place. While the station is in view, a still camera redraws more often. Without a network and on the lock screen it is shown from the last orbit loaded, for up to 14 days.",
                issCredit: "ISS orbit: CelesTrak (T. S. Kelso). ISS model: NASA, reduced."
            };
            for (const name in expected) {
                const item = findChild(host.page, name);
                verify(item.visible, name + " is shown");
                compare(item.text, "⟦" + expected[name] + "⟧", name);
            }
            verify(visibleTexts(host.page).some(t => t.text === "⟦Space station:⟧"), "the form label Space station: is translated");
        }

        function test_manualCoordinatesFollowTheLocale() {
            const host = createHost({});
            const lat = findChild(host.page, "placeLatitude");
            const lon = findChild(host.page, "placeLongitude");
            const button = findChild(host.page, "useCoordinates");
            lat.text = "50,5";
            lon.text = "14,4";
            verify(button.enabled, "50,5 is a number in the German locale");
            mouseClick(button);
            compare(host.page.cfg_PlaceLatitude, 50.5);
            compare(host.page.cfg_PlaceLongitude, 14.4);
            compare(host.page.cfg_PlaceName, "⟦⟦50,50° N⟧, ⟦14,40° E⟧⟧");
        }

        // The Display section's night-sky texts, with the night sky off so the unavailable
        // constellations switch is covered too.
        function test_nightSkyTextsAreTranslated() {
            const host = createHost({ NightSky: false });
            const nightSky = findChild(host.page, "nightSkySwitch");
            const labels = findChild(host.page, "skyLabelsSwitch");
            verify(!labels.enabled, "the constellations switch is unavailable");
            compare(nightSky.text, "⟦Show the stars, the Milky Way, the Moon and the planets⟧");
            compare(labels.text, "⟦Show constellations & deep-sky objects⟧");
            for (const name of ["nightSkyHelp", "skyLabelsHelp", "skyCredit", "moonCredit"]) {
                const text = findChild(host.page, name).text;
                verify(text.indexOf("⟦") === 0 && text.lastIndexOf("⟧") === text.length - 1, name + ": " + text);
            }
            const texts = visibleTexts(host.page).map(t => t.text);
            for (const label of ["Night sky:", "Constellations:"]) {
                verify(texts.indexOf("⟦" + label + "⟧") >= 0, "the form label " + label + " is translated");
                verify(!texts.some(t => t.indexOf(label) >= 0 && t.indexOf("⟦" + label + "⟧") < 0),
                    "the form label " + label + " shows only translated");
            }
        }

        function test_infoLineIsTranslated() {
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/InfoLine.qml"));
            compare(component.status, Component.Ready, component.errorString());
            const line = createTemporaryObject(component, root, { placeName: "Prague", placeSource: "chosen",
                minuteMs: Date.UTC(2026, 2, 20, 14, 5, 0), liveCloudsShown: true });
            console.log("translation: info line \"" + line.text + "\"");
            compare(line.text, "Prague⟦  ·  ⟧20.03.26 14:05⟦  ·  ⟧⟦Sun overhead at ⟦0,0° N⟧, ⟦29,4° W⟧⟧⟦  ·  ⟧⟦Live clouds⟧");
            const fallback = createTemporaryObject(component, root, { placeSource: "fallback", minuteMs: Date.UTC(2026, 2, 20, 14, 5, 0) });
            verify(fallback.text.indexOf("⟦Prague Castle⟧") === 0, fallback.text);
            // The solar-eclipse notice: at a minute of the total solar eclipse of 2024-04-08, and not
            // an hour before its first penumbral contact (15:42 UT).
            const eclipse = createTemporaryObject(component, root, { placeName: "Prague", placeSource: "chosen",
                minuteMs: Date.UTC(2024, 3, 8, 18, 17, 0) });
            console.log("translation: info line during the eclipse \"" + eclipse.text + "\"");
            verify(eclipse.text.endsWith("⟦  ·  ⟧⟦Solar eclipse in progress⟧"), eclipse.text);
            const before = createTemporaryObject(component, root, { placeName: "Prague", placeSource: "chosen",
                minuteMs: Date.UTC(2024, 3, 8, 14, 42, 0) });
            verify(before.text.indexOf("Solar eclipse") < 0, before.text);
            verify(before.text.endsWith("⟧⟧"), before.text);
            // The lunar-eclipse notice: at a minute of the totality of 2025-03-14, and not an hour
            // before its first umbral contact (05:09:33 UT).
            const lunar = createTemporaryObject(component, root, { placeName: "Prague", placeSource: "chosen",
                minuteMs: Date.UTC(2025, 2, 14, 6, 58, 0) });
            console.log("translation: info line during the lunar eclipse \"" + lunar.text + "\"");
            verify(lunar.text.endsWith("⟦  ·  ⟧⟦Lunar eclipse in progress⟧"), lunar.text);
            const beforeLunar = createTemporaryObject(component, root, { placeName: "Prague", placeSource: "chosen",
                minuteMs: Date.UTC(2025, 2, 14, 4, 9, 0) });
            verify(beforeLunar.text.indexOf("Lunar eclipse") < 0, beforeLunar.text);
            verify(beforeLunar.text.endsWith("⟧⟧"), beforeLunar.text);
            // Another body: its name, where the Sun is overhead on it and its distance, in the
            // German number format; for the Moon in km with grouping, and the lunar-eclipse notice.
            const jupiter = createTemporaryObject(component, root, { placeName: "Prague", body: "jupiter", motion: "fixed",
                minuteMs: Date.UTC(2026, 0, 15, 12, 0, 0) });
            console.log("translation: info line for Jupiter \"" + jupiter.text + "\"");
            verify(/^⟦Jupiter⟧⟦  ·  ⟧15\.01\.26 12:00⟦  ·  ⟧⟦Sun overhead at ⟦\d+,\d° [NS]⟧, ⟦\d+,\d° [EW]⟧⟧⟦  ·  ⟧⟦\d+,\d\d AU from the Earth⟧$/
                .test(jupiter.text), jupiter.text);
            const moon = createTemporaryObject(component, root, { body: "moon", motion: "fromEarth",
                minuteMs: Date.UTC(2025, 2, 14, 6, 58, 0) });
            console.log("translation: info line for the Moon \"" + moon.text + "\"");
            verify(/^⟦Moon⟧⟦  ·  ⟧14\.03\.25 06:58⟦  ·  ⟧⟦Sun overhead at ⟦\d+,\d° [NS]⟧, ⟦\d+,\d° [EW]⟧⟧⟦  ·  ⟧⟦\d{3}\.\d{3} km from the Earth⟧⟦  ·  ⟧⟦Lunar eclipse in progress⟧$/
                .test(moon.text), moon.text);
            // Venus at inferior conjunction as seen from the Earth: the night-side note after the
            // distance, with the lit percentage in the German number format.
            const venus = createTemporaryObject(component, root, { body: "venus", motion: "fromEarth",
                minuteMs: Date.UTC(2026, 9, 24, 14, 0, 0) });
            console.log("translation: info line for Venus at inferior conjunction \"" + venus.text + "\"");
            verify(venus.text.endsWith("⟦  ·  ⟧⟦almost exactly between the Earth and the Sun – we see its night side (0,6 % lit)⟧"),
                venus.text);
            // The Sun: its name, the date and time and its distance, in the German number format; no
            // sub-solar point and no notice, also at the lunar eclipse's minute.
            const sun = createTemporaryObject(component, root, { placeName: "Prague", body: "sun", motion: "fixed", liveCloudsShown: true,
                minuteMs: Date.UTC(2025, 2, 14, 6, 58, 0) });
            console.log("translation: info line for the Sun \"" + sun.text + "\"");
            compare(sun.text, "⟦Sun⟧⟦  ·  ⟧14.03.25 06:58⟦  ·  ⟧⟦0,99 AU from the Earth⟧");
            // NASA's live image of the Sun shown: upstream's name, from the catalog.
            sun.sunLiveImageShown = true;
            compare(sun.text, "⟦Sun (live image: NASA SDO)⟧⟦  ·  ⟧14.03.25 06:58⟦  ·  ⟧⟦0,99 AU from the Earth⟧");
            // The template the pseudo catalog was built from holds the notice with its context.
            const xhr = new XMLHttpRequest();
            xhr.open("GET", Qt.resolvedUrl("../../build/settings/plasma_wallpaper_io.github.m5x.earthlive.pot"), false);
            xhr.send();
            verify(xhr.responseText.indexOf("msgctxt \"@info the Earth's shadow is on the Moon now\"\nmsgid \"Lunar eclipse in progress\"") >= 0,
                "the template holds the lunar-eclipse notice");
            // xgettext wraps long strings over continuation lines; joined, they read as one.
            const template = xhr.responseText.replace(/"\n"/g, "");
            verify(template.indexOf("msgctxt \"@info the shown body stands almost exactly between the Earth and the Sun, %1 the lit percentage of its disc\"\n"
                + "msgid \"almost exactly between the Earth and the Sun – we see its night side (%1 % lit)\"") >= 0,
                "the template holds the night-side note");
            // The plural message of the minutes until a pass of the ISS.
            verify(xhr.responseText.indexOf("msgctxt \"@info time until the ISS pass\"\nmsgid \"in %1\u00a0min\"\nmsgid_plural \"in %1\u00a0min\"") >= 0,
                "the template holds the plural message");
            // The label of the space station's marker, which IssLayer.qml shows from the domain.
            verify(xhr.responseText.indexOf("msgctxt \"@info label of the International Space Station's marker\"\nmsgid \"ISS\"") >= 0,
                "the template holds the station's label");
            const layerComponent = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/IssLayer.qml"));
            compare(layerComponent.status, Component.Ready, layerComponent.errorString());
            compare(findChild(createTemporaryObject(layerComponent, root), "issLabel").text, "⟦ISS⟧");
        }
    
        // The info line's texts about the ISS: the next visible pass (from Thursday 2026-12-24 04:08 on), the
        // time in the German format, and the note of an ISS view on the fallback orbit.
        function test_issInfoIsTranslated_data() {
            const from = (place, when) => "⟦ISS visible from " + place + ": " + when + ", up to 26° high⟧";
            return [
                { tag: "now", minute: Date.UTC(2026, 11, 24, 4, 8), text: from("Prague", "⟦now⟧") },
                { tag: "in 1 minute", minute: Date.UTC(2026, 11, 24, 4, 7), text: from("Prague", "⟦in 1\u00a0min⟧") },
                { tag: "in 5 minutes", minute: Date.UTC(2026, 11, 24, 4, 3), text: from("Prague", "⟦in 5\u00a0min⟧") },
                { tag: "today", minute: Date.UTC(2026, 11, 24, 1, 0), text: from("Prague", "04:08") },
                { tag: "another day", minute: Date.UTC(2026, 11, 23, 5, 0), text: from("Prague", "⟦Do. 04:08⟧") },
                { tag: "a place without a name", minute: Date.UTC(2026, 11, 24, 4, 3), props: { placeName: "" },
                    text: "⟦ISS visible from your place: ⟦in 5\u00a0min⟧, up to 26° high⟧" },
                { tag: "the default place", minute: Date.UTC(2026, 11, 24, 4, 3), props: { placeSource: "fallback" },
                    text: from("⟦Prague Castle⟧", "⟦in 5\u00a0min⟧") },
                { tag: "not live", minute: Date.UTC(2026, 11, 24, 4, 3), props: { issPass: null, issNotLive: true },
                    text: "⟦ISS: not the live position⟧" }
            ];
        }

        function test_issInfoIsTranslated(data) {
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/InfoLine.qml"));
            compare(component.status, Component.Ready, component.errorString());
            const pass = { startMs: Date.UTC(2026, 11, 24, 4, 8, 13), endMs: Date.UTC(2026, 11, 24, 4, 9, 51), maxElevation: 25.7 };
            const line = createTemporaryObject(component, root,
                Object.assign({ placeName: "Prague", placeSource: "chosen", minuteMs: data.minute, issPass: pass }, data.props || {}));
            verify(line.text.endsWith("⟧⟧⟦  ·  ⟧" + data.text), line.text);
        }

        // The night sky's names. Like the info line, SkyNames.qml and SkyLabels.qml run here without a
        // Plasma host or wallpaper domain, as in the lock-screen greeter, so the pass also shows that
        // the names translate on the lock screen through the files' own KI18nContext.
        // The names of the Moon and the planets (SkyBodyNames.qml), and SkyLabels.qml showing them.
        // The pseudo catalog is built from the extracted template, so a translated name is an
        // extracted one.
        function test_skyBodyNamesAreTranslated() {
            const component = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/SkyBodyNames.qml"));
            compare(component.status, Component.Ready, component.errorString());
            const names = createTemporaryObject(component, root);
            const english = { moon: "Moon", mercury: "Mercury", venus: "Venus", mars: "Mars", jupiter: "Jupiter", saturn: "Saturn",
                uranus: "Uranus", neptune: "Neptune" };
            for (const id in english)
                compare(names.bodies[id], "⟦" + english[id] + "⟧", id);
            const labelsComponent = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/SkyLabels.qml"));
            compare(labelsComponent.status, Component.Ready, labelsComponent.errorString());
            const anchors = Object.keys(english).map(id => ({ id: id, ra: 0, dec: 0, shown: true, offsetPx: 0 }));
            const labels = createTemporaryObject(labelsComponent, root, { width: 320, height: 180, bodyAnchors: anchors });
            compare(labels.bodyItems.length, 8);
            compare(labels.bodyItems[0].text, "⟦Moon⟧");
            const moon = findChild(labels, "skyText:body:moon");
            compare(moon.text, "⟦Moon⟧");
            compare(moon.font.capitalization, Font.MixedCase, "the body's name in mixed case");
            compare(findChild(labels, "skyText:body:jupiter").text, "⟦Jupiter⟧");
            console.log("translation: the sky bodies' names, e.g. \"" + moon.text + "\", \"" + names.bodies.neptune + "\"");
        }

        function test_skyNamesAreTranslated() {
            const namesComponent = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/SkyNames.qml"));
            compare(namesComponent.status, Component.Ready, namesComponent.errorString());
            const names = createTemporaryObject(namesComponent, root);
            let constellations = 0, objects = 0;
            for (const n of SkyData.NAMES) {
                compare(names.constellations[n.key], "⟦" + n.text + "⟧", n.key);
                ++constellations;
            }
            for (const d of SkyData.DSO) {
                if (!d.name)
                    continue;
                compare(names.objects[d.desig || d.src], "⟦" + d.name + "⟧", d.desig || d.src);
                ++objects;
            }
            console.log("translation: " + constellations + " constellation names and " + objects + " common names translated");

            // The constellations' item without a frame: no warning, the texts translated.
            const labelsComponent = Qt.createComponent(Qt.resolvedUrl("../../build/package/contents/ui/SkyLabels.qml"));
            compare(labelsComponent.status, Component.Ready, labelsComponent.errorString());
            const labels = createTemporaryObject(labelsComponent, root, { width: 320, height: 180 });
            const orion = findChild(labels, "skyText:name:Ori");
            compare(orion.text, "⟦Orion⟧");
            compare(orion.font.capitalization, Font.AllUppercase, "the Latin name in capitals");
            compare(findChild(labels, "skyText:dso:M57").text, "M57 ⟦Ring Nebula⟧");
            const designationOnly = SkyData.DSO.find(d => d.desig && !d.name);
            compare(findChild(labels, "skyText:dso:" + designationOnly.desig).text, designationOnly.desig, "a bare designation");
            const designations = SkyData.DSO.filter(d => d.desig).map(d => d.desig);
            for (const it of labels.items) {
                const text = findChild(labels, "skyText:" + it.id).text;
                verify(!designations.some(desig => text.indexOf("⟦" + desig) >= 0), "a designation translated: " + text);
            }
            console.log("translation: " + labels.items.length + " sky texts, e.g. \"" + orion.text + "\", \""
                + findChild(labels, "skyText:dso:M57").text + "\", \"" + designationOnly.desig + "\"");
        }
    }
}
