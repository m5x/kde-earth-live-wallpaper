// SPDX-License-Identifier: MIT
// The detail window of one EarthView: the 2×2 tiles of NASA's full-resolution day and night maps around the
// ground that a close view shows largest (detail.mjs decides which), loaded from a folder of 36 files, BC1 by
// day and BC3 with the water in alpha by night, and held in eight hidden Images, one per sampler of
// shaders/earth.frag. What the shader samples changes only in commit(), which the view calls in each scheduler
// update: it releases tiles that are no longer wanted, notices that the window has moved, and shows a window
// whose tiles are all loaded. The layer asks for one update when a window is loaded (shownChanged).
// The order of a coming window: DetailFolder.qml looks whether the folder holds all 36 files (folderFound), the
// view makes room by replacing its fine relief picture with the small one (room, ReliefMap.qml), and only then
// the files are requested.
// Neither the tiles of two windows nor tiles and the fine picture are ever held together: the update that
// releases tiles, or the fine picture, is followed by a wait for a frame synchronised after that update to be
// swapped. The scene graph has then given the old textures up (they are deleted as the next frame begins), and
// the layer goes on. When the window moves by one column, the column that both windows share stays shown
// meanwhile; in every other case the 8K maps show until the new window is complete.
// A missing folder is silent; an incomplete one, one that cannot be listed, a file that does not load and tiles
// of unequal size give one warning. After any of them the 8K maps are shown and nothing is requested until
// inputChanged(). A window already loaded does not depend on its folder any more.
// See docs/renderer.md "The detail window" and docs/pacing.md "The detail window".
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Window
import "detail.mjs" as Detail

