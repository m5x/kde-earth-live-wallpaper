// SPDX-License-Identifier: MIT
//
// The info line of the wallpaper: composes its text from parts that InfoLine.qml has already
// formatted with the system locale, and formats a coordinate with one decimal and a hemisphere.
// The translations come in through `tr`, so the module itself holds no user-visible text. Every
// function is pure: no clock reads, no state. See docs/settings.md.
//
// The content and the coordinate format follow Earth Now (https://github.com/Hensobo/earth-now,
// commit 3688d667ab5c31df7db08966ccb49c839b381006): hud.textContent, with the night-side note of
// lines 2034–2035, and fmtCoord in web/index.html. Copyright (c) 2026 Henning Sobota, MIT License.
// The full licence text is in the repository's LICENSE file. Deliberate deviations: the hemisphere
// follows the value as shown (rounded to one decimal), so −0.04 reads "0.0° N" instead of
// upstream's "0.0° S"; the night-side note says "the Earth" and "the Sun" as the module's other
// texts do (upstream: "almost exactly between Earth and Sun").
//
// The text of the next visible pass of the ISS follows upstream's passText (web/index.html lines
// 1412–1421). Deliberate deviations: the minutes until the pass count from the minute shown to the minute
// in which the pass starts (upstream rounds the time left), so that the minute shown plus the number is the
// time of the start, and the minute of the start reads "now"; the time of a later pass is the locale's
// short time (upstream: hour and minute in one of two locales).
//
// The file is an ECMAScript module that Node imports natively and QML imports with
// `import "infoline.mjs" as InfoLineText`. Self-contained: no imports, no top-level await, no
// `import.meta`.

const MINUTE_MS = 60000;

/**
 * When the pass { startMs, endMs } is, seen from the minute shown minuteMs (its start, Unix ms):
 * { kind, minutes }, or null without a pass and for one that has ended by then. minutes is the minute in
 * which the pass starts minus the minute shown. kind is "now" from the minute of the start on, "minutes"
 * for less than 60, also across midnight, else "today" when the pass starts on the same local calendar date and
 * "day" when it starts on another.
 */
export function passWhen(pass, minuteMs) {
    if (!pass || !(pass.endMs > minuteMs))
        return null;
    const minutes = Math.floor(pass.startMs / MINUTE_MS) - Math.floor(minuteMs / MINUTE_MS);
    if (minutes < 60)
        return { kind: minutes <= 0 ? "now" : "minutes", minutes: Math.max(0, minutes) };
    return { kind: new Date(pass.startMs).toDateString() === new Date(minuteMs).toDateString() ? "today" : "day", minutes: minutes };
}

/** The item about the ISS for the Earth's line, or "" for none: the pass, else the note of an ISS view. */
function issItem(p, placeName, tr) {
    const when = passWhen(p.issPass, p.minuteMs);
    if (when === null)
        return p.issNotLive === true ? tr.issNotLive : "";
    const startMs = p.issPass.startMs, degrees = Math.round(p.issPass.maxElevation);
    const whenText = when.kind === "now" ? tr.issNow : when.kind === "minutes" ? tr.issInMinutes(when.minutes)
        : when.kind === "today" ? tr.issToday(startMs) : tr.issOtherDay(startMs);
    return placeName !== "" ? tr.issVisible(placeName, whenText, degrees) : tr.issVisibleUnnamed(whenText, degrees);
}

