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
`kpackagetool6`, the Plasma, Kirigami, KCMUtils and KSvg QML modules, Mesa (llvmpipe), Xvfb
(`xvfb-run`), `glxinfo`, ImageMagick (`magick`) and Node.js. It also sets the environment the gate
relies on: `QML_IMPORT_PATH` and `QT_PLUGIN_PATH` for those modules, the Mesa/glvnd variables that
select llvmpipe, `QSG_RHI_BACKEND=opengl` and `LANG=C.UTF-8`. The dev shell and the gate check
share one tool list and one environment in `flake.nix`.

Any command can run in the shell without entering it: `nix develop --command <command>`.

## Verification gate

```sh
nix develop --command tools/verify.sh
```

Every change must pass the gate. It runs, in order, and stops at the first failure:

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
  `RedrawScheduler.qml`, `CloudLayer.qml`, `DefaultPlace.qml`, `TimeZoneSource.qml`,
  `PlaceReadings.qml`), the astronomy, camera, pacing, clouds, config, flight, place and city-search
  modules, the two data files (`contents/data/cities.mjs`, `contents/data/default-places.mjs`), the
  day map, the night map, the normal-specular map, the bundled cloud map and one `.qsb` per shader
  source.
- **(e) Render:** `tools/render-test.sh`, the headless render tests described below.
- **(f) Node tests:** `node --test` over `tests/node/**/*.test.mjs`.
- **(g) QML tests:** `qmltestrunner -input tests/qml` with `QT_QPA_PLATFORM=offscreen`. These tests
  are non-visual, so the offscreen platform suffices. A failing test and a test file that does not
  load (for example a broken import) both fail the step.
- **(h) Pacing:** `tools/pacing-test.sh`, the headless pacing tests described below.
- **(i) Live clouds:** `tools/clouds-test.sh`, the live-cloud tests against a loopback server
  described below.

The gate ends with `gate: PASS (<seconds>s)`. It reads the working tree directly, including files
not yet tracked by git, writes only below `build/`, and needs no network access once the dev shell
is realised: the live-cloud tests talk only to a server on 127.0.0.1 that the gate starts itself, and
every other view in the tests has its cloud mode set to `off`, so no test can reach the real cloud
server.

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
- **GLSL 100 es** for OpenGL ES contexts.

The globe shader samples with `textureLod`, which the GLSL 120 variant expresses with
`GL_ARB_shader_texture_lod` and the GLSL 100 es variant with `GL_EXT_shader_texture_lod`
(`qsb --dump build/package/contents/shaders/earth.frag.qsb` shows each variant).

HLSL and MSL are not generated because Plasma runs on Linux only. Vertex shaders are also compiled
with `-b` so they work with Qt Quick batching.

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

`tools/render-test.sh`, `tools/pacing-test.sh` and `tools/clouds-test.sh` start the display with
`xvfb-run --auto-display`: the X server picks a free display number itself, so gate runs in several
worktrees at the same time each get their own display. In each script the renderer probe and the
tests share that one display, and the script prints it as `render-test: display :<N>`,
`pacing-test: display :<N>` or `clouds-test: display :<N>`. Xvfb's output is kept in
`build/render/xvfb.log`, `build/pacing/xvfb.log` or `build/clouds/xvfb.log` and printed when the run
fails; its `xkbcomp` keysym warnings are harmless.

`tools/render-test.sh` checks that the Xvfb display uses llvmpipe, generates the fixture maps in
`build/render/fixtures/` with ImageMagick, and runs `tests/render/tst_earthview.qml`:

- day maps: `grey.png`, uniform mid-grey; `quadrants.png`, red north-west, green north-east, blue
  south-west, yellow south-east; `polar.png`, a red band north of 78.75° over blue;
- night maps: `night-black.png`, uniform black (no city lights); `night-grey.png`, a uniform grey
  that passes the lights threshold, so the whole night side is lit;
- normal-specular maps: `flat.png` (normal x and y at 0.5, no ocean); `ocean.png`, the same flat
  map all ocean; `no-ocean.png`, the shipped map with its ocean mask (blue channel) cleared;
