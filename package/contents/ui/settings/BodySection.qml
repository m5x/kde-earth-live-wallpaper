// SPDX-License-Identifier: MIT
// The Body section of the settings page: what the wallpaper shows, the Earth (the default), the
// Moon, one of the seven planets or the Sun, as radio buttons in Earth Now's order with the Sun
// first and the Moon after the Earth (Planet in app/main.swift, https://github.com/Hensobo/earth-now, commit
// 3688d667ab5c31df7db08966ccb49c839b381006; Copyright (c) 2026 Henning Sobota, MIT License).
// Selecting a body writes only the Body entry (settingslogic.mjs selectBody): the Earth's place,
// each body's last place (BodyPlaces), the motion and every other entry stay, and the other
// sections show what applies to the body. See docs/settings.md.
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.ki18n
import ".." as Ui
import "../settingslogic.mjs" as Logic

Kirigami.FormLayout {
    id: section
    objectName: "bodySection"

    // The current configuration values (config.qml values) and the request to write entries.
    property var values: ({})
    signal writeRequested(var writes)
    // Widest a wrapping text or a row of buttons grows: caps the implicit width the form layout
    // (and the host's layouts it is twinned with) aligns to, so long texts wrap instead of
    // widening the page.
    readonly property real textWidth: Kirigami.Units.gridUnit * 20

    // Upstream's order of the bodies: the Sun first, the Moon after the Earth.
    readonly property var order: ["sun", "mercury", "venus", "earth", "moon", "mars", "jupiter", "saturn", "uranus", "neptune"]
    // The body the wallpaper shows (an unknown stored Body shows the Earth).
    readonly property string shown: Logic.shownBody(section.values)

    KI18nContext {
        id: tr
        translationDomain: "plasma_wallpaper_io.github.m5x.earthlive"
    }

    Ui.BodyNames {
        id: names
    }

    QQC2.ButtonGroup {
        id: bodyGroup
    }

    Item {
        Kirigami.FormData.isSection: true
        Kirigami.FormData.label: tr.i18nc("@title:group settings section", "Body")
    }

    Flow {
        objectName: "bodyChoices"
        Kirigami.FormData.label: tr.i18nc("@label:chooser the celestial body the wallpaper shows", "Body:")
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        spacing: Kirigami.Units.smallSpacing

        Repeater {
            model: section.order

            QQC2.RadioButton {
                required property string modelData

                objectName: "body_" + modelData
                QQC2.ButtonGroup.group: bodyGroup
                text: names.bodyName(modelData)
                checked: section.shown === modelData
                onToggled: if (checked) section.writeRequested(Logic.selectBody(modelData))
            }
        }
    }
}
