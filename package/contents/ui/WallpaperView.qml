// SPDX-License-Identifier: MIT
// The configured view: turns the wallpaper's configuration (contents/config/main.xml, group
// General) into the EarthView's inputs. Pure Qt Quick (no Plasma imports), so plain Qt Quick
// tools can load it with a plain JavaScript object as the configuration. config.mjs validates
// every entry (docs/camera.md); a change of the view, a fine-tuning value, the place or the
// motion makes the camera fly to the new target; into and out of the ISS views and the Earth & Moon
// view, which place their own cameras, it is a cut. While no place is chosen, DefaultPlace.qml
// (loaded only then) derives one offline (docs/place.md). The EarthView is created once the
// place is known, so the first frame shows it and no flight follows start-up. The info line
// (InfoLine.qml) is loaded above it only while it is switched on, in the area that Plasma's panels leave free
// (freeArea); the EarthView fills the whole item, also under the panels. With another body shown instead
// of the Earth (Body), the camera stands over that body's place (config.mjs bodyPlace: its last place
// in BodyPlaces, else its first place; the Sun's single place (0, 0)), no default place is resolved,
// and a change of the body is a cut; the Earth's place stays in its own entries for when the Earth is
// shown again. With live clouds, the FineClouds entry (on by default) lets the views above zoom 1 load the larger
// cloud map (docs/clouds.md). With the Auroras entry on (its default) the view loads NOAA's aurora forecast while the
// Earth is shown (docs/aurora-data.md), as it loads NASA's live picture of the Sun while the Sun is
// shown (docs/sun-image.md). With the Iss entry on (its default), and in the two ISS views whatever it
// says, the view loads the orbit of the International Space Station from CelesTrak while the Earth is
// shown (docs/iss-data.md), and keeps the last one in issStoreFile when that is set; IssPath (on by default) is
// the station's path. With the Iss entry on, the info
// line also tells the station's next visible pass over the place (EarthView issPass). With the DetailTiles
// entry on (its default) an installed detail pack (DetailPack.qml) gives the Earth's close views their tiles. It is
// looked for once at start-up and each time the entry is switched on, never while it is off.
pragma ComponentBehavior: Bound

import QtQuick
import "config.mjs" as Config
import "place.mjs" as Place
import "sunimage.mjs" as SunImage
import "aurora.mjs" as Aurora
import "issorbit.mjs" as OrbitAgent

