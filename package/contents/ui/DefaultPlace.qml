// SPDX-License-Identifier: MIT
// The default place, used while the user has not chosen one: the most populous city of the
// system's time zone, else of its region, else Prague Castle (place.mjs defaultPlace, table
// ../data/default-places.mjs). Reads offline only: the time-zone id from TimeZoneSource.qml
// (Plasma5Support's time engine, loaded through a Loader so a missing module fails safe) and
// the region from the territory of Qt.locale().name. Everything resolves synchronously while
// this item is created; the place is also written into the given PlaceReadings. WallpaperView
// loads it only when no place is chosen, so the table is never loaded otherwise.
// See docs/place.md.
import QtQuick
import "place.mjs" as Place
import "../data/default-places.mjs" as Table

Item {
    id: root

    // Where the place and the time-zone id are written (set by WallpaperView.qml when it loads
    // this file; DefaultPlace keeps its own when none is given).
    property PlaceReadings readings: ownReadings

    // The raw readings: the IANA time-zone id ("" when unavailable) and the ISO 3166-1
    // territory of the system locale ("" when it has none).
    readonly property string timeZone: zoneLoader.status === Loader.Ready ? root.readings.timeZone : ""
    readonly property string territory: {
        const territory = Place.territoryOfLocaleName(Qt.locale().name);
        return territory ? territory : "";
    }
    // The place { name, country, lat, lon, source } with source "timezone", "region" or
    // "fallback"; resolved once the time-zone source has loaded or failed.
    readonly property var place: Place.defaultPlace({ timeZone: root.timeZone, territory: root.territory },
        { TIME_ZONES: Table.TIME_ZONES, REGIONS: Table.REGIONS })
    readonly property bool resolved: zoneLoader.status !== Loader.Loading

    PlaceReadings {
        id: ownReadings
    }

    Binding {
        target: root.readings
        property: "place"
        value: root.place
    }

    // Loaded with the readings as an initial property, so the time-zone id is there when the
    // load returns.
    Loader {
        id: zoneLoader
        objectName: "timeZoneSourceLoader"
    }

    Component.onCompleted: zoneLoader.setSource(Qt.resolvedUrl("TimeZoneSource.qml"), { reading: root.readings })
}
