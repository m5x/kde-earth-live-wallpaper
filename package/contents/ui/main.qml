// SPDX-License-Identifier: MIT
// Plasma wallpaper entry point: a thin wrapper that hands the wallpaper's configuration
// (contents/config/main.xml, group General) to the pure Qt Quick WallpaperView, which reads
// every entry (view, fine-tuning, place, orbit speed, motion, clouds, debug frame counter).
import QtQuick
import org.kde.plasma.plasmoid

WallpaperItem {
    id: wallpaper

    // The configuration is a KConfigPropertyMap whose entries are dynamic properties.
    // libplasma's QML type information declares KConfigPropertyMap opaque (no members),
    // so it is held as `var`, the QML type of dynamically typed values; reading an entry
    // stays a binding that follows configuration changes.
    readonly property var configMap: wallpaper.configuration

    WallpaperView {
        anchors.fill: parent
        configuration: wallpaper.configMap
    }
}
