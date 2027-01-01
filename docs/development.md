# Development

Everything needed to build and check Earth Live comes from the repository's Nix flake. Nothing is
installed with apt or another system package manager.

## Prerequisites

- Nix with flakes enabled.
- A git checkout of this repository. Nix flake commands read the flake source from git, so they
  see only files that are tracked or staged: run `git add` on new files before `nix build` or
  `nix flake check`.

## Dev shell

```sh
nix develop
```

The shell provides Qt 6 (`qml`, `qmllint`, `qmltestrunner`), `qsb` from Qt Shader Tools,
`kpackagetool6`, the Plasma, Kirigami, KI18n, KCMUtils, KSvg and Plasma5Support QML modules, Mesa
(llvmpipe), Xvfb (`xvfb-run`), `glxinfo`, ImageMagick (`magick`), GNU gettext (`xgettext`,
`msginit`, `msgen`, `msgfilter`, `msgfmt`) and Node.js. The real Plasma hosts, plasmashell and the lock screen's
greeter, are not on `PATH`: `EARTHLIVE_PLASMA_HOST` names a directory with them, from which `tools/plasma-host.sh` starts
them ([Plasma hosts](#plasma-hosts)). The shell also sets the environment the gate relies
on: `QML_IMPORT_PATH` and `QT_PLUGIN_PATH` for those modules, the Mesa/glvnd variables that select
llvmpipe, `QSG_RHI_BACKEND=opengl`, `LANG=C.UTF-8`, `FONTCONFIG_FILE` (DejaVu fonts only, with fixed
rules and none of the host's fonts or `/etc/fonts`, so text renders the same everywhere), `EARTHLIVE_KI18N_QML_LIBRARY` (KI18n's QML library, preloaded by the
UI tests, see [Settings page](#settings-page)) and `EARTHLIVE_TEST_LOCALE_ARCHIVE` (a glibc locale
archive with `de_DE.UTF-8`, for the translation test). The dev shell and the gate check share one
tool list and one environment in `flake.nix`.

The flake has a second shell, `.#water-map`, with Python (numpy, SciPy, Pillow, GDAL, numba) and `curl`. Only
`tools/build-water-map.sh`, which rebuilds the exact water map by hand, needs it ([Textures](#textures)); the dev shell, the
gate and CI have no Python.

Kirigami comes from the unwrapped package (`kdePackages.kirigami.unwrapped`): the wrapper has no QML
directory of its own. It is listed before libplasma, because libplasma also installs a directory
`org/kde/kirigami` (a Kirigami style) and Kirigami takes the first `QML_IMPORT_PATH` entry containing
`org/kde/kirigami` as the root of its own files (kirigami `src/platform/styleselector.cpp`,
`StyleSelector::installRoot`); in the other order every form layout logs `qmlRegisterType requires
absolute URLs`.

Any command can run in the shell without entering it: `nix develop --command <command>`.

## Verification gate

```sh
nix develop --command tools/verify.sh
```

Every change must pass the gate. Its steps:

- **(a) Shaders:** `tools/build.sh` assembles the package and compiles every shader with `qsb`.
- **(b) Credits:** `node tools/check-credits.mjs CREDITS.md build/package/contents/textures
  build/package/contents/data` lists every file in the built package's texture and data directories
  and fails, naming each offender, when `CREDITS.md` does not name it as
  `contents/<directory>/<path>`, or when a directory is missing or empty.
- **(c) Lint:** `qmllint -E -W 0` on every `.qml` and `.mjs` file under `package/`. `-E` uses
  `QML_IMPORT_PATH`; `-W 0` turns every warning, including unresolved imports, into a failure.
- **(d) Package:** `tools/check-metadata.mjs` validates `package/metadata.json`, then
  `kpackagetool6` installs the built package into a scratch data directory and the gate checks that
  the installed package lists the plugin and contains the metadata, the configuration schema
  (`contents/config/main.xml`), the QML files (`main.qml`, `WallpaperView.qml`, `EarthView.qml`,
  `RedrawScheduler.qml`, `CloudLayer.qml`, `SunImageLayer.qml`, `DetailTiles.qml`, `DetailFolder.qml`, `DetailPack.qml`, `ReliefMap.qml`, `DefaultPlace.qml`, `TimeZoneSource.qml`,
  `IssOrbit.qml`, `IssStore.qml`, `IssLayer.qml`, `IssModel.qml`, `PlaceReadings.qml`, `InfoLine.qml`, `NightSky.qml`, `StarField.qml`, `MilkyWay.qml`,
  `SkyLabels.qml`, `SkyBodies.qml`, `SkyBodyNames.qml`), the settings page (`config.qml` and the six
  section files in `contents/ui/settings/`), the astronomy, sky, sky-layout, sky-bodies, shadow,
  Earth & Moon, ISS (`sgp4.mjs`, `iss.mjs`, `isspasses.mjs`, `issorbit.mjs`), body-look, camera, pacing, clouds, cloud-packer, cloud-worker,
  detail-window, Sun-image, config, flight, place, city-search, settings-logic and info-line modules, the
  generated sky names (`contents/ui/SkyNames.qml`), the
  six data files (`contents/data/cities.mjs`, `contents/data/default-places.mjs`,
  `contents/data/sky-labels.mjs`, `contents/data/sky-tables.mjs`, `contents/data/moon-series.mjs`,
  `contents/data/iss-model.mjs`), the mesh of the station's model (`contents/textures/iss-model.png`), the
  day map, the night map, the two relief-and-water pictures (`contents/textures/relief-water.ktx`,
  `contents/textures/relief-water-coarse.ktx`), the bundled cloud map, the night-sky textures
  (`contents/textures/star-table.png`, `contents/textures/sky-lines.png`, `contents/textures/milkyway.ktx`), the Moon map
  (`contents/textures/moon-sky.jpg`), the maps of the other bodies (`contents/textures/planets/`:
  `moon.jpg`, `mercury.jpg`, `venus.jpg`, `mars.jpg`, `jupiter.jpg`, `saturn.jpg`, `uranus.jpg`,
  `neptune.jpg` and `saturn-ring.png`) and one `.qsb` per shader source.
- **(e) Render:** `tools/render-test.sh`, the headless render tests described below.
- **(f) Node tests:** `node --test` over `tests/node/**/*.test.mjs`. `tests/node/shaders.test.mjs` reads the built
  shaders ([qsb targets](#qsb-targets)).
- **(g) QML tests:** `qmltestrunner -input tests/qml` with `QT_QPA_PLATFORM=offscreen` and KI18n's
  QML library preloaded ([Settings page](#settings-page)). These tests are non-visual, so the
  offscreen platform suffices. A failing test and a test file that does not load (for example a
  broken import) both fail the step.
- **(h) Pacing:** `tools/pacing-test.sh`, the headless pacing tests described below.
- **(i) Live data:** `tools/clouds-test.sh`, the live-cloud, live Sun image, live aurora and live ISS
  orbit tests against a loopback server described below.
- **(j) Settings:** `tools/settings-test.sh`, the settings page and translation tests described
  below.
- **(k) README pictures:** `tools/readme-pictures.sh` regenerates the pictures of `README.md` and
  compares them byte for byte with the committed ones ([README pictures](#readme-pictures)).
- **(l) Detail pack:** `tools/detail-pack-test.sh` builds a small detail pack from generated tiles,
  installs it with `kpackagetool6` into a scratch data directory, checks that it is found, survives
  a reinstallation of the wallpaper and is gone after its removal, that a pack whose night tiles are BC1 is refused, and runs
  the wallpaper with the pack in each of its states ([The detail pack](#the-detail-pack)).
- **(m) Plasma hosts:** `tools/plasma-host-test.sh` runs the installed package in plasmashell on two screens and in the
  lock screen's greeter, and fails when it does not run on every screen, a message names one of its files, or the info
  line is not clear of plasmashell's panel ([Plasma hosts](#plasma-hosts)).

Step (a) runs first; when it fails, the gate stops, because most other steps read `build/package`.
Step (g) then runs alone: `tests/qml/tst_places.qml` measures the CPU time of city searches against a per-keystroke
budget ([place.md](place.md#search)), and the caches of a CPU shared with the other steps would still enter it. The test
reads that time from `/proc/self/stat` with `XMLHttpRequest`, for which the step sets `QML_XHR_ALLOW_FILE_READ=1`. Steps (b) to (f) and (h) to
(m) then run concurrently: none of them writes anything another one reads, each headless step starts
its own X server and uses its own scratch `HOME` and XDG directories under `build/scratch/`. The
waits for frames, simulated minutes and settling flights that make up most of the headless steps'
time therefore overlap; the longest steps, (e), (h) and (i), set the gate's duration. Each step's output goes to
`build/gate/<step>.log` (for example `build/gate/h.log`). The gate prints the steps in order (a) to
(m): for each, the header `==> (<step>) …`, the step's full output and a status line,
`(<step>) PASS (<seconds>s)` or `(<step>) FAIL (status <n>, <seconds>s)`. Every step runs to the
end even when another one fails; the gate then exits non-zero with
`gate: FAIL: failed steps: (<step>) … (<seconds>s)`, naming every failed step. When all pass it ends
with `gate: PASS (<seconds>s)`. An interrupt or termination of the gate stops every running step
together with everything it started (X servers, test runners, the loopback server): each step runs
in its own process group, and the gate signals the groups. On this project's 16-CPU development host,
with other work running on it, the gate measured 729 s; the render step (e) takes nearly all of it, and
steps (h), (i) and (m) 199 s, 508 s and 75 s.

A single step runs alone with its own command in the dev shell (for (b) to (d), the commands in the
list above); every step but (c) and (g) needs `build/package` from `tools/build.sh` first:

```sh
nix develop --command bash -c 'tools/build.sh && tools/render-test.sh'      # (e)
nix develop --command bash -c "tools/build.sh && node --test 'tests/node/**/*.test.mjs'"   # (f)
nix develop --command bash -c 'LD_PRELOAD="$EARTHLIVE_KI18N_QML_LIBRARY" QT_QPA_PLATFORM=offscreen QML_XHR_ALLOW_FILE_READ=1 qmltestrunner -input tests/qml'   # (g)
nix develop --command bash -c 'tools/build.sh && tools/pacing-test.sh'      # (h), every pacing file
nix develop --command bash -c 'tools/build.sh && tools/pacing-test.sh tests/pacing/tst_flight.qml'
nix develop --command bash -c 'tools/build.sh && tools/clouds-test.sh'      # (i)
nix develop --command bash -c 'tools/build.sh && tools/settings-test.sh'    # (j)
nix develop --command bash -c 'tools/build.sh && tools/readme-pictures.sh'  # (k)
nix develop --command bash -c 'tools/build.sh && tools/detail-pack-test.sh' # (l)
nix develop --command bash -c 'tools/build.sh && tools/plasma-host-test.sh' # (m)
```

The gate reads the working tree directly, including files not yet tracked by git, writes only below
`build/`, and needs no network access once the dev shell is realised: the live-cloud and live Sun
image tests talk only to a server on 127.0.0.1 that the gate starts itself, the settings test's views in `live` mode and
the wallpapers of `tests/clouds/tst_cloudswallpaper.qml` start paused and have their live maps at 127.0.0.1 before they run, the cloud cases of
`tests/pacing/tst_iss.qml` use the pacing run's loopback server, and every
other view in the tests has its cloud mode set to `off` or `bundled`, so no test can reach the real
cloud server. A bare `EarthView` has the Sun's live image off; every test that creates a
`WallpaperView` pins `SunLiveImage: false` in its configuration or points `WallpaperView.sunImageUrl`
at 127.0.0.1, so no test can reach `sdo.gsfc.nasa.gov` either. No test reaches `services.swpc.noaa.gov`: the
aurora agent's tests use 127.0.0.1 URLs and answer them themselves, the aurora worker's test fakes
`XMLHttpRequest`, the QML test of the aurora module asks only a refused loopback port, and the
aurora layer's tests (the live aurora tests and the pacing run's `tests/pacing/tst_aurora.qml`) talk
only to a loopback server on 127.0.0.1 that their script starts, or set a local grid picture with a
refused loopback port as `auroraUrl`; a bare `EarthView` has the auroras off, and every test that
creates a `WallpaperView` pins `Auroras: false` in its configuration or points
`WallpaperView.auroraUrl` at 127.0.0.1 (`tests/pacing/tst_wallpaperview.qml` and
`tests/settings/tst_settingspage.qml` use the refused port `http://127.0.0.1:9/…`,
`tests/clouds/tst_aurorawallpaper.qml` the loopback server). No test reaches `celestrak.org`: the orbit
agent's Node tests use 127.0.0.1 URLs and answer them themselves, a bare `EarthView` has `iss` off and
`issWanted` off outside the ISS views. A `WallpaperView` with the default configuration asks for the orbit once it is
shown, so every test that creates one pins `Iss: false` in its configuration and shows no ISS view, or points
`WallpaperView.issUrl` at 127.0.0.1 (`tests/pacing/tst_wallpaperview.qml` and `tests/settings/tst_settingspage.qml`
use the refused port `http://127.0.0.1:9/…`, `tests/clouds/tst_isswallpaper.qml` the loopback server). The
`EarthView`s that turn either on or are an ISS view have `issUrl` on the loopback server
(`tests/clouds/tst_iss.qml`, cases of `tests/pacing/tst_iss.qml`) or on a refused loopback port, mostly with
`issElementsOverride` in place of a request (`tests/render/tst_iss.qml`, `tests/render/tst_issviews.qml`,
`tests/pacing/tst_issmarker.qml`, `tests/pacing/tst_iss.qml`, `tst_detailtiles.qml` in both directories).
The wallpapers of step (m) run in real hosts, which know only the package's settings: `tools/plasma-host.sh` writes
`Clouds=bundled`, `SunLiveImage=false`, `Auroras=false` and `Iss=false` (and `InfoLine=true`) before the wallpaper
is selected, so it sends no request to any of the four servers. A package that fails to read its settings falls back to the defaults, which do ask
them; for that case the script gives the hosts a proxy at the refused port `http://127.0.0.1:9`.

A detail pack installed on the host changes no test: `earthlive_scratch_env` (`tools/scratch-env.sh`), which every script
that shows a `WallpaperView` or the settings page calls first, points `XDG_DATA_HOME` into a new scratch directory and
drops every directory with a pack from `XDG_DATA_DIRS`. The tests with a pack add their own directories after that. It
points `XDG_STATE_HOME` into the scratch directory too, so that no test or tool reads or writes the user's own state
directory, where the installed wallpaper keeps the orbit of the ISS ([iss-data.md](iss-data.md#the-record)).

`nix flake check` runs the same `tools/verify.sh` in the Nix build sandbox (`checks.gate`, whose
output holds the gate log) and also builds the package (`checks.package`). Unlike the dev shell
command, it sees only git-tracked or staged files. To re-run a cached gate check:
`nix build .#checks.x86_64-linux.gate --rebuild -L`. Its verdict is the `gate: PASS` line in the
log: because the gate log records timings, Nix then reports that the rebuilt output differs and
exits with an error even when the gate passed.

## Building

- `tools/build.sh` copies `package/` to `build/package/` and compiles each `shaders/*.frag` and
  `shaders/*.vert` to `build/package/contents/shaders/<source name>.qsb`. Run it in the dev shell.
- `nix build` builds the same package into
  `result/share/plasma/wallpapers/io.github.m5x.earthlive`.

GLSL sources live in `shaders/`, outside `package/`, so they are not installed. Shaders use the
Qt 6 `ShaderEffect` interface (`#version 440`, `qt_TexCoord0` input, `fragColor` output, a `std140`
uniform block at binding 0 starting with `qt_Matrix` and `qt_Opacity`).

### qsb targets

`tools/build.sh` calls `qsb --glsl "100 es,120,150"`, and `qsb` always adds SPIR-V:

- **SPIR-V** for the Vulkan RHI;
- **GLSL 150** for desktop OpenGL contexts that support it; the headless render test's Mesa
  llvmpipe context (OpenGL 4.6, compatibility profile) selects this variant;
- **GLSL 120** for desktop OpenGL contexts without GLSL 150;
- **GLSL 100 es** for OpenGL ES contexts;
- **GLSL 300 es** as well for `issmodel.vert` and `issmodel.frag`, whose `centroid` interpolation GLSL 100 es does not
  have.

The globe shader samples with `textureLod`, which the GLSL 120 variant expresses with
`GL_ARB_shader_texture_lod` and the GLSL 100 es variant with `GL_EXT_shader_texture_lod`
(`qsb --dump build/package/contents/shaders/earth.frag.qsb` shows each variant).

HLSL and MSL are not generated because Plasma runs on Linux only. Vertex shaders are also compiled
with `-b` so they work with Qt Quick batching.

`tests/node/shaders.test.mjs` (gate step (f)) reads the SPIR-V of every built shader with `qsb -x`, of a vertex shader
in its standard and its batchable form, and fails where one reads or writes an array or matrix of its own, global or
local, with a computed index: AMD's drivers hold scratch memory for it
([renderer.md](renderer.md#shader-variants), Scratch memory).

`.qsb` files are build products: they are git-ignored and never committed.

## Development install

On a Plasma desktop:

```sh
tools/dev-install.sh
```

The script builds the package (through `nix develop` when `qsb` is not on `PATH`) and installs it
for the current user with `kpackagetool6`, or upgrades it when it is already installed. A running
plasmashell keeps the version it loaded: reselect the wallpaper or restart the shell with
`systemctl --user restart plasma-plasmashell`.

## Headless rendering

`EarthView.qml` is pure Qt Quick, so the render test can load it without Plasma; `main.qml` is the
thin `WallpaperItem` wrapper around it.

The render test needs no GPU. It runs `qmltestrunner` with the `xcb` platform plugin on an Xvfb
display, the OpenGL RHI, and Mesa's llvmpipe software rasterizer, selected through the glvnd and
Mesa variables the flake sets (`LD_LIBRARY_PATH`, `LIBGL_DRIVERS_PATH`,
`__EGL_VENDOR_LIBRARY_FILENAMES`, `__GLX_VENDOR_LIBRARY_NAME`, `LIBGL_ALWAYS_SOFTWARE`,
`GALLIUM_DRIVER`). The `offscreen` platform plugin does not work: Qt Quick falls back to its
software backend, the `ShaderEffect` stays uncompiled and the grab is blank, while a test that
checks neither would still report success. The render test therefore asserts the OpenGL RHI, and
the image comparison is what shows that rendering worked.

A render test that needs another camera creates its view there instead of changing the camera
inputs of a shown view: such a change starts a camera flight of up to about 6 s
([camera.md](camera.md#durations)), while a new view shows its target in its first update. A
per-pixel loop computes the camera basis and frame geometry once per view (`rayGeometry`), not once
per pixel.

`tools/render-test.sh`, `tools/pacing-test.sh`, `tools/clouds-test.sh` and `tools/settings-test.sh`
start the display with `xvfb-run --auto-display`: the X server picks a free display number itself, so
the concurrent steps of one gate and gate runs in several worktrees at the same time each get their
own display. In each script the renderer probe and the tests share that one display
(`tools/settings-test.sh` starts one per pass, `tools/pacing-test.sh` one per test file), and the
script prints it as `render-test: display :<N>`, `pacing-test: display :<N>`,
`clouds-test: display :<N>` or `settings-test: display :<N>`. Xvfb's output is kept in
`build/render/xvfb.log`, `build/pacing/<file>-xvfb.log` (for example
`build/pacing/tst_flight-xvfb.log`), `build/clouds/xvfb.log` or `build/settings/<pass>-xvfb.log` and
printed when the run fails; its `xkbcomp` keysym warnings are harmless.

`tools/render-test.sh` checks that the Xvfb display uses llvmpipe, generates the fixtures in
`build/render/fixtures/`, and runs every `tests/render/tst_*.qml` file, one after another, on its one
display, whose screen is 3840×3840 at 24 bits: `tests/render/tst_eclipse.qml` renders 3840×2160 and
2160×3840 frames of the solar eclipse in a 3840×3840 window and saves its grabs in
`build/render/eclipse-4k/`, and `tests/render/tst_aurora.qml` renders the auroras in the same frames
and saves its 4K grabs in `build/render/aurora-4k/` ([renderer.md](renderer.md#render-tests)); they
are not compared with references, and only the PNGs directly in `build/render/` are. The fixture maps come from ImageMagick:

- day maps: `grey.png`, uniform mid-grey; `quadrants.png`, red north-west, green north-east, blue
  south-west, yellow south-east; `polar.png`, a red band north of 78.75° over blue;
- night maps, in linear light as the shipped `night-linear.ktx`: `night-black.png`, uniform black (no
  city lights); `night-grey.png`, uniform `#4D4D4D` (the linear value of sRGB `#959595`), which
  passes the lights threshold, so the whole night side is lit; `night-sparse.png` (4096×2048), one
  `#FCFCFC` texel at every even x and even y on black, whose average over any 2×2 block or larger is
  exactly 63; `night-quarter.png`, uniform `#3F3F3F`, that average (`test_sparseLights`);
- relief and water maps as ordinary pictures, whose blue the shader takes for the water: `flat.png` (normal x and y at 0.5, no
  water) and `ocean.png`, the same flat map all water. As packed pyramids, from
  `node tests/render/water-fixtures.mjs <relief-water.ktx> <relief-water-coarse.ktx> <directory>`: `no-ocean.ktx` and `all-ocean.ktx`, the shipped map with
  empty and with full alpha blocks and otherwise the same to the bit; and maps made from invented water with the shipped maps' own
  tools (`tools/water-map.mjs`, `tools/bc1.mjs`): `dry.ktx`, `sea.ktx`, `river.ktx`, `island.ktx` with `island-day.png`, and `snowy-shore.ktx` with
  the day maps `snowy-brown-day.ktx` and `snowy-blue-day.ktx`, whose texels at the shore are the average of snow and water in linear light, for
  `tests/render/tst_pyramid.qml`, and `banks.ktx`, from which `tests/render/detail-fixtures.mjs` takes the water of tiles; and
  `small-level-<n>.png`, the levels 0, 1, 2 and 6 of the shipped small map as ordinary pictures, for `tests/render/tst_detailtiles.qml`;
  `third.png`, an ordinary picture with 0.33 of water everywhere, with the day map `green-column-day.png`, forest with a column of dark green
  texels without any red; `snow.png`, `snowy-brown-water.png` and `snowy-blue-water.png`, pictures of one colour;
- cloud maps: `clouds-none.png` (no cover), `clouds-full.png` (full cover) and `clouds-patch.png`
  (4096×2048, a white patch over longitude 10.02° to 14.06° east and latitude 2.02° south to 2.02°
  north on black).
- the Moon map of the night sky: `moon-grey.png`, uniform mid-grey, so the Moon's lit share depends
  on the light alone (`tests/render/tst_skybodies.qml`).
- the body maps (`tests/render/tst_bodies.qml`), in `planets/`: a uniform mid-grey `<body>.jpg` for
  each of the eight bodies and Saturn's ring strip `saturn-ring.png` opaque white (PNG32, alpha 255);
  in `planets/half/` Saturn's map and the strip white at alpha 128, so the ring's premultiplied upload
  shows; in `planets-checker/` the same files with `jupiter.jpg` a 1024×512 black-and-white
  checkerboard of 8-px squares, so the band flow's vortex shows where it moves the map.
- a picture of the Sun's disc (`tests/render/tst_sun.qml`): `sun-disc.png`, 64×64, black with a
  uniform `#20C040` disc of radius 0.4 at the centre.

The cloud maps of `tests/render/tst_clouds.qml` come from `node tests/render/clouds-fixtures.mjs <directory>`, which builds them
with `tests/node/cloud-map-fixtures.mjs` in the live server's form at 1024×512 and packs them with the assembled `cloudpack.mjs`:
`clouds-waves.jpg`, `clouds-blocks.jpg` (hard-edged squares) and `clouds-black.jpg` (no cloud within 67.5°), each with
`…-packed.jpg` and its texels as plain bytes in `….grey`; `clouds-waves-double.jpg` and `clouds-blocks-double.jpg`, the same patterns at
2048×1024, whole and packed, which the test decodes at half their size; and two uniform maps, `clouds-uniform-small.png` (64×32) and
`clouds-uniform-large.png` (4096×2048). The JPEGs have quality 100, because coarser quantisation breaks the mirror image where
the fade begins within a block.

The packed pyramids of the Earth's maps ([renderer.md](renderer.md#textures)) come from
`node tests/render/pyramid-fixtures.mjs <night map> <directory>`, which packs and encodes them with the shipped maps'
own tool, `tools/bc1.mjs`: `levels.ktx`, a 1024×512 day map whose levels 0 to 6 are red, green, blue, yellow, magenta,
cyan and white; `seam.ktx`, a grey 256×128 day map that rises by 11 brightness levels a texel across the ±180°
meridian; `polar.ktx`, the content of `polar.png`. It also decodes level 0 of the assembled `night-linear.ktx` into
`night-level0.png`, an ordinary 8192×4096 picture. Every run writes the same bytes.

The Milky Way maps come from `node tests/render/milkyway-fixtures.mjs`, which encodes them with the
derivation's own BC1 encoder and KTX 1.1 writer (`tools/sky/milkyway.mjs` `encodeBc1`, `ktx1`) in the
shipped map's form and convention: `milkyway-black.ktx` (64×32, all black, so the Milky Way adds
nothing) and `milkyway-spot.ktx` (1024×512, a white disc of 3° radius around RA 280°, Dec +30° on
black; a texel is white when its centre lies within 3° of that position on the sphere). Every run
writes the same bytes.

The aurora grid pictures come from `node tests/render/aurora-fixtures.mjs`, which builds upstream's
`synthOvation` grids with `tests/node/aurora-fixtures.mjs` in NOAA's integer percentages and encodes
them with the assembled `aurora.mjs` (`textureFromText`, its `data:` URL decoded to bytes), exactly as
the worker produces them: `aurora-k0.bmp` (every cell 0 %, no cell of at least 4 %) and
`aurora-k7.bmp` (`synthOvation(7)`), with `aurora-fixtures.mjs`, a module exporting each grid's cap
bound (`K0_CAP_COS` −2, `K7_CAP_COS`) for `tests/render/tst_aurora.qml` to compare with
`EarthView.auroraCapBound`. Every run writes the same bytes.

The star catalogue `stars.mjs` comes from `node tests/render/stars-fixture.mjs`, which decodes the
assembled `contents/textures/star-table.png` with the tests' own PNG reader
(`tests/node/sky-files.mjs`) and writes every star in table order as `[ra, dec, mag, bv]` (degrees in
the J2000.0 equinox at the epoch J2030.0, V magnitude, B−V) with `STAR_EPOCH` and `STAR_EQUINOX`; the
same table always gives the same file. The figure segments `lines.mjs` come from
`node tests/render/lines-fixture.mjs`, which decodes the assembled `contents/textures/sky-lines.png`
with the same reader and writes `SEGMENTS`, every segment in table order as `[ra0, dec0, ra1, dec1]`
(degrees, J2000.0), equally deterministic.

`tests/render/tst_earthview.qml` loads `build/package/contents/ui/EarthView.qml` and imports `camera.mjs` and
`astronomy.mjs` from the same assembled package. Every case renders in a 16:9 landscape frame
(320×180) and a 9:16 portrait frame (180×320). A test can replace any of the three textures through
the source of the `Image` items `dayMapImage`, `nightMapImage` and `normalSpecularImage`, and the
cloud map through the view's `bundledCloudMap` with `cloudMode: "bundled"` (every view has
`cloudMode: "off"` otherwise), and the Milky Way map through the view's `milkyWayMap`. Every view has
`nightSky: false` except the `night-sky-*`, `milky-way-*` and `sky-labels-*` reference cases, and
`skyLabels` is on only in the `sky-labels-*` cases. For each view it waits
until every texture (or its fixture) and the cloud map are loaded, the view is `ready` (and, with the
night sky on, its `NightSky` item `ready` and its Milky Way map settled: `milkyWayImage` not
`Image.Loading` and, once `Image.Ready`, `milkyWay.shown`, i.e. shown by a scheduler update; with
the constellations on, `skyLabels.ready`: shown with the line table loaded) and two
frames have been rendered, then reads the grab; without the Milky Way wait a grab in deep night would
race the map's asynchronous load. The reference cases save their grabs as `build/render/<case>-<orientation>.png`; the
assertion tests check rendered pixels against `camera.mjs` and `astronomy.mjs`. The cases and
assertions are listed in [renderer.md](renderer.md#render-tests).

`tests/render/tst_pyramid.qml` asserts the Earth's 8192-texel maps in a 3840×3840 window: that the shipped files load
under the OpenGL RHI, that the shader takes the right levels of a packed pyramid, no seam at the ±180° meridian, at the
poles and at the levels' borders, no aliasing of city lights at 4K, the glint of a river and beside an island smaller than a pixel, on
green ground without red and along snowy shores, generated ones and five of the shipped maps, and a map that changes between a pyramid and an
ordinary picture. It chooses the maps with the view's `dayMap` and `nightMap`; a source ending in `.ktx` is a pyramid.
Its reference cases, `maps-*`, render at 960×540 and 540×960. The assertions are listed in
[renderer.md](renderer.md#render-tests).

`tests/render/tst_clouds.qml` asserts the globe shader's sampling of cloud maps in a 960×960 window: packed maps against the
whole ones, both also decoded at half their size, the fade towards the poles, the soft filter of enlarged clouds and maps that change. It chooses the map with the
view's `bundledCloudMap` and reads the fixtures' bytes with `XMLHttpRequest` (`QML_XHR_ALLOW_FILE_READ=1`, set by the script).
It saves no reference case. The assertions are listed in [renderer.md](renderer.md#render-tests).

`tests/render/tst_detailtiles.qml` asserts the [detail window](renderer.md#the-detail-window). No tile is stored in the
repository: `node tests/render/detail-fixtures.mjs <directory> [<banks.ktx>]` writes folders of 36 tiles of 264×264 texels in generated colours,
encoded with `tools/bc1.mjs`, and base maps to go with them; every run writes the same bytes, and tiles that are equal are hard links to
one file. The night tiles are BC3 with the water in alpha. In `colours/` (one colour a tile), `grey/` and `pattern/` it is 0 everywhere,
so a renderer that multiplied the city lights by it would draw a black night. For the water rule there is a folder for each colour and
water that a test row needs, `<colour>-<water>/`: `water`, `land`, `deep`, `dark`, `forest`, `snow`, `ice`, `white`, `shallow`, `lake`,
`blueice`, `brown`, `redland`, `sand`, `salt` and `rock`, with `sea` (all water), `land` (none), `half` or `little` (0.19); `half.png` and `little.png` are
relief and water maps with the last two. `coast/` is half deep ocean, half forest, with the water of the relief and water map
`coast-mask.png` at each texel's place, and `snowy-coast/` the same with blue sea and snow. With `banks.ktx` given, which `tools/render-test.sh` does, `brown-banks/`, `water-banks/` and
`dusk/` (brown by day, the pattern's lights by night) hold that map's coast and river, and `banks.png` is a relief and water map with
exactly the values that the encoded tiles hold. Then there are `incomplete/`, `damaged/`, `sizes/` (one tile smaller than the others) and `bc1night/` (night tiles in BC1, which
`tools/detail-pack-test.sh` needs for a pack to refuse); the script's header describes them. The render test
takes them from `build/render/fixtures/detail/`. Its views are 320×180 and 180×320 pixels with `pixelWidth` and `pixelHeight` of a 4K
screen, so they choose their window as one does, and a tile of 264 texels is magnified there as a real one is at 4K. The test gives one relief
and water map, which stands for both sizes, and `grab()` waits for the picture that the view should hold: `coarseReliefImage` with tiles
shown, else `normalSpecularImage`. A
JavaScript variable holding a value-type property such as `detailWindow` follows the property: copy it to compare it
later.

`tests/render/tst_skytextures.qml` checks that the shipped BC1 Milky
Way map (`contents/textures/milkyway.ktx`) loads as a 4096×2048 image under the OpenGL RHI. A
compressed texture does not load under the `offscreen` platform (the `Image` ends in `Image.Error`,
because Qt Quick runs its software backend there), so this check is not part of step (g).

`tests/render/tst_starfield.qml` asserts the night sky's star field in a 960×960 window with 960×540
and 540×960 views. It imports `camera.mjs`, `astronomy.mjs` and `sky.mjs` from the assembled package
and the star catalogue from `build/render/fixtures/stars.mjs`. It compares a view with the night sky
off and on (toggling `nightSky` on one view, or raising one of two views, because `grabImage(item)`
grabs the window region and the topmost view is what it sees) and sets `NightSky.sizeScale` to stand
in for a device pixel ratio of 2. Every view shows `milkyway-black.ktx`, so the Milky Way adds nothing
to the measured stars, and it waits for the Milky Way map as `tst_earthview.qml` does. Its scenarios
are listed in [renderer.md](renderer.md#render-tests); it saves no grabs.

`tests/render/tst_milkyway.qml` asserts the night sky's Milky Way in the same window and frames. It
imports `camera.mjs`, `astronomy.mjs`, `sky.mjs` and `data/sky-tables.mjs` from the assembled package.
Each scenario renders a view with one Milky Way map (the shipped map, `milkyway-spot.ktx` or a missing
file), grabs it and destroys it, then renders the same view with `milkyway-black.ktx` and compares the
two grabs. Its scenarios are listed in [renderer.md](renderer.md#render-tests); it saves no grabs.

`tests/render/tst_skylabels.qml` asserts the night sky's constellation figures, names and deep-sky
objects in the same window and frames. It imports `camera.mjs`, `astronomy.mjs`, `sky.mjs`,
`skylayout.mjs` and `data/sky-labels.mjs` from the assembled package and the figure segments from
`build/render/fixtures/lines.mjs`. Every view has the night sky on and shows `milkyway-black.ktx`; a
scenario toggles `skyLabels` on one view (waiting for `skyLabels.ready`, or for the item to be gone),
sets `NightSky.sizeScale` to stand in for a scale factor of 2, and reads the `Text` and `Shape`
delegates (`skyText:<id>`, `skySymbol:<id>`) to compare them with `skylayout.mjs`. Scenario (g)
searches for its symbol on one view and grabs a second view created at the found camera and instant.
Its scenarios are listed in [renderer.md](renderer.md#render-tests); it saves no grabs and logs the
measured cost of one `SkyLabels.update()`.

`tests/render/tst_skybodies.qml` asserts the Moon and the planets in the same window and frames. It
imports `camera.mjs`, `astronomy.mjs`, `sky.mjs` and `skybodies.mjs` from the assembled package. Its
assertion views show `milkyway-black.ktx` and toggle `nightSky` on one view, waiting for
`SkyBodies.settled`; the phase cases set `skyMoonMap` to `moon-grey.png` and look at the Moon from a
camera above the sub-lunar point (pitch 180°, field of view 3°), whose globe is out of the frame, so
they wait for the textures instead of `ready`. Its (e) cases draw the Moon from the shipped map, hide
and re-show one view around two frames of a `ShaderEffect` with `body.frag.qsb` of their own. Its
scenarios are listed in [renderer.md](renderer.md#render-tests); its reference cases save
`build/render/sky-bodies-<case>-<orientation>.png` at 320×180 and 180×320, compared like
`tst_earthview.qml`'s.

`tests/render/tst_earthmoon.qml` asserts the Earth & Moon view in a window large enough for
1920×1080 and 1080×1920 frames (`tools/render-test.sh` gives Xvfb a 3840×3840 screen). It imports
`camera.mjs`, `astronomy.mjs` and `skybodies.mjs` from the assembled package, uses the grey fixture
maps (`moon-grey.png` for the Moon) and the white and black Milky Way fixture maps
(`tests/render/milkyway-fixtures.mjs`), toggles `nightSky` or `lunarEclipse` on one view, and saves
its assertion grabs in `build/render/earth-moon-4k/`, outside the compared directory. Its (e) cases
draw the Moon from the shipped map, hide and re-show one view around two frames of a `ShaderEffect`
with `body.frag.qsb` of their own. Its scenarios are listed in [renderer.md](renderer.md#render-tests); its reference cases save
`build/render/earth-moon-<case>-<orientation>.png` at 960×540 and 540×960 with the shipped maps,
compared like the others.

`tests/render/tst_bodies.qml` asserts the bodies shown instead of the Earth in the 320×320 window of
`tst_earthview.qml` (320×180 and 180×320 frames). It imports `camera.mjs`, `astronomy.mjs`,
`bodylook.mjs`, `sky.mjs` and `pacing.mjs` from the assembled package, gives the views the body fixture maps
through `bodyMapBase` (and the Earth's fixture maps through `dayMap`, `nightMap` and
`normalSpecularMap`), computes every position from the camera and the body's Sun, and toggles
`nightSky` on one view for the sky check. Its scenarios are listed in
[renderer.md](renderer.md#render-tests); its reference cases save
`build/render/body-<case>-<orientation>.png` with the shipped maps, compared like the others.

`tests/render/tst_sun.qml` asserts the Sun (`body: "sun"`) in the same frames. It computes every
position as the shader's disc coordinate (the view ray's closest approach to the centre in the camera's
right and up axes, from `camera.mjs`), toggles `nightSky` on one view for the sky check, and gives a
view pictures of the disc through `sunImage`, all written by `tools/render-test.sh` into
`build/render/fixtures/`: `sun-disc.png` (64×64, black with a `#20C040` disc of radius 0.4),
`sdo-disc.png` (1024×1024, lossless, a disc of SDO's geometry with a red upper and a green lower half
over pure blue caption rows) and `sdo-nodisc.png` (a blob spanning 20 % of the width); the disc is
found by the limb rule, as for the live image.
Its scenarios are listed in [renderer.md](renderer.md#render-tests); its reference cases save
`build/render/sun-<case>-<orientation>.png`, compared like the others.

`tests/render/tst_iss.qml` asserts the space station's marker, label and path in a window for 1920×1080 and
1080×1920 frames. It imports `camera.mjs`, `earthmoon.mjs`, `iss.mjs`, `sgp4.mjs` and `issorbit.mjs` from
the assembled package and takes its elements from `tests/node/fixtures/iss-reference.mjs` (the set with the
source `celestrak-1.raw`) through `issElementsOverride`, with `issUrl` on the refused port
`http://127.0.0.1:9/…`. It finds the instants it needs by searching two days of the station's places, computes
the path's curve itself from `iss.mjs` `pathPoints`, and sets `IssLayer.sizeScale` to stand in for another
device pixel ratio. Any warning fails it but the one KI18n logs in this harness, which does not preload
KI18n's library ([Settings page](#settings-page)). Its scenarios are listed in
[renderer.md](renderer.md#render-tests); its reference cases save
`build/render/iss-<case>-<orientation>.png` at 960×540 and 540×960, compared like the others.

`tests/render/tst_issviews.qml` asserts the two ISS views in the same window, with the same elements and the same
refused `issUrl`. It hides the model through `issModelLoader`, computes the path's curve itself, and tells the
model's opaque pixels by a black and a white rectangle put between the globe and the model. Its scenarios are listed
in [renderer.md](renderer.md#render-tests); its reference cases save `build/render/iss-chase-<light>-<orientation>.png`
and `build/render/iss-above-day-<orientation>.png` at 960×540 and 540×960, compared like the others.

`tests/render/tst_issmodel.qml` asserts the station's model, `IssModel.qml` of the assembled package on a black
rectangle, without an `EarthView`. `tests/render/issmodel-fixture.mjs` writes its fixtures into
`build/render/fixtures/`: tables of two overlapping triangles in both orders and with the nearer one wound the other
way (`iss-depth-near-first.png`, `iss-depth-far-first.png`, `iss-depth-reversed.png`), the assembled mesh with every
colour white (`iss-white.png`) and its decoded triangles (`iss-triangles.mjs`); the test sets the tables through the
item's inputs `tableSource` and `triangles`. Any unexpected warning fails it. Its scenarios are listed in
[renderer.md](renderer.md#render-tests); its reference cases save
`build/render/iss-model-<view>-<light>-landscape.png` at 640×360, compared like the others.

The script then compares every grab with `tests/render/reference/<case>-<orientation>.png`: the
sizes must match, and at most 0.5 % of the pixels may differ by more than 2 % in any channel. A
reference without a grab and a grab without a reference both fail. On failure it leaves a
difference mask in `build/render/<case>-<orientation>.diff.png`.

To regenerate the references after an intended visual change:

```sh
nix develop --command tools/render-test.sh --update-reference
```

This replaces every reference image with the fresh grabs. To add a new case, run the script without the
option and copy the new grabs from `build/render/` into `tests/render/reference/`. After an update, restore the references of cases whose
picture did not change on purpose (`git checkout -- tests/render/reference/<file>`), so their bytes
stay as they were. Look at each new image before committing it: the globe where the case expects it, terminator and twilight where the Sun puts them, city lights
only on the night side and fading through the transition without faint-terrain speckle, the glint
only on water, the blue rim haze on the lit limb, the glow ring blue over the day side, warm at the
terminator and dark over the night side, no line at the ±180° meridian (day, night and relief) or
spot at the pole, the whole globe inside the portrait Whole Earth and Far Out frames, and in the
`night-sky-*` cases round, coloured stars, none over the Earth's disc, fainter by day, and in deep
night the Milky Way behind them, continuous across RA 0 and the poles and absent from the Earth's
disc, and in the `sky-labels-*` cases thin lines from star to star, names in capitals, symbols with
their texts, and no line or symbol over the Earth's disc. An all-black or uniform image means rendering failed.

### README pictures

The pictures in `README.md` are renders of the product made by the same harness:
`tools/readme-pictures.sh` runs `tests/readme/tst_readme_pictures.qml` with `qmltestrunner` on its own
`xvfb-run --auto-display` display (xcb, the OpenGL RHI, Mesa llvmpipe, checked with `glxinfo`, printed
as `readme-pictures: display :<N>`; Xvfb's output in `build/readme-pictures/xvfb.log`, shown on
failure). The test loads `build/package/contents/ui/EarthView.qml` with the shipped textures and the
bundled cloud map (`cloudMode: "bundled"`, so nothing contacts the live-cloud server), the night sky on
and the constellations off (the product default), pins the instant
with `motion: "fixed"`, `timeScale: 0` and `clockStart`, waits until the view is `ready`, the
relief and water map and the bundled cloud map are loaded, the night sky is `ready` (its star table
loaded), its Milky Way map has settled (`milkyWayImage` not loading and, once loaded, shown) and so has its
Moon map (`skyBodies` `settled`), and two frames have been rendered, asserts the
OpenGL RHI and that the grab is neither all black nor uniform, and saves it losslessly as
`build/readme-pictures/raw/<name>.png`. The info line is left off, because its text depends on the
fonts. Six cases, each 1280×720, whose views, places and instants the README's captions state:

| Picture | View | Place | Instant (UTC) |
|---|---|---|---|
| `earth-live-whole-earth` | Whole Earth | Prague Castle, 50.09° N, 14.40° E | 2024-03-20 17:30 |
| `earth-live-side-view` | Side View (globe on the right) | 28° N, 20° W | 2024-06-20 19:00 |
| `earth-live-horizon` | Horizon | 45° N, 10° E | 2024-06-20 18:00 |
| `earth-live-iss-whole-earth` | Whole Earth with the space station | Prague Castle, 50.09° N, 14.40° E | 2026-12-23 09:46 |
| `earth-live-iss-chase` | ISS Chase | the view's own | 2026-12-22 15:08 |
| `earth-live-iss-above` | Above the ISS | the view's own | 2026-12-23 05:08 |

The first three switch the station off (`iss: false`). The `earth-live-iss-*` cases switch it on with a
fixed element set through `issElementsOverride`: the last one of `ELEMENT_SETS` in
`tests/node/fixtures/iss-reference.mjs` (`celestrak-1.raw`, epoch 2026-12-22 13:02 UTC), within 14 days of the three
instants, so the orbit counts as live. The override replaces the request; `issUrl` is a closed loopback port besides, and
the test fails when an orbit was requested. These cases also wait for the station: in Whole Earth until the marker is
shown, with marker and label inside the frame and the path drawn; in the ISS views until the model is `shown`, with
`issLive` true and neither marker nor label.

The script sets `QT_HASH_SEED=0`: Qt places the glyphs of a text in its glyph cache in the order of a hash whose seed is
random in each process, and a glyph's place there can change how a pixel of the label "ISS" is rounded. The label's font
comes from the gate environment's own `FONTCONFIG_FILE`, not from the host. The script preloads
KI18n's QML library, as the pacing tests do ([Pacing tests](#pacing-tests)), because the label is a translated text. It
encodes each grab with
`magick <raw>.png -strip -sampling-factor 4:2:0 -interlace none -quality 85 build/readme-pictures/<name>.jpg`
and compares every JPEG byte for byte (`cmp`) with `docs/images/<name>.jpg`. It fails when bytes
differ (and then prints the number of differing pixels from `magick compare -metric AE` for
diagnosis), when a committed picture is missing, and when `docs/images/` holds an `earth-live-*.jpg`
the test does not generate. After an intended visual change, regenerate them:

```sh
nix develop --command tools/readme-pictures.sh --update
```

Look at each picture before committing it, as for the render references; the README's captions must
keep naming the views, places and instants of the test. On this project's development host the bytes
of all six are the same from run to run, with 1 and 3 llvmpipe threads and with a 128-bit vector width (`LP_NUM_THREADS`,
`LP_NATIVE_VECTOR_WIDTH`), and inside and outside the Nix build sandbox.

## Pacing tests

The redraw scheduler and the motion modes are described in [pacing.md](pacing.md). Their tests:

- `tests/node/pacing.test.mjs` tests `package/contents/ui/pacing.mjs` in Node,
  `tests/node/pacing.sky.test.mjs` its sky section ([pacing.md](pacing.md#sky-motion)) and
  `tests/node/pacing.bodies.test.mjs` its bodies section ([pacing.md](pacing.md#other-bodies)) and
  `tests/node/pacing.sun.test.mjs` its Sun section ([pacing.md](pacing.md#the-sun)) and
  `tests/node/pacing.iss.test.mjs` its two ISS sections ([pacing.md](pacing.md#the-iss-markers-term)) (gate step (f)); `tests/node/bodylook.test.mjs` tests `package/contents/ui/bodylook.mjs` against
  upstream's `planets.js` and `main.swift`.
- `tools/pacing-test.sh` (gate step (h)) generates its fixtures in `build/pacing/fixtures/` (the
  grey day map, the black night map and the flat relief and water map of the render tests;
  `night-swap.png`, `night-swap.ktx`, `day-swap.ktx` (the last two copies of the shipped maps), each loaded by one row of the
  texture-load redraw test only; `day-pause.ktx` and `night-pause.ktx`, copies of the shipped maps loaded only by the test that
  pauses during a map's load; `milkyway-pause.ktx`, a copy of the
  shipped Milky Way map loaded only by the paused-load test, so it is never in Qt's pixmap cache
  before; `milkyway-truncated.ktx`, the shipped map's first 100 bytes; `moon-load-0.jpg` to
  `moon-load-3.jpg`, copies of the shipped Moon map, each loaded by one test of `tst_skybodies.qml`
  only; `moon-view-rate.jpg` and `moon-view-0.jpg` to `moon-view-11.jpg`, copies loaded by
  `tst_earthmoon.qml`, the numbered ones by one case each; `set-0/` to `set-9/`, each with the Earth's
  three fixture maps, a grey cloud map `clouds.png` and in `planets/` a grey map per body and Saturn's
  white ring strip, each set loaded by one case of `tst_bodies.qml` only, except `set-6/`, which the
  rate, band-term and `fromEarth` cases share; `tst_sun.qml`, in its own process, loads `set-0/` to
  `set-3/` once each; `sun-picture-0.png` to `sun-picture-5.png`, 64×64 pictures of the Sun's disc in
  one colour each, each loaded by one case of `tst_sun.qml` only; in `aurora/` the live aurora tests'
  OVATION files, grid pictures and expected facts written by `tests/clouds/aurora-fixtures.mjs`, in
  `aurora/strong/` the render tests' strong synthetic oval `aurora-k7.bmp` and its cap bound written by
  `tests/render/aurora-fixtures.mjs`, `aurora/aurora-strong.bmp`, a copy of it shared by the rate cases
  of `tst_aurora.qml`, and `aurora/aurora-grid-0.bmp` to `aurora-grid-6.bmp`, copies of the strong
  grid, `grid-a.bmp`, `grid-b.bmp` and `grid-empty.bmp`, each loaded by one case of `tst_aurora.qml`
  only, the mapping named in the script; and there the live-cloud tests' stand-in maps (`tests/clouds/cloud-fixtures.mjs`), for
  `tst_iss.qml`, which also takes its body maps from `set-0/`; `detail/`, the render tests' folders of detail tiles,
  `detail-paths/`, copies of `detail/grey/` and `detail/incomplete/` in directories whose names have characters that mean
  something in a URL, and `aurora/detail-removed/`, a copy of `detail/grey/`, for `tst_detailtiles.qml`). When `tests/pacing/tst_aurora.qml`,
  `tests/pacing/tst_detailtiles.qml` or `tests/pacing/tst_iss.qml` is among the files, it also unsets the proxy variables, starts the loopback server `tests/clouds/server.mjs` on 127.0.0.1
  over `build/pacing/fixtures/aurora/` (its log in `build/pacing/server.log`), writes its address to
  `build/pacing/server.mjs` for the test to import, stops it on every exit path, prints
  `pacing-test: <n> aurora, <n> cloud-map and <n> orbit requests reached the loopback server` after the runs; a run without these files starts no server. It then runs every
  `tests/pacing/tst_*.qml` file at the same time, each in its own `qmltestrunner` in the render
  test's environment (xcb on its own `xvfb-run --auto-display` display, the OpenGL RHI, Mesa
  llvmpipe, checked with `glxinfo`), with the scene graph setup logged (`QSG_INFO=1`), with
  `QML_XHR_ALLOW_FILE_READ=1` (`tst_isspathcost.qml` and `tst_globecost.qml` read `/proc/self/stat` with
  `XMLHttpRequest`), for `tst_globecost.qml` alone with `MESA_SHADER_CACHE_DISABLE=true`, and its own
  scratch `HOME` and XDG directories (`build/scratch/pacing-<file>`). Xvfb reports its display only
  once it accepts connections, so the script sets xvfb-run's fixed start delay to zero
  (`--wait=0`). Once every file has finished, the script prints each file's log
  (`build/pacing/<file>.log`) in file order and checks it; it fails, naming every failing file, on a
  failing or skipped test, on a test file that does not load, on a display without llvmpipe and on
  a run without totals. Given file arguments, it runs only those files:
  `tools/pacing-test.sh tests/pacing/tst_flight.qml tests/pacing/tst_pacing.qml`. The tests count
  frames with a `SignalSpy` on the window's `frameSwapped`, so they need a real scene graph: the
  `offscreen` platform does not work for them either. The frame counter's case counts them with a
  `Connections` instead, as the counter does: the spy receives the render thread's signal through a
  separate queued connection, so it can count a frame swapped just before the counter's period
  began, which the counter's `Connections` never receives. A test that checks a QML handler's count
  of a render-thread signal takes its reference count from a `Connections` connected before the
  handler's and reset in the same JavaScript turn as the handler's count. Every zero-frame or
  exact-count window right after a pause or a resume starts only once `drainFrames` has seen every
  frame requested so far swapped (it requests a frame and waits for a swap that follows a
  synchronisation made after the request), so no window starts while a frame requested before it is
  in flight; a fixed wait does not show that on a loaded host. In `tests/pacing/tst_pacing.qml` this
  holds for the requested pause, the hidden item and the resume window. In every file a view counts as shown only
  once drained: its first frame compiles the globe's shader, which takes many seconds on a loaded host. A frame the test
  requests is no evidence that the product drew one: where a frame of the product is asserted, as for the update of a map
  that has loaded (`test_textureLoadRedraws`), the test requests none and waits for a synchronisation and a
  swap delivered after the update. Rates and caps are checked over a number of scheduler updates, however long they take, not over real
  time ([pacing.md](pacing.md#following-updates)), also through `WallpaperView` in `tests/pacing/tst_maxquality.qml`. Frames
  over real time are still counted by the rates of `tst_pacing.qml` and `tst_sun.qml`, updates over simulated minutes by
  `tst_infoline.qml` and the eclipses' notices, and updates over a flight's duration by `tst_flight.qml`; every window in
  which nothing may happen lasts a real time too. The run lasts as long as its longest file, `tst_aurora.qml`. A test's `EarthView` gets the fixtures `grey.png`, `night-black.png` and `flat.png` as its maps, so its
  process does not load the shipped 8K maps; a `WallpaperView` has no input for them, so `tst_earthmoon.qml` and
  `tst_eclipse.qml` set them on its `EarthView` in the same JavaScript turn as the creation. A process that draws both
  kinds of maps compiles the globe's shader twice, which costs more than loading the shipped maps. The shipped maps are
  drawn by `tst_pacing.qml`, whose cases of a map's load are about them, and by `tst_infoline.qml`,
  `tst_maxquality.qml` and `tst_wallpaperview.qml`, which show the wallpaper as configured.
- `tests/pacing/tst_flight.qml` flies an `EarthView` with a frozen clock and counts the flight's
  scheduler updates and frames ([camera.md](camera.md#tests)), replays a second flight's cameras over the times of its
  updates, and counts the zero frames after a
  resume from a drain and the lines of the frame counter over flights, cuts and pauses; `tests/pacing/tst_wallpaperview.qml`
  loads `WallpaperView.qml` with plain JavaScript objects as configuration (chosen and default place,
  hostile values, fine-tuning). Both run in the same `tools/pacing-test.sh` run, each on its own display.
- `tests/pacing/tst_clockstep.qml` tests a system clock that is set back or forwards while the timer waits for a minute, a
  boost or a flight runs, or the frame counter counts ([pacing.md](pacing.md#tests)). It finds the scheduler in the
  `EarthView` by the object name `redrawScheduler` and sets its `systemClockOffsetMs`. A failing case can wait for its hang limit of 30 s.
- `tests/pacing/tst_infoline.qml` tests the info line (content, one change per minute, zero cost when
  off or paused, frames per minute, the ISS's next visible pass, its minutes and their unit on one
  line, the search for it, and the line's place in the area that panels leave free) and writes the screenshots
  `build/screenshots/wallpaper-infoline-landscape.png` and `…-portrait.png`, and with a pass
  `wallpaper-infoline-iss-landscape.png` and `…-iss-portrait.png`, each saved after the swap of the frame that draws it
  ([pacing.md](pacing.md#tests)). Its ISS cases create the wallpaper with `Iss: false`
  and `WallpaperView.issUrl` on the refused port `http://127.0.0.1:9/…`, set `issElementsOverride` on its
  `EarthView`, and switch `Iss` on or choose an ISS view only then (`createIss()`): in the other order the view
  starts a request before it has the elements. Its frames-per-minute
  test counts updates over simulated minutes at 60 times real time, so a few real seconds in which
  the GUI thread cannot run would empty whole minutes: it starts recording only once the first frame
  after the view became ready (the decoded maps drawn for the first time, which on a loaded host can
  hold the render thread, and the GUI thread's next sync, for seconds) and the frame at the new clock
  have been swapped (`drainFrames`), and counts from the next minute boundary; its one-change-per-minute
  test likewise starts its clock, frozen until then, only after `drainFrames` ([pacing.md](pacing.md#tests));
  `tests/pacing/tst_maxquality.qml` tests the "maximum quality" setting and, the same way, starts
  its still camera's zero-frame window, the updates it follows in the orbit and its antipodal flight's place change
  only after `drainFrames`; it expects of the flight the updates that were due at the animation ticks the machine
  delivered ([pacing.md](pacing.md#tests)).
- `tests/pacing/tst_skypacing.qml` tests the scheduler's sky term with the night sky on: the
  interval of each of 20 updates per motion mode and view in deep night, no extra updates by day or with
  the night sky off, switching it on and pausing ([pacing.md](pacing.md#tests)). Each view is shown
  only once every frame requested so far has been swapped (`drainFrames`), so no window
  starts while the first frame drawing the globe is in flight, and the paused window
  starts after two more drains, once the frame of the last update before the pause and the frame a pause draws of its own
  have been swapped.
- `tests/pacing/tst_milkyway.qml` tests when the Milky Way map loads and what its load costs in
  scheduler updates and frames: the day side, the first dark update, the map kept through day and
  night, the night sky off and switched off and on, a load finishing while paused, and a missing and a
  truncated map ([pacing.md](pacing.md#tests)). Qt ends the truncated map's load in `Image.Error`
  (`Invalid values in header of KTX file`). The first dark update's test waits for the swap of the
  frame that serves the map's update, observed without requesting a frame itself, instead of a fixed
  wait; the paused-during-load test starts its paused window after two drains that follow the map's arrival, for which
  Qt Quick draws a frame itself.
- `tests/pacing/tst_eclipse.qml` tests the scheduler's eclipse term at the greatest eclipse of
  2024-04-08: the interval of each of 20 updates per view, size and motion, today's rate before P1 and
  with the eclipse input off, the shadow out of frame, a pause, and the info line's notice switching
  on the minute across P1 and P4 ([pacing.md](pacing.md#tests)).
- `tests/pacing/tst_skybodies.qml` tests when the Moon map loads and what it costs (the Moon out of
  frame and in frame by day, the map kept, a load finishing while paused, a missing map, the night
  sky off and switched off) and the scheduler's Moon day term (it binds with the Moon in frame by
  day, today's rate without it, unchanged dark rates, zero frames while paused, never evaluated with
  the night sky off) ([pacing.md](pacing.md#tests)).
- `tests/pacing/tst_earthmoon.qml` tests the Earth & Moon view: its rate at both 4K orientations
  (with the stars at night), the cut into and out of it without flight frames, the ignored camera
  entries, the re-fit on a size change, the pause and the Moon map's load and failure, and the info
  line's lunar-eclipse notice switching on the minute across U1 and U4 ([pacing.md](pacing.md#tests)).
- `tests/pacing/tst_aurora.qml` tests the auroras' cost ([pacing.md](pacing.md#auroras)): the rate of
  every built-in view in every motion mode and of the Earth & Moon view at both 4K orientations with the
  strong grid committed and then with `auroras` switched off on the same view, each warped window
  started from a frozen clock and followed for 20 updates; zero updates and frames while paused; a picture ready while paused
  committed by the resume's single update; one update per committed file; and the stale-forecast
  removal as one update through the loopback server the script starts for this file. Its inputs are
  `auroraGridImage` (the fixtures `build/pacing/fixtures/aurora/aurora-strong.bmp` and
  `aurora-grid-<n>.bmp`, with `auroraUrl` at the refused port `http://127.0.0.1:9/…`) and, in the
  stale case, `auroraUrl` on the loopback server (`build/pacing/server.mjs`) with
  `auroraCheckOffsetMs`; every counted or zero-frame window starts after `drainFrames`, and
  `cleanupTestCase` checks that every request of the aurora agent was a `GET` to the loopback
  server.
- `tests/pacing/tst_issmarker.qml` tests the marker of the space station in the redraw interval
  ([pacing.md](pacing.md#the-iss-markers-term)): the interval of every update as the station enters Whole
  Earth, Close-up and Horizon at both 4K orientations against the rule at its instant, no more of them than the rule
  stepped through the same window makes,
  the updates of a start with the package's own maps and the bundled clouds and of an orbit that arrives later, Earth & Moon,
  two device pixels per logical pixel, no station, one update per change, the pause, Mars
  and the Sun. Its elements come through `issElementsOverride`, its `issUrl` is the refused port
  `http://127.0.0.1:9/…`, and every counted or zero-frame window starts after `drainFrames`. A case that
  expects one update and one frame waits for both, however long they take, before the quiet window in which no
  more may come. The intervals with and without the station are compared; what an update of the layer and an
  evaluation of the term cost in Qt's JavaScript engine is only logged.
- `tests/pacing/tst_isspathcost.qml` tests that the first frame with the station's path costs less than the view's
  start with the globe and the marker ([pacing.md](pacing.md#tests)). It compares CPU time, `utime` and `stime` of
  `/proc/self/stat`, so the host's load does not decide it. It has one test function, because the
  path's shader is compiled once per process. Its inputs are those of `tst_issmarker.qml`.
- `tests/pacing/tst_globecost.qml` tests that the first frame with the globe costs less CPU time than a fixed multiple of
  the first frame with Mars, in the median of 21 rounds ([pacing.md](pacing.md#tests)). Each round has a window of its own, whose graphics context
  starts without compiled shaders, and the script switches Mesa's shader cache off for this file
  (`MESA_SHADER_CACHE_DISABLE`), without which only the first round would compile them. Qt's own cache of program
  binaries needs no switch: with it the windows compile again all the same. A change of `shaders/earth.frag` that fails
  the test has made the first picture of the Earth slower ([renderer.md](renderer.md#shader-variants)).
- `tests/pacing/tst_iss.qml` tests the two ISS views ([pacing.md](pacing.md#tests)): their rates at real time over the updates of 10 s, the frame
  counter's line over a change of view, when
  the ground's speed is evaluated, the cuts, the ignored entries, the pause, what is drawn, 60 changes of view, the
  cloud map, the live and the fallback orbit, other bodies. Its elements come through `issElementsOverride` or, under a
  prefix of the case's own, from the loopback server (`build/pacing/server.mjs`), which can leave a request unanswered
  or hold its answer; the case without a server asks the refused port. Its live-cloud cases use the server too. Pausing
  an `EarthView` may itself draw one frame, also outside the ISS views, so a paused window starts after a drain that follows the
  pause. `cleanupTestCase` checks that every orbit and cloud-map request went to 127.0.0.1.
- `tests/pacing/tst_detailtiles.qml` tests the detail tiles' redraws, their loading order and their folders
  ([pacing.md](pacing.md#tests)). Its inputs are `detailTiles` and `detailTileBase` (the URL of a
  folder of `build/pacing/fixtures/detail/`, or of one below `detail-paths/` there, whose directory names the test encodes
  with `encodeURIComponent`). `normalSpecularMap` is a small picture that stands for both relief pictures; where one of them has to arrive
  at a chosen moment, `coarseReliefMap` or `normalSpecularMap` is a cloud map of the loopback server, which `holdMap` keeps back. The
  pictures held are read from the `Image`s `normalSpecularImage` and `coarseReliefImage`. It records the window's frames with a QML `Connections` made before the view exists, so
  they are delivered in the order of the view's own. One case removes the folder in use: `POST /_remove/<folder>` has the
  loopback server delete a folder of its fixture directory, by a plain name only.
- `tests/pacing/tst_issmodel.qml` tests when the station's model draws a new pose and how many frames that costs
  ([pacing.md](pacing.md#tests)). The test needs a model whose updates it controls, so it puts an `IssModel` over an
  `EarthView`, sets its instant and calls its `update()` on `redrawScheduler`'s `frameRequested`. The view orbits at a speed that gives
  about 10 updates a second. The table loaded while paused is the shipped one under a URL with a query, another
  picture for Qt's pixmap cache. Every counted or zero-frame window starts after `drainFrames`. A run of the poses
  ends with an update after a span of the clock, and its expected number of poses follows from the updates recorded.
- `tests/pacing/tst_skylabels.qml` tests the constellations' cost in updates, layouts and frames: one
  layout per scheduler update in a running night orbit at the night sky's interval, followed for 20 updates
  however long they take, nothing in a
  settled view, switching them on, pausing with them on and switching them off while paused, and no
  object of them with them or the night sky off ([pacing.md](pacing.md#tests)). As in
  `tst_skypacing.qml`, each view is shown only once every frame requested so far has been swapped
  (`drainFrames`), and each paused window, the settled resume's among them, starts after two more
  drains, once the frame of the last update before the pause and the frame a pause draws of its own have
  been swapped.
  `tools/pacing-test.sh` sets `TZ=UTC` and unsets every `LC_*` variable, so `LANG` (`C.UTF-8` in the
  gate environment) alone decides the info line's date and number formats, and preloads KI18n's QML
  library (below).
- `tests/node/measure.test.mjs` runs `tools/measure.sh` against fixture `/proc` and `/sys` trees
  in `build/scratch/measure-test/` with stub `nvidia-smi` and `journalctl` commands (gate step (f)). It covers the process names of wrapped programs
  (NixOS), the lock screen's greeter beside helper processes of the same name, files of `/proc` that are refused or gone, and the schedule of the samples too.

`EarthView` has inputs for tests, which the wallpaper leaves at their defaults unless noted:

- `clockStart` (ms since the Unix epoch) sets the instant the scheduler's clock shows, and
  `timeScale` (simulated seconds per real second) warps it: the pacing tests simulate minutes in
  seconds, and a render test pins an instant with `motion: "fixed"`, `timeScale: 0` and
  `clockStart`.
- `systemClockOffsetMs` is an input of the scheduler, not of `EarthView` (`findChild(view, "redrawScheduler")`): milliseconds
  added to every reading of the system clock. Unlike `clockStart` and `timeScale` it posts no update when it changes, which is how
  a system clock that is set looks to the scheduler.
- `pixelWidth`/`pixelHeight` override the size in device pixels used for pacing and for choosing the
  detail window, so a small test window paces and chooses like a large screen.
- `debugLogPeriodMs` shortens the frame counter's log period.
- `nightSky` is set to `false` in every test that creates an `EarthView` (and `NightSky: false` in
  every `WallpaperView` configuration), so those views draw and pace as the globe alone; only the
  night-sky tests (the `night-sky-*`, `milky-way-*` and `sky-labels-*` render cases,
  `tst_starfield.qml`, `tst_milkyway.qml`, `tst_skylabels.qml` and `tst_skybodies.qml` in
  `tests/render/` and `tests/pacing/`, `tst_skypacing.qml`, `test_nightSkyEntry`) turn it on, the settings test's views follow the page (on by default) and the
  README pictures (`tests/readme/tst_readme_pictures.qml`) show the product default (on).
  `NightSky.sizeScale` (default: the device pixel ratio) stands in for another ratio in
  `tst_starfield.qml` and `tst_skylabels.qml`.
- `solarEclipse` (default `true`) draws and paces the solar eclipse; off, the view draws and paces
  exactly as without it. The helpers whose views run at the real clock and assert the globe's rates
  pin it off, as they pin the night sky: `create()` of `tests/pacing/tst_pacing.qml` and of
  `tests/pacing/tst_maxquality.qml` (on the `WallpaperView`'s inner `earthView`). The tests with a
  pinned instant leave it on: no eclipse is in progress within two days of any of those instants
  (`tests/node/shadow.test.mjs`), so the term adds nothing there.
- `lunarEclipse` (default `true`) draws the Earth's shadow on the Moon (the night sky's and the Earth &
  Moon view's) during a lunar eclipse; off, both Moons are drawn without the term. The render tests of
  the lunar eclipse toggle it on one view; no pinned test instant lies inside a lunar eclipse's
  penumbral phase except those tests' own (`tests/node/shadow.lunar.test.mjs`), so no other helper
  pins it.
- `skyLabels` (default `false`) switches the constellations on; only the constellations' tests (the
  `sky-labels-*` render cases, `tst_skylabels.qml` in `tests/render/` and `tests/pacing/`,
  `test_skyLabelsEntry`, the translation pass) turn it on, so no other test helper needs to pin it.
- `milkyWayMap` (default `contents/textures/milkyway.ktx`) replaces the Milky Way map: the render tests
  set fixture maps and a missing file, the pacing tests a missing, a truncated and an uncached map.
- `skyMoonMap` (default `contents/textures/moon-sky.jpg`) replaces the Moon map of the night sky, read as
  a map whose northern and southern halves lie side by side: the
  render tests set the uniform grey fixture `build/render/fixtures/moon-grey.png`, the pacing tests
  uncached copies and a missing file. Harnesses that grab a view with the night sky on wait until
  `SkyBodies.settled` (the Moon map not requested, failed, or loaded and seen by an update).
- `dayMap`, `nightMap` and `normalSpecularMap` (default the shipped files) replace the Earth's three
  maps through the view's own bindings, so a body switch still clears and sets them; `bodyMapBase`
  (default `contents/textures/planets/`, a directory URL ending in `/`) is where the body maps and
  Saturn's ring strip are read. The body tests (`tests/render/tst_bodies.qml`,
  `tests/pacing/tst_bodies.qml`) and the live-cloud tests set them to fixtures; older harnesses that
  assign the Earth `Image`s' `source` directly keep working for the Earth, but a view whose sources
  were assigned that way no longer clears them on a body switch.
- `detailTiles` (default `false`) and `detailTileBase` (default `""`, a directory URL ending in `/`, with the
  `#`, `?` and `%` of the path percent-encoded) switch the [detail tiles](renderer.md#the-detail-window) on and name their
  folder. `tst_detailtiles.qml` in `tests/render/` and
  `tests/pacing/` sets them, to folders of generated tiles. The wallpaper sets them from its `DetailTiles` entry and the installed pack:
  `test_detailTilesWithoutPack` of `tst_wallpaperview.qml` checks the entry's values without a pack,
  `tests/pack/tst_packwallpaper.qml` the wallpaper with one ([The detail pack](#the-detail-pack)).
- `body` (default `"earth"`) shows another body or the Sun; only the body tests, the Sun's tests
  (`tests/render/tst_sun.qml`, `tests/pacing/tst_sun.qml`) and the body and Sun cases of
  `tst_wallpaperview.qml`, `tst_infoline.qml`, `tst_liveclouds.qml` and `tst_detailtiles.qml` set it, so no other helper pins
  it.
- `sunImage` (default `""`) gives the Sun's item a local picture of its disc, read and shown as the
  live image is, without any request ([renderer.md](renderer.md#the-sun)); the read-only
  `sunImageDisc` is the disc found in it. `tests/render/tst_sun.qml` sets it to the fixtures above,
  `tests/pacing/tst_sun.qml` to `build/pacing/fixtures/sun-picture-<n>.png` (64×64 discs, each loaded by
  one case only). The wallpaper leaves it empty.
- `sunLiveImage` (default false here; the wallpaper passes `SunLiveImage`, default true),
  `sunCheckIntervalMin`, `sunImageUrl`, `sunImageCheckOffsetMs` and `sunImageRequestTimeoutMs` are the
  Sun's live image and its test inputs ([sun-image.md](sun-image.md#tests)); every test view leaves the
  live image off or points `sunImageUrl` at 127.0.0.1 (below).
- `auroras` (default false here; the wallpaper passes `Auroras`, default true) fetches NOAA's aurora
  forecast while the Earth is shown; `auroraUrl` (NOAA's URL by default), `auroraCheckOffsetMs` and
  `auroraRequestTimeoutMs` (NaN: the agent's random offset and its 120 s limit) are its test inputs,
  and `auroraGridImage` (default `""`) gives the view a local grid picture in place of the forecast:
  its cap bound read back from its grid rows, no Observation Time, never stale, no request. The
  read-only `auroraGridShown`, `auroraCapBound`, `auroraObservationMs` and `auroraGridSource` change
  only with the scheduler's updates ([aurora-data.md](aurora-data.md#tests)). Every test view that
  turns `auroras` on points `auroraUrl` at 127.0.0.1 or sets `auroraGridImage` (below):
  `tests/pacing/tst_aurora.qml` sets `auroraGridImage` with `auroraUrl` at the refused port
  `http://127.0.0.1:9/…`, and its stale case points `auroraUrl` at the pacing run's loopback server.
  Every configuration helper of a pacing file that creates a `WallpaperView` pins `Auroras: false`
  (`tst_wallpaperview.qml` `config()`, `tst_infoline.qml` `config()`, `tst_maxquality.qml` `config()`,
  `tst_eclipse.qml` and `tst_earthmoon.qml` `wallpaperConfig()`); the aurora cases of
  `tst_wallpaperview.qml` turn it on with `WallpaperView.auroraUrl` at `http://127.0.0.1:9/…`. Those
  files check in `cleanupTestCase` that the aurora agent made no request, or only to 127.0.0.1.
- `iss` (`EarthView`'s own default is false; the wallpaper passes `Iss`, on by default) and `issWanted` (default: on
  in an ISS view) fetch the ISS's elements from CelesTrak while the Earth is shown; `issUrl` (CelesTrak's URL by
  default), `issCheckOffsetMs` and `issRequestTimeoutMs` (NaN: the agent's random offset and its 30 s limit) are the
  request's test inputs, and `issElementsOverride` (default `null`) gives the view elements, an object with the fields
  of `parseCsv`, in place of a request. `issStore` (default `null`) is where the last orbit is kept between two starts;
  only `main.qml` names the user's file (`WallpaperView.issStoreFile`), so a test stores nothing and starts without an
  orbit unless it gives a view a store or a file. The read-only `issElements` changes only with the scheduler's updates
  ([iss-data.md](iss-data.md#tests)). Every test view that turns `iss` or `issWanted` on or has the `view` `issChase`
  or `issAbove` points `issUrl` at 127.0.0.1 or sets `issElementsOverride`. The configuration helpers named above that
  pin `Auroras: false` pin `Iss: false` too, and so do `config()` of `tests/clouds/tst_aurorawallpaper.qml` and the
  raw configuration of the live Sun image's default case in `tst_wallpaperview.qml`; the ISS cases of
  `tst_wallpaperview.qml` and the auroras' default case set `WallpaperView.issUrl` to `http://127.0.0.1:9/…`. Those
  files check in `cleanupTestCase` that the orbit's agent made no request, or only to 127.0.0.1. With `iss` on and
  usable elements the view draws the station's marker, label and path, and the marker's motion enters the redraw
  interval; helpers that assert the globe's own rates leave `iss` at its default. The read-only `issView`,
  `shownIssView` and `issLive` tell the ISS view chosen, the one drawn, and whether it flies live elements;
  `issWaitTimer`, `issModelLoader` and `issModel` are its parts by object name. `issPath` (default `true`) switches
  the path alone. Two inputs of the parts, found by object name, stand in for another device pixel ratio: `sizeScale`
  of `issLayer` (device pixels per logical pixel of what is drawn) and `issPixelScale` of `redrawScheduler` (of the
  marker's step); both are the device pixel ratio unless a test sets them.
- `bandAnimation` (default false) lets the bands of Jupiter and Saturn flow; only the band cases of
  the body tests set it. The flow's phase follows the scheduler's simulated instant, so a pinned
  `clockStart` with `timeScale: 0` pins it.
- `cloudMode` is set to `off` in the render and pacing tests (the bundled clouds where a render case
  or the info-line screenshots select them); `bundledCloudMap`, `liveCloudsBaseUrl`, `liveCloudCheckOffsetMs` and
  `liveCloudRequestTimeoutMs` are the live-cloud tests' inputs (below).

## Live-cloud tests

The cloud modes and the live-cloud fetch policy are described in [clouds.md](clouds.md). Their
tests:

- `tests/node/clouds.test.mjs` tests `package/contents/ui/clouds.mjs` in Node (gate step (f)): the
  policy and the hub with fake views on a simulated clock, including the worst-case requests and
  bytes per day.
- `tests/node/cloud-worker.test.mjs` tests the worker, `package/contents/ui/cloud-worker.mjs`, with a fake `WorkerScript` and a fake
  `XMLHttpRequest` that answers in Qt's order of ready states: the request's header, packed and whole pictures byte for byte, unusable files, the
  reason in the reply for a file that is not packed,
  `304`, the transfer of a known version cut short at `LOADING` and never at `HEADERS_RECEIVED`, aborts at every stage, and the longest
  text a message can carry. Its maps are generated (`tests/node/cloud-map-fixtures.mjs`).
- `tools/clouds-test.sh` (gate step (i)) runs `tests/clouds/tst_liveclouds.qml` with
  `qmltestrunner` in the render test's environment (xcb on `xvfb-run --auto-display`, the OpenGL
  RHI, Mesa llvmpipe, checked with `glxinfo`). `tests/clouds/cloud-fixtures.mjs` writes its cloud maps into `build/clouds/fixtures/`:
  `map1.jpg` and `map2.jpg`, two maps of 1024×512 in the server's form, which are packed; `whole.jpg` (2048×1024) and `large.jpg`
  (8192×4096), progressive and so shown whole; `truncated.jpg`; and `garbage.jpg`, no JPEG. Decoded, `whole.jpg` is above Qt Quick's 2 MiB cache of
  unreferenced pictures, as the real maps are, so a released one is gone. The script adds the grey day map, the black night map and the flat relief and water
  map, starts the loopback server `tests/clouds/server.mjs` on 127.0.0.1 with a
  port the system picks, writes its address to `build/clouds/server.mjs` for the test to import, and
  stops the server on every exit path. The server refuses to serve on anything but 127.0.0.1. It
  stands in for the live cloud server under per-test path prefixes: `/<prefix>/images/<resolution>/clouds.jpg` with an ETag,
  `304` for a matching `If-None-Match`, and each prefix's behaviour (ETag, HTTP status, no
  answer, delay, which body, the condition ignored, the connection cut after half the map, the map sent slowly in ten parts, one
  resolution failing) set by
  `POST /_control/<prefix>`. Its request log, read by
  `GET /_log/<prefix>`, has each request's condition and status and whether the whole answer was sent. Each test case uses its own prefix as the views'
  `liveCloudsBaseUrl`, so the
  hub's state for its URLs is its own. The views' clocks stand still (`timeScale` 0) and the cases
  move them by setting `clockStart`; a fixed `liveCloudCheckOffsetMs` puts the checks at known
  times, and a short `liveCloudRequestTimeoutMs` makes a request that is never answered fail
  quickly. One case runs the clock fast to exercise the real check timer, and one lets the view orbit. The script fails on a
  failing, erroring or skipped test, on a test file that does not load, and when a HEAD request for a cloud map
  reached the server; the test's `cleanupTestCase` checks that every request of the hub was a GET to 127.0.0.1.
  The cases with a map that cannot be packed, held whole or unusable, check that the journal line about it ([clouds.md](clouds.md#live-map)) comes exactly once
  per transferred file, with its address and the reason.
  The views take the fixture globe maps through `dayMap`, `nightMap` and `normalSpecularMap`. The cases tell a live map by
  `CloudLayer.shownPicture` (its ETag, URL and id), because its image's `source` is the picture itself.
  - **Requests:** the condition and the status of every request; a change of the view and a flight; two, three and four views; a near and a
    far view, which share the `8192x4096` file, in both orders, over three windows, with a map that cannot be packed and with that file
    failing (`failSize`); two near views, one with `fineClouds` false, which share that file too; one view between near and far; a view destroyed or left
    during a transfer; a pause during one; the backoff, a time-out, a cut transfer and a closed port.
  - **What is shown:** the return from Off, Built-in, Mars and the Sun and to another size without a request, and without the bundled map or a
    frame without clouds between; whole maps; unusable files over three windows, transferred once.
  - **A newer smaller map and an older larger one** (`test_olderLargerMap`, `test_currentLargerMap`, `test_olderLargerMapBesideFarView`,
    `test_olderLargerMapWantedWhilePaused`, `test_waitEndsWhilePaused`): the way into Close-up from Whole Earth and `fineClouds` switched on. The view's
    `liveCloudCheckOffsetMs` is changed between its first requests of the two files, so that each file's state has its own offset. The larger map's one request comes at its own offset
    and ends with a new version, a `304` or a failure (`failSize`); every map shown from the wait on is recorded. A larger map of the same or of a later window, which a second view brought, is shown at
    once. The other cases have a far view beside the waiting one, the larger map wanted while paused, and a wait that another view's check ends while the
    waiting view is paused.
  - `test_otherBody` shows Mars (the shipped map) and checks that no request is made and no cloud map
    held, also across a window's check;
    `test_sun` does the same for the Sun over three windows' checks, checks that the hub made no request
    of any URL meanwhile, and walks the Sun view's object tree: every `Image` holds an empty source or a
    `file:`/`qrc:` URL, with the Sun's live image off (the `EarthView` default; its requests are tested
    in `tst_sunimage.qml`, below).
  - **While paused** (`test_liveMapWhilePaused`, `test_firstMapWhilePaused`, `test_modeWhilePaused`, `test_modeAndBackWhilePaused`): updates and
    frames counted after a drain, and grabbed pictures compared. A `Timer` of the test keeps running, because Qt Quick draws a frame when the last timer of the
    process stops ([pacing.md](pacing.md#pause)). A pause at an exact stage of a transfer is made in a signal handler: the end of the request's time
    limit is the arrival of the file, `CloudLayer.shownChanged` a picture that is ready.
  - Three cases take the view's `bundledCloudMap` from the loopback server (`whole.jpg` under a
    prefix of its own, so its reload reaches the server). The two returns to the Earth delay it with the prefix's
    `delayMs`, so that it finishes loading after the three small Earth maps; the mode change holds it with `holdMap`.
    While `holdMap` is true the server logs the requests of the prefix's maps and keeps their answers; the control
    request that sets it to false sends them in order. `test_returnToEarthWaitsForClouds`
    (rows `bundled`, `live`, `off`) switches the Earth to Mars, delays the maps and switches back; it records each window `afterAnimating` (through a QML
    `Connections`), each change of `earthEffect.visible` and of the view's `ready` at which the Earth is
    shown without clouds in a mode other than `off`, and asserts that there is none. In the row `bundled` the three
    Earth maps were `Image.Ready` before the cloud map, which was requested again; in the row `live` the picture held is
    shown and neither map requested; the `off` row asserts that the Earth is shown with no cloud map and no request.
    `test_pendingReturnWaitsForClouds` makes the same return with Earth → Mars → Earth issued in two
    scheduler updates of one event-loop turn, before the switch's second phase.
    `test_modeChangeKeepsGlobe` switches the cloud mode `bundled` → `off` → `bundled` while the Earth is
    shown and asserts that the globe is never hidden and the clouds go off and on again: they stay off, also in a frame
    drawn meanwhile, until the case has the held map answered.

  `tests/clouds/tst_cloudswallpaper.qml`, in the same run, tests the `FineClouds` entry of the assembled `WallpaperView`. The view is
  created hidden and so paused; its live maps' base URL, check offset and standing clock are set before it is shown, and the other live
  data are off with their URLs on a refused loopback port. With the entry `false` it checks the server's log for a start in Close-up and
  for all eight views and a fine-tuned zoom of 4 in two windows: one GET a window, each of the `4096x2048` map, and live clouds in every
  view. Without the entry, and with `"false"` and `0`, Close-up asks for the `8192x4096` map. Switched off in Close-up, the view shows the picture
  held at half its size and requests nothing in that window and the smaller map in the next one; switched on again it makes one request for the larger
  map; live clouds are shown throughout. A change while paused causes no request, no update and no frame until the resume.

  Logs are kept in `build/clouds/` (`clouds.log`, `server.log`, `xvfb.log`).

## Live Sun image tests

The Sun's live image and its fetch policy are described in [sun-image.md](sun-image.md). Their tests:

- `tests/node/sunimage.test.mjs` tests `package/contents/ui/sunimage.mjs` in Node (gate step (f)):
  the policy, the limb rule, base64 and the agent with fake views on a simulated clock, including the
  requests and bytes per day per interval.
- `tools/clouds-test.sh` (gate step (i)) also runs `tests/clouds/tst_sunimage.qml`, in the same
  `qmltestrunner` process and against the same loopback server as the live-cloud tests. The script
  writes three stand-ins for SDO's picture into `build/clouds/fixtures/` with ImageMagick:
  `sun1.jpg` and `sun2.jpg` (1024×1024 JPEGs with a disc of SDO's geometry, centre 511.5 and radius
  482.5 px, in two colours each, and a pure blue caption block in the rows below the disc) and
  `nodisc.jpg` (a blob spanning 20 % of the width). The server answers `GET` and `HEAD`
  `/<prefix>/assets/img/latest/latest_1024_HMIIC.jpg` (SDO's path) with SDO's headers (`ETag`,
  `Last-Modified`, `Cache-Control: no-cache, no-store, must-revalidate`) and 304 without a body when
  `If-None-Match` equals the `ETag` or, without it, `If-Modified-Since` equals the `Last-Modified`;
  `POST /_control/<prefix>` sets `sdoBody` (`sun1`, `sun2`, `nodisc` or `garbage`), `sdoEtag`,
  `sdoLastModified`, `status`, `hang`, `delayMs`, `cut` (half of the picture, then the connection is
  closed) and `sdoShort` (the whole picture's `Content-Length`, but a chunked body that ends after half
  of it), and `GET /_log/<prefix>` lists each request with its `If-None-Match`, `If-Modified-Since`,
  `User-Agent` and `Accept-Language`. `sdoShort` stands in for a cut connection that Qt reports as a
  complete 200: `cut` gives that only now and then and status 0 otherwise, while `sdoShort` always
  reaches QML as a 200 with half the body. The views show the Sun
  with `sunLiveImage: true` and `sunImageUrl` on their case's prefix, a fixed
  `sunImageCheckOffsetMs` and a short `sunImageRequestTimeoutMs`; their clocks stand still and the
  cases move them by setting `clockStart`. A refused connection (status 0, the lock screen's and the
  offline case) uses `http://127.0.0.1:9/…`, where nothing listens. Qt keeps the connection of an
  aborted request open, so aborts are checked on the client side: the agent has nothing in flight,
  no failure is counted, and a late answer is ignored. `cleanupTestCase` checks that every request of
  the agent went to 127.0.0.1, and every case fails on any warning.

## Live aurora tests

The aurora layer, its fetch policy and its commit are described in
[aurora-data.md](aurora-data.md). `tools/clouds-test.sh` (gate step (i)) also runs
`tests/clouds/tst_aurora.qml`, in the same `qmltestrunner` process and against the same loopback
server as the live-cloud and Sun image tests:

- Before the server starts, `tests/clouds/aurora-fixtures.mjs` writes into `build/clouds/fixtures/`
  two complete OVATION files in NOAA's format built with `tests/node/aurora-fixtures.mjs`
  (`ovation1.json`, upstream's oval for Kp 7, observed 2026-12-22T01:28:00Z and forecast 02:45:00Z;
  `ovation2.json`, Kp 4, 01:58:00Z and 03:15:00Z), the first half of `ovation1.json`
  (`ovation-garbage.json`), three local grid pictures encoded by `aurora.mjs` itself (`grid-a.bmp`,
  `grid-b.bmp` and `grid-empty.bmp`, of the two files and of an all-zero grid) and a module
  `aurora-fixtures.mjs` with each fixture's cap bound and Observation and Forecast Time as
  `aurora.mjs` computes them, which the test imports.
- The server answers `GET` and `HEAD` `/<prefix>/json/ovation_aurora_latest.json` (NOAA's path) with
  NOAA's headers (`Content-Type: application/json`, `Cache-Control: max-age=60`, `Expires`,
  `Vary: Accept-Encoding`, `Access-Control-Allow-Origin: *`, the weak `ETag` and `Last-Modified`),
  the body gzip-encoded when `Accept-Encoding` has gzip and always chunked without `Content-Length`,
  and 304 without a body when `If-None-Match` equals the `ETag` or, without it, `If-Modified-Since`
  equals the `Last-Modified`. `POST /_control/<prefix>` sets `noaaFile` (`ovation1`, `ovation2` or
  `garbage`), `noaaEtag`, `noaaLastModified` (`""` sends none), `status`, `hang` and `delayMs`;
  `GET /_log/<prefix>` lists each request with its `If-None-Match`, `If-Modified-Since`,
  `Accept-Encoding` and the encoding served (`gzip`, `identity`, or `""` for a 304). The script prints
  how many aurora requests reached the server. The server reads each fixture file on first use and
  keeps it; a request whose fixture is missing from its directory is answered 500 (the reason
  printed) and the server keeps running, so `tools/pacing-test.sh` can start it over a directory with
  only the aurora fixtures.
- The views show the Earth with the fixture globe maps, `auroras: true`, `auroraUrl` on their case's
  prefix, an `auroraCheckOffsetMs` of one minute and the product's request limit, because the limit
  also covers the worker's parse and encode, whose duration depends on the machine's load. Only the
  hung-request case sets a short `auroraRequestTimeoutMs`, on a view whose one GET the server never
  answers. The views' clocks stand still and the cases move them by setting `clockStart`. Every
  counted or zero-frame window starts after `drainFrames` ([pacing.md](pacing.md#tests)). A refused
  connection (status 0, the lock screen's and the offline case) uses `http://127.0.0.1:9/…`, where
  nothing listens; the local-picture cases point `auroraUrl` there as well and check that the agent
  made no request of it. Qt keeps the connection of an aborted request open, so aborts are checked
  on the client side: the agent has nothing in flight, no failure is counted, and a late answer is
  ignored. `cleanupTestCase` checks that every request of the agent was a `GET` to 127.0.0.1, and
  every case fails on any warning except one: Qt 6.12 logs
  `QObject::connect(QJSEngine, QtObject): invalid nullptr parameter` once for every `WorkerScript` it
  creates (also for an empty worker script), so each case expects it once per worker its views create.
- An answer reaches the layer through the worker's thread, which has the lowest priority and on a loaded machine runs
  seconds late. A case that then expects a commit within a set time first waits until the layer has the answer
  (`lastCheckMs` at the check's instant), as `test_samePictureWhilePausedCommitsOnResume` does; from there the picture's
  load and the commit follow within 0.1 s also on an [overloaded machine](#continuous-integration).
- `tests/clouds/tst_aurorawallpaper.qml` runs the assembled `WallpaperView` against the same server,
  with `WallpaperView.auroraUrl` on its case's prefix and the inner view's clock stopped at
  2026-12-22T02:00Z (inside `ovation1.json`'s freshness) before it is shown: with `Auroras` at its
  default nothing while paused, then exactly one GET and the grid committed with the file's cap bound
  and the shader's term on; with `Auroras` off, with Mars, the Sun or the Moon, and while paused no
  request; switched on or back to the Earth exactly one GET; switched off the grid released. The paused case counts
  requests only once the view's worker is set up. Qt runs every worker script of an engine in one thread of the lowest
  priority, in the order of their creation, and logs the warning above there. The case therefore creates a worker of its
  own after the view's (`tests/clouds/worker-echo.mjs`, which sends every message back) and waits for its reply. The
  layer creates its worker in a call posted with `Qt.callLater`, so the case posts the creation of its own after that.

## Live ISS orbit tests

The orbit's request policy and its commit are described in [iss-data.md](iss-data.md).
`tests/node/issorbit.test.mjs` tests the agent (`package/contents/ui/issorbit.mjs`) in Node (gate step (f))
with fake views on a simulated clock and logs the largest numbers of requests of its 30-day simulations.
`package/contents/ui/IssOrbit.qml` performs the agent's requests, and `package/contents/ui/IssStore.qml` keeps its record
in a file.
`tools/clouds-test.sh` (gate step (i)) also runs `tests/clouds/tst_iss.qml`, in the same `qmltestrunner`
process and against the same loopback server as the live-cloud, Sun image and aurora tests. Its views
draw the station from the elements they receive ([renderer.md](renderer.md#the-space-stations-marker-label-and-path)):

- The server answers `GET` and `HEAD` `/<prefix>/NORAD/elements/gp.php?<query>` (CelesTrak's path) with
  CelesTrak's headers (`Content-Type: text/plain; charset=UTF-8`, `Vary: Accept-Encoding`, no validators
  and no cache headers), gzip-encoded when `Accept-Encoding` has gzip. `POST /_control/<prefix>` sets
  `issText` (the body, by default an archived answer of CelesTrak), `issRedirect` (the address of a 301,
  `""` for none), `status`, `hang`, `delayMs` and `hold`. While `hold` is true the server logs the requests of
  both paths and keeps their answers, each with the behaviour in force when its request arrived; the control
  request that sets it to false sends them in order. A case that checks the state before an answer, or an answer
  that comes too late, holds the answer until it has checked that state. `/<prefix>/moved/gp.php` serves the same
  text and never redirects: a target for `issRedirect`. `GET /_log/<prefix>` lists each request of both paths
  with its query, `If-None-Match`, `If-Modified-Since` and `Accept-Encoding`. The script prints how many orbit
  requests reached the server.
- The views show the Earth with the fixture globe maps, `iss: true`, `issUrl` on their case's prefix and
  `issCheckOffsetMs` of one hour. Their clocks stand still and the cases move them by setting `clockStart`;
  views that share a URL are moved together, because the agent takes a view with an earlier clock for a
  clock moved back. One case runs the clock to exercise the check timer. The refused connection and the
  redirect to an address out of reach use `http://127.0.0.1:9/…`, where nothing listens.
- Every case fails on any warning except the one the stop after two refusals is expected to log, and
  `cleanupTestCase` checks that every request of the agent was a `GET` to 127.0.0.1.
- `tests/clouds/tst_isswallpaper.qml` runs the assembled `WallpaperView` against the same server, with
  `WallpaperView.issUrl` on its case's prefix, `issText` set to an element set of 2026-12-22 and the inner view's
  clock stopped at 2026-12-23T09:46Z over Prague Castle, where the marker is in front of the globe, before it is
  shown: with the default configuration no request while paused, and once shown exactly one GET, the marker, its label
  and the path; with `IssPath` off the marker without the path; with `Iss` off, with Mars, the Sun or the Moon (a
  stored ISS view included), and while paused no request and nothing of the station drawn; switched on or back to the
  Earth exactly one GET; with `Iss` off or without its entry in each ISS view one GET, the live orbit, the station's
  model, the path in Above the ISS alone and no marker or label, and back in Whole Earth no further GET, with marker,
  label and path only when `Iss` is not off. The checks of the ISS views are made once the globe is shown (`ready`):
  the model exists before the globe's maps are loaded, while the marker, the label and the path are decided by the
  first update that finds them.

- `tests/clouds/tst_issstore.qml` tests the file that keeps the orbit between two starts
  ([iss-data.md](iss-data.md#the-record)) with `EarthView.issStore` and `WallpaperView.issStoreFile`, at the instant and
  with the element set of `tst_isswallpaper.qml`. Each case has its own prefix and its own file in
  `build/clouds/iss-store/`. The agent keeps an address's state as long as the QML engine lives, so a start with a record
  is an address it has not seen and a record written before the view exists. The records are literal text. The first look
  at a record compares it with the clock, so a `WallpaperView` begins hidden and with the station off until its clock is
  set. The cases: without a file one GET, and the file then holds the address, the instant and the nine numbers; a
  success an hour ago, in Whole Earth and in ISS Chase with `Iss` off, no GET and the live orbit in every ready frame; one
  25 hours ago, the stored set until the one GET is answered; with the station off or Mars neither read nor written;
  paused during the request, after its answer and with the clock moved back, read again and written only after the resume;
  another process's success or first refusal written to the file during such a pause, taken over and kept; the same set
  again, written without an update or a frame; a folder with a space, `#`, `%` and `?` in its name; two wallpapers on one
  file; none without `issStoreFile`.
  The script puts the damaged and the unwritable files into the folder: an empty, a truncated and a random file, a section
  header without its end, a file of mode 444, and an empty folder of mode 555, which `rm -rf` can still remove. Each costs one
  GET, the station is shown, and where writing is possible the file then holds a valid record. Only the broken header makes
  Qt print a warning. The test reads the files' bytes with `XMLHttpRequest`, for which the script sets
  `QML_XHR_ALLOW_FILE_READ=1`. With `QML_XHR_ALLOW_FILE_WRITE=1` it also writes the other process's record that way: the
  `Settings` objects of one process share what Qt holds of a file, so a record written through one would be known to the
  view's store without a read.

## Aurora data tests

The aurora forecast's module, its worker and its fetch policy are described in
[aurora-data.md](aurora-data.md). Their tests:

- `tests/node/aurora.test.mjs` tests `package/contents/ui/aurora.mjs` in Node (gate step (f)):
  parsing NOAA's format and its failures, the quantisation, the picture's layout read back by a BMP
  decoder in the test, the ridge against the analytic oval, the cap bound, staleness, the agent with
  fake views on a simulated clock (URLs on `127.0.0.1:1`, answered by the test), the requests and
  bytes per day, whose figures it logs, and `auroraUniforms`, the globe shader's aurora uniforms: on
  only with every condition met, off for each single one flipped (the auroras off, another body or the
  Sun, no grid, no cell of at least 4 %, 1 ms past the staleness limit), the phase from the
  Observation Time, and the poles.
- `tests/node/aurora-worker.test.mjs` tests `package/contents/ui/aurora-worker.mjs` in Node (gate step
  (f)): it installs a fake `WorkerScript` and a fake `XMLHttpRequest` as globals before it imports the
  worker, and checks the message protocol (the GET and its headers, the replies for a 200, a 304,
  garbage and status 0, and the abort). It is a file of its own because the worker assigns process
  globals.
- `tests/node/aurora-fixtures.mjs` builds synthetic files in NOAA's format: upstream's `synthOvation`
  oval for a Kp, any per-cell function, and variants with a triple removed, duplicated, appended or
  replaced, or the text cut short. It imports no Node built-in, so the QML test imports it too; its
  name keeps it out of the `*.test.mjs` glob.
- `tests/qml/tst_aurora.qml` (gate step (g)) imports the module and the fixtures in Qt Quick and
  checks that the Kp 7 file gives Node's answers (times, maximum, cap bound, URL length), that the
  picture's `data:` URL decodes in an `Image` to 4096×19, and that a `WorkerScript` running the worker
  answers a request to `http://127.0.0.1:9/…` (nothing listens there) with status 0 and no texture.

## Settings page

The settings page (`package/contents/ui/config.qml` and `package/contents/ui/settings/`) is described
for users in [settings.md](settings.md). Its structure:

- `config.qml` is a `ColumnLayout` with one typed `cfg_<Entry>` property per entry of
  `contents/config/main.xml` (`string`, `bool` or `real`, with the schema's default), the properties
  the hosts set (`configDialog`, `wallpaperConfiguration`), `formLayout` (the seven sections' form
  layouts, which the desktop dialog aligns its own form with) and the signal `configurationChanged`.
  It hands the current values to the sections as one object and applies the entries they ask to write.
- Each section is a `Kirigami.FormLayout` with QtQuick Controls; it reads the values, and writes only
  on user input, through the rules of `settingslogic.mjs` (Node-tested). A control therefore shows
  whatever a host writes into the `cfg_` properties, in any order.
- No Plasma import (System Settings' screen-locker module registers only a placeholder
  `org.kde.plasma.plasmoid`), no scroll view (both hosts scroll), no timer, no network request.
- Each section reads the body shown (`config.mjs` `settingsFromValues(values).body`) and shows what
  applies to it: Earth-only items are hidden with `visible`, which also hides their form labels.
  The translated body and place names come from `BodyNames.qml`.
- The Display section learns the detail pack's state from `DetailPack.qml`, which it asks when its switch comes into view, when the
  switch is used and when the application becomes active. It counts the files with a `DetailFolder` that it creates for one
  look and destroys.
- Wrapping texts, the body radios and the quick-place and body-place buttons are capped at 20 grid
  units: a Kirigami form layout
  aligns to the widest item of every layout it is twinned with (`FormLayout.qml`
  `trailingPlaceholder`), so an uncapped paragraph would widen every section and the desktop dialog's
  own form.

Plasma shows the page in two hosts, which exchange values with it differently;
`tests/settings/SettingsHost.qml` reproduces both, function by function:

- **Desktop dialog** (plasma-desktop `desktoppackage/contents/configuration/ConfigurationContainmentAppearance.qml`):
  `loadSourceFile()` creates the page once to learn its `cfg_` keys, then again with
  `configDialog`, `wallpaperConfiguration` and those `cfg_` values; every `cfg_<Key>Changed` runs
  `checkUnsavedChanges()`; Apply and OK run `saveConfig()`, which copies every `cfg_` value into the
  configuration. The dialog has no Defaults button.
- **Screen-locker settings** (kscreenlocker `kcm/ui/WallpaperConfig.qml`): the same creation, then
  every `cfg_<Key>Changed` writes into the configuration at once, and the configuration's
  `valueChanged` is written back into `cfg_<Key>`. Its Defaults button resets the configuration
  (kscreenlocker `settings/appearancesettings.cpp` `defaults()`), whose `KConfigPropertyMap` then
  emits `valueChanged` per entry (kconfig `src/qml/kconfigpropertymap.cpp` `loadConfig`); the harness
  does this in a shuffled order.

Run the tests (after `tools/build.sh`):

```sh
nix develop --command tools/settings-test.sh
```

`tools/settings-test.sh` (gate step (j)) runs `qmltestrunner` on its own `xvfb-run --auto-display`
display (screen 1280×4100, so the whole page fits and every control can be clicked; the harness window
is 4000 px high, as the page reaches 3640 px right after it loads in the Earth & Moon view) with the xcb
platform, the OpenGL RHI and Mesa llvmpipe, `TZ=UTC`, `QML_XHR_ALLOW_FILE_READ=1` (the harness and the
shipped-copy test read `main.xml` and `CREDITS.md`) and every `LC_*` variable unset. A stand-in for `xdg-open`, with which Qt
opens an address in the browser, is first in `PATH`: it writes the address to `build/settings/opened-addresses.txt`, so no click
starts a browser. The passes:

1. `tests/settings/tst_settingspage.qml` under `LANG=C.UTF-8`: the page loads in both protocols with
   exactly one `cfg_` property per entry; each control, clicked, typed or dragged, changes its entry
   (desktop: unsaved changes and Apply; screen locker: an immediate write), the two night-sky switches
   included; the constellations switch is unavailable while the night sky is off, a click on it writes
   nothing, and switching the night sky off and on keeps its value (also when the screen locker's
   configuration switches the night sky off); a `WallpaperView` fed with the applied configuration
   shows the view, place, motion, cloud mode, frame-rate cap, frame counter, info line and
   constellations chosen (its live clouds pointed at a loopback address where nothing listens), and
   with the night sky switched off on the page it loads nothing of the night sky, with the
   constellations switched on it loads them; Defaults restores the documented defaults in the page and
   its controls, the night sky on and the constellations off included; ISS Chase and Above the ISS are offered with
   their help for the Earth only, and in each, in both protocols, the sliders, the reset, the motions, the speed and
   the direction are disabled with their notes and show the stored choices, clicks on them write nothing, the place
   stays enabled with its note, and Whole Earth brings all back; with another body a stored one shows as Whole
   Globe, and Tab from Far Out reaches both; the place search finds
   Prague (Down, Return), `praha` chooses Prague (Return), `münchen` finds Munich, `lodz` and `łódź` find Łódź, a nonsense query says so, Escape clears; quick
   places and manual coordinates (`91`, `abc`, empty and `50,5` rejected); the EUMETSAT notice, the
   Earth Now credit, the imagery and water credit (its whole text), the sky data credit, the SDO credit, the aurora forecast credit ("Aurora forecast:
   NOAA SWPC"), the credit of the ISS's orbit and model, the "not affiliated" paragraph of `CREDITS.md` and `clouds.matteason.co.uk` are
   visible in every cloud mode; in both protocols nothing extends beyond the page at 30 grid units (the desktop
   dialog's minimum) and at 640 px, and each text of the About section wraps within its width and is shown whole; for each of the ten bodies at both widths the sections show what applies
   (no Earth-only item or form label left for another body, the body's places in upstream's order,
   "As seen from the Earth", the disabled clouds with their note, the band switch only for Jupiter
   and Saturn, "Whole Globe" and "Globe position:", for the Sun only the Place note and "Stay above
   the place" and "Orbit" with the Sun's help texts, no horizontal overflow); with the Sun a stored
   "sun" or "fromEarth" motion shows "Stay above the place" and is kept on Apply, selecting the Sun
   keeps the other bodies' places, Defaults restores the Earth, and Shift+Tab reaches the Sun's radio;
   the Sun's live-image switch and check interval are shown for the Sun only, write `SunLiveImage` and
   `SunCheckInterval` in both protocols (the interval chosen with the keyboard), the interval stays
   shown but disabled with the switch off, a stored interval of 45 shows "Every 30 minutes" and is
   kept on Apply, Defaults restores them, and Tab reaches both; the auroras switch and its help are
   shown for the Earth only (no form label left for another body), the switch writes `Auroras` in both
   protocols, a body change neither shows nor writes it and the stored value is kept while hidden,
   Defaults restores it on, Tab from the night-sky switch reaches it and Space toggles it, and a
   `WallpaperView` fed with the applied configuration has the auroras on by default and off after the
   switch is clicked (its `auroraUrl` on the refused port `http://127.0.0.1:9/no-noaa`; every aurora
   request of the file went to 127.0.0.1); the station's switch and its path's are shown with their help for the
   Earth only, write `Iss` and `IssPath` in both protocols and keep their values while hidden, the path's switch can
   be used only while the station is on or an ISS view is chosen (by default both are on and usable; one click on the
   station's switch greys out the path's, which keeps its tick), Defaults restores both on, Tab from the auroras
   switch reaches them and Space toggles them, and a `WallpaperView` fed with the applied configuration has the
   station and its path on by default, makes one request for the orbit with the untouched defaults, one after the
   station is switched on, none after it is switched off and one in ISS Chase whatever the switch says (its `issUrl`
   on the refused port; every such request of the file went to 127.0.0.1); without a detail pack the detail tiles'
   switch, its help and the button are shown for the Earth only, the switch writes `DetailTiles` in both protocols and
   keeps its value while hidden, Defaults restores it on, Tab from the station's switches reaches it and then the
   button, Space toggles it, one click on the button opens exactly the Releases page's address and nothing else opens
   one, and a `WallpaperView` fed with the applied configuration has the tiles on by default and off after a click;
   the switch of the finest live clouds and its help stand below the cloud modes for every body, the switch writes
   `FineClouds` in both protocols, is disabled with Built-in or Off and with another body, where it shows the stored value
   and a click on it writes nothing, Defaults restores it on, Tab from the cloud modes reaches it and Space toggles it, and a
   `WallpaperView` fed with the applied configuration has the finest live clouds on by default and off after a click;
   the body radios, a body's place buttons and the band switch work through both protocols and from the keyboard (Tab,
   Space), selecting a body writes `Body` only, each body keeps its last place across switches, and a `WallpaperView`
   fed with an applied Jupiter configuration shows Jupiter over its sub-Earth point with the band animation and only
   Jupiter's map; and it writes one screenshot per section,
   `build/screenshots/settings-{body,view,place,motion,clouds,display,about}.png`, and the sections that change with
   another body with Jupiter shown, `build/screenshots/settings-{place,motion,clouds,display}-jupiter.png`, and with
   the Sun shown, `build/screenshots/settings-{place,motion,display}-sun.png`, and with ISS Chase chosen,
   `build/screenshots/settings-{view,place,motion}-iss.png`, and the Clouds section with Built-in chosen, where the switch of the
   finest live clouds is disabled, `build/screenshots/settings-clouds-builtin.png`.
2. `tests/settings/tst_translation.qml`, see [Translations](#translations).
3. `tests/settings/tst_detailpack.qml`, one function per pass, each with a data directory of its own that
   `tests/settings/detail-pack-states.mjs` writes to `build/settings/detail-pack/`: a complete pack, one with 35 of the 36
   files, one of another format and one whose folder cannot be read. They lie below a directory named `d #?%41%é`, whose
   characters mean something in a URL. No folder makes `DetailFolder.qml` give the last answer, so the test puts a stand-in
   in its place (`folderComponent` of the page's `DetailPack`, `objectName` `detailPack`). The page shows the state's
   whole help and no button, the switch works, and nothing extends beyond the page at both widths. Each runs under `LANG=C.UTF-8`, with a screenshot
   `build/screenshots/settings-display-detail-{installed,incomplete,other-format,unreadable}.png`, and again in German with the pseudo catalog. In
   the last pass, at an ordinary path, a complete pack for the user hides an incomplete one of the system; the loopback server
   (`tests/clouds/server.mjs`) deletes the first and then the second while the page is open, and the page notices when
   its window becomes active again and when the switch is used, not before.

Every test calls `failOnWarning` for any message, and the script also fails on any `QWARN` line in a
log, on a failing or skipped test and on a test file that does not load. Logs, the template and the
pseudo catalog are kept in `build/settings/`.

The script, `tools/pacing-test.sh`, `tools/clouds-test.sh`, `tools/readme-pictures.sh` and gate step (g) preload KI18n's QML library (`LD_PRELOAD` with
`EARTHLIVE_KI18N_QML_LIBRARY`). KI18n constructs a static language-change watcher when the library is
loaded (ki18n `src/i18n-qml/klocalizedqmlcontext.cpp`); `qmltestrunner` loads it lazily on its QML
type-loader thread, and the first `KI18nContext` then logs `QObject::installEventFilter(): Cannot
filter events for objects in a different thread.`. plasmashell, `kscreenlocker_greet` and System
Settings link the library and load it on their main thread at start.

## Translations

The package ships in English. Every user-visible text of the settings page and the info line (its
solar- and lunar-eclipse notices and its night-side note near inferior conjunction included), and every
constellation name and common name of a deep-sky object in the night sky and the label of the space
station's marker, is a message of the translation domain `plasma_wallpaper_io.github.m5x.earthlive`, so a translation is a compiled catalog
dropped into place, without code changes.

**Domain.** plasmashell loads a wallpaper with a `KLocalizedQmlContext` whose domain is
`plasma_wallpaper_` plus the plugin id (libplasma `src/plasmaquick/plasmoid/wallpaperitem.cpp`,
`WallpaperItem::loadWallpaper`). The lock screen's greeter sets up one context for its whole engine
with its own domain (kscreenlocker `greeter/greeterapp.cpp`, `KLocalization::setupLocalizedContext`),
and System Settings loads the page inside its screen-locker module. Every QML file of the package with text
therefore declares its own `KI18nContext { translationDomain: "plasma_wallpaper_io.github.m5x.earthlive" }`
(`org.kde.ki18n`, KF 6.23 and later; Plasma 6.8 requires KF 6.30) and calls it qualified,
`tr.i18nc("context", "text", …)`: the domain is then the same in every host, and qmllint can check
the calls (an unqualified `i18n(…)` fails `qmllint -W 0`).

**Where catalogs are found.** KI18n looks up `<locale dir>/<language>/LC_MESSAGES/<domain>.mo`
(ki18n `src/i18n/kcatalog.cpp`, `KCatalog::catalogLocaleDir`) in:

- the package's own `contents/locale/` directory, which libplasma registers for the domain when
  plasmashell loads the wallpaper (`KLocalizedString::addDomainLocaleDir` in
  `WallpaperItem::loadWallpaper`; the wallpaper package structure maps `translations` to `locale`,
  libplasma `src/plasma/packagestructure/qmlWallpaper/wallpaper.cpp`). The desktop's settings page
  runs in the same process, so it uses this directory once the wallpaper has been loaded;
- the `locale` directories of the standard data locations, `$XDG_DATA_HOME/locale` (normally
  `~/.local/share/locale`) and each `$XDG_DATA_DIRS/locale` (`QStandardPaths::GenericDataLocation`).
  The lock-screen greeter registers no package directory, nor does System Settings, so there only
  these directories count (to be confirmed on real hardware, [hardware-checklist.md](hardware-checklist.md)).

The language comes from `LANGUAGE`, then `LC_ALL`, `LC_MESSAGES` and `LANG` (ki18n
`src/i18n/klocalizedstring.cpp`, `initializeLocaleLanguages`). KI18n translates through GNU gettext,
which uses `LANGUAGE` only under a locale that the C library accepts.

**Adding a language** (German as the example):

```sh
nix develop --command tools/extract-messages.sh          # build/i18n/plasma_wallpaper_io.github.m5x.earthlive.pot
nix develop --command msginit --no-translator --locale=de_DE.UTF-8     -i build/i18n/plasma_wallpaper_io.github.m5x.earthlive.pot -o de.po
# translate de.po in any PO editor, then compile it into the package:
mkdir -p package/contents/locale/de/LC_MESSAGES
nix develop --command msgfmt -o package/contents/locale/de/LC_MESSAGES/plasma_wallpaper_io.github.m5x.earthlive.mo de.po
tools/dev-install.sh
```

For the lock screen and System Settings, also install the catalog into the user's locale directory:

```sh
mkdir -p ~/.local/share/locale/de/LC_MESSAGES
cp package/contents/locale/de/LC_MESSAGES/plasma_wallpaper_io.github.m5x.earthlive.mo ~/.local/share/locale/de/LC_MESSAGES/
```

`tools/extract-messages.sh` runs `xgettext` with its JavaScript parser over every `.qml` and `.mjs`
file of the package except the generated data files in `contents/data/`, with the KDE keywords
(`i18n`, `i18nc`, `i18np`, `i18ncp`, their `d` and `x` variants); the qualified calls are found as the
plain names.

**Sky names.** The night sky's names are messages of the generated
`package/contents/ui/SkyNames.qml`: a `QtObject` with its own `KI18nContext` in the package's domain
and two maps, `constellations` (keyed by the constellation's key in `contents/data/sky-labels.mjs`,
each value a literal `tr.i18nc("@label:sky constellation name (Latin)", "<Latin name>")`) and
`objects` (keyed by the object's designation, or its `src` when it has none, each value a literal
`tr.i18nc("@label:sky common name of a deep-sky object", "<English common name>")`): 89 constellation
names and 43 common names, 132 messages. Designations (M57, NGC 2264) are not messages; the
constellations' item (`SkyLabels.qml`) shows them as they are and looks up a common name only for an
object that has one. Because the file lives in `contents/ui/`, the extraction reads it while it skips
`contents/data/`. It is regenerated with the rest of the night-sky data,
`nix develop --command tools/build-sky.sh`, which needs network access
([Night-sky data](#night-sky-data)); never edit it by hand.

**Ampersands in control texts.** KDE's desktop style (`org.kde.desktop`) shows a control's text
through Kirigami's `MnemonicData`, which takes `&` only before a letter or another `&` as a mnemonic
marker: "Earth & Moon" and "Show constellations & deep-sky objects" show their ampersand as written,
in that style and in the test host's style, while "&&" would show two. Messages therefore keep a
single `&` before a space; `tests/settings/tst_settingspage.qml` checks the displayed text of the
Earth & Moon radio.

**The bodies' names.** The names of the Moon and the planets are messages of the hand-written
`package/contents/ui/SkyBodyNames.qml`: a `QtObject` with its own `KI18nContext` in the package's
domain and a map `bodies` keyed by body id, each value a literal call
(`tr.i18nc("@label:sky name of the Moon", "Moon")`, `tr.i18nc("@label:sky planet name", "Mercury")`
and so on for the seven planets), 8 messages. `SkyLabels.qml` shows them with the constellations.
The bodies the wallpaper can show and the named places on the other bodies are messages of the
hand-written `package/contents/ui/BodyNames.qml`, built the same way: `bodies` (the ten bodies,
`tr.i18nc("@item celestial body", "Jupiter")`) and `places` (the 15 distinct place names of
`bodylook.mjs` `BODY_PLACES`, `tr.i18nc("@action:button named place on another body", "Olympus Mons")`),
read through `bodyName(id)` and `placeName(id)` by the Body and Place sections and the info line; no
other file spells these messages.

**The station's label.** `IssLayer.qml` has its own `KI18nContext` in the package's domain and one message,
`tr.i18nc("@info label of the International Space Station's marker", "ISS")`, for languages that use
another abbreviation. A longer text needs no change: the label's place follows its width.

**The ISS in the info line.** `InfoLine.qml` has the sentence about the next visible pass with and without a place name,
its "when" part as messages of their own (`now`, `in %1 min`, and `%1 %2` for the weekday and the time, so
that a language can order them), and `ISS: not the live position`. `in %1 min` is a plural message
(`tr.i18ncp(context, singular, plural, n)`), so a translation can give each of its language's plural forms.
Between the number and the unit it has a no-break space (U+00A0, written `\u00a0` in the source), so that the
line never wraps between them; a translation keeps one there too. In the template it is the character itself
and looks like an ordinary space.

**Numbers, dates and coordinates** follow the system locale through `Qt.locale()`. Measured with
`qmltestrunner` in the dev shell: numbers follow `LC_NUMERIC` (`LANG=de_DE.UTF-8
LC_NUMERIC=en_US.UTF-8` gives `1,234.5`), dates `LC_TIME` (`LANG=de_DE.UTF-8 LC_TIME=en_GB.UTF-8` gives
`20/03/2026 14:05`), each falling back to `LANG` (`de_DE.UTF-8`: `1.234,5` and `20.03.26 14:05`), and
`LC_ALL` overrides both (`LC_ALL=fr_FR.UTF-8`: `1 234,5` and `20/03/2026 14:05`). Plasma's Region &
Language settings set these variables for the session.

**The translation test.** The second pass of `tools/settings-test.sh` builds a pseudo catalog:
`tools/extract-messages.sh` writes the template, `msginit`, `msgen` and `msgfilter` turn every
message into `⟦<message>⟧`, and `msgfmt` installs it as
`build/settings/share/locale/de/LC_MESSAGES/plasma_wallpaper_io.github.m5x.earthlive.mo`. It then
runs `tests/settings/tst_translation.qml` with `LANG=de_DE.UTF-8`, `LANGUAGE=de`, `build/settings/share`
first in `XDG_DATA_DIRS` and `LOCALE_ARCHIVE` set to `EARTHLIVE_TEST_LOCALE_ARCHIVE` (gettext needs the
`de_DE.UTF-8` locale). It checks that every visible text of the page except bare numbers contains
`⟦`, that the info line's separator, Sun and live-clouds parts are translated, that coordinates and
the date use the German formats (`50,09° N`, `20.03.26 14:05`) and that the latitude field accepts
`50,5`. With every body it checks the exact text of the About section's imagery and water credit. With the Earth it checks the info line's help, the auroras switch, its form label `⟦Auroras:⟧`, its
help, the detail tiles' switch, its form label `⟦Map detail:⟧`, its help without a pack and its button,
and the About section's aurora credit, and in ISS Chase and Above the ISS too: there the exact texts of both radios and their
help, the notes of Fine-tuning, Place and Motion, the station's two switches with their form label
`⟦Space station:⟧` and help, and the About section's ISS credit. The page is also checked with Jupiter and with the Moon shown: every visible text, the body
radios, the body's place buttons, "Whole Globe", "Globe position:", "As seen from the Earth", the
clouds note and the band switch are translated, and the info line for Jupiter and for the Moon (at a
lunar eclipse) has its name, Sun and distance parts translated with the German number format
(`4,23 AU`, `401.506 km`); the info line for Venus in "As seen from the Earth" at its inferior
conjunction of 2026-10-24 14:00 UTC ends with
`⟦  ·  ⟧⟦almost exactly between the Earth and the Sun – we see its night side (0,6 % lit)⟧`, and the
template holds that note with its context (xgettext wraps it over continuation lines, which the test
joins). The info line's texts about the ISS are checked one by one: a pass now, in 1 and in 5 minutes (both forms of
the plural message, which the template holds with `msgid_plural`), today with the time in the German format, on another day
(`⟦Do. 04:08⟧`), for a place without a name and for the default place, and the note of the ISS views. With the Sun shown (in `fixed` and in `orbit`) every visible text is
translated, the Sun's name, the Place note, the two Motion help texts and the info line's help among
them, the live-image switch, its interval's label and three choices, its help and the SDO credit
too, and the info line for the Sun reads `⟦Sun⟧⟦  ·  ⟧14.03.25 06:58⟦  ·  ⟧⟦0,99 AU from the Earth⟧`,
with the live image shown `⟦Sun (live image: NASA SDO)⟧⟦  ·  ⟧…`. With Jupiter, the Moon and the Sun
the auroras and station switches are hidden.
With the night sky off it checks that the two night-sky switches (the unavailable
constellations switch included), their explanations, their form labels and the sky data credit are
translated, and so is the About section's Moon map credit. For the night sky it checks that every
constellation name and every common name of `SkyNames.qml` and all eight names of `SkyBodyNames.qml`
are translated (the pseudo catalog is built from the extracted template, so a translated name is an
extracted one, and a name the extraction missed would stay untranslated), that `SkyLabels.qml` given
the bodies' anchors shows `⟦Moon⟧` in mixed case, that
`SkyLabels.qml` created without a frame logs no warning, shows `⟦Orion⟧` in capitals and
`M57 ⟦Ring Nebula⟧`, keeps a designation-only object's bare designation and translates no
designation. The template holds the station's label with its context, and `IssLayer.qml` shows `⟦ISS⟧`.
`SkyNames.qml` and `SkyLabels.qml` run there without a Plasma host or wallpaper domain, as
in the lock-screen greeter, so the names translate on the lock screen too. This proves the domain, the template's extraction of the qualified calls and the locale
handling in one run. The test's catalog is a build product in `build/settings/`; the repository holds
no catalog.

Measuring the cost on real hardware is described in [measurement.md](measurement.md). Part of it has run on one Nvidia card under
OpenGL ES and on one AMD card under OpenGL and Vulkan; Intel and two screens are open.

## Renderer

The globe renderer (`EarthView.qml`, `camera.mjs`, `shaders/earth.frag`) is described in
[renderer.md](renderer.md): coordinate conventions, the camera model and its orientation rule,
colour handling, filtering and samples per pixel, shading, the cloud layer, the atmosphere glow,
extension points, the textures and their GPU memory, and the render cases.

## Configuration, flights and place

`main.qml` is a thin `WallpaperItem` that hands its configuration map to `WallpaperView.qml`, and with it the file in the
user's state directory that keeps the orbit of the ISS (`issStoreFile`, [iss-data.md](iss-data.md#the-record)).
`WallpaperView` has no Plasma imports, so the headless tests load it directly with a plain
JavaScript object as `configuration`; it validates the entries with `config.mjs`, loads
`DefaultPlace.qml` while no place is chosen and creates the `EarthView`. Views, fine-tuning,
validation and camera flights (`config.mjs`, `flight.mjs`) are described in [camera.md](camera.md);
the place, the default place, the city list and its search (`place.mjs`, `citysearch.mjs`,
`DefaultPlace.qml`, `TimeZoneSource.qml`) in [place.md](place.md). `TimeZoneSource.qml` imports
`org.kde.plasma.plasma5support`, which the dev shell provides (`kde.plasma5support` in `flake.nix`
`qtModules`) so that qmllint resolves it and the headless tests exercise its time engine.

The modules have the [module form](#module-form) of the other package modules; `citysearch.mjs` and
`place.mjs` are self-contained, `config.mjs` imports `camera.mjs` and `pacing.mjs`, `flight.mjs`
imports `pacing.mjs`. Their Node tests are `tests/node/config.test.mjs`, `flight.test.mjs`,
`place.test.mjs`, `citysearch.test.mjs` and `geonames.test.mjs` (gate step (f));
`tests/qml/tst_places.qml` checks that Qt Quick loads them and both data files and gets the same
answers (gate step (g)).

## Textures

`package/contents/textures/` holds the shipped textures; [renderer.md](renderer.md#textures) lists
them and [`CREDITS.md`](../CREDITS.md) credits each file. The directory also holds the night-sky
data textures, produced by `tools/build-sky.sh` ([Night-sky data](#night-sky-data)).

The Earth's day and night maps, `day.ktx` and `night-linear.ktx`, are produced from two files of NASA by:

```sh
nix develop --command tools/build-earth-maps.sh
```

It is run by hand, never by the gate. `tools/earth-map-sources.json` pins each file by URL (under
`https://assets.science.nasa.gov/content/dam/science/esd/eo/images/`), pixel size and SHA-256;
`tools/earth-map-sources.sh` holds the functions that fetch and verify them. The build of
[the detail pack](#the-detail-pack) and the flake use the same pins:

| Source | Pixels | Bytes | SHA-256 |
|---|---|---|---|
| `bmng/bmng-topography-bathymetry/october/world.topo.bathy.200410.3x21600x10800.jpg` | 21600×10800 | 28835957 | `af9bea6c86e684923d72842e629be0a9401d0d4f0cb76411199c8519519114ce` |
| `imagerecords/144000/144898/BlackMarble_2016_3km.jpg` | 13500×6750 | 8106233 | `230aac448ae68c358be433dd518888cccb3a85ccf66f7b44326441c324ad6725` |

The script downloads a file only when it is not in the git-ignored cache `.scratch/earth-maps/`, and checks both
hashes and sizes on every run before it builds anything. `tools/day-picture.mjs` then takes the day map's
[pale stripe](#the-ground-pictures-stripe) out. ImageMagick resizes both to 8192×4096 with Lanczos in linear light; the day
map goes back to sRGB, the night map stays linear (`day-8k.png` and `night-8k-linear.png` in the cache).
`tools/bc1.mjs` then packs each map with its levels 1 to 9 into one 8192×6144 picture
([renderer.md](renderer.md#textures)) and encodes it as BC1; the KTX 1.1 writer is the one of `tools/sky/milkyway.mjs`.
A run takes about 25 s on the development host. Running it again gives the same bytes:

| Output | SHA-256 |
|---|---|
| `day.ktx` | `6192c8f237beeb0dfacb6a5b6ed5f171173292eff48d4b4c6a321d68bc089d4e` |
| `night-linear.ktx` | `db2980da1a0bd26283da02f57a27972a37a2ec26319d7a23e8bd43c3561938e1` |

Another version of ImageMagick may resize differently by a rounding step, which changes the bytes. The two files are
kept in plain git for good. A new version of `day.ktx` first adds 12.4 MB to a repository; when git packs it, only what differs
from the version before stays: about 5 kB for a local correction like the stripe's, up to 11.5 MB when the whole map differs.
Commit a rebuilt map once, in its final form.

`tools/bc1.mjs` is the encoder for colour maps: `encodeBc1(px, w, h)` takes RGB bytes and gives BC1 blocks, for each
4×4 block the endpoints along the principal axis of its colours and three least-squares refinements, in four-colour
mode only; `pyramidLayout(w, last)` gives the rectangles of a packed pyramid and `packPyramid(px, w, last, srgb)` builds
one, with levels averaged in linear light (`srgb`: the bytes are sRGB). `bc3Ktx` writes the file of a picture with an alpha
channel. `tests/node/bc1.test.mjs` tests them, and
`tests/node/earthmaps.test.mjs` checks the shipped files: header, size, known places by day and by night, the colour of the sea
beside 180° at 85.3° N and at 89.95° N (`tests/node/ground-places.mjs`), and every level against the one above.

`tools/night-lights-model.mjs` prints, per level, the light that passes the city-lights threshold for the night map
before compression, for the shipped pyramid and for a map stored in sRGB; the table in
[renderer.md](renderer.md#colour) comes from its output. It reads the cache of `tools/build-earth-maps.sh`:

```sh
nix develop --command node tools/night-lights-model.mjs [linear.png] [pyramid.ktx]
```

The two relief-and-water pictures `relief-water.ktx` and `relief-water-coarse.ktx` and the bundled cloud map `clouds.jpg` are produced from Earth Now's texture files at a pinned
commit, the two pictures also from the [exact water map](#the-exact-water-map), by:

```sh
nix develop --command tools/build-textures.sh
```

This script needs network access too (git comes from the host). It downloads into the git-ignored
`.scratch/textures/`, verifies the sources' SHA-256 values and writes the outputs; it sends no request to NASA. Running it
again must give byte-identical files. Commit the outputs, never the downloads. A new file in the texture
directory needs its row in `CREDITS.md`, or gate step (b) fails.

The relief-and-water pictures come from `tools/water-map.mjs`, which the script runs with the red and green of `normal.jpg`
and the committed `tools/water/water-2004.png`:

- `readExactWater` decodes the exact map with ImageMagick;
- `fitWater` finds the texels of a smaller map: read bilinearly and put through the smooth step from 0.25 to 0.75, they come
  closest to the exact map. It starts from the average of the area and takes 24 steps of a gradient descent;
- `spreadScraps`, its last step, spreads water that is much smaller than a texel over the texels around it, with the same light, so
  that it does not show as a hard line or star ([renderer.md](renderer.md#the-water-map));
- `waterPyramid` packs them with their smaller levels, which hold the value whose step is the share of water below;
- `reliefPyramid` enlarges or reduces the relief and packs its levels;
- `encodeAlpha` writes the alpha blocks, and `bc3Ktx` of `tools/bc1.mjs` joins them with the colour blocks of `encodeBc1` in one
  BC3 file.

Each picture takes 40 to 60 s on the development host, a run of the script about 100 s, and Node.js holds up to 0.8 GB of
memory. Running it again gives the same bytes:

| Output | Bytes | SHA-256 |
|---|---|---|
| `relief-water.ktx` | 12582980 | `9257c08311c0cc96a32e7f80ff62c139c761fe1d8a746297b87ee3f71067a8cd` |
| `relief-water-coarse.ktx` | 1769540 | `5faee02af7e5e2ffc28b57fb2be826c47ff9ef1be5e9ee15fb859bae95e5d550` |

Another version of ImageMagick may decode the JPEG of the relief differently by a rounding step, which changes the bytes. The
two files are kept in plain git, where every new version adds about 4 MB for good: commit them once, in their final form.
`tests/node/watermap.test.mjs` checks the shipped pictures as a shader reads them, on seas, lakes and rivers, on ice shelves and
other ice, dry lake beds, marsh and islands and on the water beside them (`tests/node/water-places.mjs`), and their relief at three mountains, and the tools on
small invented maps.

**The order of the runs.** `tools/build-textures.sh` does not read `day.ktx`, so it does not follow
`tools/build-earth-maps.sh`; a change of `tools/day-picture.mjs` changes both `day.ktx` and the day tiles. The exact map is
corrected by the day tiles of [the detail pack](#the-detail-pack), and the pack's night tiles hold the water of the exact map. After the day tiles have changed:

1. Build the pack for them, `nix build .#detail-pack`, and write their SHA-256 values into `tools/water/sources.sha256`.
2. Run `tools/build-water-map.sh`.
3. Write the SHA-256 of the exact map, which that script prints, into `exact_map_sha256` of `tools/build-detail-pack.sh` right
   away: until then every build of the pack refuses the map, also the one that `tools/build-water-map.sh` begins with.
4. Run `tools/build-textures.sh`.
5. Run `tools/build-detail-pack.sh` and write the two SHA-256 values that it prints into `tiles_sha256` and `archive_sha256` of
   `tools/check-detail-pack.sh`, into the table of [the detail pack](#the-detail-pack) and, the archive's, into
   [release.md](release.md#the-detail-pack).

When only the exact map has changed, go on from step 3.

The maps of the Moon and the planets come from Solar System Scope's textures (CC BY 4.0) by:

```sh
nix develop --command tools/build-planets.sh
```

Its source table pins each source by name, URL (`https://www.solarsystemscope.com/textures/download/
<name>`) and SHA-256: `8k_moon.jpg` (the night sky's Moon and the body Moon), `8k_mars.jpg`,
`8k_jupiter.jpg`, `8k_saturn.jpg`, `8k_saturn_ring_alpha.png`, `2k_mercury.jpg`,
`2k_venus_atmosphere.jpg`, `2k_uranus.jpg` and `2k_neptune.jpg`. It downloads each source once with
`curl` into the git-ignored `.scratch/planets/`, checks its SHA-256 and its pixel size (8192×4096 for
the Moon and Mars; 4096×2048 for the "8k" Jupiter and Saturn; 8192×500 for the ring; 2048×1024 for
the 2k files) on every run, and derives:

- `moon-sky.jpg`, resized to 1024×512 in linear light with Lanczos, its northern and its southern half
  then placed side by side (2048×256, [renderer.md](renderer.md#the-moon-and-the-planets));
- `planets/moon.jpg` and `planets/mars.jpg` (4096×2048), resized in linear light with Lanczos;
- `planets/jupiter.jpg`, `planets/saturn.jpg`, `planets/mercury.jpg`, `planets/venus.jpg` (from the
  atmosphere map), `planets/uranus.jpg` and `planets/neptune.jpg`, re-encoded at the source size;
- `planets/saturn-ring.png`, the ring averaged (box filter) into a 2048×4 RGBA strip, PNG32 without
  time chunks.

Every JPEG is quality 86 with 4:2:0 chroma and no metadata. The script checks the outputs' pixel sizes
and prints each output's bytes, size and SHA-256; two runs print the same values, `moon-sky.jpg`
included. To regenerate after changing a pin or a derivation, run it and commit the changed outputs
with their `CREDITS.md` rows; the downloads stay in `.scratch/`. Each output needs its `CREDITS.md` row with the creator, the licence and the modification, and
a CC BY 4.0 source its credit line in the README and on the settings page's About section.

### The ground picture's stripe

NASA's day picture has a pale grey stripe in the dark sea beside 180° from 83.6° N to the Pole, a fault of the picture and not
ice: up to about 2 km wide on the ground west of 180°, in the row at the Pole from about 50° E on, with alternating
pale and dark rows at its west edge and a narrow soft edge east of 180°. `tools/day-picture.mjs` decodes the verified file and gives those texels the colour of the sea beside them; the shipped day map and the day tiles of
[the detail pack](#the-detail-pack) are both made from its result. For each of the first 384 rows:

1. The sea on each side is the median, per channel, of 32 texels beyond 2.2 km from 180° (at least 16 texels).
2. The stripe on a side ends at the last texel within that distance that is more than 8 of 255 brighter than this sea in a channel.
3. For its soft edge 8 texels, or a tenth of its length if that is more, are added.
4. The texels between get the colours of a straight line from the sea west of them to the sea east of them, across 180°.

It writes 24301 texels, 23523 of them with another value, and prints their number and box. No land lies in these rows near 180°.
Every row south of 83.6° N keeps its bytes, and so do Wrangel Island, Chukotka, Fiji and Antarctica.
`tests/node/daypicture.test.mjs` tests the rule on an invented picture.

What else is uneven in NASA's two pictures stays as it is:

- the day picture's west and east edges do not quite meet at 180°, as if about three columns were missing, at all latitudes: the step
  there is 2.4 of 255 in the mean, that between two neighbouring columns 0.8;
- its last two rows at the South Pole are a little darker than the ice beside them, 237 and 230 beside 241 of 255;
- the night picture's first column, 180° to 179.97° W, is darker than its neighbours on land from 65.35° N to 71.45° N (Wrangel
  Island and Chukotka), in the mean 18, 20, 46 beside 24, 25, 54.

### The exact water map

`tools/water/water-2004.png` holds the water of the whole Earth in 21600×10800 grey values, each the share of 1/60° that is
water. It is in the repository, not in the package; `tools/build-textures.sh` makes the shipped pictures from it and
`tools/build-detail-pack.sh` the water of [the detail pack](#the-detail-pack)'s night tiles ([the order of the runs](#textures)). It is made
by:

```sh
nix develop .#water-map --command tools/build-water-map.sh
```

The script is run by hand with network access, never by the gate. It checks that it runs in that shell, whose Python and
libraries come from the flake's pinned nixpkgs. `tools/water/sources.sha256` pins its sources, which it verifies on every run
before it computes anything:

| Source | Address | What it gives |
|---|---|---|
| NASA's land-water mask MOD44W of 2004, 32 pieces of 45°×45° | NASA GIBS, `https://gibs.earthdata.nasa.gov/wms/epsg4326/best/wms.cgi`, layer `MODIS_Terra_L3_Land_Water_Mask`, time `2004-01-01`; the whole request is in `tools/water/fetch-gibs.sh` | water or not, at 1/240° |
| Natural Earth 10m v5.1.2, `ne_10m_rivers_lake_centerlines.geojson` | `https://raw.githubusercontent.com/nvkelso/natural-earth-vector/v5.1.2/geojson/` | the lines of the rivers |
| The 18 day tiles of the flake output `detail-pack` | built by the script with `nix build .#detail-pack` | the picture of October 2004 that the user sees |

`tools/water/fetch-gibs.sh` requests the pieces one after another and only those that are not in the cache
`.scratch/water-map/sources/` with their pinned bytes. GIBS sometimes answers with an XML error in place of the picture; such an
answer, and a picture with other bytes, is requested again, four times at most with a pause between them. A piece that does not
come is named with the SHA-256 received, and the script stops; running it again goes on with the missing pieces. When NASA has
changed a piece for good, the committed map stays what the shipped pictures are made from.

Three Python scripts in `tools/water/` then make the map; what they share is in `lib.py`:

1. `mod.py` joins the 32 pieces into one map of 86400×43200 texels.
2. `rivers_keep.py` chooses the waters that count: connected waters of at least 50 km², and pieces of at least 3 km² that come
   within 4 km of a river line, because a braided river falls apart into small pieces at 250 m. It gives their share of every
   1/60°.
3. `target.py` corrects them by the picture. Ground that is bright in the picture is not water. What is blue in the picture is
   water where the mask has water close by. South of 60° S, where the mask counts the ice shelves as water, the picture alone
   decides: blue is water north of 79° S, in patches of at least 10 km². In the ten places listed in
   [renderer.md](renderer.md#the-water-map) the colour of the picture removes the dry ground that is left. A new correction is a row
   in the `PLACES` of this script. Last, it closes the mask's gaps at 180°, missing texels in the sea, nearly all of them from 56° S to
   60° S: in every row the texels that are not all water and end at the last column become water when the texel before them and
   the row's first column, their neighbour across 180°, are all water and they are at most `SEAM_KM`, 2 km, wide on the ground. It prints how many texels in how many rows it has closed.

The salt ponds beside the Yellow River's delta, Lake Chad's open southern pool, Bahía Anegada's bay and the wetlands of
Bangladesh are water.

The script says whether the new map equals the committed one, or how many texels differ, and then replaces it. Running it
again gives the same bytes: 2344396 bytes, SHA-256 `5dc6620e534af7a927bdd66c65a54b4241884a98c23fd1d4c9ee7cc99348a41d`.

On the development host the download of the 32 pieces takes about 23 minutes, with some pieces requested twice or three times,
and the rest of a run takes about 3 minutes. The largest amount of memory is held while the waters are labelled:

| Step | Time | Memory |
|---|---|---|
| `mod.py` | 63 to 90 s | 6.1 GB |
| `rivers_keep.py` | 24 to 56 s | 18.9 GB |
| `target.py` | 18 to 34 s | 4.4 GB |

So run it alone, and not beside a gate. The committed map is 2.3 MB, and every new version adds as much to git for good.

### Texture census

The GPU memory figures of [renderer.md](renderer.md#textures) and its statements about Qt Quick's
texture atlas come from OpenGL traces. To repeat them, build apitrace with the flake's nixpkgs:

```sh
nix build --inputs-from . nixpkgs#apitrace -o .scratch/apitrace
```

1. Write a `qmltestrunner` test under `.scratch/` that creates one `EarthView` of the assembled package
   (`build/package`) filling a root item of exactly the window size to measure (3840×2160, 2160×3840 and
   1920×1080 there), with `motion: "fixed"`, `timeScale: 0` and `clockStart` set, that waits for `ready`
   and for what the configuration shows (the night sky's `ready`, `SkyBodies.settled`,
   `auroraGridShown`, `sunImageDisc.plausible`), and then calls `boost(0)` and waits for `frameSwapped`
   a few times. Forecasts, live clouds and the Sun's picture come from local files or from
   `tests/clouds/server.mjs`, never from the real servers.
2. Trace one configuration per process, in the environment of `tools/render-test.sh` (xcb on an Xvfb
   screen of 3840×3840, `QSG_RHI_BACKEND=opengl`, llvmpipe):
   `apitrace trace --api gl -o <file> qmltestrunner -input <test>`. An empty window of the same size is
   the baseline.
3. Filter `apitrace dump <file>` for `glTexImage2D`, `glTexStorage2D`, `glCompressedTexImage2D`,
   `glTexSubImage2D`, `glCopyTexSubImage2D`, `glDeleteTextures` and `glBindTexture`: size × bytes per
   texel summed over the levels is a texture's memory. The atlas is the one-level RGBA texture whose
   sides are the window's rounded up to powers of two (4096×4096 for a 4K window), filled by
   `glTexSubImage2D` calls of the pictures' sizes; a `glCopyTexSubImage2D` is a `ShaderEffect` taking its
   copy of a picture out of it. `glViewport` confirms the window's size.

The station's model is there in the views `issChase` and `issAbove` (`issElementsOverride` set, `issUrl` on a
refused loopback port), after `issModel.shown`. Its picture is the 2048 texels wide one-level texture; its layer is
a one-level texture of the layer's size and two multisampled buffers, `glRenderbufferStorageMultisample` with
`samples = 4` (`GL_RGBA8` and `GL_DEPTH24_STENCIL8`, both 4 bytes a sample); its mesh is in two `glBufferData` calls.
What is freed is in `glDeleteTextures`, `glDeleteRenderbuffers` and `glDeleteBuffers`.

For a [detail window](renderer.md#the-detail-window), take the tiles of a built [detail pack](#the-detail-pack), or generate a
folder of 36 tiles in the real sizes, 3608×3608 in sRGB BC1 for the day and 2256×2256 in BC3 for the night, in single colours
under `.scratch/`, as `flatTile` in `tests/render/detail-fixtures.mjs` does. Set
`detailTileBase` and `detailTiles` on the view and wait for `detailShown`. The tiles are `glCompressedTexImage2D` calls of those
sizes, the fine relief and water map one of 4096×3072 and the small one one of 1536×1152. To replace a window without a flight, let the
view orbit with `timeScale: 0` and set `clockStart`. Replaying the
uploads and the deletes in their order gives the tiles and the relief pictures held at every moment: the change of the two pictures
shows when `detailTiles` is switched on and off, as a small upload, a frame that begins by deleting the fine picture, and then the
tiles, and the other way round. For the totals the clouds need maps of the real sizes in the live server's form
(`tests/node/cloud-map-fixtures.mjs` makes them), served by `tests/clouds/server.mjs`; its `holdMap` lets the larger map come while a window
is shown.

## The station's model

`package/contents/textures/iss-model.png` and `package/contents/data/iss-model.mjs`, the mesh of the
[station's model](renderer.md#the-space-stations-model), are built by hand from NASA's original by
[`tools/build-iss-model.mjs`](../tools/build-iss-model.mjs). The gate runs neither the tool nor `npm`; the tool makes
no network request. Its inputs lie in the git-ignored `.scratch/iss-model/`:

```sh
mkdir -p .scratch/iss-model/npm
curl -fL -o .scratch/iss-model/iss-original.glb "https://raw.githubusercontent.com/nasa/NASA-3D-Resources/11ebb4ee043715aefbba6aeec8a61746fad67fa7/3D%20Models/International%20Space%20Station%20(ISS)%20(D)%20(IGOAL)/International%20Space%20Station%20(ISS).glb"
cp tools/iss-model/package.json tools/iss-model/package-lock.json .scratch/iss-model/npm/
nix develop --command npm ci --prefix .scratch/iss-model/npm
nix develop --command node tools/build-iss-model.mjs
```

- **NASA's file** has 95875648 bytes and the SHA-256
  `57cecfaf332efb2127d07796c4b65ca570d95a11516c8e046feb5a12efee491d`. The tool checks it first and stops when it
  differs.
- **The packages** are pinned by `tools/iss-model/package-lock.json`: gltf-transform 4.5.1, draco3dgltf 1.5.7,
  meshoptimizer 1.3.0 and sharp 0.35.6.

The tool drops the small parts of Earth Now's list with everything on them, negates x, because the file is a mirror
image of the station, and scales the truss to 109 m. It turns round the 1167 triangles that are wound against their
normals: the renderer does not draw triangles seen from behind, so the parts they form would show their inside. Then,
for each of the 11 joints, it welds the corners (5 mm), takes the mean of the texture under each triangle in sRGB and
the mean of its triangles for each corner, and simplifies: 62 % of the target number of triangles go to the body, 9 %
to each outer truss, 2.5 % to each wing. The texture's opacity is not used: a lattice drawn as a texture with holes
is a closed plate in the model. An argument sets another target than 10900 triangles.

It prints, per joint, the triangles before and after and the error in metres that the simplifier reports, the largest
of them, the mean colour of both sides of each wing, the mean places of four modules, the size of the model and of
its picture, and the size and SHA-256 of both files. It writes nothing when the triangles exceed 10922, the error
0.4 m, a coordinate ±64 m, when a joint is missing, or when the side it takes for a wing's cells is not the darker one.
With the default target:

| Part | Triangles kept | In the mesh | Error |
|---|---|---|---|
| Body | 301352 | 6722 | 0.362 m |
| Outer trusses, port and starboard | 23947, 24483 | 977, 980 | 0.271 m, 0.292 m |
| Eight wings | 3667 to 18395 | 268 to 273 each | 0.248 to 0.293 m |
| Together | 405057 | 10847 | 0.362 m |

A run takes about 20 s. The same inputs give byte-identical files. `tests/node/issmodel.test.mjs` checks the shipped
files; a rebuilt mesh changes the reference pictures `iss-model-*` ([Headless rendering](#headless-rendering)) and the
figures of [renderer.md](renderer.md#the-space-stations-model) and [iss.md](iss.md#the-model).

## Place data

`package/contents/data/` holds the city list and the default-place table, both derived from one
GeoNames dump ([place.md](place.md)) and credited in [`CREDITS.md`](../CREDITS.md). They are
produced by:

```sh
nix develop --command node tools/build-places.mjs --measure   # sizes per threshold
nix develop --command node tools/build-places.mjs             # write both data files
```

The script needs network access for the first download. It downloads into the git-ignored
`.scratch/geonames/` and reuses a dump already there, prints the dump's SHA-256 and writes the
outputs; running it again on the same dump must give byte-identical files. The pure derivation is in
`tools/geonames.mjs`, tested by `tests/node/geonames.test.mjs` on the synthetic dump
`tests/node/fixtures/geonames-sample.txt`. Commit the outputs and update the dump and SHA-256 in
`CREDITS.md` and [place.md](place.md), never the download; never edit the generated files by hand. A
new file in the data directory needs its row in `CREDITS.md`, or gate step (b) fails.

## Night-sky data

The night sky's data files are derived from three pinned sources (credited in
[`CREDITS.md`](../CREDITS.md)): the Yale Bright Star Catalogue, 5th revised edition (Harvard TDC copy
`bsc5.dat.gz`), d3-celestial at a pinned commit, and Earth Now's Milky Way textures at a pinned
commit. No item in the package loads them.

| File | Bytes | Content |
|---|---|---|
| `package/contents/textures/star-table.png` | 76058 | 9096 stars, 4096×7 texels |
| `package/contents/textures/sky-lines.png` | 5379 | 743 figure segments, 4096×1 texels |
| `package/contents/textures/milkyway.ktx` | 4194372 | the Milky Way, BC1 4096×2048, KTX 1.1, one mip level |
| `package/contents/data/sky-labels.mjs` | 21194 | `NAMES` (89 constellation names) and `DSO` (130 deep-sky objects, 43 of them with a common name) |
| `package/contents/data/sky-tables.mjs` | 1704 | the facts needed to read the three textures |
| `package/contents/ui/SkyNames.qml` | 11756 | every constellation name and common name as a literal `tr.i18nc(...)` message, 132 messages |

The PNGs are opaque 8-bit RGB: when Qt Quick loads a picture, it makes it a 32-bit image with RGB
premultiplied by alpha (qtdeclarative `qquickpixmapcache.cpp`, `QQuickDefaultTextureFactory`), so a
data texture must have no alpha channel. Their records:

- Both tables are 4096 texels wide (`DATA_TABLE_WIDTH`), which keeps them out of Qt Quick's texture
  atlas on windows up to 8192 pixels on their longer side ([renderer.md](renderer.md#textures)).
- **Star record:** 3 texels, 1365 records per row and one zero texel, sorted by V magnitude, then HR
  (the catalogue order). Texel 0 is RA as 24 bits, `round(RA / 360° · 2^24) mod 2^24`; texel 1 is
  Dec as 24 bits, `round((Dec + 90°) / 180° · (2^24 − 1))` (red = high byte); texel 2 is
  `[round((V + 2) · 25), round((B−V + 0.5) · 100), 0]`, each clamped to 0–255. A star without B−V
  gets 0.6, as upstream does.
- **Segment record:** 4 texels, 1024 segments per row: RA and Dec of the first end,
  then of the second end, 24 bits each as in the star record.
- Every texel after the last record is zero.

The Milky Way map follows the sky convention `u = RA / 360°` (RA grows to the right) and
`v = 0.5 − Dec / 180°` (north at the top, the first data row is Dec +90°). It is upstream's Milky Way
shader (band, wide map and tint) baked with 2×2 supersampling in linear light, divided by its
maximum, sRGB-encoded to 8 bits and BC1-compressed (`GL_COMPRESSED_RGB_S3TC_DXT1_EXT`).

`sky-tables.mjs` exports `DATA_TABLE_WIDTH` (4096), `STAR_EPOCH` (2030), `STAR_EQUINOX` (2000), `STAR_COUNT`,
`STAR_RECORDS_PER_ROW` (1365), `STAR_TEXELS_PER_RECORD` (3), `LINE_SEGMENT_COUNT`,
`LINE_SEGMENTS_PER_ROW` (1024), `LINE_TEXELS_PER_SEGMENT` (4) and `MILKY_WAY_SCALE`, the linear maximum
the map was divided by. The renderer multiplies it back.

**Epoch.** The star positions are in the J2000.0 equator and equinox at the epoch J2030.0 (Julian
years). The catalogue's proper motions (`pmRA` = cos Dec · dRA/dt, `pmDE`, arcseconds per year) move
each star by 30 years along its local east and north directions on the unit sphere. Only the star
table is moved: the figure lines, names and deep-sky objects keep d3-celestial's J2000.0 positions,
as upstream ships them. The precession to the date is the renderer's. The fastest catalogue star,
HR 4550, moves 7.06″ per year, so 10 years from the epoch its shipped position is 70.6″ off.

**Regenerating.** The files are produced by:

```sh
nix develop --command tools/build-sky.sh
```

The script needs network access; git and curl come from the host. The pins (URLs, commits, SHA-256
values) and the fetch functions are in `tools/sky-sources.sh`. The catalogue's URL is plain HTTP,
because the server's TLS certificate does not match its host name, so its integrity rests on the
pinned SHA-256. Downloads go into the git-ignored `.scratch/sky/` and are reused when present; every
source is checked against its SHA-256 on every run. The script prints each output's size and
SHA-256. Two runs must give byte-identical files, which holds in the dev shell only: another Node
build's zlib compresses the PNGs differently. A run takes about 30 s, most of it the Milky Way bake.
Commit the outputs, never the downloads, and never edit the generated files by hand. The derivation
is in `tools/sky/` (`stars.mjs`, `labels.mjs`, `milkyway.mjs`, `png.mjs`, `build.mjs`). A new file in
the texture or data directory needs its row in `CREDITS.md`, or gate step (b) fails.

**Reference values.** The tests compare the shipped files with upstream's own data, read from
`tests/node/fixtures/sky-reference/`, so the gate needs no network:

- `stars.bin`: Earth Now's `web/data/stars.bin`, verbatim (float32 RA, Dec, V, B−V per star at
  J2000.0, in the order of the star table);
- `sky.json`: Earth Now's `web/data/sky.json`, verbatim (figure lines, names, objects);
- `proper-motion.json`: `[HR, pmRA, pmDE]` per star in table order, in integer milliarcseconds per
  year.

They are written by `nix develop --command tools/sky-reference.sh` (network, host git and curl),
which verifies every source by SHA-256 and gives byte-identical output on every run.

**Tests.**

- `tests/node/sky.derive.test.mjs`: the derivation in `tools/sky/` on synthetic input: the
  catalogue parser, the proper-motion propagation, the PNG writer, Python's `round(x, 3)`, the
  generated `SkyNames.qml`, the BC1 encoder and the KTX 1.1 writer.
- `tests/node/sky.stars.test.mjs`: the star table is an opaque 8-bit RGB PNG of the stated size;
  every record moved back to J2000.0 is within 1e-4° of upstream's star, its magnitude within
  0.02 and its B−V within 0.005; magnitudes do not decrease; the padding is zero; HR 4550 stands
  30 years of its motion from its J2000.0 place.
- `tests/node/sky.labels.test.mjs`: every segment equals upstream's within half a quantisation
  step; the names and objects equal `sky.json`; `SkyNames.qml` holds every name as a literal message
  and no designation; `tools/extract-messages.sh` extracts every name.
- `tests/node/sky.milkyway.test.mjs`: the exact KTX 1.1 header, the scale, and the orientation
  (the galactic centre is bright, the galactic poles and the mirrored positions are dark).
- `tests/qml/tst_skydata.qml` (step (g)): Qt Quick imports both modules, creates `SkyNames.qml`
  and loads the star table as an image.
- `tests/render/tst_skytextures.qml` (step (e)): the Milky Way map loads under the OpenGL RHI.

The shipped files are read by the test helpers in `tests/node/sky-files.mjs` (PNG reader, BC1
decoder, KTX header reader, inverse propagation), which are written independently of `tools/sky/`.

## Astronomy module

`package/contents/ui/astronomy.mjs` computes, for a given instant, the sub-solar point
(`subsolarOfDate`, latitude and east-positive longitude in degrees, longitude in [−180, 180)) and
Greenwich mean sidereal time (`gmstDegOfDate`, degrees in [0, 360)), and converts latitude/longitude
to a unit direction in the Earth-fixed frame (`latLonToVec`). Its section "Other bodies" computes the
Moon and the planets Mercury to Neptune ([Other bodies](#other-bodies)): `moonFromEarth`,
`moonPositionEarthFixed`, `bodyState`, `bodyRotationDegPerDay`, `heliocentricLongitude`,
`planetGeocentricJ2000`, `bodyToIcrf`, `BODY_IDS` and `BODY_RADII_KM`. It also exports the time
helpers `daysSinceJ2000` and `julianCenturiesSinceJ2000`, the angle helpers `wrap180` and `wrap360`,
and its constants (among them `AU_KM`). The formulas are ported from Earth Now's `web/planets.js` and
`latLonToVec` in `web/index.html` (see `reference/earth-now/`) with the same constants and order of
arithmetic; the file's header carries the attribution.

Sources: the Sun from the Astronomical Almanac's low-precision formulas;
the planets from E. M. Standish, JPL "Keplerian Elements for Approximate Positions of the Major
Planets", table 1 (valid 1800–2050); the Moon from the main periodic terms of Meeus, *Astronomical
Algorithms*, chapter 47; the orientation of the planets from the IAU WGCCRE 2015 rotation elements
without their periodic terms; the orientation of the Moon from the IAU lunar rotation model with its
periodic terms in the arguments E1…E13 and the quadratic term of the prime meridian (IAU WGCCRE 2009
report, Archinal et al. 2011, Table 2, as carried in NASA/JPL NAIF `pck00011.tpc`). The Moon's body
frame therefore differs from upstream's, which uses the mean elements only. The formulas take the
instant as UT where Terrestrial Time is defined, as upstream does.

### Module form

The module is an ECMAScript module with the `.mjs` extension, so the same file is imported by both
runtimes without a build step or a loader:

- QML: `import "astronomy.mjs" as Astronomy` (the path is relative to the importing `.qml` file),
  then `Astronomy.subsolarOfDate(time)`.
- Node: `import * as astronomy from "<path>/package/contents/ui/astronomy.mjs"`; Node loads `.mjs`
  as an ECMAScript module without a `package.json`.

A QML `.pragma library` script is not used because Node can neither parse the `.pragma library`
line nor obtain exports from such a script. The file stays self-contained: no imports of other
files, no top-level `await`, no `import.meta`. The Moon and the planets are in the section
"Other bodies" of `astronomy.mjs` and reuse its time and angle helpers; the ISS has modules of its own
([ISS modules](#iss-modules)).

`package/contents/ui/camera.mjs` has the same form and imports `latLonToVec` from it with a relative
`import { latLonToVec } from "./astronomy.mjs"`, which both Qt Quick and Node resolve next to the
importing file. qmllint's JavaScript parser rejects object spread (`{ ...a }`) in `.mjs` files, so
the modules use `Object.assign` instead. `tests/node/camera.test.mjs` tests the camera module.

### Time argument

Every function that depends on time takes the instant as its argument: a `Date` or a finite number
of milliseconds since the Unix epoch (UTC). An invalid `Date`, a non-finite number or any other type
throws `TypeError`. The module never reads the clock, so tests and the renderer can evaluate any
fixed instant.

### Earth-fixed frame

`latLonToVec(lat, lon)` returns a plain `{ x, y, z }` unit vector: `y` points to the north pole,
latitude 0/longitude 0 is `+x`, longitude +90° (east) is `−z`. This is upstream's convention and
matches the layout of an equirectangular texture on its sphere, so shaders that sample the Earth
textures must use the same frame. QML callers build a `Qt.vector3d` from the result.

### Other bodies

`BODY_IDS` lists the bodies in upstream's order: `moon`, `mercury`, `venus`, `mars`, `jupiter`,
`saturn`, `uranus`, `neptune`. `BODY_RADII_KM` holds the equatorial radius in km of the Sun, the
Earth and each of them: the Earth's is upstream's 6378.137 km, the others are the "Target radii" of
the JPL Horizons responses in `tests/node/fixtures/horizons/`. A name outside the accepted set throws
`RangeError`; time arguments are those of [Time argument](#time-argument).

- `moonFromEarth(time)`: the Moon from the Earth's centre, `{ lat, lon, distance }`: the sub-lunar
  point in degrees (equinox of date, the mean obliquity of date and GMST, like `subsolarOfDate`;
  `lon` east-positive in [−180, 180)) and the distance in Earth radii of 6378.137 km.
- `moonPositionEarthFixed(time)`: the Moon's centre in the Earth-fixed frame in Earth radii,
  `latLonToVec(lat, lon) × distance` of `moonFromEarth`.
- `bodyState(name, time, options)`: the Sun and the Earth as seen from a body of `BODY_IDS`,
  `{ sun: { lat, lon }, earth: { lat, lon }, sunDistance, earthDistance }`: the sub-solar and
  sub-Earth points in planetocentric degrees, east-positive, in the body's IAU frame, and the
  distances in AU. `options` is omitted or an object whose `lightTime`, when present, is a boolean;
  anything else throws `TypeError`. Without `lightTime: true` the result is upstream's `bodyState`,
  except that the Moon's body frame adds the IAU periodic terms of its pole and prime meridian.
  With it the body is taken as its light reaches the Earth at `t`: the light-time
  τ = |E(t) − P(t − τ)| / c (c = 299792.458 km/s) is iterated from the geometric distance until it
  changes by less than 1 ms, at most five times; the body's position, rotation and Sun direction are
  evaluated at t − τ and the Earth at t, so `sunDistance` = |P(t − τ)| and `earthDistance` =
  |E(t) − P(t − τ)|. Only the motion "As seen from the Earth" uses the light-time
  ([decisions.md](decisions.md), "Planets and Moon").
- `bodyRotationDegPerDay(name)`: the prime meridian's rate in degrees per day, negative for a
  retrograde body; for `earth`, `sun` (0, as upstream) and `BODY_IDS`. The Moon's rate is the mean
  rate 13.17635815° per day, without the periodic terms of its prime meridian.
- `earthSunDistanceAu(time)`: the distance between the Earth and the Sun in AU, the length of the
  Earth's heliocentric position from the Standish elements (the info line with the Sun shown).
- `heliocentricLongitude(name, time)`: the heliocentric J2000 ecliptic longitude in [0, 360) of
  `earth` or a body of `BODY_IDS` (the Moon as the Earth plus the Moon).
- `planetGeocentricJ2000(name, time)`: the geocentric position of a body of `BODY_IDS` in AU,
  geometric (no light-time), on the J2000 equator in the sky-vector layout of `sky.mjs`:
  `latLonToVec(dec, ra) × distance`. Its length is `bodyState(name, time).earthDistance`.
- `bodyToIcrf(name, time)`: the rotation from a body's IAU frame to the J2000 equator, a frozen
  row-major array of 9 numbers applied to a column vector. It maps a body-fixed vector in the
  `latLonToVec` layout of the body (`y` = the body's north pole, longitude 0 → `+x`, longitude 90°
  east → `−z`, the layout of an equirectangular body map) to the sky-vector layout. A caller that
  applies the light-time passes t − τ.

**Frames.** Heliocentric positions are in the J2000 ecliptic in AU; the Moon's series is of date and
is turned back to J2000 by the general precession in longitude. The equator is reached with the
fixed obliquity 23.43928°: upstream's frame, close to the ICRF. A body-fixed vector reaches the
Earth-fixed frame by the chain Earth-fixed = `skyMatrix(t) · bodyToIcrf(name, t) · v`
([Sky module](#sky-module)); the sub-Earth point of `bodyState` is the latitude and longitude of
`bodyToIcrf(name, t)ᵀ · (−planetGeocentricJ2000(name, t))`.

### Accuracy

Measured by `tests/node/astronomy.horizons.test.mjs` against JPL Horizons: 26 instants from
2000-01-01 00:00 UTC in steps of 737.3 days and 5.3 hours for every body, and for the Moon 21 more
instants along the central lines of the solar eclipses of 2023-10-14, 2024-04-08 and 2026-08-12.

| Body | Position or direction, max (rms) | Sub-Earth longitude with the light-time, max (rms) | Without the light-time, max |
|---|---|---|---|
| Moon | 123.2 km (87.2 km); 61.9″ (45.8″) from the Earth's centre | 0.007° (0.003°) | 0.01° |
| Mercury | 0.65′ (0.38′) | 0.02° (0.01°) | 0.05° |
| Venus | 0.54′ (0.31′) | 0.01° (0.004°) | 0.02° |
| Mars | 2.17′ (0.63′) | 1.35° (1.02°) | 4.26° |
| Jupiter | 7.24′ (3.13′) | 0.82° (0.71°) | 30.08° |
| Saturn | 10.22′ (6.24′) | 0.74° (0.57°) | 49.28° |
| Uranus | 1.74′ (0.97′) | 0.43° (0.39°) | 60.01° |
| Neptune | 0.93′ (0.48′) | 0.47° (0.34°) | 96.60° |

The Earth–Sun distance, `earthSunDistanceAu`, against the Sun table's `delta` at its 47 instants:
0.000076 AU at most, 0.000028 AU rms (the bound 0.00008 AU, far below the 0.005 AU that the info
line's two decimals allow). The Standish elements are those of the Earth–Moon barycentre, about
4700 km from the Earth's centre.

The Moon's sub-Earth latitude with the light-time, `bodyState("moon", t, { lightTime: true }).earth.lat`,
against Horizons' observer sub-latitude `ObsSub-LAT` at its 47 instants: 0.008° at most, 0.005° rms
(the bound 0.01°). The Moon is a sphere in Horizons, so its planetodetic and planetocentric latitudes
agree.

The Moon's position is `skyMatrix(t)ᵀ · moonPositionEarthFixed(t)` against the astrometric ICRF
position; a planet's direction is `planetGeocentricJ2000` against the astrometric ICRF direction;
the sub-Earth longitude is `bodyState(name, t, { lightTime: true }).earth.lon` against Horizons'
observer sub-longitude, east-positive. The errors come from the instant taken as UT instead of TT
(no ΔT), the Moon's truncated series, the Standish elements of table 1, the dropped periodic terms
of the planets' rotation elements, and, with the light-time, the light-time computed from the
model's own distance. Standish's table 2 (fitted to 3000 BC–3000 AD), with its b, c, s, f terms for
Jupiter to Neptune, is further off at the same instants: Jupiter 8.95′, Saturn 20.79′, Uranus 8.52′,
Neptune 2.06′ at most, with the Earth–Moon barycentre from either table. The light-time and ΔT
change Jupiter's and Saturn's maxima by less than 0.16′, so their errors are those of the elements
(one pixel at the largest focal length, 4030.6 px, is 0.85′).

### Horizons reference rows

`tests/node/fixtures/horizons/` holds the raw Horizons responses the accuracy tests read, one per
body (`moon.txt`, `sun.txt`, `mercury.txt` … `neptune.txt`): observer tables from the Earth's centre
at the instants above, with astrometric and apparent RA/Dec, magnitudes, angular diameters, the
sub-observer and sub-solar points, distances and the phase angle. `moon-prague.txt` is the Moon from
Prague Castle (the WGS 84 geodetic point 50.09° N, 14.40° E, 0.25 km) at the 26 general instants, with
the astrometric RA/Dec, the illuminated fraction, the angular diameter, the sub-observer and
sub-solar points and the position angle of the north pole (`NP.ang`), for the [sky bodies
module](#sky-bodies-module). `requests.jsonl` holds one line per query: its URL, retrieval time,
status, size and SHA-256. `tests/node/horizons-fixtures.mjs` parses them.

Refresh them in the dev shell with network access (10 requests to `ssd.jpl.nasa.gov`, no other
host); with request names (`moon`, `sun`, the planets, `moon-prague`) only those requests are made
and only their files and `requests.jsonl` lines are rewritten:

```sh
nix develop --command node tools/horizons-reference.mjs
nix develop --command node tools/horizons-reference.mjs moon-prague
```

Nothing is written unless every request returns an ephemeris. The responses are not byte-identical
between runs (the header carries the request time and the ephemeris version), so a refresh is a new
measurement: run `tests/node/astronomy.horizons.test.mjs`, set its bounds from the maxima it prints
(rounded up at 0.1 km, 0.01′ and 0.01°) and update the table above; likewise
`tests/node/skybodies.test.mjs`.

### Tests

The gate runs all astronomy tests (steps (f) and (g)). To run them on their own in the dev shell:

```sh
tools/build.sh && node --test 'tests/node/**/*.test.mjs'
QT_QPA_PLATFORM=offscreen QML_XHR_ALLOW_FILE_READ=1 qmltestrunner -input tests/qml
```

- `tests/node/astronomy.upstream.test.mjs` compares the module with upstream's `planets.js` at 334
  fixed instants spread over seasons, times of day and the years 1800–2050 that upstream documents
  as valid. It loads the read-only snapshot `reference/earth-now/web/planets.js` by reading the
  file and importing its source through a `data:text/javascript` URL; nothing is copied or
  modified. Latitude, longitude and sidereal time must agree within 1e-6° (longitude and sidereal
  time compared modulo 360°). 1e-6° is about 0.1 m on the Earth's surface, far below one pixel in
  any view, and well above double-precision rounding of the largest intermediate value (the GMST
  hour term reaches about 1.8e6 hours in 1800, where one rounding step is about 3.5e-9°); a
  difference in the formulas, such as a dropped term, exceeds it by orders of magnitude. At the same
  instants it compares `moonFromEarth`, `moonPositionEarthFixed`, `bodyState` (without the
  light-time, also with `{}` and `{ lightTime: false }`), `heliocentricLongitude` and
  `bodyRotationDegPerDay` with upstream for every body, within 1e-9° and 1e-9 relative for
  distances; `planetGeocentricJ2000` and `bodyToIcrf` must reproduce upstream's sub-Earth point and
  distance, and `bodyToIcrf` must be a rotation. The Moon's body frame differs from upstream's on
  purpose (the IAU periodic terms), so for the Moon `bodyState` is compared through its distances and
  the angle between its sub-solar and sub-Earth points, which no frame changes, and the sub-Earth
  point through `bodyToIcrf` is compared with `bodyState`'s own. The largest difference found is
  1.1e-13°, in a planet's sub-Earth latitude through `bodyToIcrf`; the other quantities agree
  exactly.
- `tests/node/astronomy.events.test.mjs` checks the module against known events independently of
  upstream: sidereal time at J2000.0, the sub-solar latitude at equinoxes and solstices, the
  sub-solar longitude at 12:00 UTC against the equation of time, the east-positive longitude
  convention, the `latLonToVec` frame, input handling and that no function reads the clock, for the
  Moon and the planets too: invalid times, unknown names (`RangeError`) and invalid `bodyState`
  options (`TypeError`). Two light-time checks: Jupiter's sub-Earth point with the light-time lies
  east by its rotation over the light-time (870.536° per day × τ, within 0.05°), and the sub-solar
  point with the light-time equals `bodyState` at t − τ. The Moon's pole and prime meridian,
  recovered from `bodyToIcrf("moon", t)`, must equal an independent transcription of the IAU lunar
  model (the arguments E1…E13 in the report's per-day form) within 1e-9° at 25 instants over
  1800–2050 and a full 18.6-year cycle of E1, and the pole must stand from the mean pole by at least
  the E1 term less the other terms where |sin E1| is largest.
- `tests/node/astronomy.horizons.test.mjs` measures the [accuracy](#accuracy) against the
  [Horizons reference rows](#horizons-reference-rows), prints the maxima and rms values, and checks
  `BODY_RADII_KM` against the response headers. Each bound is the measured maximum rounded up at
  the table's precision, so it fails only when the model or the fixtures change.
- `tests/qml/tst_astronomy.qml` imports the module from QML and checks that Qt Quick evaluates it to
  the values Node gives, for the Sun and, at two instants (2024 and 1850), for every function of
  "Other bodies" and every body, with and without the light-time.

## Sky module

`package/contents/ui/sky.mjs` computes where a star stands against the turning Earth and how
strongly the sky is exposed:

- `siderealDirection(ra, dec, time)`: the Earth-fixed unit direction of a position of date,
  `latLonToVec(dec, ra − gmstDegOfDate(time))`, upstream's sky transform (the star group at
  `latLonToVec(Dec, RA)`, `web/index.html` line 1660, turned by `rotation.y = −gmstDegOfDate(date)`,
  line 1816).
- `precessionMatrixOfCenturies(T)`, `precessionMatrix(time)`, `precess(ra, dec, time)`: precession
  from the J2000.0 mean equator and equinox to the mean equator and equinox of the date.
- `skyMatrix(time)`, `skyDirection(ra, dec, time)`: the matrix that maps a J2000.0 sky vector to its
  Earth-fixed direction at the instant (the −GMST rotation after the precession), and the direction of
  a J2000.0 position.
- `exposure(cameraPosition, sunDirection)`, `exposureAt(lat, lon, time)`: upstream's exposure rules.

The module has the [module form](#module-form) of the other package modules and imports
`astronomy.mjs` (sidereal time, the Sun, `latLonToVec`) and `camera.mjs` (`LAT_CLAMP`). Every
function is pure apart from the precession cache below: no clock reads, no I/O; time arguments are
those of `astronomy.mjs` ([Time argument](#time-argument)). Non-finite angles, `T` or vector
components throw `TypeError`, a camera position of zero length `RangeError`.

**Frames.** The sky vector of a position (RA, Dec) is `latLonToVec(dec, ra)`: `y` is the celestial
north pole, RA 0 is `+x`, RA 90° is `−z`, the layout of upstream's star group. Positions given to the
module are in the J2000.0 mean equator and equinox, the frame of the shipped star table
([Night-sky data](#night-sky-data)). Matrices are frozen row-major arrays of 9 numbers applied to a
column vector.

**Precession.** The IAU 1976 angles ζ, z and θ (Lieske et al. 1977; Meeus, *Astronomical
Algorithms*, 2nd ed., chapter 21), with the standard equatorial matrix conjugated into the sky-vector
frame. `precessionMatrix` keeps one matrix per UTC day, evaluated at 12:00 UTC of the day that holds
the instant: calls on the same UTC day return the same frozen array, and a call on another day
replaces the single cache entry. Evaluating at noon instead of the instant moves a grid position by
at most 0.069″ at the ends of every day of 2026 (0.0013 px at the largest focal length, 4030.6 px for
a 30° field of view on a 2160-px shorter side). Over the 30°×15° RA/Dec grid of the tests, precession moves a position by up
to 0.363° from J2000.0 to 2026-01-01 (25.6 px at that focal length) and by up to 0.712° to
2050-12-31 (50.1 px).

**Effects left out.** At the same focal length: nutation (up to 17.2″) 0.34 px, the equation of the
equinoxes (up to 15.8″ in right ascension) 0.31 px, annual aberration (up to 20.4955″) 0.40 px. Each
is below half a pixel; stars are placed at infinity, without parallax.

**Exposure.** `exposure` follows upstream's `updateStars` for the Earth (`web/index.html` lines
1817–1822): `cd = normalize(cameraPosition) · sunDirection` (the cosine of the Sun's zenith angle
under the camera), `dark = smoothstep(0.08, 0.5, −cd)`, `deep = smoothstep(0.3, 0.7, −cd)` (three.js
`MathUtils.smoothstep`), `starExposure = 2.2 + 58 · dark` and `milkyWayStrength = 0.085 · deep`,
returned frozen with the constants `DARK_EDGES`, `DEEP_EDGES`, `DAY_STAR_EXPOSURE`,
`NIGHT_STAR_EXPOSURE_GAIN` and `MILKY_WAY_GAIN`. `exposureAt` evaluates it for a camera above
(lat, lon), the latitude clamped like `cameraBasis`, with the Sun at the sub-solar point; the result
depends on the place under the camera only, not on the view.

### Sky tests

Steps (f) and (g) run them:

- `tests/node/sky.upstream.test.mjs` compares sidereal time and star directions with upstream's
  `planets.js` and the transcribed sky-group rotation at seven instants from 1800 to 2050, for every
  position of a 30°×15° RA/Dec grid and Sirius, within 1e-9; Sirius also against the independent
  hour-angle form.
- `tests/node/sky.test.mjs` checks precession against Meeus's Example 21.b (θ Persei) within 0.01″
  through the matrix and 0.1″ through `precess` (the noon-of-day matrix), the matrices' structure, the
  per-day cache (identity of the returned array, noon evaluation, less than 0.1″ from the instant's
  matrix), the composed sky transform, the exposure values against a transcription of upstream's
  lines 1817–1822 at fixed Sun angles and camera distances, `exposureAt` against upstream's
  `subsolarOfDate` and for every view, input handling and that no function reads the clock.
- `tests/node/pacing.sky.test.mjs` tests the sky section of `pacing.mjs` ([Pacing tests](#pacing-tests)).
- `tests/qml/tst_sky.qml` imports `sky.mjs` and `pacing.mjs` from QML and checks that Qt Quick
  evaluates a star direction, the exposure, the per-day cache and the interval with the sky to the
  values Node gives.

## Cloud packer module

`package/contents/ui/cloudpack.mjs` packs the live server's cloud map into a picture a quarter as high
([renderer.md](renderer.md#textures)). It follows the codes of the JPEG without decoding a pixel, copies the bits of the brightness
blocks as they are, writes only the first DC difference of each band anew and drops the empty colour blocks; the result is a
JPEG with red, green and blue components. It has the [form](#module-form) of the other modules and exports:

- `packCloudMap(bytes)`: takes the file as a `Uint8Array` and returns `{ bytes, width, height }`, or `{ reason }`, a short
  English text, when the file cannot be packed. It throws for no input.
- `cloudBands(width)`: `{ rows, step, first }`, the packed picture's rows and where the map's rows lie in it, for a map of that
  width.
- `isPackedCloudMap(width, height)`: whether a picture of this size is a packed map.
- `pictureBands(width, height)`: the bands of a decoded picture of this size, those of `cloudBands()` for a packed map and their halves
  for one decoded at half its width and height; null for a whole map.

Its long loops run in functions called once per run of bounded length (a row of blocks, 16 KiB of the file), because Qt's
JavaScript engine compiles a function only between two calls of it.

**Accepted:** a baseline JPEG of 8 bits in one scan, with one component, or three without subsampling of which two are empty;
twice as wide as high, the height a multiple of 64 of at least 192. **Refused**, each with its own reason: no JPEG or a damaged
header; another coding (progressive, for example); subsampled colour; a coloured picture; another number of components or
another size; restart intervals; a 16-bit quantisation table; a missing or damaged table; data that are cut off, also when only
the end marker is missing, or damaged; rows beyond 67.5° that are not the mirror image of the rows below; and a code table
without a code for a band's first value.

The mirror image is checked in the blocks' averages over the whole width of the map, in up to 8 rows of blocks on either side
of both parallels and only below 76.5°, where the fade begins. Two averages may differ by one step of the file's quantisation
or by one grey level, whichever is more.

`tests/node/cloudpack.test.mjs` (gate step (f)) packs generated 1024×512 maps (`tests/node/cloud-map-fixtures.mjs`, encoded by
ImageMagick) in three forms, coloured with empty colour, grey, and with code tables of its own, and compares every texel
of the decoded pictures; it checks each refusal, and that 200 files with changed bytes never throw.
`tests/render/tst_clouds.qml` packs the same maps in Qt's engine. No file of the cloud server is in the repository.

## Shadow module

`package/contents/ui/shadow.mjs` computes the solar eclipse's shadow: where the Moon and the Sun
stand for the Moon's shadow on the Earth, whether a solar eclipse is in progress anywhere on the
Earth, the shader's eclipse uniforms ([renderer.md](renderer.md#solar-eclipse)) and the ground points
the redraw scheduler follows ([pacing.md](pacing.md#solar-eclipse)). It has the [module
form](#module-form) of the astronomy module, imports `./astronomy.mjs`, `./sky.mjs`
(`precessionMatrixOfCenturies`) and `../data/moon-series.mjs` (the Moon's series), and takes its time
arguments as the astronomy module does ([Time argument](#time-argument)): a `Date` or a finite number
of milliseconds (UT), anything else throws `TypeError`; it never reads the clock. Lighting the Earth
stays with `subsolarOfDate`; this model serves the shadow only
([decisions.md](decisions.md#planets-and-moon)).

**Frame and units:** the Earth-fixed `latLonToVec` frame ([Earth-fixed frame](#earth-fixed-frame)),
lengths in Earth equatorial radii (WGS 84 `a` = 6378.137 km), angles in radians. The Moon and the Sun
are taken in the mean equator and equinox of date and turned to the Earth with `gmstDegOfDate`, as
`subsolarOfDate` and `moonFromEarth` are; the series are evaluated at TT = UT + ΔT.

- `deltaTSeconds(time)`: ΔT = TT − UT in seconds, observed: from the IERS EOP 20 C04 series
  (UT1−UTC, sampled at 0h UTC) and the IERS leap-second table (TAI−UTC) of the IERS Earth
  Orientation Centre, ΔT = 32.184 s + (TAI−UTC) − (UT1−UTC). The module's table holds the value at
  0h UTC on 1 January of every year from 2000 and on the last observed day; between two nodes ΔT is
  linear in UT, before 2000 it is the 2000 value, and after the last observed day it continues at
  the rate of the last observed year (the last day's value minus the value one year earlier, per
  Julian year). The table, its source and its accuracy: [ΔT reference](#δt-reference) below.
- `shadowMoonCentre(time)`: the Moon's centre, `{ x, y, z }`: the lunar theory ELP/MPP02 (Chapront &
  Francou, constants fitted to DE405) cut to its 785 rows of at least 0.02″, the direction taken one
  light time (the distance over the speed of light, about 1.3 s) before the instant because the
  theory gives the geometric Moon, moved to the equinox of date by the precession in longitude and
  turned to the equator by the mean obliquity of date. [The Moon's series](#the-moons-series) below.
- `shadowSunCentre(time)`: the Sun's centre, `{ x, y, z }`: the heliocentric Earth of VSOP87 truncated
  to 51 terms, turned from the J2000 ecliptic to the J2000 equator, reversed, shifted by the annual
  aberration (20.49552″ along the Earth's velocity) and precessed to the date.
- `shadowGeometry(time)`: `{ moon, sun, sunRadius, offAxis, l1, inProgress }`: the two centres, the
  Sun's angular radius at the Earth's centre (from the IAU nominal solar radius 695 700 km), the
  Moon's distance from the Earth–Sun axis and `l1`, the penumbra's radius in the fundamental plane,
  `k + z · tan f1` (`z` the Moon's distance along the axis, `f1` the half-angle of the cone touching
  the Sun and the Moon externally). `inProgress` is true while the Moon is on the Sun's side and
  `offAxis < 1 + l1`: the penumbra touches the Earth.
- `solarEclipseInProgress(time)`: `shadowGeometry(time).inProgress`; the info line's notice.
- `eclipseUniforms(geometry)`: `{ moonPos, sunPos, sunRadius, eclipseOn, eclipseCos }` for
  `earth.frag`; `eclipseOn` is 1 exactly while `inProgress`; `eclipseCos` is the cosine of
  `asin(k / (|moon| − 1)) + sunRadius + ECLIPSE_CUTOFF_MARGIN` (0.002 rad). `null` gives the neutral
  uniforms (no eclipse, a Moon opposite the Sun).
- `shadowContour(geometry)`: the ground points of the shadow on the unit sphere: `[]` outside an
  eclipse; during one the axis, then the half-overlap line and the umbra's edge in
  `CONTOUR_DIRECTIONS` (12) directions each, `null` where a line misses the Earth.
- Constants: `MOON_RADIUS` (k = 0.2725076 Earth radii), `SUN_RADIUS_KM` (695 700), `WGS84_A_KM`,
  `WGS84_F`, `ECLIPSE_CUTOFF_MARGIN`, `CONTOUR_DIRECTIONS`.

**Lunar eclipse.** The same Moon and Sun give the Earth's shadow at the Moon
([renderer.md](renderer.md#lunar-eclipse)):

- `lunarShadowGeometry(time)`: `{ moon, sun, offAxis, umbraRadius, penumbraRadius, moonRadius,
  sunRadiusAtMoon, inProgress, penumbral }`, lengths in Earth radii at the Moon's distance. The
  shadow's radii follow Danjon's rule, as NASA's lunar-eclipse figures: `ρU = k·πM − sS + πS` and
  `ρP = k·πM + sS + πS`, with `k = DANJON_ENLARGEMENT` (1 + 1/85), `πM` the Moon's parallax, `sS` the
  Sun's semi-diameter and `πS` the Sun's parallax, seen from the Earth's centre; `offAxis` is the
  Moon's centre's distance from the anti-solar axis; `sunRadiusAtMoon` is the Sun's angular radius seen
  from the Moon. `inProgress` (the Moon on the anti-solar side and `offAxis < umbraRadius +
  moonRadius`) is the umbral phase U1–U4; `penumbral` (`offAxis < penumbraRadius + moonRadius +
  LUNAR_FLAG_MARGIN`, 0.01 Earth radii) is the shader's flag.
- `lunarEclipseInProgress(time)`: `lunarShadowGeometry(time).inProgress`; the info line's notice.
- Constants: `DANJON_ENLARGEMENT`, `LUNAR_FLAG_MARGIN`.

**Lunar accuracy** (`tests/node/shadow.lunar.test.mjs` against NASA's figures): NASA's contacts are
computed with the ΔT NASA predicted (greatest eclipse TD − UT: 74.5 s on 2025-03-14 and 74.8 s on
2025-09-07), the eclipses happened at the observed ΔT (69.141 and 69.095 s), so each contact is
compared at UT + (ΔT_NASA − ΔT_obs). The six contacts P1, U1, U2, U3, U4 and P4 of the total lunar
eclipses of 2025-03-14 and 2025-09-07, found in 5 s steps and bisection, lie within 0.35 and 0.26
minutes of NASA's so converted (bounds 0.4 and 0.3 minutes): the module's shadow is a little larger,
so P1, U1 and U2 come 14 to 21 s early and U3, U4 and P4 14 to 20 s late. The shadow's
radii at the greatest eclipses are 0.6554° and 1.1914° (NASA 0.6537° and 1.1899°) and 0.7382° and
1.2671° (0.7364° and 1.2655°).

**Lunar fixture:** `tests/node/fixtures/lunar-eclipses.json` holds NASA's figures for the total lunar
eclipses of 2025-03-14 and 2025-09-07 and the penumbral eclipse of 2024-03-25 (Fred Espenak, NASA's
GSFC; the figures' URLs, retrieval times and SHA-256): P1, U1 to U4 and P4 (UT), the greatest
eclipse (UT and TD), ΔT, the shadow's radii, gamma and the magnitudes. The figures are image-only
PDFs, so the values are transcribed by hand from the figures fetched from `eclipse.gsfc.nasa.gov` and
checked once against them; a re-transcription is a new measurement: run the test and set its bounds
from the values it prints.

**Coefficient tables** (credits in `CREDITS.md`; the VSOP87 table's text equals the source's tokens, the
Moon's rows are generated):

| Table | Source | Commit | SHA-256 of the file |
|---|---|---|---|
| ELP/MPP02 (DE405 constants), 4862 rows | [commenthol/astronomia](https://github.com/commenthol/astronomia) `data/elpMppDe.js`, MIT | `ff66c5c39e64e3e39d87a4db4b7f496d8627c4e6` | `5a4b02da73f365edaf7018e07681edd0851e20df4835d4e29e585c4823ab4b20` |
| The precession in longitude and the evaluation of ELP/MPP02 | the same repository, `src/elp.js`, MIT | `ff66c5c39e64e3e39d87a4db4b7f496d8627c4e6` | `54c5e725a85b6a4018b0692f48b6ec073cd07426ad3901f2fb39202ae344bfe7` |
| VSOP87 Earth, 51 terms, and the ecliptic-to-equator rotation | [cosinekitty/astronomy](https://github.com/cosinekitty/astronomy) (Astronomy Engine) `source/js/astronomy.js`, MIT | `865d3da7d8112bbc7911238052c6af4aaf877181` | `ef52423af0e61e555e1f5321a0576ffabf55ea5080daf84940d9d1f60394d779` |

The raw files are at `https://raw.githubusercontent.com/<repository>/<commit>/<path>`.

**Accuracy** (`tests/node/shadow.test.mjs` against NASA's central lines, the shadow's centre being
the axis's point on the WGS 84 ellipsoid). NASA computed its lines and contacts with the ΔT it
predicted (70.6, 71.4 and 70.5 s for 2024-04-08, 2026-08-12 and 2023-10-14); the eclipses happened at
the ΔT the IERS observed (69.201, 69.173 and 69.170 s). The test therefore converts every reference
to the observed ΔT: a shadow or contact at a fixed TT occurs at UT' = UT + (ΔT_NASA − ΔT_obs), and a
ground point moves west by the Earth's sidereal rotation over that shift, lon' = lon − 0.00417807° ×
(ΔT_NASA − ΔT_obs) / s (0.00417807 = 360.98564736629 / 86400); the latitude is unchanged. Against
the lines so converted, over every two-minute row, the centre lies at most 8.1 km (mean 1.3 km) away
for 2024-04-08, 35.5 km (mean 3.8 km) for 2026-08-12 and 6.4 km (mean 0.9 km) for 2023-10-14; at
seven instants along each path (three before the greatest eclipse, the greatest eclipse, three after)
at most 2.0, 6.3 and 1.9 km. The largest errors lie at the ends of the paths, where the shadow
grazes the Earth at sunrise or sunset. The axis meets the Earth at every row.

**The Moon and the Sun against JPL Horizons** (`tests/node/shadow.horizons.test.mjs`, the largest
difference in the module's frame):

| Instants | Moon, direction | Moon, distance | Sun, direction |
|---|---|---|---|
| 260 of the three solar eclipses (every row, the greatest eclipse, P1, P4) | 0.46″ | 0.3 km | 1.65″ |
| 17 of the lunar eclipses of 2025-03-14, 2025-09-07 and 2024-03-25 | 0.14″ | 0.3 km | 0.61″ |
| 26 over 2000–2050 | 0.25″ | 0.5 km | 1.39″ |

**What the remaining error consists of.** With the Moon or the Sun of the module replaced by
Horizons' (the largest and the mean distance in km):

| Moon | Sun | 2024-04-08 | 2026-08-12 | 2023-10-14 |
|---|---|---|---|---|
| module | module | 8.1 / 1.34 | 35.5 / 3.79 | 6.4 / 0.94 |
| Horizons | module | 8.2 / 0.61 | 41.5 / 4.01 | 5.8 / 0.89 |
| module | Horizons | 49.4 / 2.08 | 12.2 / 1.41 | 3.7 / 0.76 |
| Horizons | Horizons | 30.0 / 1.10 | 7.4 / 1.07 | 4.4 / 0.89 |

- **The Sun** makes most of the 2026 error: the module's Sun lies 1.58″ west and 0.44″ north of
  Horizons' at the greatest eclipse (0.52″ and 0.61″ west in 2024 and 2023). Evaluated at NASA's
  converted instants plus a constant time, the shadow comes closest with −2.3 s in 2026 (mean then
  1.0 km), 0.4 s in 2024 and −0.5 s in 2023: it runs 2.3 s ahead of NASA's in 2026.
- **About 1 km stays** with both of Horizons' bodies: a shadow 0.6 to 0.7 s behind NASA's. The
  module's mean equator, without the nutation, changes the mean by at most 0.23 km; the rest is not
  split between NASA's own ephemeris and the 0.1′ its lines are published to.
- **The largest distances** come from the grazing rows, where an error of a fraction of an arcsecond
  moves the point on the ground by tens of kilometres; they do not fall steadily with a better Moon or
  Sun.

The observed ΔT keeps the comparison to the real path: the Espenak & Meeus polynomial for 2005–2050
gives 73.8, 74.0 and 75.5 s at these eclipses, 4.6 to 6.3 s more than observed, with an excess that
grows every year, and would move the shadow ahead by the same time.

The rule "in progress" turns on 23 to 31 s before P1 and off 24 to 28 s after P4 (both converted). The
shadow's Moon lies within 0.0233 Earth radii of `moonPositionEarthFixed` over 2000–2050, which is the
error of that simpler Moon (the whole ELP/MPP02 series differs from it by 0.0231), and the shadow's
Sun within 29.6″ of `subsolarOfDate`'s direction.

### The Moon's series

`package/contents/data/moon-series.mjs` (27435 bytes) is generated from the two pinned files of the
table above:

```sh
nix develop --command node tools/moon-series.mjs
```

The tool makes 2 requests to `raw.githubusercontent.com`, keeps the files in `.scratch/moon-series/`,
stops without writing when a SHA-256 differs, keeps every row whose amplitude is at least 0.02″
(distance rows: 0.0372 km, the length of 0.02″ at the Moon) and rounds the numbers; it prints the rows,
the size, the SHA-256 and the largest change the rounding makes over 2000 to 2050 (0.00017″ and
0.29 m). Two runs write identical bytes. The file holds the mean longitude, the precession in
longitude and, per power of T, the rows `[A, p0, p1, …]` of `A · sin(p0 + p1 · T + …)` for longitude,
latitude and distance. Changing the cut is a new measurement: re-run the shadow, pacing and render
tests and reset their bounds.

**The candidates.** The shadow centre's largest and mean distance (km) from NASA's lines at the observed
ΔT, the largest difference in direction from the whole ELP/MPP02 series over 2000–2050, the size of the
data file, and the cost per update as in [pacing.md](pacing.md#the-schedulers-eclipse-term) (Node, on a
loaded host, load average 5 to 9 on 24 threads; outside / during an eclipse):

| Moon | Rows | 2024-04-08 | 2026-08-12 | 2023-10-14 | Direction | Bytes | Cost, µs |
|---|---|---|---|---|---|---|---|
| Meeus, chapter 47 | 120 | 34.5 / 5.70 | 46.3 / 17.13 | 38.0 / 6.43 | 10.60″ | 3292 | 10.4 / 34.8 |
| ELP/MPP02, ≥ 0.5″ | 194 | 64.6 / 10.86 | 38.0 / 14.73 | 12.1 / 2.33 | 8.76″ | 9611 | 11.1 / 38.5 |
| ≥ 0.2″ | 292 | 54.3 / 8.55 | 27.7 / 5.37 | 11.0 / 2.66 | 3.84″ | 13092 | 13.5 / 39.8 |
| ≥ 0.1″ | 375 | 27.9 / 3.79 | 43.0 / 5.61 | 8.6 / 2.00 | 2.34″ | 15823 | 15.8 / 45.6 |
| ≥ 0.07″ | 438 | 43.6 / 2.68 | 37.9 / 4.75 | 3.1 / 0.95 | 1.75″ | 17783 | 17.2 / 48.0 |
| ≥ 0.05″ | 532 | 24.2 / 2.07 | 35.8 / 4.49 | 8.6 / 1.42 | 1.12″ | 20516 | 20.7 / 50.4 |
| ≥ 0.04″ | 571 | 12.8 / 1.66 | 33.6 / 4.27 | 7.3 / 1.22 | 0.95″ | 21624 | 21.2 / 50.6 |
| ≥ 0.03″ | 654 | 19.9 / 1.77 | 31.6 / 3.69 | 7.4 / 1.20 | 0.71″ | 23909 | 22.8 / 52.4 |
| **≥ 0.02″ (shipped)** | 785 | 8.1 / 1.34 | 35.5 / 3.79 | 6.4 / 0.94 | 0.54″ | 27435 | 24.9 / 56.5 |
| ≥ 0.01″ | 1043 | 6.7 / 0.93 | 40.7 / 3.98 | 6.7 / 1.01 | 0.38″ | 34219 | 32.5 / 68.7 |
| ≥ 0.005″ | 1441 | 11.0 / 0.93 | 41.5 / 4.15 | 5.4 / 0.88 | 0.20″ | 44497 | 43.3 / 84.6 |
| all rows | 4862 | 8.4 / 0.66 | 41.9 / 3.94 | 5.4 / 0.84 | 0 | – | – |
| Astronomy Engine's `CalcMoon` with the light time | 104 | 54.6 / 8.40 | 14.5 / 3.90 | 19.6 / 3.37 | 4.28″ | 13951 | 18.4 / 47.1 |
| Meeus and the missing ELP/MPP02 rows ≥ 0.5″ | 143 | 60.5 / 9.80 | 39.0 / 14.69 | 11.7 / 2.00 | 8.75″ | about 800 | 10.9 / 36.8 |
| Meeus and the missing ELP/MPP02 rows ≥ 0.2″ | 229 | 50.7 / 7.99 | 38.4 / 5.83 | 9.6 / 2.51 | 3.72″ | about 3900 | 14.9 / 41.6 |
| Meeus and the missing ELP/MPP02 rows ≥ 0.1″ | 310 | 101.1 / 4.25 | 54.8 / 6.24 | 7.2 / 1.80 | 1.88″ | about 6800 | 19.8 / 50.2 |
| Meeus and the missing ELP/MPP02 rows ≥ 0.05″ | 462 | 9.7 / 1.57 | 48.2 / 5.27 | 10.9 / 1.73 | 1.06″ | about 12300 | 22.8 / 51.6 |

With Meeus' tables (also with the missing rows down to 0.2″), the cuts down to 0.1″ and `CalcMoon` the
axis passes beside the Earth at the first row of 2024 (16:40 UT), with Meeus' tables (also with the
missing rows of 0.5″) and the 0.5″ cut also at the last row of 2026 (18:32 UT); those rows are left out
of their figures. From 0.05″ on every cut lowers the mean of Meeus' tables for all three eclipses and
raises no maximum; from 0.02″ on the mean stays within 1 km of the whole series' for each eclipse. A
constant or linear correction of the longitude cannot replace the rows: the error of Meeus' tables in
right ascension (arc on the sky) is −2.3″ and −2.5″ at the greatest eclipses of 2024 and 2023 and
+5.3″ in 2026.

### Eclipse fixtures

**Fixture:** `tests/node/fixtures/solar-eclipses.json` holds, per eclipse, the URLs, retrieval
times and SHA-256 of NASA's path table and Besselian-element page, the published polynomial
Besselian elements, ΔT, greatest eclipse and every central-line row, and P1 and P4, which the pages do
not publish and which are derived from the elements (marked `"derived"`). Refresh it in the dev shell
with network access (6 requests to `eclipse.gsfc.nasa.gov`, no other host):

```sh
nix develop --command node tools/eclipse-reference.mjs
```

Nothing is written unless every page loads and parses. A refresh that changes the data is a new
measurement: run `tests/node/shadow.test.mjs` and set its bounds from the values it prints.

**Horizons fixture:** `tests/node/fixtures/shadow-horizons.json` holds JPL Horizons' apparent
vectors of the Moon and the Sun from the Earth's centre (light time and stellar aberration, ICRF
equator, km) and the Moon's geometric distance at 303 instants of TT: every central-line row, the
greatest eclipse, P1 and P4 of the three solar eclipses and the greatest eclipse and contacts of the
three lunar ones (the published UT plus NASA's ΔT), and 26 instants from 2000 to 2050; with each
request's URL, retrieval time and SHA-256. The distance is asked for separately because the length of
the apparent vector is the light's path, which the Earth's motion during the light time makes up to
38 km longer or shorter. Refresh it in the dev shell with network access (12 requests to
`ssd.jpl.nasa.gov`, no other host):

```sh
nix develop --command node tools/shadow-horizons-reference.mjs
```

Nothing is written unless every request returns the expected rows. A refresh is a new measurement: run
`tests/node/shadow.horizons.test.mjs` and set its bounds from the values it prints.

### ΔT reference

`tests/node/fixtures/delta-t.json` holds the observed ΔT the module's table comes from: the URLs,
retrieval times and SHA-256 of the IERS EOP 20 C04 series (`eopc04.1962-now`) and the IERS
leap-second table (`Leap_Second.dat`); the nodes (0h UTC on 1 January of every year from 2000, then
the last observed day, 0.001 s); the rate of the last observed year (0.0001 s per Julian year); the
value on the 1st of every month from 2000; the observed ΔT at the greatest eclipse of every eclipse
of the solar and lunar fixtures, beside NASA's; and the hindcast below. Refresh it in the dev shell
with network access (2 requests to `hpiers.obspm.fr`, no other host):

```sh
nix develop --command node tools/deltat-reference.mjs
```

Nothing is written unless both files load and parse and the leap-second table is valid on every day
used. The tool prints the module's table as JavaScript. A refresh is a new measurement: copy the
printed table into `shadow.mjs`, then re-run the shadow tests and reset their bounds.

**Extrapolation.** After the last observed day the module continues at the rate of the last observed
year. The fixture's hindcast measures that rule on the 1 January values from 1990 on: for each start
year Y, the value at Y plus the one-year rate (Y−1 to Y) times H against the value observed H years
later, beside holding the value at Y:

| Horizon | Starts | Rule: mean / max | Flat: mean / max |
|---|---|---|---|
| 1 year | 1990–2025 | 0.066 / 0.177 s | 0.354 / 0.863 s |
| 2 years | 1990–2024 | 0.174 / 0.479 s | 0.708 / 1.675 s |
| 3 years | 1990–2023 | 0.336 / 0.887 s | 1.055 / 2.507 s |
| 5 years | 1990–2021 | 0.730 / 1.846 s | 1.723 / 4.063 s |
| 10 years | 1990–2016 | 1.797 / 5.216 s | 3.276 / 6.973 s |

**Interpolation.** Between the nodes the module lies within 0.079 s of the observed value on the 1st
of every month from 2000 to the last observed day (bound 0.08 s), and within 0.042 s of the observed
value at the six fixture eclipses (bound 0.05 s).

### Shadow tests

Steps (f) and (g) run them:

- `tests/node/shadow.test.mjs`: the shadow's centre against every central-line row of the three
  eclipses converted to the observed ΔT (bounds as above, rounded up at 0.1 km), each of which the
  axis meets; the rule's first and last instants in 5 s steps within 30 s before P1 and 30 s
  after P4 (converted), never after P1 or before P4, and the notice's first and last minute (the info
  line's minute ticks) within 60 s of P1 and P4; no eclipse in progress within two days of every
  instant the other tests pin, at a new Moon without a solar eclipse and at a full Moon; wherever the
  shader's formula, evaluated in double precision with the WGS 84 lift over a 3° grid of the Earth
  and a 0.2° grid around the point nearest the axis (points with `sunN` > −0.12), hides sunlight in
  the 10 minutes around P1 and P4 and at the greatest eclipse, the flag is on and the pre-test passes;
  the frame against `astronomy.mjs`; the uniforms and the contour; input handling and that no function
  reads the clock.
- `tests/node/shadow.horizons.test.mjs`: the Moon's direction and distance and the Sun's direction
  against `tests/node/fixtures/shadow-horizons.json` at the solar-eclipse, lunar-eclipse and general
  instants (bounds as above, rounded up at 0.1″ and 0.1 km), with the differences at each greatest
  eclipse in its report.
- `tests/node/shadow.deltat.test.mjs`: `deltaTSeconds` against `tests/node/fixtures/delta-t.json`:
  the fixture's value at every node (1e-9 s); within the interpolation and eclipse bounds above of
  the observed monthly and eclipse values; the rate after the last node (0.5, 1, 5 and 25 years); the
  first node's value before it (1999-06-01, 1800-12-21); continuity at every node; the last node and
  the rate equal to the fixture's.
- `tests/node/pacing.eclipse.test.mjs` tests the eclipse section of `pacing.mjs` ([Pacing
  tests](#pacing-tests)).
- `tests/node/shadow.lunar.test.mjs`: the lunar section. The six contacts of both 2025 eclipses
  against NASA's converted to the observed ΔT (bounds as above); the notice's first and last minute on the minute ticks within 60 s
  of U1 and U4 (converted); no eclipse and no flag at the full Moons of 2025-04-13 and 2025-10-07 and at every
  instant the other tests pin; at the penumbral eclipse of 2024-03-25 the flag without the notice;
  wherever the shader's formula, in double precision over a dense grid of the Moon every 10 s within
  10 minutes of P1 and P4, hides sunlight, the flag is on; the shading's umbra edge at the module's
  U1 and U4 within 4.7 s (bound 5 s); the section's Moon against `moonPositionEarthFixed`;
  input handling and no clock read.
- `tests/qml/tst_shadow.qml` imports `shadow.mjs` from QML and checks that Qt Quick evaluates
  `shadowGeometry`, `solarEclipseInProgress`, `eclipseUniforms` and `shadowContour` at the greatest
  eclipse of 2024-04-08 and at 2024-03-20 12:00 UTC, and `lunarShadowGeometry` and
  `lunarEclipseInProgress` at the greatest lunar eclipse of 2025-03-14 and the full Moon of 2025-04-13,
  to the values Node gives (relative 1e-9).

## Earth & Moon module

`package/contents/ui/earthmoon.mjs` holds the camera of the [Earth & Moon
view](camera.md#the-earth--moon-view). It has the [module form](#module-form), imports
`astronomy.mjs`, `sky.mjs` and `camera.mjs`, and `RedrawScheduler.qml` imports it. Vectors are in the
Earth-fixed frame of `latLonToVec`, in Earth radii; the focal length is in pixels of the given frame;
a bad time throws `TypeError` (through `daysSinceJ2000`). Exports:

- `DISTANCE` (160), `SIDE_ANGLE_DEG` (8), `FIT_MARGIN` (1.35), `MAX_FOV_DEG` (40), `MOON_RADIUS`
  (`BODY_RADII_KM.moon / BODY_RADII_KM.earth`), `OBLIQUITY_J2000_DEG`, `FALLBACK_WIDTH` and
  `FALLBACK_HEIGHT` (1920 × 1080);
- `eclipticNorth(time)`: the J2000 ecliptic north pole turned to the Earth-fixed frame by
  `sky.mjs` `skyMatrix`;
- `sideDirection(time)`: `unit(n × m̂)`, the view's side direction;
- `earthMoonCamera(time, width, height)`: `{ position, forward, right, up, focal, moon, side,
  halfAngle, width, height }`;
- `earthMoonParams(time, width, height)`: the same camera as `camera.mjs` parameters,
  `paramsFromBasis(earthMoonCamera(…))`.

`camera.mjs` `paramsFromBasis({ position, forward, up, focal }, width, height)` is the inverse of
`cameraBasis` and `frameGeometry` (shift 0): `lat`/`lon` from the position's direction,
`zoom = tan(asin(1 / |position|)) / tan(fov / 2)`, `pitch` the angle between the nadir and `forward`,
`heading` from `forward` along the place's north and east (0 when `forward` points at the Earth's
centre, where `tilt` carries the roll), `tilt` the signed angle about `forward` from the untilted up to
`up`, `fov = 2 · atan(shorter / 2 / focal)`. It throws `RangeError` for a position inside
`MIN_DISTANCE`, a basis that is not orthonormal (tolerance 1e-9) or a latitude beyond `LAT_CLAMP`.
The round trip `cameraBasis(paramsFromBasis(b))` reproduces the basis and the focal length within
1e-9 for the view's camera at 100 instants of 2025–2030 at both orientations and for every built-in
view at several places (`tests/node/earthmoon.test.mjs`); `tests/qml/tst_earthmoon.qml` checks that
Qt Quick evaluates `earthMoonParams` to Node's values (relative 1e-9, gate step (g)).

## ISS modules

`package/contents/ui/sgp4.mjs`, `iss.mjs` and `isspasses.mjs` compute where the International Space
Station is, how the two ISS views see it and when it can be seen from the ground. What they compute, the
frames, the accuracy and the age limits are in [iss.md](iss.md). Outside the three the request agent
`issorbit.mjs` ([iss-data.md](iss-data.md)) imports `sgp4.mjs` and `iss.mjs`, and `EarthView.qml`, `IssLayer.qml`
([renderer.md](renderer.md#the-space-stations-marker-label-and-path)), `IssModel.qml`
([renderer.md](renderer.md#the-space-stations-model)), `RedrawScheduler.qml` and `pacing.mjs`
([pacing.md](pacing.md#the-iss-markers-term)) import `iss.mjs`. They have the [module form](#module-form): `sgp4.mjs` imports nothing, `iss.mjs` imports
`astronomy.mjs`, `camera.mjs` and `sgp4.mjs`, and `isspasses.mjs` imports `astronomy.mjs` and `iss.mjs`.
Time arguments are as in the astronomy module ([Time argument](#time-argument)): a `Date` or a finite
number of milliseconds, anything else throws `TypeError`; no function reads the clock.

`sgp4.mjs`, near-Earth SGP4 and CelesTrak's CSV answer. Elements are `{ catalog, epochMs, bstar, incl,
raan, ecc, argp, ma, n }`, angles in degrees, `n` in revolutions a day:

- `initOrbit(elements)`: the frozen orbit constants the other functions take. Throws `RangeError` for an
  element that is not a finite number and for an orbit with a period of 225 minutes or more.
- `propagate(orbit, time)`: `{ x, y, z, vx, vy, vz }` in TEME, km and km/s, or `null` when the satellite
  has decayed.
- `propagateMinutes(orbit, minutes)`: the same at a number of minutes after the epoch. The verification
  cases are given so; through `propagate` the rounding of the Unix time moves the station by up to 1 mm.
- `parseCsv(text)`: the station's elements, or `null` for anything that is not a plausible element set of
  catalogue number 25544 ([iss.md](iss.md#age-of-the-element-set)). It never throws.
- `checkedElements(e)`: the object `e` itself when its nine fields are such a set, or `null`: the check `parseCsv` ends
  with, for elements from elsewhere ([iss-data.md](iss-data.md#the-record)). It never throws.
- `parseEpoch(text)`: the Unix time of `YYYY-MM-DDThh:mm:ss.ffffff` in milliseconds with their fraction,
  or `NaN`.

`iss.mjs`, vectors in the Earth-fixed frame in Earth radii:

- `stationAt(orbit, time)`: the true `{ pos, vel }`; `stationShown(orbit, time)`: the same over the
  globe's maps; `placeShown(orbit, time)`: the place of `stationShown` alone, for callers that need no
  velocity. All are `null` for a decayed orbit.
- `geodetic(pos)`: the WGS 84 `{ lat, lon, altKm }`. `WGS84_E2` is the square of the ellipsoid's
  eccentricity.
- `localFrame(station)`: `{ up, forward, right }`, orthonormal.
- `sunDirection(time)`, `sunlit(pos, sunDir)` (0 to 1) and `hiddenByGlobe(eye, p)`.
- `markerAt(orbit, time, camera, width, height, pixelScale)`: the marker's centre `{ x, y, shown }` in a
  frame of `width` × `height` pixels with `pixelScale` of them to a logical pixel; `pathPoints(orbit,
  time)`: the path's 32 points as 96 numbers, `null` when the orbit has no position at one of them;
  `pathMatrices(points)`: the same points as eight row-major 4×4 arrays for `shaders/isspath.vert`, in each column a
  point's x, y and z and its distance from the Earth's centre;
  `labelPlace(marker, labelWidth, labelHeight, width, height, scale)`: the label's top-left corner and side
  `{ x, y, flipped }`. `MARKER_PX`, `LABEL_GAP_PX` (logical pixels), `PATH_BACK_MIN`, `PATH_AHEAD_MIN`
  and `PATH_POINTS` are their constants.
- `ISS_VIEWS`, keyed by `issChase` and `issAbove`, and `issViewParams(view, station, width, height)`: the
  camera as `camera.mjs` parameters through `paramsFromBasis`. `station` is `stationShown(…)`. A size that
  is not positive and finite stands for 1920 × 1080, as in the Earth & Moon module; an unknown view throws
  `RangeError`. `viewFocal(view, width, height)`: the focal length of a view in such a frame, in its pixels.
- The station's model, vectors in the model frame in metres ([iss.md](iss.md#the-model)):
  - `toModelFrame(frame, direction)`: a direction of the Earth-fixed frame in the model frame, `frame` from
    `localFrame`.
  - `arrayAngles(sun)`: `{ alpha, betaPlus, betaMinus }`, radians, the turns of the outer trusses and of the wings
    whose cells look along +z and −z in the mesh's pose; `sun` is the unit direction to the Sun.
  - `jointMatrices(sun, wings)`: the turns of the 11 joints as row-major 4×4 arrays; `wings` is `WINGS` of the data
    module.
  - `stationLight(sun, toCamera, lit)`: the strengths `{ sun, fill, earth, camera }` of the four lights; `lit` is
    `sunlit` at the station.
  - `modelCamera(view)`: `{ eye, forward, right, up }`, the same at every instant.
  - `modelRect(view, box, width, height, devicePixelRatio)`: the layer's rectangle `{ x, y, width, height }` in an
    item; `box` is the view's `MODEL_BOX` of the data module.
- `FALLBACK_ELEMENTS` and `FALLBACK_ORBIT`.
- `orbitOf(elements)`: `initOrbit(elements)`, or `null` when the elements are not usable; `MAX_ELEMENTS_AGE_MS` (14
  days) and `orbitInAge(orbit, now)`: whether the epoch is at most that far from `now` on either side;
  `usableOrbit(elements, now)`: both at once. Bad elements never throw. `sameElements(a, b)`: whether two sets have
  the same values.
- `viewOrbit(liveOrbit, giveUp, time)`: the orbit an ISS view flies, `{ orbit, live }`, or `null` for waiting
  ([iss.md](iss.md#fallback-orbit)).

`../data/iss-model.mjs`, generated ([The station's model](#the-stations-model)), describes the mesh: `TRIANGLES`,
`TABLE_WIDTH`, `TABLE_HEIGHT`, `TRIANGLES_PER_ROW`, `COORDINATE_RANGE`, `WINGS` (`{ id, side, x, y, z, cells }`: the
joint, the joint of its truss, the pivot, the sign of z its cells look along), `MODEL_RADIUS` and `MODEL_BOX` (left,
top, right and bottom around the station's point, pixels at a shorter side of 2160). `iss.mjs` does not import it.

`isspasses.mjs`:

- `nextPass(orbit, lat, lon, from)`: `{ start, end, maxElevation }`, Unix ms and degrees, or `null` when no
  pass starts before `from + SEARCH_MS` or the orbit has decayed. A pass in progress has `start` equal to
  `from`. A place that is not finite throws `TypeError`. The age of the elements is the caller's question.
- `passWatch(state, { orbit, lat, lon, timeMs })`: keeps the next pass up to date; `EarthView.qml` calls it once per
  scheduler update. `state` is what the last call returned, `null` at first. It returns `null` without an orbit or with a
  place or an instant that is not finite, the same object while no search is due, and otherwise, after one
  `nextPass` from `timeMs`, a new object `{ orbit, lat, lon, searchedMs, pass }` with `pass`
  `{ startMs, endMs, maxElevation }` or `null`. When a search is due is in
  [pacing.md](pacing.md#info-line). New elements are recognised by the orbit object, so the caller passes the same
  object as long as the elements are the same.
- `MIN_ELEVATION` (10), `DARK_ALTITUDE` (−6), `SEARCH_MS` (3 days), `RETRY_MS` (6 hours), `ENDED_AFTER_MS` (1 s).

### ISS fixture

`tests/node/fixtures/iss-reference.mjs` is generated by
[`tools/iss-reference.mjs`](../tools/iss-reference.mjs); it is an ECMAScript module, so that the Node and
the QML tests read the same numbers. The tool works on saved answers and contacts no server:

```sh
nix develop --command node tools/iss-reference.mjs <directory with the saved answers>
```

It checks the SHA-256 of every file it reads and writes nothing when one is missing or differs. The same
files give a byte-identical fixture. The files are not in the repository; they are the `iss/data`
directory of the design archive of the ISS milestone:

| File | What it is and where it comes from | SHA-256 |
|---|---|---|
| `SGP4-VER.TLE` | the elements of the SGP4 verification cases published with AIAA 2006-6753; no download address is recorded | `d246d1d9d768ace445a38a965713fa9ba52d80fd8a41a0502ff83d7acffe2881` |
| `tcppver.out` | the published results of those cases; no download address is recorded | `687bf28dbe52df86e8e60ab5cb4a08d1aa3dbcaf4e63b1f7ab95f044fbe3833b` |
| `sets.json` | 205 two-line sets of the station, each with its `source`: CelesTrak's `https://celestrak.org/NORAD/elements/gp.php?CATNR=25544&FORMAT=TLE` (`celestrak-1.raw`), copies of the same address in `web.archive.org` (`ar-tle-…`), and the histories of the GitHub repositories `csanfilippo/iss-tle` and `TukhaTukha/iss-tle` (with the commit) | `6d14f3fd713b6d410f78247b21a9c1aa31425f120ee33f655ffe605530d6ba2d` |
| `oem-raw.txt` | NASA's trajectory of the station, `https://nasa-public-data.s3.amazonaws.com/iss-coords/current/ISS_OEM/ISS.OEM_J2K_EPH.txt` | `ffc7214b2db8a0b8560c06094478f857a6eed5d98293e9993070e0b84c17c183` |
| `hz-sub.txt` | JPL Horizons (`https://ssd.jpl.nasa.gov/api/horizons.api`): the points of the Earth under the station and under the Sun, every 7 minutes | `0bc06254b60464b5080a093526a504a01dec01da1c95936e43b0d7db66274975` |
| `hz-pass-prague.txt` | JPL Horizons: the station's azimuth and elevation without refraction and the twilight, every minute, from Prague | `b7b825d247ff4f986c4eb3c4fdf027f34b45c3607767423897e5d3a46dae657f` |
| `hz-pass-sydney.txt` | the same from Sydney | `a8bb3223c06e7b7e78d702ca93709c1d07589c5296b0f2537e8a8c41684c6185` |
| `hz-pass-oslo.txt` | the same from Oslo | `c99cf472dd34fab8cce0c9d8371ea2df76f753bd57c9ff1161229290f2cdcd6c` |
| `hz-pass-singapore.txt` | the same from Singapore | `60df673a51b331a4ae92acf482e08c6c6ab44524aaeb41e931d33c12bb8dd360` |
| `requests.jsonl` | the ledger of the requests that fetched the files, with every full address and time | `61437122ab7ddc2d8292cdb6339a2fa0dd102553461e8f766bb9bb5c5bd4106a` |

The fixture's `SOURCES` repeats the files with their full addresses and retrieval times. New answers of
these servers differ from the saved ones; with them the SHA-256 values in the tool and the measured
figures of [iss.md](iss.md) are taken anew.

The visible passes in the fixture are a prediction of the tool's own that uses nothing of the three
modules: Horizons' elevations and twilight codes, NASA's trajectory for elevations above 20° and for the
Earth's shadow, taken as a cone. NASA's states are in the J2000 equator and equinox;
`tests/node/iss-frames.mjs` turns them into TEME for the tool and the tests (precession IAU 1976, the
largest terms of the nutation).

### ISS tests

- `tests/node/sgp4.test.mjs`: the verification cases within 0.001 m, 20 states of NASA's trajectory within
  5 km, the CSV reader and what it refuses, orbits outside the model, a decayed one.
- `tests/node/iss.test.mjs`: the points under the station within 5 km of Horizons', geodetic places,
  velocities, the shadow, the globe in front of the station, the marker's place and when it is shown (half
  a marker over each edge, behind the globe, behind the camera), the label's side and its place at the top
  and bottom edge, the path's curve within 9.5 km of the propagation at 420 places from 40 instants of a
  day, the path's matrices and the curve and slope its shader makes of them, both cameras over a day on both screens,
  the fallback orbit over 20 years, the age limit, the choice of the orbit an ISS view flies.
- `tests/node/isspasses.test.mjs`: the reference passes (ends within 10 s, highest elevation within 1°); the
  first pass against a plain scan of every 5 s all over the Earth, in three seasons, for the station's orbit
  and for the lowest, highest and most eccentric orbits `parseCsv` accepts; a pass in progress, the end of
  the search, places without night, the poles; `passWatch` searches once for each reason and not otherwise, and
  how many searches three days make.
- `tests/node/issmodel.test.mjs`: every wing's cells within 1e-12 of the Sun's direction at 2000 instants of
  2026-12-23 and of the day the Sun stands farthest from the fallback orbit's plane, the joints without a jump, the
  light through the soft edge, the model's camera within 0.01 px of the view's, the layer's rectangle; the shipped
  mesh: its format, its triangles, port and starboard, the cells' side, normals and winding, the box and the depth
  range at 500 directions of the Sun, and how far a wing moves between two poses.
- `tests/qml/tst_iss.qml`: the same references with the same bounds in Qt's JavaScript engine, and Node's
  values of `stationShown`, `geodetic`, `issViewParams`, the joints, the light and the camera of the model within 1e-9
  (gate step (g)). It logs what a search for a pass costs in that engine.
- `tests/node/pacing.iss.test.mjs`, `tests/pacing/tst_issmarker.qml` ([Pacing tests](#pacing-tests)) and
  `tests/render/tst_iss.qml` ([Headless rendering](#headless-rendering)): the marker's pacing, and marker,
  label and path as drawn. The first also tests the ISS views' term.
- `tests/pacing/tst_iss.qml` and `tests/render/tst_issviews.qml` (the same sections): the two ISS views.
- `tests/pacing/tst_issmodel.qml` and `tests/render/tst_issmodel.qml` (the same sections): when the model draws a new
  pose, and the model as drawn.

## Sky bodies module

`package/contents/ui/skybodies.mjs` holds the geometry and brightness of [the Moon and the
planets](renderer.md#the-moon-and-the-planets) in the night sky. It has the [module
form](#module-form), imports only `astronomy.mjs`, `sky.mjs` and `camera.mjs`, and `SkyBodies.qml` and
`RedrawScheduler.qml` import it. Vectors are in the Earth-fixed frame of `latLonToVec`, in Earth radii
of 6378.137 km; a bad time throws `TypeError` (through `daysSinceJ2000`), an unknown body
`RangeError`, a missing camera or size `TypeError`. Exports:

- `SKY_BODY_IDS` (`astronomy.mjs` `BODY_IDS`), `PLANET_IDS`, `MOON_K` (the Moon's radius in Earth
  radii), `MOON_ROUGH` and `MOON_AMBIENT` (upstream's `moonMat`), `PLANET_COLOURS`, `MIN_SIGMA_PX`,
  `MIN_FLUX`, `MOON_RECT_PAD_PX`.
- `bodyEarthFixed(name, t)`: the Moon from `moonPositionEarthFixed`, a planet as
  `skyMatrix(t) · planetGeocentricJ2000(name, t)` in Earth radii. `bodyFromObserver(name, t,
  observer)`: `{ direction, distance, parallaxDeg }` from an Earth-fixed point. `moonToEarthFixed(t)`:
  `skyMatrix(t) · bodyToIcrf("moon", t)`.
- `apparentRadiusDeg(name, distance)`, `phaseAngleDeg(name, t)` (between `bodyState`'s sub-solar and
  sub-Earth points), `illuminatedFraction(phaseDeg)` = (1 + cos φ) / 2, `magnitude(name, t)`
  (geocentric, Astronomy Engine's models, credited in `CREDITS.md`), `starImage(mag, exposure,
  sizeScale, minSigma)` (the mirror of `stars.vert`'s star image), `hiddenByEarth(observer,
  direction, distance, angularRadius)` (true only when the whole disc is behind the Earth).
- `planetPoints({ camera, width, height, devicePixelRatio, timeMs, exposure, sizeScale })`: per planet
  its place in device pixels, direction, distance, magnitude, star image, colour, `drawn` (the stars'
  rule) and `inFrame`.
- `skyMoon({ camera, width, height, devicePixelRatio, timeMs, sunDirection })`: `{ inFrame, visible,
  rect, centre, radiusPx, direction, distance, parallaxDeg, phaseAngleDeg, illuminatedFraction,
  uniforms }`, the uniforms of `shaders/body.frag` in Moon radii and the Moon's body frame.
- `moonImageSpeed({ camera, cameraLater, timeMs, stepMs, pixelWidth, pixelHeight })`: `{ inFrame,
  visible, pxPerSec }`, the scheduler's [Moon day term](pacing.md#the-moons-day-term).
- `bodyLabelAnchors({ timeMs, moon, planets })`: per body `{ id, ra, dec, shown, offsetPx }` for
  `skylayout.mjs` `bodyTextItems`, the direction from the camera mapped back by `skyMatrix(t)ᵀ`.

Step (f) runs `tests/node/skybodies.test.mjs`. Its bounds are the measured maxima rounded up (0.1″,
0.01′, 0.01 mag, 0.01 %, 0.01°); fixtures and code are deterministic, so a bound fails only when one
of them changes, and after a [fixture refresh](#horizons-reference-rows) the bounds are reset from the
test's report lines. Against the Horizons fixtures (26 general instants; the Moon's directions also at
the 21 eclipse instants):

| Quantity | Largest difference |
|---|---|
| Geocentric direction (`skyMatrix(t)ᵀ · bodyEarthFixed`) | the Moon 61.94″; Mercury 0.65′, Venus 0.54′, Mars 2.17′, Jupiter 7.24′, Saturn 10.22′, Uranus 1.74′, Neptune 0.93′ |
| Magnitude against `APmag` | the Moon 0.002, Mercury 0.166, Venus 0.061, Mars 0.098, Jupiter 0.022, Saturn 0.178, Uranus 0.076, Neptune 0.131 |
| Angular diameter against `Ang-diam` | 0.015 % (the Moon) to 0.171 % (Saturn) |
| Phase angle against `S-T-O`, illuminated fraction against `Illu%` | at most 0.040° and 0.032 % |
| The Moon's disc centre against `ObsSub-LON/LAT` | 0.011° in longitude, 0.006° in latitude |
| The Moon's sub-solar point (the shader's `sunDir`) against `SunSub-LON/LAT` | 0.159° in longitude, 0.021° in latitude |
| The Moon from Prague (`moon-prague`): direction, north pole's position angle against `NP.ang` | 59.33″, 0.005° |

The test also checks the parallax from the camera (the Moon's place
equals `camera.mjs` `projectToScreen` of its centre within 10⁻⁶ px in every view at both 4K
orientations at the design's instants, and `parallaxDeg` an independent law-of-cosines value; the
largest there is 11.40° in Far Out), the Earth's occlusion, `starImage` against an independent
transcription of `stars.vert` at the exposures 2.2 and 60.2 and `sizeScale` 1 and 2,
`moonImageSpeed` against a central difference over ±5 s (within 1 %), the name anchors, the input
checks and that no function reads the clock. `tests/qml/tst_skybodies.qml` (step (g)) checks that Qt
Quick evaluates `skyMoon`, `planetPoints`, `magnitude` and `moonImageSpeed` to the Node values within
10⁻⁹ relative.

## Sky layout module

`package/contents/ui/skylayout.mjs` lays out the night sky's constellation names, object texts,
names of the Moon and the planets and object symbols
([renderer.md](renderer.md#constellations-and-deep-sky-objects)): `textItems(names, dso,
translations)` builds the text items in upstream's order with their priority, tint and text
(`translations` is `SkyNames.qml`'s `{ constellations, objects }`, or `null` for the English data
texts), `bodyTextItems(anchors, translations, scale)` builds one item per body from
`skybodies.mjs` `bodyLabelAnchors` (`kind` `"body"`, the object texts' tint, priority `ORDER_BODY`
below every constellation rank, `shown` from the anchor, and `offset`, `OBJECT_TEXT_OFFSET · scale`
plus the Moon's disc radius; `translations` is `SkyBodyNames.qml`'s `bodies`), `layoutLabels(items,
widths, view, taken)` gives each its box and whether it shows (or the first rule that hid it: `hidden` for an
item with `shown: false`, `behind`, `offscreen`, `earth`, `overlap`; a non-centred item starts its
`offset`, or `OBJECT_TEXT_OFFSET · scale` without one, right of its anchor; `taken`, empty when left out,
lists boxes `[x0, y0, x1, y1]` in item pixels that are taken before any text, those of the space station's
marker and label), `symbolPlacements(dso,
view)` places the
symbols, and `labelOpacity(dark)` and `lineOpacity(dark)` give upstream's opacities; `view` is
`{ camera, width, height, skyMatrix, scale }`. It has the [module form](#module-form), imports
`camera.mjs` and `astronomy.mjs`, and only `SkyLabels.qml` imports it. Every function is pure; a
non-finite size, scale, width or taken box, a sky matrix that is not 9 finite numbers or a missing camera throws
`TypeError`.

Step (f) runs `tests/node/skylayout.test.mjs`. Its reference, `tests/node/sky-labels-reference.mjs`,
is an independent port of upstream's `buildSkyLabels` ordering and `updateSkyLabels` in upstream's own
coordinates (three.js-style view and projection matrices with lens shift, normalised device
coordinates, half-screen pixels with y up, `unproject` through the inverse view-projection matrix),
fed with upstream's `sky.json` and the sky turned by −GMST after `sky.mjs` `precess`; it never imports
`skylayout.mjs` or the shipped data. The test checks:

- the same shown texts at the same boxes (within 10⁻⁴ px) and the same symbols as the reference, for
  night Whole Earth, night Horizon, night Close-up, day Whole Earth, Side View and Far Out at 1920×1080
  and 1080×1920, night Whole Earth at 320×180 and night Horizon at scale 2, with one deterministic text
  width per text and kind on both sides;
- that the cases exercise every rule (each reason occurs, at least 6 cases show 3 texts or more, a
  text of priority 30 or more shows);
- priority and ties, the Earth-edge rule 1 px inside and outside the radius² 1.03 sphere, the symbol
  rule (no overlap rule, a corner 1 px inside or outside the disc, behind the camera), the opacities,
  the texts with and without translations (a common name is looked up only for an object that has
  one), the input checks, and that no function reads the clock;
- the bodies' names: they win an overlap against a rank-1 constellation name, a hidden body gets the
  reason `hidden` and shows no text, the Moon's text starts `OBJECT_TEXT_OFFSET` plus its radius right
  of its centre, the Earth-edge, off-screen and behind rules apply to them, and an item without
  `offset` lays out exactly as before;
- taken boxes: a name, an object text and a body's name are hidden with the reason `overlap` when a taken
  box reaches 0.01 px into their padded box from any side and stay when it ends 0.01 px beside it, a text
  whose rival gave way shows, symbols do not change, and an empty list changes nothing in any case.

## Release tarball

```sh
nix build .#release
```

builds `result/io.github.m5x.earthlive-<Version>.tar.gz` and its SHA-256 file
`result/io.github.m5x.earthlive-<Version>.tar.gz.sha256` (checked with `sha256sum -c`), where
`<Version>` is `KPlugin.Version` in `package/metadata.json`. The tarball holds the built
package (`metadata.json`, the QML and JavaScript files, the compiled `.qsb` shaders and any textures
in `package/`) plus `LICENSE` and `CREDITS.md`, with `metadata.json` at the archive root, and
installs with:

```sh
kpackagetool6 --type Plasma/Wallpaper --install io.github.m5x.earthlive-<Version>.tar.gz
```

`tools/release-tarball.sh` assembles the archive deterministically (sorted entries, owner 0, modes
0755/0644, fixed timestamps), so rebuilding gives an identical file. The build then runs
`tools/check-release-tarball.sh`: the archive must contain exactly the package's files plus
`LICENSE` and `CREDITS.md`, nothing from `reference/` and no GLSL sources, and `kpackagetool6` must
install and show it in a scratch data directory, upgrade it over the installed copy (the installed
`metadata.json` must then carry the tarball's version) and remove it. `nix flake check` builds and
checks it as `checks.release`.

The release procedure (version, tag, what the workflow attaches, verifying a download, the owner's
steps) is in [release.md](release.md).

## The detail pack

The detail pack is an optional package beside the wallpaper: NASA's full-resolution day and night maps
and the water of the Earth as tiles; the renderer can draw the two maps in close views ([renderer.md](renderer.md#the-detail-window)). It is
not in git, and neither the gate nor CI builds it. How it is published is in
[release.md](release.md#the-detail-pack).

**Layout.** A KPackage of type `KPackage/Generic`; its metadata, with the pack's id and version, is
`tools/detail-pack/metadata.json`:

```
io.github.m5x.earthlive.detail/
  metadata.json
  contents/tiles-1/day-<column>-<row>.ktx      18 files of 6508900 bytes
  contents/tiles-1/night-<column>-<row>.ktx    18 files of 5089604 bytes
```

The columns 0 to 5 count eastward from 180° W, the rows 0 to 2 southward from 90° N, 60° each. A day tile
holds 3600×3600 of NASA's pixels and a gutter of 4 (3608 a side), a night tile 2250×2250 and a gutter of 3
(2256 a side). NASA's pixels are cut out, never resampled. Before that the day map's
[pale stripe](#the-ground-pictures-stripe) beside 180° north of 83.6° N gets the colour of the sea, and the night map is
converted to linear light.

A day tile is BC1. A night tile is BC3: its colour blocks are BC1's and hold the city lights, its alpha holds
the water of [the exact water map](#the-exact-water-map). `fitWater` of `tools/water-map.mjs` fits the exact
map to the night map's 13500×6750 texels, as it does for the shipped pictures: read bilinearly and put through
the smooth step from 0.25 to 0.75, a value is the share of water. The water is cut like the picture, so it
continues over a tile's gutter and over ±180°.

The number in `tiles-1` is the format's version. `kpackagetool6` installs the pack to
`~/.local/share/kpackage/generic/`.

**Building it.** By hand, in the dev shell:

```sh
nix develop --command tools/build-detail-pack.sh [--sources <dir>] [--no-archive] [<out-dir>]
```

It writes the package folder, `io.github.m5x.earthlive.detail-<Version>.tar.xz` and the archive's `.sha256`
to `<out-dir>`, by default `.scratch/detail-pack/`. NASA's two files are those of the shipped maps, with the
same pins (`tools/earth-map-sources.json`) and the same cache, `.scratch/earth-maps/` ([Textures](#textures)):
a missing one is downloaded once. With `--sources` they come from `<dir>` and nothing is downloaded. SHA-256
and pixel size of both are checked before anything is written; when NASA moves or changes a file, the build
stops there, while a published pack stays usable. The water comes from the committed `tools/water/water-2004.png`,
whose SHA-256 is pinned in the script and checked first ([the order of the runs](#textures)). `--no-archive` writes the folder
only. The script runs:

- `tools/detail-tiles.mjs`, which decodes the day map with `tools/day-picture.mjs`, cuts the tiles, encodes the
  colours with `tools/bc1.mjs` and fits and encodes the water with `tools/water-map.mjs`;
- `tools/detail-pack.sh`, which assembles the folder, the archive and its `.sha256` from a folder of tiles.

A run takes 157 to 179 s on the development host, 19 to 23 s of it for the day tiles, 62 to 73 s for the night
tiles and the rest mostly for `xz`. It needs up to 2.9 GB of memory, for decoding the day map. Every run gives the same bytes:

| Output | Bytes | SHA-256 |
|---|---|---|
| All 36 tiles, in the order day, night, row, column | 208773072 | `a9aee5a3c91161770761e266a28e60830013f6a5179a8c6fd22c7783e511b143` |
| `io.github.m5x.earthlive.detail-1.0.tar.xz` | 38082736 | `44c2f9feb1401487368bca058f5c0bc3e7e99490d29626f69d61ceafca35f2db` |

The archive has sorted entries, owner 0, the modes 0755 and 0644 and the time 0. It is compressed with
`xz -T1`: with several threads `xz` writes other bytes, so the hash would depend on the number of CPUs.

**The flake output.**

```sh
nix build .#detail-pack
```

puts the same folder at `result/share/kpackage/generic/io.github.m5x.earthlive.detail/`. NixOS users install
the output like any package; the folder is then found through `XDG_DATA_DIRS`. Nix downloads NASA's two files
(37 MB) and derives the tiles from them and the committed exact water map with the script above, in about 85 s
on the development host, so the output does not depend on a published release. No
check refers to it, so `nix flake check` never builds it. To use files that are already in the cache
instead of downloading them, put them into the Nix store first:

```sh
for file in .scratch/earth-maps/*.jpg; do nix-store --add-fixed sha256 "$file"; done
```

**Checking a pack.** `tools/check-detail-pack.sh <archive>` needs `build/package` and works in a scratch data
directory:

```sh
nix develop --command bash -c 'tools/build.sh && tools/check-detail-pack.sh .scratch/detail-pack/io.github.m5x.earthlive.detail-1.0.tar.xz'
```

It checks the `.sha256`, the archive's contents and metadata, and with `tools/check-detail-tiles.mjs` every
tile's name, header, format, side and size against the layout above; a pack whose night tiles are BC1, without the
water, is refused. For the real pack, that is without the sizes of generated tiles as arguments, it also compares the
SHA-256 of the tiles and of the archive with the two values of the table above, which it holds, and runs two tests.
`tests/pack/ground.test.mjs` compares the ground beside 180° at 85.3° N and at 89.95° N with the sea across 180°, in the neighbouring
tile and in the gutter, and with the sea to the west (`tests/node/ground-places.mjs`).
`tests/pack/water.test.mjs` checks the water of the night tiles, read as a shader reads it, at the places and in the boxes where
`tests/node/watermap.test.mjs` checks the shipped picture (both take them from `tests/node/water-places.mjs`), and on both
sides of ±180° and of inner edges from both tiles. Both tests take the folder of the tiles from
`EARTHLIVE_DETAIL_TILES` and are not in the gate, which has no real pack. `kpackagetool6` then installs the
wallpaper and the pack, and after each step `tests/pack/tst_detailpack.qml` looks for the pack with
`StandardPaths.locate` and reads the folder with the package's `DetailFolder.qml`: the pack is found after the
installation, after an upgrade and after a removal and new installation of the wallpaper, and after an upgrade
of the pack; it is gone after its removal, which leaves the wallpaper installed. Last, the unpacked folder is
found in a system data directory, the flake output's case.

Gate step (l), `tools/detail-pack-test.sh`, does the same without NASA's files: it assembles a pack from the
264×264 tiles of `tests/render/detail-fixtures.mjs` with `tools/detail-pack.sh` and checks it,
and requires that the check refuses a second one whose night tiles are BC1 and says so.
It then runs `tests/pack/tst_packwallpaper.qml`, a `WallpaperView` in the environment of the
[render tests](#headless-rendering), once per state of the pack, each in a process and a scratch data directory of its own, because QML can
neither write nor delete files: installed for the user (in a folder named `d #?%41%é`, with characters that mean something
in a URL) and in a system folder only, the ground has
the tile's colour, and with `DetailTiles` false it is, once the fine relief picture is back, the picture of a wallpaper without tiles; not installed, or of another format, that
picture and no message; incomplete, that picture and one warning, repeated only by switching off and on; and removed while
it is shown (by the loopback server), the window stays and the next one shows the 8K maps.
`tests/node/detailtiles.test.mjs` tests the cutting and encoding on generated maps: the places of the pixels and of the
water, gutters and ±180° included, the two formats, and that the water changes nothing in the city lights.

## Plasma hosts

`main.qml` is loaded only by a real host of the wallpaper. Gate step (m), `tools/plasma-host-test.sh`, therefore installs
`build/package` with `kpackagetool6` into scratch data directories and runs it in both hosts, without a display:
plasmashell with two screens, `A` and `B`, and the lock screen's greeter (`kscreenlocker_greet --testing`). It passes when

- every screen has logged a line of the [frame counter](pacing.md#frame-counter), which shows that the wallpaper
  runs there. A greeter whose wallpaper does not load crashes without a message;
- no other message in a host's log names a file of the package: no QML error, no failing binding, no warning;
- neither host ended by itself or had to be killed;
- in the picture of plasmashell the [info line](settings.md#info-line) is found on both screens and the panel on `A`; the
  line on `A` lies above the panel, and the line on `B`, which has no panel, 32 px from the left and 28 px above the bottom;
- in a second picture, after a desktop script has moved the panel of the running plasmashell to the left edge and switched
  its floating off, the line on `A` is as low as on `B` and begins 32 px to the right of the panel.

plasmashell makes the panel itself: its default one, at the bottom and floating, on its first screen. Without a window
manager the panel's window is drawn only about 145 px long; its place and thickness are right. The check finds the line
and the panel by their bright rows and columns (`spans` in `tools/plasma-host-test.sh`) and prints where they are. For
the panel at the bottom it reads only columns to the left of the line's text, because a row of letters can be as bright
as the panel.

Messages of the hosts about services that are not there (KWin, the portal, the global shortcuts, KIO) are ignored. The
counter writes its first line after a minute, so the check takes a little more than that; a host whose wallpaper does not
run is given up after 240 s.

```sh
nix develop --command bash -c 'tools/build.sh && tools/plasma-host-test.sh'         # the check
nix develop --command bash -c 'tools/build.sh && tools/plasma-host.sh desktop 30'   # one host, for 30 s
nix develop --command bash -c 'tools/build.sh && tools/plasma-host.sh lockscreen 30'
nix develop --command bash -c 'tools/build.sh && tools/plasma-host.sh desktop --then "panels()[0].height = 90" 30'
```

Each host writes its log to `build/plasma-host/<host>.log` and, at the end, a picture of its display to
`build/plasma-host/<host>.png`, with `desktop` or `lockscreen` for `<host>`. The greeter's window does not fill the
display, because no window manager enlarges it.

`--then <desktop script>` changes the running desktop after that picture: plasmashell evaluates the script (Plasma's
desktop scripting), and a second picture, `build/plasma-host/desktop-then.png`, is taken 5 s later. With
`--then-until <command>` pictures are taken until the command succeeds for one, for at most 60 s; bash runs it with the
picture's path as `$1`. The check uses this because on a loaded computer the change can take longer to be drawn.

`tools/plasma-host.sh` runs the wallpaper with the default settings except for the frame counter and the info line, which are on,
and the four that would ask remote servers (`Clouds=bundled`, `SunLiveImage=false`, `Auroras=false`, `Iss=false`). A proxy that
refuses every connection keeps a package offline that does not read them. Further arguments `<Entry>=<value>`, named as in
`contents/config/main.xml`, set other entries and override these, for example
`tools/plasma-host.sh desktop 30 Body=moon`. With any such argument the hosts run without that proxy, so a run
that switches a live source on or selects an ISS view sends requests to the real servers.

The hosts, a session bus and `xrandr` come from `flake.nix`, which also builds the shim
`tools/plasma-host/output-order.cpp`, preloaded into plasmashell. It replaces the class `OutputOrderWatcher` of
libkworkspace, which learns the order of the screens from KWin through Wayland; plasmashell shows no desktop until that
order names every screen, and the shim gives the order in which Qt lists them. The shim is
compiled against the header of the pinned plasma-workspace, so when `flake.lock` is updated it must follow changes of
that class: a changed interface fails the build, and a shim that plasmashell does not use fails the check with
"plasmashell did not show two desktops".

What the hosts do not show, and what stays with the [checks on real hardware](hardware-checklist.md): a Wayland session,
KWin, a real lock that a password opens, real graphics drivers, and the default settings with their live data. That page holds the outcomes of
one Nvidia card under OpenGL ES and one AMD card under OpenGL and Vulkan; Intel and two screens are open.

## Continuous integration

GitHub Actions runs two workflows. Neither contains project logic: both call the flake.

- **`.github/workflows/ci.yml`** runs the gate, `nix develop --command tools/verify.sh`, on pushes
  to `main`, on pull requests and on manual dispatch. Its token is read-only, and a newer run on the
  same branch or pull request cancels the one in progress.
- **`.github/workflows/release.yml`** runs on a tag `v<Version>`, where `<Version>` must equal
  `KPlugin.Version` in `package/metadata.json`; otherwise the run fails. It runs
  `nix build .#release` and attaches the tarball and its `.sha256` to the GitHub release for the
  tag, creating the release when it does not exist. Only the publishing job holds
  `contents: write`; the build job is read-only.

The gate runs on a standard hosted runner (`ubuntu-latest` for a public repository: 4 CPUs, 16 GB;
the job log does not print the count), where the concurrent steps load every CPU. To reproduce that
load locally, run the gate under a CPU limit, for example
`taskset -c 0,1 nix develop --command tools/verify.sh`; Mesa llvmpipe sizes its thread pool from the
CPU affinity, so it starts one render thread per allowed CPU there. Exporting
`QT_LOGGING_RULES=qt.scenegraph.time.renderloop=true` before the gate makes the scene graph log, per
frame, the render thread's time for it and how long the GUI thread was blocked for its sync; the
pacing script's log checks still pass with it. QtTest stops printing a test file's messages after
its 2000th (`qmltestrunner -maxwarnings`), which these lines reach within a few test functions; to
keep the rest of a file's log, put a scratch `qmltestrunner` wrapper that adds `-maxwarnings 0`
ahead of the real one on `PATH` inside `nix develop`.

The runner's time zone is UTC, to which no city belongs, so a [Plasma host](#plasma-hosts) shows the
[default place](place.md) Prague Castle there, and another place on a computer whose time zone has a city. `TZ=UTC`
before the command of step (m) gives the runner's info line. The pacing, settings and detail pack scripts set
`TZ=UTC` themselves.

Heavier load comes from a second gate running unconstrained beside the constrained one: copy the tree without `build/` and `.scratch/` into the scratch directory (for
example `git archive HEAD | tar -x -C .scratch/<name>/load`) and run
`while :; do nix develop --command .scratch/<name>/load/tools/verify.sh; done` there while the
worktree's gate runs under `taskset -c 0,1`; two gates in one tree would share `build/`. With
`QT_MESSAGE_PATTERN='%{time process} %{category}: %{message}'` exported as well, every render-loop
line and every `console.log` line carries the process time in seconds, and the pacing and render
scripts' log checks still pass. A render-loop line `frame rendered in <n>ms, sync=…, render=…,
swap=…` ends a frame that started `<n>` ms earlier, and `Frame prepared, …, blockedForSync=<n> ms`
ends a GUI-thread sync that waited `<n>` ms for the render thread. A counted window whose deficit
comes from a frame in flight at its start shows a frame that started before the window and ended
inside it, and a sync block across the window's start, often of seconds (the first frame drawing
newly loaded maps or text); the deficit sits at the window's start. Starvation shows no such frame:
the window starts with nothing in flight, and long frames, long sync blocks or gaps between the
scheduler's updates spread over the window. The gaps come first: a GUI thread that gets the CPU late fires the
redraw timer late and takes longer for each update, so a 100 ms interval becomes 140 ms while the frames still take less
than 100 ms each. A count over real time falls short then although every update is made and drawn, so a test follows a
number of updates instead ([pacing.md](pacing.md#following-updates)).

A long frame in flight can also be the first one that uses a shader: llvmpipe compiles it on the CPU while the frame
waits, and the time shows in the frame's `swap=` part. The first test case that uses the shader in a process has such
a frame, and so has every case that first gives one of the shader's samplers another kind of map, for example an ordinary
picture instead of a packed pyramid, because llvmpipe compiles the shader again for the sampler's other filtering.

To load a single process far more than a second gate does, run many copies of one script on the same two CPUs. Give
each copy its own tree with `build/package`, for example 14 trees made with
`git archive HEAD | tar -x -C .scratch/<name>/<n>`, and start
`taskset -c 0,1 .scratch/<name>/<n>/tools/readme-pictures.sh` in all of them at the same time inside `nix develop`.
A frame that needs 3 s of CPU time on one thread then takes about 30 s.

The hosted runner's load on single pacing files is reproduced with 6 such trees, each running
`tools/pacing-test.sh tests/pacing/tst_skylabels.qml tests/pacing/tst_pacing.qml`, beside busy loops
(`while :; do :; done`), all on the same two CPUs. The measure is the first drain in the log of `tst_skylabels.qml`
(`drained <n> frames in <ms> ms`), which holds the frame that compiles the shaders. With four pacing files in each tree it
takes 14 to 18 s beside 6 busy loops, a load like that of a slow hosted runner, and 28 to 30 s beside 24; change their
number until it matches the runner's log.

To see how often a test fails in the gate, run whole gates at a chosen load. Give each its own tree
(`git archive HEAD | tar -x -C .scratch/<name>/<n>`) and its own pair of CPUs
(`taskset -c 2,3 nix develop --command .scratch/<name>/<n>/tools/verify.sh`); several can run at once on separate pairs as
far as memory allows. Busy loops on the same pair raise the load. They make the render step, the longest, slower than
the steps (h) and (i), so loops that end once `build/gate/h.status` and `i.status` exist load those two
steps more at the same duration of the gate. The measures are the duration of the gate and the updates per second in the
pacing logs: with six gates at once on six pairs of the 16-CPU development host, a gate without loops took 806 to 911 s and
`tst_maxquality.qml` logged 120 updates of the orbit with the switch on in 2.2 to 2.3 s; with 16 loops on each pair a gate took 1276 to 1319 s and
those updates 2.4 to 3.1 s. Gates of one load may run together, gates of two loads may not: the loops of the one slow the
other beyond its own range. Start each run with `setsid`, limit every loop with `timeout`, and stop the run by its own session
(`pkill -s <id>`), never by a name pattern: gates of other worktrees have the same names. On such a machine the
GUI thread also gets fewer animation ticks, and Qt runs its worker script thread, which has the lowest priority, seconds
late.

Merges happen on the development host and are pushed to GitHub afterwards, so CI reports on `main`
after the push; it does not gate merges. The badge in `README.md` shows the latest result on
`main`.

Every action is pinned to a full commit SHA, with its release tag in a trailing comment
(`uses: owner/repo@<sha> # vX.Y.Z`). To update a pin, resolve the new tag's commit with
`git ls-remote --tags https://github.com/<owner>/<repo>`: use the peeled `refs/tags/<tag>^{}` line
when the tag is annotated, otherwise the tag's own line.

## Generated directories

- `build/package/`: the assembled package with compiled shaders.
- `build/render/`: the render tests' grabs, logs (`render.log`, `xvfb.log`), difference masks and
  `fixtures/`.
- `build/gate/`: the gate's log of each step after (a) (`<step>.log`, for example `h.log`) and its
  exit status and duration (`<step>.status`).
- `build/pacing/`: the pacing tests' logs, one per test file (`<file>.log` and `<file>-xvfb.log`, for
  example `tst_flight.log`), and `fixtures/`.
- `build/clouds/`: the live-cloud tests' logs (`clouds.log`, `server.log`, `xvfb.log`), the
  generated `server.mjs` with the loopback server's address, and `fixtures/`.
- `build/settings/`: the settings tests' logs (`settings.log`, `translation.log` and their Xvfb
  logs, and those of the `detail-pack-*` passes), the translation template, the pseudo catalog, the detail pack's states
  (`detail-pack/`), the stand-in `bin/xdg-open` with the addresses it was given (`opened-addresses.txt`), and the loopback
  server's log and address.
- `build/screenshots/`: the screenshots of the settings page's sections and of the wallpaper with the
  info line.
- `build/i18n/`: the translation template `tools/extract-messages.sh` writes by default.
- `build/readme-pictures/`: the README pictures as generated (`raw/*.png` and the JPEGs), the test log
  (`readme-pictures.log`) and `xvfb.log`.
- `build/release-stage/`: the files `tools/release-tarball.sh` packs into the tarball.
- `build/detail-pack/`: the small detail pack of gate step (l), the generated tiles it is made of, and the logs of the
  wallpaper with it (`wallpaper/`).
- `build/plasma-host/`: the logs and pictures of the Plasma hosts (`desktop.log`, `desktop.png`, `desktop-then.png`, `lockscreen.log`,
  `lockscreen.png`) and, from gate step (m), the output of the script that ran each (`<host>.run.log`).
- `build/scratch/`: `HOME` and the XDG directories used by the gate and its steps, the render,
  pacing (one per test file), live-cloud and settings tests, the README pictures, the release tarball check, the detail pack check and the Plasma hosts (`plasma-host-desktop/`, `plasma-host-lockscreen/`), so Qt caches and the `kpackagetool6` test installs stay inside the
  repository, the fixture trees of `tests/node/measure.test.mjs`, the sample modules
  `tests/node/geonames.test.mjs` writes and the translation template `tests/node/sky.labels.test.mjs`
  writes (`node-sky/`).
- `result`: the `nix build` output link.
- `.scratch/earth-maps/`: NASA's two files `tools/build-earth-maps.sh` and `tools/build-detail-pack.sh` download, and the
  resized maps before compression.
- `.scratch/detail-pack/`: the detail pack `tools/build-detail-pack.sh` builds.
- `.scratch/textures/`: the texture sources `tools/build-textures.sh` downloads.
- `.scratch/water-map/`: the sources `tools/build-water-map.sh` downloads (`sources/`), its link to the detail pack
  (`detail-pack`) and its intermediate files (`intermediate/`), 4 GB together.
- `.scratch/geonames/`: the GeoNames dump `tools/build-places.mjs` downloads.
- `.scratch/sky/`: the night-sky sources `tools/build-sky.sh` and `tools/sky-reference.sh` download,
  the partial clones they read them from and their staging directories.

All of them are git-ignored.
