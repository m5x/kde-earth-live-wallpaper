// SPDX-License-Identifier: MIT
// The View section of the settings page: the eight built-in views, the Side View's Earth
// position, and the fine-tuning sliders (zoom, pitch, heading, rotation, field of view,
// horizontal and vertical framing) with a reset to the selected view. The sliders show the camera
// the wallpaper uses (config.mjs settingsFromValues); moving one fine-tunes the view
// (settingslogic.mjs fineTune: the first move copies the view's values). The two ISS views (ISS Chase and
// Above the ISS, each with a help text that says how often it redraws) and the Earth & Moon view place
// their own cameras: there the sliders and the reset are disabled and the note says why
// (settingslogic.mjs fineTuningApplies). With another body shown (Body section) the built-in views apply
// to it: Whole Earth reads "Whole Globe", the Side View's row "Globe position:", the three views with
// their own cameras are hidden (settingslogic.mjs viewsShown), and a stored one shows as Whole Globe,
// which the wallpaper shows then (config.mjs viewId).
// Ranges, the logarithmic zoom slider and the labels follow Earth Now's viewSection and
// cameraSection (app/main.swift). See docs/settings.md.
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.ki18n
import "../config.mjs" as Config
import "../settingslogic.mjs" as Logic

Kirigami.FormLayout {
    id: section
    objectName: "viewSection"

    // The current configuration values (config.qml values) and the request to write entries.
    property var values: ({})
    signal writeRequested(var writes)
    // Widest a wrapping text or a row of buttons grows: caps the implicit width the form layout
    // (and the host's layouts it is twinned with) aligns to, so long texts wrap instead of
    // widening the page.
    readonly property real textWidth: Kirigami.Units.gridUnit * 20
    // Width of the sliders' value labels, so that the sliders line up.
    readonly property real valueWidth: Kirigami.Units.gridUnit * 3

    readonly property var settings: Config.settingsFromValues(section.values)
    readonly property var camera: section.settings.camera
    // Whether the Earth is the body shown; another body shows the built-in views of a globe.
    readonly property bool earthShown: section.settings.body === Config.DEFAULT_BODY
    // The views the body offers. The ISS views and the Earth & Moon view place their own cameras:
    // fine-tuning does not apply to them. With another body a stored one acts as Whole Earth.
    readonly property var views: Logic.viewsShown(section.values)
    readonly property bool issView: Logic.issViewShown(section.values)
    readonly property bool fineTuningApplies: Logic.fineTuningApplies(section.values)

    function offers(view) {
        return section.views.indexOf(view) >= 0;
    }

    function number(value, decimals) {
        return Number(value).toLocaleString(Qt.locale(), 'f', decimals);
    }

    function degrees(value) {
        return tr.i18nc("@label slider value in degrees, %1 is a number", "%1°", section.number(value, 0));
    }

    KI18nContext {
        id: tr
        translationDomain: "plasma_wallpaper_io.github.m5x.earthlive"
    }

    QQC2.ButtonGroup {
        id: viewGroup
    }

    Item {
        Kirigami.FormData.isSection: true
        Kirigami.FormData.label: tr.i18nc("@title:group settings section", "View")
    }

    QQC2.RadioButton {
        objectName: "viewWholeEarth"
        Kirigami.FormData.label: tr.i18nc("@label:chooser", "View:")
        QQC2.ButtonGroup.group: viewGroup
        text: section.earthShown ? tr.i18nc("@option:radio built-in view", "Whole Earth")
            : tr.i18nc("@option:radio built-in view of another body than the Earth", "Whole Globe")
        checked: section.settings.viewId === "wholeEarth"
        onToggled: if (checked) section.writeRequested(Logic.selectView(section.values, "wholeEarth"))
    }

    QQC2.RadioButton {
        objectName: "viewCloseUp"
        QQC2.ButtonGroup.group: viewGroup
        text: tr.i18nc("@option:radio built-in view", "Close-up")
        checked: section.settings.view === "closeUp"
        onToggled: if (checked) section.writeRequested(Logic.selectView(section.values, "closeUp"))
    }

    QQC2.RadioButton {
        objectName: "viewHorizon"
        QQC2.ButtonGroup.group: viewGroup
        text: tr.i18nc("@option:radio built-in view", "Horizon")
        checked: section.settings.view === "horizon"
        onToggled: if (checked) section.writeRequested(Logic.selectView(section.values, "horizon"))
    }

    QQC2.RadioButton {
        objectName: "viewSideView"
        QQC2.ButtonGroup.group: viewGroup
        text: tr.i18nc("@option:radio built-in view", "Side View")
        checked: section.settings.view === "sideView"
        onToggled: if (checked) section.writeRequested(Logic.selectView(section.values, "sideView"))
    }

    QQC2.RadioButton {
        objectName: "viewFarOut"
        QQC2.ButtonGroup.group: viewGroup
        text: tr.i18nc("@option:radio built-in view", "Far Out")
        checked: section.settings.view === "farOut"
        onToggled: if (checked) section.writeRequested(Logic.selectView(section.values, "farOut"))
    }

    QQC2.RadioButton {
        objectName: "viewIssChase"
        visible: section.offers("issChase")
        QQC2.ButtonGroup.group: viewGroup
        text: tr.i18nc("@option:radio built-in view", "ISS Chase")
        checked: section.issView && section.settings.view === "issChase"
        onToggled: if (checked) section.writeRequested(Logic.selectView(section.values, "issChase"))
    }

    QQC2.Label {
        objectName: "viewIssChaseHelp"
        visible: section.offers("issChase")
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        font: Kirigami.Theme.smallFont
        text: tr.i18nc("@info",
            "The camera flies behind the space station along its real orbit, the horizon ahead. The station is shown enlarged. The ground moves all the time, so this view redraws up to about 11 times a second on a landscape and 18 times on a portrait 4K screen. Without a network and on the lock screen the station flies a typical orbit, not its live position.")
    }

    QQC2.RadioButton {
        objectName: "viewIssAbove"
        visible: section.offers("issAbove")
        QQC2.ButtonGroup.group: viewGroup
        text: tr.i18nc("@option:radio built-in view", "Above the ISS")
        checked: section.issView && section.settings.view === "issAbove"
        onToggled: if (checked) section.writeRequested(Logic.selectView(section.values, "issAbove"))
    }

    QQC2.Label {
        objectName: "viewIssAboveHelp"
        visible: section.offers("issAbove")
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        font: Kirigami.Theme.smallFont
        text: tr.i18nc("@info",
            "The camera floats high above the space station and follows it around the Earth. The station is shown enlarged. This view redraws about 7 times a second on a 4K screen. Without a network and on the lock screen the station flies a typical orbit, not its live position.")
    }

    QQC2.RadioButton {
        objectName: "viewEarthMoon"
        visible: section.offers("earthMoon")
        QQC2.ButtonGroup.group: viewGroup
        // The "&" is shown as is: KDE's desktop style (Kirigami MnemonicData) takes "&" only before
        // a letter or "&" as a mnemonic marker, so "&&" would show two ampersands.
        text: tr.i18nc("@option:radio built-in view", "Earth & Moon")
        checked: section.settings.viewId === "earthMoon"
        onToggled: if (checked) section.writeRequested(Logic.selectView(section.values, "earthMoon"))
    }

    RowLayout {
        objectName: "sidePositionRow"
        Kirigami.FormData.label: section.earthShown
            ? tr.i18nc("@label:chooser where the globe is in the Side View", "Earth position:")
            : tr.i18nc("@label:chooser where another body's globe is in the Side View", "Globe position:")
        visible: section.settings.view === "sideView"

        QQC2.ButtonGroup {
            id: sideGroup
        }

        QQC2.RadioButton {
            objectName: "earthLeft"
            QQC2.ButtonGroup.group: sideGroup
            text: tr.i18nc("@option:radio Earth position", "Left")
            checked: section.values.SideViewLeft === true
            onToggled: if (checked) section.writeRequested(Logic.selectView(section.values, "sideView", true))
        }

        QQC2.RadioButton {
            objectName: "earthRight"
            QQC2.ButtonGroup.group: sideGroup
            text: tr.i18nc("@option:radio Earth position", "Right")
            checked: section.values.SideViewLeft !== true
            onToggled: if (checked) section.writeRequested(Logic.selectView(section.values, "sideView", false))
        }
    }

    Item {
        Kirigami.FormData.isSection: true
        Kirigami.FormData.label: tr.i18nc("@title:group camera fine-tuning controls", "Fine-tuning")
    }

    QQC2.Label {
        objectName: "fineTunedNote"
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        text: section.issView
            ? tr.i18nc("@info", "The ISS views place their own camera; fine-tuning does not apply to them.")
            : !section.fineTuningApplies
            ? tr.i18nc("@info", "The Earth & Moon view places its own camera; fine-tuning does not apply to it.")
            : section.settings.fineTuned
            ? tr.i18nc("@info", "Fine-tuned: the camera uses the values below instead of the view's own.")
            : tr.i18nc("@info", "Moving a slider fine-tunes the selected view.")
    }

    RowLayout {
        Kirigami.FormData.label: tr.i18nc("@label:slider", "Zoom:")
        Layout.fillWidth: true

        QQC2.Slider {
            objectName: "zoomSlider"
            Layout.fillWidth: true
            enabled: section.fineTuningApplies
            from: 0
            to: 1
            value: Logic.sliderFromZoom(section.camera.zoom)
            onMoved: section.writeRequested(Logic.fineTune(section.values, "zoom", Logic.zoomFromSlider(value)))
        }
        QQC2.Label {
            Layout.minimumWidth: section.valueWidth
            horizontalAlignment: Text.AlignRight
            text: tr.i18nc("@label slider value, zoom factor, %1 is a number", "%1×", section.number(section.camera.zoom, 2))
        }
    }

    RowLayout {
        Kirigami.FormData.label: tr.i18nc("@label:slider camera tilt towards the horizon", "Pitch:")
        Layout.fillWidth: true

        QQC2.Slider {
            objectName: "pitchSlider"
            Layout.fillWidth: true
            enabled: section.fineTuningApplies
            from: Config.RANGES.pitch[0]
            to: Config.RANGES.pitch[1]
            value: section.camera.pitch
            onMoved: section.writeRequested(Logic.fineTune(section.values, "pitch", value))
        }
        QQC2.Label {
            Layout.minimumWidth: section.valueWidth
            horizontalAlignment: Text.AlignRight
            text: section.degrees(section.camera.pitch)
        }
    }

    RowLayout {
        Kirigami.FormData.label: tr.i18nc("@label:slider compass direction of the camera", "Heading:")
        Layout.fillWidth: true

        QQC2.Slider {
            objectName: "headingSlider"
            Layout.fillWidth: true
            enabled: section.fineTuningApplies
            from: Config.RANGES.heading[0]
            to: Config.RANGES.heading[1]
            value: section.camera.heading
            onMoved: section.writeRequested(Logic.fineTune(section.values, "heading", value))
        }
        QQC2.Label {
            Layout.minimumWidth: section.valueWidth
            horizontalAlignment: Text.AlignRight
            text: section.degrees(section.camera.heading)
        }
    }

    RowLayout {
        Kirigami.FormData.label: tr.i18nc("@label:slider rotation of the picture", "Rotation:")
        Layout.fillWidth: true

        QQC2.Slider {
            objectName: "tiltSlider"
            Layout.fillWidth: true
            enabled: section.fineTuningApplies
            from: Config.RANGES.tilt[0]
            to: Config.RANGES.tilt[1]
            value: section.camera.tilt
            onMoved: section.writeRequested(Logic.fineTune(section.values, "tilt", value))
        }
        QQC2.Label {
            Layout.minimumWidth: section.valueWidth
            horizontalAlignment: Text.AlignRight
            text: section.degrees(section.camera.tilt)
        }
    }

    RowLayout {
        Kirigami.FormData.label: tr.i18nc("@label:slider", "Field of view:")
        Layout.fillWidth: true

        QQC2.Slider {
            objectName: "fovSlider"
            Layout.fillWidth: true
            enabled: section.fineTuningApplies
            from: Config.RANGES.fov[0]
            to: Config.RANGES.fov[1]
            value: section.camera.fov
            onMoved: section.writeRequested(Logic.fineTune(section.values, "fov", value))
        }
        QQC2.Label {
            Layout.minimumWidth: section.valueWidth
            horizontalAlignment: Text.AlignRight
            text: section.degrees(section.camera.fov)
        }
    }

    RowLayout {
        Kirigami.FormData.label: tr.i18nc("@label:slider horizontal framing of the globe", "Horizontal:")
        Layout.fillWidth: true

        QQC2.Slider {
            objectName: "shiftXSlider"
            Layout.fillWidth: true
            enabled: section.fineTuningApplies
            from: Config.RANGES.shiftX[0]
            to: Config.RANGES.shiftX[1]
            value: section.camera.shiftX
            onMoved: section.writeRequested(Logic.fineTune(section.values, "shiftX", value))
        }
        QQC2.Label {
            Layout.minimumWidth: section.valueWidth
            horizontalAlignment: Text.AlignRight
            text: section.number(section.camera.shiftX, 2)
        }
    }

    RowLayout {
        Kirigami.FormData.label: tr.i18nc("@label:slider vertical framing of the globe", "Vertical:")
        Layout.fillWidth: true

        QQC2.Slider {
            objectName: "shiftYSlider"
            Layout.fillWidth: true
            enabled: section.fineTuningApplies
            from: Config.RANGES.shiftY[0]
            to: Config.RANGES.shiftY[1]
            value: section.camera.shiftY
            onMoved: section.writeRequested(Logic.fineTune(section.values, "shiftY", value))
        }
        QQC2.Label {
            Layout.minimumWidth: section.valueWidth
            horizontalAlignment: Text.AlignRight
            text: section.number(section.camera.shiftY, 2)
        }
    }

    QQC2.Button {
        objectName: "resetToView"
        text: tr.i18nc("@action:button", "Reset to View")
        icon.name: "edit-reset"
        enabled: section.settings.fineTuned && section.fineTuningApplies
        onClicked: section.writeRequested(Logic.resetToView())
    }
}
