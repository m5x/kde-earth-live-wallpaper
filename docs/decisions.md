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

A second shell of the flake, `.#water-map`, holds Python with numpy, SciPy, Pillow, GDAL and numba. It is only for rebuilding
the exact water map by hand ([development.md](development.md#the-exact-water-map)). Everything made from that map is made by
Node.js in the dev shell. The dev shell, the gate and CI have no Python.

## Upstream reference

The text-only snapshot of Earth Now under [`reference/earth-now/`](../reference/earth-now/), described
in its [`SNAPSHOT.md`](../reference/earth-now/SNAPSHOT.md).

## Textures in v1

- 8K day map, 8K night lights ([8K/Ultra detail](#8kultra-detail)), relief and water at 4096 texels round the globe in one
  texture, or at 1536 beside detail tiles, 2K bundled clouds.
- Stored in plain git.
- Budget: at most 125 MB of GPU memory per screen in views up to zoom 1.5, and at most 155 MB per
  screen in close views (zoom above 1.5), for what a view holds steadily. The night sky with the Milky Way map loaded counts toward them. The live cloud maps fit in because they are packed.
  The budget counts the textures' own bytes. What a driver takes beyond them is accepted for the two cards it was measured on, [Nvidia's GTX 1080](measurement.md#gpu-memory-on-nvidia)
  and [AMD's RX Vega 64](measurement.md#gpu-memory-on-amd): with everything switched on 175 to 188 and 199 to 203 MiB above the plain colour instead of 146.2.
- The day map, the night lights and the Milky Way map are BC1-compressed textures, the relief and water map is a BC3-compressed
  one (KTX 1.1 files, uploaded without mipmaps); the other textures are uncompressed.
- Live cloud maps reach the graphics card whole and packed: the rows within 67.5° of latitude, where the server's map has
  data, in three overlapping bands as the red, green and blue of one picture, with all mip levels. The shader mirrors and
  fades the rest as the server's map does. A file without the server's form is not packed but shown whole, decoded at
  4096×2048 at most ([renderer.md](renderer.md#textures)).
- The Sun is reflected where the water map says water: NASA's MODIS land-water mask of 2004 corrected by the day map, waters from
  50 km², rivers wherever the map holds them, 4096 texels round the globe together with the relief, and 13500 in the detail pack. Ice, salt and dry ground do
  not reflect, except in a strip of at most three texels of the 8K day map where snow or ice borders on water. A wrong place is corrected in the build of the map, never in the shader ([renderer.md](renderer.md#the-water-map)).
- The aurora texture counts toward both budgets.

## Live clouds

- Pure QML and JavaScript.
- One conditional GET (`If-None-Match` with the ETag, never a HEAD), at most once per 3-hour window plus random jitter, sent
  from a `WorkerScript`, which also packs the map. A server that ignores the condition and sends the version already known changes nothing.
- Failures back off from 1 to 60 minutes while the clouds shown stay, or the bundled clouds when there is no live map.
- The server's JPEG is used: 8K above zoom 1 (Side View, Close-up, Horizon and the two ISS views), 4K in all other views. The 8K map is
  fetched only while a view needs it.
- One switch, "Finest live clouds in close views", entry `FineClouds` (Bool, default `true`; only `false` is off): off, every view uses the 4K
  map, so the wallpaper downloads 11.6 instead of 40.0 MB a day and holds 33.9 MB less graphics memory per screen above zoom 1.
- One file for all screens of a process: while a view needs the 8K map, only that one is fetched, and the views up to zoom 1 show the
  same picture decoded at half its size. When the 8K map fails, they fetch their own. A paused view does not decide the file.
- A newer 4K picture is not replaced by an older 8K one: a view that comes to need the 8K map keeps its picture until the 8K map's own check, at its usual
  time, has brought a new version or confirmed the held one. The less detailed clouds can stay for up to most of a window; no request is added.
- A version of a file that can be neither packed nor shown is downloaded once and not again.
- The picture of a map is kept in main memory: a view that returns from another body, from Off or Built-in, or from another view shows it without a
  download.
- Nothing about the clouds changes on screen while the wallpaper is paused; the resume shows a new map or mode.
- Where its map is enlarged in both directions, the cloud layer is drawn through a cubic B-spline filter that fades in between
  1 and 2 pixels per texel, for the live and the bundled clouds alike. The cloud shadow and the cover over the lights and the
  glint keep the bilinear filter.
- There is no disk cache across plasmashell restarts, except for the orbit of the ISS ([ISS](#iss)).
- A second host, NASA's Solar Dynamics Observatory (`sdo.gsfc.nasa.gov`), serves the Sun's live
  image. It follows these rules except where [Planets and Moon](#planets-and-moon) sets its own: its own check interval, no `WorkerScript`, and no picture kept
  while the Sun is not shown.
- A third host, NOAA's Space Weather Prediction Center (`services.swpc.noaa.gov`), serves the aurora
  forecast (`/json/ovation_aurora_latest.json`). It follows these rules except where
  [Auroras](#auroras) sets its own: 30-minute windows, and the auroras removed 30 minutes after the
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

A flake (package, dev shell, checks) and a release tarball installable with `kpackagetool6`. The optional detail pack is a
KPackage of its own with its own GitHub release and its own flake output, `detail-pack`; the wallpaper never downloads it
([8K/Ultra detail](#8kultra-detail)).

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
- Finest live clouds in close views: on.
- Maximum frame rate: 30 frames per second, with the "maximum quality" switch off.
- Info line: off.
- Night sky (stars, Milky Way, Moon and planets): on.
- Constellations and deep-sky objects: off.
- Auroras: on (live from NOAA).
- ISS: on, with its orbit (live from CelesTrak).
- Full-resolution maps in close views (detail tiles): on, without effect until the detail pack is installed.

## Languages

v1 ships in English only. Every user-visible text is translatable, so translations are added
without code changes.

## Milestones after v1

In order:

1. Night sky and constellations
2. [Planets and Moon](#planets-and-moon)
3. [Auroras](#auroras)
4. [ISS](#iss)
5. [8K/Ultra detail](#8kultra-detail)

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
  dark and kept once loaded. The GPU memory budgets are 125 MB and 155 MB per screen. It loads on
  one Nvidia card (GTX 1080) under OpenGL ES and on one AMD card (RX Vega 64) under OpenGL and Vulkan.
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
- **Defaults:** "Show the ISS" on and "Show its orbit" on, so every install contacts CelesTrak, the fourth
  network host, while the Earth is shown.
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
  24 hours, and after a second refusal in a row none in this process, with one `console.warn`; a process
  started later asks again 7 days after that refusal at the earliest, once. The orbit outlives a restart: its
  nine numbers, the address, the last success and the last refusal with its count are kept in one small file in
  the state directory (`$XDG_STATE_HOME/io.github.m5x.earthlive/iss.ini`), written with `QtCore`'s `Settings`
  and never while the wallpaper is paused ([iss-data.md](iss-data.md#the-record)). The lock screen reads the same
  file and shows the station from it. There is no setting for it, and the file stays when the station is switched
  off or the wallpaper is removed.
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
  the packed 8192×4096 cloud map, as every view above zoom 1 does, and no map is released on entering. With everything held ISS
  Chase takes 141.1 MB and Above the ISS 127.2 MB, within the 155 MB of close views by 13.9 and 27.8 MB. The station's model is
  created by the update that shows the view; when that update releases detail tiles, by the next one, after the frame that has
  given them up, so that the tiles and the model are never held together.
- **Without live elements:** the ISS views fly a fallback orbit, a constant in `iss.mjs` without drag,
  and the info line says "ISS: not the live position". It is used for nothing else: marker, path and
  pass text need live elements. It needs no refresh at a release.

## 8K/Ultra detail

The decisions of the 8K/Ultra detail milestone. Upstream is Earth Now.

- **Scope:** the 8K day map and the 8K night lights for everyone, with no setting; NASA's
  full-resolution maps as tiles for close views, in an optional pack.
- **Map format:** both maps are packed BC1 pyramids in KTX 1.1 files of 8192×6144 pixels, level 0 on top and the
  levels 1 to 9 side by side below it: `day.ktx` in sRGB BC1 (`GL_COMPRESSED_SRGB_S3TC_DXT1_EXT`), which the GPU decodes,
  `night-linear.ktx` in linear light (`GL_COMPRESSED_RGB_S3TC_DXT1_EXT`). The shader picks the level itself. An 8K map
  uncompressed with mipmaps would take 179 MB of GPU memory instead of 25.2 MB, and without smaller levels the
  city lights would alias in Whole Earth and Far Out.
- **GPU memory:** the budgets of [Textures in v1](#textures-in-v1) stay 125 and 155 MB per screen, for what a view
  holds steadily. Replacing tiles releases the old ones first, so it adds no peak. The peak of a swap of two live cloud maps, from the
  frame that uploads the new map to the next one, is not counted. With everything held it lies above the budget
  ([renderer.md](renderer.md#textures)). The largest steady total of a close view with a detail window is 153.5 MB, 1.5 MB below the 155 MB. The swaps:

  | Swap | Side View (125 MB) | Close views (155 MB) | Close views with a detail window (155 MB) | ISS Chase (155 MB) | Above the ISS (155 MB) |
  |---|---|---|---|---|---|
  | 4K to 8K map | 129.5 MB, 4.5 MB above | 129.5 MB, within | 165.0 MB, 10.0 MB above | 152.7 MB, within | 138.7 MB, within |
  | 8K to 8K map | 163.4 MB, 38.4 MB above | 163.4 MB, 8.4 MB above | 198.9 MB, 43.9 MB above | 186.6 MB, 31.6 MB above | 172.6 MB, 17.6 MB above |

  Back in a view up to zoom 1 the swap from the 8K map to the same at half its size has 129.3 MB, 4.3 MB above 125 MB, and one to a
  newer 4K map the first row's 129.5 MB.
- **Sources:** NASA's originals, pinned by SHA-256: for the day *Blue Marble: Next Generation*, October 2004, of
  21600×10800 pixels, for the night *Black Marble 2016* of 13500×6750 pixels, both resized in linear light. A faulty pale
  stripe of the day picture beside 180° in the Arctic gets the colour of the sea, for the 8K map and the tiles alike.
- **Night lights:** the threshold stays 0.12 to 0.45. The 8K map keeps small lights that a 4K map averages below it, so
  the lights are brighter, as in upstream's "High".
- **Bundled clouds:** the bundled cloud map stays 2048×1024. Upstream's 8K file is an enlarged copy of the same map.
- **Tiles:** 6 columns × 3 rows of 60° × 60°, for the day 3608×3608 pixels with a gutter of 4 texels from the
  neighbours, for the night 2256×2256 with a gutter of 3, without smaller levels. The day tiles are BC1, the night tiles BC3
  with the city lights in the blocks of BC1 and the water of the exact water map in alpha.
- **Detail window:** the 2×2 tiles around the ground in view, by day and by night, while the target zoom is above 1.5.
  Its centre is the weighted mean of the ground in view, from a grid of 9×9 rays; the window moves when the centre
  is more than 8° beyond the midline of the next one. It blends into the 8K maps over 4.8° at its edge, has full weight up to
  2^0.25 texels a pixel and none from 2 texels on. Under the tiles the relief is reduced by 85 %. The rows stay on
  the map at the poles, the columns wrap at ±180°. A camera flight loads only the window it ends on.
- **Water under the tiles:** the tiles bring it. The pack holds the exact water map 13500 texels round the globe, in the alpha of its
  night tiles, and where they are drawn it decides what mirrors the Sun; where no tile decides, the package's water map does, and at the
  window's edge both by the tiles' weight. The rule is the same as over the 8K maps, once for
  each lit pixel on the ground colour drawn there. The colour takes the glint from ground as bright as ice, salt and sand,
  adds it where the picture is blue beside water, so that a blue coast is as sharp as the picture, and gives its share of water to a shore where the
  picture mixes snow or ice with water, so that no dark line separates the two. Brown river mouths
  and dark green lakes reflect as the sea does.
- **The small relief picture:** beside tiles a view holds the relief and water map at 1536 texels round the globe in place of the one at
  4096, which keeps it within the budget. The two change places in 3 redraws when tiles come and 3 when they go, none of them while paused, and the
  larger one and tiles are never held together. The larger one is not given up before the tiles' folder has been found complete. Without
  a readable small picture no tiles are shown.
- **Replacing a window:** the redraw that notices the move releases the old tiles and shows the 8K maps there; one
  further redraw shows the new tiles once they are loaded. The small relief picture stays. Nothing is drawn while paused.
- **Tiles while orbiting:** only while the orbit speed is at most 1° a second. The other motions have no limit.
- **The detail pack:** a KPackage of its own, type `KPackage/Generic`, id `io.github.m5x.earthlive.detail`, with the tiles
  in `contents/tiles-1/`; the folder's number is the format's version, so a pack of another format is not found. It is
  attached as `.tar.xz` with its `.sha256` to a GitHub release of its own, `detail-pack-1`, and installed and removed
  with `kpackagetool6`, so an upgrade of the plugin leaves it in place; NixOS users install the flake output
  `detail-pack`. The plugin finds it with `StandardPaths.locate`. Without a pack, or with an incomplete or damaged one, the
  view shows the 8K maps.
- **Network:** no further host. The wallpaper never downloads the pack; the settings page opens the Releases page in the
  browser.
- **Setting:** one switch, "Show full-resolution maps in close views", entry `DetailTiles` (Bool, default `true`; only
  `false` switches it off). Without a pack it has no effect.
- **Lock screen:** the same behaviour and the same default as on the desktop.
- **Graphics card:** the maps need a maximum texture size of 8192. The README states the requirement; there is no
  fallback.
- **Storage:** the 8K maps are in plain git. The pack is not in git: a script builds it from NASA's pinned files.

## Distribution

Public repository under MIT, with upstream credited.