Item {
    id: root

    // The fine relief picture is not held, so tiles may be: while this is false no file is requested. The view
    // sets it. When it turns true, the layer first waits for the frame that gives that picture's texture up.
    property bool room: true

    // --- Outputs, changed only by commit() ------------------------------------------------

    // The tiles drawn, in tiles of 60°: x = west column, y = width in columns (2, or 1 while only the column
    // that the last window and the coming one share is drawn), z = north row, w = 1; all 0 without any.
    readonly property vector4d shownWindow: priv.shownWindow
    // A complete window is drawn.
    readonly property bool complete: priv.complete
    // Texels across a tile without its gutter, and the gutter: day (x, y), night (z, w).
    readonly property vector4d tileTexels: priv.tileTexels
    // The Images of the eight samplers: a tile's from the update that first draws it to the one that releases
    // it, else one that never holds a picture, for which Qt binds its dummy texture. An Image bound to the
    // ShaderEffect while it loads would be given the effect's window and ask it for a frame when its picture
    // arrives, which would draw while the view is paused.
    readonly property Image dayTile0: priv.slot0.drawn ? priv.slot0.day : detailTileNone
    readonly property Image dayTile1: priv.slot1.drawn ? priv.slot1.day : detailTileNone
    readonly property Image dayTile2: priv.slot2.drawn ? priv.slot2.day : detailTileNone
    readonly property Image dayTile3: priv.slot3.drawn ? priv.slot3.day : detailTileNone
    readonly property Image nightTile0: priv.slot0.drawn ? priv.slot0.night : detailTileNone
    readonly property Image nightTile1: priv.slot1.drawn ? priv.slot1.night : detailTileNone
    readonly property Image nightTile2: priv.slot2.drawn ? priv.slot2.night : detailTileNone
    readonly property Image nightTile3: priv.slot3.drawn ? priv.slot3.night : detailTileNone

    // --- State (read-only) ----------------------------------------------------------------

    // The window's tiles are all loaded and wait for the update that shows them.
    readonly property bool loaded: priv.loaded
    // The folder could not be used: nothing is requested until inputChanged().
    readonly property bool failed: priv.failed
    // The folder of the coming window holds all its files, which are requested as soon as there is room; stays
    // true until the window moves or goes.
    readonly property bool folderFound: priv.folderFound
    // Tiles released by commit(), or the fine picture that made room for them, still have their textures: true
    // until the frame that gives them up has been swapped.
    readonly property bool releasing: priv.releaseStage > 0
    // Files requested and windows shown since the start.
    readonly property int filesRequested: priv.filesRequested
    readonly property int windowsShown: priv.windowsShown

    // What is drawn is to change (a window is loaded, or the tiles cannot be used, so that those drawn must go and
    // the fine picture must come back): the view asks for one update, which calls commit().
    signal shownChanged()

    // --- Images ---------------------------------------------------------------------------

    // Never given a source.
    Image {
        id: detailTileNone
        objectName: "detailTileNone"
        visible: false
    }

    // One sampler's day and night tile. The Images load without a visual parent, so that a picture that
    // arrives asks no window for a frame, and without Qt Quick's pixmap cache, so that a released picture is
    // freed at once.
    component TileSlot: QtObject {
        id: slot

        required property int index
        // The tile held or loading; -1 for none.
        property int col: -1
        property int row: -1
        property bool drawn: false

        readonly property Image day: Image {
            objectName: "detailDay" + slot.index
            visible: false
            mipmap: false
            smooth: true
            asynchronous: true
            cache: false
            onStatusChanged: root.tileStatusChanged(slot, slot.day)
        }
        readonly property Image night: Image {
            objectName: "detailNight" + slot.index
            visible: false
            mipmap: false
            smooth: true
            asynchronous: true
            cache: false
            onStatusChanged: root.tileStatusChanged(slot, slot.night)
        }
    }

    QtObject {
        id: priv

        readonly property TileSlot slot0: TileSlot { index: 0 }
        readonly property TileSlot slot1: TileSlot { index: 1 }
        readonly property TileSlot slot2: TileSlot { index: 2 }
        readonly property TileSlot slot3: TileSlot { index: 3 }

        // The window wanted as of the last commit() (detail.mjs windowFor; null for none) and its folder.
        property var win: null
        property string base: ""
        property vector4d shownWindow: Qt.vector4d(0, 0, 0, 0)
        property vector4d tileTexels: Qt.vector4d(1, 0, 1, 0)
        property bool complete: false
        property bool loaded: false
        property bool failed: false
        // The inputs have changed: the next commit() tries a folder that failed again.
        property bool retry: false
        // How far the frame that gives released textures up has got: 0 = none awaited, 1 = requested, 2 = its
        // synchronisation started (afterAnimating), 3 = synchronised (afterSynchronizing); the swap after 3
        // ends it. Nothing is loading or loaded but not drawn while it is not 0.
        property int releaseStage: 0
        // The look into the folder in progress (a DetailFolder), or null; and its component, made on first use.
        property var folder: null
        property Component folderComponent: null
        // The coming window's folder is complete; and the files of the window win have been requested.
        property bool folderFound: false
        property bool requested: false
        property int filesRequested: 0
        property int windowsShown: 0
    }

    function slots(): var {
        return [priv.slot0, priv.slot1, priv.slot2, priv.slot3];
    }

    // --- Called by the view -----------------------------------------------------------------

    // The switch or the folder changed: the update the view asks for tries again after a failure.
    function inputChanged() {
        priv.retry = true;
    }

    // Called in each scheduler update: with the camera the view is at or flies to, the view's size in device
    // pixels and the tiles' folder (a URL ending in "/"), or with the camera null while no tiles are wanted.
    // A move wins over a window that has just been loaded, whose tiles are dropped.
    function commit(camera: var, width: real, height: real, base: string) {
        if (priv.retry && priv.failed) {
            // From the start: a column still drawn from before the failure goes too.
            priv.failed = false;
            root.leave();
        }
        priv.retry = false;
        if (camera === null || priv.failed) {
            if (priv.win !== null)
                root.leave();
            return;
        }
        const current = base === priv.base ? priv.win : null;
        const win = Detail.windowFor(Detail.detailTarget(camera, width, height), current);
        if (current === null || win.col !== current.col || win.row !== current.row)
            root.move(win, base);
        else if (priv.loaded)
            root.show();
    }

    // --- Windows ------------------------------------------------------------------------------

    function leave() {
        root.dropLoads();
        priv.win = null;
        root.releaseDrawn(-1);
    }

    function move(win: var, base: string) {
        root.dropLoads();
        const kept = base === priv.base ? root.keptColumn(win) : -1;
        priv.win = win;
        priv.base = base;
        root.releaseDrawn(kept);
        root.proceed();
    }

    // Takes the next step towards the window wanted, if nothing is awaited: the look into the folder, then,
    // with room, the files.
    function proceed() {
        if (priv.win === null || priv.failed || priv.requested || priv.folder !== null || priv.releaseStage !== 0)
            return;
        if (!priv.folderFound)
            root.lookIntoFolder();
        else if (root.room)
            root.requestTiles();
    }

    // The column of the window win whose two tiles are drawn, -1 for none.
    function keptColumn(win: var): int {
        for (const col of [win.col, (win.col + 1) % Detail.COLUMNS])
            if ([win.row, win.row + 1].every(row => root.slots().some(s => s.drawn && s.col === col && s.row === row)))
                return col;
        return -1;
    }

    // Releases the tiles drawn but those of the column kept (-1 for all) and, if any went, waits for the
    // frame that gives them up.
    function releaseDrawn(kept: int) {
        const leaving = root.slots().filter(s => s.drawn && s.col !== kept);
        leaving.forEach(s => root.release(s));
        priv.complete = false;
        priv.shownWindow = kept >= 0 ? Qt.vector4d(kept, 1, priv.win.row, 1) : Qt.vector4d(0, 0, 0, 0);
        if (leaving.length > 0)
            root.awaitFrame();
    }

    // Waits for a frame that sees what has just been released. The window is asked for it, because the globe's
    // effect may be hidden.
    function awaitFrame() {
        priv.releaseStage = 1;
        if (root.Window.window)
            root.Window.window.update();
    }

    onRoomChanged: if (root.room && priv.win !== null) root.awaitFrame()

    function show() {
        for (const s of root.slots()) {
            s.day.parent = root;
            s.night.parent = root;
            s.drawn = true;
        }
        priv.loaded = false;
        priv.tileTexels = Qt.vector4d(priv.slot0.day.sourceSize.width - 2 * Detail.DAY_GUTTER, Detail.DAY_GUTTER,
            priv.slot0.night.sourceSize.width - 2 * Detail.NIGHT_GUTTER, Detail.NIGHT_GUTTER);
        priv.shownWindow = Qt.vector4d(priv.win.col, 2, priv.win.row, 1);
        priv.complete = true;
        priv.windowsShown += 1;
    }

    // Empties a slot and takes its Images out of the window.
    function release(s: TileSlot) {
        s.drawn = false;
        s.col = -1;
        s.row = -1;
        s.day.source = "";
        s.night.source = "";
        s.day.parent = null;
        s.night.parent = null;
    }

    // The frame that gives released textures up, in the same steps as EarthView.qml's body change, connected only
    // while it is awaited. afterAnimating is emitted on the GUI thread right before the frame's synchronisation,
    // which therefore sees the release; the other two come from the render thread, queued in their order. A
    // synchronisation or a swap of an earlier frame is delivered before this frame's afterAnimating and not taken.
    Connections {
        target: priv.releaseStage > 0 ? root.Window.window : null
        function onAfterAnimating() {
            if (priv.releaseStage === 1)
                priv.releaseStage = 2;
        }
        function onAfterSynchronizing() {
            if (priv.releaseStage === 2)
                priv.releaseStage = 3;
        }
        function onFrameSwapped() {
            if (priv.releaseStage !== 3)
                return;
            priv.releaseStage = 0;
            root.proceed();
        }
    }

    // --- Loading ------------------------------------------------------------------------------

    function lookIntoFolder() {
        if (priv.folderComponent === null)
            priv.folderComponent = Qt.createComponent("DetailFolder.qml");
        if (priv.folderComponent.status !== Component.Ready) {
            root.fail("the tiles' folder cannot be read: " + priv.folderComponent.errorString().trim());
            return;
        }
        priv.folder = priv.folderComponent.createObject(root, { folder: priv.base, files: Detail.folderFiles() });
        root.folderStateChanged();
    }

    Connections {
        target: priv.folder
        function onStateChanged() {
            root.folderStateChanged();
        }
    }

    function folderStateChanged() {
        const folder = priv.folder;
        if (folder === null || folder.state === "")
            return;
        priv.folder = null;
        const state = folder.state, present = folder.present;
        folder.destroy();
        if (state === "complete") {
            // The view may make room at once: a fine picture that has not been drawn needs no update.
            priv.folderFound = true;
            root.proceed();
        } else if (state === "unreadable")
            root.fail("the tiles' folder " + priv.base + " cannot be listed");
        else
            root.fail(state === "missing" ? "" : "only " + present + " of the " + Detail.folderFiles().length + " tiles are in " + priv.base);
    }

    // Requests the tiles of the window that are not drawn already.
    function requestTiles() {
        priv.requested = true;
        for (const tile of Detail.tilesOf(priv.win)) {
            const s = root.slots()[tile.slot];
            if (s.drawn)
                continue;
            s.col = tile.col;
            s.row = tile.row;
            s.day.source = priv.base + Detail.tileFile("day", tile.col, tile.row);
            s.night.source = priv.base + Detail.tileFile("night", tile.col, tile.row);
            priv.filesRequested += 2;
        }
    }

    function tileStatusChanged(s: TileSlot, image: Image) {
        if (s.col < 0 || s.drawn)
            return;
        if (image.status === Image.Error) {
            root.fail("the tile " + image.source + " cannot be read");
            return;
        }
        if (priv.loaded || !root.slots().every(t => t.day.status === Image.Ready && t.night.status === Image.Ready))
            return;
        if (!root.sizesFit()) {
            root.fail("the tiles in " + priv.base + " are not all of one size");
            return;
        }
        priv.loaded = true;
        root.shownChanged();
    }

    // Whether the four day tiles are squares of one size with room for more than their gutters, and the four
    // night tiles too.
    function sizesFit(): bool {
        const fits = (images, gutter) => images.every(i => i.sourceSize.width === images[0].sourceSize.width
            && i.sourceSize.height === i.sourceSize.width && i.sourceSize.width > 2 * gutter);
        return fits(root.slots().map(s => s.day), Detail.DAY_GUTTER) && fits(root.slots().map(s => s.night), Detail.NIGHT_GUTTER);
    }

    // Gives the coming window up: the look into the folder and the tiles loading or loaded but not drawn.
    // They have no texture and no window, so nothing is drawn for it.
    function dropLoads() {
        const folder = priv.folder;
        priv.folder = null;
        if (folder !== null)
            folder.destroy();
        priv.loaded = false;
        priv.folderFound = false;
        priv.requested = false;
        root.slots().filter(s => s.col >= 0 && !s.drawn).forEach(s => root.release(s));
    }

    // The folder cannot be used: one warning (none for a missing folder, reason ""), and an update only if the
    // fine picture is not held, which that update asks for once no tile is drawn any more.
    function fail(reason: string) {
        priv.failed = true;
        root.dropLoads();
        if (reason !== "")
            console.warn("DetailTiles: " + reason + "; the 8K maps are shown instead");
        if (root.room)
            root.shownChanged();
    }
}