Item {
    id: root

    // The configuration: main.qml passes the wallpaper's KConfigPropertyMap, tests a plain
    // object. Held as `var` (libplasma declares KConfigPropertyMap opaque); each entry is read
    // in the binding below, so a change of any entry re-evaluates it.
    property var configuration: null
    // Test input: the URL of the Sun's live image ("" = EarthView's default, NASA's server). Tests
    // point it at a closed loopback port; the wallpaper leaves it empty.
    property string sunImageUrl: ""
    // Test input: the URL of the aurora forecast ("" = EarthView's default, NOAA's server). Tests point
    // it at 127.0.0.1; the wallpaper leaves it empty.
    property string auroraUrl: ""
    // Test input: the URL of the ISS's orbit ("" = EarthView's default, CelesTrak's server). Tests point
    // it at 127.0.0.1; the wallpaper leaves it empty.
    property string issUrl: ""
    // The file that keeps the last orbit between two starts and for the lock screen (IssStore.qml); empty, the
    // default, for none: nothing is read or written then. main.qml sets it, so only the installed wallpaper
    // stores anything. Set it when the wallpaper is created and do not change it.
    property url issStoreFile
    // The part of this item that no panel covers, in its coordinates, for the info line; empty, the default,
    // means unknown (main.qml sets it from Plasma; the lock screen has none).
    property rect freeArea
    // Where the info line goes: the free area inside this item, or the whole item when nothing of it is
    // inside (unknown, or Plasma's screen and this item have different sizes for a moment).
    readonly property rect infoLineArea: {
        const left = Math.max(0, root.freeArea.x);
        const top = Math.max(0, root.freeArea.y);
        const right = Math.min(root.width, root.freeArea.x + root.freeArea.width);
        const bottom = Math.min(root.height, root.freeArea.y + root.freeArea.height);
        return right > left && bottom > top ? Qt.rect(left, top, right - left, bottom - top)
            : Qt.rect(0, 0, root.width, root.height);
    }

    // The validated settings (config.mjs settingsFromValues).
    readonly property var settings: {
        const c = root.configuration;
        return Config.settingsFromValues(c ? {
            Body: c.Body,
            BodyPlaces: c.BodyPlaces,
            View: c.View,
            SideViewLeft: c.SideViewLeft,
            FineTuned: c.FineTuned,
            Zoom: c.Zoom,
            Pitch: c.Pitch,
            Heading: c.Heading,
            Tilt: c.Tilt,
            Fov: c.Fov,
            ShiftX: c.ShiftX,
            ShiftY: c.ShiftY,
            PlaceChosen: c.PlaceChosen,
            PlaceName: c.PlaceName,
            PlaceLatitude: c.PlaceLatitude,
            PlaceLongitude: c.PlaceLongitude,
            OrbitSpeed: c.OrbitSpeed,
            Motion: c.Motion,
            FineClouds: c.FineClouds,
            MaximumQuality: c.MaximumQuality,
            InfoLine: c.InfoLine,
            NightSky: c.NightSky,
            SkyLabels: c.SkyLabels,
            BandAnimation: c.BandAnimation,
            SunLiveImage: c.SunLiveImage,
            SunCheckInterval: c.SunCheckInterval,
            Auroras: c.Auroras,
            Iss: c.Iss,
            IssPath: c.IssPath,
            DetailTiles: c.DetailTiles
        } : null);
    }

    // The detail tiles: whether they are wanted, and the folder of the installed pack ("" without one). The folder
    // follows the bool, not settings, which is a new object after every change of any entry: a new lookup would
    // drop the tiles shown when the pack has been removed meanwhile.
    readonly property bool detailTiles: root.settings.detailTiles
    readonly property url detailTileBase: root.detailTiles ? detailPack.tileBase() : ""

    // The default place while none is chosen (DefaultPlace.qml; place.mjs FALLBACK_PLACE when
    // it failed to load), and the place shown.
    readonly property var defaultPlace: defaultPlaceLoader.status === Loader.Ready && readings.place
        ? readings.place : Place.defaultPlace(null, null)
    readonly property var place: root.settings.place.chosen ? root.settings.place : root.defaultPlace
    // The place the camera stands over: the place for the Earth, the body's place otherwise.
    readonly property var cameraPlace: root.settings.body === Config.DEFAULT_BODY ? root.place : root.settings.bodyPlace
    // Read-only, for the info line: the place's name and where it comes from ("chosen",
    // "timezone", "region" or "fallback").
    readonly property string placeName: root.place.name
    readonly property string placeSource: root.settings.place.chosen ? "chosen" : root.place.source

    // True once the place is known: another body's place, the Earth's chosen place, or the default
    // place loaded (or failed to load).
    readonly property bool placeKnown: root.settings.body !== Config.DEFAULT_BODY || root.settings.place.chosen
        || defaultPlaceLoader.status === Loader.Ready || defaultPlaceLoader.status === Loader.Error

    QtObject {
        id: priv

        // Latched true when the place is first known; creates the EarthView.
        property bool started: false
    }

    onPlaceKnownChanged: if (root.placeKnown) priv.started = true
    Component.onCompleted: {
        // DefaultPlace writes its place into the readings; set as an initial property, so the
        // place is there when the (synchronous) load returns.
        defaultPlaceLoader.setSource(Qt.resolvedUrl("DefaultPlace.qml"), { readings: readings });
        if (root.placeKnown)
            priv.started = true;
    }

    PlaceReadings {
        id: readings
    }

    DetailPack {
        id: detailPack
    }

    // Opens its file only when the ISS's orbit is wanted (EarthView issStore).
    IssStore {
        id: orbitStore
        file: root.issStoreFile
    }

    // Active only while the Earth is shown and no place is chosen. Synchronous: DefaultPlace resolves
    // while it is created (no asynchronous source).
    Loader {
        id: defaultPlaceLoader
        objectName: "defaultPlaceLoader"
        active: root.settings.body === Config.DEFAULT_BODY && !root.settings.place.chosen
    }

    Loader {
        id: viewLoader
        objectName: "earthViewLoader"
        anchors.fill: parent
        active: priv.started
        sourceComponent: earthViewComponent
    }

    // The info line (InfoLine.qml), loaded only while it is switched on; above the view, clear of the panels.
    Loader {
        id: infoLineLoader
        objectName: "infoLineLoader"
        x: root.infoLineArea.x
        y: root.infoLineArea.y
        width: root.infoLineArea.width
        height: root.infoLineArea.height
        active: root.settings.infoLine && viewLoader.item !== null
        sourceComponent: infoLineComponent
    }

    Component {
        id: infoLineComponent

        InfoLine {
            objectName: "infoLine"
            placeName: root.placeName
            placeSource: root.placeSource
            minuteMs: viewLoader.item ? (viewLoader.item as EarthView).minuteMs : NaN
            liveCloudsShown: viewLoader.item ? (viewLoader.item as EarthView).liveCloudsShown : false
            sunLiveImageShown: viewLoader.item ? (viewLoader.item as EarthView).sunLiveImageShown : false
            issPass: viewLoader.item ? (viewLoader.item as EarthView).issPass : null
            // issLive is false outside the ISS views too, where nothing claims a live position.
            issNotLive: viewLoader.item ? (viewLoader.item as EarthView).shownIssView !== "" && !(viewLoader.item as EarthView).issLive : false
            // The body drawn as of the last scheduler update, so that the line changes with the picture.
            body: viewLoader.item ? (viewLoader.item as EarthView).shownBody : "earth"
            // The motion of the picture (fromEarth: the body's state with the light-time).
            motion: viewLoader.item ? (viewLoader.item as EarthView).effectiveMotion : "fixed"
        }
    }

    Component {
        id: earthViewComponent

        EarthView {
            id: earthView
            objectName: "earthView"

            body: root.settings.body
            view: root.settings.viewId
            zoom: root.settings.camera.zoom
            pitch: root.settings.camera.pitch
            heading: root.settings.camera.heading
            tilt: root.settings.camera.tilt
            fov: root.settings.camera.fov
            shiftX: root.settings.camera.shiftX
            shiftY: root.settings.camera.shiftY
            lat: root.cameraPlace.lat
            lon: root.cameraPlace.lon
            motion: root.settings.motion
            bandAnimation: root.settings.bandAnimation
            orbitSpeed: root.settings.orbitSpeed
            maxFps: root.settings.maxFps
            minuteTicks: root.settings.infoLine
            nightSky: root.settings.nightSky
            skyLabels: root.settings.skyLabels
            cloudMode: root.configuration && root.configuration.Clouds ? root.configuration.Clouds : "live"
            fineClouds: root.settings.fineClouds
            sunLiveImage: root.settings.sunLiveImage
            sunCheckIntervalMin: root.settings.sunCheckIntervalMin
            sunImageUrl: root.sunImageUrl !== "" ? root.sunImageUrl : SunImage.IMAGE_URL
            auroras: root.settings.auroras
            auroraUrl: root.auroraUrl !== "" ? root.auroraUrl : Aurora.OVATION_URL
            iss: root.settings.iss
            issPath: root.settings.issPath
            issUrl: root.issUrl !== "" ? root.issUrl : OrbitAgent.ORBIT_URL
            issStore: root.issStoreFile.toString() !== "" ? orbitStore : null
            detailTiles: root.detailTiles
            detailTileBase: root.detailTileBase
            debugFrameCounter: root.configuration ? root.configuration.DebugFrameCounter === true : false
        }
    }
}
