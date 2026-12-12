<p align="center">
  <img src="design/icon/png/earth-now-256.png" width="128" height="128" alt="Earth Now icon">
</p>

<h1 align="center">Earth Now</h1>

<p align="center">
  <b>The real Earth, right now, as your Mac's desktop.</b><br>
  Real sunlight and night, glowing cities, live clouds, auroras and the space station passing by.
</p>

<p align="center">
  <a href="https://github.com/Hensobo/earth-now/releases/latest"><img src="https://img.shields.io/github/v/release/Hensobo/earth-now?label=download&color=2f6fde" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-lightgrey" alt="macOS 13 or later">
  <img src="https://img.shields.io/badge/Apple%20Silicon%20%26%20Intel-universal-lightgrey" alt="Universal app">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/Hensobo/earth-now" alt="MIT License"></a>
  <a href="https://github.com/Hensobo/earth-now/actions/workflows/ci.yml"><img src="https://github.com/Hensobo/earth-now/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
</p>

<p align="center">
  <a href="https://www.producthunt.com/products/earth-now"><img src="docs/producthunt-day-4.svg" width="250" height="54" alt="Product Hunt: #4 Product of the Day"></a>
</p>

<p align="center">
  <a href="https://github.com/Hensobo/earth-now/releases/latest/download/EarthNow.dmg"><b>⬇ Download for Mac</b></a>
  &nbsp;·&nbsp; <a href="https://hensobo.github.io/earth-now/">Website</a>
  &nbsp;·&nbsp; <a href="#first-launch">First launch</a>
  &nbsp;·&nbsp; <a href="#faq">FAQ</a>
</p>

![Earth Now on a Mac desktop, with the menu bar menu open](docs/screenshots/desktop-menu.jpg)

Earth Now turns your desktop into a window onto our planet, exactly as it looks at this moment. The
sun rises and sets in the right places, cities light up as night falls, and the clouds are only a few
hours old. Glance at it between two emails and you'll know where it's morning, where it's night, and
where the big storms are. It's calm, it's real, and it barely touches your battery.

## New in 1.1

- 🌌 **Auroras, only when they are really there.** Northern and southern lights on the night side,
  placed and brightened by NOAA's live aurora nowcast. Where NOAA sees none, Earth Now shows none.
  Switch on *3D auroras* and they stand up as curtains above the horizon.
- 🛰️ **The ISS, live.** The space station's real position and orbit, shown with NASA's 3D model
  (the solar arrays track the Sun), plus two views: *ISS Chase* and *Above the ISS*.
- ✨ **A real night sky.** The stars sit where they really are, from the Yale Bright Star Catalogue,
  with NASA's Milky Way behind them. Over the night side the faint ones come out. Switch on
  *Constellations & deep-sky objects* and the constellation figures, their names and more than 120
  nebulae, star clusters and galaxies are marked.
- 👀 **When to look up.** The info line tells you when the ISS is next visible from your place.
- 🔍 **Sharper textures.** *High* shows night lights and clouds in 8K. *Ultra* adds NASA's
  full-resolution maps around the place you look at (a detail pack of about 33 MB, downloaded once).
- 🇨🇳 **Simplified Chinese**, translated by [@WDMoonMoonBird](https://github.com/WDMoonMoonBird).

| | |
|---|---|
| ![ISS Chase](docs/screenshots/planets/iss-chase.jpg) **ISS Chase** along its real orbit | ![Above the ISS](docs/screenshots/planets/iss-above.jpg) **Above the ISS** with the route ahead |
| ![ISS orbit](docs/screenshots/planets/iss-orbit.jpg) **The ISS** and its orbit | ![Aurora over the North Atlantic](docs/screenshots/planets/aurora.jpg) **3D auroras** over the North Atlantic, from NOAA's data of 10 December 2026 |

## Features

- 🌗 **Real sunlight** – the sun's position is calculated from the date and time (accurate to about
  0.01°), with twilight, sun glint on the oceans and a soft atmosphere.
- ☁️ **Live clouds** from weather satellites, refreshed every three hours. Offline, built-in clouds
  take over.
