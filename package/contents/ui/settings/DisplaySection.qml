// SPDX-License-Identifier: MIT
// The Display section of the settings page: the info line on the wallpaper, the night sky (the
// stars, the Milky Way, the Moon and the planets), the auroras from NOAA's live forecast, the
// International Space Station with its path, the constellations and deep-sky objects over the night sky with the names of the Moon and the planets,
// and the "maximum quality" switch (60 frames per second during camera motion instead of 30), each
// with what it costs. The night sky, the auroras and the station's path are on by default, the others,
// the station among them, are off, so that switching the station on shows it with its path
// (docs/decisions.md "Defaults"). The auroras switch (Auroras) is shown only with the Earth (the Earth
// & Moon view included); it is hidden for every other body and keeps its stored value while hidden. So are
// the station's switch (Iss) and the switch of its path (IssPath), which can be used only while the
// station is on or an ISS view is shown (settingslogic.mjs issPathAvailable). The detail tiles' switch
// (DetailTiles, on by default) is shown only with the Earth too. Its help says whether the optional detail pack
// is installed, incomplete, of another format or cannot be read, and without one a button opens the project's
// Releases page in the browser; the page itself downloads nothing. It looks for the pack (../DetailPack.qml) when
// the section is shown, when the switch is used and when the application becomes active again. The constellations switch can be used only while the night sky is on; turning the night sky off
// keeps the constellations choice. With Jupiter or Saturn shown (Body section) a band animation
// switch lets their cloud bands flow (BandAnimation, off by default); it is hidden for every other
// body and keeps its stored value while hidden. With the Sun shown, a live-image switch
// (SunLiveImage, on by default) shows NASA's latest SDO picture of the Sun instead of the drawn disc,
// with the check interval (SunCheckInterval: every 30 minutes, every hour or every 3 hours), usable
// only while the switch is on; both are hidden for every other body and keep their stored values
// while hidden. With another body or the Sun the info line's help names that body's items. See
// docs/settings.md.
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.ki18n
import ".." as Ui
import "../settingslogic.mjs" as Logic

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

    // The detail tiles' controls are on screen: the pack is looked for whenever this becomes true.
    readonly property bool detailTilesShown: section.visible && Logic.detailTilesAvailable(section.values)
    onDetailTilesShownChanged: section.lookForDetailPack()
    Component.onCompleted: section.lookForDetailPack()

    function lookForDetailPack() {
        if (section.detailTilesShown)
            detailPack.look();
    }

    Ui.DetailPack {
        id: detailPack
        objectName: "detailPack"
    }

    // Back from another window, for example a terminal in which the pack was installed.
    Connections {
        target: Application
        function onStateChanged() {
            if (Application.state === Qt.ApplicationActive)
                section.lookForDetailPack();
        }
    }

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
        objectName: "infoLineHelp"
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        font: Kirigami.Theme.smallFont
        text: Logic.earthShown(section.values)
            ? tr.i18nc("@info",
                "Shows your place, the date and time, where the Sun is overhead and whether the clouds are live, at the bottom left of the wallpaper. It also tells when a solar or lunar eclipse is in progress and, while the ISS is switched on, when the station can next be seen from your place. It changes once a minute, so a still camera then redraws at least once a minute.")
            : Logic.sunShown(section.values) ? tr.i18nc("@info info line with the Sun shown",
                "Shows the Sun, the date and time and its distance from the Earth, at the bottom left of the wallpaper. It changes once a minute, so a still camera then redraws at least once a minute.")
            : tr.i18nc("@info info line with another body than the Earth",
                "Shows the body, the date and time, where the Sun is overhead on it and its distance from the Earth, at the bottom left of the wallpaper. It changes once a minute, so a still camera then redraws at least once a minute.")
    }

    QQC2.Switch {
        id: nightSkySwitch
        objectName: "nightSkySwitch"
        Kirigami.FormData.label: tr.i18nc("@label", "Night sky:")
        text: tr.i18nc("@option:check", "Show the stars, the Milky Way, the Moon and the planets")
        checked: Logic.nightSkyOn(section.values)
        onToggled: section.writeRequested({ NightSky: checked })
    }

    QQC2.Label {
        objectName: "nightSkyHelp"
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        font: Kirigami.Theme.smallFont
        text: tr.i18nc("@info",
            "Draws the stars, the Moon and the planets at their true places, turning with the real sky, and the Milky Way when the view is dark. The Moon shows by day too. While the view is dark, the moving stars make a still camera redraw more often; by day, so does the Moon while it is in view.")
    }

    // The auroras, only for the Earth (the wallpaper requests NOAA's aurora forecast only then).
    QQC2.Switch {
        id: aurorasSwitch
        objectName: "aurorasSwitch"
        visible: Logic.aurorasAvailable(section.values)
        Kirigami.FormData.label: tr.i18nc("@label", "Auroras:")
        text: tr.i18nc("@option:check", "Show auroras (live from NOAA)")
        checked: Logic.aurorasOn(section.values)
        onToggled: section.writeRequested({ Auroras: checked })
    }

    QQC2.Label {
        objectName: "aurorasHelp"
        visible: Logic.aurorasAvailable(section.values)
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        font: Kirigami.Theme.smallFont
        text: tr.i18nc("@info",
            "Northern and southern lights on the night side, where NOAA's 30-minute aurora forecast expects them. Loads the forecast from NOAA's Space Weather Prediction Center (services.swpc.noaa.gov) every 30 minutes while the Earth is shown: one small request, and about 0.15 MB when the forecast has changed. Without a network, on the lock screen and when the forecast is older than half an hour past its time, no auroras are shown.")
    }

    // The space station, only for the Earth (the wallpaper requests CelesTrak's orbit only then).
    QQC2.Switch {
        objectName: "issSwitch"
        visible: Logic.issAvailable(section.values)
        Kirigami.FormData.label: tr.i18nc("@label", "Space station:")
        text: tr.i18nc("@option:check", "Show the ISS (live position)")
        checked: Logic.issOn(section.values)
        onToggled: section.writeRequested({ Iss: checked })
    }

    QQC2.Switch {
        objectName: "issPathSwitch"
        visible: Logic.issAvailable(section.values)
        enabled: Logic.issPathAvailable(section.values)
        text: tr.i18nc("@option:check the path of the International Space Station", "Show its orbit")
        checked: Logic.issPathOn(section.values)
        onToggled: section.writeRequested({ IssPath: checked })
    }

    QQC2.Label {
        objectName: "issHelp"
        visible: Logic.issAvailable(section.values)
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        font: Kirigami.Theme.smallFont
        text: tr.i18nc("@info",
            "Marks where the International Space Station is right now, with its path 45 minutes back and 95 minutes ahead. Switched on, or with an ISS view chosen, it loads the orbit from CelesTrak (celestrak.org) about twice a day while the Earth is shown: one small request. With the info line on, it also tells when the station can next be seen from your place. While the station is in view, a still camera redraws more often. Without a network and on the lock screen it is not shown.")
    }

    // The detail tiles, only for the Earth. The switch can be used whatever the pack's state, and the help
    // speaks of the pack, not of the switch.
    QQC2.Switch {
        objectName: "detailTilesSwitch"
        visible: Logic.detailTilesAvailable(section.values)
        Kirigami.FormData.label: tr.i18nc("@label the full-resolution maps of the Earth in close views", "Map detail:")
        text: tr.i18nc("@option:check", "Show full-resolution maps in close views")
        checked: Logic.detailTilesOn(section.values)
        onToggled: {
            section.writeRequested({ DetailTiles: checked });
            section.lookForDetailPack();
        }
    }

    QQC2.Label {
        objectName: "detailTilesHelp"
        visible: Logic.detailTilesAvailable(section.values)
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        font: Kirigami.Theme.smallFont
        text: detailPack.state === "installed" ? tr.i18nc("@info",
                "In close views, draws the ground from NASA's full-resolution maps. The detail pack is installed. Uses about 36 MB more graphics memory per screen in close views.")
            : detailPack.state === "incomplete" ? tr.i18nc("@info %1 is the number of files found",
                "The detail pack is incomplete (%1 of 36 files). Remove it and install it again.", detailPack.present)
            : detailPack.state === "otherFormat" ? tr.i18nc("@info",
                "The installed detail pack belongs to another version of Earth Live. Install the matching one.")
            : detailPack.state === "unreadable" ? tr.i18nc("@info",
                "The folder of the detail pack cannot be read, so close views show the 8K maps that come with the wallpaper.")
            : tr.i18nc("@info no detail pack is installed",
                "In close views, draws the ground from NASA's full-resolution maps. This needs the optional detail pack (about 37 MB to download, 163 MB on disk), which is not installed. The README shows how to install and remove it.")
    }

    QQC2.Button {
        id: detailPackButton
        objectName: "detailPackButton"
        // Where the project publishes the pack; opened in the browser.
        readonly property url url: "https://github.com/m5x/kde-earth-live-wallpaper/releases"
        visible: Logic.detailTilesAvailable(section.values) && detailPack.state === "missing"
        text: tr.i18nc("@action:button opens the project's download page in the browser", "Open the Releases Page")
        onClicked: Qt.openUrlExternally(detailPackButton.url)
    }

    // A single "&" before a space: the Plasma style (Kirigami MnemonicData) shows it as a plain "&"
    // ("One & Two"), while an escaped "&&" would show doubled there.
    QQC2.Switch {
        id: skyLabelsSwitch
        objectName: "skyLabelsSwitch"
        Kirigami.FormData.label: tr.i18nc("@label", "Constellations:")
        text: tr.i18nc("@option:check", "Show constellations & deep-sky objects")
        checked: Logic.skyLabelsOn(section.values)
        enabled: Logic.skyLabelsAvailable(section.values)
        onToggled: section.writeRequested({ SkyLabels: checked })
    }

    QQC2.Label {
        objectName: "skyLabelsHelp"
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        font: Kirigami.Theme.smallFont
        text: tr.i18nc("@info",
            "Draws the constellation figures with their names and marks nebulae, star clusters and galaxies, and names the Moon and the planets. Available while the night sky is on.")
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

    QQC2.Switch {
        objectName: "bandAnimationSwitch"
        visible: Logic.bandAnimationAvailable(section.values)
        Kirigami.FormData.label: tr.i18nc("@label the cloud bands of Jupiter and Saturn", "Bands:")
        text: tr.i18nc("@option:check", "Let the cloud bands flow")
        checked: Logic.bandAnimationOn(section.values)
        onToggled: section.writeRequested({ BandAnimation: checked })
    }

    QQC2.Label {
        objectName: "bandAnimationHelp"
        visible: Logic.bandAnimationAvailable(section.values)
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        font: Kirigami.Theme.smallFont
        text: tr.i18nc("@info",
            "The cloud bands flow slowly and Jupiter's Great Red Spot turns. The wallpaper then redraws whenever the bands have moved by one pixel, which uses more power.")
    }

    QQC2.Switch {
        id: sunLiveImageSwitch
        objectName: "sunLiveImageSwitch"
        visible: Logic.sunLiveImageAvailable(section.values)
        Kirigami.FormData.label: tr.i18nc("@label", "Live image:")
        text: tr.i18nc("@option:check", "Show NASA's latest picture of the Sun")
        checked: Logic.sunLiveImageOn(section.values)
        onToggled: section.writeRequested({ SunLiveImage: checked })
    }

    // The check interval: 30, 60 or 180 minutes (sunimage.mjs CHECK_INTERVALS_MIN); a stored value
    // outside them shows (and acts as) every 30 minutes and is kept until another is chosen.
    QQC2.ComboBox {
        id: sunCheckIntervalCombo
        objectName: "sunCheckIntervalCombo"
        visible: Logic.sunLiveImageAvailable(section.values)
        enabled: Logic.sunLiveImageOn(section.values)
        Kirigami.FormData.label: tr.i18nc("@label", "Check for a new picture:")
        // As wide as the longest choice, so that no translation is cut off.
        implicitContentWidthPolicy: QQC2.ComboBox.WidestText
        readonly property var minutes: [30, 60, 180]
        model: [
            tr.i18nc("@item:inlistbox check interval", "Every 30 minutes"),
            tr.i18nc("@item:inlistbox check interval", "Every hour"),
            tr.i18nc("@item:inlistbox check interval", "Every 3 hours")
        ]
        currentIndex: sunCheckIntervalCombo.minutes.indexOf(Logic.sunCheckIntervalOf(section.values))
        onActivated: index => section.writeRequested(Logic.selectSunCheckInterval(sunCheckIntervalCombo.minutes[index]))
    }

    QQC2.Label {
        objectName: "sunLiveImageHelp"
        visible: Logic.sunLiveImageAvailable(section.values)
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        font: Kirigami.Theme.smallFont
        text: tr.i18nc("@info",
            "While the Sun is shown, loads the newest picture from NASA's Solar Dynamics Observatory (sdo.gsfc.nasa.gov). Each check is one small request, and a picture of about 0.2 MB is downloaded only when it has changed. Without a network and on the lock screen, the drawn Sun is shown.")
    }
}
