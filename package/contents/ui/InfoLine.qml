// SPDX-License-Identifier: MIT
// The info line on the wallpaper: the place, the date and time to the minute, where the Sun is
// overhead, "Live clouds" while a live cloud map is shown, when the ISS can next be seen from the place
// ("ISS visible from Prague: in 5 min, up to 66° high"; issPass) or, in an ISS view that flies the
// fallback orbit, "ISS: not the live position" (issNotLive), "Solar eclipse in progress" while a
// solar eclipse is in progress anywhere on the Earth and "Lunar eclipse in progress" while the
// Earth's umbra touches the Moon, from its first to its last contact (shadow.mjs, evaluated for the
// shown minute in every view; infoline.mjs composes it). Laid
// out as Earth Now's HUD (#hud in web/index.html): bottom left, 32 px from the left and 28 px
// from the bottom of the area its loader gives it (WallpaperView infoLineArea: the screen less Plasma's
// panels), 13 px medium weight, white at 55 % opacity, line height 1.5; a translucent
// dark outline keeps it readable over clouds, and on a narrow (portrait) screen it wraps upwards
// instead of being clipped. Dates and numbers follow the given locale (the system locale), texts
// go through the package's translation domain. The text changes only when minuteMs (written by
// the redraw scheduler on the minute), the place, the live-cloud, the live-image or the ISS state changes: no
// timer, no animation, no clock read; the eclipse notices switch on the minute ticks. With another
// body shown instead of the Earth (body), it shows the body's name, the date and time, where the Sun is
// overhead on the body and its distance from the Earth (bodylook.mjs bodyStateForMotion for the
// shown minute: with the light-time in "fromEarth"), in "fromEarth" while the body stands almost
// exactly between the Earth and the Sun (less than 6 % of its disc lit, bodylook.mjs litFromEarth)
// upstream's note "almost exactly between the Earth and the Sun – we see its night side (… % lit)",
// switching on the minute ticks like the eclipse notices, and for the Moon the lunar-eclipse notice; with
// the Sun shown, its name, the date and time and its distance from the Earth (astronomy.mjs
// earthSunDistanceAu for the shown minute); while NASA's live image of the Sun is shown, the name is
// "Sun (live image: NASA SDO)" (upstream's), changing with sunLiveImageShown.
// WallpaperView loads it only while the info line is switched on.
// See docs/settings.md.
import QtQuick
import org.kde.ki18n
import "astronomy.mjs" as Astronomy
import "bodylook.mjs" as BodyLook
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
    // The next visible pass of the ISS over the place (EarthView issPass: { startMs, endMs, maxElevation }, or
    // null), and whether an ISS view is shown that does not fly the live orbit.
    property var issPass: null
    property bool issNotLive: false
    // Whether NASA's live image of the Sun is shown (EarthView sunLiveImageShown).
    property bool sunLiveImageShown: false
    // The body shown (EarthView effectiveBody): "earth", another body or "sun".
    property string body: "earth"
    // The effective motion of the picture (EarthView effectiveMotion): in "fromEarth" another body's
    // state is taken with the light-time.
    property string motion: "fixed"
    // The locale of dates and numbers.
    property var locale: Qt.locale()

    // The composed line ("" while minuteMs is NaN).
    readonly property string text: {
        if (!isFinite(root.minuteMs))
            return "";
        const loc = root.locale;
        const formatNumber = (value, decimals) => Number(value).toLocaleString(loc, 'f', decimals);
        const latText = (value) => InfoLineText.formatCoordinate(value,
            (t) => tr.i18nc("@info latitude north, %1 degrees", "%1° N", t),
            (t) => tr.i18nc("@info latitude south, %1 degrees", "%1° S", t), formatNumber);
        const lonText = (value) => InfoLineText.formatCoordinate(value,
            (t) => tr.i18nc("@info longitude east, %1 degrees", "%1° E", t),
            (t) => tr.i18nc("@info longitude west, %1 degrees", "%1° W", t), formatNumber);
        const sunOverhead = (lat, lon) => tr.i18nc("@info %1 latitude, %2 longitude of the sub-solar point",
            "Sun overhead at %1, %2", lat, lon);
        const separator = tr.i18nc("@info info line separator", "  ·  ");
        const distanceAu = (t) => tr.i18nc("@info distance of the shown body, %1 a number", "%1 AU from the Earth", t);
        const distanceKm = (t) => tr.i18nc("@info distance of the shown body, %1 a number", "%1 km from the Earth", t);
        if (root.body === "sun") {
            const sunDistance = InfoLineText.distanceParts(Astronomy.earthSunDistanceAu(root.minuteMs), Astronomy.AU_KM);
            return InfoLineText.composeInfoLine({
                body: {
                    id: "sun",
                    name: names.bodyName("sun"),
                    distanceUnit: sunDistance.unit,
                    distanceText: formatNumber(sunDistance.value, sunDistance.unit === "km" ? 0 : 2)
                },
                dateTimeText: loc.toString(new Date(root.minuteMs), Locale.ShortFormat),
                sunLiveImage: root.sunLiveImageShown
            }, {
                separator: separator,
                sunOverhead: sunOverhead,
                distanceAu: distanceAu,
                distanceKm: distanceKm,
                sunLiveImage: tr.i18nc("@info name of the shown body while NASA's live image of the Sun is shown",
                    "Sun (live image: NASA SDO)")
            });
        }
        if (root.body !== "earth") {
            const state = BodyLook.bodyStateForMotion(root.body, root.motion, root.minuteMs);
            const distance = InfoLineText.distanceParts(state.earthDistance, Astronomy.AU_KM);
            const lit = BodyLook.litFromEarth(root.body, root.motion, state);
            return InfoLineText.composeInfoLine({
                body: {
                    id: root.body,
                    name: names.bodyName(root.body),
                    distanceUnit: distance.unit,
                    distanceText: formatNumber(distance.value, distance.unit === "km" ? 0 : 2),
                    nightSideLitText: BodyLook.seesNightSide(lit) ? formatNumber(lit * 100, 1) : ""
                },
                dateTimeText: loc.toString(new Date(root.minuteMs), Locale.ShortFormat),
                sunLatText: latText(state.sun.lat),
                sunLonText: lonText(state.sun.lon),
                lunarEclipse: root.body === "moon" && Shadow.lunarEclipseInProgress(root.minuteMs)
            }, {
                separator: separator,
                sunOverhead: sunOverhead,
                distanceAu: distanceAu,
                distanceKm: distanceKm,
                nightSide: (t) => tr.i18nc("@info the shown body stands almost exactly between the Earth and the Sun, %1 the lit percentage of its disc",
                    "almost exactly between the Earth and the Sun – we see its night side (%1 % lit)", t),
                lunarEclipse: tr.i18nc("@info the Earth's shadow is on the Moon now", "Lunar eclipse in progress")
            });
        }
        const sun = Astronomy.subsolarOfDate(root.minuteMs);
        const shortTime = (ms) => loc.toString(new Date(ms), loc.timeFormat(Locale.ShortFormat));
        const place = root.placeSource === "fallback" ? tr.i18nc("@info default place", "Prague Castle") : root.placeName;
        return InfoLineText.composeInfoLine({
            placeName: place,
            dateTimeText: loc.toString(new Date(root.minuteMs), Locale.ShortFormat),
            sunLatText: latText(sun.lat),
            sunLonText: lonText(sun.lon),
            liveClouds: root.liveCloudsShown,
            minuteMs: root.minuteMs,
            issPass: root.issPass,
            issNotLive: root.issNotLive,
            solarEclipse: Shadow.solarEclipseInProgress(root.minuteMs),
            lunarEclipse: Shadow.lunarEclipseInProgress(root.minuteMs)
        }, {
            separator: separator,
            sunOverhead: sunOverhead,
            liveClouds: tr.i18nc("@info the cloud map shown is the live one", "Live clouds"),
            issVisible: (name, when, degrees) => tr.i18nc("@info next visible pass of the ISS: %1 the place, %2 when, %3 whole degrees",
                "ISS visible from %1: %2, up to %3° high", name, when, formatNumber(degrees, 0)),
            issVisibleUnnamed: (when, degrees) => tr.i18nc("@info the same for a place without a name: %1 when, %2 whole degrees",
                "ISS visible from your place: %1, up to %2° high", when, formatNumber(degrees, 0)),
            issNow: tr.i18nc("@info the ISS pass is in progress", "now"),
            // The no-break space keeps the number and the unit on one line.
            issInMinutes: (n) => tr.i18ncp("@info time until the ISS pass", "in %1\u00a0min", "in %1\u00a0min", n),
            issToday: shortTime,
            issOtherDay: (ms) => tr.i18nc("@info %1 short weekday, %2 time", "%1 %2",
                loc.dayName(new Date(ms).getDay(), Locale.ShortFormat), shortTime(ms)),
            issNotLive: tr.i18nc("@info an ISS view shows the fallback orbit", "ISS: not the live position"),
            solarEclipse: tr.i18nc("@info the Moon's shadow is on the Earth now", "Solar eclipse in progress"),
            lunarEclipse: tr.i18nc("@info the Earth's shadow is on the Moon now", "Lunar eclipse in progress")
        });
    }

    BodyNames {
        id: names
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
