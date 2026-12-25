// SPDX-License-Identifier: MIT
// Checks of package/contents/config/main.xml, the configuration schema the settings page and the
// wallpaper share: the full entry list with types, and the defaults of docs/decisions.md
// "Defaults" (motion, view, place derived from the system, live clouds, 30 frames per second,
// info line off). The camera defaults are the Whole Earth view's values (docs/camera.md).
// Also checks the table "Configuration entries" of docs/camera.md against the schema: one row per
// entry, with its type and default.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

import { VIEWS } from "../../package/contents/ui/camera.mjs";
import { FALLBACK_PLACE } from "../../package/contents/ui/place.mjs";
import { DEFAULT_ORBIT_SPEED } from "../../package/contents/ui/pacing.mjs";
import { CONFIG_BODIES } from "../../package/contents/ui/config.mjs";

const XML = readFileSync(new URL("../../package/contents/config/main.xml", import.meta.url), "utf8");

/** The entries of the schema in file order: [{ name, type, default }]. */
function entries(xml) {
    const result = [];
    const pattern = /<entry\s+name="([^"]+)"\s+type="([^"]+)"\s*>([\s\S]*?)<\/entry>/g;
    let m;
    while ((m = pattern.exec(xml)) !== null) {
        const d = /<default>([\s\S]*?)<\/default>/.exec(m[3]);
        result.push({ name: m[1], type: m[2], default: d ? d[1] : undefined, label: /<label>/.test(m[3]) });
    }
    return result;
}

const ENTRIES = entries(XML);
const BY_NAME = Object.fromEntries(ENTRIES.map((e) => [e.name, e]));

test("the schema lists exactly these entries, each with a type, a default and a label", () => {
    assert.deepEqual(ENTRIES.map((e) => e.name + ":" + e.type), [
        "Motion:String", "Body:String", "BodyPlaces:String", "View:String", "SideViewLeft:Bool", "FineTuned:Bool",
        "Zoom:Double", "Pitch:Double", "Heading:Double", "Tilt:Double", "Fov:Double", "ShiftX:Double", "ShiftY:Double",
        "PlaceChosen:Bool", "PlaceName:String", "PlaceLatitude:Double", "PlaceLongitude:Double",
        "OrbitSpeed:Double", "Clouds:String", "FineClouds:Bool", "MaximumQuality:Bool", "InfoLine:Bool", "NightSky:Bool",
        "SkyLabels:Bool", "BandAnimation:Bool", "SunLiveImage:Bool", "SunCheckInterval:Int", "Auroras:Bool",
        "Iss:Bool", "IssPath:Bool", "DetailTiles:Bool", "DebugFrameCounter:Bool",
    ]);
    for (const e of ENTRIES) {
        assert.notEqual(e.default, undefined, e.name + " has a default");
        assert.ok(e.label, e.name + " has a label");
    }
    assert.equal((XML.match(/<entry\b/g) || []).length, ENTRIES.length, "every <entry> was parsed");
});

test("the defaults are those of docs/decisions.md \"Defaults\"", () => {
    assert.equal(BY_NAME.Motion.default, "fixed", "stay above your place");
    assert.equal(BY_NAME.View.default, "wholeEarth", "Whole Earth");
    assert.equal(BY_NAME.Body.default, "earth", "the Earth");
    // The Body label names every value the wallpaper accepts (config.mjs CONFIG_BODIES).
    const bodyLabel = /<entry name="Body"[^>]*>\s*<label>([^<]*)<\/label>/.exec(XML)[1];
    for (const body of CONFIG_BODIES)
        assert.match(bodyLabel, new RegExp("\\b" + body + "\\b"), body);
    assert.equal(BY_NAME.PlaceChosen.default, "false", "the place is derived from the system");
    assert.equal(BY_NAME.Clouds.default, "live", "live clouds on");
    assert.equal(BY_NAME.FineClouds.default, "true", "the finest live clouds on");
    assert.equal(BY_NAME.MaximumQuality.default, "false", "30 frames per second");
    assert.equal(BY_NAME.InfoLine.default, "false", "info line off");
    assert.equal(BY_NAME.NightSky.default, "true", "night sky on");
    assert.equal(BY_NAME.SkyLabels.default, "false", "constellations off");
    assert.equal(BY_NAME.BandAnimation.default, "false", "band animation off");
    assert.equal(BY_NAME.SunLiveImage.default, "true", "the Sun's live image on");
    assert.equal(BY_NAME.SunCheckInterval.default, "30", "a check every 30 minutes");
    assert.equal(BY_NAME.Auroras.default, "true", "auroras on");
    assert.equal(BY_NAME.Iss.default, "true", "the space station on");
    assert.equal(BY_NAME.IssPath.default, "true", "its path on");
    assert.equal(BY_NAME.DetailTiles.default, "true", "detail tiles on");
    assert.equal(BY_NAME.BodyPlaces.default, "", "no body place stored");
    assert.equal(BY_NAME.DebugFrameCounter.default, "false");
    assert.equal(BY_NAME.SideViewLeft.default, "false");
    assert.equal(BY_NAME.FineTuned.default, "false");
});

test("the fine-tuning defaults are the Whole Earth view's values; the place defaults are the fallback place", () => {
    const w = VIEWS.wholeEarth;
    for (const [entry, key] of [["Zoom", "zoom"], ["Pitch", "pitch"], ["Heading", "heading"], ["Tilt", "tilt"],
        ["Fov", "fov"], ["ShiftX", "shiftX"], ["ShiftY", "shiftY"]])
        assert.equal(Number(BY_NAME[entry].default), w[key], entry);
    assert.equal(BY_NAME.PlaceName.default, FALLBACK_PLACE.name);
    assert.equal(Number(BY_NAME.PlaceLatitude.default), FALLBACK_PLACE.lat);
    assert.equal(Number(BY_NAME.PlaceLongitude.default), FALLBACK_PLACE.lon);
    assert.equal(Number(BY_NAME.OrbitSpeed.default), DEFAULT_ORBIT_SPEED);
});

test("the settings page's cfg_ properties start at the schema's defaults", () => {
    const qml = readFileSync(new URL("../../package/contents/ui/config.qml", import.meta.url), "utf8");
    const declared = {};
    const pattern = /property\s+(bool|int|real|string)\s+cfg_(\w+)\s*:\s*([^\n]+)/g;
    let m;
    while ((m = pattern.exec(qml)) !== null)
        declared[m[2]] = { type: m[1], value: m[3].trim() };
    const qmlType = { Bool: "bool", Int: "int", Double: "real", String: "string" };
    for (const e of ENTRIES) {
        const d = declared[e.name];
        assert.ok(d, "config.qml declares cfg_" + e.name);
        assert.equal(d.type, qmlType[e.type], e.name);
        if (d.type === "string")
            assert.equal(JSON.parse(d.value), e.default, e.name);
        else if (d.type === "bool")
            assert.equal(d.value, e.default, e.name);
        else
            assert.equal(Number(d.value), Number(e.default), e.name);
    }
});

/** The rows of the table "Configuration entries" of docs/camera.md: [{ name, type, default, valid }]. */
function documentedEntries(markdown) {
    const lines = markdown.split("\n");
    const start = lines.indexOf("## Configuration entries");
    assert.notEqual(start, -1, "docs/camera.md has the section \"Configuration entries\"");
    const next = lines.findIndex((line, i) => i > start && line.startsWith("## "));
    return lines.slice(start + 1, next === -1 ? lines.length : next)
        .filter((line) => /^\| `[A-Za-z]+` \|/.test(line))
        .map((line) => {
            const cells = line.split("|").map((cell) => cell.trim());
            const value = cells[3].replaceAll("`", "");
            return {
                name: cells[1].replaceAll("`", ""),
                type: cells[2],
                default: value === "empty" ? "" : value,
                valid: cells[4],
            };
        });
}

test("docs/camera.md \"Configuration entries\" lists every entry once, with its type and default", () => {
    const rows = documentedEntries(readFileSync(new URL("../../docs/camera.md", import.meta.url), "utf8"));
    const names = rows.map((row) => row.name);
    assert.deepEqual(names.filter((name, i) => names.indexOf(name) !== i), [], "entries with more than one row");
    // The table groups the entries by topic, so the order is not compared.
    assert.deepEqual(names.toSorted(), ENTRIES.map((e) => e.name).toSorted(),
        "entries without a row: " + (ENTRIES.map((e) => e.name).filter((name) => !names.includes(name)).join(", ") || "none")
        + "; rows without an entry: " + (names.filter((name) => !BY_NAME[name]).join(", ") || "none"));
    for (const row of rows) {
        assert.equal(row.type, BY_NAME[row.name].type, row.name + ": type");
        assert.equal(row.default, BY_NAME[row.name].default, row.name + ": default");
        assert.ok(row.valid, row.name + ": valid values");
    }
});
