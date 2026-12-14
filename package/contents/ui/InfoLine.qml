// SPDX-License-Identifier: MIT
// The info line on the wallpaper: the place, the date and time to the minute, where the Sun is
// overhead, "Live clouds" while a live cloud map is shown, "Solar eclipse in progress" while a
// solar eclipse is in progress anywhere on the Earth and "Lunar eclipse in progress" while the
// Earth's umbra touches the Moon, from its first to its last contact (shadow.mjs, evaluated for the
// shown minute in every view; infoline.mjs composes it). Laid
// out as Earth Now's HUD (#hud in web/index.html): bottom left, 32 px from the left and 28 px
// from the bottom, 13 px medium weight, white at 55 % opacity, line height 1.5; a translucent
// dark outline keeps it readable over clouds, and on a narrow (portrait) screen it wraps upwards
// instead of being clipped. Dates and numbers follow the given locale (the system locale), texts
// go through the package's translation domain. The text changes only when minuteMs (written by
// the redraw scheduler on the minute), the place or the live-cloud state changes: no timer, no
// animation, no clock read; the eclipse notices switch on the minute ticks. With another body shown
// instead of the Earth (body), it shows the date and time only, and for the Moon the lunar-eclipse
// notice. WallpaperView loads it only while the info line is switched on.
// See docs/settings.md.
import QtQuick
import org.kde.ki18n
import "astronomy.mjs" as Astronomy
import "infoline.mjs" as InfoLineText
import "shadow.mjs" as Shadow

Item {
    id: root

    // The place's name and where it comes from (WallpaperView placeName, placeSource).
    property string placeName: ""
    property string placeSource: "chosen"
    // The minute to show, ms since the Unix epoch (EarthView minuteMs); NaN shows nothing.
    property real minuteMs: NaN
    // Whether a live cloud map is shown (EarthView liveCloudsShown).
    property bool liveCloudsShown: false
    // The body shown (EarthView effectiveBody): "earth" or another body.
    property string body: "earth"
    // The locale of dates and numbers.
    property var locale: Qt.locale()

    // The composed line ("" while minuteMs is NaN).
    readonly property string text: {
        if (!isFinite(root.minuteMs))
            return "";
        const loc = root.locale;
        if (root.body !== "earth") {
            return InfoLineText.composeInfoLine({
                earthShown: false,
                shownBody: root.body,
                dateTimeText: loc.toString(new Date(root.minuteMs), Locale.ShortFormat),
                lunarEclipse: root.body === "moon" && Shadow.lunarEclipseInProgress(root.minuteMs)
            }, {
                separator: tr.i18nc("@info info line separator", "  ·  "),
                lunarEclipse: tr.i18nc("@info the Earth's shadow is on the Moon now", "Lunar eclipse in progress")
            });
        }
        const formatNumber = (value, decimals) => Number(value).toLocaleString(loc, 'f', decimals);
        const sun = Astronomy.subsolarOfDate(root.minuteMs);
        const place = root.placeSource === "fallback" ? tr.i18nc("@info default place", "Prague Castle") : root.placeName;
        return InfoLineText.composeInfoLine({
            placeName: place,
            dateTimeText: loc.toString(new Date(root.minuteMs), Locale.ShortFormat),
            sunLatText: InfoLineText.formatCoordinate(sun.lat,
                (t) => tr.i18nc("@info latitude north, %1 degrees", "%1° N", t),
                (t) => tr.i18nc("@info latitude south, %1 degrees", "%1° S", t), formatNumber),
            sunLonText: InfoLineText.formatCoordinate(sun.lon,
                (t) => tr.i18nc("@info longitude east, %1 degrees", "%1° E", t),
                (t) => tr.i18nc("@info longitude west, %1 degrees", "%1° W", t), formatNumber),
            liveClouds: root.liveCloudsShown,
            solarEclipse: Shadow.solarEclipseInProgress(root.minuteMs),
            lunarEclipse: Shadow.lunarEclipseInProgress(root.minuteMs)
        }, {
            separator: tr.i18nc("@info info line separator", "  ·  "),
            sunOverhead: (lat, lon) => tr.i18nc("@info %1 latitude, %2 longitude of the sub-solar point",
                "Sun overhead at %1, %2", lat, lon),
            liveClouds: tr.i18nc("@info the cloud map shown is the live one", "Live clouds"),
            solarEclipse: tr.i18nc("@info the Moon's shadow is on the Earth now", "Solar eclipse in progress"),
            lunarEclipse: tr.i18nc("@info the Earth's shadow is on the Moon now", "Lunar eclipse in progress")
        });
    }

    KI18nContext {
        id: tr
        translationDomain: "plasma_wallpaper_io.github.m5x.earthlive"
    }

    Text {
        id: label
        objectName: "infoLineText"

        anchors.left: parent.left
        anchors.bottom: parent.bottom
        anchors.leftMargin: 32
        anchors.bottomMargin: 28
        width: Math.max(0, parent.width - 64)

        text: root.text
        wrapMode: Text.WordWrap
        textFormat: Text.PlainText
        color: Qt.rgba(1, 1, 1, 0.55)
        style: Text.Outline
        styleColor: Qt.rgba(0, 0, 0, 0.35)
        font.pixelSize: 13
        font.weight: Font.Medium
        font.letterSpacing: 13 * 0.02
        lineHeightMode: Text.ProportionalHeight
        lineHeight: 1.5
    }
}
