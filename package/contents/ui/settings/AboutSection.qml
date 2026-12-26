// SPDX-License-Identifier: MIT
// The About section of the settings page: Earth Live as a port of Earth Now, the credits of the
// imagery, the sky data, the city list, the Moon and planet maps, NASA's live image of the Sun,
// NOAA's aurora forecast and the space station's orbit and model, the "not affiliated" statement, the licence and where the full credits are
// (all as in CREDITS.md), and an advanced switch for the frame-counter log (docs/pacing.md "Frame
// counter"). Links open the browser only when clicked. See docs/settings.md.
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.ki18n

Kirigami.FormLayout {
    id: section
    objectName: "aboutSection"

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
        Kirigami.FormData.label: tr.i18nc("@title:group settings section", "About")
    }

    QQC2.Label {
        objectName: "earthNowCredit"
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        text: tr.i18nc("@info", "Earth Live is a port of Earth Now by Henning Sobota, released under the MIT licence.")
    }

    Kirigami.UrlButton {
        objectName: "earthNowLink"
        text: tr.i18nc("@action:button link", "Earth Now on GitHub")
        url: "https://github.com/Hensobo/earth-now"
    }

    QQC2.Label {
        objectName: "imageryCredit"
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        text: tr.i18nc("@info",
            "Earth imagery: NASA Earth Observatory (Blue Marble: Next Generation, Reto Stöckli) and NASA Earth Observatory / Suomi NPP VIIRS (Black Marble 2016). Water: MODIS/Terra Land Water Mask (MOD44W), 2004, NASA LP DAAC, through NASA's Global Imagery Browse Services (GIBS), modified. Relief and built-in cloud maps: three.js example textures (MIT).")
    }

    QQC2.Label {
        objectName: "skyCredit"
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        text: tr.i18nc("@info",
            "Stars: Yale Bright Star Catalogue. Milky Way: NASA/Goddard Space Flight Center Scientific Visualization Studio (Deep Star Maps 2020), Gaia DR2: ESA/Gaia/DPAC, via Earth Now. Constellations and deep-sky objects: d3-celestial (BSD 3-Clause).")
    }

    QQC2.Label {
        objectName: "citiesCredit"
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        text: tr.i18nc("@info", "City list: contains data from GeoNames (geonames.org), licensed under CC BY 4.0, modified.")
    }

    QQC2.Label {
        objectName: "moonCredit"
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        text: tr.i18nc("@info", "Moon and planet maps: Solar System Scope (solarsystemscope.com), licensed under CC BY 4.0, modified.")
    }

    QQC2.Label {
        objectName: "sdoCredit"
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        text: tr.i18nc("@info", "Sun: Courtesy of NASA/SDO and the AIA, EVE, and HMI science teams.")
    }

    QQC2.Label {
        objectName: "auroraCredit"
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        text: tr.i18nc("@info", "Aurora forecast: NOAA SWPC (NOAA Space Weather Prediction Center), public domain.")
    }

    QQC2.Label {
        objectName: "issCredit"
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        text: tr.i18nc("@info", "ISS orbit: CelesTrak (T. S. Kelso). ISS model: NASA, reduced.")
    }

    QQC2.Label {
        objectName: "notAffiliated"
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        text: tr.i18nc("@info",
            "Earth Live is an independent open-source project. It is not affiliated with, endorsed or sponsored by NASA, EUMETSAT, NOAA, CelesTrak, Solar System Scope, GeoNames, KDE or the Earth Now project. NASA imagery is used under NASA's media usage guidelines; its use does not imply endorsement.")
    }

    QQC2.Label {
        objectName: "licence"
        Layout.fillWidth: true
        Layout.maximumWidth: section.textWidth
        wrapMode: Text.WordWrap
        text: tr.i18nc("@info", "Earth Live is free software under the MIT licence. The full credits and licences are in CREDITS.md, in the repository and in the release tarball.")
    }

    Kirigami.UrlButton {
        objectName: "creditsLink"
        text: tr.i18nc("@action:button link", "Full credits")
        url: "https://github.com/m5x/kde-earth-live-wallpaper/blob/main/CREDITS.md"
    }

    Item {
        Kirigami.FormData.isSection: true
        Kirigami.FormData.label: tr.i18nc("@title:group", "Advanced")
    }

    QQC2.Switch {
        objectName: "frameCounterSwitch"
        Kirigami.FormData.label: tr.i18nc("@label", "Frame counter:")
        text: tr.i18nc("@option:check", "Log frames per minute to the system journal (for measuring the cost)")
        checked: section.values.DebugFrameCounter === true
        onToggled: section.writeRequested({ DebugFrameCounter: checked })
    }
}
