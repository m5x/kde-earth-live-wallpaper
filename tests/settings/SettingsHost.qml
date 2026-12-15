// SPDX-License-Identifier: MIT
// Test harness for the settings page: reproduces, function by function, how Plasma's two hosts
// load a wallpaper's config.qml and exchange values with it through cfg_ properties.
//
// - "desktop": plasma-desktop desktoppackage/contents/configuration/
//   ConfigurationContainmentAppearance.qml (Plasma 6.8): loadSourceFile() creates the page once
//   as a temporary object to find which cfg_ keys it has, creates it again with configDialog,
//   wallpaperConfiguration and those initial cfg_ values, and connects every cfg_<Key>Changed to
//   checkUnsavedChanges(); saveConfig() (Apply/OK) copies every cfg_ value into the
//   configuration. The dialog has no Defaults button.
// - "kcm": kscreenlocker kcm/ui/WallpaperConfig.qml (Plasma 6.8): the same initial creation, then
//   every cfg_<Key>Changed writes the value into the configuration at once, and the configuration's
//   valueChanged(key, value) is written back into cfg_<key>. Its Defaults button reaches the page
//   through the configuration: kscreenlocker settings/appearancesettings.cpp defaults() resets the
//   KConfigLoader and emits configChanged, on which kconfig src/qml/kconfigpropertymap.cpp
//   loadConfig() inserts each entry's default and emits valueChanged per entry; defaults() here
//   does that in a shuffled entry order.
//
// The configuration stands in for KConfigPropertyMap: per main.xml entry a value and a
// "<Key>Default" value, keys(), insert() without a signal, and write(), a write from QML, which
// emits valueChanged(key, value) when the value changes. The entries and defaults come from the
// assembled package's contents/config/main.xml (read with XMLHttpRequest; tools/settings-test.sh
// sets QML_XHR_ALLOW_FILE_READ=1).
import QtQuick

