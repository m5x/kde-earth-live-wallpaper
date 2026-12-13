// SPDX-License-Identifier: MIT
// The Display section of the settings page: the info line on the wallpaper and the "maximum
// quality" switch (60 frames per second during camera motion instead of 30), each with what it
// costs. Both are off by default (docs/decisions.md "Defaults"). See docs/settings.md.
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.ki18n

Kirigami.FormLayout {
    id: section
    objectName: "displaySection"

    // The current configuration values (config.qml values) and the request to write entries.
    property var values: ({})
    signal writeRequested(var writes)
    // Widest a wrapping text or a row of buttons grows: caps the implicit width the form layout
    // (and the host's layouts it is twinned with) aligns to, so long texts wrap instead of
    // widening the page.
    readonly property real textWidth: Kirigami.Units.gridUnit * 20

    KI18nContext {
        id: tr
        translationDomain: "plasma_wallpaper_io.github.m5x.earthlive"
    }

    Item {
        Kirigami.FormData.isSection: true
        Kirigami.FormData.label: tr.i18nc("@title:group settings section", "Display")
    }

    QQC2.Switch {
        objectName: "infoLineSwitch"
        Kirigami.FormData.label: tr.i18nc("@label", "Info line:")
        text: tr.i18nc("@option:check", "Show the info line")
        checked: section.values.InfoLine === true
        onToggled: section.writeRequested({ InfoLine: checked })
    }

    QQC2.Label {
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        font: Kirigami.Theme.smallFont
        text: tr.i18nc("@info",
            "Shows your place, the date and time, where the Sun is overhead and whether the clouds are live, at the bottom left of the wallpaper. It changes once a minute, so a still camera then redraws at least once a minute.")
    }

    QQC2.Switch {
        objectName: "maximumQualitySwitch"
        Kirigami.FormData.label: tr.i18nc("@label", "Maximum quality:")
        text: tr.i18nc("@option:check", "60 frames per second during motion")
        checked: section.values.MaximumQuality === true
        onToggled: section.writeRequested({ MaximumQuality: checked })
    }

    QQC2.Label {
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        font: Kirigami.Theme.smallFont
        text: tr.i18nc("@info",
            "Up to 60 frames per second instead of 30 while the camera flies or orbits fast; uses more power. A still camera is not affected.")
    }
}
