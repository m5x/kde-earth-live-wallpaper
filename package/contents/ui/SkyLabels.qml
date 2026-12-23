// SPDX-License-Identifier: MIT
// The constellations of the night sky: the constellation figures, the constellation names and the
// deep-sky objects (open and globular clusters, galaxies, nebulae), drawn over the stars as Earth
// Now draws them.
// - The figures: every segment of the line table (contents/textures/sky-lines.png, read as
//   data/sky-tables.mjs describes it) drawn as one quad of a GridMesh by shaders/skylines.vert and
//   shaders/skylines.frag, between its stars' true directions through the stars' sky matrix,
//   antialiased, hidden by the Earth's limb, at opacity 0.34 · k.
// - The names and objects: one Text per constellation name and per object text, one Shape per
//   object symbol, placed by skylayout.mjs with upstream's rules (priority, padding, the Earth's
//   edge, overlap; symbols without an overlap rule), at opacity k = 0.5 + 0.5 · dark. The texts
//   come from SkyNames.qml, the package's translation messages; designations are not messages.
// - The names of the Moon and the planets: one Text per body (SkyBodyNames.qml), at the anchors
//   SkyBodies.qml gives (bodyAnchors), laid out in the same pass with the object texts' rules and
//   tint; they win every overlap with the texts above, and a body that is not drawn has no name.
// - Boxes taken by something else (takenBoxes: the space station's marker and label) hide every text
//   that would overlap them, the bodies' names too; symbols and lines pass behind them.
// The item exists only while the constellations and the night sky are both on (NightSky.qml's
// loader); off, nothing of it is loaded, drawn or computed. What it draws changes only in update(),
// which NightSky calls on each scheduler update: it owns no timer, animation or clock read, and
// lays out from no change handler. One deviation from upstream: a symbol the Earth's edge would
// cut is dropped whole, as a text is, because a Shape cannot be cut per pixel (upstream depth-tests
// its symbols). See docs/renderer.md "Constellations and deep-sky objects".
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Shapes
import "skylayout.mjs" as SkyLayout
import "../data/sky-labels.mjs" as SkyData
import "../data/sky-tables.mjs" as SkyTables

