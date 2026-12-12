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

## Rendering

One fragment shader on a `ShaderEffect` intersects the view ray with the sphere and composes
surface, clouds and atmosphere in a single pass. The item is sized to the globe's bounding box.
Whether a mesh renderer is used for the 3D ISS model is decided at the ISS milestone.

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
- Budget: at most 120 MB of GPU memory per screen.
- 8K and Ultra belong to the last milestone.
- Compressed GPU textures are evaluated after the first measurement on real hardware.

## Live clouds

- Pure QML.
- A HEAD request reads the ETag, and the image is fetched only when it changed, at most once per
  3-hour window plus random jitter.
- Failures back off from 1 to 60 minutes while the bundled clouds are shown.
- The greyscale JPEG is used: 2K by default, 4K for close views.
- There is no disk cache across plasmashell restarts.

## Your place

A bundled offline city list (GeoNames, CC BY 4.0, credited) with search, plus manual coordinates
and quick places. No network and no location service.

## Frame pacing

Redraws are triggered by a re-armed single-shot timer whose interval is the time until the image
moves one pixel, computed from wall-clock time. A vsync-driven animation runs only during camera
flights and setting changes.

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

## Milestones after v1

In order:

1. Night sky and constellations
2. Planets and Moon
3. Auroras
4. ISS
5. 8K/Ultra detail

## Distribution

Public repository under MIT, with upstream credited.
