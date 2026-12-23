# Decisions

The confirmed decisions for Earth Live. All work in this repository follows them.

## Form

Earth Live is a Plasma 6 wallpaper plugin (KPackage type `Plasma/Wallpaper`). Its display name is
"Earth Live" and its plugin id is `io.github.m5x.earthlive`. The repository and the README title
are "KDE Earth Live Wallpaper".

## Implementation

Pure QML + GLSL. No native code: no C++, no Rust, no QtWebEngine, and no embedding of the upstream
web page.

## Primary goal

Efficiency: as little GPU, CPU, memory and battery as possible. The frame rate follows the actual
motion, and rendering pauses fully when nothing is visible.

## Target

NixOS unstable, Plasma 6.8 or higher, Wayland, AMD and Nvidia GPUs.

The look and the power use are checked on two 3840×2160 screens, one in landscape and one in
portrait. Plasma runs one wallpaper instance per screen, so memory budgets are per screen.

## Rendering

The globe is one fragment shader on a `ShaderEffect` sized to its bounding box: it intersects the
view ray with the sphere and composes surface, clouds, atmosphere and the auroras in a single pass,
with no `ShaderEffectSource` or render target for the auroras. The night sky (the stars, the Milky
Way and the constellation figures) is drawn by additional `ShaderEffect` items over the whole view;
the stars are mesh quads placed from a data texture and added over the globe. The constellation names
and the deep-sky objects' symbols are Qt Quick `Text` and `Shape` items.
Another body (the Moon, a planet or the Sun) is drawn by a body shader next to the globe's, one
`ShaderEffect` per shown body sized to its bounding box, with Saturn's rings and the halo in the same
pass ([Planets and Moon](#planets-and-moon)). The model of the ISS is a mesh drawn by one opaque
`ShaderEffect` that reads its triangles from a data texture, in its own layer with depth buffer and 4
samples. That layer is the wallpaper's only render target and exists only in the two ISS views. No Qt
Quick 3D.

The Earth's size is defined relative to half of the shorter screen side, and the field of view
applies to the shorter side, so a view shows the same globe with the same perspective on landscape
and portrait screens. On a landscape screen the framing is identical to upstream's, which sizes the
Earth by the screen height. Both orientations are first-class.

## Shaders

`.qsb` files are build products (of the flake, the dev script and the release tarball) and are not
committed.

## Toolchain

A Nix dev shell from the repository's flake provides Qt, `qsb`, `kpackagetool6` and the test tools
on the development VM. Nothing is installed with apt.

## Upstream reference

The text-only snapshot of Earth Now under [`reference/earth-now/`](../reference/earth-now/), described
in its [`SNAPSHOT.md`](../reference/earth-now/SNAPSHOT.md).

## Textures in v1

- 4K day map, 4K night lights, 2K normal + specular packed into one texture, 2K clouds.
- Stored in plain git.
- Budget: at most 125 MB of GPU memory per screen in views up to zoom 1.5, and at most 155 MB per
  screen in close views (zoom above 1.5), where the live cloud map is 4096×2048 (the two ISS views
  are close views with the 2048×1024 map). The night sky with the Milky Way map loaded counts toward
  them.
- 8K and Ultra belong to the last milestone.
- The Milky Way map is a BC1-compressed texture (KTX 1.1, no mipmaps); the other textures are
  uncompressed.
- The aurora texture counts toward both budgets.

## Live clouds

- Pure QML.
- A HEAD request reads the ETag, and the image is fetched only when it changed, at most once per
  3-hour window plus random jitter, and once more each time the user switches a view back to live
  clouds while it holds no live map and no failure backoff runs.
- Failures back off from 1 to 60 minutes while the bundled clouds are shown.
- The greyscale JPEG is used: 2K by default, 4K for close views.
- There is no disk cache across plasmashell restarts.
- A second host, NASA's Solar Dynamics Observatory (`sdo.gsfc.nasa.gov`), serves the Sun's live
  image. It follows these rules except where [Planets and Moon](#planets-and-moon) sets its own: one
  conditional GET instead of HEAD and GET, and its own check interval.
- A third host, NOAA's Space Weather Prediction Center (`services.swpc.noaa.gov`), serves the aurora
  forecast (`/json/ovation_aurora_latest.json`). It follows these rules except where
  [Auroras](#auroras) sets its own: one conditional GET per 30-minute window instead of HEAD and GET,
  the request and its parsing in a `WorkerScript`, and the auroras removed 30 minutes after the
  forecast's time.
- A fourth host, CelesTrak (`celestrak.org`), serves the orbit of the ISS
  (`/NORAD/elements/gp.php?CATNR=25544&FORMAT=CSV`). It follows these rules except where [ISS](#iss)
  sets its own: a plain GET per 12-hour window, because the server offers no validators, and no
  further request after two refusals in a row, as CelesTrak's usage policy asks.

## Bundled clouds

The bundled clouds do not drift: they stand still over the map.

## Your place

A bundled offline city list (GeoNames, CC BY 4.0, credited) with search, plus manual coordinates
and quick places. No network and no location service. The default place follows
[Defaults](#defaults).

Quick places (upstream's `Place.quick`; the South Pole mirrors upstream's North Pole):

| Quick place | Latitude | Longitude |
|---|---|---|
| Europe | 48° N | 12° E |
| North America | 40° N | 98° W |
| South America | 15° S | 60° W |
| Africa | 5° N | 20° E |
| Asia | 30° N | 95° E |
| Australia | 25° S | 134° E |
| North Pole | 80° N | 0° |
| South Pole | 80° S | 0° |

## Frame pacing

Redraws are triggered by a re-armed single-shot timer whose interval is the time until the image
moves one pixel, computed from wall-clock time. The night sky's motion enters this one-pixel rule
only while the view is dark (upstream's `dark > 0.01`); this choice is to be confirmed by measurement
on real hardware. The motions of [Planets and Moon](#planets-and-moon) enter the same rule: the solar
eclipse shadow's motion while an eclipse is in progress, the Moon's motion while the Moon is in frame
by day, and the bands of Jupiter and Saturn while their animation is on. The auroras do not move
between data updates and are no term of the rule: each new aurora forecast is shown by one redraw,
and its removal for staleness by one more. The ISS marker enters the rule with a step of 4 logical
pixels instead of one while it is in view; its ring does not move. In the two ISS views the ground
moves all the time; the interval is the time in which its fastest point in the frame moves one pixel.
The station's own picture is renewed when its arrays or its light have moved by one pixel. A
vsync-driven animation runs only during camera flights and setting changes.

## Pause

Pausing is built on the compositor stopping frame callbacks for covered, locked or sleeping
surfaces, plus every pause signal pure QML exposes (timer and network stop). Explicit detection of
maximized or fullscreen windows is added only if measurement on real hardware shows remaining cost.

## Verification gate

One command, and the same script runs in CI:

- shaders compile with `qsb`;
- `qmllint`;
- package metadata is valid and `kpackagetool6` installs into a scratch directory;
- astronomy tests in Node, including agreement with upstream's `planets.js` at fixed times;
- QML tests under `qmltestrunner`, including that Qt Quick loads the astronomy module and gets the
  same answers;
- render tests under Mesa software rendering against reference images at fixed time and view;
- pacing tests counting redraws per motion mode, and zero while paused;
- every shipped asset is listed in [`CREDITS.md`](../CREDITS.md).

## CI

GitHub Actions runs the gate on pushes to `main` and on pull requests, and builds the release
tarball on a tag. It reports; it does not gate merges.

## Publishing

Finished work is pushed to GitHub after each merge.

## Installation offered by the repository

A flake (package, dev shell, checks) and a release tarball installable with `kpackagetool6`.

## Scope of v1

Sunlight and twilight, city lights, atmosphere, live clouds with offline fallback, the five views
(Whole Earth, Close-up, Horizon, Side View, Far Out), your place, the motion modes (orbit, stay
above place, follow the sun), adaptive frame rate with pause, and a settings page showing the
EUMETSAT notice. The Moon's eclipse shadow belongs to the [Planets and Moon](#planets-and-moon)
milestone.

v1 also includes:

- an optional info line on the wallpaper showing the time and the sun's position;
- a "maximum quality" switch: 60 frames per second during motion;
- fine-tuning controls for zoom, pitch, heading, tilt, field of view and framing;
- use as the lock-screen wallpaper, supported and tested; the lock screen runs the wallpaper in its
  own process.

Saved custom views with names come after v1.

## Defaults

A fresh install starts with:

- Motion: stay above your place.
- View: Whole Earth.
- Place: derived offline from the system's region or time zone, with no network and no location
  service. When neither can be read, the place is Prague Castle, Czechia (50.09° N, 14.40° E).
- Clouds: live clouds on.
- Maximum frame rate: 30 frames per second, with the "maximum quality" switch off.
- Info line: off.
- Night sky (stars, Milky Way, Moon and planets): on.
- Constellations and deep-sky objects: off.
- Auroras: on (live from NOAA).
- ISS: off; its orbit switch on.

## Languages

v1 ships in English only. Every user-visible text is translatable, so translations are added
without code changes.

## Milestones after v1

In order:

1. Night sky and constellations
2. [Planets and Moon](#planets-and-moon)
3. [Auroras](#auroras)
4. [ISS](#iss)
5. 8K/Ultra detail

## Night sky

The decisions of the night-sky milestone. Upstream is Earth Now.

- **Rendering:** the globe shader and its item stay as they are. The stars, the Milky Way and the
  constellation figures are drawn by additional `ShaderEffect` items over the whole view; the names
  and the deep-sky symbols are `Text` and `Shape` items. Stars are mesh quads placed from a data
  texture and added over the globe. No Qt Quick 3D.
- **Frame pacing:** the sky's motion enters the one-pixel rule only while the view is dark
  (upstream's `dark > 0.01`). This choice is to be confirmed by measurement on real hardware. The
  Moon also enters the rule while it is in frame by day ([Planets and Moon](#planets-and-moon)).
- **Milky Way:** one BC1-compressed 4096×2048 map in a KTX 1.1 file, loaded when the view first gets
  dark and kept once loaded. The GPU memory budgets are 125 MB and 155 MB per screen. Loading on
  AMD and Nvidia is to be verified on real hardware.
- **Star positions:** stars stand at their true directions (at infinity), precessed to the date.
  Proper motion is applied when the data is derived: the shipped positions are at the epoch J2030.0
  in the J2000.0 equinox.
- **Star image:** a pixel-integrated Gaussian with a sigma of at least 0.7 px; the final value is
  set after viewing on the 4K screens. The star size follows the screen's device pixel ratio.
- **Exposure:** how many stars and how much Milky Way show follows upstream's rules.
- **Constellations and deep-sky objects:** figures, names and deep-sky objects follow upstream's
  placement rules. Latin constellation names are shown in capitals and deep-sky objects with their
  English common names, all translatable; designations (M57, NGC …) are not translated. Sizes
  follow the scale factor.
- **Settings:** a "Night sky" switch (stars and Milky Way, with the Moon and the planets of
  [Planets and Moon](#planets-and-moon)), on by default, and a
  "Show constellations & deep-sky objects" switch, off by default.
- **Data:** the Yale Bright Star Catalogue (Harvard TDC copy); d3-celestial (BSD 3-Clause) for the
  figures, names and deep-sky objects; the Milky Way derived from Earth Now's processed images of
  NASA SVS *Deep Star Maps 2020*.

## Planets and Moon

The decisions of the Planets and Moon milestone. Upstream is Earth Now.

- **Scope:** the solar eclipse's shadow on the Earth with a notice in the info line, the
  "Earth & Moon" view, the Moon and the seven planets as the wallpaper, the Sun with NASA's live SDO
  image, and the Moon and the planets in the night sky.
- **Order:** the astronomy, the eclipse, the Moon and the planets in the sky, Earth & Moon, the body
  shader and the body switch, the bodies as the wallpaper, the procedural Sun, the Sun's live image.
  Each part lands on its own.
- **Astronomy:** upstream's `planets.js` is ported for the Moon and the planets; the Moon's
  orientation adds the periodic terms of the IAU lunar rotation model. The eclipse shadow alone uses
  an improved model of positions: the lunar theory ELP/MPP02 cut at 0.02″, a 51-term VSOP87 Sun, ΔT,
  the shadow's axis through the Sun's centre and the WGS 84 ellipsoid. `subsolarOfDate`, which
  lights the Earth, stays upstream's.
- **Eclipse look:** the shadow follows upstream's shading. Martin confirms the look on the 4K
  screens.
- **Eclipse notice:** the info line shows a notice whenever a solar eclipse is in progress anywhere
  on the Earth.
- **Eclipse pacing:** the shadow's motion enters the one-pixel rule only while an eclipse is in
  progress.
- **Moon and planets in the sky:** they belong to the "Night sky" switch, and their names to the
  "Show constellations & deep-sky objects" switch. The Moon is drawn by day too; while it is in
  frame by day, its motion enters the one-pixel rule.
- **Earth & Moon:** a built-in view that places its own camera. Its side rule stays stable at full
  and new Moon: the camera's side is the ecliptic direction perpendicular to the Moon. On a
  portrait screen the view is fitted with north up. It is entered and left by a cut, without a
  flight.
- **Moon map:** the Moon map of the sky and of Earth & Moon is 1024×512 with mipmaps.
- **GPU memory:** the budgets of [Textures in v1](#textures-in-v1) hold for every part: at most
  125 MB per screen in views up to zoom 1.5 and at most 155 MB in close views.
- **Other bodies:** a body shader next to the Earth's draws them, one `ShaderEffect` per shown body
  sized to its bounding box, with Saturn's rings and the halo in the same pass. Only the shown
  body's maps are held; on a switch the Earth's maps are released before the body's maps are loaded.
- **Band animation:** the bands of Jupiter and Saturn move only when a setting asks for it, off by
  default; when on, they are paced by the one-pixel rule.
- **Planet rotation:** the light-time is applied in the motion "As seen from the Earth" only: there
  a body is turned as its light reaching the Earth shows it, in every other motion as it is at the
  instant.
- **Body textures:** Solar System Scope, CC BY 4.0, credited per file. The Moon, Mars, Jupiter and
  Saturn at 4096×2048; Mercury, Venus, Uranus and Neptune at 2048×1024.
- **The Sun:** a procedural Sun, with NASA's live SDO image as a setting that is on by default and
  loads only while the Sun is shown. The image is the 1024×1024 one, checked with one conditional
  GET per check interval; the interval is a setting with the default 30 minutes; the other rules
  are those of [Live clouds](#live-clouds). The lock screen shows the procedural Sun.

## Auroras

The decisions of the Auroras milestone. Upstream is Earth Now.

- **Scope:** the Earth's auroras from NOAA's OVATION forecast, drawn flat. The 3D curtains, the Kp
  text in the info line, and Jupiter's and Saturn's auroras are not part of it.
- **Rendering:** one more term of the globe shader (`earth.frag`); no `ShaderEffectSource`, no render
  target and no extra item.
- **Pacing:** the auroras stand still between data updates. Each committed forecast costs one redraw,
  and its removal for staleness one more; they add no term to the scheduler.
- **Data:** NOAA's Space Weather Prediction Center is the third network host
  ([Live clouds](#live-clouds)), with the file
  `https://services.swpc.noaa.gov/json/ovation_aurora_latest.json`. One conditional GET
  (`If-None-Match` and `If-Modified-Since`, each only when the server sent it; never a HEAD) per
  30-minute window aligned to UTC, at an offset drawn once per process; failures back off from 1 to
  60 minutes; a 120 s time limit; no disk cache. One agent per QML engine is shared by its views.
  Requests are made only while the Earth is shown with the auroras on and the view is not paused, and
  the request and its parsing run in a `WorkerScript` ([aurora-data.md](aurora-data.md)).
- **GPU memory:** the aurora texture counts toward both budgets of
  [Textures in v1](#textures-in-v1); the peak while a new forecast is committed is reported with the
  other transient peaks. The budgets do not change.
- **Default:** auroras on.
- **Look:** upstream's flat look, with three deviations: the pattern noise is periodic in magnetic
  longitude, longitudes are looked up at texel centres, and the pattern is frozen per file.
- **Staleness:** a forecast is drawn only while the scheduler's clock is at most 30 minutes past the
  file's `Forecast Time`.

## ISS

The decisions of the ISS milestone. Upstream is Earth Now.

- **Scope:** the station's live position; a marker with the label "ISS" and the orbit's path in every
  Earth view, Earth & Moon included; a 3D model with solar arrays that follow the Sun; the views "ISS
  Chase" and "Above the ISS"; the next visible pass over your place in the info line; the settings
  "Show the ISS (live position)" and "Show its orbit". Not part of it: an info line of the ISS views'
  own (height, speed, the place below), the Cupola's glow, and the station's shadow on itself.
- **Defaults:** "Show the ISS" off, so that no install contacts CelesTrak, the fourth network host, until the
  user switches it on or chooses an ISS view; "Show its orbit" on, so that one switch shows marker and path.
- **Position:** an own SGP4 for near-Earth orbits, without the deep-space part. The station stands
  over its geodetic latitude and longitude, so that it lies on the map ([iss.md](iss.md)).
- **Age limit:** elements more than 14 days from the instant shown are not used for the marker, the
  path and the pass text. There is no "stale" mark in between: with a network the elements are
  renewed twice a day.
- **Data:** CelesTrak (`celestrak.org`) is the fourth network host ([Live clouds](#live-clouds)), with
  the file `https://celestrak.org/NORAD/elements/gp.php?CATNR=25544&FORMAT=CSV`. One plain GET per
  12-hour window aligned to UTC, at an offset drawn once per process, never sooner than 2 hours after a
  success; no HEAD and no conditional headers, because the server offers no validators; a 30 s time
  limit. Without a connection and on a time-out the next attempt follows after 1, 2, 4 … 60 minutes.
  After any other status than 200, a changed `responseURL` or an unusable text there is no request for
  24 hours, and after a second refusal in a row none until the process restarts, with one
  `console.warn`. No disk cache.
- **Marker and path:** the marker moves in steps of 4 logical pixels (4 · `devicePixelRatio` device
  pixels) and enters the pacing only while it is shown; while it is hidden, the next base interval is
  searched in 8 steps for its appearance. Its ring stands still: no animation.
- **Model:** a mesh of at most 10922 triangles in one `ShaderEffect` (two items do not share a depth
  buffer) with `blending: false` and `cullMode: ShaderEffect.FrontFaceCulling`; a `GridMesh` of
  (3N − 1, 1) for N triangles; a table 2048 px wide with 12 RGB texels a triangle; a layer of a fixed
  rectangle with `layer.samples: 4`. No Qt Quick 3D. NASA's file is a mirror image of the station; the
  model corrects it (x negated), so port is port.
- **Refresh of the model's layer:** a change inside a layer costs a second window frame, so a new pose
  is drawn only when 2700 ms (ISS Chase) or 4700 ms (Above the ISS) of clock time have passed, or when
  the Sun's share on the station has changed by more than 0.02, always inside a scheduler update.
- **Views:** upstream's cameras with upstream's numbers, distances from the station. ISS Chase
  (`issChase`): 1150 km behind, 900 km above, 160 km to the right; it looks along the unit vector to
  the station + 0.32 forward + 0.1 up; field of view 50° across the shorter side; the model 4300 times
  its true size. Above the ISS (`issAbove`): 300 km behind, 2500 km above; it looks along down + 0.12
  forward, with forward up in the picture; field of view 40°; the model 3800 times its true size. The
  enlarged model is not true to life, and the views' help says so.
- **Pacing of the views:** the one-pixel rule for the fastest ground point of the frame, with no cap
  and no setting of its own. The stars, the Moon and an eclipse's shadow move slower than the ground
  and add no term. "Maximum quality" changes nothing there.
- **GPU memory:** the budgets of [Textures in v1](#textures-in-v1) do not change. The ISS views hold
  the 2048×1024 cloud map: a 4096×2048 map held on entering is released at once, and the bundled map is
  shown until the live 2048×1024 one arrives. The station's model is created only when no 4096×2048 map
  is held.
- **Without live elements:** the ISS views fly a fallback orbit, a constant in `iss.mjs` without drag,
  and the info line says "ISS: not the live position". It is used for nothing else: marker, path and
  pass text need live elements. It needs no refresh at a release.

## Distribution

Public repository under MIT, with upstream credited.
