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
view ray with the sphere and composes surface, clouds and atmosphere in a single pass. The night sky
(the stars, the Milky Way and the constellation figures) is drawn by additional `ShaderEffect` items
over the whole view; the stars are mesh quads placed from a data texture and added over the globe.
The constellation names and the deep-sky objects' symbols are Qt Quick `Text` and `Shape` items. Whether a mesh renderer is used for the 3D ISS model is
decided at the ISS milestone.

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
- Budget: at most 120 MB of GPU memory per screen in views up to zoom 1.5, and at most 150 MB per
  screen in close views (zoom above 1.5), where the live cloud map is 4096×2048. The night sky with
  the Milky Way map loaded counts toward them.
- 8K and Ultra belong to the last milestone.
- The Milky Way map is a BC1-compressed texture (KTX 1.1, no mipmaps); the other textures are
  uncompressed.

## Live clouds

- Pure QML.
- A HEAD request reads the ETag, and the image is fetched only when it changed, at most once per
  3-hour window plus random jitter, and once more each time the user switches a view back to live
  clouds while it holds no live map and no failure backoff runs.
- Failures back off from 1 to 60 minutes while the bundled clouds are shown.
- The greyscale JPEG is used: 2K by default, 4K for close views.
- There is no disk cache across plasmashell restarts.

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
on real hardware. A vsync-driven animation runs only during camera flights and setting changes.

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
EUMETSAT notice. The Moon's eclipse shadow belongs to the Planets & Moon milestone.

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
- Night sky (stars and Milky Way): on.
- Constellations and deep-sky objects: off.

## Languages

v1 ships in English only. Every user-visible text is translatable, so translations are added
without code changes.

## Milestones after v1

In order:

1. Night sky and constellations
2. Planets and Moon
3. Auroras
4. ISS
5. 8K/Ultra detail

## Night sky

The decisions of the night-sky milestone. Upstream is Earth Now.

- **Rendering:** the globe shader and its item stay as they are. The stars, the Milky Way and the
  constellation figures are drawn by additional `ShaderEffect` items over the whole view; the names
  and the deep-sky symbols are `Text` and `Shape` items. Stars are mesh quads placed from a data
  texture and added over the globe. No Qt Quick 3D.
- **Frame pacing:** the sky's motion enters the one-pixel rule only while the view is dark
  (upstream's `dark > 0.01`). This choice is to be confirmed by measurement on real hardware.
- **Milky Way:** one BC1-compressed 4096×2048 map in a KTX 1.1 file, loaded when the view first gets
  dark and kept once loaded. The GPU memory budgets stay 120 MB and 150 MB per screen. Loading on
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
- **Settings:** a "Night sky" switch (stars and Milky Way), on by default, and a
  "Show constellations & deep-sky objects" switch, off by default.
- **Data:** the Yale Bright Star Catalogue (Harvard TDC copy); d3-celestial (BSD 3-Clause) for the
  figures, names and deep-sky objects; the Milky Way derived from Earth Now's processed images of
  NASA SVS *Deep Star Maps 2020*.

## Distribution

Public repository under MIT, with upstream credited.
