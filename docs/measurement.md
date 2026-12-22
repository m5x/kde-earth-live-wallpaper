# Measuring the cost on real hardware

This procedure measures what Earth Live costs on a Plasma 6 Wayland desktop: CPU and memory of
plasmashell (and of the lock screen's process while the session is locked), GPU load, GPU power and
GPU memory where the driver exposes them, and the frames each wallpaper instance actually draws. One
command, `tools/measure.sh`, measures one scenario and prints one Markdown table.

**What is verified and what is not.** `tools/measure.sh` has been run on the development host (no
GPU, no Plasma session) only for its syntax, its `n/a` paths and its parsing of fixture files in the
documented formats (`tests/node/measure.test.mjs`). None of its real sources (a running plasmashell
or kscreenlocker_greet, AMD sysfs, `nvidia-smi`, DRM fdinfo, the `earthlive-pacing` journal lines)
has been exercised on real hardware, and the desktop-scripting, lock-screen configuration, locking
and DPMS commands below are untested.

The settings page, the info line, the "maximum quality" setting and the translations have their own
list of items to confirm on real hardware, with steps: [hardware-checklist.md](hardware-checklist.md).
The night sky's by-eye checks are listed there too: the two night-sky switches on both settings pages
(sections 1 and 2), the sky names in each host's language (section 5), the Milky Way map loading on
AMD and Nvidia under OpenGL and Vulkan and its GPU memory once loaded
([section 9](hardware-checklist.md#9-the-milky-way-map)), the star image at 100 % and 200 % scale
([section 10](hardware-checklist.md#10-star-image)) and the constellation labels
([section 11](hardware-checklist.md#11-constellation-labels)). The scenarios that price the night sky
are [below](#night-sky-scenarios). The solar eclipse's look and notice are checked by eye in
[section 12](hardware-checklist.md#12-solar-eclipse); the scenarios that price it are
[below](#solar-eclipse-scenarios).

## Install the build under test

From the repository on the desktop to be measured:

```sh
tools/dev-install.sh
systemctl --user restart plasma-plasmashell
```

`tools/dev-install.sh` builds the package and installs it for the current user with `kpackagetool6`
([development.md](development.md#development-install)); the restart makes plasmashell load the new
version. The lock screen needs no restart: KWin runs kscreenlocker's `KSldApp` (kwin
`src/wayland_server.cpp`), which starts a new `kscreenlocker_greet` process at every lock (kscreenlocker
`ksldapp.cpp`), and that process loads the configured wallpaper package when it starts
(`greeter/greeterapp.cpp`, `UnlockApp`: `PackageLoader::loadPackage("Plasma/Wallpaper")`). That it
finds the user-installed package is to be confirmed on real hardware.

## Configure the desktop

Plasma's desktop scripting sets the wallpaper of every desktop (one per screen). Earth Live with a
motion mode (`fixed`, `orbit` or `sun`), the frame counter on and the auroras off (they are on by
default; the scenarios below price the Earth without NOAA's aurora forecast, whose costs are in
[settings.md](settings.md#costs-at-a-glance)):

```sh
busctl --user call org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell evaluateScript s '
var all = desktops();
for (var i = 0; i < all.length; i++) {
    var d = all[i];
    d.wallpaperPlugin = "io.github.m5x.earthlive";
    d.currentConfigGroup = ["Wallpaper", "io.github.m5x.earthlive", "General"];
    d.writeConfig("Motion", "fixed");
    d.writeConfig("DebugFrameCounter", true);
    d.writeConfig("Auroras", false);
}'
```

The night sky, the constellations and a chosen place are set the same way, inside the loop, for
example the night sky on, the constellations off and the camera over 50.09° N, 14.40° E:

```sh
busctl --user call org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell evaluateScript s '
var all = desktops();
for (var i = 0; i < all.length; i++) {
    var d = all[i];
    d.currentConfigGroup = ["Wallpaper", "io.github.m5x.earthlive", "General"];
    d.writeConfig("NightSky", true);
    d.writeConfig("SkyLabels", false);
    d.writeConfig("PlaceChosen", true);
    d.writeConfig("PlaceLatitude", 50.09);
    d.writeConfig("PlaceLongitude", 14.40);
}'
```

`PlaceChosen` false returns to the default place.

The plain-colour baseline:

```sh
busctl --user call org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell evaluateScript s '
var all = desktops();
for (var i = 0; i < all.length; i++) {
    var d = all[i];
    d.wallpaperPlugin = "org.kde.color";
    d.currentConfigGroup = ["Wallpaper", "org.kde.color", "General"];
    d.writeConfig("Color", "#000000");
}'
```

## Configure the lock screen

The lock screen reads `~/.config/kscreenlockerrc` when the greeter starts, i.e. at every lock: the
plugin is `[Greeter]` `WallpaperPlugin` (kscreenlocker `settings/kscreenlockersettings.kcfg`), and
the plugin's own entries are in the group `[Greeter][Wallpaper][<plugin>]` followed by the groups of
its `contents/config/main.xml` (`UnlockApp::initialViewSetup` in `greeter/greeterapp.cpp`). Earth
Live with the frame counter:

```sh
kwriteconfig6 --file kscreenlockerrc --group Greeter --key WallpaperPlugin io.github.m5x.earthlive
kwriteconfig6 --file kscreenlockerrc --group Greeter --group Wallpaper --group io.github.m5x.earthlive \
    --group General --key Motion fixed
kwriteconfig6 --file kscreenlockerrc --group Greeter --group Wallpaper --group io.github.m5x.earthlive \
    --group General --key DebugFrameCounter true
```

The night sky, the constellations and a chosen place, each with its own key:

```sh
for kv in NightSky=true SkyLabels=false PlaceChosen=true PlaceLatitude=50.09 PlaceLongitude=14.40; do
    kwriteconfig6 --file kscreenlockerrc --group Greeter --group Wallpaper --group io.github.m5x.earthlive \
        --group General --key "${kv%%=*}" "${kv#*=}"
done
```

A plain colour:

```sh
kwriteconfig6 --file kscreenlockerrc --group Greeter --key WallpaperPlugin org.kde.color
kwriteconfig6 --file kscreenlockerrc --group Greeter --group Wallpaper --group org.kde.color \
    --group General --key Color '#000000'
```

## Check the frame counter

With `DebugFrameCounter` on, every Earth Live instance writes one line per minute:

```sh
journalctl --user -f -o cat | grep earthlive-pacing
```

```text
earthlive-pacing app=plasmashell screen=DP-1 fpm=2.9 updates_pm=2.9 interval_ms=20536.1 paused=false reasons=-
```

This example is the default view on a 3840×2160 screen by day or with the night sky off; while the
view is dark the night sky's stars shorten the interval ([below](#night-sky-scenarios)).
[pacing.md](pacing.md#frame-counter) explains the fields. `app=plasmashell` lines come from the
desktop, `app=kscreenlocker_greet` lines from the lock screen. The greeter's standard error is
forwarded to its parent, KWin (kscreenlocker `ksldapp.cpp`: `QProcess::ForwardedErrorChannel`), so
its lines should reach the user journal with KWin's output; that they do is to be confirmed on real
hardware. If no line appears within two minutes, the table's frames-per-minute rows are `n/a`.

## Check the default place

The default place ([place.md](place.md#default-place)) has items to confirm on real hardware. With
no place chosen (`PlaceChosen` false, the default) and the `fixed` motion, the camera stands over the
most populous city of the system's time zone (`timedatectl show -p Timezone --value`), else of the
locale's territory, else over Prague Castle; check this on the desktop and on the lock screen. The
journal shows why a source was not used:

```sh
journalctl --user -b -o cat | grep -E 'plasma5support" is not installed|plasma_engine_time'
```

`module "org.kde.plasma.plasma5support" is not installed` means the module is missing in that host,
`Could not find plugin plasma5support/dataengine/plasma_engine_time` that its time engine is; in
both cases the region is used.

## Run a scenario

```sh
tools/measure.sh [--delay S] <scenario-label> <seconds> > <scenario-label>.md
```

Run each scenario on an otherwise idle desktop (no other application drawing, no downloads, the
mouse untouched) for 300 seconds, five periods of the frame counter. `--delay` waits before
measuring, to lock the session, turn the screens off or arrange windows. Samples are taken once per
second; the sampling itself (reading `/proc` and `/sys`, starting `nvidia-smi`) costs the same in
every scenario, so the baseline absorbs it.

| # | Scenario | Set-up | Command |
|---|---|---|---|
| 1 | Baseline: plain colour on both screens | desktop script "plain-colour baseline" | `tools/measure.sh baseline 300 > baseline.md` |
| 2a | Earth Live, `orbit`, both screens visible | desktop script with `Motion` `orbit` | `tools/measure.sh orbit 300 > orbit.md` |
| 2b | Earth Live, `fixed`, both screens visible | desktop script with `Motion` `fixed` | `tools/measure.sh fixed 300 > fixed.md` |
| 2c | Earth Live, `sun`, both screens visible | desktop script with `Motion` `sun` | `tools/measure.sh sun 300 > sun.md` |
| 3 | Both screens covered by maximized windows | Earth Live `orbit`; maximize a window on each screen during the delay | `tools/measure.sh --delay 20 covered-both 300 > covered-both.md` |
| 4 | One screen covered, the other visible | Earth Live `orbit`; maximize a window on one screen during the delay | `tools/measure.sh --delay 20 covered-one 300 > covered-one.md` |
| 5 | Locked, plain lock-screen wallpaper | desktop Earth Live `orbit`; lock screen plain colour | `(sleep 5; loginctl lock-session) & tools/measure.sh --delay 15 locked-plain 300 > locked-plain.md` |
| 6 | Locked, Earth Live on the lock screen | desktop Earth Live `orbit`; lock screen Earth Live `orbit` with the counter | `(sleep 5; loginctl lock-session) & tools/measure.sh --delay 15 locked-earthlive 300 > locked-earthlive.md` |
| 7 | Screens off | desktop Earth Live `orbit` | `(sleep 5; kscreen-doctor --dpms off) & tools/measure.sh --delay 15 screens-off 300 > screens-off.md` |

`orbit` is the motion that draws most often, so it shows best whether covering, locking or turning
the screens off leaves any cost; scenarios 3 to 7 can be repeated with `fixed`. In scenario 7 any
input wakes the screens; alternatively lock the session and wait until the screens go to sleep, with
a `--delay` longer than the power-management timeout. In scenario 6 the table also lists the lock
screen's process; it starts when the session locks, so its CPU row covers only the samples in which
it ran and says so.

### Night-sky scenarios

These scenarios price the night sky. Each runs with the desktop script above (`Motion`, `NightSky`,
`SkyLabels`, `PlaceChosen`, `PlaceLatitude`, `PlaceLongitude`) and the frame counter on, in Whole
Earth. Whether the camera's place is by day, dark or in deep night depends on the time of the run;
this prints, for the latitude 50.09° and every 15° of longitude, upstream's darkness (`dark`) and deep
night (`deep`) under the camera at this moment (`package/contents/ui/sky.mjs` `exposureAt`):

```sh
nix develop --command node --input-type=module -e 'import { exposureAt } from "./package/contents/ui/sky.mjs"; const t = Date.now(); for (let lon = -180; lon <= 180; lon += 15) { const e = exposureAt(50.09, lon, t); console.log(String(lon).padStart(4), "dark", e.dark.toFixed(2), "deep", e.deep.toFixed(2)); }'
```

A place by day has `dark` 0.00; a dark place that is not deep night has `dark` above 0.01 and `deep`
0.00; a place in deep night has `deep` near 1.00. Whether the Moon is in frame and visible in Whole
Earth at this moment, for the same places, with its speed on the 3840×2160 / 2160×3840 screen
(`package/contents/ui/skybodies.mjs` `moonImageSpeed`; `-` where it is not in view):

```sh
nix develop --command node --input-type=module -e 'import { moonImageSpeed } from "./package/contents/ui/skybodies.mjs"; import { exposureAt } from "./package/contents/ui/sky.mjs"; import { VIEWS } from "./package/contents/ui/camera.mjs"; const t = Date.now(); for (let lon = -180; lon <= 180; lon += 15) { const camera = Object.assign({ lat: 50.09, lon }, VIEWS.wholeEarth); const r = [[3840, 2160], [2160, 3840]].map(([w, h]) => moonImageSpeed({ camera, timeMs: t, stepMs: 60000, pixelWidth: w, pixelHeight: h })); console.log(String(lon).padStart(4), "dark", exposureAt(50.09, lon, t).dark.toFixed(2), "Moon", r.map((m) => (m.inFrame && m.visible ? m.pxPerSec.toFixed(3) + " px/s" : "-")).join(" / ")); }'
```

The Moon stays in a view for at most a few hours; plan scenario 8h for a moment when a place by day
shows it, and the scenarios by day without the Moon for one when it does not. Set `PlaceLongitude` (and `PlaceLatitude` 50.09) to
one of them, and re-run the command if the run lasts long enough for the place to cross into another
state. The expected frames per minute are computed from the pacing model for Whole Earth with the
default settings ([pacing.md](pacing.md#rates-with-the-sky)); "landscape" is the 3840×2160 screen,
"portrait" the 2160×3840 one.

| # | Scenario | Set-up | Command | Expected `fpm` (landscape / portrait) |
|---|---|---|---|---|
| 8a | `fixed`, night sky on, by day | `Motion` `fixed`, `NightSky` true, a place with `dark` 0.00 and the Moon out of frame (the second command below) | `tools/measure.sh sky-day 300 > sky-day.md` | 2.92 / 2.92, the same as 2b by day |
| 8b | `fixed`, night sky on, dark but not deep night | as 8a, a place with `dark` above 0.01 and `deep` 0.00 | `tools/measure.sh sky-dark 300 > sky-dark.md` | 18.60 / 18.71; prices the pacing rule with the stars alone |
| 8c | `fixed`, night sky on, deep night | as 8a, a place with `deep` near 1.00 | `tools/measure.sh sky-deep 300 > sky-deep.md` | 18.60 / 18.71, as 8b; the GPU busy and power rows against 8b price the Milky Way's pass |
| 8d | `fixed`, night sky off, deep night | as 8c with `NightSky` false | `tools/measure.sh sky-off-deep 300 > sky-off-deep.md` | 2.92 / 2.92; every row of 8c against 8d prices the whole night sky at night |
| 8e | `fixed`, constellations on, deep night | as 8c with `SkyLabels` true | `tools/measure.sh sky-labels 300 > sky-labels.md` | 18.60 / 18.71, as 8c; the `plasmashell CPU %` against 8c prices the labels |
| 8f | `orbit`, night sky on, one full orbit | `Motion` `orbit` (default speed), `NightSky` true | `tools/measure.sh sky-orbit 900 > sky-orbit.md` | per minute near 1800 while the camera is over the dark side and 280.48 by day (2a's rate); 972.53 / 972.71 over the whole orbit, which is dark for 45.6 % of its 15 minutes when it starts above the default place at 00:00 UTC on 20 March 2026 (the share follows the season) |
| 8g | GPU memory once the Milky Way map has loaded | 8c and 8d in Whole Earth; then `View` `closeUp` with `Clouds` `live` in deep night, night sky on and off | the `… GPU memory` rows of 8c, 8d and the Close-up runs | the differences of [renderer.md](renderer.md#textures)'s night-sky table (the star table and meshes 1.42 MB, the Milky Way map 4.19 MB, and the Moon 2.86 MB, its map and the ring sampler's dummy texture, once the Moon has been drawn since the night sky was switched on); [hardware-checklist.md section 9](hardware-checklist.md#9-the-milky-way-map) checks that the map stays BC1 |
| 8h | `fixed`, night sky on, by day with the Moon in frame | as 8a, a place with `dark` 0.00 where the Moon is in frame and visible (the second command below) | `tools/measure.sh sky-moon-day 300 > sky-moon-day.md` | the Moon's day term ([pacing.md](pacing.md#the-moons-day-term)): 13.69 to 20.15 / 13.69 to 18.20 while the Moon is in frame, depending on the Moon's speed on screen (60 divided by the seconds it takes to move one pixel: at 0.263 px/s, 15.79 / 15.79); 2.92 / 2.92 once it has left the frame |

### Solar-eclipse scenarios

These scenarios price the solar eclipse's shadow and its pacing term. The wallpaper always shows the
present, so they can run only while a real solar eclipse is in progress: the next ones, with the
times at which `package/contents/ui/shadow.mjs` holds an eclipse in progress anywhere on the Earth
(UTC; the dates are those of NASA's catalogue):

| Eclipse | In progress |
|---|---|
| 2027-02-06, annular | 12:56:53 to 19:02:05 |
| 2027-08-02, total | 07:29:37 to 12:43:25 |
| 2028-01-26, annular | 12:06:07 to 18:09:26 |
| 2028-07-22, total | 00:27:08 to 05:23:42 |

This prints whether an eclipse is in progress now, where the shadow's axis meets the globe, and the
frames per minute the pacing model expects for Whole Earth in `fixed` above the place `LAT`, `LON`
(default 50.09, 14.40) on both 4K screens, with and without the eclipse (`shadow.mjs`, `pacing.mjs`);
`T` (ms since the Unix epoch) evaluates another instant instead of the present:

```sh
LAT=<latitude> LON=<longitude> nix develop --command node --input-type=module -e 'import { shadowGeometry, shadowContour } from "./package/contents/ui/shadow.mjs"; import { eclipseIntervalMs, redrawIntervalMs, framesPerMinute } from "./package/contents/ui/pacing.mjs"; import { VIEWS } from "./package/contents/ui/camera.mjs"; const t = Number(process.env.T ?? Date.now()), g = shadowGeometry(t), a = shadowContour(g)[0]; const axis = a ? { lat: Math.asin(a.y) * 180 / Math.PI, lon: Math.atan2(-a.z, a.x) * 180 / Math.PI } : null; console.log("solar eclipse in progress:", g.inProgress, axis ? "; shadow axis at " + axis.lat.toFixed(2) + ", " + axis.lon.toFixed(2) : ""); const lat = Number(process.env.LAT ?? 50.09), lon = Number(process.env.LON ?? 14.40), lim = { maxFps: 30, maxIntervalMs: 60000 }; for (const [w, h] of [[3840, 2160], [2160, 3840]]) { const cam = Object.assign({ lat, lon }, VIEWS.wholeEarth); const globe = redrawIntervalMs(Object.assign({ motion: "fixed", speed: 0.4, zoom: cam.zoom, pitch: cam.pitch, pixelWidth: w, pixelHeight: h }, lim)); const e = eclipseIntervalMs(Object.assign({ timeMs: t, camera: cam, cameraLater: cam, pixelWidth: w, pixelHeight: h }, lim)); console.log(w + "x" + h + ": expected fpm " + framesPerMinute(Math.min(globe, e)).toFixed(2) + " at " + lat + ", " + lon + " (without the eclipse " + framesPerMinute(globe).toFixed(2) + ")"); }'
```

Each scenario runs with the desktop script above (`Motion` `fixed`, `NightSky` false, `PlaceChosen`
true, `PlaceLatitude` and `PlaceLongitude`), the frame counter on, in Whole Earth. Re-run the command
at the start and the end of a run: the expected rate changes as the shadow moves.

| # | Scenario | Set-up | Command | Expected `fpm` |
|---|---|---|---|---|
| 9a | `fixed`, the shadow in frame | the place at the printed shadow axis (or any place whose expected rate is above 2.92) | `tools/measure.sh eclipse-in-frame 300 > eclipse-in-frame.md` | as printed for that place, for example 5.67 / 5.67 at the greatest eclipse of 2024-04-08 over its point; the GPU busy and power rows against 9b price the shadow's term in the shader and its redraws |
| 9b | `fixed`, the shadow out of frame | the place at the shadow axis's antipode, by day elsewhere if the antipode is dark | `tools/measure.sh eclipse-out-of-frame 300 > eclipse-out-of-frame.md` | 2.92 / 2.92, as 2b by day: outside the frame the eclipse adds no redraw |

The difference 9b against 2b by day (at any time without an eclipse) prices the shader's flag during
an eclipse with nothing of the shadow drawn; outside an eclipse the flag costs one uniform branch per
term and nothing else ([renderer.md](renderer.md#solar-eclipse)).

### Earth & Moon scenarios

These scenarios price the [Earth & Moon view](camera.md#the-earth--moon-view). Each runs with the
desktop script above with `View` `earthMoon` (`d.writeConfig("View", "earthMoon");` inside the loop),
the frame counter on and `NightSky` as given; the place and the motion do not matter in this view.
Whether the stars enter its rate depends on whether its camera, which stands opposite the Moon, is
over the night side at the time of the run; this prints the expected frames per minute on both 4K
screens now (or at `T`, ms since the Unix epoch), with the night sky off and on
(`earthmoon.mjs`, `pacing.mjs`, `sky.mjs`):

```sh
nix develop --command node --input-type=module -e 'import { earthMoonParams } from "./package/contents/ui/earthmoon.mjs"; import { earthMoonIntervalMs, skyEntersPacing, framesPerMinute, EARTH_MOON_PACING } from "./package/contents/ui/pacing.mjs"; import { exposureAt } from "./package/contents/ui/sky.mjs"; const t = Number(process.env.T ?? Date.now()); for (const [w, h] of [[3840, 2160], [2160, 3840]]) { const camera = earthMoonParams(t, w, h), cameraLater = earthMoonParams(t + EARTH_MOON_PACING.stepMs, w, h); const dark = exposureAt(camera.lat, camera.lon, t).dark; const fpm = (sky) => framesPerMinute(earthMoonIntervalMs({ timeMs: t, camera, cameraLater, pixelWidth: w, pixelHeight: h, skyTerm: sky, maxFps: 30, maxIntervalMs: 60000 })).toFixed(2); console.log(w + "x" + h + ": night sky off " + fpm(false) + " fpm, on " + fpm(skyEntersPacing(dark)) + " fpm (camera dark " + dark.toFixed(2) + ")"); }'
```

| # | Scenario | Set-up | Command | Expected `fpm` (landscape / portrait) |
|---|---|---|---|---|
| 10a | Earth & Moon, night sky off | `View` `earthMoon`, `NightSky` false, `Clouds` `live` | `tools/measure.sh earth-moon 300 > earth-moon.md` | as printed: 1.22 to 1.39 / 1.00 ([pacing.md](pacing.md#the-earth--moon-view)) |
| 10b | Earth & Moon, night sky on | as 10a with `NightSky` true | `tools/measure.sh earth-moon-sky 300 > earth-moon-sky.md` | as printed: as 10a while the camera is over the day side, 7.93 to 9.61 / 4.56 to 5.42 while it is over the night side |
| 10c | GPU memory with the Moon map | 10a and 10b, then 2b in Whole Earth with the night sky off | the `… GPU memory` rows of 10a, 10b and 2b | 10a against 2b: the Moon map and the view's Moon's dummy texture, 2.86 MB per screen; totals per screen with the 2048×1024 live map 114.7 MB (10a) and up to 120.3 MB with the Milky Way map (10b, 120.9 MB with the constellations, 121.0 MB after a switch from a view whose night-sky Moon was drawn), against the 125 MB budget ([renderer.md](renderer.md#textures)) |
| 10d | The cut | 2b (Whole Earth), then switch `View` to `earthMoon` and back with the desktop script during the run | `tools/measure.sh earth-moon-cut 120 > earth-moon-cut.md` | no burst of flight frames: the frame counter's period with the switch shows at most two frames more than 2b's (the switch and the Moon map's load) |

### Other-body scenarios

These scenarios price [another body](renderer.md#other-bodies) shown instead of the Earth. Each runs
with the desktop script above with `Body` set inside the loop (`d.writeConfig("Body", "mars");`), the
frame counter on, `Motion` `fixed`, `NightSky` false and `Clouds` `live`; `Body` `earth` returns to
the Earth. The camera stands over the body's first place unless `BodyPlaces` holds another one
(the desktop script does not write it), whatever the Earth's place entries say. The
expected rates are those of [pacing.md](pacing.md#other-bodies) at real time (the same on both 4K
screens):

| # | Scenario | Set-up | Command | Expected |
|---|---|---|---|---|
| 11a | GPU memory with a 4096×2048 body map | `Body` `mars` in Whole Earth; then `saturn`; against 2b (the Earth) | `tools/measure.sh body-mars 300 > body-mars.md`, `tools/measure.sh body-saturn 300 > body-saturn.md` | per screen 44.8 MB (Mars, with Qt's dummy texture in the ring sampler) and 44.8 MB (Saturn, with the ring strip and the dummy texture kept from Mars) against the Earth's 111.8 MB with the 2048×1024 live map ([renderer.md](renderer.md#textures)): the `… GPU memory` rows fall by about 67 MB per screen (no cloud map is held and no live-cloud request is made); 2.84 fpm (Mars) and 3.29 fpm (Saturn) |
| 11b | The switch's peak | 2b (the Earth, Whole Earth); during the run set `Body` `saturn`, wait 60 s, set `Body` `earth`, and sample the GPU memory once per second meanwhile (below) | `tools/measure.sh body-switch 180 > body-switch.md` | the GPU memory never above the Earth's set (the larger of the two sets, never their sum): 111.8 MB per screen, 111.9 MB once a body without rings such as 11a's Mars has been shown since plasmashell started, whose dummy texture is kept ([renderer.md](renderer.md#textures)); one dark frame at each switch and no burst of flight frames |
| 11c | Saturn in Close-up | `Body` `saturn`, `View` `closeUp`; against 2b with `View` `closeUp` (the Earth) | `tools/measure.sh body-saturn-closeup 300 > body-saturn-closeup.md` | 19.66 fpm against the Earth's 17.46 fpm in the same view; Saturn's item covers the whole 3840×2160 screen (8.29 Mpx per redraw against the Earth's 5.86 Mpx) and 6.71 Mpx of the 2160×3840 screen (5.11 Mpx), with one map tap per pixel; the GPU busy and power rows against the Earth's Close-up price it |
| 11d | Jupiter's band animation in Whole Globe | `Body` `jupiter`, `View` `wholeEarth`, `BandAnimation` true (`d.writeConfig("BandAnimation", true);`); then the same with `BandAnimation` false | `tools/measure.sh body-jupiter-bands 300 > body-jupiter-bands.md`, `tools/measure.sh body-jupiter 300 > body-jupiter.md` | 61.2 fpm with the bands on against 7.1 fpm off, on both 4K screens ([pacing.md](pacing.md#band-term)); with the bands on each redraw reads the map twice per pixel over Jupiter's 1.92 Mpx; the GPU busy and power rows of the two runs price the animation |
| 11e | Jupiter's band animation in Close-up | as 11d with `View` `closeUp` | `tools/measure.sh body-jupiter-bands-closeup 300 > body-jupiter-bands-closeup.md`, `tools/measure.sh body-jupiter-closeup 300 > body-jupiter-closeup.md` | 365.5 fpm on against 42.2 fpm off, on both 4K screens; 5.86 Mpx (3840×2160) and 5.11 Mpx (2160×3840) per redraw with two map taps per pixel; the busiest band case |

### Sun scenarios

These scenarios price [the Sun](renderer.md#the-sun) shown instead of the Earth. Each runs with the
desktop script above with `d.writeConfig("Body", "sun");` inside the loop, the frame counter on,
`Motion` `fixed`, `NightSky` false and `Clouds` `live`; `Body` `earth` returns to the Earth. 12a to
12c price the drawn Sun, with the live image off (`d.writeConfig("SunLiveImage", false);`); 12d
prices NASA's live image ([sun-image.md](sun-image.md)). The expected rates are those of
[pacing.md](pacing.md#the-sun) at real time (the same on both 4K screens):

| # | Scenario | Set-up | Command | Expected |
|---|---|---|---|---|
| 12a | The Sun in Whole Earth | `Body` `sun`, `View` `wholeEarth`; against 2b (the Earth) | `tools/measure.sh sun-whole 300 > sun-whole.md` | the frame counter shows 13.39 fpm on each 4K screen (2.92 for the Earth); each redraw shades the whole screen (8.29 Mpx, blended) with two noise lookups per disc pixel and two noise lookups, an `atan` and two `exp` per corona pixel; the GPU busy and power rows against 2b price it; the `… GPU memory` rows fall to the night-sky-off minimum (no map, a 0.07 MB placeholder texture per screen, 0.13 MB with the bodies' placeholder kept once a body without rings such as 11a's Mars has been shown since plasmashell started, [renderer.md](renderer.md#textures)); no live-cloud request |
| 12b | The Sun in Close-up | as 12a with `View` `closeUp` | `tools/measure.sh sun-closeup 300 > sun-closeup.md` | 80.03 fpm on each 4K screen, 8.29 Mpx per redraw; the busiest still-camera Sun case |
| 12c | The Sun on the lock screen | desktop as 2b; the lock screen with `Body` `sun` (its own configuration, [Configure the lock screen](#configure-the-lock-screen)), the live image on there (its default) | `(sleep 5; loginctl lock-session) & tools/measure.sh --delay 15 locked-sun 300 > locked-sun.md` | the lock screen shows the procedural Sun; its process's frame counter 13.39 fpm in Whole Earth; no request leaves the machine (the greeter refuses it) |
| 12d | The Sun with the live image | as 12a with `SunLiveImage` true (`d.writeConfig("SunLiveImage", true);`, the default) and `SunCheckInterval` 30; in a second terminal `sudo tcpdump -n -i any host sdo.gsfc.nasa.gov` from before the switch to the Sun to the end of the run | `tools/measure.sh sun-live 2100 > sun-live.md` (35 minutes, across one check) | NASA's picture replaces the drawn disc within seconds of the switch; the frame counter falls to about 1 per `maxIntervalMs` (the Sun stands still) plus one redraw per new picture; the `… GPU memory` rows hold the picture's 4.19 MB per screen in addition to 12a's placeholder textures, which stay ([renderer.md](renderer.md#textures)); tcpdump shows one TLS connection to port 443 at the switch (the unconditional GET, about 200 KB from the server) and one more at the process's offset in the next 30-minute window (a few kilobytes for a 304, about 200 KB when SDO published a new picture); nothing between |

`tools/measure.sh` reads the GPU memory once, at the end of the run, so scenario 11b samples it
during the switches with the same sources, once per second:

```sh
while sleep 1; do date +%T; nvidia-smi -q -d PIDS | grep -A4 plasmashell | grep "Used GPU Memory"; done
while sleep 1; do date +%T; grep -h "drm-memory-vram" /proc/$(pidof plasmashell)/fdinfo/* | sort -u; done
```

(the first line for NVIDIA, the second for AMD). A peak shorter than the second between two samples
can be missed; repeat the switch a few times.

Reading scenario 12d's tcpdump: every check opens a new TLS connection, because the server's
keep-alive (5 s) is far shorter than the interval. One check is a burst of packets of one connection
to `…:443`: the TCP handshake, the TLS handshake (a few kilobytes, mostly the server's certificate
chain), one request of a few hundred bytes, and then either a short answer (304, nothing changed) or
about 200 KB of data from the server (a new picture), then the connection's close. Count the bursts
per interval: one per check interval while the Sun is shown with the live image on, none while
another body is shown, none on the lock screen.

## The table

| Row | Meaning | Source |
|---|---|---|
| `plasmashell CPU %`, `kscreenlocker_greet CPU %` | CPU time used during the run divided by its length; 100 % is one core | `utime + stime` from `/proc/<pid>/stat` at the first and last sample, in clock ticks (`getconf CLK_TCK`, 100 when unavailable) |
| `… PSS MiB` | proportional set size at the end of the run: private memory plus a share of shared memory | `Pss:` in `/proc/<pid>/smaps_rollup` |
| `… GPU memory MiB (AMD)` | video memory of the process | DRM fdinfo, `/proc/<pid>/fdinfo/*`: `drm-memory-vram` (or `drm-resident-vram`), summed once per `drm-client-id` (kernel documentation "DRM client usage stats") |
| `… GPU memory (NVIDIA)` | GPU memory of the process as the NVIDIA driver lists it | `Used GPU Memory` of the process in `nvidia-smi -q -d PIDS` |
| `AMD GPU busy % (cardN)` | mean GPU load | `/sys/class/drm/cardN/device/gpu_busy_percent` (amdgpu) |
| `AMD GPU power W (cardN)` | mean power of the GPU | `/sys/class/drm/cardN/device/hwmon/hwmon*/power1_average`, else `power1_input`, in microwatts (amdgpu hwmon) |
| `NVIDIA GPU busy % (gpu N)`, `NVIDIA GPU power W (gpu N)` | mean GPU load and power per GPU | `nvidia-smi --query-gpu=utilization.gpu,power.draw --format=csv,noheader,nounits` |
| `frames per minute (app=… screen=…)` | mean of the frame counter's `fpm` per process and screen | `earthlive-pacing` lines in `journalctl --user` between the run's start and end |

A process is found by its name (`/proc/<pid>/comm`, which the kernel truncates to 15 characters, so
the lock screen appears as `kscreenlocker_g`; proc(5)) among the current user's processes. A source
that a machine lacks prints `n/a` with the reason in the source column; the script never fails for
a missing source. Plasma runs one wallpaper instance per screen in one plasmashell process, so the
process rows cover both screens, while the frames-per-minute rows are per screen.
