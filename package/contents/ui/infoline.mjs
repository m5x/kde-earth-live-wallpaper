// SPDX-License-Identifier: MIT
//
// The info line of the wallpaper: composes its text from parts that InfoLine.qml has already
// formatted with the system locale, and formats a coordinate with one decimal and a hemisphere.
// The translations come in through `tr`, so the module itself holds no user-visible text. Every
// function is pure: no clock reads, no state. See docs/settings.md.
//
// The content and the coordinate format follow Earth Now (https://github.com/Hensobo/earth-now,
// commit 3688d667ab5c31df7db08966ccb49c839b381006): the Earth branch of hud.textContent and
// fmtCoord in web/index.html. Copyright (c) 2026 Henning Sobota, MIT License. The full licence
// text is in the repository's LICENSE file. Deliberate deviation: the hemisphere follows the
// value as shown (rounded to one decimal), so −0.04 reads "0.0° N" instead of upstream's
// "0.0° S".
//
// The file is an ECMAScript module that Node imports natively and QML imports with
// `import "infoline.mjs" as InfoLineText`. Self-contained: no imports, no top-level await, no
// `import.meta`.

/**
 * The info line: the place (omitted when empty), the date and time, where the Sun is overhead,
 * when a live cloud map is shown the live-clouds note, and while a solar eclipse is in progress
 * the solar-eclipse notice (upstream's order), or while a lunar eclipse is in progress (the umbra
 * on the Moon) the lunar-eclipse notice at the same place (the two never coincide), joined with
 * tr.separator.
 * With another body shown instead of the Earth (earthShown === false), only what is right for it:
 * the date and time, and the lunar-eclipse notice when shownBody is "moon"; the place, where the
 * Sun is overhead on the Earth, the live-clouds note and the solar-eclipse notice are omitted.
 * parts: { placeName, dateTimeText, sunLatText, sunLonText, liveClouds, solarEclipse, lunarEclipse,
 * earthShown (default true), shownBody }.
 * tr: { separator, sunOverhead(latText, lonText), liveClouds, solarEclipse, lunarEclipse } with the
 * translated texts.
 */
export function composeInfoLine(parts, tr) {
    const p = parts || {};
    const items = [];
    if (p.earthShown === false) {
        items.push(String(p.dateTimeText));
        if (p.lunarEclipse === true && p.shownBody === "moon")
            items.push(tr.lunarEclipse);
        return items.join(tr.separator);
    }
    if (typeof p.placeName === "string" && p.placeName.trim() !== "")
        items.push(p.placeName.trim());
    items.push(String(p.dateTimeText));
    items.push(tr.sunOverhead(p.sunLatText, p.sunLonText));
    if (p.liveClouds === true)
        items.push(tr.liveClouds);
    if (p.solarEclipse === true)
        items.push(tr.solarEclipse);
    if (p.lunarEclipse === true)
        items.push(tr.lunarEclipse);
    return items.join(tr.separator);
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
