// SPDX-License-Identifier: MIT
// The Clouds section of the settings page: live, built-in or no clouds. The notice the live cloud
// maps require, "Contains modified EUMETSAT data", their source credit and what live clouds
// contact are always shown, whichever mode is selected (CREDITS.md, docs/clouds.md). The link
// opens the browser only when clicked; the page itself makes no request. With another body shown
// (Body section) the radios are disabled, keep showing the stored choice, and a note says that
// clouds are shown on the Earth only. See docs/settings.md.
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.ki18n
import "../clouds.mjs" as Clouds
import "../settingslogic.mjs" as Logic

Kirigami.FormLayout {
    id: section
    objectName: "cloudsSection"

    // The current configuration values (config.qml values) and the request to write entries.
    property var values: ({})
    signal writeRequested(var writes)
    // Widest a wrapping text or a row of buttons grows: caps the implicit width the form layout
    // (and the host's layouts it is twinned with) aligns to, so long texts wrap instead of
    // widening the page.
    readonly property real textWidth: Kirigami.Units.gridUnit * 20

    readonly property string mode: Clouds.effectiveCloudMode(section.values.Clouds)
    // Clouds are drawn on the Earth only (settingslogic.mjs cloudsApply).
    readonly property bool apply: Logic.cloudsApply(section.values)

    KI18nContext {
        id: tr
        translationDomain: "plasma_wallpaper_io.github.m5x.earthlive"
    }

    QQC2.ButtonGroup {
        id: cloudsGroup
    }

    Item {
        Kirigami.FormData.isSection: true
        Kirigami.FormData.label: tr.i18nc("@title:group settings section", "Clouds")
    }

    QQC2.RadioButton {
        objectName: "cloudsLive"
        Kirigami.FormData.label: tr.i18nc("@label:chooser", "Clouds:")
        QQC2.ButtonGroup.group: cloudsGroup
        text: tr.i18nc("@option:radio clouds", "Live: today's clouds, updated a few times a day")
        enabled: section.apply
        checked: section.mode === "live"
        onToggled: if (checked) section.writeRequested({ Clouds: "live" })
    }

    QQC2.RadioButton {
        objectName: "cloudsBundled"
        QQC2.ButtonGroup.group: cloudsGroup
        text: tr.i18nc("@option:radio clouds", "Built-in: a fixed cloud map, no network")
        enabled: section.apply
        checked: section.mode === "bundled"
        onToggled: if (checked) section.writeRequested({ Clouds: "bundled" })
    }

    QQC2.RadioButton {
        objectName: "cloudsOff"
        QQC2.ButtonGroup.group: cloudsGroup
        text: tr.i18nc("@option:radio clouds", "Off")
        enabled: section.apply
        checked: section.mode === "off"
        onToggled: if (checked) section.writeRequested({ Clouds: "off" })
    }

    QQC2.Label {
        objectName: "cloudsEarthOnly"
        visible: !section.apply
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        text: tr.i18nc("@info", "Clouds are shown on the Earth only.")
    }

    QQC2.Label {
        objectName: "liveCloudsNetwork"
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        text: tr.i18nc("@info %1 is a host name",
            "Live clouds contact %1 a few times a day to check for a new cloud map and download it. The lock screen blocks network access, so it shows the built-in clouds.",
            "clouds.matteason.co.uk")
    }

    QQC2.Label {
        objectName: "eumetsatNotice"
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        font.bold: true
        text: tr.i18nc("@info required notice of the live cloud maps; keep it verbatim in English if in doubt",
            "Contains modified EUMETSAT data")
    }

    QQC2.Label {
        objectName: "liveCloudsCredit"
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        text: tr.i18nc("@info", "Live cloud maps: matteason/live-cloud-maps (CC0 1.0), made from EUMETSAT satellite data.")
    }

    Kirigami.UrlButton {
        objectName: "liveCloudsLink"
        text: tr.i18nc("@action:button link", "Live cloud maps on GitHub")
        url: "https://github.com/matteason/live-cloud-maps"
    }
}