- 🌃 **City lights** glow on the night side, from NASA's Black Marble images.
- 🔭 **Five views** – Whole Earth, Close-up, Horizon, Side View (Earth left or right) and Far Out – or
  fine-tune zoom, tilt and framing and save your own.
- 📍 **Your place** – search any city or address and the camera glides there.
- 🛰️ **Motion** – orbit the Earth, stay above your place, or follow the sun.
- 🔋 **Easy on the battery** – the frame rate follows the actual motion (often less than one frame per
  second); covered or sleeping screens pause completely.
- 🖥️ **Every display, every Space** – below your desktop icons, clicks go straight through.
- ⚙️ **Menu bar app** with a settings window and live preview, and **Open at Login**.
- 🇬🇧 🇩🇪 🇨🇳 English, German and Simplified Chinese (the texts new in 1.1 are still in English there).

## Screenshots

| | |
|---|---|
| ![Whole Earth](docs/screenshots/views/whole-earth.jpg) **Whole Earth**: day, night and twilight | ![Close-up](docs/screenshots/views/close-up.jpg) **Close-up**: auroras over the Arctic |
| ![Horizon with auroras](docs/screenshots/views/horizon-aurora.jpg) **Horizon**: 3D auroras above the horizon | ![City lights](docs/screenshots/views/city-lights.jpg) **City lights**: Europe at night, aurora in the north |
| ![Side View](docs/screenshots/views/side-view.jpg) **Side View**: room for your icons | ![Far Out](docs/screenshots/views/far-out.jpg) **Far Out**: a quiet, minimal desktop |

| | |
|---|---|
| ![Settings](docs/screenshots/desktop-settings.jpg) **Settings** with a live preview | ![Fine-tuning](docs/screenshots/desktop-settings-display.jpg) **Fine-tuning** – framing, clouds and quality |

All Earth images are real renders from Earth Now. The app screenshots are taken automatically by CI
from the actual app.

## Install

