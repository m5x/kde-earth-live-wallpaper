// SPDX-License-Identifier: MIT
// The names of the bodies the wallpaper can show and of the named places on the bodies other than
// the Earth, as messages of the package's translation domain: bodyName(id) by body id (config.mjs
// CONFIG_BODIES) and placeName(placeId) by place id (bodylook.mjs BODY_PLACES). The English names
// are Earth Now's (https://github.com/Hensobo/earth-now, commit
// 3688d667ab5c31df7db08966ccb49c839b381006, app/main.swift Planet: titles and places; Copyright (c)
// 2026 Henning Sobota, MIT License). The settings page (Body and Place sections) and the info line
// show them; no other file spells these messages (docs/settings.md "Languages").
import QtQuick
import org.kde.ki18n

QtObject {
    property KI18nContext tr: KI18nContext { translationDomain: "plasma_wallpaper_io.github.m5x.earthlive" }

    readonly property var bodies: ({
        "earth": tr.i18nc("@item celestial body", "Earth"),
        "moon": tr.i18nc("@item celestial body", "Moon"),
        "mercury": tr.i18nc("@item celestial body", "Mercury"),
        "venus": tr.i18nc("@item celestial body", "Venus"),
        "mars": tr.i18nc("@item celestial body", "Mars"),
        "jupiter": tr.i18nc("@item celestial body", "Jupiter"),
        "saturn": tr.i18nc("@item celestial body", "Saturn"),
        "uranus": tr.i18nc("@item celestial body", "Uranus"),
        "neptune": tr.i18nc("@item celestial body", "Neptune"),
        "sun": tr.i18nc("@item celestial body", "Sun")
    })

    readonly property var places: ({
        "nearSide": tr.i18nc("@action:button named place on another body", "Near Side"),
        "apollo11": tr.i18nc("@action:button named place on another body", "Apollo 11"),
        "tycho": tr.i18nc("@action:button named place on another body", "Tycho"),
        "mareImbrium": tr.i18nc("@action:button named place on another body", "Mare Imbrium"),
        "farSide": tr.i18nc("@action:button named place on another body", "Far Side"),
        "southPole": tr.i18nc("@action:button named place on another body", "South Pole"),
        "equator": tr.i18nc("@action:button named place on another body", "Equator"),
        "calorisBasin": tr.i18nc("@action:button named place on another body", "Caloris Basin"),
        "northPole": tr.i18nc("@action:button named place on another body", "North Pole"),
        "vallesMarineris": tr.i18nc("@action:button named place on another body", "Valles Marineris"),
        "olympusMons": tr.i18nc("@action:button named place on another body", "Olympus Mons"),
        "jezeroCrater": tr.i18nc("@action:button named place on another body", "Jezero Crater"),
        "galeCrater": tr.i18nc("@action:button named place on another body", "Gale Crater"),
        "greatRedSpot": tr.i18nc("@action:button named place on another body", "Great Red Spot"),
        "ringView": tr.i18nc("@action:button named place on another body", "Ring View")
    })

    // The translated name of the body id; the id itself for an unknown id.
    function bodyName(id) {
        const name = bodies[id];
        return typeof name === "string" ? name : String(id);
    }

    // The translated name of the place id on another body; the id itself for an unknown id.
    function placeName(placeId) {
        const name = places[placeId];
        return typeof name === "string" ? name : String(placeId);
    }
}