/**
 * The info line: the place (omitted when empty), the date and time, where the Sun is overhead,
 * when a live cloud map is shown the live-clouds note, the next visible pass of the ISS (issPass, when
 * there is one that has not ended by minuteMs: from which place, when by passWhen, and its highest
 * elevation in whole degrees) or else, while issNotLive is true, the note that an ISS view does not show the
 * live position, and while a solar eclipse is in progress
 * the solar-eclipse notice (upstream's order), or while a lunar eclipse is in progress (the umbra
 * on the Moon) the lunar-eclipse notice at the same place (the two never coincide), joined with
 * tr.separator.
 * With another body shown instead of the Earth (parts.body an object), upstream's body line
 * without the place: the body's name, the date and time, where the Sun is overhead on the body
 * (sunLatText, sunLonText of the body's sub-solar point), its distance from the Earth
 * (tr.distanceKm or tr.distanceAu with body.distanceText, by body.distanceUnit "km" or "au"), while
 * body.nightSideLitText is a non-empty string the night-side note tr.nightSide(nightSideLitText)
 * (the body almost exactly between the Earth and the Sun as seen from the Earth, the text its lit
 * percentage; upstream's note, before the eclipse notice), and the lunar-eclipse notice only when
 * body.id is "moon"; the place, the live-clouds note, the ISS and the
 * solar-eclipse notice are omitted. With the Sun shown (body.id "sun") the line is its name, the
 * date and time and its distance from the Earth: no sub-solar point, no night-side note and no eclipse notice
 * (upstream's Sun line, with the real distance instead of upstream's constant 1.00 AU); while
 * NASA's live image of the Sun is shown (sunLiveImage true) its name is tr.sunLiveImage (upstream's
 * "Sun (live image: NASA SDO)").
 * parts: { placeName, dateTimeText, sunLatText, sunLonText, liveClouds, minuteMs,
 * issPass: { startMs, endMs, maxElevation } or null, issNotLive, solarEclipse, lunarEclipse,
 * sunLiveImage, body: { id, name, distanceText, distanceUnit, nightSideLitText } or absent for the
 * Earth }.
 * tr: { separator, sunOverhead(latText, lonText), liveClouds, issVisible(place, when, degrees),
 * issVisibleUnnamed(when, degrees), issNow, issInMinutes(n), issToday(startMs), issOtherDay(startMs),
 * issNotLive, solarEclipse, lunarEclipse,
 * distanceAu(text), distanceKm(text), nightSide(text), sunLiveImage } with the translated texts (the
 * ISS texts are needed only with a pass or issNotLive, the distance texts only with a body, nightSide
 * only with a night-side note, sunLiveImage only with the Sun's live image).
 */
export function composeInfoLine(parts, tr) {
    const p = parts || {};
    const items = [];
    const body = p.body !== null && typeof p.body === "object" ? p.body : null;
    if (body !== null) {
        items.push(body.id === "sun" && p.sunLiveImage === true ? String(tr.sunLiveImage) : String(body.name));
        items.push(String(p.dateTimeText));
        if (body.id !== "sun")
            items.push(tr.sunOverhead(p.sunLatText, p.sunLonText));
        items.push(body.distanceUnit === "km" ? tr.distanceKm(body.distanceText) : tr.distanceAu(body.distanceText));
        if (body.id !== "sun" && typeof body.nightSideLitText === "string" && body.nightSideLitText !== "")
            items.push(tr.nightSide(body.nightSideLitText));
        if (p.lunarEclipse === true && body.id === "moon")
            items.push(tr.lunarEclipse);
        return items.join(tr.separator);
    }
    const placeName = typeof p.placeName === "string" ? p.placeName.trim() : "";
    if (placeName !== "")
        items.push(placeName);
    items.push(String(p.dateTimeText));
    items.push(tr.sunOverhead(p.sunLatText, p.sunLonText));
    if (p.liveClouds === true)
        items.push(tr.liveClouds);
    const iss = issItem(p, placeName, tr);
    if (iss !== "")
        items.push(iss);
    if (p.solarEclipse === true)
        items.push(tr.solarEclipse);
    if (p.lunarEclipse === true)
        items.push(tr.lunarEclipse);
    return items.join(tr.separator);
}

/** Distances below this many AU are given in km, larger ones in AU (upstream's hud.textContent). */
export const KM_BELOW_AU = 0.02;

/**
 * A distance of au astronomical units as the info line shows it (upstream's threshold): below
 * KM_BELOW_AU { unit: "km", value } with value the whole kilometres (au · kmPerAu rounded), otherwise
 * { unit: "au", value: au } (InfoLine.qml formats it with 2 decimals). TypeError for a non-finite or
 * negative au or a non-positive kmPerAu.
 */
export function distanceParts(au, kmPerAu) {
    if (typeof au !== "number" || !isFinite(au) || au < 0)
        throw new TypeError("infoline: distance must be a finite number >= 0, got " + au);
    if (typeof kmPerAu !== "number" || !isFinite(kmPerAu) || kmPerAu <= 0)
        throw new TypeError("infoline: kmPerAu must be a finite number > 0, got " + kmPerAu);
    return au < KM_BELOW_AU ? { unit: "km", value: Math.round(au * kmPerAu) } : { unit: "au", value: au };
}

/**
 * A coordinate with one decimal and its hemisphere: positive(text) for values that round to
 * zero or more, negative(text) otherwise, where text is formatNumber(|rounded value|, 1), the
 * magnitude in the locale's number format. positive and negative are the translated templates
 * ("%1° N", "%1° S", ...) as functions.
 */
export function formatCoordinate(value, positive, negative, formatNumber) {
    const rounded = Math.round(value * 10) / 10;
    const text = formatNumber(Math.abs(rounded), 1);
    return rounded >= 0 ? positive(text) : negative(text);
}