- cloud maps: `clouds-none.png` (no cover), `clouds-full.png` (full cover) and `clouds-patch.png`
  (4096×2048, a white patch over longitude 10.02° to 14.06° east and latitude 2.02° south to 2.02°
  north on black).

The test loads `build/package/contents/ui/EarthView.qml` and imports `camera.mjs` and
`astronomy.mjs` from the same assembled package. Every case renders in a 16:9 landscape frame
(320×180) and a 9:16 portrait frame (180×320). A test can replace any of the three textures through
the source of the `Image` items `dayMapImage`, `nightMapImage` and `normalSpecularImage`, and the
cloud map through the view's `bundledCloudMap` with `cloudMode: "bundled"` (every view has
`cloudMode: "off"` otherwise); for each view it waits until every texture (or its fixture) and the
cloud map are loaded, the view is `ready` and two frames have been rendered, then reads the grab. The reference cases save their grabs as `build/render/<case>-<orientation>.png`; the
assertion tests check rendered pixels against `camera.mjs` and `astronomy.mjs`. The cases and
assertions are listed in [renderer.md](renderer.md#render-tests).

The script then compares every grab with `tests/render/reference/<case>-<orientation>.png`: the
sizes must match, and at most 0.5 % of the pixels may differ by more than 2 % in any channel. A
reference without a grab and a grab without a reference both fail. On failure it leaves a
difference mask in `build/render/<case>-<orientation>.diff.png`.

To regenerate the references after an intended visual change:

```sh
nix develop --command tools/render-test.sh --update-reference
```

This replaces every reference image with the fresh grabs; restore the references of cases whose
picture did not change on purpose (`git checkout -- tests/render/reference/<file>`), so their bytes
stay as they were. Look at each new image before committing it: the globe where the case expects it, terminator and twilight where the Sun puts them, city lights
only on the night side and fading through the transition without faint-terrain speckle, the glint
only on oceans, the blue rim haze on the lit limb, the glow ring blue over the day side, warm at the
terminator and dark over the night side, no line at the ±180° meridian (day, night and relief) or
spot at the pole, and the whole globe inside the portrait Whole Earth and Far Out frames. An
all-black or uniform image means rendering failed.

## Pacing tests

The redraw scheduler and the motion modes are described in [pacing.md](pacing.md). Their tests:

- `tests/node/pacing.test.mjs` tests `package/contents/ui/pacing.mjs` in Node (gate step (f)).
- `tools/pacing-test.sh` runs `tests/pacing/` with `qmltestrunner` in the render test's environment
  (xcb on `xvfb-run --auto-display`, the OpenGL RHI, Mesa llvmpipe, checked with `glxinfo`), logs
  the scene graph setup (`QSG_INFO=1`), generates its fixtures in `build/pacing/fixtures/` (the
  grey day map, the black night map and the flat normal-specular map of the render tests, and
  `night-swap.png`, loaded only by the texture-load redraw test) and fails on a failing or skipped test and on a test file that does not
  load. The tests count frames
  with a `SignalSpy` on the window's `frameSwapped`, so they need a real scene graph: the
  `offscreen` platform does not work for them either. The full run takes about two minutes because
  it counts frames over real time and waits for camera flights to settle.
- `tests/pacing/tst_flight.qml` flies an `EarthView` with a frozen clock and counts the flight's
  scheduler updates and frames ([camera.md](camera.md#tests)); `tests/pacing/tst_wallpaperview.qml`
  loads `WallpaperView.qml` with plain JavaScript objects as configuration (chosen and default place,
  hostile values, fine-tuning). Both run in the same `tools/pacing-test.sh` run.
- `tests/node/measure.test.mjs` runs `tools/measure.sh` against fixture `/proc` and `/sys` trees
  in `build/scratch/measure-test/` with stub `nvidia-smi` and `journalctl` commands (gate step (f)).

`EarthView` has inputs for tests that the wallpaper leaves at their defaults:

- `clockStart` (ms since the Unix epoch) sets the instant the scheduler's clock shows, and
  `timeScale` (simulated seconds per real second) warps it: the pacing tests simulate minutes in
  seconds, and a render test pins an instant with `motion: "fixed"`, `timeScale: 0` and
  `clockStart`.
- `pixelWidth`/`pixelHeight` override the size in device pixels used for pacing, so a small test
  window paces like a large screen.
- `debugLogPeriodMs` shortens the frame counter's log period.
- `cloudMode` is set to `off` in the render and pacing tests (the bundled clouds where a render case
  selects them); `bundledCloudMap`, `liveCloudsBaseUrl`, `liveCloudCheckOffsetMs` and
  `liveCloudRequestTimeoutMs` are the live-cloud tests' inputs (below).

## Live-cloud tests

The cloud modes and the live-cloud fetch policy are described in [clouds.md](clouds.md). Their
tests:

- `tests/node/clouds.test.mjs` tests `package/contents/ui/clouds.mjs` in Node (gate step (f)): the
  policy and the hub with fake views on a simulated clock, including the worst-case requests and
  bytes per day.
- `tools/clouds-test.sh` (gate step (i)) runs `tests/clouds/tst_liveclouds.qml` with
  `qmltestrunner` in the render test's environment (xcb on `xvfb-run --auto-display`, the OpenGL
  RHI, Mesa llvmpipe, checked with `glxinfo`). It generates its fixtures in `build/clouds/fixtures/`
  with ImageMagick (two distinct small greyscale JPEG cloud maps, `map1.jpg` and `map2.jpg`, a file
  that is not an image, `garbage.jpg`, and the grey day map, black night map and flat
  normal-specular map), starts the loopback server `tests/clouds/server.mjs` on 127.0.0.1 with a
  port the system picks, writes its address to `build/clouds/server.mjs` for the test to import, and
  stops the server on every exit path. The server refuses to serve on anything but 127.0.0.1. It
  stands in for the live cloud server under per-test path prefixes: `HEAD` and `GET`
  `/<prefix>/images/<resolution>/clouds.jpg`, with each prefix's behaviour (ETag, HTTP status, no
  answer, delay, which body) set by `POST /_control/<prefix>` and its request log read by
  `GET /_log/<prefix>`. Each test case uses its own prefix as the views' `liveCloudsBaseUrl`, so the
  hub's state for its URLs is its own. The views' clocks stand still (`timeScale` 0) and the cases
  move them by setting `clockStart`; a fixed `liveCloudCheckOffsetMs` puts the checks at known
  times, and a short `liveCloudRequestTimeoutMs` makes a request that is never answered fail
  quickly. One case runs the clock fast to exercise the real check timer. The script fails on a
  failing, erroring or skipped test, on a test file that does not load, and when a request target
  with a URL fragment reached the server (the ETag travels only in the image cache key's fragment);
  the test's `cleanupTestCase` checks that every request of the hub went to the loopback server.
  Logs are kept in `build/clouds/` (`clouds.log`, `server.log`, `xvfb.log`).

Measuring the cost on real hardware is described in [measurement.md](measurement.md).

## Renderer

The globe renderer (`EarthView.qml`, `camera.mjs`, `shaders/earth.frag`) is described in
[renderer.md](renderer.md): coordinate conventions, the camera model and its orientation rule,
colour handling, filtering and samples per pixel, shading, the cloud layer, the atmosphere glow,
extension points, the textures and their GPU memory, and the render cases.

## Configuration, flights and place

`main.qml` is a thin `WallpaperItem` that hands its configuration map to `WallpaperView.qml`.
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
them and [`CREDITS.md`](../CREDITS.md) credits each file. They are produced from Earth Now's
texture files at a pinned commit by:

```sh
nix develop --command tools/build-textures.sh
```

The script needs network access (git comes from the host). It downloads into the git-ignored
`.scratch/textures/`, verifies the sources' SHA-256 values and writes the outputs; running it again
must give byte-identical files. Commit the outputs, never the downloads. A new file in the texture
directory needs its row in `CREDITS.md`, or gate step (b) fails.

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

## Astronomy module

`package/contents/ui/astronomy.mjs` computes, for a given instant, the sub-solar point
(`subsolarOfDate`, latitude and east-positive longitude in degrees, longitude in [−180, 180)) and
Greenwich mean sidereal time (`gmstDegOfDate`, degrees in [0, 360)), and converts latitude/longitude
to a unit direction in the Earth-fixed frame (`latLonToVec`). It also exports the time helpers
`daysSinceJ2000` and `julianCenturiesSinceJ2000`, the angle helpers `wrap180` and `wrap360`, and
its constants. The formulas are ported from Earth Now's `web/planets.js` and `latLonToVec` in
`web/index.html` (see `reference/earth-now/`) with the same names, constants and order of
arithmetic; the file's header carries the attribution.

### Module form

The module is an ECMAScript module with the `.mjs` extension, so the same file is imported by both
runtimes without a build step or a loader:

- QML: `import "astronomy.mjs" as Astronomy` (the path is relative to the importing `.qml` file),
  then `Astronomy.subsolarOfDate(time)`.
- Node: `import * as astronomy from "<path>/package/contents/ui/astronomy.mjs"`; Node loads `.mjs`
  as an ECMAScript module without a `package.json`.

A QML `.pragma library` script is not used because Node can neither parse the `.pragma library`
line nor obtain exports from such a script. The file stays self-contained: no imports of other
files, no top-level `await`, no `import.meta`. The Moon, planets and the ISS, when added, go into
the marked section of `astronomy.mjs` and reuse its time and angle helpers.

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

### Tests

The gate runs all astronomy tests (steps (f) and (g)). To run them on their own in the dev shell:

```sh
node --test 'tests/node/**/*.test.mjs'
QT_QPA_PLATFORM=offscreen qmltestrunner -input tests/qml
```

- `tests/node/astronomy.upstream.test.mjs` compares the module with upstream's `planets.js` at 334
  fixed instants spread over seasons, times of day and the years 1800–2050 that upstream documents
  as valid. It loads the read-only snapshot `reference/earth-now/web/planets.js` by reading the
  file and importing its source through a `data:text/javascript` URL; nothing is copied or
  modified. Latitude, longitude and sidereal time must agree within 1e-6° (longitude and sidereal
  time compared modulo 360°). 1e-6° is about 0.1 m on the Earth's surface, far below one pixel in
  any view, and well above double-precision rounding of the largest intermediate value (the GMST
  hour term reaches about 1.8e6 hours in 1800, where one rounding step is about 3.5e-9°); a
  difference in the formulas, such as a dropped term, exceeds it by orders of magnitude.
- `tests/node/astronomy.events.test.mjs` checks the module against known events independently of
  upstream: sidereal time at J2000.0, the sub-solar latitude at equinoxes and solstices, the
  sub-solar longitude at 12:00 UTC against the equation of time, the east-positive longitude
  convention, the `latLonToVec` frame, input handling and that no function reads the clock.
- `tests/qml/tst_astronomy.qml` imports the module from QML and checks that Qt Quick evaluates it to
  the values Node gives.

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
install, show and remove it in a scratch data directory. `nix flake check` builds and checks it as
`checks.release`.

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
- `build/pacing/`: the pacing tests' logs (`pacing.log`, `xvfb.log`) and `fixtures/`.
- `build/clouds/`: the live-cloud tests' logs (`clouds.log`, `server.log`, `xvfb.log`), the
  generated `server.mjs` with the loopback server's address, and `fixtures/`.
- `build/release-stage/`: the files `tools/release-tarball.sh` packs into the tarball.
- `build/scratch/`: `HOME` and the XDG directories used by the gate, the render, pacing and
  live-cloud tests and the release tarball check, so Qt caches and the `kpackagetool6` test installs stay inside the
  repository, the fixture trees of `tests/node/measure.test.mjs` and the sample modules
  `tests/node/geonames.test.mjs` writes.
- `result`: the `nix build` output link.
- `.scratch/textures/`: the texture sources `tools/build-textures.sh` downloads.
- `.scratch/geonames/`: the GeoNames dump `tools/build-places.mjs` downloads.

All of them are git-ignored.
