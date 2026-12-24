// SPDX-License-Identifier: MIT
// Proof that Qt Quick imports the package's configuration, flight, place and city-search
// modules and the two data files (the same files the Node tests import) and evaluates them to
// the same answers. Expected values are what the modules return under Node for the shipped
// data. Also measures the city search in Qt's JavaScript engine (V4): the CPU time of this process
// from /proc/self/stat (QML_XHR_ALLOW_FILE_READ=1, set by step (g) of tools/verify.sh), because other
// processes on a loaded host lengthen the real time of a search, not the work in it.
import QtQuick
import QtTest
import "../../package/contents/ui/config.mjs" as Config
import "../../package/contents/ui/flight.mjs" as Flight
import "../../package/contents/ui/place.mjs" as Place
import "../../package/contents/ui/citysearch.mjs" as CitySearch
import "../../package/contents/data/cities.mjs" as Cities
import "../../package/contents/data/default-places.mjs" as DefaultPlaces

TestCase {
    name: "Places"

    // Per-keystroke bound of one query in V4: one 60 Hz frame, milliseconds of CPU time.
    readonly property real queryBudgetMs: 16
    // A clock tick of /proc/self/stat: 1 / USER_HZ (getconf CLK_TCK), which is 100 on Linux.
    readonly property real tickMs: 10

    property var index: null

    function initTestCase() {
        const start = Date.now();
        const cities = CitySearch.parseCities(Cities.CITIES);
        const parsed = Date.now();
        index = CitySearch.buildIndex(cities);
        const built = Date.now();
        compare(cities.length, Cities.SOURCE.count);
        console.log("places: V4 parseCities " + (parsed - start) + " ms, buildIndex " + (built - parsed) + " ms for "
            + cities.length + " cities");
    }

    function test_config() {
        const s = Config.settingsFromValues({ View: "sideView", SideViewLeft: true, PlaceChosen: true, PlaceLatitude: "50.5",
            PlaceLongitude: 190, OrbitSpeed: "fast", Motion: "sun" });
        compare(s.viewId, "sideViewMirrored");
        compare(JSON.stringify(s.camera), JSON.stringify({ zoom: 1.25, pitch: 0, heading: 0, tilt: -20, fov: 30, shiftX: -0.55, shiftY: 0 }));
        compare(JSON.stringify(s.place), JSON.stringify({ chosen: true, name: "", lat: 50.5, lon: -170 }));
        compare(s.orbitSpeed, 0.4);
        compare(s.motion, "sun");
        const hostile = Config.settingsFromValues({ FineTuned: true, Zoom: "abc", Fov: Infinity, Tilt: 1e308 });
        compare(hostile.camera.zoom, 0.62);
        compare(hostile.camera.fov, 30);
        compare(hostile.camera.tilt, 60);
        const safe = Config.safeInputs({ zoom: NaN, fov: 0, placeLon: 190, maxFps: -1 });
        compare(safe.zoom, 0.62);
        compare(safe.fov, 1);
        compare(safe.placeLon, -170);
        compare(safe.maxFps, 30);
    }

    function test_flight() {
        const a = { lat: 0, lon: 0, zoom: 1, pitch: 0, heading: 0, tilt: 0, fov: 30, shiftX: 0, shiftY: 0 };
        const b = Object.assign({}, a, { lon: 180 });
        const offsets = Flight.flightOffsets(a, b);
        compare(Math.abs(offsets.lon), 180);
        const settle = Flight.settleSeconds(offsets);
        verify(Math.abs(settle - Math.log(9000) / 1.6) < 1e-12, "settle " + settle);
        const mid = Flight.flightCamera(b, offsets, 1, settle);
        verify(Math.abs(Math.abs(Flight.flightOffsets(mid, b).lon) - 180 * Math.exp(-1.6)) < 1e-9);
        compare(JSON.stringify(Flight.flightCamera(b, offsets, settle, settle)), JSON.stringify(b));
    }

    function test_defaultPlace() {
        const table = { TIME_ZONES: DefaultPlaces.TIME_ZONES, REGIONS: DefaultPlaces.REGIONS };
        compare(JSON.stringify(Place.defaultPlace({ timeZone: "Europe/Prague", territory: "" }, table)),
            JSON.stringify({ name: "Prague", country: "CZ", lat: 50.09, lon: 14.42, source: "timezone" }));
        compare(Place.defaultPlace({ timeZone: "America/New_York" }, table).name, "New York City");
        compare(Place.defaultPlace({ timeZone: "Etc/UTC", territory: "cz" }, table).source, "region");
        compare(JSON.stringify(Place.defaultPlace({ timeZone: "Etc/UTC", territory: "" }, table)),
            JSON.stringify({ source: "fallback", name: "Prague Castle", country: "CZ", lat: 50.09, lon: 14.40 }));
        compare(Place.territoryOfLocaleName("sr_Latn_RS"), "RS");
        compare(Place.territoryOfLocaleName("C.UTF-8"), null);
        compare(Place.QUICK_PLACES.length, 8);
        compare(Place.QUICK_PLACES[7].lat, -80);
    }

    function test_fold() {
        compare(JSON.stringify(["Zürich", "São Paulo", "Straße", "İstanbul", "Ørsted Æble Œuvre Þingvellir"].map(CitySearch.fold)),
            JSON.stringify(["zurich", "sao paulo", "strasse", "istanbul", "orsted aeble oeuvre thingvellir"]));
    }

    function test_search_data() {
        return [
            { tag: "prague", expected: ["Prague/CZ/1165581"] },
            { tag: "zurich", expected: ["Zürich/CH/415367", "Zürich (Kreis 11)/CH/54260", "Zürich (Kreis 3)/CH/46018",
                    "Zürich (Kreis 9)/CH/44878", "Zürich (Kreis 10)/CH/36216"] },
            { tag: "Łódź", expected: ["Łódź/PL/639890", "Kłodzko/PL/25717", "Aleksandrów Łódzki/PL/20292"] },
            { tag: "koln", expected: ["Köln/DE/1024621", "Porz am Rhein/DE/113415"] },
            { tag: "york", expected: ["York/GB/156135", "York/US/43992", "York University Heights/CA/27593",
                    "New York City/US/8804190", "East New York/US/173198"] },
            { tag: "new y", expected: ["New York City/US/8804190", "New Yekepa/LR/24695", "East New York/US/173198",
                    "West New York/US/53366"] },
            { tag: "é", expected: ["Lagos/NG/15388000", "Johannesburg/ZA/9418183", "Los Angeles/US/3820914",
                    "Ankara/TR/3517182", "Durban/ZA/3338026"] },
            { tag: "praha", expected: ["Prague/CZ/1165581"] },
            { tag: "wien", expected: ["Vienna/AT/1691468", "Wiener Neustadt/AT/50025"] },
            { tag: "münchen", expected: ["Munich/DE/1505005"] }
        ];
    }

    function test_search(data) {
        const results = CitySearch.searchCities(index, data.tag, 5).map(c => [c.name, c.country, c.population].join("/"));
        compare(JSON.stringify(results), JSON.stringify(data.expected));
    }

    // The CPU time of all threads of this process so far, in clock ticks
    // (tests/pacing/tst_isspathcost.qml).
    function cpuTicks() {
        const request = new XMLHttpRequest();
        request.open("GET", "file:///proc/self/stat", false);
        request.send();
        const text = request.responseText;
        const fields = text.slice(text.lastIndexOf(")") + 2).split(" ");
        const ticks = Number(fields[11]) + Number(fields[12]);
        verify(ticks > 0, "no CPU time in /proc/self/stat: \"" + text + "\"");
        return ticks;
    }

    // The mean CPU time of 20 runs of each query lies within the budget: 320 ms, which are 32 ticks. The
    // mean real time is only logged. Each query starts with a finished garbage collection: the engine collects in
    // time slices, on a loaded host over many of them, and one under way when a query starts would add the heap of
    // every test file run before this one to its cost. Garbage the searches make themselves still counts.
    function test_searchTiming() {
        const queries = ["a", "s", "e", "é", "pra", "new y", "zzzzq"];
        const runs = 20;
        const lines = [];
        for (const q of queries) {
            CitySearch.searchCities(index, q);
            gc();
            const before = cpuTicks(), start = Date.now();
            for (let i = 0; i < runs; ++i)
                CitySearch.searchCities(index, q);
            const realMs = (Date.now() - start) / runs, cpuMs = (cpuTicks() - before) * tickMs / runs;
            lines.push(JSON.stringify(q) + " " + cpuMs.toFixed(1) + " ms (real " + realMs.toFixed(2) + " ms)");
            verify(cpuMs <= queryBudgetMs, JSON.stringify(q) + " took " + cpuMs + " ms of CPU time in V4");
        }
        console.log("places: V4 CPU time per query (mean of " + runs + "): " + lines.join(", "));
    }
}