Item {
    id: host

    // "desktop" or "kcm".
    property string protocol: "desktop"
    // The page's file and the schema it is configured by.
    property url sourceFile: Qt.resolvedUrl("../../build/package/contents/ui/config.qml")
    property url schemaFile: Qt.resolvedUrl("../../build/package/contents/config/main.xml")
    // Stored values that differ from the defaults when the page is loaded.
    property var initialValues: ({})

    // The loaded page, the schema's entries [{ name, type, defaultValue }], and the desktop
    // dialog's unsaved-changes flag.
    property Item page: null
    property var entries: []
    property bool unsavedChanges: false
    property int configurationChangedCount: 0
    // Writes into the configuration made by the page's own changes (kcm protocol), in order.
    property var mapWrites: []

    // The configuration (KConfigPropertyMap stand-in).
    QtObject {
        id: configuration

        property var store: ({})
        signal valueChanged(string key, var value)

        function keys() {
            return Object.keys(configuration.store);
        }
        function value(key) {
            return configuration.store[key];
        }
        function insert(key, value) {
            configuration.store[key] = value;
        }
        function write(key, value) {
            if (configuration.store[key] === value)
                return;
            configuration.store[key] = value;
            configuration.valueChanged(key, value);
        }
    }

    // The config dialog object both hosts hand over.
    QtObject {
        id: dialog

        property var wallpaperConfiguration: configuration
        property string currentWallpaper: "io.github.m5x.earthlive"
    }

    readonly property QtObject map: configuration

    // --- Schema ---------------------------------------------------------------------------

    function readSchema() {
        const xhr = new XMLHttpRequest();
        xhr.open("GET", host.schemaFile, false);
        xhr.send();
        const text = xhr.responseText;
        const result = [];
        const pattern = /<entry\s+name="([^"]+)"\s+type="([^"]+)"\s*>([\s\S]*?)<\/entry>/g;
        let m;
        while ((m = pattern.exec(text)) !== null) {
            const d = /<default>([\s\S]*?)<\/default>/.exec(m[3]);
            const raw = d ? d[1] : "";
            const value = m[2] === "Bool" ? raw === "true" : m[2] === "Double" || m[2] === "Int" ? Number(raw) : raw;
            result.push({ name: m[1], type: m[2], defaultValue: value });
        }
        return result;
    }

    // The documented default of an entry.
    function defaultOf(name) {
        for (const e of host.entries) {
            if (e.name === name)
                return e.defaultValue;
        }
        return undefined;
    }

    // The configuration's entry values as a plain object (no "<Key>Default" keys), as the
    // wallpaper reads them.
    function values() {
        const result = {};
        for (const e of host.entries)
            result[e.name] = configuration.value(e.name);
        return result;
    }

    // --- Loading (both hosts) ------------------------------------------------------------------

    function load() {
        host.entries = host.readSchema();
        for (const e of host.entries) {
            configuration.insert(e.name + "Default", e.defaultValue);
            configuration.insert(e.name, e.name in host.initialValues ? host.initialValues[e.name] : e.defaultValue);
        }
        const component = Qt.createComponent(host.sourceFile);
        if (component.status !== Component.Ready) {
            console.error("SettingsHost: " + component.errorString());
            return null;
        }
        const props = { configDialog: dialog, wallpaperConfiguration: configuration, width: host.width };
        // Both hosts: a temporary instance tells which cfg_ keys the page has.
        const temp = component.createObject(host, props);
        for (const key of configuration.keys()) {
            const cfgKey = "cfg_" + key;
            if (cfgKey in temp)
                props[cfgKey] = configuration.value(key);
        }
        temp.destroy();
        const item = component.createObject(host, props);
        host.page = item;
        if (host.protocol === "desktop")
            host.connectDesktop(item);
        else
            host.connectKcm(item);
        if (item.configurationChanged)
            item.configurationChanged.connect(() => host.configurationChangedCount += 1);
        return item;
    }

    // --- Desktop dialog (ConfigurationContainmentAppearance.qml) -----------------------------

    function connectDesktop(item) {
        for (const key of configuration.keys()) {
            const cfgKey = "cfg_" + key;
            if (cfgKey in item) {
                const changedSignal = item[cfgKey + "Changed"];
                if (changedSignal)
                    changedSignal.connect(host.checkUnsavedChanges);
            }
        }
    }

    function checkUnsavedChanges() {
        const item = host.page;
        host.unsavedChanges = configuration.keys().some(key => {
            const cfgKey = "cfg_" + key;
            if (!(cfgKey in item) || key.startsWith("PreviewImage") || key.endsWith("Default"))
                return false;
            return item[cfgKey] != configuration.value(key) && item[cfgKey].toString() != configuration.value(key).toString();
        });
    }

    // Apply / OK.
    function saveConfig() {
        const item = host.page;
        for (const key of configuration.keys()) {
            if (item["cfg_" + key] !== undefined)
                configuration.write(key, item["cfg_" + key]);
        }
        host.unsavedChanges = false;
    }

    // --- Screen locker settings (WallpaperConfig.qml) ------------------------------------------

    function connectKcm(item) {
        configuration.valueChanged.connect((key, value) => {
            if (item["cfg_" + key] !== undefined)
                item["cfg_" + key] = value;
        });
        const createSignalHandler = key => {
            return () => {
                host.mapWrites.push(key);
                configuration.write(key, item["cfg_" + key]);
                host.configurationChangedCount += 1;
            };
        };
        for (const key of configuration.keys()) {
            const changedSignal = item["cfg_" + key + "Changed"];
            if (changedSignal)
                changedSignal.connect(createSignalHandler(key));
        }
    }

    // The screen locker settings' Defaults button: every entry reset to its default and announced
    // with valueChanged, in a shuffled order (seeded, so a failure repeats).
    function defaults(seed) {
        const order = host.entries.slice();
        let s = seed === undefined ? 7 : seed;
        for (let i = order.length - 1; i > 0; --i) {
            s = (s * 1103515245 + 12345) % 2147483648;
            const j = s % (i + 1);
            const t = order[i];
            order[i] = order[j];
            order[j] = t;
        }
        for (const e of order) {
            configuration.insert(e.name + "Default", e.defaultValue);
            configuration.insert(e.name, e.defaultValue);
            configuration.valueChanged(e.name, e.defaultValue);
        }
    }
}
