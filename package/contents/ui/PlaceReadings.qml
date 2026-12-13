// SPDX-License-Identifier: MIT
// The readings of the default place, written by the files that WallpaperView.qml loads on
// demand: the time-zone id by TimeZoneSource.qml, the place by DefaultPlace.qml. A plain type
// without Plasma imports, so the reader of each value uses a typed property and never depends
// on the loaded file (nor on the optional Plasma5Support module or the place table) itself.
// See docs/place.md.
import QtQml

QtObject {
    // The IANA time-zone id ("Europe/Prague"), or "" when no source gives one.
    property string timeZone: ""
    // The default place { name, country, lat, lon, source }, or null before DefaultPlace.qml
    // has resolved it.
    property var place: null
}
