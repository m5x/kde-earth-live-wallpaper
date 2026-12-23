// SPDX-License-Identifier: MIT
// The Place section of the settings page: which place is active (the chosen one, or the default
// place derived from the system's time zone or region), a search over the bundled city list
// (results as you type; Down moves into the results, Return chooses, Escape clears), the quick
// places, manual latitude and longitude, and the way back to the default place. The city list
// (../../data/cities.mjs) is imported only here, so it is loaded only while the page is open; the
// search index is built on the first query and released with the page. The default place is
// resolved by DefaultPlace.qml, loaded only while no place is chosen. No network. In the ISS views
// and the Earth & Moon view, which place their own cameras, a note says that the place does not move
// them; the controls stay enabled (the place still names the info line's place and applies again in the other views).
// With another body shown (Body section) the section offers that body's named places
// (bodylook.mjs BODY_PLACES, upstream's list) and coordinates, written as the body's entry of
// BodyPlaces (settingslogic.mjs chooseBodyPlace, useBodyCoordinates); the city search, the quick
// places and the default place are the Earth's and are hidden, and the Earth's place stays stored.
// With the Sun shown, which has no places (settingslogic.mjs placesApply), the section holds only a
// note; the camera stands over its single place. See docs/settings.md and docs/place.md.
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.ki18n
import ".." as Ui
import "../bodylook.mjs" as BodyLook
import "../citysearch.mjs" as CitySearch
import "../config.mjs" as Config
import "../place.mjs" as Place
import "../settingslogic.mjs" as Logic
import "../../data/cities.mjs" as Cities

