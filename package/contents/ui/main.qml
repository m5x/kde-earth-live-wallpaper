// SPDX-License-Identifier: MIT
// Plasma wallpaper entry point: a thin wrapper around the pure Qt Quick view.
import QtQuick
import org.kde.plasma.plasmoid

WallpaperItem {
    EarthView {
        anchors.fill: parent
    }
}
