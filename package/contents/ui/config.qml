// SPDX-License-Identifier: MIT
// The settings page of Earth Live, shown by Plasma in the desktop's "Desktop and Wallpaper"
// dialog and in System Settings → Screen Locking → Appearance. Both hosts hand the page one
// cfg_<Entry> property per entry of contents/config/main.xml (group General) and read it back:
// the desktop dialog copies the cfg_ values into the configuration on Apply/OK, the screen
// locker's page writes each change at once and writes the configuration's changes (its Defaults
// button) back into the cfg_ properties. So every control shows a cfg_ value and changes it only
// on user input; the write rules are in settingslogic.mjs. The page makes no network request,
// has no timer and no scroll view of its own (both hosts scroll), and imports no Plasma module
// (the screen locker's settings host provides none). The sections, top to bottom: Body (what the
// wallpaper shows), View, Place, Motion, Clouds, Display and About; each section shows what applies
// to the body shown. See docs/settings.md.
import QtQuick
import QtQuick.Layouts
import "settings" as Settings

ColumnLayout {
    id: page

    // Handed over by the hosts (unused by the page; declared so the hosts can set them).
    property var configDialog
    property var wallpaperConfiguration
    // The form layouts of the sections, for the desktop dialog's label alignment
    // (Kirigami.FormLayout twinFormLayouts).
    readonly property var formLayout: [bodySection, viewSection, placeSection, motionSection, cloudsSection,
        displaySection, aboutSection]
    signal configurationChanged()

    // One property per configuration entry, with the defaults of main.xml.
    property string cfg_Motion: "fixed"
    // The body shown (the Body section).
    property string cfg_Body: "earth"
    // The last place per body other than the Earth, as JSON (docs/place.md): written by the Place
    // section's body places and coordinates while another body is shown, no control of its own.
    property string cfg_BodyPlaces: ""
    property string cfg_View: "wholeEarth"
    property bool cfg_SideViewLeft: false
    property bool cfg_FineTuned: false
    property real cfg_Zoom: 0.62
    property real cfg_Pitch: 0
    property real cfg_Heading: 0
    property real cfg_Tilt: 18
    property real cfg_Fov: 30
    property real cfg_ShiftX: 0
    property real cfg_ShiftY: 0
    property bool cfg_PlaceChosen: false
    property string cfg_PlaceName: "Prague Castle"
    property real cfg_PlaceLatitude: 50.09
    property real cfg_PlaceLongitude: 14.40
    property real cfg_OrbitSpeed: 0.4
    property string cfg_Clouds: "live"
    property bool cfg_FineClouds: true
    property bool cfg_MaximumQuality: false
    property bool cfg_InfoLine: false
    property bool cfg_NightSky: true
    property bool cfg_SkyLabels: false
    property bool cfg_BandAnimation: false
    property bool cfg_SunLiveImage: true
    property int cfg_SunCheckInterval: 30
    property bool cfg_Auroras: true
    property bool cfg_Iss: true
    property bool cfg_IssPath: true
    property bool cfg_DetailTiles: true
    property bool cfg_DebugFrameCounter: false

    // The current values under their entry names, as the sections and settingslogic.mjs read them.
    readonly property var values: ({
            Motion: page.cfg_Motion,
            Body: page.cfg_Body,
            BodyPlaces: page.cfg_BodyPlaces,
            View: page.cfg_View,
            SideViewLeft: page.cfg_SideViewLeft,
            FineTuned: page.cfg_FineTuned,
            Zoom: page.cfg_Zoom,
            Pitch: page.cfg_Pitch,
            Heading: page.cfg_Heading,
            Tilt: page.cfg_Tilt,
            Fov: page.cfg_Fov,
            ShiftX: page.cfg_ShiftX,
            ShiftY: page.cfg_ShiftY,
            PlaceChosen: page.cfg_PlaceChosen,
            PlaceName: page.cfg_PlaceName,
            PlaceLatitude: page.cfg_PlaceLatitude,
            PlaceLongitude: page.cfg_PlaceLongitude,
            OrbitSpeed: page.cfg_OrbitSpeed,
            Clouds: page.cfg_Clouds,
            FineClouds: page.cfg_FineClouds,
            MaximumQuality: page.cfg_MaximumQuality,
            InfoLine: page.cfg_InfoLine,
            NightSky: page.cfg_NightSky,
            SkyLabels: page.cfg_SkyLabels,
            BandAnimation: page.cfg_BandAnimation,
            SunLiveImage: page.cfg_SunLiveImage,
            SunCheckInterval: page.cfg_SunCheckInterval,
            Auroras: page.cfg_Auroras,
            Iss: page.cfg_Iss,
            IssPath: page.cfg_IssPath,
            DetailTiles: page.cfg_DetailTiles,
            DebugFrameCounter: page.cfg_DebugFrameCounter
        })

    // Applies the entries of writes (entry name → value) to the cfg_ properties.
    function write(writes) {
        for (const key in writes) {
            const name = "cfg_" + key;
            if (name in page)
                page[name] = writes[key];
        }
    }

    spacing: 0

    Settings.BodySection {
        id: bodySection
        Layout.fillWidth: true
        values: page.values
        onWriteRequested: (writes) => page.write(writes)
    }

    Settings.ViewSection {
        id: viewSection
        Layout.fillWidth: true
        values: page.values
        // Labels aligned across the sections, as the desktop dialog aligns its own form with them.
        twinFormLayouts: [bodySection, placeSection, motionSection, cloudsSection, displaySection, aboutSection]
        onWriteRequested: (writes) => page.write(writes)
    }

    Settings.PlaceSection {
        id: placeSection
        Layout.fillWidth: true
        values: page.values
        onWriteRequested: (writes) => page.write(writes)
    }

    Settings.MotionSection {
        id: motionSection
        Layout.fillWidth: true
        values: page.values
        onWriteRequested: (writes) => page.write(writes)
    }

    Settings.CloudsSection {
        id: cloudsSection
        Layout.fillWidth: true
        values: page.values
        onWriteRequested: (writes) => page.write(writes)
    }

    Settings.DisplaySection {
        id: displaySection
        Layout.fillWidth: true
        values: page.values
        onWriteRequested: (writes) => page.write(writes)
    }

    Settings.AboutSection {
        id: aboutSection
        Layout.fillWidth: true
        values: page.values
        onWriteRequested: (writes) => page.write(writes)
    }
}
