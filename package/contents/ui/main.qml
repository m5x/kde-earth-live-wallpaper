// SPDX-License-Identifier: MIT
// Plasma wallpaper entry point: a thin wrapper that hands the wallpaper's configuration
// (contents/config/main.xml, group General) to the pure Qt Quick WallpaperView, which reads
// every entry (view, fine-tuning, place, orbit speed, motion, clouds, debug frame counter), and names the file in
// the user's state directory where the view keeps the orbit of the ISS (docs/iss-data.md "The record"). The desktop
// and the lock screen load this file, so they share that one. On the desktop it also tells the view which area
// Plasma's panels leave free, for the info line.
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

    // The desktop's containment, which is the wallpaper's parent; null on the lock screen, which has none.
    readonly property ContainmentItem containment: wallpaper.parent as ContainmentItem

    WallpaperView {
        anchors.fill: parent
        configuration: wallpaper.configMap
        // The screen less its panels, in logical pixels. Plasma notifies the rectangle when a panel or the screen
        // changes, except when a panel's "floating" setting does: then it notifies only the region, which is read
        // here for that signal alone.
        // While the containment is on no screen (-1, for example an activity that is not shown) the rectangle is a
        // guess that no signal corrects, so `screen` is read here: the binding runs again when it gets one. Until
        // then, and on the lock screen, the area is empty: unknown.
        freeArea: {
            const desktop = wallpaper.containment;
            if (!desktop || desktop.screen < 0)
                return Qt.rect(0, 0, 0, 0);
            void desktop.availableScreenRegion;
            return desktop.availableScreenRect;
        }
        issStoreFile: wallpaper.stateFolder !== "" ? wallpaper.stateFolder + "/io.github.m5x.earthlive/iss.ini" : ""
    }
}