Item {
    id: labels
    objectName: "skyLabels"

    // --- Inputs (NightSky.qml) ------------------------------------------------------------

    // Camera.shaderUniforms() for the whole item, the sky.mjs skyMatrix() of the instant and the
    // camera parameters (each null before the first update), upstream's darkness of the view
    // (sky.mjs exposure().dark), the factor on the stars' size (the device pixel ratio; tests set
    // it to stand in for another ratio) and the device pixels per item pixel.
    property var frame: null
    property var skyMatrix: null
    property var cameraParams: null
    property real dark: 0
    property real sizeScale: 1
    property real devicePixelRatio: 1
    // The anchors of the bodies' names (skybodies.mjs bodyLabelAnchors, SkyBodies.labelAnchors as of
    // the last update; empty before the first).
    property var bodyAnchors: []
    // Boxes [x0, y0, x1, y1] in item pixels that no text may overlap (skylayout.mjs layoutLabels).
    property var takenBoxes: []

    // --- Constants and state ----------------------------------------------------------------

    readonly property real dpr: labels.devicePixelRatio > 0 ? labels.devicePixelRatio : 1
    // The camera uniforms of the lines, finite and drawing nothing (zero view direction) before the
    // first update.
    readonly property var uniforms: labels.frame ? labels.frame : ({
            camPos: { x: 0, y: 0, z: 0 },
            camForward: { x: 0, y: 0, z: 0 },
            camRight: { x: 0, y: 0, z: 0 },
            camUp: { x: 0, y: 0, z: 0 },
            planeMap: { x: 0, y: 0, z: 1, w: 1 },
            planePerPixel: 1
        })
    // Logical pixels per upstream CSS pixel: 1 in the wallpaper, where the desktop's scale factor
    // already scales logical pixels.
    readonly property real labelScale: labels.sizeScale / labels.dpr
    // The text items in upstream's order of construction (skylayout.mjs textItems).
    readonly property var items: SkyLayout.textItems(SkyData.NAMES, SkyData.DSO,
        { constellations: skyNames.constellations, objects: skyNames.objects })
    // The bodies' name items (skylayout.mjs bodyTextItems) for the anchors.
    readonly property var bodyItems: SkyLayout.bodyTextItems(labels.bodyAnchors, skyBodyNames.bodies, labels.labelScale)
    // As of the last update: the inputs were there, and the line table was loaded too.
    readonly property bool shown: priv.shown
    readonly property bool ready: priv.shown && priv.linesShown
    // The layouts run so far (one per update while shown), and the ids of the shown texts (the
    // bodies' as "body:<id>") and symbols as of the last update.
    readonly property int layoutCount: priv.layoutCount
    readonly property var shownIds: priv.shownIds
    readonly property var shownSymbolIds: priv.shownSymbolIds
    // Emitted once, when the line table is loaded (also when it was ready at creation).
    signal loaded()

    // Called on each scheduler update: latches what is shown, lays the texts and symbols out once
    // and redraws the lines.
    function update() {
        priv.shown = labels.frame !== null && labels.skyMatrix !== null && labels.cameraParams !== null
            && labels.width > 0 && labels.height > 0;
        priv.linesShown = skyLinesImage.status === Image.Ready;
        priv.k = SkyLayout.labelOpacity(labels.dark);
        if (priv.shown) {
            const view = {
                camera: labels.cameraParams,
                width: labels.width,
                height: labels.height,
                skyMatrix: labels.skyMatrix,
                scale: labels.labelScale
            };
            const all = labels.items.concat(labels.bodyItems);
            const widths = [];
            for (let i = 0; i < labels.items.length; ++i) {
                const text = texts.itemAt(i) as Text;
                widths.push(text ? text.implicitWidth : 0);
            }
            for (let i = 0; i < labels.bodyItems.length; ++i) {
                const text = bodyTexts.itemAt(SkyLayout.BODY_NAME_IDS.indexOf(labels.bodyItems[i].id.substring(5))) as Text;
                widths.push(text ? text.implicitWidth : 0);
            }
            const placements = SkyLayout.layoutLabels(all, widths, view, labels.takenBoxes);
            const symbols = SkyLayout.symbolPlacements(SkyData.DSO, view);
            priv.placements = placements.slice(0, labels.items.length);
            const bodyPlacements = {};
            for (let i = 0; i < labels.bodyItems.length; ++i)
                bodyPlacements[labels.bodyItems[i].id] = placements[labels.items.length + i];
            priv.bodyPlacements = bodyPlacements;
            priv.symbols = symbols;
            priv.shownIds = all.filter((it, i) => placements[i].show).map(it => it.id);
            priv.shownSymbolIds = SkyData.DSO.filter((d, i) => symbols[i].show).map(d => d.desig || d.src);
            priv.layoutCount += 1;
        } else {
            priv.placements = [];
            priv.bodyPlacements = {};
            priv.symbols = [];
            priv.shownIds = [];
            priv.shownSymbolIds = [];
        }
        skyLines.update();
    }

    function vector3(v) {
        return Qt.vector3d(v.x, v.y, v.z);
    }

    // Reads the image's status directly: in its onStatusChanged handler a binding on it may not
    // have been re-evaluated yet.
    function notifyLoaded() {
        if (skyLinesImage.status === Image.Ready && !priv.loadedSent) {
            priv.loadedSent = true;
            labels.loaded();
        }
    }

    // The SVG path of an object's symbol in a box of side 2 · c, upstream's marks (web/index.html
    // buildSkyLabels): open cluster a dashed circle (14 dashes, each 1.1/1.9 of its pitch: the
    // dash pattern 2.2, 1.6 on the circle), globular cluster a circle with a cross, galaxy an
    // ellipse of 1.25 r × 0.6 r turned by −0.5 rad, nebula a square of side 1.7 r, otherwise a cross.
    function symbolPath(kind, c, r) {
        const f = v => v.toFixed(3);
        const circle = "M " + f(c - r) + " " + f(c) + " A " + f(r) + " " + f(r) + " 0 0 1 " + f(c + r) + " " + f(c)
            + " A " + f(r) + " " + f(r) + " 0 0 1 " + f(c - r) + " " + f(c) + " Z";
        const cross = " M " + f(c - r) + " " + f(c) + " L " + f(c + r) + " " + f(c)
            + " M " + f(c) + " " + f(c - r) + " L " + f(c) + " " + f(c + r);
        if (kind === "oc") {
            const pitch = 2 * Math.PI / 14, dash = pitch * 1.1 / 1.9;
            let path = "";
            for (let i = 0; i < 14; ++i) {
                const a0 = i * pitch, a1 = a0 + dash;
                path += "M " + f(c + r * Math.cos(a0)) + " " + f(c + r * Math.sin(a0)) + " A " + f(r) + " " + f(r) + " 0 0 1 "
                    + f(c + r * Math.cos(a1)) + " " + f(c + r * Math.sin(a1)) + " ";
            }
            return path;
        }
        if (kind === "gc")
            return circle + cross;
        if (kind === "gal") {
            const rx = 1.25 * r, ry = 0.6 * r, angle = -0.5;
            const dx = rx * Math.cos(angle), dy = rx * Math.sin(angle), deg = f(angle * 180 / Math.PI);
            return "M " + f(c + dx) + " " + f(c + dy) + " A " + f(rx) + " " + f(ry) + " " + deg + " 0 1 " + f(c - dx) + " " + f(c - dy)
                + " A " + f(rx) + " " + f(ry) + " " + deg + " 0 1 " + f(c + dx) + " " + f(c + dy) + " Z";
        }
        if (kind === "neb") {
            const h = 0.85 * r;
            return "M " + f(c - h) + " " + f(c - h) + " L " + f(c + h) + " " + f(c - h) + " L " + f(c + h) + " " + f(c + h)
                + " L " + f(c - h) + " " + f(c + h) + " Z";
        }
        return cross.substring(1);
    }

    Component.onCompleted: labels.notifyLoaded()

    QtObject {
        id: priv

        property bool shown: false
        property bool linesShown: false
        property bool loadedSent: false
        property real k: 0.5
        property int layoutCount: 0
        property var placements: []
        property var bodyPlacements: ({})
        property var symbols: []
        property var shownIds: []
        property var shownSymbolIds: []
    }

    // The names and common names as messages of the package's translation domain.
    SkyNames {
        id: skyNames
        objectName: "skyNames"
    }

    // The names of the Moon and the planets as messages of the package's translation domain.
    SkyBodyNames {
        id: skyBodyNames
        objectName: "skyBodyNames"
    }

    // The line table (invisible): RGB8 data, sampled with nearest filtering and no mipmaps.
    Image {
        id: skyLinesImage
        objectName: "skyLinesImage"
        visible: false
        source: Qt.resolvedUrl("../textures/sky-lines.png")
        smooth: false
        mipmap: false
        asynchronous: true
        onStatusChanged: labels.notifyLoaded()
    }

    ShaderEffect {
        id: skyLines
        objectName: "skyLines"

        anchors.fill: parent
        visible: priv.shown && priv.linesShown
        blending: true
        mesh: GridMesh {
            resolution: Qt.size(4 * SkyTables.LINE_SEGMENT_COUNT - 1, 1)
        }
        vertexShader: Qt.resolvedUrl("../shaders/skylines.vert.qsb")
        fragmentShader: Qt.resolvedUrl("../shaders/skylines.frag.qsb")

        // The sky matrix as a 4×4 rotation (w = 0 passes directions through), as for the stars.
        property matrix4x4 skyToEarth: {
            const m = labels.skyMatrix;
            if (!m)
                return Qt.matrix4x4(1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1);
            return Qt.matrix4x4(m[0], m[1], m[2], 0, m[3], m[4], m[5], 0, m[6], m[7], m[8], 0, 0, 0, 0, 1);
        }
        property vector3d camPos: labels.vector3(labels.uniforms.camPos)
        property vector3d camForward: labels.vector3(labels.uniforms.camForward)
        property vector3d camRight: labels.vector3(labels.uniforms.camRight)
        property vector3d camUp: labels.vector3(labels.uniforms.camUp)
        property vector4d planeMap: Qt.vector4d(labels.uniforms.planeMap.x, labels.uniforms.planeMap.y,
            labels.uniforms.planeMap.z, labels.uniforms.planeMap.w)
        property real planePerPixel: labels.uniforms.planePerPixel
        property vector2d pixelSize: Qt.vector2d(Math.max(labels.width * labels.dpr, 1), Math.max(labels.height * labels.dpr, 1))
        property real segments: SkyTables.LINE_SEGMENT_COUNT
        property real segmentsPerRow: SkyTables.LINE_SEGMENTS_PER_ROW
        property vector2d tableSize: Qt.vector2d(Math.max(skyLinesImage.sourceSize.width, 1), Math.max(skyLinesImage.sourceSize.height, 1))
        property real dpr: labels.dpr
        property real lineWidth: labels.sizeScale
        property vector4d lineColour: Qt.vector4d(SkyLayout.LINE_RGB[0], SkyLayout.LINE_RGB[1], SkyLayout.LINE_RGB[2],
            SkyLayout.LINE_OPACITY * priv.k)
        property Image lineTable: skyLinesImage
    }

    // The deep-sky symbols, in the order of SkyData.DSO.
    Repeater {
        id: symbols

        model: SkyData.DSO.length

        Shape {
            id: symbol

            required property int index
            readonly property var object: SkyData.DSO[symbol.index]
            readonly property var place: priv.symbols.length > symbol.index ? priv.symbols[symbol.index] : null
            readonly property real half: SkyLayout.SYMBOL_BOX * labels.labelScale / 2

            objectName: "skySymbol:" + (symbol.object.desig || symbol.object.src)
            visible: symbol.place !== null && symbol.place.show
            x: symbol.place ? symbol.place.x - symbol.half : 0
            y: symbol.place ? symbol.place.y - symbol.half : 0
            width: 2 * symbol.half
            height: 2 * symbol.half
            opacity: priv.k
            preferredRendererType: Shape.CurveRenderer

            ShapePath {
                strokeColor: Qt.rgba(SkyLayout.OBJECT_RGB[0], SkyLayout.OBJECT_RGB[1], SkyLayout.OBJECT_RGB[2], SkyLayout.SYMBOL_ALPHA)
                strokeWidth: SkyLayout.SYMBOL_STROKE * labels.labelScale
                fillColor: "transparent"
                capStyle: ShapePath.FlatCap

                PathSvg {
                    path: labels.symbolPath(symbol.object.kind, symbol.half, SkyLayout.SYMBOL_RADIUS * labels.labelScale)
                }
            }
        }
    }

    // The constellation names and object texts, in the order of items.
    Repeater {
        id: texts

        model: labels.items.length

        Text {
            id: label

            required property int index
            readonly property var item: labels.items[label.index]
            readonly property var place: priv.placements.length > label.index ? priv.placements[label.index] : null
            readonly property bool isName: label.item.kind === "name"

            objectName: "skyText:" + label.item.id
            visible: label.place !== null && label.place.show
            x: label.place ? label.place.x : 0
            y: label.place ? label.place.y : 0
            height: SkyLayout.LABEL_HEIGHT * labels.labelScale
            verticalAlignment: Text.AlignVCenter
            textFormat: Text.PlainText
            text: label.item.text
            color: Qt.rgba(label.item.rgb[0], label.item.rgb[1], label.item.rgb[2], label.item.alpha)
            opacity: priv.k
            font.pixelSize: Math.round(SkyLayout.FONT_SIZE * labels.labelScale)
            font.weight: label.isName ? Font.DemiBold : Font.Medium
            font.letterSpacing: (label.isName ? SkyLayout.NAME_TRACKING : SkyLayout.OBJECT_TRACKING) * SkyLayout.FONT_SIZE * labels.labelScale
            font.capitalization: label.isName ? Font.AllUppercase : Font.MixedCase
        }
    }

    // The names of the Moon and the planets, in the order of skylayout.mjs BODY_NAME_IDS, over the
    // other texts.
    Repeater {
        id: bodyTexts

        model: SkyLayout.BODY_NAME_IDS.length

        Text {
            id: bodyLabel

            required property int index
            readonly property string bodyId: SkyLayout.BODY_NAME_IDS[bodyLabel.index]
            readonly property var place: priv.bodyPlacements["body:" + bodyLabel.bodyId] || null

            objectName: "skyText:body:" + bodyLabel.bodyId
            visible: bodyLabel.place !== null && bodyLabel.place.show
            x: bodyLabel.place ? bodyLabel.place.x : 0
            y: bodyLabel.place ? bodyLabel.place.y : 0
            height: SkyLayout.LABEL_HEIGHT * labels.labelScale
            verticalAlignment: Text.AlignVCenter
            textFormat: Text.PlainText
            text: skyBodyNames.bodies[bodyLabel.bodyId]
            color: Qt.rgba(SkyLayout.OBJECT_RGB[0], SkyLayout.OBJECT_RGB[1], SkyLayout.OBJECT_RGB[2], SkyLayout.OBJECT_NAMED_ALPHA)
            opacity: priv.k
            font.pixelSize: Math.round(SkyLayout.FONT_SIZE * labels.labelScale)
            font.weight: Font.Medium
            font.letterSpacing: SkyLayout.OBJECT_TRACKING * SkyLayout.FONT_SIZE * labels.labelScale
            font.capitalization: Font.MixedCase
        }
    }
}
