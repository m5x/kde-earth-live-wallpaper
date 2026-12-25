// SPDX-License-Identifier: MIT
// Plasma wallpaper entry point: a thin wrapper that hands the wallpaper's configuration
// (contents/config/main.xml, group General) to the pure Qt Quick WallpaperView, which reads
// every entry (view, fine-tuning, place, orbit speed, motion, clouds, debug frame counter), and names the file in
// the user's state directory where the view keeps the orbit of the ISS (docs/iss-data.md "The record"). The desktop
// and the lock screen load this file, so they share that one.
import QtCore
import QtQuick
import org.kde.plasma.plasmoid

WallpaperItem {
    id: wallpaper

    // The configuration is a KConfigPropertyMap whose entries are dynamic properties.
    // libplasma's QML type information declares KConfigPropertyMap opaque (no members),
    // so it is held as `var`, the QML type of dynamically typed values; reading an entry
    // stays a binding that follows configuration changes.
    readonly property var configMap: wallpaper.configuration

    // $XDG_STATE_HOME, else ~/.local/state, as a URL; "" when there is none: then nothing is stored.
    readonly property string stateFolder: StandardPaths.writableLocation(StandardPaths.GenericStateLocation).toString()

    WallpaperView {
        anchors.fill: parent
        configuration: wallpaper.configMap
        issStoreFile: wallpaper.stateFolder !== "" ? wallpaper.stateFolder + "/io.github.m5x.earthlive/iss.ini" : ""
    }
}
