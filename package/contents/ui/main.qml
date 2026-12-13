// SPDX-License-Identifier: MIT
// Plasma wallpaper entry point: a thin wrapper around the pure Qt Quick view. Its
// configuration (contents/config/main.xml, group General) selects the motion and the
// debug frame counter.
import QtQuick
import org.kde.plasma.plasmoid

WallpaperItem {
    id: wallpaper

    // The configuration is a KConfigPropertyMap whose entries are dynamic properties.
    // libplasma's QML type information declares KConfigPropertyMap opaque (no members),
    // so it is held as `var`, the QML type of dynamically typed values; reading an entry
    // stays a binding that follows configuration changes.
    readonly property var configMap: wallpaper.configuration

    EarthView {
        anchors.fill: parent
        motion: wallpaper.configMap && wallpaper.configMap.Motion ? wallpaper.configMap.Motion : "fixed"
        debugFrameCounter: wallpaper.configMap ? wallpaper.configMap.DebugFrameCounter === true : false
    }
}
