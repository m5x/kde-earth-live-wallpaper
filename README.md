# KDE Earth Live Wallpaper

[![CI](https://github.com/m5x/kde-earth-live-wallpaper/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/m5x/kde-earth-live-wallpaper/actions/workflows/ci.yml)

**Earth Live** is a wallpaper for the KDE Plasma 6 desktop and lock screen that shows the Earth as it
looks right now: real sunlight and twilight for the current moment, city lights on the night side, the
atmosphere, live clouds and the stars around it. It is a port of [Earth Now](https://github.com/Hensobo/earth-now), a live
wallpaper for macOS by Henning Sobota, written in pure QML and GLSL.

![Whole Earth above Prague Castle on 20 March 2024 at 17:30 UTC: the line between day and night runs over Europe and Africa, with city lights east of it and faint stars around the globe](docs/images/earth-live-whole-earth.jpg)

*Whole Earth above Prague Castle (50.09° N, 14.40° E), 2024-03-20 17:30 UTC.*

![Side View above the Atlantic on 20 June 2024 at 19:00 UTC: North America in daylight, the evening line over Western Europe and Africa, faint stars in the black space beside the globe](docs/images/earth-live-side-view.jpg)

*Side View, globe on the right, above 28° N, 20° W, 2024-06-20 19:00 UTC.*

![Horizon view above northern Italy on 20 June 2024 at 18:00 UTC: the curved horizon with the atmosphere's glow, dusk on the right and stars in the sky above](docs/images/earth-live-horizon.jpg)

*Horizon above 45° N, 10° E, 2024-06-20 18:00 UTC.*

![Whole Earth above Prague Castle on 23 December 2026 at 09:46 UTC: the space station's marker with the label "ISS" over the Sahara and its path as a thin line across the Atlantic and Africa, Europe in daylight, the Arctic in the dark](docs/images/earth-live-iss-whole-earth.jpg)

*Whole Earth above Prague Castle (50.09° N, 14.40° E) with the space station and its path, 2026-12-23 09:46 UTC.*

![ISS Chase on 22 December 2026 at 15:08 UTC: the sunlit space station from behind with its golden solar arrays, below it the clouds over North America, ahead of it Florida and the Gulf of Mexico under the curved horizon](docs/images/earth-live-iss-chase.jpg)

*ISS Chase, 2026-12-22 15:08 UTC.*

![Above the ISS on 23 December 2026 at 05:08 UTC: the space station from above on its path, which runs straight up the picture over India, with Tibet on the left, the Arabian Sea on the right and the coast of Arabia below right](docs/images/earth-live-iss-above.jpg)

*Above the ISS, 2026-12-23 05:08 UTC.*

The pictures are software-rendered, headless, by Earth Live's own renderer (Mesa llvmpipe) with the
built-in cloud map and without a network, at 1280×720, with the night sky on and the constellations switched off.
In the first three the space station is switched off too; the other three show it on a fixed orbit, of
22 December 2026, in place of the live one, and in ISS Chase and Above the ISS much enlarged. None shows
auroras, because they need live data. The pictures are regenerated with
`nix develop --command tools/readme-pictures.sh --update`, and the project's checks fail unless the
renderer produces them byte for byte
([docs/development.md](docs/development.md#readme-pictures)).

## Features

- **Sunlight and twilight** for the current moment, computed from the date and time with Earth Now's
  astronomy: the line between day and night, the soft twilight band and the seasons.
- **City lights** on the night side, fading out through twilight; the Sun's reflection on seas,
  lakes and big rivers, brown river mouths included, relief from a normal map, a haze on the sunlit rim and a glow of the atmosphere around the globe.
- **Sharp maps of the ground:** NASA's day map and city lights at 8192 pixels round the globe, for everyone. With the
  optional **detail pack**, a separate download of about 38 MB, the close views draw the ground from NASA's
  full-resolution maps, 21 600 pixels round the globe by day and 13 500 by night. The pack brings the water in the same
  detail: the Sun's reflection gets sharp banks, and narrow rivers shine too. How to get it:
  [NixOS](#install-on-nixos), [other distributions](#the-detail-pack-optional).
- **Clouds:** the live cloud map of [live-cloud-maps](https://github.com/matteason/live-cloud-maps),
  made from EUMETSAT satellite data and refreshed every three hours, with cloud shadows. A built-in
  cloud map stands in until a live map has loaded; you can also choose the built-in map only, or no
  clouds.
- **Auroras:** northern and southern lights on the night side, where NOAA's live 30-minute aurora
  forecast expects them, and none where NOAA sees none. They stand still and change only with a new
  forecast. On by default, with a switch to turn them off; shown on the Earth only, and not on the
  lock screen or without a network.
- **The space station:** a small marker with the label "ISS" shows where the International Space
  Station is right now, with its path 45 minutes back and 95 minutes ahead, computed on your computer
  from its current orbit. On by default, with one switch for the station and its path and one for the
  path alone; shown on the Earth only. On the lock screen and without a network it is shown from the last
  orbit loaded, for up to 14 days. Two views fly with the station (below).
- **The night sky:** 9096 stars of the Yale Bright Star Catalogue around the Earth, at their true
  places for the date and each in its colour; few show by day and all of them by night, and they
  glide smoothly as the sky turns with the real sky. In deep night the Milky Way shows behind them.
  The Moon stands where it really is as seen from the wallpaper's viewpoint, by day too, with its true
  phase and its face turned the right way, and the Earth hides it as it sets behind the globe;
  Mercury, Venus, Mars, Jupiter, Saturn, Uranus and Neptune shine as points as bright as they really
  are. On by default, with a switch to turn it off. Optionally, the **constellations and deep-sky
  objects**: the constellation figures with their names, nebulae, star clusters and galaxies
  marked with their names, and the names of the Moon and the planets, fading out over the day side.
  The names are translatable (constellation names in Latin, object and planet names in English);
  catalogue designations such as M57 stay as they are.
- **Solar eclipses:** during a solar eclipse the Moon's shadow falls on the globe where it really
  falls, a soft half-shadow with a dark core on the ground and on the clouds. The Earth's rotation
  comes from its measured values. For the eclipses of 2023 and 2024 the centre of the shadow is
  about 1 km from NASA's central line on average (adjusted to the measured rotation) and 2 km at
  most in the middle of the path; for the polar eclipse of 2026 it is 4 km on average. It is further
  off where the shadow grazes the Earth at sunrise or sunset (up to 36 km in 2026). The info line
  says "Solar eclipse in progress" while the eclipse lasts anywhere on the Earth.
- **Lunar eclipses:** during a lunar eclipse the Earth's shadow darkens the Moon and makes it glow
  red, wherever the Moon shows; the info line says "Lunar eclipse in progress" while the Earth's dark
  shadow touches the Moon.
- **Eight views:** Whole Earth, Close-up, Horizon, Side View (globe on the left or right), Far Out, ISS
  Chase, Above the ISS and Earth & Moon. The first five are fine-tunable (zoom, pitch, heading, rotation,
  field of view, horizontal and vertical framing). The other three place their own cameras, so they are
  not fine-tunable: ISS Chase flies behind the space station along its real orbit with the horizon ahead,
  Above the ISS floats high above the station and follows it around the Earth, both with an enlarged 3D
  model of the station; Earth & Moon shows the Earth and the Moon side by side from far
  out, as they are now. Landscape and portrait
  screens show the same globe with the same perspective. When you change the view or the place, the
  camera flies there smoothly; into and out of the ISS views and Earth & Moon the picture cuts.
- **The Moon and the planets as the wallpaper:** instead of the Earth, show the Moon, Mercury, Venus,
  Mars, Jupiter, Saturn (with its rings), Uranus or Neptune, lit by the Sun as they are now. Each has
  its own famous places, such as Olympus Mons on Mars or the Great Red Spot on Jupiter, or you enter
  coordinates; each remembers the last place you chose. "As seen from the Earth" shows the body
  exactly as it looks from the Earth right now, with its real phase; when Venus or Mercury passes
  between the Earth and the Sun its dark side is gently brightened so the planet stays visible. For Jupiter and Saturn an
  optional switch lets the cloud bands flow, with Jupiter's Great Red Spot turning; it is off by
  default and costs nothing while off. Clouds and city lights are the Earth's only.
- **The Sun as the wallpaper:** a glowing disc, darker towards its edge, with a slowly seething
  surface and a soft corona with faint rays. It looks the same from every side, so it has no places;
  the camera stands still in front of it or orbits it. Around it the sky is always day: only the
  brightest stars show.
- **The Sun's live image:** with the Sun shown, NASA's newest picture of the Sun's surface from the
  Solar Dynamics Observatory replaces the drawn disc, with today's sunspots where they really are,
  and the glow around it stays. The wallpaper checks for a newer picture every 30 minutes (or every
  hour or every 3 hours, as you choose) and downloads one only when it has changed. On by default,
  with a switch to turn it off; on the lock screen and without a network the drawn Sun is shown. The
  info line then names it "Sun (live image: NASA SDO)".
- **Your place:** the camera stands above your place. By default it is derived offline from your
  system's time zone or region; you can search 27 626 cities offline by their English or local names, pick one of eight quick places,
  or enter coordinates.
- **Motion modes:** stay above your place (default), orbit the Earth (speed and direction
  adjustable) or follow the Sun; for the Moon and the planets also "As seen from the Earth"; for the
  Sun only stay above the place and orbit.
- **Adaptive frame rate with pause:** a new frame only when the picture has moved by one pixel, at
  most 30 frames per second (60 with the "maximum quality" switch), and nothing drawn while the
  wallpaper is hidden ([Efficiency](#efficiency)).
- **An optional info line** at the bottom left, clear of Plasma's panels: your place, the date and time, where the Sun is
  overhead, when the ISS can next be seen from your place (while the ISS is switched on), and a notice during a solar or
  lunar eclipse; for the Moon or a planet, its name, the date
  and time, where the Sun is overhead on it and its distance from the Earth (seen from the Earth while it
  stands almost exactly between the Earth and the Sun, also a note that we see its night side); for the Sun, its name,
  the date and time and its distance from the Earth.
- **A settings page** on the desktop and on the lock screen, in English; every text is translatable.

## Requirements

- KDE Plasma 6.8 or later in a Wayland session. Earth Live is built for that target; it is tested
  headless and in part on two Plasma 6.8.4 desktops, one with an Nvidia card under OpenGL ES and one with
  an AMD card under OpenGL and Vulkan. Intel and two screens are not confirmed on a real desktop, and
  other setups are untested.
- The QML modules the wallpaper imports. A Plasma desktop already has all of them, because Plasma's own
  QML imports the same modules (checked in the Plasma 6.8 sources):

  | QML module | Provided by | Why a Plasma desktop has it |
  |---|---|---|
  | `QtQml`, `QtQuick`, `QtQuick.Window`, `QtQuick.Layouts`, `QtQuick.Controls` | Qt Declarative | Plasma's desktop settings dialogs import them |
  | `QtCore` (finding the detail pack, keeping the space station's orbit) | Qt Declarative | Plasma's settings dialogs import it (`AboutPlugin.qml`) |
  | `QtQuick.Shapes` (the constellation figures and object marks) | Qt Declarative | Kirigami's own scrollable pages import it (`PullDownIndicator.qml`), and so does Plasma's Users settings module |
  | `org.kde.kirigami` | Kirigami (KDE Frameworks) | the same dialogs import it |
  | `org.kde.ki18n` | KI18n (KDE Frameworks, built with its QML support) | Plasma's lock screen and desktop views import it |
  | `org.kde.plasma.plasmoid` | libplasma | Plasma's own wallpapers (Image, Plain Color) import it |
  | `org.kde.plasma.plasma5support` | Plasma5Support | Plasma's default application launcher imports it |

  Plasma5Support is optional for Earth Live: it only provides the time zone for the default place.
  Without it the default place follows your region, or is Prague Castle when the region is not
  known either ([docs/place.md](docs/place.md#default-place)).
- `Qt.labs.folderlistmodel`, another module of Qt Declarative, only for the optional
  [detail pack](#the-detail-pack-optional): Earth Live counts the pack's files with it. Plasma's own QML does not
  import it, and some distributions package it on its own. Without it the wallpaper shows the 8K maps and no
  full-resolution ones; nothing else changes.
- A graphics card (GPU) and driver that support textures of 8192×8192 pixels and BC1 and BC3 (S3TC) texture compression.
  Without them the Earth stays black: there is no smaller set of maps.
- An internet connection only for the live data: live clouds, auroras, the space station and the Sun's
  live image ([Network and privacy](#network-and-privacy)).

## Install on NixOS

The repository is a Nix flake. `packages.<system>.default` (for `x86_64-linux` and `aarch64-linux`)
installs the wallpaper to `share/plasma/wallpapers/io.github.m5x.earthlive`, which NixOS links into
the system or user profile, where Plasma looks for wallpapers. No overlay or module is needed.

Add the flake as an input of your system flake:

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    earth-live = {
      url = "github:m5x/kde-earth-live-wallpaper";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = inputs@{ nixpkgs, ... }: {
    nixosConfigurations.my-host = nixpkgs.lib.nixosSystem {
      specialArgs = { inherit inputs; };
      modules = [ ./configuration.nix ];
    };
  };
}
```

**System configuration** (`configuration.nix`):

```nix
{ pkgs, inputs, ... }:
{
  environment.systemPackages = [
    inputs.earth-live.packages.${pkgs.stdenv.hostPlatform.system}.default
  ];
}
```

**Home Manager**, in a user's Home Manager configuration (pass `inputs` through
`home-manager.extraSpecialArgs` when Home Manager runs as a NixOS module, or `extraSpecialArgs` of
`homeManagerConfiguration`):

```nix
{ pkgs, inputs, ... }:
{
  home.packages = [
    inputs.earth-live.packages.${pkgs.stdenv.hostPlatform.system}.default
  ];
}
```

With `home-manager.useUserPackages = true` the package lands in `/etc/profiles/per-user/<user>`,
otherwise in the user's Nix profile; NixOS puts the `share` directory of both on the search path
Plasma uses.

Then rebuild and log out and in again, or restart Plasma with
`systemctl --user restart plasma-plasmashell`, and [select the wallpaper](#use).

**The detail pack (optional)**, NASA's full-resolution maps and sharper water for close views, is a package of its own, the flake output
`detail-pack`. Add it beside the wallpaper, to the same list in either example:

```nix
  environment.systemPackages = [   # or home.packages
    inputs.earth-live.packages.${pkgs.stdenv.hostPlatform.system}.default
    inputs.earth-live.packages.${pkgs.stdenv.hostPlatform.system}.detail-pack
  ];
```

Nix downloads NASA's two maps (37 MB) from NASA's server and cuts them into the pack's tiles on your computer,
which takes about 90 seconds on the development computer and up to 2.9 GB of memory. The pack takes 209 MB on disk.
To remove it, take the line out again.

**Not yet confirmed on a real NixOS desktop:** the examples. What is checked: the flake builds, its
`flake check` passes, and with a NixOS configuration using Plasma 6 from the flake's own nixpkgs the
system profile and the Home Manager profile link the wallpaper where `kpackagetool6` finds it; and the wallpaper finds
the detail pack in a system data directory.

Other flake outputs:

```sh
nix build github:m5x/kde-earth-live-wallpaper             # the package, in result/share/plasma/wallpapers/
nix build github:m5x/kde-earth-live-wallpaper#release     # the release tarball and its .sha256, in result/
nix build github:m5x/kde-earth-live-wallpaper#detail-pack # the detail pack, in result/share/kpackage/generic/
nix flake show github:m5x/kde-earth-live-wallpaper        # every output
```

## Install on other distributions

Earth Live is installed per user from the release tarball with `kpackagetool6`, the package tool of
KDE Frameworks (KPackage).

1. Download `io.github.m5x.earthlive-<Version>.tar.gz` and `io.github.m5x.earthlive-<Version>.tar.gz.sha256`
   from the [Releases page](https://github.com/m5x/kde-earth-live-wallpaper/releases) into one
   directory.
2. Check the download; it prints `io.github.m5x.earthlive-<Version>.tar.gz: OK`:

   ```sh
   sha256sum -c io.github.m5x.earthlive-<Version>.tar.gz.sha256
   ```

3. Install:

   ```sh
   kpackagetool6 --type Plasma/Wallpaper --install io.github.m5x.earthlive-<Version>.tar.gz
   ```

   The wallpaper goes to `~/.local/share/plasma/wallpapers/io.github.m5x.earthlive`.

**Upgrade** to a newer release:

```sh
kpackagetool6 --type Plasma/Wallpaper --upgrade io.github.m5x.earthlive-<Version>.tar.gz
```

A running Plasma keeps the version it loaded: select the wallpaper again or restart Plasma with
`systemctl --user restart plasma-plasmashell`. The lock screen loads the wallpaper anew at every lock.

**Remove:**

```sh
kpackagetool6 --type Plasma/Wallpaper --remove io.github.m5x.earthlive
```

Choose another wallpaper for the desktop and the lock screen first. The small file with the space station's last
orbit stays; [Network and privacy](#network-and-privacy) says under "The orbit of the ISS" where it is and how to
delete it.

With Nix installed, `nix build github:m5x/kde-earth-live-wallpaper/v<Version>#release` builds the
tarball of a release into `result/`; the archive is assembled reproducibly, so its SHA-256 matches the
release's ([docs/release.md](docs/release.md)).

### The detail pack (optional)

The detail pack holds NASA's full-resolution day and night maps, cut into 36 tiles, and the Earth's water in the same
detail. With it, close views (Close-up, Horizon and any view fine-tuned as close) show the ground much sharper than the
built-in 8K maps can, and the Sun's reflection on seas, lakes and rivers has sharp banks, also on narrow rivers; the other views
do not change. It is a download of about 38 MB and takes 209 MB on disk.

1. Download `io.github.m5x.earthlive.detail-1.0.tar.xz` and `io.github.m5x.earthlive.detail-1.0.tar.xz.sha256`
   from the release "Earth Live detail pack 1.0" on the
   [Releases page](https://github.com/m5x/kde-earth-live-wallpaper/releases) into one directory.
2. Check the download; it prints `io.github.m5x.earthlive.detail-1.0.tar.xz: OK`:

   ```sh
   sha256sum -c io.github.m5x.earthlive.detail-1.0.tar.xz.sha256
   ```

3. Install:

   ```sh
   kpackagetool6 --type KPackage/Generic --install io.github.m5x.earthlive.detail-1.0.tar.xz
   ```

   The pack goes to `~/.local/share/kpackage/generic/io.github.m5x.earthlive.detail`. Upgrading or removing the
   wallpaper leaves it there.
4. A wallpaper that is already running looks for the pack again when you switch **Show full-resolution maps in close
   views** off, press **Apply**, switch it on and press **Apply** again, or when you restart Plasma with
   `systemctl --user restart plasma-plasmashell`. The lock screen finds it at the next lock.

**Remove** the pack:

```sh
kpackagetool6 --type KPackage/Generic --remove io.github.m5x.earthlive.detail
```

The close views then show the 8K maps again.

## Use

**Desktop:** right-click the desktop → **Desktop and Wallpaper** → Wallpaper type **Earth Live**, then
**Apply**. Plasma keeps a wallpaper per screen; repeat this on each screen.

**Lock screen:** **System Settings → Screen Locking → Configure Appearance…** → Wallpaper type
**Earth Live**, then **Apply**. The lock screen keeps its own settings. Its process refuses network
requests to other machines, so live clouds cannot load there and the built-in clouds are shown, and
no auroras are shown. The space station is shown from the orbit the desktop loaded last, for up to 14 days;
without one there is no marker, and the two ISS views fly a typical orbit, not the station's live position.

These paths and the lock screen's network block are taken from the Plasma 6.8 sources
(plasma-desktop, kscreenlocker); they are not yet confirmed on a real desktop.

**Settings**, in the same page on both: [docs/settings.md](docs/settings.md) describes every
setting, its default and its cost.

- **Body:** the Earth (default), the Moon, one of the seven planets or the Sun. The sections below
  show what applies to the body chosen.
- **View:** the eight views, the side of the globe in Side View, and fine-tuning sliders with
  **Reset to View** (not for ISS Chase, Above the ISS and Earth & Moon, which place their own cameras).
  For another body Whole Earth reads Whole Globe, and there are no ISS views and no Earth & Moon view.
- **Place:** the active place, city search, quick places, coordinates and **Use the Default Place**;
  for another body its named places and coordinates; for the Sun only a note, as it has no places. The
  place does not move the camera of the ISS views and of Earth & Moon.
- **Motion:** stay above your place, orbit (speed and direction) or follow the Sun; for another body
  also **As seen from the Earth**; for the Sun only stay above the place and orbit. Not available in the
  ISS views.
- **Clouds:** Live, Built-in or Off, with the notice the live maps require, and **Finest live clouds in close views** (on by default;
  available with Live; off, close views download the smaller map too); for another body both are disabled, as clouds are shown on the
  Earth only.
- **Display:** the info line, **Night sky** (the stars, the Milky Way, the Moon and the planets, on
  by default), **Auroras** (live from NOAA, on by default, the Earth only), **Show the ISS (live
  position)** and **Show its orbit** (both on by default, the Earth only; the second is available while the
  station is on or an ISS view is chosen), **Show full-resolution maps in close views** (on by default, the Earth only;
  without effect until the [detail pack](#the-detail-pack-optional) is installed, and the page says whether it
  is), **Show constellations & deep-sky objects** (with the names of the Moon
  and the planets; off by default; available while the night sky is on) and the "maximum quality" switch;
  for Jupiter and Saturn also **Let the cloud bands flow** (off by default).
- **About:** credits, licence, and a frame counter for measuring the cost.

## Efficiency

Earth Live draws a new frame only when the picture has moved by one device pixel, timed from the
clock, and draws nothing in between. With the default Whole Earth view above your place, while the
space station is not in view, that is 1.461 frames per minute on a 1920×1080 screen and 2.922 on a
3840×2160 screen by day or with the night sky off; while the view is dark the stars of the night sky
set the pace, 9.302 and 18.603 frames per minute, so that they glide instead of jumping. Over a day
at Prague Castle that averages 4.92 and 9.83 frames per minute without the space station, depending on
the season ([docs/settings.md](docs/settings.md#costs-at-a-glance),
[docs/pacing.md](docs/pacing.md#rates-with-the-sky)). By day, while the Moon is in view, its motion
sets the pace instead: 13.69 to 20.15 frames per minute on a 3840×2160 screen in the default view,
for a few percent of the time ([docs/pacing.md](docs/pacing.md#the-moons-day-term)). Switching the
night sky off keeps the rate of the day without the Moon; the constellations add no redraws. Each
new aurora forecast adds one frame, at most 48 a day, and so does a forecast's removal when it has
become older than half an hour past its time ([docs/pacing.md](docs/pacing.md#auroras)). The space
station's marker, on by default, moves in steps of four pixels while it is in view, which is 61 % of the
time in the default view: over the day from 2026-12-22 12:00 UTC that view averages 14.10 frames
per minute on a 3840×2160 screen with the station and 12.50 without it. By night the stars redraw
the picture more often than the marker needs
([docs/pacing.md](docs/pacing.md#rates-with-the-marker)). In the two ISS views the ground moves all
the time: ISS Chase draws up to 10.9 frames per second on a 3840×2160 screen and 18.4 on 2160×3840,
Above the ISS 7.2 on both ([docs/pacing.md](docs/pacing.md#the-iss-views)). During a solar eclipse,
while the Moon's shadow is in frame, its motion sets the pace too, so that it glides: 5.67 instead
of 2.922 frames per minute on a 3840×2160 screen at the greatest eclipse of 2024-04-08, for a few
hours a year ([docs/pacing.md](docs/pacing.md#rates-with-the-eclipse)). An orbit or a close view
draws more often, and camera flights draw at up to 30 frames per second (60 with "maximum quality")
for a few seconds. The giant planets turn faster than the Earth, so a still camera over Jupiter
draws 7.1 frames per minute on a 3840×2160 screen in Whole Globe; with the cloud bands flowing 61.2
([docs/pacing.md](docs/pacing.md#band-term)). In front of the drawn Sun the slowly seething surface
sets the pace: 13.39 frames per minute on a 3840×2160 screen in Whole Earth, 6.70 on 1920×1080; with
NASA's live image shown the Sun stands still and is drawn once per new picture and otherwise only at
the maximum interval ([docs/pacing.md](docs/pacing.md#the-sun)). When the wallpaper's window is
hidden, the redraw timer stops entirely. When the desktop is covered, locked or the screens are off,
no Qt Quick signal says so: a Wayland compositor stops the frame callbacks of a surface it does not
show, Qt then renders nothing, and the timer still wakes at the computed interval. KWin 6.8.4 does
this for the desktop while the session is locked and while the screen is off; a desktop covered by a
window has not been examined ([docs/pacing.md](docs/pacing.md#compositor-baseline)).

The rates for every view, motion and screen size are computed in
[docs/pacing.md](docs/pacing.md#redraw-interval). The headless tests count the frames actually drawn
under Mesa software rendering: every motion mode and screen size came within 5 % of the computed rate,
and with the wallpaper paused no frame was drawn ([docs/pacing.md](docs/pacing.md#tests)). The info
line adds at most one redraw per minute: 2 instead of 1.461 per minute at 1920×1080 by day in the
default view without the station in view, computed and confirmed by a headless measurement
([docs/pacing.md](docs/pacing.md#info-line)).

**Measured on two real graphics cards only:** CPU, GPU, memory and power figures for an Nvidia GTX 1080
and an AMD RX Vega 64, each with one 4K screen, are in [docs/measurement.md](docs/measurement.md),
with the procedure for measuring on your own Plasma desktop. Intel, two screens and battery life are
open. The items to confirm on real hardware, with the outcomes so far, are in [docs/hardware-checklist.md](docs/hardware-checklist.md).

## Network and privacy

Earth Live makes network requests to four servers: for **live clouds**, the default cloud mode, for
**the Sun's live image**, while the Sun is shown, and for **auroras** and **the orbit of the ISS**, both while
the Earth is shown. All four are on by default, so a new install that shows the Earth contacts three of these
servers without any action of yours: those of the live clouds, the auroras and the orbit of the ISS.

**Live clouds:**

- **To whom:** `clouds.matteason.co.uk`, the server of the
  [live-cloud-maps](https://github.com/matteason/live-cloud-maps) project, run privately by its author.
- **What:** a conditional `GET` of `https://clouds.matteason.co.uk/images/4096x2048/clouds.jpg` (about 1.5 MB); in the Side
  View, Close-up, Horizon and two ISS views, and in every other view zoomed in beyond 1, of the `8192x4096` map (about 5 MB), unless
  **Finest live clouds in close views** is off. When one of several
  screens needs the larger map, only that one is downloaded, and the other screens show it at half its size. The request carries the version of the map already held (`If-None-Match`), and the server answers
  "unchanged" without a map, or sends the new one.
  The requests carry no settings, place or other data of
  yours; the server sees your IP address and the time of the request, as with any download.
- **How often:** once per three-hour window, at a random time into the window chosen once per
  process, plus a check when the wallpaper starts or first shows a map of another size. After a failure the retries wait 1, 2, 4 … up to
  60 minutes. Typically that is 8 requests and 8 downloads a day: about 11.6 MB a day and 0.35 GB in 30 days, or
  40.0 MB a day and 1.20 GB in 30 days for `8192x4096`, also with several screens in different views; with a failing server at most 72 requests a day for each map size. The map is kept in main memory, so
  returning from another body, from Off or Built-in, or from another view downloads nothing again; a pause during a download makes it
  start again later. The counts
  cover all screens together when Plasma runs their wallpapers in one QML engine, otherwise each
  screen; which applies is to be confirmed on real hardware. Nothing is requested while the
  wallpaper is paused (its window hidden), and nothing is stored on disk. Details:
  [docs/clouds.md](docs/clouds.md).
- **Graphics memory:** the map takes 11.5 MB per screen, the `8192x4096` one 45.4 MB ([docs/renderer.md](docs/renderer.md#textures)).
- **To download less:** in the settings, switch **Clouds → Finest live clouds in close views** off. Every view then uses the smaller
  map: about 11.6 MB a day and 33.9 MB less graphics memory per screen in the views named above.
- **To switch them off:** in the settings, **Clouds → Built-in** (a fixed cloud map shipped with the
  wallpaper, no download) or **Clouds → Off**.

**The Sun's live image:**

- **To whom:** `sdo.gsfc.nasa.gov`, the server of NASA's Solar Dynamics Observatory at NASA Goddard
  Space Flight Center.
- **What:** a conditional `GET` of `https://sdo.gsfc.nasa.gov/assets/img/latest/latest_1024_HMIIC.jpg`
  (NASA's latest 1024×1024 picture of the Sun): it carries the version of the picture already held
  (`If-None-Match` and `If-Modified-Since`), and the server answers "unchanged" without a picture, or
  sends the new picture (about 0.2 MB). The request carries no settings, place or other data of yours,
  only what Qt sends with every request: `User-Agent: Mozilla/5.0`, `Accept-Language` from your
  system's language, `Accept-Encoding` and `Connection`. The server sees your IP address and the time
  of the request.
- **When:** only while the Sun is the body shown and **Live image** is on (its default); never while
  the Earth, the Moon or a planet is shown, and never while the wallpaper is paused.
- **How often:** once per check interval, at a random time into each interval chosen once per process,
  plus once when the Sun is shown (at start-up, or when you select the Sun). NASA publishes a new
  picture every 30 minutes, so typically each check downloads one: every 30 minutes (the default) 48
  checks and about 9.8 MB a day, every hour 24 and 4.9 MB, every 3 hours 8 and 1.6 MB. A check that
  finds the picture unchanged costs well under a kilobyte of HTTP plus a TLS handshake. After a failure
  the retries wait 1, 2, 4 … up to 60 minutes; the worst case with a failing server is 245, 150 or 72
  requests a day, plus a few per return to the Sun. The counts cover all screens together when Plasma
  runs their wallpapers in one QML engine, otherwise each screen. Nothing is stored on disk. Details:
  [docs/sun-image.md](docs/sun-image.md).
- **To switch it off:** in the settings, with the Sun selected, **Display → Live image** off, or show
  another body; the drawn Sun is then shown.

**Auroras:**

- **To whom:** `services.swpc.noaa.gov`, the data service of NOAA's Space Weather Prediction Center.
- **What:** a conditional `GET` of `https://services.swpc.noaa.gov/json/ovation_aurora_latest.json`
  (NOAA's OVATION 30-minute aurora forecast), never a `HEAD`: it carries the version of the forecast
  already held (`If-None-Match` and `If-Modified-Since`, each only when the server sent it), and the
  server answers "unchanged" without a body, or sends the new forecast (about 0.15 MB). The request
  carries no settings, place or other data of yours, only what Qt sends with every request, as for
  the Sun's live image. The server sees your IP address and the time of the request.
- **When:** only while the Earth is the body shown (the Earth & Moon view included) and **Auroras** is
  on (its default); never while the Moon, a planet or the Sun is shown, and never while the wallpaper
  is paused. On the lock screen the request is refused.
- **How often:** once per 30-minute window, at a random time into the window chosen once per process,
  plus once when the Earth is shown with auroras on (at start-up, or when you select the Earth or
  switch the auroras on). NOAA publishes a new forecast every few minutes, so typically each check
  downloads one: 48 checks and about 7.4 MB a day. A check that finds the forecast unchanged costs
  under a kilobyte of HTTP plus a TLS handshake. After a failure the retries wait 1, 2, 4 … up to 60
  minutes; the worst case with a failing server is 245 requests a day, plus at most 5 per return to the
  Earth. The counts cover all screens together when Plasma runs their wallpapers in one QML engine,
  otherwise each screen. Nothing is stored on disk. Details:
  [docs/aurora-data.md](docs/aurora-data.md).
- **To switch them off:** in the settings, **Display → Auroras** off, or show another body.

**The orbit of the ISS:**

- **To whom:** `celestrak.org`, the orbital data service of T. S. Kelso.
- **What:** a plain `GET` of `https://celestrak.org/NORAD/elements/gp.php?CATNR=25544&FORMAT=CSV`, the
  current orbit of the space station (catalogue number 25544), about 0.3 kB. The request carries no
  settings, place or other data of yours, only what Qt sends with every request, as for the Sun's live
  image; your place is never sent, the passes over it are computed on your computer. The server sees your
  IP address and the time of the request.
- **When:** while the Earth is the body shown and **Show the ISS** is on, its default, or an ISS view is
  chosen: a new install asks without any action of yours. Never while the Moon, a planet or the Sun is
  shown, and never while the wallpaper is paused. On the lock screen the request is refused, and the station
  is shown from the stored orbit.
- **How often:** once when the orbit is first needed, and then once in every 12 hours, at a random time
  into each 12-hour window chosen once per process: usually 2 requests a day, at most 3 answered ones in 24
  hours, however often you restart Plasma. A start within 2 hours of the last answer sends none. Without a
  connection the retries wait 1, 2, 4 … up to 60 minutes. If CelesTrak refuses a request, Earth Live asks
  nothing for 24 hours; if it refuses twice in a row, nothing until Plasma is started again at least 7 days
  later. The counts cover all screens together when Plasma runs their wallpapers in one QML engine, otherwise
  each screen. Details: [docs/iss-data.md](docs/iss-data.md).
- **What is stored:** the last orbit (nine numbers), CelesTrak's address, and the times of the last answer and
  the last refusal, in the file `~/.local/state/io.github.m5x.earthlive/iss.ini` (under `$XDG_STATE_HOME` if
  that is set), less than 1 kB. It holds nothing about you or your place. The lock screen reads the same file
  and shows the station from it without a request. The file stays when you switch the station off or remove the
  wallpaper; delete it with `rm -r ~/.local/state/io.github.m5x.earthlive`.
- **To stop these requests:** in the settings, **Display → Show the ISS** off **and** no ISS view chosen (ISS
  Chase and Above the ISS need the orbit whatever the switch says), or show another body.

**The detail pack** is never downloaded by the wallpaper or its settings page: you download it yourself, or Nix does
when you add it to your configuration. The button **Open the Releases Page** opens this project's page on GitHub in
your browser, only when you click it.

Nothing else contacts the network: the wallpaper talks only to these four servers, the live cloud
server, NASA's SDO server, NOAA's Space Weather Prediction Center and CelesTrak, and the settings
page, the city search (the city list is built in) and the default place (no location service) make
no request. The links on the settings page also open in your browser only when you click them. On the
lock screen, the lock screen's process refuses network requests to other machines (from the Plasma
sources; to be confirmed on real hardware), so no request for live clouds, the Sun's live image, the
aurora forecast or the orbit of the ISS leaves the machine there. Desktop and lock screen have
separate settings.

## Credits and notices

Earth Live is a port of [Earth Now](https://github.com/Hensobo/earth-now) by Henning Sobota, released
under the MIT licence; its renderer design, shaders, astronomy and parameters come from Earth Now.
Thank you, Henning, for making it and for publishing it under a licence that allows this port.

- Live clouds: **Contains modified EUMETSAT data.** The live cloud maps come from
  [matteason/live-cloud-maps](https://github.com/matteason/live-cloud-maps) (images CC0 1.0).
- Day map: NASA Earth Observatory. City lights: NASA Earth Observatory / Suomi NPP VIIRS. The same for the detail
  pack's maps.
- Water map, also in the detail pack: MODIS/Terra Land Water Mask (MOD44W), 2004, NASA LP DAAC, through NASA's Global
  Imagery Browse Services (GIBS), modified.
- Built-in cloud map and normal map: three.js example textures (MIT). City list: contains data from
  [GeoNames](https://www.geonames.org), licensed under CC BY 4.0, modified.
- Night sky: stars from the Yale Bright Star Catalogue. Milky Way: NASA/Goddard Space Flight Center
  Scientific Visualization Studio (Deep Star Maps 2020), Gaia DR2: ESA/Gaia/DPAC, via Earth Now.
  Constellations and deep-sky objects: [d3-celestial](https://github.com/ofrohn/d3-celestial) by Olaf
  Frohn (BSD 3-Clause).
- Moon and planet maps: [Solar System Scope](https://www.solarsystemscope.com/textures/), licensed
  under CC BY 4.0, modified.
- Sun: Courtesy of NASA/SDO and the AIA, EVE, and HMI science teams. The Sun's live image is NASA's
  latest picture from the [Solar Dynamics Observatory](https://sdo.gsfc.nasa.gov), loaded while the
  Sun is shown.
- Auroras: Aurora forecast: NOAA SWPC. The OVATION aurora forecast of NOAA's
  [Space Weather Prediction Center](https://www.swpc.noaa.gov) (public domain), loaded while the Earth
  is shown with auroras on.
- Space station: ISS orbit from [CelesTrak](https://celestrak.org) (T. S. Kelso), loaded while the Earth is
  shown with the station on or in an ISS view. ISS model: NASA, reduced.

Earth Live is an independent open-source project. It is not affiliated with, endorsed or sponsored
by NASA, EUMETSAT, NOAA, CelesTrak, Solar System Scope, GeoNames, KDE or the Earth Now project.
NASA imagery is used under NASA's media usage guidelines; its use does not imply endorsement.

Every shipped image and data file, its source, licence and modification is listed in
[CREDITS.md](CREDITS.md).

**Licence:** MIT, see [LICENSE](LICENSE).

## Development

Building, the verification gate, the tests and the architecture: [docs/development.md](docs/development.md).
The release procedure: [docs/release.md](docs/release.md).
