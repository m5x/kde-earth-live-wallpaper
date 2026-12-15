# Your place

The place under the camera: chosen by the user, or derived offline from the system. Also the
bundled city list, its search and the quick places, which the settings page uses, and the named
places on the other bodies. No network and no
location service are involved ([decisions.md](decisions.md#your-place)).

Files:

- `package/contents/ui/place.mjs`: the default-place lookup with its fallbacks, the territory of a
  locale name, the quick places. Pure; it does not import the table.
- `package/contents/ui/DefaultPlace.qml`: reads the time zone and the region and resolves the default
  place; imports the table `package/contents/data/default-places.mjs`.
- `package/contents/ui/TimeZoneSource.qml`: the time-zone id from Plasma5Support's time engine.
- `package/contents/ui/PlaceReadings.qml`: the typed holder through which the loaded files hand over
  the time-zone id and the place.
- `package/contents/ui/citysearch.mjs`: parsing, index and search of the city list. Pure; it does not
  import the list.
- `package/contents/data/cities.mjs`, `package/contents/data/default-places.mjs`: generated from
  GeoNames by `tools/build-places.mjs` (pure parts in `tools/geonames.mjs`).

## Place configuration

`PlaceChosen`, `PlaceName`, `PlaceLatitude` and `PlaceLongitude` ([camera.md](camera.md#configuration-entries)).
A place counts as chosen only with `PlaceChosen === true` and both coordinates accepted; otherwise
the default place is shown. `WallpaperView` exposes `placeName` and `placeSource` (`chosen`,
`timezone`, `region` or `fallback`) for the info line. Changing the place, or unchoosing it, flies the
camera to the new place ([camera.md](camera.md#camera-flights)).

## Default place

`place.mjs` `defaultPlace({ timeZone, territory }, table)` tries, in order:

1. the table entry for the exact IANA time-zone id (source `timezone`);
2. the table entry for the territory, an ISO 3166-1 alpha-2 code (source `region`);
3. Prague Castle, Czechia, 50.09° N, 14.40° E (source `fallback`).

Unknown ids (`UTC`, `Etc/UTC` and other zones without a city in the table), empty readings and
malformed values fall through to the next step; nothing throws.

`WallpaperView` loads `DefaultPlace.qml` with a `Loader` that is active only while no place is
chosen, so with a chosen place the table is never loaded. Everything below resolves synchronously
while `DefaultPlace` is created, and `WallpaperView` creates the `EarthView` only after that load
has finished (or failed, in which case the fallback applies), so the first frame shows the resolved
place and resolving it causes no flight. No timer, no network and no clock read are involved.

### Time zone: Plasma5Support's time engine

`TimeZoneSource.qml` imports `org.kde.plasma.plasma5support` and connects a `DataSource` to the
`time` engine's `Local` source (interval 0, no polling); the key `Timezone` holds the system's IANA
id. Sources (plasma5support, the version in the dev shell's nixpkgs):

- `src/dataengines/time/timesource.cpp`, `TimeSource::setTimeZone`: for `Local` the id is
  `QTimeZone::systemTimeZoneId()`; the value passes through `i18n()` in the `plasma_engine_time`
  domain, whose catalogs hold only the engine's key names, no zone names.
- `src/declarativeimports/datasource.cpp`, `DataSource::componentComplete` → `setupData` →
  `connectSource`; `src/plasma5support/dataengine.cpp`, `DataEnginePrivate::connectSource` calls
  `dataUpdated` directly when the source already has data, which the new `TimeSource` has. The id is
  therefore there when the `DataSource` completes.
- `src/dataengines/time/timeengine.cpp`, `TimeEngine::init` (posted once when the engine loads):
  listens for KTimeZoned's `timeZoneChanged` on the session bus and for clock skew; a time-zone change
  updates the reading, and the camera flies to the new default place.

`DefaultPlace` loads `TimeZoneSource.qml` through a nested `Loader` and reads the id from its
`PlaceReadings`, never from the loaded item's type, so a missing module cannot break `DefaultPlace`:

- module missing: the `Loader` reports an error and logs `module "org.kde.plasma.plasma5support" is
  not installed`; the region is used;
- engine plugin missing: the reading stays empty and kcoreaddons logs `Could not find plugin
  plasma5support/dataengine/plasma_engine_time`; the region is used.

Observed on the development host (dev shell, `qmltestrunner`): `TZ=America/New_York` gives
`America/New_York` (New York City), `TZ=Etc/UTC` gives `Etc/UTC` (Prague Castle), no `TZ` gives the
host's zone; both failure modes were provoked and fell back to the region. In the Nix build sandbox
(`nix flake check`) the engine reports `UTC`, so the gate shows Prague Castle there.
plasma-workspace (same nixpkgs) does not depend on Plasma5Support, so whether the module and its time
engine are installed next to Plasma 6 depends on the distribution. **To be confirmed on real hardware:** that the module
and the engine load in plasmashell and in `kscreenlocker_greet`, and that the greeter, which runs with
restricted access, still gets the reading (the reading itself needs no D-Bus; only the change
notification does).

### Region: the territory of the system locale

`Qt.locale().name` is `QLocale::system().name()`. On Unix, qtbase
`src/corelib/text/qlocale_unix.cpp` `QSystemLocale::fallbackLocale` takes `LC_ALL`, else
`LC_MESSAGES`, else `LANG`; `C` and `POSIX` stay `C`; otherwise the first entry of `LANGUAGE`
replaces it when it says more or contradicts, and a bare language gets its likely territory.
`place.mjs` `territoryOfLocaleName` takes the last two-letter part (`cs_CZ` → `CZ`, `sr_Latn_RS` →
`RS`, `de_DE@euro` → `DE`; `C`, `POSIX`, `en`, `C.UTF-8`, `es_419` → none).

Observed on the development host: `LANG=cs_CZ.UTF-8` → `cs_CZ`; `LC_ALL=de_AT.UTF-8` → `de_AT`;
`LC_MESSAGES=fr_FR.UTF-8` with `LANG=C.UTF-8` → `fr_FR`; `LANGUAGE=de` with `LANG=C.UTF-8` → `de_DE`;
`LC_NUMERIC` or `LC_TIME` alone leave `C`. The gate runs with `LANG=C.UTF-8`, i.e. no territory.

In a Plasma session, plasma-workspace `startkde/startplasma.cpp` `runStartupConfig` exports `LANG`
and the `LC_*` variables from `plasma-localerc` `[Formats]` and `LANGUAGE` from `[Translations]`, so
the territory follows the formats region unless the first translation language contradicts it.
**To be confirmed on real hardware:** that plasmashell and `kscreenlocker_greet` both see these
variables.

### Candidates not used

- `Qt.formatDateTime(d, "t" | "ttt" | "tttt")` and `Locale.toString`: an abbreviation (`CET`,
  `EST`), the offset (`+01:00`) or a localized name (`Central European Standard Time`,
  `Nordamerikanische Ostküsten-Normalzeit`, `GMT+01:00` under `cs_CZ`), never an IANA id.
- `Date.prototype.getTimezoneOffset`: an offset only. `Intl` is undefined in Qt's JavaScript engine.
- The QML `Locale` type has no territory code; `nativeTerritoryName` is a localized name (`Česko`).
- KI18n's `org.kde.i18n.localeData` offers `Country`, `CountrySubdivision` and `TimeZone` with
  lookups such as `fromAlpha2`, `country` and `fromLocation`, but nothing that reads the system's zone.

### The table

`default-places.mjs` exports `TIME_ZONES` and `REGIONS`, derived from all rows of the same dump as
the city list: for each IANA time zone in the dump, and for each country code, the most populous
city (ties: the lowest GeoNames id), as `[name, country, latitude, longitude]` with the coordinates
rounded to 2 decimals. It covers 356 time zones and 244 countries and is 39 880 bytes.

## City list

`cities.mjs` exports `SOURCE` (URL, dump file, SHA-256, threshold, count, licence, credit) and
`CITIES`, one string with one city per line: name, ASCII name (empty when equal to the name),
country code, latitude, longitude (2 decimals) and population, tab-separated, sorted by population
descending, then GeoNames id. The names are GeoNames' main names, which for some cities are English
exonyms (`Prague`, `Munich`, `Vienna`); native names are GeoNames alternate names and are not
shipped.

| | |
|---|---|
| Dump | `https://download.geonames.org/export/dump/cities15000.zip` |
| SHA-256 | `de2aeaeac5524509a16f7027684829a6e9dae9bc04087703a1bd33f29571e99d` |
| Threshold | population ≥ 20 000 |
| Cities | 27 610 |
| Size | 961 593 bytes |

The threshold is the smallest multiple of 1000 for which the file stays within 1 000 000 bytes,
measured with `--measure`: 19 000 gives 28 715 cities in 1 000 272 bytes, 20 000 fits. The larger
`cities5000.zip` dump gives the same cities at these thresholds, so the smaller dump is used.
qmllint lints the file in about 30 ms.

Only the settings page loads the list: `citysearch.mjs` does not import it, and nothing in the
wallpaper imports `cities.mjs`.

## Search

`citysearch.mjs`:

- `parseCities(text)`: the cities of `CITIES` in file order.
- `fold(text)`: lower case, canonical decomposition with the combining marks removed, the letters
  that do not decompose mapped to base letters (ł→l, ø→o, đ→d, ð→d, ħ→h, ı→i, ß→ss, æ→ae, œ→oe,
  þ→th and a few more), trimmed, inner whitespace collapsed.
- `buildIndex(cities)`: the folded name and ASCII name per city, joined into one text (one city per
  line) for the engine's native string search; the settings page builds it on its first query.
- `searchCities(index, query, limit)`: at most `limit` results (default 20, clamped to 1 … 100); the
  first 64 characters of the query count; an empty query finds nothing. Cities whose folded name or
  ASCII name starts with the folded query come first, then those that contain it; within each group
  by population descending, then folded name, then country. The search walks the matches in
  population order and stops once no later city can rank.

Measured on the shipped list in the runs made for this document: Node builds the index (with
`parseCities`) in 54 to 74 ms and answers each query of the fixed set (`a`, `s`, `e`, `é`, `pra`,
`new y`, `zzzzq`, mean of 20 runs) in at most 0.18 ms; Qt's JavaScript engine (V4, `qmltestrunner`)
parses the list in 60 to 170 ms, builds the index in 110 to 118 ms and answers each query in at
most 0.75 ms. The tests' budget is one 60 Hz frame (16 ms) per query in both engines.

## Quick places

`place.mjs` `QUICK_PLACES`, listed in [decisions.md](decisions.md#your-place): stable ids, English
names (the settings page translates them) and coordinates.

## Places on other bodies

While the Moon or a planet is shown ([camera.md](camera.md#views-for-another-body)), the camera
stands over a place on that body. Each body has upstream's named places (`Planet.places` in
`reference/earth-now/app/main.swift`), in `bodylook.mjs` `BODY_PLACES`; the first is the body's
default. Coordinates are planetocentric, latitude north-positive and longitude east-positive:

| Body | Places (latitude, longitude) |
|---|---|
| Moon | Near Side (0, 0), Apollo 11 (0.67, 23.47), Tycho (−43.3, −11.2), Mare Imbrium (32.8, −15.6), Far Side (0, 180), South Pole (−85, 0) |
| Mercury | Equator (0, 0), Caloris Basin (30.5, −170.2), North Pole (80, 0) |
| Venus | Equator (0, 0), North Pole (75, 0), South Pole (−75, 0) |
| Mars | Valles Marineris (−13.9, −59.2), Olympus Mons (18.65, −133.8), Jezero Crater (18.4, 77.5), Gale Crater (−5.4, 137.8), North Pole (85, 0) |
| Jupiter | Great Red Spot (−20, −47), Equator (0, 0), North Pole (75, 0) |
| Saturn | Ring View (−25, 0), Equator (0, 0), North Pole (78, 0) |
| Uranus | North Pole (75, 0), Equator (0, 0) |
| Neptune | Equator (0, 0), South Pole (−75, 0) |

The settings page shows the shown body's places as buttons and takes coordinates as for the Earth;
there is no city search and no default place for another body ([settings.md](settings.md#place)).
The place names are translatable (`BodyNames.qml`).

The Sun has no places: it looks the same from every side, and the camera stands over its single
place (0, 0), upstream's "Sun" (`bodylook.mjs` `firstPlace("sun")`, [camera.md](camera.md#views-for-the-sun)).
The settings page shows only a note for it, and `BodyPlaces` holds no entry for the Sun.

**`BodyPlaces`** keeps the last place of each body other than the Earth, as a JSON object of body id
to `{ "id", "lat", "lon" }`, for example
`{"mars":{"id":"olympusMons","lat":18.65,"lon":-133.8},"saturn":{"id":"ringView","lat":-25,"lon":0}}`.
`id` is a place id of `BODY_PLACES` or `""` for coordinates. The settings page writes it
(`config.mjs` `bodyPlacesWith`: the other bodies' valid entries kept, in `BODY_IDS` order); it has no
control of its own. `config.mjs` `settingsFromValues` reads the shown body's entry:

- the entry must be a string holding a JSON object, and the body's value an object with numbers
  `lat` and `lon` (finite JSON numbers; strings are rejected); the latitude is
  clamped to [−90, 90] and the longitude wrapped into [−180, 180), so the Moon's Far Side (0, 180) is
  stored and read as (0, −180), the same place;
- an `id` that does not name one of the body's places becomes `""`, the coordinates kept;
- anything else (an empty string, invalid JSON, an array, `null`, a missing body entry, coordinates
  that are not numbers) gives the body's first place.

The Earth's place stays in its own entries (`PlaceChosen`, `PlaceName`, `PlaceLatitude`,
`PlaceLongitude`): showing another body and coming back to the Earth keeps it, and switching bodies
writes nothing but `Body`. While another body is shown, `WallpaperView` resolves no default place.

## Rebuilding the data

```sh
nix develop --command node tools/build-places.mjs --measure   # sizes per threshold
nix develop --command node tools/build-places.mjs             # write both data files
```

The script downloads the dump into the git-ignored `.scratch/geonames/` (a file already there is
reused), prints its SHA-256, extracts it with a minimal ZIP reader (CRC-32 checked) and writes both
files; the same dump bytes give byte-identical files. `DUMP` and `THRESHOLD` at the top of the script
are the shipped choice. Commit the outputs together with `CREDITS.md` (dump and SHA-256), never the
download.

## Tests

- `tests/node/place.test.mjs`: time zone, region and fallback with the shipped table, malformed
  inputs, `territoryOfLocaleName`, the table's entries and the quick places.
- `tests/node/citysearch.test.mjs`: ranking, case and diacritics, bounds, empty queries, ties and the
  timing budget on the shipped list.
- `tests/node/geonames.test.mjs`: the derivation on a synthetic dump
  (`tests/node/fixtures/geonames-sample.txt`) and the shipped files' size, source and rows.
- `tests/qml/tst_places.qml`: Qt Quick loads the modules and both data files, gets Node's answers and
  meets the per-query budget in V4.
- `tests/pacing/tst_wallpaperview.qml`: chosen place without the default-place `Loader`; the default
  place as the first camera, without a flight; the last place per body across body switches, and the
  default place resolved only while the Earth is shown without a chosen place.
- `tests/node/bodylook.test.mjs`: `BODY_PLACES` against upstream's `Planet.places` (count, order,
  coordinates, names); `tests/node/config.test.mjs`: every `BodyPlaces` state and `bodyPlacesWith`.
- `tests/settings/tst_settingspage.qml`: the body's place buttons in upstream's order, the last place
  per body across switches on the page, body coordinates.
