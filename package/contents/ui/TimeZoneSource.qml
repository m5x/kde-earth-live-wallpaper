// SPDX-License-Identifier: MIT
// The system's IANA time-zone id from Plasma5Support's time data engine (source "Local", key
// "Timezone", which the engine takes from QTimeZone::systemTimeZoneId()), written into the
// given PlaceReadings. The data arrives synchronously while this item is created, and changes
// when the system time zone changes. DefaultPlace.qml loads this file through a Loader: where
// the org.kde.plasma.plasma5support module or its time engine is missing, the Loader reports
// an error or the reading stays empty, and the default place falls back to the region. No
// polling (interval 0). See docs/place.md.
import QtQuick
import org.kde.plasma.plasma5support as P5Support

Item {
    id: source

    // Where the time-zone id is written (set by DefaultPlace.qml when it loads this file).
    property PlaceReadings reading: null

    // The IANA time-zone id ("Europe/Prague"), or "" when the engine gives none.
    readonly property string timeZone: {
        const local = timeEngine.data["Local"];
        const zone = local ? local["Timezone"] : undefined;
        return typeof zone === "string" ? zone : "";
    }

    Binding {
        target: source.reading
        property: "timeZone"
        value: source.timeZone
        when: source.reading !== null
    }

    P5Support.DataSource {
        id: timeEngine
        engine: "time"
        connectedSources: ["Local"]
    }
}
