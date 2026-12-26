// SPDX-License-Identifier: MIT
// The relief and water map of one EarthView in its two sizes, each in a hidden Image: the fine picture
// (contents/textures/relief-water.ktx) and the small one (relief-water-coarse.ktx), which stands in for it while
// detail tiles are drawn, whose night tiles bring the water themselves. Graphics memory has no room for the fine
// picture and tiles, so the view decides which one is wanted (EarthView.requestRelief()) and this item requests it.
// The picture drawn changes only in commit(), which the view calls in each scheduler update: it draws the picture
// wanted once that is loaded and releases the other, so the globe never waits for the change. While neither is
// drawn, at the start, after another body and after a change of a URL, the globe waits for the picture wanted as it
// does for the day and the night map.
// A picture that cannot be read gives one warning, the other one takes its place, and it is not asked for again
// until retry() or clear().
// See docs/pacing.md "The detail window" and docs/renderer.md "Textures".
pragma ComponentBehavior: Bound

import QtQuick

Item {
    id: root

    // The Image for the shader's sampler: the picture drawn, or, while neither is, the one wanted, or one that never
    // holds a picture. It is always in the window, because Qt cannot use an Image without a window as a texture.
    readonly property Image shown: priv.shown
    readonly property bool ready: priv.shown.status === Image.Ready
    // The fine picture is drawn; and it is loading, loaded or drawn.
    readonly property bool fineDrawn: priv.drawn && priv.shown === root.fineImage
    readonly property bool fineHeld: root.fineImage.source.toString() !== ""
    // The fine picture is wanted, but want() was told that it may not load yet.
    readonly property bool waiting: priv.waiting

    // The picture wanted is loaded, or there is none to draw because it cannot be read: the view asks for one update.
    signal updateWanted()

    // A picture loads without a visual parent while the other one is drawn, so that its arrival asks no window for a
    // frame, and without Qt Quick's pixmap cache, so that a released picture is freed at once.
    component Picture: Image {
        id: picture

        visible: false
        smooth: true
        asynchronous: true
        cache: false
        onStatusChanged: root.pictureStatusChanged(picture)
    }

    readonly property Image fineImage: Picture { objectName: "normalSpecularImage" }
    readonly property Image coarseImage: Picture { objectName: "coarseReliefImage" }

    // Never given a source.
    Image {
        id: noPicture
        visible: false
    }

    QtObject {
        id: priv

        property Image shown: noPicture
        // shown has been drawn, or can be with the next frame that has a globe.
        property bool drawn: false
        // The picture that the next commit() draws once it is loaded, or null.
        property Image wanted: null
        property bool waiting: false
        // The URLs that could not be read.
        property var unreadable: []
    }

    function isUnreadable(map: url): bool {
        return priv.unreadable.includes(map.toString());
    }

    // The small picture (coarse) or the fine one is wanted, or, if that one cannot be read, the other. It is requested
    // unless it is held, the fine one only if mayLoadFine; a picture that is neither wanted nor drawn is given up.
    // Both URLs come with the call, because a binding on a view's changed URL may not have been evaluated yet.
    function want(coarse: bool, mayLoadFine: bool, fineUrl: url, coarseUrl: url) {
        const fine = root.fineImage, small = root.coarseImage;
        const urlOf = image => image === small ? coarseUrl : fineUrl;
        const image = (coarse ? [small, fine] : [fine, small]).find(i => !root.isUnreadable(urlOf(i))) || null;
        const held = image !== null && image.source.toString() !== "";
        priv.wanted = image;
        priv.waiting = image === fine && !held && !mayLoadFine;
        if (!priv.drawn) {
            if (image !== null)
                image.parent = root;
            priv.shown = image !== null ? image : noPicture;
        }
        [fine, small].filter(i => i !== image && i !== priv.shown).forEach(i => root.release(i));
        if (image === null || held || priv.waiting)
            return;
        // A packed pyramid carries its smaller levels itself (EarthView.qml). The flag comes first, because changing
        // it on a loading Image starts the load again.
        image.mipmap = !urlOf(image).toString().endsWith(".ktx");
        image.source = urlOf(image);
    }

    // Called in each scheduler update: draws the picture wanted if it is loaded and releases the other one.
    function commit() {
        const image = priv.wanted, last = priv.shown;
        if (image === null || image.status !== Image.Ready)
            return;
        image.parent = root;
        priv.shown = image;
        priv.drawn = true;
        if (last !== image)
            root.release(last);
    }

    // Releases both pictures and forgets which could not be read.
    function clear() {
        priv.shown = noPicture;
        priv.drawn = false;
        priv.wanted = null;
        priv.waiting = false;
        priv.unreadable = [];
        root.release(root.fineImage);
        root.release(root.coarseImage);
    }

    // The next want() asks again for a picture that could not be read.
    function retry() {
        priv.unreadable = [];
    }

    // Empties an Image and takes it out of the window.
    function release(image: Image) {
        image.source = "";
        image.parent = null;
    }

    function pictureStatusChanged(image: Image) {
        if (image.status === Image.Ready) {
            root.updateWanted();
        } else if (image.status === Image.Error) {
            console.warn("ReliefMap: the picture " + image.source + " cannot be read");
            priv.unreadable = priv.unreadable.concat(image.source.toString());
            if (!priv.drawn) {
                root.updateWanted();
                return;
            }
            // The picture drawn stays.
            priv.wanted = priv.shown;
            root.release(image);
        }
    }
}