Kirigami.FormLayout {
    id: root
    objectName: "placeSection"

    // The current configuration values (config.qml values) and the request to write entries.
    property var values: ({})
    signal writeRequested(var writes)
    // Widest a wrapping text or a row of buttons grows: caps the implicit width the form layout
    // (and the host's layouts it is twinned with) aligns to, so long texts wrap instead of
    // widening the page.
    readonly property real textWidth: Kirigami.Units.gridUnit * 20

    // Most results shown for a query.
    readonly property int maxResults: 8
    // The search index (citysearch.mjs buildIndex), built on the first non-empty query.
    property var searchIndex: null
    // The results of the current query.
    property var results: []

    readonly property bool chosen: root.values.PlaceChosen === true
    readonly property var settings: Config.settingsFromValues(root.values)
    // The body shown; the Earth's place controls apply only to the Earth.
    readonly property string body: root.settings.body
    readonly property bool earthShown: root.body === Config.DEFAULT_BODY
    // Whether the shown body has places and coordinates (not the Sun).
    readonly property bool placesApply: Logic.placesApply(root.values)
    // The ISS views and the Earth & Moon view (only with the Earth) place their own cameras: the place
    // does not move them.
    readonly property bool issView: Logic.issViewShown(root.values)
    readonly property bool earthMoon: root.settings.viewId === "earthMoon"
    // The default place { name, country, lat, lon, source } while none is chosen.
    readonly property var defaultPlace: defaultPlaceLoader.status === Loader.Ready && readings.place
        ? readings.place : Place.defaultPlace(null, null)

    // Manual coordinates: the fields parsed in the system locale (NaN when not a number).
    readonly property real manualLat: root.parse(latitudeField.text)
    readonly property real manualLon: root.parse(longitudeField.text)
    readonly property var manualCheck: Logic.validateCoordinates(root.manualLat, root.manualLon)

    function parse(text) {
        if (text.trim() === "")
            return NaN;
        try {
            return Number.fromLocaleString(Qt.locale(), text.trim());
        } catch (e) {
            return NaN;
        }
    }

    function number(value, decimals) {
        return Number(value).toLocaleString(Qt.locale(), 'f', decimals);
    }

    // A latitude and a longitude with two decimals and their hemispheres.
    function coordinates(lat, lon) {
        const latText = lat >= 0 ? tr.i18nc("@info latitude north, %1 degrees", "%1° N", root.number(Math.abs(lat), 2))
            : tr.i18nc("@info latitude south, %1 degrees", "%1° S", root.number(Math.abs(lat), 2));
        const lonText = lon >= 0 ? tr.i18nc("@info longitude east, %1 degrees", "%1° E", root.number(Math.abs(lon), 2))
            : tr.i18nc("@info longitude west, %1 degrees", "%1° W", root.number(Math.abs(lon), 2));
        return tr.i18nc("@info %1 latitude, %2 longitude", "%1, %2", latText, lonText);
    }

    // The translated name of a quick place (place.mjs QUICK_PLACES id).
    function quickName(id) {
        switch (id) {
        case "europe": return tr.i18nc("@action:button quick place", "Europe");
        case "northAmerica": return tr.i18nc("@action:button quick place", "North America");
        case "southAmerica": return tr.i18nc("@action:button quick place", "South America");
        case "africa": return tr.i18nc("@action:button quick place", "Africa");
        case "asia": return tr.i18nc("@action:button quick place", "Asia");
        case "australia": return tr.i18nc("@action:button quick place", "Australia");
        case "northPole": return tr.i18nc("@action:button quick place", "North Pole");
        case "southPole": return tr.i18nc("@action:button quick place", "South Pole");
        }
        return id;
    }

    function search(query) {
        if (query.trim() === "") {
            root.results = [];
            return;
        }
        if (root.searchIndex === null)
            root.searchIndex = CitySearch.buildIndex(CitySearch.parseCities(Cities.CITIES));
        root.results = CitySearch.searchCities(root.searchIndex, query, root.maxResults);
    }

    function choose(index) {
        const city = root.results[index];
        if (!city)
            return;
        root.writeRequested(Logic.chooseCity(city));
        searchField.text = "";
        searchField.forceActiveFocus();
    }

    KI18nContext {
        id: tr
        translationDomain: "plasma_wallpaper_io.github.m5x.earthlive"
    }

    Ui.PlaceReadings {
        id: readings
    }

    Ui.BodyNames {
        id: names
    }

    // Active only while the Earth is shown and no place is chosen (as in WallpaperView.qml).
    Loader {
        id: defaultPlaceLoader
        objectName: "settingsDefaultPlaceLoader"
        active: root.earthShown && !root.chosen
        Component.onCompleted: defaultPlaceLoader.setSource(Qt.resolvedUrl("../DefaultPlace.qml"), { readings: readings })
    }

    Item {
        Kirigami.FormData.isSection: true
        Kirigami.FormData.label: tr.i18nc("@title:group settings section", "Place")
    }

    QQC2.Label {
        objectName: "placeOwnCameraNote"
        Layout.fillWidth: true
        Layout.maximumWidth: root.textWidth
        wrapMode: Text.WordWrap
        visible: root.earthMoon || root.issView
        text: root.issView
            ? tr.i18nc("@info", "The ISS views place their own camera: the place does not move it.")
            : tr.i18nc("@info", "The Earth & Moon view places its own camera: the place does not move it.")
    }

    QQC2.Label {
        objectName: "placeSunNote"
        visible: !root.placesApply
        Layout.fillWidth: true
        Layout.maximumWidth: root.textWidth
        wrapMode: Text.WordWrap
        text: tr.i18nc("@info", "The Sun looks the same from every side, so it has no places.")
    }

    QQC2.Label {
        objectName: "activePlace"
        visible: root.placesApply
        Kirigami.FormData.label: tr.i18nc("@label", "Active place:")
        Layout.fillWidth: true
        Layout.maximumWidth: root.textWidth
        wrapMode: Text.WordWrap
        text: {
            const bodyPlace = root.settings.bodyPlace;
            if (bodyPlace !== null) {
                const where = root.coordinates(bodyPlace.lat, bodyPlace.lon);
                return bodyPlace.id === "" ? where
                    : tr.i18nc("@info %1 place name, %2 its coordinates", "%1 · %2", names.placeName(bodyPlace.id), where);
            }
            if (root.chosen)
                return tr.i18nc("@info %1 place name, %2 its coordinates", "%1 · %2", root.values.PlaceName,
                    root.coordinates(root.values.PlaceLatitude, root.values.PlaceLongitude));
            const p = root.defaultPlace;
            const where = root.coordinates(p.lat, p.lon);
            if (p.source === "timezone")
                return tr.i18nc("@info %1 place name, %2 its coordinates",
                    "Default place, derived from your system's time zone: %1 · %2", p.name, where);
            if (p.source === "region")
                return tr.i18nc("@info %1 place name, %2 its coordinates",
                    "Default place, derived from your system's region: %1 · %2", p.name, where);
            return tr.i18nc("@info %1 place name, %2 its coordinates",
                "Default place (neither your system's time zone nor its region gives one): %1 · %2",
                tr.i18nc("@info default place", "Prague Castle"), where);
        }
    }

    QQC2.Button {
        objectName: "useDefaultPlace"
        visible: root.chosen && root.earthShown
        text: tr.i18nc("@action:button", "Use the Default Place")
        icon.name: "go-home"
        onClicked: root.writeRequested(Logic.useDefaultPlace())
    }

    QQC2.TextField {
        id: searchField
        objectName: "placeSearch"
        visible: root.earthShown
        Kirigami.FormData.label: tr.i18nc("@label:textbox", "Search:")
        Layout.fillWidth: true
        placeholderText: tr.i18nc("@info:placeholder", "City name")
        onTextChanged: root.search(text)
        Keys.onDownPressed: {
            if (root.results.length > 0) {
                resultsView.currentIndex = 0;
                resultsView.forceActiveFocus();
            }
        }
        Keys.onEscapePressed: (event) => {
            event.accepted = text !== "";
            text = "";
        }
        Keys.onReturnPressed: root.choose(0)
        Keys.onEnterPressed: root.choose(0)
    }

    ListView {
        id: resultsView
        objectName: "placeResults"
        Layout.fillWidth: true
        Layout.maximumWidth: root.textWidth
        implicitHeight: contentHeight
        visible: root.earthShown && root.results.length > 0
        interactive: false
        keyNavigationEnabled: true
        model: root.results
        activeFocusOnTab: false
        Keys.onReturnPressed: root.choose(currentIndex)
        Keys.onEnterPressed: root.choose(currentIndex)
        Keys.onEscapePressed: {
            searchField.text = "";
            searchField.forceActiveFocus();
        }
        Keys.onUpPressed: (event) => {
            if (currentIndex <= 0)
                searchField.forceActiveFocus();
            else
                decrementCurrentIndex();
        }

        delegate: QQC2.ItemDelegate {
            required property var modelData
            required property int index

            width: ListView.view.width
            highlighted: ListView.isCurrentItem && resultsView.activeFocus
            text: tr.i18nc("@item:inlistbox %1 city, %2 country code, %3 coordinates", "%1, %2 · %3",
                modelData.name, modelData.country, root.coordinates(modelData.lat, modelData.lon))
            onClicked: root.choose(index)
        }
    }

    QQC2.Label {
        objectName: "placeNoMatch"
        visible: root.earthShown && searchField.text.trim() !== "" && root.results.length === 0
        text: tr.i18nc("@info", "No city in the list matches.")
    }

    Flow {
        objectName: "quickPlaces"
        visible: root.earthShown
        Kirigami.FormData.label: tr.i18nc("@label", "Quick places:")
        Layout.fillWidth: true
        Layout.maximumWidth: root.textWidth
        spacing: Kirigami.Units.smallSpacing

        Repeater {
            model: Place.QUICK_PLACES

            QQC2.Button {
                required property var modelData

                objectName: "quick_" + modelData.id
                text: root.quickName(modelData.id)
                onClicked: root.writeRequested(Logic.chooseQuickPlace(modelData, root.quickName(modelData.id)))
            }
        }
    }

    // The named places of another body, in upstream's order (the first is the default).
    Flow {
        objectName: "bodyPlaces"
        visible: !root.earthShown && root.placesApply
        Kirigami.FormData.label: tr.i18nc("@label named places on another body", "Places:")
        Layout.fillWidth: true
        Layout.maximumWidth: root.textWidth
        spacing: Kirigami.Units.smallSpacing

        Repeater {
            model: BodyLook.BODY_PLACES[root.body] || []

            QQC2.Button {
                required property var modelData

                objectName: "bodyPlace_" + modelData.id
                text: names.placeName(modelData.id)
                onClicked: root.writeRequested(Logic.chooseBodyPlace(root.values, root.body, modelData.id))
            }
        }
    }

    QQC2.TextField {
        id: latitudeField
        objectName: "placeLatitude"
        visible: root.placesApply
        Kirigami.FormData.label: tr.i18nc("@label:textbox", "Latitude:")
        placeholderText: tr.i18nc("@info:placeholder degrees north, negative for south", "−90 to 90, north positive")
        inputMethodHints: Qt.ImhFormattedNumbersOnly
    }

    QQC2.TextField {
        id: longitudeField
        objectName: "placeLongitude"
        visible: root.placesApply
        Kirigami.FormData.label: tr.i18nc("@label:textbox", "Longitude:")
        placeholderText: tr.i18nc("@info:placeholder degrees east, negative for west", "−180 to 180, east positive")
        inputMethodHints: Qt.ImhFormattedNumbersOnly
    }

    QQC2.Label {
        objectName: "coordinatesMessage"
        Layout.fillWidth: true
        Layout.maximumWidth: root.textWidth
        wrapMode: Text.WordWrap
        visible: root.placesApply && text !== ""
        color: Kirigami.Theme.negativeTextColor
        text: {
            const messages = [];
            if (latitudeField.text.trim() !== "" && root.manualCheck.latError)
                messages.push(tr.i18nc("@info", "Latitude must be a number from −90 to 90."));
            if (longitudeField.text.trim() !== "" && root.manualCheck.lonError)
                messages.push(tr.i18nc("@info", "Longitude must be a number from −180 to 180."));
            return messages.join(" ");
        }
    }

    QQC2.Button {
        objectName: "useCoordinates"
        visible: root.placesApply
        text: tr.i18nc("@action:button", "Use These Coordinates")
        enabled: root.manualCheck.ok
        onClicked: {
            root.writeRequested(root.earthShown ? Logic.useCoordinates(root.manualLat, root.manualLon,
                root.coordinates(root.manualLat, root.manualLon))
                : Logic.useBodyCoordinates(root.values, root.body, root.manualLat, root.manualLon));
            latitudeField.text = "";
            longitudeField.text = "";
        }
    }
}
