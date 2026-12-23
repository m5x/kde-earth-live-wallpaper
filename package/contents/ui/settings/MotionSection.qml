// SPDX-License-Identifier: MIT
// The Motion section of the settings page: stay above your place, orbit (with its speed and
// direction) or follow the Sun, each with a one-line explanation adapted from Earth Now's help
// texts (Motion.help(for:) in app/main.swift). The speed slider is logarithmic over 0.02 … 3
// degrees per second and labelled in minutes per orbit, as upstream's. In the Earth & Moon view,
// which places its own camera, a note says that the motion does not move it; the controls stay
// enabled (the motion applies again in the other views). In the two ISS views, whose cameras fly with the
// station, a note says the same and the radios, the speed and the direction are disabled; they keep
// showing the stored choice (settingslogic.mjs motionApplies). With another body shown (Body section)
// the radios and help texts are upstream's for a body, and a fourth motion, "As seen from the Earth"
// (fromEarth: the camera over the body's sub-Earth point with the light-time), is offered; a stored
// fromEarth acts as "Stay above your place" while the Earth is shown (config.mjs). With the Sun shown
// only "Stay above the place" and "Orbit" are offered, with the Sun's help texts; a stored motion that
// does not apply shows the one in effect, "Stay above the place". See docs/settings.md and
// docs/camera.md.
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.ki18n
import "../config.mjs" as Config
import "../settingslogic.mjs" as Logic

