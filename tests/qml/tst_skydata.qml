// SPDX-License-Identifier: MIT
// Proof that Qt Quick reads the shipped night-sky files: the label and table modules import
// with the counts the Node tests check against upstream's data, the generated SkyNames.qml
// creates without errors and returns the English names, and the star table loads as an image of
// its stated size. The BC1 Milky Way map needs the OpenGL RHI to load; tests/render/
// tst_skytextures.qml checks it in the render test's environment.
import QtQuick
import QtTest
import "../../package/contents/data/sky-labels.mjs" as SkyLabels
import "../../package/contents/data/sky-tables.mjs" as SkyTables

TestCase {
    name: "SkyData"

    Image {
        id: starTable
        source: "../../package/contents/textures/star-table.png"
    }

    function test_labelModules() {
        compare(SkyLabels.NAMES.length, 89);
        compare(SkyLabels.DSO.length, 130);
        compare(SkyTables.STAR_COUNT, 9096);
        compare(SkyTables.LINE_SEGMENT_COUNT, 743);
    }

    function test_skyNames() {
        const component = Qt.createComponent("../../package/contents/ui/SkyNames.qml");
        compare(component.status, Component.Ready, component.errorString());
        const names = component.createObject(null);
        verify(names !== null, "SkyNames object");
        // No catalog is installed for the gate's C locale: every message is its English text.
        compare(names.constellations["Ori"], "Orion");
        compare(names.objects["M57"], "Ring Nebula");
        for (const n of SkyLabels.NAMES)
            compare(names.constellations[n.key], n.text, n.key);
        const named = SkyLabels.DSO.filter(d => d.name !== "");
        for (const d of named)
            compare(names.objects[d.desig || d.src], d.name, d.name);
        compare(Object.keys(names.constellations).length, SkyLabels.NAMES.length);
        compare(Object.keys(names.objects).length, named.length);
        names.destroy();
    }

    function test_starTableImage() {
        tryCompare(starTable, "status", Image.Ready, 5000);
        // At least half of a 4K window's 4096×4096 texture atlas on one side keeps a picture out of it.
        compare(starTable.sourceSize.width, SkyTables.DATA_TABLE_WIDTH);
        verify(starTable.sourceSize.width >= 2048);
        compare(starTable.sourceSize.height, Math.ceil(SkyTables.STAR_COUNT / SkyTables.STAR_RECORDS_PER_ROW));
    }
}