1. [Download `EarthNow.dmg`](https://github.com/Hensobo/earth-now/releases/latest/download/EarthNow.dmg).
2. Open it and drag **Earth Now** onto **Applications**.
3. Start Earth Now from Applications. A globe appears in your menu bar.

**Requirements:** macOS 13 Ventura or later · Apple Silicon or Intel · about 25 MB.

**Windows?** A Windows version is in the works and will follow soon – *Watch › Custom › Releases* on
this repository to be notified.

### First launch

Earth Now is free and isn't registered with Apple's paid developer program (yet), so the first time
you open it macOS says it *could not verify* the app. You only need to confirm once:

![Confirming the first start on macOS 15: Done, Privacy & Security, Open Anyway](docs/screenshots/first-launch.gif)

1. Open Earth Now. When the warning appears, click **Done**.
2. Open **System Settings › Privacy & Security** and scroll down to **Security**.
3. Next to "Earth Now was blocked…", click **Open Anyway** and confirm.

On macOS 13 and 14 you can instead right-click the app, choose **Open** and confirm. Or, in Terminal:

```bash
xattr -dr com.apple.quarantine /Applications/EarthNow.app
```

Every release is built by [GitHub Actions](.github/workflows/release.yml) straight from this source
code. The checksum (`EarthNow.dmg.sha256`) is attached to each release.

## Using Earth Now

Click the **globe in the menu bar** to switch views and motion, turn on **Open at Login**, or open
**Settings…** (⌘,). Opening the app again from Applications also opens the settings.

In the settings you can:

- pick a **view**, or adjust **zoom, pitch, heading, rotation, field of view and framing** and save
  it as your own view (right-click to delete it again),
- **search a place** or pick one of the quick places,
- choose the **motion** and the orbit **speed**,
- switch **clouds** between live, static and off, show the **time & sun position**, and turn on
  **maximum quality** (60 fps, full resolution),
- show or hide the **ISS**, its orbit, the **auroras** and the **constellations & deep-sky objects**,
  turn on **3D auroras**, and choose the
  **texture detail** (Standard, High or Ultra).

## FAQ

**Does it replace my wallpaper?** No. Earth Now places its own layer between your wallpaper and your
desktop icons. Quit it and your wallpaper is back.

**Does it drain my battery?** Barely – see "Easy on the battery" above. *Maximum quality* uses more power.

**What happens without internet?** Everything keeps working with built-in clouds. Earth Now quietly
tries again later.

**How do I uninstall it?** Quit it from the globe menu (turn off "Open at Login" first if you enabled
it) and move it to the Trash. Settings live in `~/Library/Preferences/io.github.hensobo.earthnow.plist`.

**Why isn't it in the Mac App Store?** That, and getting rid of the first-launch warning, needs a paid
Apple developer membership. For now it's distributed for free here.

**Privacy?** The app collects nothing: no analytics, no accounts, no background update checks. It only
downloads public data (cloud map, ISS orbit, aurora activity) and, when you search for a place, sends
the search text to Apple Maps. See [SECURITY.md](SECURITY.md) for details.

**How exact is the ISS?** Within a few kilometres: the orbit comes from CelesTrak twice a day and is
propagated with SGP4. In both ISS views the camera is hundreds of kilometres away – high enough for a
sharp Earth – so the station is drawn enlarged; at true size it would be a few pixels.

## Build from source

You need a Mac with the Xcode Command Line Tools (`xcode-select --install`) – no Xcode project.

```bash
./build.sh            # universal EarthNow.app (Apple Silicon + Intel)
open EarthNow.app
./release.sh          # also packages dist/EarthNow-<version>.dmg
```

The Earth itself is a web page you can try in any browser:

```bash
python3 -m http.server --directory web
```

Then open e.g. <http://localhost:8000/?motion=fixed&lat=52.5&lon=13.4&zoom=2.2&pitch=20&hud=1>.
All parameters are listed at the top of [`web/index.html`](web/index.html).

```
app/main.swift        macOS app: desktop windows, menu bar, settings (SwiftUI)
app/Localization/     UI translations
web/index.html        renderer (three.js / WebGL shaders, sun position, auroras)
web/planets.js        planet & Moon positions and rotation (tests: web/tests/run.sh)
web/iss.js            ISS: orbit (SGP4), marker, NASA 3D model, camera views
web/models/iss.glb    NASA's ISS model, reduced (design/iss)
web/data/             stars, constellations and deep-sky objects (design/stars), bundled ISS orbit
web/textures/         NASA Earth textures (8K day, 4K night) and helper maps
site/                 website (GitHub Pages)
design/               app icon and marketing images
```

## Support

Earth Now is a free hobby project. If you enjoy it, you can buy me a coffee on
[Ko-fi](https://ko-fi.com/earthnow). The first goal is Apple's notarization ($99 a year), so macOS
no longer warns you the first time you open the app.

## Contributing

Bug reports, ideas and pull requests are very welcome – see [CONTRIBUTING.md](CONTRIBUTING.md) and
the [Code of Conduct](CODE_OF_CONDUCT.md). Security issues: [SECURITY.md](SECURITY.md).

## Credits & license

Earth imagery: **NASA Earth Observatory** (Blue Marble, Black Marble). Live clouds:
[matteason/live-cloud-maps](https://github.com/matteason/live-cloud-maps) – *contains modified
EUMETSAT data*. ISS model: NASA. ISS orbit: [CelesTrak](https://celestrak.org). Aurora nowcast and
activity: NOAA SWPC. Stars: Yale Bright Star Catalogue. Milky Way: NASA/GSFC Scientific
Visualization Studio. Constellations and deep-sky objects:
[d3-celestial](https://github.com/ofrohn/d3-celestial) (BSD). 3D:
[three.js](https://threejs.org), SGP4: [satellite.js](https://github.com/shashwatak/satellite-js)
(both MIT). Full details in [CREDITS.md](CREDITS.md).

Earth Now is open source under the [MIT License](LICENSE). It is an independent project and not
affiliated with, endorsed or sponsored by NASA, EUMETSAT or Apple.