Kirigami.FormLayout {
    id: section
    objectName: "motionSection"

    // The current configuration values (config.qml values) and the request to write entries.
    property var values: ({})
    signal writeRequested(var writes)
    // Widest a wrapping text or a row of buttons grows: caps the implicit width the form layout
    // (and the host's layouts it is twinned with) aligns to, so long texts wrap instead of
    // widening the page.
    readonly property real textWidth: Kirigami.Units.gridUnit * 20

    readonly property var settings: Config.settingsFromValues(section.values)
    readonly property bool orbit: section.settings.motion === "orbit"
    // Whether the Earth is the body shown; another body has upstream's texts and "fromEarth".
    readonly property bool earthShown: section.settings.body === Config.DEFAULT_BODY
    // Whether the Sun is the body shown: only "fixed" and "orbit" (settingslogic.mjs motionsShown).
    readonly property bool sunShown: Logic.sunShown(section.values)
    readonly property var motions: Logic.motionsShown(section.values)
    // The Earth & Moon view places its own camera: the motion does not move it.
    readonly property bool earthMoon: section.settings.view === "earthMoon" && section.earthShown
    // So do the ISS views, where the controls cannot be used either.
    readonly property bool issView: Logic.issViewShown(section.values)
    readonly property bool motionApplies: Logic.motionApplies(section.values)
    readonly property bool east: Logic.isEastward(section.settings.orbitSpeed)
    // The speed's magnitude for a change of direction (at least the slider's lowest speed, so that
    // a still orbit starts moving in the chosen direction).
    readonly property real magnitude: Math.max(Math.abs(section.settings.orbitSpeed), Logic.SPEED_RANGE[0])

    KI18nContext {
        id: tr
        translationDomain: "plasma_wallpaper_io.github.m5x.earthlive"
    }

    QQC2.ButtonGroup {
        id: motionGroup
    }

    Item {
        Kirigami.FormData.isSection: true
        Kirigami.FormData.label: tr.i18nc("@title:group settings section", "Motion")
    }

    QQC2.Label {
        objectName: "motionOwnCameraNote"
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        visible: section.earthMoon || section.issView
        text: section.issView
            ? tr.i18nc("@info", "The ISS views place their own camera: the motion does not move it.")
            : tr.i18nc("@info", "The Earth & Moon view places its own camera: the motion does not move it.")
    }

    QQC2.RadioButton {
        objectName: "motionFixed"
        Kirigami.FormData.label: tr.i18nc("@label:chooser", "Camera:")
        enabled: section.motionApplies
        QQC2.ButtonGroup.group: motionGroup
        text: section.earthShown ? tr.i18nc("@option:radio camera motion", "Stay above your place")
            : tr.i18nc("@option:radio camera motion over another body", "Stay above the place")
        checked: section.settings.motion === "fixed"
        onToggled: if (checked) section.writeRequested({ Motion: "fixed" })
    }

    QQC2.Label {
        objectName: "motionFixedHelp"
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        font: Kirigami.Theme.smallFont
        text: section.earthShown
            ? tr.i18nc("@info", "The camera stays above your place – watch day turn into night there, live.")
            : section.sunShown ? tr.i18nc("@info", "The camera stands still in front of the Sun – its surface seethes slowly.")
            : tr.i18nc("@info camera motion over another body", "The camera stays above the chosen place – watch the sun move across its sky.")
    }

    QQC2.RadioButton {
        objectName: "motionOrbit"
        enabled: section.motionApplies
        QQC2.ButtonGroup.group: motionGroup
        text: tr.i18nc("@option:radio camera motion", "Orbit")
        checked: section.settings.motion === "orbit"
        onToggled: if (checked) section.writeRequested({ Motion: "orbit" })
    }

    QQC2.Label {
        objectName: "motionOrbitHelp"
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        font: Kirigami.Theme.smallFont
        text: section.earthShown
            ? tr.i18nc("@info", "The camera slowly circles the Earth – day and night stay true to the real time.")
            : section.sunShown ? tr.i18nc("@info", "The camera slowly circles the Sun.")
            : tr.i18nc("@info camera motion over another body", "The camera slowly circles it – day and night are exactly where they are right now.")
    }

    QQC2.RadioButton {
        objectName: "motionSun"
        visible: section.motions.indexOf("sun") >= 0
        enabled: section.motionApplies
        QQC2.ButtonGroup.group: motionGroup
        text: tr.i18nc("@option:radio camera motion", "Follow the Sun")
        checked: section.settings.motion === "sun"
        onToggled: if (checked) section.writeRequested({ Motion: "sun" })
    }

    QQC2.Label {
        objectName: "motionSunHelp"
        visible: section.motions.indexOf("sun") >= 0
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        font: Kirigami.Theme.smallFont
        text: section.earthShown
            ? tr.i18nc("@info", "The line between day and night stays in view while the Earth turns beneath it in real time.")
            : tr.i18nc("@info camera motion over another body", "The line between day and night stays in view while it turns beneath it in real time.")
    }

    QQC2.RadioButton {
        objectName: "motionFromEarth"
        visible: section.motions.indexOf("fromEarth") >= 0
        enabled: section.motionApplies
        QQC2.ButtonGroup.group: motionGroup
        text: tr.i18nc("@option:radio camera motion over another body", "As seen from the Earth")
        checked: section.settings.motion === "fromEarth"
        onToggled: if (checked) section.writeRequested({ Motion: "fromEarth" })
    }

    QQC2.Label {
        objectName: "motionFromEarthHelp"
        visible: section.motions.indexOf("fromEarth") >= 0
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        font: Kirigami.Theme.smallFont
        text: tr.i18nc("@info camera motion over another body", "Shows it exactly as it looks from the Earth right now – with its real phase.")
    }

    RowLayout {
        Kirigami.FormData.label: tr.i18nc("@label:slider orbit speed", "Speed:")
        Layout.fillWidth: true
        enabled: section.orbit && section.motionApplies

        QQC2.Slider {
            objectName: "orbitSpeedSlider"
            Layout.fillWidth: true
            from: 0
            to: 1
            value: Logic.sliderFromSpeed(section.settings.orbitSpeed)
            onMoved: section.writeRequested({ OrbitSpeed: Logic.speedFromSlider(value, section.east) })
        }
        QQC2.Label {
            text: {
                const minutes = Logic.minutesPerOrbit(section.settings.orbitSpeed);
                return isFinite(minutes)
                    ? tr.i18nc("@label slider value, %1 is a number of minutes", "%1 min per orbit",
                        Number(minutes).toLocaleString(Qt.locale(), 'f', 0))
                    : tr.i18nc("@label slider value", "standing still");
            }
        }
    }

    RowLayout {
        Kirigami.FormData.label: tr.i18nc("@label:chooser orbit direction", "Direction:")
        enabled: section.orbit && section.motionApplies

        QQC2.ButtonGroup {
            id: directionGroup
        }

        QQC2.RadioButton {
            objectName: "orbitEast"
            QQC2.ButtonGroup.group: directionGroup
            text: tr.i18nc("@option:radio orbit direction", "Eastward")
            checked: section.east
            onToggled: if (checked) section.writeRequested({ OrbitSpeed: section.magnitude })
        }

        QQC2.RadioButton {
            objectName: "orbitWest"
            QQC2.ButtonGroup.group: directionGroup
            text: tr.i18nc("@option:radio orbit direction", "Westward")
            checked: !section.east
            onToggled: if (checked) section.writeRequested({ OrbitSpeed: -section.magnitude })
        }
    }
}
