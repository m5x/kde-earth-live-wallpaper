// SPDX-License-Identifier: MIT
// The names of the Moon and the planets in the night sky as messages of the package's translation
// domain, keyed by body id (skybodies.mjs SKY_BODY_IDS). SkyLabels.qml shows them with the
// constellations (docs/renderer.md "The Moon and the planets").
import QtQuick
import org.kde.ki18n

QtObject {
    property KI18nContext tr: KI18nContext { translationDomain: "plasma_wallpaper_io.github.m5x.earthlive" }
    readonly property var bodies: ({
        "moon": tr.i18nc("@label:sky name of the Moon", "Moon"),
        "mercury": tr.i18nc("@label:sky planet name", "Mercury"),
        "venus": tr.i18nc("@label:sky planet name", "Venus"),
        "mars": tr.i18nc("@label:sky planet name", "Mars"),
        "jupiter": tr.i18nc("@label:sky planet name", "Jupiter"),
        "saturn": tr.i18nc("@label:sky planet name", "Saturn"),
        "uranus": tr.i18nc("@label:sky planet name", "Uranus"),
        "neptune": tr.i18nc("@label:sky planet name", "Neptune")
    })
}
